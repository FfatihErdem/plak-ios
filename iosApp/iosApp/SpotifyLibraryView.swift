import SwiftUI
import UniformTypeIdentifiers
import ComposeApp

@MainActor
final class SpotifyLibrary: ObservableObject {
    @Published private(set) var lists: [PhonePlaylist] = []
    @Published var status = ""
    @Published private(set) var busy = false
    private var operation: Task<Void, Never>?
    private let file = URL.applicationSupportDirectory.appending(path: "spotify-lists-v1.json")
    private var readable = true

    init() {
        if FileManager.default.fileExists(atPath: file.path) {
            do { lists = try JSONDecoder().decode([PhonePlaylist].self, from: Data(contentsOf: file)) }
            catch { readable = false; status = "Kayıtlı listeler okunamadı." }
        }
    }

    private func save(_ updated: [PhonePlaylist]) throws {
        guard readable else { throw CocoaError(.fileReadCorruptFile) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(updated).write(to: file, options: .atomic)
        lists = updated
    }

    private func merge(_ imported: [PhonePlaylist]) throws {
        var updated = lists
        for var list in imported {
            if let i = updated.firstIndex(where: { $0.id == list.id }) {
                var known = [String: ImportedSong]()
                for song in updated[i].songs where !song.video.isEmpty { known[song.artist + "\u{0}" + song.title] = song }
                for j in list.songs.indices {
                    if let song = known[list.songs[j].artist + "\u{0}" + list.songs[j].title] {
                        list.songs[j].video = song.video; list.songs[j].checked = true
                    }
                }
                updated[i] = list
            } else { updated.append(list) }
        }
        try save(updated)
    }

    private func run(_ action: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        operation = Task {
            defer { busy = false; operation = nil }
            do { try await action() }
            catch { status = Task.isCancelled ? "Durduruldu. Kaydedilen eşleşmeler korunuyor." : error.localizedDescription }
        }
    }

    func cancel() { operation?.cancel() }

    func importLink(_ link: String) {
        guard let id = SpotifyPlaylist.playlistID(link) else {
            status = "open.spotify.com/playlist/… biçiminde bir liste bağlantısı gir."; return
        }
        run {
            self.status = "Spotify listesi okunuyor…"
            let url = URL(string: "https://open.spotify.com/embed/playlist/" + id)!
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let html = String(data: data, encoding: .utf8),
                  let list = try? SpotifyPlaylist.publicList(html, id: id) else {
                self.status = "Liste okunamadı. Özel listeler için Spotify veri paketindeki Playlist JSON dosyasını seç."; return
            }
            try Task.checkCancellation()
            try self.merge([list])
            try await self.resolve(list.id, retry: false)
        }
    }

    func importFile(_ url: URL) {
        run {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let imported = try SpotifyPlaylist.exported(Data(contentsOf: url))
            try self.merge(imported)
            for list in imported { try await self.resolve(list.id, retry: false) }
            self.status = "\(imported.count) liste içe aktarıldı."
        }
    }

    func resume(_ id: String) { run { try await self.resolve(id, retry: true) } }

    private func resolve(_ id: String, retry: Bool) async throws {
        guard let index = lists.firstIndex(where: { $0.id == id }) else { return }
        var updated = lists
        for row in updated[index].songs.indices {
            try Task.checkCancellation()
            let song = updated[index].songs[row]
            guard song.video.isEmpty, retry || !song.checked else { continue }
            status = "\(updated[index].name) · \(row + 1)/\(updated[index].songs.count)"
            let video = try await PlaylistImportPlayer.shared.match(title: song.title, artist: song.artist, duration: song.duration)
            updated[index].songs[row].video = video
            updated[index].songs[row].checked = true
            try save(updated)
        }
        let matches = updated[index].songs.filter { !$0.video.isEmpty }.count
        status = "\(updated[index].name) · \(matches)/\(updated[index].songs.count) eşleşti."
    }

    func play(_ list: PhonePlaylist, row: Int) {
        let playable = list.songs.filter { !$0.video.isEmpty }
        let start = list.songs.prefix(row).filter { !$0.video.isEmpty }.count
        Task {
            do {
                let data = try JSONEncoder().encode(playable)
                try await PlaylistImportPlayer.shared.play(records: String(decoding: data, as: UTF8.self), index: Int32(start))
            } catch { status = error.localizedDescription }
        }
    }
}

struct SpotifyLibraryView: View {
    @StateObject private var library = SpotifyLibrary()
    @State private var link = ""
    @State private var picking = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Spotify liste bağlantısı", text: $link)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Bağlantıdan içe aktar") { library.importLink(link) }.disabled(link.isEmpty || library.busy)
                    Button("Spotify JSON dosyası seç") { picking = true }.disabled(library.busy)
                } footer: {
                    Text("Bağlantıdan Spotify’ın herkese açık görünümündeki parçalar alınır. Özel veya eksik listeler için Spotify hesap verilerindeki Playlist JSON dosyasını seç.")
                }
                if !library.status.isEmpty { Text(library.status) }
                if library.busy { Button("Durdur") { library.cancel() } }
                ForEach(library.lists) { list in
                    NavigationLink(value: list.id) {
                        VStack(alignment: .leading) {
                            Text(list.name)
                            Text("\(list.songs.filter { !$0.video.isEmpty }.count) / \(list.songs.count) eşleşti").font(.caption)
                        }
                    }
                }
            }
            .navigationTitle("Spotify listelerim")
            .navigationDestination(for: String.self) { id in
                if let list = library.lists.first(where: { $0.id == id }) {
                    List {
                        if library.busy { Text(library.status); Button("Durdur") { library.cancel() } }
                        else if list.songs.contains(where: { $0.video.isEmpty }) {
                            Button("Eksik eşleşmeleri tekrar dene") { library.resume(id) }
                        }
                        ForEach(list.songs.indices, id: \.self) { row in
                            let song = list.songs[row]
                            Button { library.play(list, row: row) } label: {
                                VStack(alignment: .leading) {
                                    Text(song.title)
                                    Text(song.artist).font(.subheadline)
                                    if song.video.isEmpty { Text(song.checked ? "Eşleşmedi" : "Bekliyor").font(.caption) }
                                }
                            }.disabled(song.video.isEmpty)
                        }
                    }.navigationTitle(list.name)
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.json]) { result in
                if case .success(let url) = result { library.importFile(url) }
            }
        }
    }
}
