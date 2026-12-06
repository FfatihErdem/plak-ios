package org.spotube.spotube

import kotlin.math.abs
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import org.koin.core.component.KoinComponent
import org.koin.core.component.inject
import org.spotube.plugin_interfaces.plugin_apis.metadata.artist.MetadataArtist
import org.spotube.plugin_interfaces.plugin_apis.metadata.track.MetadataTrack
import org.spotube.spotube.core.audioplayer.AudioPlayerQueue
import org.spotube.spotube.core.audioplayer.QueueEntry
import org.spotube.spotube.core.newpipe.NewPipeService
import org.spotube.spotube.core.server.StreamRequest
import org.spotube.spotube.core.server.StreamingUrlRepository
import org.spotube.spotube.modules.settings.SettingsRepository

@Serializable
private data class ImportedRecording(
    val video: String, val title: String, val artist: String, val duration: Long = 0,
    val localPath: String? = null
) {
    fun metadata() = MetadataTrack(
        id = video, title = title, durationMs = duration, trackNumber = null, discNumber = null,
        artists = listOf(MetadataArtist.Basic("youtube-uploader:$artist", artist, emptyList(), null)),
        album = null, thumbnails = null, explicit = null, popularity = null, isrcCode = null,
        externalUri = "https://www.youtube.com/watch?v=$video"
    )
}

object PlaylistImportPlayer : KoinComponent {
    private val queue: AudioPlayerQueue by inject()
    private val streams: StreamingUrlRepository by inject()
    private val settings: SettingsRepository by inject()
    private val source = NewPipeService()
    private fun words(s: String) = s.lowercase().map { if (it.isLetterOrDigit()) it else ' ' }
        .joinToString("").split(' ').filter { it.isNotEmpty() }

    @Throws(Exception::class)
    suspend fun match(title: String, artist: String, duration: Long): String {
        val titleWords = words(title)
        val artistWords = words(artist)
        if (titleWords.isEmpty() || artistWords.isEmpty()) return ""
        return source.searchVideos("$artist $title").mapNotNull { item ->
            val name = words(item.title)
            val credits = words(item.uploader) + name
            if (!name.containsAll(titleWords) || !credits.containsAll(artistWords)) return@mapNotNull null
            val versions = listOf("live", "karaoke", "cover", "remix", "instrumental", "slowed", "sped")
            if (versions.any { it in name && it !in titleWords }) return@mapNotNull null
            val delta = abs(item.durationMs - duration)
            if (duration > 0 && item.durationMs > 0 && delta > 20000) return@mapNotNull null
            item to ((if (name == titleWords) 4 else 0) +
                (if (words(item.uploader).containsAll(artistWords)) 3 else 0) +
                (if (duration > 0 && delta <= 5000) 2 else 0))
        }.maxByOrNull { it.second }?.first?.id.orEmpty()
    }

    @Throws(Exception::class)
    suspend fun downloadUrl(video: String, title: String, artist: String, duration: Long): String {
        require(video.matches(Regex("[A-Za-z0-9_-]{11}")))
        val prefs = settings.userSettings.value
        val stream = streams.resolveStreamInfo(ImportedRecording(video, title, artist, duration).metadata(),
            request = StreamRequest(prefs.downloadMusicFormat, prefs.downloadMusicQuality, progressiveOnly = true))
        return stream?.url.orEmpty()
    }

    @Throws(Exception::class)
    suspend fun play(records: String, index: Int) {
        val tracks = Json { ignoreUnknownKeys = true }.decodeFromString<List<ImportedRecording>>(records)
        require(index in tracks.indices)
        val entries = tracks.map { r ->
            r.localPath?.let { path ->
                QueueEntry.LocalTrack(r.title, listOf(r.artist), r.duration, null, url = path)
            } ?: QueueEntry.StreamingTrack(r.metadata(), "")
        }
        queue.load(entries, autoPlay = true, startPosition = index)
    }
}
