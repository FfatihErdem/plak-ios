import SwiftUI
import UniformTypeIdentifiers
import ComposeApp

@available(iOS 16.0, *)
@MainActor
final class SpotifyLibrary: ObservableObject {
    @Published private(set) var lists: [PhonePlaylist] = []
    @Published var status = ""
    @Published private(set) var busy = false
    @Published private(set) var downloaded: Set<String> = []
    private let audio = OfflineAudio(directory: URL.applicationSupportDirectory.appending(path: "PlakOffline"))
    private var operation: Task<Void, Never>?
    private let file = URL.applicationSupportDirectory.appending(path: "spotify-lists-v1.json")
    private var readable = true

    init() {
        downloaded = audio.savedIDs()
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
            catch { status = Task.isCancelled ? "Durduruldu. Tamamlanan kayıtlar korunuyor." : error.localizedDescription }
        }
    }

    func cancel() { operation?.cancel() }

    func createAlbum(_ name: String) {
        guard !busy, let album = PhonePlaylist.personalAlbum(named: name) else { return }
        do {
            try save(lists + [album])
            status = "\(album.name) oluşturuldu."
        } catch { status = error.localizedDescription }
    }

    func add(_ song: ImportedSong, to albumID: String) {
        guard !busy, let index = lists.firstIndex(where: { $0.id == albumID && $0.isPersonalAlbum }) else { return }
        var updated = lists
        updated[index].songs.append(song)
        do {
            try save(updated)
            status = "\(song.title), \(updated[index].name) albümüne eklendi."
            if song.video.isEmpty { resume(albumID) }
        } catch { status = error.localizedDescription }
    }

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

    func download(_ list: PhonePlaylist) {
        run {
            let songs = list.songs.filter { !$0.video.isEmpty }
            var failed = Set<String>()
            for (index, song) in songs.enumerated() {
                try Task.checkCancellation()
                if self.downloaded.contains(song.video) || failed.contains(song.video) { continue }
                self.status = "İndiriliyor · \(index + 1)/\(songs.count) · \(song.title)"
                do {
                    let raw = try await PlaylistImportPlayer.shared.downloadUrl(video: song.video, title: song.title,
                        artist: song.artist, duration: song.duration)
                    guard let url = URL(string: raw), url.scheme == "https" else { throw URLError(.badURL) }
                    let (temporary, response) = try await URLSession.shared.download(from: url)
                    defer { try? FileManager.default.removeItem(at: temporary) }
                    try Task.checkCancellation()
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                    try self.audio.install(temporary, id: song.video, mime: response.mimeType ?? "",
                                          expected: response.expectedContentLength)
                    self.downloaded.insert(song.video)
                } catch {
                    try Task.checkCancellation()
                    if let network = error as? URLError, [.notConnectedToInternet, .networkConnectionLost].contains(network.code) { throw error }
                    if (error as NSError).domain == NSCocoaErrorDomain { throw error }
                    failed.insert(song.video)
                }
            }
            self.status = "\(songs.filter { self.downloaded.contains($0.video) }.count)/\(songs.count) eşleşmiş parça indirildi."
        }
    }

    func play(_ list: PhonePlaylist, row: Int, offline: Bool = false) {
        var playable = [ImportedSong]()
        var start: Int?
        for (index, original) in list.songs.enumerated() where !original.video.isEmpty {
            var song = original
            song.localPath = nil
            if downloaded.contains(song.video), let url = audio.location(song.video) {
                if FileManager.default.isReadableFile(atPath: url.path) { song.localPath = url.path }
                else { downloaded.remove(song.video) }
            }
            if offline && song.localPath == nil { continue }
            if index >= row && start == nil { start = playable.count }
            playable.append(song)
        }
        guard let start else { status = "Çalınabilecek parça bulunamadı."; return }
        Task {
            do {
                let data = try JSONEncoder().encode(playable)
                try await PlaylistImportPlayer.shared.play(records: String(decoding: data, as: UTF8.self), index: Int32(start))
            } catch { status = error.localizedDescription }
        }
    }
}

@available(iOS 16.0, *)
struct SpotifyLibraryView: View {
    @StateObject private var library = SpotifyLibrary()
    @State private var link = ""
    @State private var picking = false
    @State private var namingAlbum = false
    @State private var albumName = ""
    @State private var addingSong = false
    @State private var songTitle = ""
    @State private var artist = ""

    private var albums: [PhonePlaylist] { library.lists.filter(\.isPersonalAlbum) }

    var body: some View {
        NavigationStack {
            List {
                Section("Albümlerim") {
                    Button { albumName = ""; namingAlbum = true } label: {
                        Label("Albüm oluştur", systemImage: "plus.circle")
                    }.disabled(library.busy)
                    ForEach(albums) { album in
                        NavigationLink(value: album.id) {
                            VStack(alignment: .leading) {
                                Text(album.name)
                                Text("\(album.songs.count) parça").font(.caption)
                            }
                        }
                    }
                }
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
                ForEach(library.lists.filter { !$0.isPersonalAlbum }) { list in
                    NavigationLink(value: list.id) {
                        VStack(alignment: .leading) {
                            Text(list.name)
                            Text("\(list.songs.filter { !$0.video.isEmpty }.count) / \(list.songs.count) eşleşti").font(.caption)
                        }
                    }
                }
            }
            .navigationTitle("Kitaplığım")
            .alert("Albüm oluştur", isPresented: $namingAlbum) {
                TextField("Albüm adı", text: $albumName)
                Button("Oluştur") { library.createAlbum(albumName) }
                    .disabled(albumName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Vazgeç", role: .cancel) {}
            }
            .navigationDestination(for: String.self) { id in
                if let list = library.lists.first(where: { $0.id == id }) {
                    List {
                        let saved = list.songs.filter { library.downloaded.contains($0.video) }.count
                        let matched = list.songs.filter { !$0.video.isEmpty }.count
                        if list.isPersonalAlbum {
                            Button("Şarkı ekle") {
                                songTitle = ""; artist = ""; addingSong = true
                            }.disabled(library.busy)
                            .alert("Albüme şarkı ekle", isPresented: $addingSong) {
                                TextField("Şarkı adı", text: $songTitle)
                                TextField("Sanatçı", text: $artist)
                                Button("Ekle") {
                                    let title = songTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                                    library.add(ImportedSong(title: title,
                                        artist: artist.trimmingCharacters(in: .whitespacesAndNewlines), duration: 0), to: id)
                                }.disabled(songTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                Button("Vazgeç", role: .cancel) {}
                            }
                        }
                        if matched > 0 {
                            Text("\(saved)/\(matched) eşleşmiş parça cihazda")
                            if saved < matched {
                                Button("Çevrimdışı dinlemek için indir") { library.download(list) }.disabled(library.busy)
                            }
                            if saved > 0 {
                                Button("İndirilenleri sırayla çal") { library.play(list, row: 0, offline: true) }
                            }
                        }
                        if !library.status.isEmpty { Text(library.status) }
                        if library.busy { Button("Durdur") { library.cancel() } }
                        else if list.songs.contains(where: { $0.video.isEmpty }) {
                            Button("Eksik eşleşmeleri tekrar dene") { library.resume(id) }
                        }
                        ForEach(list.songs.indices, id: \.self) { row in
                            let song = list.songs[row]
                            HStack {
                              Button { library.play(list, row: row) } label: {
                                VStack(alignment: .leading) {
                                    Text(song.title)
                                    Text(song.artist).font(.subheadline)
                                    if library.downloaded.contains(song.video) { Label("Cihazda", systemImage: "arrow.down.circle").font(.caption) }
                                    if song.video.isEmpty { Text(song.checked ? "Eşleşmedi" : "Bekliyor").font(.caption) }
                                }
                              }.buttonStyle(.borderless).disabled(song.video.isEmpty)
                              Spacer()
                              if !list.isPersonalAlbum && !albums.isEmpty {
                                  Menu {
                                      ForEach(albums) { album in
                                          Button(album.name) { library.add(song, to: album.id) }
                                      }
                                  } label: {
                                      Image(systemName: "plus.circle")
                                  }.accessibilityLabel("Albüme ekle").disabled(library.busy)
                              }
                            }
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
