import Foundation

struct ImportedSong: Codable {
    var title: String
    var artist: String
    var duration: Int64
    var video = ""
    var checked = false
    // Populated only for the playback request, never persisted in the playlist file.
    var localPath: String? = nil
}

struct PhonePlaylist: Identifiable, Codable {
    var id: String
    var name: String
    var songs: [ImportedSong]

    var isPersonalAlbum: Bool { id.hasPrefix("album:") }

    static func personalAlbum(named name: String) -> PhonePlaylist? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return PhonePlaylist(id: "album:" + UUID().uuidString, name: trimmed, songs: [])
    }
}

enum SpotifyPlaylist {
    static func playlistID(_ text: String) -> String? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https", url.host?.lowercased() == "open.spotify.com" else { return nil }
        let path = url.pathComponents
        guard path.count >= 3, path[path.count - 2] == "playlist", let id = path.last,
              id.range(of: "^[A-Za-z0-9]{22}$", options: .regularExpression) != nil else { return nil }
        return id
    }

    static func publicList(_ html: String, id: String) throws -> PhonePlaylist {
        let regex = try NSRegularExpression(pattern: #"<script\b[^>]*\bid=["']__NEXT_DATA__["'][^>]*>(.*?)</script>"#, options: [.dotMatchesLineSeparators])
        guard let hit = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(hit.range(at: 1), in: html) else { throw CocoaError(.fileReadCorruptFile) }
        struct Page: Decodable {
            struct Props: Decodable {
                struct PageProps: Decodable {
                    struct State: Decodable {
                        struct Payload: Decodable {
                            struct Entity: Decodable {
                                struct Row: Decodable {
                                    var title: String?; var subtitle: String?; var duration: Int64?
                                }
                                var id: String; var name: String; var trackList: [Row]
                            }
                            var entity: Entity
                        }
                        var data: Payload
                    }
                    var state: State
                }
                var pageProps: PageProps
            }
            var props: Props
        }
        let entity = try JSONDecoder().decode(Page.self, from: Data(html[range].utf8)).props.pageProps.state.data.entity
        guard entity.id == id, !entity.trackList.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return PhonePlaylist(id: id, name: entity.name, songs: entity.trackList.map {
            ImportedSong(title: $0.title ?? "?", artist: $0.subtitle ?? "", duration: $0.duration ?? 0)
        })
    }

    static func exported(_ data: Data) throws -> [PhonePlaylist] {
        struct Export: Decodable {
            struct List: Decodable {
                struct Item: Decodable {
                    struct Track: Decodable { var trackName: String; var artistName: String }
                    var track: Track?
                }
                var name: String; var items: [Item]
            }
            var playlists: [List]
        }
        let lists = try JSONDecoder().decode(Export.self, from: data).playlists
        var occurrences = [String: Int]()
        return lists.map { list in
            occurrences[list.name, default: 0] += 1
            return PhonePlaylist(id: "export-\(occurrences[list.name]!)-\(list.name)", name: list.name, songs: list.items.map {
                ImportedSong(title: $0.track?.trackName ?? "Desteklenmeyen kayıt", artist: $0.track?.artistName ?? "", duration: 0)
            })
        }
    }
}
