@file:OptIn(kotlinx.cinterop.ExperimentalForeignApi::class)

package org.spotube.spotube

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.koin.core.component.KoinComponent
import org.koin.core.component.inject
import org.spotube.spotube.core.audioplayer.*
import platform.Foundation.NSUserDefaults
import kotlin.time.Duration.Companion.milliseconds

object PodcastPlayback : KoinComponent {
    private val queue by inject<AudioPlayerQueue>()
    private val player by inject<AudioPlayerInterface>()
    private val defaults = NSUserDefaults.standardUserDefaults
    private val scope = CoroutineScope(Dispatchers.Main + SupervisorJob())
    private val lock = Mutex()
    private var progress: Job? = null

    @Throws(Exception::class)
    suspend fun start(episodeKey: String, url: String, title: String, show: String, durationMs: Long) {
        require(url.startsWith("https://", ignoreCase = true))
        withContext(Dispatchers.Main) {
            lock.withLock {
                progress?.cancel()
                val key = "podcast.progress.$episodeKey"
                val resume = defaults.integerForKey(key)
                val entry = QueueEntry.LocalTrack(title, listOf(show), durationMs, show, url = url)
                queue.load(listOf(entry), autoPlay = false)
                if (resume > 0) player.seekTo(resume.milliseconds)
                player.play()
                progress = scope.launch {
                    launch {
                        var lastBucket = resume / 5000
                        player.positionFlow.collect { position ->
                            val ms = position.inWholeMilliseconds
                            if (player.currentMediaItemFlow.value?.url == url && ms / 5000 != lastBucket) {
                                defaults.setInteger(ms, forKey = key)
                                lastBucket = ms / 5000
                            }
                        }
                    }
                    launch {
                        player.completionFlow.collect {
                            if (player.currentMediaItemFlow.value?.url == url) defaults.removeObjectForKey(key)
                        }
                    }
                }
            }
        }
    }
}
