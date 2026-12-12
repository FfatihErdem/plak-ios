import Foundation

struct PodcastEpisode: Identifiable {
    let id: String
    let title: String
    let audio: URL
    let durationMs: Int64
}

struct PodcastFeed {
    let title: String
    let episodes: [PodcastEpisode]

    @available(macOS 12.0, iOS 15.0, *)
    static func fetch(_ url: URL) async throws -> PodcastFeed {
        let (bytes, response) = try await URLSession.shared.bytes(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let base = response.url, base.scheme?.lowercased() == "https" else { throw URLError(.badServerResponse) }
        let limit = 8 * 1024 * 1024
        guard response.expectedContentLength <= Int64(limit) else { throw URLError(.dataLengthExceedsMaximum) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return try parse(data, base: base)
    }

    static func parse(_ data: Data, base: URL) throws -> PodcastFeed {
        let reader = PodcastRSSReader(base: base)
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), reader.hasChannel else { throw URLError(.cannotParseResponse) }
        return PodcastFeed(title: reader.show.isEmpty ? (base.host ?? base.absoluteString) : reader.show,
                           episodes: reader.episodes)
    }
}

private final class PodcastRSSReader: NSObject, XMLParserDelegate {
    let base: URL
    var hasChannel = false
    var show = ""
    var episodes: [PodcastEpisode] = []
    private var seen = Set<String>()
    private var path: [String] = []
    private var text = ""
    private var title = "", guid = "", duration = ""
    private var audio: URL?

    init(base: URL) { self.base = base }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attrs: [String: String] = [:]) {
        path.append(elementName.lowercased())
        text = ""
        if path == ["rss", "channel"] { hasChannel = true }
        if path == ["rss", "channel", "item"] { title = ""; guid = ""; duration = ""; audio = nil }
        if path == ["rss", "channel", "item", "enclosure"], audio == nil,
           let raw = attrs["url"], let url = URL(string: raw, relativeTo: base)?.absoluteURL,
           url.scheme?.lowercased() == "https", url.host != nil {
            let type = (attrs["type"] ?? "").lowercased()
            if type.isEmpty || type.hasPrefix("audio/") || type == "application/octet-stream" { audio = url }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { text += String(decoding: data, as: UTF8.self) }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch path {
        case ["rss", "channel", "title"]: show = value
        case ["rss", "channel", "item", "title"]: title = value
        case ["rss", "channel", "item", "guid"]: guid = value
        case ["rss", "channel", "item", "itunes:duration"]: duration = value
        case ["rss", "channel", "item"]:
            if let audio {
                let id = guid.isEmpty ? audio.absoluteString : guid
                if seen.insert(id).inserted {
                    let parts = duration.split(separator: ":")
                    var seconds: Int64 = 0
                    for part in parts {
                        guard let n = Int64(part), (0...604800).contains(n), seconds <= 604800 else {
                            seconds = 0
                            break
                        }
                        seconds = seconds * 60 + n
                    }
                    episodes.append(PodcastEpisode(id: id, title: title.isEmpty ? audio.lastPathComponent : title,
                                                   audio: audio, durationMs: seconds * 1000))
                }
            }
        default: break
        }
        path.removeLast()
        text = ""
    }
}
