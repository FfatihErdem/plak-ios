import Foundation

@main
struct PlaylistImportCheck {
    static func main() throws {
        let id = "37i9dQZF1DXcBWIGoYBM5M"
        precondition(SpotifyPlaylist.playlistID("https://open.spotify.com/intl-tr/playlist/" + id + "?si=abc") == id)
        precondition(SpotifyPlaylist.playlistID("https://example.org/playlist/" + id) == nil)
        let rows = #"[{"title":"B","subtitle":"Y","duration":2000},{"title":"A","subtitle":"X","duration":3000},{"title":"B","subtitle":"Y","duration":2000}]"#
        let html = """
        <script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"state":{"data":{"entity":{"id":"\(id)","name":"Liste","trackList":\(rows)}}}}}}</script>
        """
        let list = try SpotifyPlaylist.publicList(html, id: id)
        precondition(list.name == "Liste" && list.songs.map(\.title) == ["B", "A", "B"])
        let export = #"{"playlists":[{"name":"Özel","items":[{"track":{"trackName":"B","artistName":"Y"}},{"episode":{}}]}]}"#
        let privateLists = try SpotifyPlaylist.exported(Data(export.utf8))
        precondition(privateLists.first?.songs.count == 2 && privateLists.first?.songs.first?.artist == "Y")
        let roundtrip = try JSONDecoder().decode(PhonePlaylist.self, from: JSONEncoder().encode(list))
        precondition(!roundtrip.isPersonalAlbum && PhonePlaylist.personalAlbum(named: "  ") == nil)
        var album = PhonePlaylist.personalAlbum(named: "  Yol  ")!
        album.songs.append(list.songs[0])
        let restored = try JSONDecoder().decode(PhonePlaylist.self, from: JSONEncoder().encode(album))
        precondition(restored.isPersonalAlbum && restored.name == "Yol" && restored.songs.first?.title == "B")
        precondition(roundtrip.songs.map(\.title) == ["B", "A", "B"])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let media = OfflineAudio(directory: root.appendingPathComponent("offline"))
        let temp = root.appendingPathComponent("part")
        let video = "abcdefghijk"
        precondition(media.location("../x") == nil)
        try Data("<html>bad</html>".utf8).write(to: temp)
        do {
            try media.install(temp, id: video, mime: "application/octet-stream", expected: -1)
            preconditionFailure("HTML accepted as audio")
        } catch is URLError {}
        let header = Data([0, 0, 0, 24] + Array("ftypM4A ".utf8))
        try header.write(to: temp)
        do {
            try media.install(temp, id: video, mime: "audio/mp4", expected: 99)
            preconditionFailure("Partial file accepted")
        } catch is URLError {}
        precondition(media.savedIDs().isEmpty)
        try media.install(temp, id: video, mime: "audio/mp4", expected: Int64(header.count))
        precondition(OfflineAudio(directory: media.directory).savedIDs() == [video])
    }
}
