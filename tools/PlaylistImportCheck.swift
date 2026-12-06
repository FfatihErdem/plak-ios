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
        precondition(roundtrip.songs.map(\.title) == ["B", "A", "B"])
    }
}
