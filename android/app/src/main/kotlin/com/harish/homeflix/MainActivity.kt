package com.harish.homeflix

import android.content.ActivityNotFoundException
import android.app.PictureInPictureParams
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Rational
import android.widget.Toast
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
    companion object {
        private const val SHARE_CHANNEL = "com.harish.homeflix/share"
        private const val UPDATER_CHANNEL = "com.harish.homeflix/updater"
        private const val PLAYER_CHANNEL = "com.harish.homeflix/player"
        private const val FILES_CHANNEL = "com.harish.homeflix/files"
        private const val PICK_FILE_REQUEST = 4107
        private const val MAX_FILE_BYTES = 2 * 1024 * 1024
        private const val KEY_PERMISSION_ASKED = "install_permission_asked"
        private const val KEY_PENDING_APK = "pending_apk"
        private const val KEY_PENDING_AT = "pending_at"
        private const val PENDING_INSTALL_MAX_AGE_MS = 15 * 60 * 1000L
    }

    private var pendingSharedText: String? = null
    private var shareChannel: MethodChannel? = null
    private var pendingFileResult: MethodChannel.Result? = null
    private var pendingSharedFile: Uri? = null
    private var playerChannel: MethodChannel? = null
    private var seekPreview: SeekPreview? = null
    private var voiceSearch: VoiceSearch? = null
    private var torrents: TorrentChannel? = null

    /** True while a video plays in the full-screen player on a phone. */
    private var pipWanted = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        extractSharedText(intent)?.let { pendingSharedText = it }
        pendingSharedFile = extractSharedFile(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        extractSharedText(intent)?.let { shared ->
            pendingSharedText = shared
            shareChannel?.invokeMethod("onSharedText", shared)
        }
        extractSharedFile(intent)?.let { uri ->
            readFile(uri) { file, _ -> file?.let { shareChannel?.invokeMethod("onSharedFile", it) } }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        shareChannel = MethodChannel(messenger, SHARE_CHANNEL)
        shareChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "consumeInitialSharedText" -> {
                    val text = pendingSharedText
                    pendingSharedText = null
                    result.success(text)
                }
                "consumeInitialSharedFile" -> {
                    val uri = pendingSharedFile
                    pendingSharedFile = null
                    if (uri == null) {
                        result.success(null)
                    } else {
                        readFile(uri) { file, _ -> result.success(file) }
                    }
                }
                else -> result.notImplemented()
            }
        }

        seekPreview = SeekPreview(this, messenger)
        voiceSearch = VoiceSearch(this, messenger)
        torrents = TorrentChannel(this, messenger)

        MethodChannel(messenger, FILES_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "pickFile") {
                pickFile(result)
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
                "needsInstallPermission" -> result.success(needsInstallPermission())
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

        playerChannel = MethodChannel(messenger, PLAYER_CHANNEL)
        playerChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "pipSupported" -> result.success(pipSupported())
                "setPipWanted" -> {
                    pipWanted = call.arguments == true && pipSupported()
                    if (pipSupported() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        setPictureInPictureParams(pipParams())
                    }
                    result.success(null)
                }
                "enterPip" -> result.success(enterPip())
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

    private fun pipSupported(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE) &&
            !packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)

    private fun pipParams(): PictureInPictureParams =
        PictureInPictureParams.Builder().setAspectRatio(Rational(16, 9)).apply {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) setAutoEnterEnabled(pipWanted)
        }.build()

    private fun enterPip(): Boolean = try {
        pipSupported() && enterPictureInPictureMode(pipParams())
    } catch (_: IllegalStateException) {
        false // Turned off for this app in Android settings.
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        // Android 12 and later do this on their own (setAutoEnterEnabled).
        if (pipWanted && Build.VERSION.SDK_INT < Build.VERSION_CODES.S) enterPip()
    }

    override fun onPictureInPictureModeChanged(inPip: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(inPip, newConfig)
        playerChannel?.invokeMethod("onPipChanged", inPip)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (voiceSearch?.onPermissionResult(requestCode, grantResults) == true) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onDestroy() {
        seekPreview?.dispose()
        voiceSearch?.dispose()
        torrents?.dispose()
        super.onDestroy()
    }

    private fun pickFile(result: MethodChannel.Result) {
        pendingFileResult?.success(null)
        pendingFileResult = result
        // Phones rarely know .srt or .torrent MIME types, so show every file; the app
        // checks the content after picking.
        val pick = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(pick, PICK_FILE_REQUEST)
        } catch (_: ActivityNotFoundException) {
            pendingFileResult = null
            result.error("NO_PICKER", "No file picker found on this device.", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (voiceSearch?.onActivityResult(requestCode, resultCode, data) == true) return
        if (requestCode != PICK_FILE_REQUEST) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pendingFileResult ?: return
        pendingFileResult = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        readFile(uri) { file, error ->
            if (file != null) {
                result.success(file)
            } else {
                result.error("READ_ERROR", error ?: "Could not read that file.", null)
            }
        }
    }

    /** Reads a small file off the main thread; [done] runs on the main thread. */
    private fun readFile(uri: Uri, done: (Map<String, Any?>?, String?) -> Unit) {
        Thread {
            try {
                val name = contentResolver.query(
                    uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null,
                )?.use { if (it.moveToFirst()) it.getString(0) else null }
                val bytes = contentResolver.openInputStream(uri)?.use { input ->
                    val out = ByteArrayOutputStream()
                    val buf = ByteArray(64 * 1024)
                    while (out.size() <= MAX_FILE_BYTES) {
                        val read = input.read(buf)
                        if (read < 0) break
                        out.write(buf, 0, read)
                    }
                    out.toByteArray()
                }
                runOnUiThread {
                    when {
                        bytes == null -> done(null, "Could not read that file.")
                        bytes.size > MAX_FILE_BYTES ->
                            done(null, "That file is too big. The limit is 2 MB.")
                        else -> done(mapOf("name" to name, "bytes" to bytes), null)
                    }
                }
            } catch (_: Exception) {
                runOnUiThread { done(null, "Could not read that file.") }
            }
        }.start()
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

    private val updaterPrefs
        get() = getSharedPreferences("updater", MODE_PRIVATE)

    private fun canInstallPackages(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            packageManager.canRequestPackageInstalls()

    /**
     * True only until the user has been sent to Settings once. Some TVs keep
     * reporting "not allowed" after the user allows it, so from then on the
     * system installer decides (it shows its own prompt when needed).
     */
    private fun needsInstallPermission(): Boolean =
        !canInstallPackages() && !updaterPrefs.getBoolean(KEY_PERMISSION_ASKED, false)

    private fun launchApkInstaller(file: File, result: MethodChannel.Result) {
        if (needsInstallPermission()) {
            // Saved to disk first: Android may restart the app as soon as the
            // user allows installs. onResume() picks the install up again.
            updaterPrefs.edit()
                .putBoolean(KEY_PERMISSION_ASKED, true)
                .putString(KEY_PENDING_APK, file.absolutePath)
                .putLong(KEY_PENDING_AT, System.currentTimeMillis())
                .commit()
            try {
                startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:$packageName"),
                    ),
                )
                result.success(true)
                return
            } catch (_: Exception) {
                // This TV has no such settings page; let the installer ask.
                clearPendingInstall()
            }
        }
        val error = openInstaller(file)
        if (error == null) {
            result.success(true)
        } else {
            result.error("INSTALL_ERROR", error, null)
        }
    }

    private fun clearPendingInstall() {
        updaterPrefs.edit().remove(KEY_PENDING_APK).remove(KEY_PENDING_AT).commit()
    }

    override fun onResume() {
        super.onResume()
        val path = updaterPrefs.getString(KEY_PENDING_APK, null) ?: return
        val age = System.currentTimeMillis() - updaterPrefs.getLong(KEY_PENDING_AT, 0)
        clearPendingInstall()
        val file = File(path)
        // Older than this, the user moved on; the next update check offers it.
        if (age !in 0..PENDING_INSTALL_MAX_AGE_MS || !file.exists()) return
        openInstaller(file)?.let { Toast.makeText(this, it, Toast.LENGTH_LONG).show() }
    }

    /** Opens Android's installer. Returns a message for the user on failure. */
    private fun openInstaller(file: File): String? = try {
        val apkUri = FileProvider.getUriForFile(
            this,
            "$packageName.ota_update_provider",
            file,
        )
        startActivity(
            Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(apkUri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            },
        )
        null
    } catch (_: ActivityNotFoundException) {
        "This device has no app installer."
    } catch (e: Exception) {
        e.message ?: "Could not open the installer."
    }

    /** A .torrent file opened with HomeFlix. */
    private fun extractSharedFile(intent: Intent?): Uri? =
        intent?.data?.takeIf { intent.action == Intent.ACTION_VIEW && it.scheme == "content" }

    private fun extractSharedText(intent: Intent?): String? {
        if (intent?.action == Intent.ACTION_VIEW && intent.data?.scheme == "magnet") {
            return intent.dataString
        }
        if (intent?.action != Intent.ACTION_SEND) return null
        if (intent.type != "text/plain") return null
        return intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()?.takeIf { it.isNotEmpty() }
    }
}
