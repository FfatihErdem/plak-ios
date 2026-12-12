/*
 * Copyright (C) 2026 Kingkor Roy Tirtho and Spotube Contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU Affero General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU Affero General Public License for more details.
 *
 * You should have received a copy of the GNU Affero General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

package org.spotube.spotube.core.playback

import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.spotube.plugin_interfaces.plugin_apis.metadata.common.PaginationStrategy
import org.spotube.plugin_interfaces.plugin_apis.metadata.track.MetadataTrack
import org.spotube.spotube.core.audioplayer.AudioPlayerInterface
import org.spotube.spotube.core.audioplayer.PlayerState
import org.spotube.spotube.core.audioplayer.AudioPlayerQueue
import org.spotube.spotube.core.audioplayer.QueueCollectionEntry
import org.spotube.spotube.core.audioplayer.QueueEntry
import org.spotube.spotube.modules.album.AlbumRepository
import org.spotube.spotube.modules.artist.ArtistRepository
import org.spotube.spotube.modules.blacklist.BlacklistRepository
import org.spotube.spotube.modules.playlist.PlaylistRepository
import org.spotube.spotube.modules.saved_tracks.SavedTracksRepository
import org.spotube.spotube.core.remote.RemoteCollectionType

class CollectionPlaybackHelper(
    private val audioPlayer: AudioPlayerInterface,
    private val albumRepository: AlbumRepository,
    private val playlistRepository: PlaylistRepository,
    private val savedTracksRepository: SavedTracksRepository,
    private val artistRepository: ArtistRepository,
    private val audioPlayerQueue: AudioPlayerQueue,
    private val blacklistRepository: BlacklistRepository) {
    private val playlistLoadLock = Mutex()
    private var activePlaylistLoad: Any? = null

    suspend fun playAlbum(
        albumId: String,
        shuffle: Boolean = false,
        displayed: List<MetadataTrack>? = null,
        nextPage: PaginationStrategy? = null
    ) {
        if (!shuffle && audioPlayerQueue.isAlbumPlaying(albumId)) {
            when (audioPlayer.playerStateFlow.value) {
                PlayerState.PLAYING -> { audioPlayer.pause(); return }
                PlayerState.PAUSED -> { audioPlayer.play(); return }
                else -> Unit
            }
        }
        val tracks = fetchAllAlbumTracks(albumId, displayed, nextPage, explicitPlay = true)
        val entries = if (shuffle) tracks.shuffled() else tracks
        if (entries.isNotEmpty()) {
            audioPlayerQueue.load(
                entries = entries,
                autoPlay = true,
                startPosition = 0,
                collectionEntry = QueueCollectionEntry.Album(albumId))
        }
    }

    suspend fun addAlbumToQueue(albumId: String) {
        val entries = fetchAllAlbumTracks(albumId)
        if (entries.isNotEmpty()) {
            audioPlayerQueue.addAllToQueue(
                entries,
                collectionEntry = QueueCollectionEntry.Album(albumId))
        }
    }

    suspend fun playAlbumNext(albumId: String) {
        val entries = fetchAllAlbumTracks(albumId)
        if (entries.isNotEmpty()) {
            audioPlayerQueue.addAllAfterCurrent(entries)
        }
    }

    suspend fun playAlbumFromTrack(albumId: String, track: MetadataTrack) {
        playSelectedTrack(fetchAllAlbumTracks(albumId), track, QueueCollectionEntry.Album(albumId))
    }

    suspend fun playPlaylist(playlistId: String, shuffle: Boolean = false) {
        if (!shuffle && audioPlayerQueue.isPlaylistPlaying(playlistId)) {
            when (audioPlayer.playerStateFlow.value) {
                PlayerState.PLAYING -> return
                PlayerState.PAUSED -> { audioPlayer.play(); return }
                else -> Unit
            }
        }
        if (!shuffle) {
            val blockedTracks = blacklistRepository.getTracksSnapshot().map { it.id }.toSet()
            val blockedArtists = blacklistRepository.getArtistsSnapshot().map { it.id }.toSet()
            val visited = mutableSetOf<PaginationStrategy>()
            var cursor: PaginationStrategy? = null
            do {
                val page = playlistRepository.getPlaylistTracks(playlistId, cursor) ?: return
                val first = page.items.firstOrNull { !isTrackBlacklisted(it, blockedTracks, blockedArtists) }
                if (first != null) {
                    playPlaylistFromTrack(playlistId, first, page.items, page.nextPagination)
                    return
                }
                cursor = page.nextPagination
            } while (cursor != null && visited.add(cursor))
            return
        }
        val entries = fetchAllPlaylistTracks(playlistId).shuffled()
        if (entries.isNotEmpty()) {
            audioPlayerQueue.load(
                entries = entries,
                autoPlay = true,
                startPosition = 0,
                collectionEntry = QueueCollectionEntry.Playlist(playlistId))
        }
    }

    suspend fun addPlaylistToQueue(playlistId: String) {
        val entries = fetchAllPlaylistTracks(playlistId)
        if (entries.isNotEmpty()) {
            audioPlayerQueue.addAllToQueue(
                entries,
                collectionEntry = QueueCollectionEntry.Playlist(playlistId))
        }
    }

    suspend fun playPlaylistNext(playlistId: String) {
        val entries = fetchAllPlaylistTracks(playlistId)
        if (entries.isNotEmpty()) {
            audioPlayerQueue.addAllAfterCurrent(entries)
        }
    }

    suspend fun playPlaylistFromTrack(
        playlistId: String,
        track: MetadataTrack,
        displayed: List<MetadataTrack>?,
        nextPage: PaginationStrategy?
    ) {
        val collection = QueueCollectionEntry.Playlist(playlistId)
        val blockedTracks = blacklistRepository.getTracksSnapshot().map { it.id }.toSet()
        val blockedArtists = blacklistRepository.getArtistsSnapshot().map { it.id }.toSet()
        fun entries(tracks: List<MetadataTrack>) = tracks.filterNot {
            isTrackBlacklisted(it, blockedTracks, blockedArtists)
        }.map { QueueEntry.StreamingTrack(track = it, url = "") }

        // An explicit tap can play even an item excluded from automatic playback.
        val visible = displayed.orEmpty()
        val selected = visible.indexOfFirst { it.matchesTrack(track) }
        val before = entries(if (selected < 0) visible else visible.take(selected))
        val initial = before + QueueEntry.StreamingTrack(track, url = "") +
            entries(if (selected < 0) emptyList() else visible.drop(selected + 1))
        val load = Any()
        playlistLoadLock.withLock {
            activePlaylistLoad = load
            audioPlayerQueue.load(initial, autoPlay = true, startPosition = before.size, collectionEntry = collection)
        }

        var cursor = nextPage
        val visited = mutableSetOf<PaginationStrategy>()
        var expected: List<QueueEntry> = initial
        while (cursor != null && visited.add(cursor)) {
            val page = playlistRepository.getPlaylistTracks(playlistId, cursor) ?: break
            val more = entries(page.items)
            playlistLoadLock.withLock {
                if (activePlaylistLoad !== load || audioPlayerQueue.getCurrentCollectionEntry() != collection ||
                    audioPlayerQueue.getQueue() != expected) return
                audioPlayerQueue.addAllToQueue(more, collection)
            }
            expected = expected + more
            cursor = page.nextPagination
        }
    }

    suspend fun playSavedTracks(shuffle: Boolean = false) {
        if (!shuffle && audioPlayerQueue.isSavedTracksPlaying()) {
            when (audioPlayer.playerStateFlow.value) {
                PlayerState.PLAYING -> return
                PlayerState.PAUSED -> { audioPlayer.play(); return }
                else -> Unit
            }
        }
        val entries = fetchAllSavedTracks().let { if (shuffle) it.shuffled() else it }
        if (entries.isNotEmpty()) {
            audioPlayerQueue.load(
                entries = entries,
                autoPlay = true,
                startPosition = 0,
                collectionEntry = QueueCollectionEntry.SavedTracks)
        }
    }

    suspend fun playArtistTopTracks(artistId: String) {
        val entries = fetchArtistTopTracks(artistId)
        if (entries.isNotEmpty()) {
            audioPlayerQueue.load(
                entries = entries,
                autoPlay = true,
                startPosition = 0,
                collectionEntry = null)
        }
    }

    suspend fun playArtistTopTracksFromTrack(artistId: String, track: MetadataTrack, displayed: List<MetadataTrack>? = null) {
        val entries = fetchArtistTopTracks(artistId, displayed, track)
        if (entries.isEmpty()) return

        when (val start = planStartFromTrack(audioPlayerQueue.getQueue(), entries, track)) {
            StartFromTrack.Missing -> return
            is StartFromTrack.Jump -> audioPlayerQueue.jumpTo(start.index)
            is StartFromTrack.Load -> audioPlayerQueue.load(
                entries = entries,
                autoPlay = true,
                startPosition = start.startPosition,
                collectionEntry = null)
        }
    }

    suspend fun addArtistTopTracksToQueue(artistId: String) {
        val entries = fetchArtistTopTracks(artistId)
        if (entries.isNotEmpty()) {
            audioPlayerQueue.addAllToQueue(entries)
        }
    }

    suspend fun playArtistTopTracksNext(artistId: String) {
        val entries = fetchArtistTopTracks(artistId)
        if (entries.isNotEmpty()) {
            audioPlayerQueue.addAllAfterCurrent(entries)
        }
    }

    suspend fun addSavedTracksToQueue() {
        val entries = fetchAllSavedTracks()
        if (entries.isNotEmpty()) {
            audioPlayerQueue.addAllToQueue(
                entries,
                collectionEntry = QueueCollectionEntry.SavedTracks)
        }
    }

    suspend fun playSavedTracksFromTrack(track: MetadataTrack) {
        playSelectedTrack(fetchAllSavedTracks(), track, QueueCollectionEntry.SavedTracks)
    }

    private suspend fun playSelectedTrack(
        entries: List<QueueEntry>,
        track: MetadataTrack,
        collection: QueueCollectionEntry
    ) {
        val index = entries.indexOfFirst { entry ->
            (entry as? QueueEntry.StreamingTrack)?.track?.matchesTrack(track) == true
        }
        audioPlayerQueue.load(
            entries = if (index >= 0) entries else listOf(QueueEntry.StreamingTrack(track, url = "")) + entries,
            autoPlay = true,
            startPosition = index.coerceAtLeast(0),
            collectionEntry = collection)
    }

    private suspend fun fetchAllAlbumTracks(
        albumId: String,
        displayed: List<MetadataTrack>? = null,
        nextPage: PaginationStrategy? = null,
        explicitPlay: Boolean = false
    ): List<QueueEntry> {
        val allTracks = displayed.orEmpty().toMutableList()
        var cursor = nextPage
        if (allTracks.isEmpty()) {
            val first = albumRepository.getAlbumTracks(albumId)
            first?.items?.let(allTracks::addAll)
            cursor = first?.nextPagination
        }
        val visited = mutableSetOf<PaginationStrategy>()
        while (cursor != null && visited.add(cursor)) {
            val page = albumRepository.getAlbumTracks(albumId, cursor) ?: break
            allTracks.addAll(page.items)
            cursor = page.nextPagination
        }

        val blacklistedTrackIds = blacklistRepository.getTracksSnapshot().map { it.id }.toSet()
        val blacklistedArtistIds = blacklistRepository.getArtistsSnapshot().map { it.id }.toSet()

        val filteredTracks = allTracks.filter { track ->
            !isTrackBlacklisted(track, blacklistedTrackIds, blacklistedArtistIds)
        }
        val playable = if (explicitPlay && filteredTracks.isEmpty()) allTracks else filteredTracks
        return playable.map { track ->
            QueueEntry.StreamingTrack(track = track, url = "")
        }
    }

    private suspend fun fetchAllPlaylistTracks(playlistId: String): List<QueueEntry> {
        val allTracks = mutableListOf<MetadataTrack>()
        var pagination = playlistRepository.getPlaylistTracks(playlistId)
        pagination?.items?.let { allTracks.addAll(it) }

        val visited = mutableSetOf<PaginationStrategy>()
        while (true) {
            val next = pagination?.nextPagination ?: break
            if (!visited.add(next)) break
            pagination = playlistRepository.getPlaylistTracks(playlistId, next)
            pagination?.items?.let { allTracks.addAll(it) }
        }

        val blacklistedTracks = blacklistRepository.getTracksSnapshot()
        val blacklistedArtists = blacklistRepository.getArtistsSnapshot()
        val blacklistedTrackIds = blacklistedTracks.map { it.id }.toSet()
        val blacklistedArtistIds = blacklistedArtists.map { it.id }.toSet()

        val filteredTracks = allTracks.filter { track ->
            !isTrackBlacklisted(track, blacklistedTrackIds, blacklistedArtistIds)
        }
        
        return filteredTracks.map { track ->
            QueueEntry.StreamingTrack(track = track, url = "")
        }
    }

    /**
     * Resolves the tracks of a collection without loading them into the local
     * queue — used to suggest a collection into a jam session from a guest.
     */
    suspend fun resolveCollectionTracks(type: RemoteCollectionType, id: String): List<MetadataTrack> =
        when (type) {
            RemoteCollectionType.Playlist -> fetchAllPlaylistTracks(id).asTracks()
            RemoteCollectionType.Album -> fetchAllAlbumTracks(id).asTracks()
            RemoteCollectionType.ArtistTopTracks -> fetchArtistTopTracks(id).asTracks()
            RemoteCollectionType.SavedTracks -> fetchAllSavedTracks().asTracks()
        }

    private fun List<QueueEntry>.asTracks(): List<MetadataTrack> =
        mapNotNull { (it as? QueueEntry.StreamingTrack)?.track }

    private suspend fun fetchAllSavedTracks(): List<QueueEntry> {
        val allTracks = mutableListOf<MetadataTrack>()
        var pagination = savedTracksRepository.getSavedTracks()
        pagination?.items?.let { allTracks.addAll(it) }

        val visited = mutableSetOf<PaginationStrategy>()
        while (true) {
            val next = pagination?.nextPagination ?: break
            if (!visited.add(next)) break
            pagination = savedTracksRepository.getSavedTracks(next)
            pagination?.items?.let { allTracks.addAll(it) }
        }

        val blacklistedTrackIds = blacklistRepository.getTracksSnapshot().map { it.id }.toSet()
        val blacklistedArtistIds = blacklistRepository.getArtistsSnapshot().map { it.id }.toSet()

        val filteredTracks = allTracks.filter { track ->
            !isTrackBlacklisted(track, blacklistedTrackIds, blacklistedArtistIds)
        }
        return filteredTracks.map { track ->
            QueueEntry.StreamingTrack(track = track, url = "")
        }
    }

    private suspend fun fetchArtistTopTracks(artistId: String, displayed: List<MetadataTrack>? = null, selected: MetadataTrack? = null): List<QueueEntry> {
        val tracks = displayed ?: artistRepository.topTracks(artistId).orEmpty()
        val blacklistedTrackIds = blacklistRepository.getTracksSnapshot().map { it.id }.toSet()
        val blacklistedArtistIds = blacklistRepository.getArtistsSnapshot().map { it.id }.toSet()
        return tracks
            .filter { track -> selected?.matchesTrack(track) == true || !isTrackBlacklisted(track, blacklistedTrackIds, blacklistedArtistIds) }
            .map { track -> QueueEntry.StreamingTrack(track = track, url = "") }
    }

    private fun isTrackBlacklisted(
        track: MetadataTrack,
        blacklistedTrackIds: Set<String>,
        blacklistedArtistIds: Set<String>): Boolean {
        return track.id in blacklistedTrackIds || track.artists.any { it.id in blacklistedArtistIds }
    }
}

internal sealed interface StartFromTrack {
    data object Missing : StartFromTrack
    /** The queue already holds this list: just jump to the tapped track. */
    data class Jump(val index: Int) : StartFromTrack
    /** Load the list and start at the tapped track. */
    data class Load(val startPosition: Int) : StartFromTrack
}

/**
 * Where to start when [track] is tapped in a list of [entries] that has no collection entry
 * (e.g. an artist's top tracks). The queue only counts as "already this list" when it holds
 * exactly the same tracks in the same order; otherwise a matching track that happens to be in
 * some other playlist would be jumped to inside that playlist. A track not found in [entries]
 * is skipped.
 */
internal fun planStartFromTrack(
    queue: List<QueueEntry>,
    entries: List<QueueEntry>,
    track: MetadataTrack): StartFromTrack {
    val startPosition = entries.indexOfFirst { it.streamingTrack?.matchesTrack(track) == true }
    if (startPosition < 0) return StartFromTrack.Missing
    val isSameQueue = queue.size == entries.size && queue.zip(entries).all { (queued, entry) ->
        val queuedTrack = queued.streamingTrack
        val entryTrack = entry.streamingTrack
        queuedTrack != null && entryTrack != null && queuedTrack.matchesTrack(entryTrack)
    }
    return if (isSameQueue) StartFromTrack.Jump(startPosition) else StartFromTrack.Load(startPosition)
}

private val QueueEntry.streamingTrack: MetadataTrack?
    get() = (this as? QueueEntry.StreamingTrack)?.track

private fun MetadataTrack.matchesTrack(other: MetadataTrack): Boolean {
    if (id.isNotBlank() && other.id.isNotBlank()) {
        return id == other.id
    }

    return title == other.title &&
            durationMs == other.durationMs &&
            album?.id == other.album?.id &&
            artists.map { it.id.ifBlank { it.name } } == other.artists.map { it.id.ifBlank { it.name } }
}
