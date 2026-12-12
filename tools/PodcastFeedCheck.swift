import Foundation

@main
struct PodcastFeedCheck {
    static func main() throws {
        let base = URL(string: "https://example.org/feed.xml")!
        let rss = """
        <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel>
        <title>Bir &amp; İki</title>
        <item><title><![CDATA[Bölüm 1]]></title><guid>first</guid><itunes:duration>1:02:03</itunes:duration>
        <enclosure url="/first.mp3" type="audio/mpeg"/></item>
        <item><guid>first</guid><enclosure url="/duplicate.mp3"/></item>
        <item><enclosure url="file:///private/test.mp3"/></item>
        <item><enclosure url="/cover.png" type="image/png"/></item>
        </channel></rss>
        """
        let feed = try PodcastFeed.parse(Data(rss.utf8), base: base)
        precondition(feed.title == "Bir & İki" && feed.episodes.count == 1)
        let episode = feed.episodes[0]
        precondition(episode.id == "first" && episode.title == "Bölüm 1")
        precondition(episode.durationMs == 3723000 && episode.audio.absoluteString == "https://example.org/first.mp3")
        precondition((try? PodcastFeed.parse(Data("<html/>".utf8), base: base)) == nil)
    }
}
