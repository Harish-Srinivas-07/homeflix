package com.harish.homeflix

import android.app.Activity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** Connects [TorrentStreamer] to the app. All work runs off the main thread. */
class TorrentChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private val worker = Executors.newSingleThreadExecutor()
    private val root = File(activity.cacheDir, "torrents")
    private val streamer = TorrentStreamer(root, punch = HolePunch::punch)

    init {
        // Left over if the app was killed while playing.
        worker.execute { runCatching { streamer.clear() } }
        MethodChannel(messenger, "com.harish.homeflix/torrent").setMethodCallHandler { call, result ->
            when (call.method) {
                "open" -> run(result) {
                    streamer.open(call.argument<String>("magnet")!!)
                    null
                }
                "status" -> run(result) { status() }
                "stream" -> run(result) { streamer.stream(call.argument<Int>("index")!!) }
                "close" -> run(result) {
                    streamer.close()
                    null
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun status(): Map<String, Any?> {
        val now = streamer.status()
        return mapOf(
            "hasMetadata" to now.hasMetadata,
            "name" to now.name,
            "peers" to now.peers,
            "rate" to now.rate,
            "error" to now.error,
            "usableBytes" to root.usableSpace,
            "files" to now.files.map {
                mapOf("index" to it.index, "name" to it.name, "size" to it.size, "needed" to it.needed)
            },
        )
    }

    private fun run(result: MethodChannel.Result, work: () -> Any?) {
        if (worker.isShutdown) return result.success(null)
        worker.execute {
            try {
                val value = work()
                activity.runOnUiThread { result.success(value) }
            } catch (_: LinkageError) {
                activity.runOnUiThread {
                    result.error("TORRENT", "Torrents are not supported on this device.", null)
                }
            } catch (e: Exception) {
                val message = e.message ?: "The torrent could not be played."
                activity.runOnUiThread { result.error("TORRENT", message, null) }
            }
        }
    }

    fun dispose() {
        if (worker.isShutdown) return
        worker.execute { runCatching { streamer.close() } }
        worker.shutdown()
    }
}
