package com.harish.homeflix

import android.app.Activity
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/**
 * Small still pictures of the playing video for the seek bar. Reads only the
 * nearest key frame, away from the player, so playback is never disturbed.
 */
class SeekPreview(private val activity: Activity, messenger: BinaryMessenger) {
    private val worker = Executors.newSingleThreadExecutor()
    private var retriever: MediaMetadataRetriever? = null // Only used on [worker].

    init {
        MethodChannel(messenger, "com.harish.homeflix/preview").setMethodCallHandler { call, result ->
            when (call.method) {
                "open" -> run(result) { open(call.argument<String>("url")!!) }
                "frame" -> run(result) { frame(call.argument<Number>("ms")!!.toLong()) }
                "close" -> run(result) { close() }
                else -> result.notImplemented()
            }
        }
    }

    private fun run(result: MethodChannel.Result, work: () -> Any?) {
        if (worker.isShutdown) return result.success(null)
        worker.execute {
            // No picture is fine: the seek bar then shows only the time.
            val value = try {
                work()
            } catch (_: Exception) {
                null
            } catch (_: OutOfMemoryError) {
                null
            }
            activity.runOnUiThread { result.success(value) }
        }
    }

    private fun open(url: String): Boolean {
        close()
        val next = MediaMetadataRetriever()
        try {
            next.setDataSource(url, emptyMap())
        } catch (e: Exception) {
            next.release()
            throw e
        }
        retriever = next
        return true
    }

    private fun frame(ms: Long): ByteArray? {
        val source = retriever ?: return null
        val option = MediaMetadataRetriever.OPTION_CLOSEST_SYNC
        val bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            source.getScaledFrameAtTime(ms * 1000, option, WIDTH, WIDTH)
        } else {
            source.getFrameAtTime(ms * 1000, option)?.let {
                Bitmap.createScaledBitmap(it, WIDTH, WIDTH * it.height / it.width, true)
            }
        } ?: return null
        return ByteArrayOutputStream().also {
            bitmap.compress(Bitmap.CompressFormat.JPEG, 75, it)
            bitmap.recycle()
        }.toByteArray()
    }

    private fun close() {
        retriever?.release()
        retriever = null
    }

    fun dispose() {
        if (worker.isShutdown) return
        worker.execute { runCatching { close() } }
        worker.shutdown()
    }

    private companion object {
        const val WIDTH = 320
    }
}
