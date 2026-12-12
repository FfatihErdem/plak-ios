import ComposeApp
import SwiftUI

struct PodcastLibraryView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("plak.rss.subscriptions") private var saved = Data()
    @State private var address = ""
    @State private var loading = false
    @State private var message: String?
    @State private var feed: PodcastFeed?
    @State private var selectedURL: URL?

    private var subscriptions: [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: saved)) ?? [:]
    }

    var body: some View {
        NavigationView {
            List {
                if let feed, let url = selectedURL {
                    Section {
                        Button("Yayınlara dön") {
                            self.feed = nil
                            selectedURL = nil
                            message = nil
                        }
                        if feed.episodes.isEmpty { Text("Bu yayında oynatılabilir ses bölümü bulunamadı.") }
                        ForEach(feed.episodes) { episode in
                            Button {
                                Task { await play(episode, feed: feed, url: url) }
                            } label: {
                                Label(episode.title, systemImage: "play.circle")
                            }
                        }
                    }
                } else {
                    Section("Yayın ekle") {
                        TextField("https://… RSS adresi", text: $address)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .keyboardType(.URL)
                        Button("RSS ile takip et") {
                            guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
                                  url.scheme?.lowercased() == "https", url.host != nil else {
                                message = "Yayıncının https ile başlayan RSS adresini gir."
                                return
                            }
                            Task { await open(url, subscribe: true) }
                        }.disabled(address.isEmpty)
                    }
                    Section("Takip ettiklerim") {
                        if subscriptions.isEmpty {
                            Text("Bir yayın eklediğinde bölümleri burada görünür.")
                        }
                        ForEach(subscriptions.keys.sorted(), id: \.self) { key in
                            Button(subscriptions[key] ?? key) {
                                if let url = URL(string: key) { Task { await open(url, subscribe: false) } }
                            }
                            .swipeActions {
                                Button("Takibi bırak", role: .destructive) {
                                    var updated = subscriptions
                                    updated.removeValue(forKey: key)
                                    store(updated)
                                }
                            }
                        }
                    }
                }
                if loading { ProgressView() }
                if let message { Text(message).foregroundColor(.secondary) }
            }
            .disabled(loading)
            .navigationTitle(feed?.title ?? "Podcast")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Kapat") { dismiss() } }
        }
        .navigationViewStyle(.stack)
    }

    private func store(_ values: [String: String]) {
        if let encoded = try? JSONEncoder().encode(values) { saved = encoded }
    }

    @MainActor
    private func open(_ url: URL, subscribe: Bool) async {
        guard !loading else { return }
        loading = true
        message = nil
        defer { loading = false }
        do {
            let result = try await PodcastFeed.fetch(url)
            if subscribe {
                var updated = subscriptions
                updated[url.absoluteString] = result.title
                store(updated)
                address = ""
            }
            selectedURL = url
            feed = result
        } catch {
            message = "RSS yayını açılamadı. Adresi ve internet bağlantını kontrol et."
        }
    }

    @MainActor
    private func play(_ episode: PodcastEpisode, feed: PodcastFeed, url: URL) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            try await PodcastPlayback.shared.start(
                episodeKey: url.absoluteString + "\n" + episode.id, url: episode.audio.absoluteString,
                title: episode.title, show: feed.title, durationMs: episode.durationMs)
            dismiss()
        } catch {
            message = "Bölüm başlatılamadı. \(error.localizedDescription)"
        }
    }
}
