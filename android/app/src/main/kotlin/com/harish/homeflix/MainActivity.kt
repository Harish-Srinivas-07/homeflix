package com.harish.homeflix

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
    companion object {
        private const val SHARE_CHANNEL = "com.harish.homeflix/share"
        private const val UPDATER_CHANNEL = "com.harish.homeflix/updater"
        private const val PLAYER_CHANNEL = "com.harish.homeflix/player"
    }

    private var pendingSharedText: String? = null
    private var shareChannel: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        extractSharedText(intent)?.let { pendingSharedText = it }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        extractSharedText(intent)?.let { shared ->
            pendingSharedText = shared
            shareChannel?.invokeMethod("onSharedText", shared)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        shareChannel = MethodChannel(messenger, SHARE_CHANNEL)
        shareChannel?.setMethodCallHandler { call, result ->
            if (call.method == "consumeInitialSharedText") {
                val text = pendingSharedText
                pendingSharedText = null
                result.success(text)
            } else {
                result.notImplemented()
            }
        }

        MethodChannel(messenger, UPDATER_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getUpdateDir" -> {
                    val dir = File(filesDir, "ota_update")
                    if (!dir.exists()) dir.mkdirs()
                    result.success(dir.absolutePath)
                }
                "installApk" -> {
                    val path = call.argument<String>("path")
                    val expectedSha256 = call.argument<String>("sha256")?.lowercase()
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing APK path.", null)
                        return@setMethodCallHandler
                    }
                    val file = File(path)
                    if (!file.exists()) {
                        result.error("FILE_MISSING", "Downloaded APK not found.", null)
                        return@setMethodCallHandler
                    }
                    Thread {
                        try {
                            if (!expectedSha256.isNullOrBlank()) {
                                val actual = computeSha256(file)
                                if (actual != expectedSha256) {
                                    file.delete()
                                    runOnUiThread {
                                        result.error(
                                            "CHECKSUM_ERROR",
                                            "APK checksum verification failed.",
                                            null,
                                        )
                                    }
                                    return@Thread
                                }
                            }
                            runOnUiThread {
                                launchApkInstaller(file, result)
                            }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error(
                                    "INSTALL_ERROR",
                                    e.message ?: "Failed to install update.",
                                    null,
                                )
                            }
                        }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, PLAYER_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "prepareDiskCache" -> {
                    Thread {
                        try {
                            val dir = File(cacheDir, "mpv_cache")
                            if (dir.exists()) {
                                dir.listFiles()?.forEach { it.deleteRecursively() }
                            } else {
                                dir.mkdirs()
                            }
                            val usableBytes = dir.usableSpace
                            runOnUiThread {
                                result.success(
                                    mapOf(
                                        "path" to dir.absolutePath,
                                        "usableBytes" to usableBytes,
                                    ),
                                )
                            }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.success(null)
                            }
                        }
                    }.start()
                }
                "clearDiskCache" -> {
                    Thread {
                        try {
                            val dir = File(cacheDir, "mpv_cache")
                            if (dir.exists()) {
                                dir.listFiles()?.forEach { it.deleteRecursively() }
                            }
                        } catch (_: Exception) {
                        }
                        runOnUiThread { result.success(true) }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun computeSha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        FileInputStream(file).use { input ->
            val buf = ByteArray(64 * 1024)
            while (true) {
                val read = input.read(buf)
                if (read <= 0) break
                digest.update(buf, 0, read)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun launchApkInstaller(file: File, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            val settingsIntent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName"),
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(settingsIntent)
            result.error(
                "PERMISSION_REQUIRED",
                "Allow 'Install unknown apps' for HomeFlix, then tap Update again.",
                null,
            )
            return
        }

        val apkUri = FileProvider.getUriForFile(
            this,
            "$packageName.ota_update_provider",
            file,
        )
        val installIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(apkUri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(installIntent)
        result.success(true)
    }

    private fun extractSharedText(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_SEND) return null
        if (intent.type != "text/plain") return null
        return intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()?.takeIf { it.isNotEmpty() }
    }
}
