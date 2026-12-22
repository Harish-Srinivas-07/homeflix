package com.harish.homeflix

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Speech to text through whatever the device offers: Android's own voice
 * dialog when there is one, otherwise the speech service (common on TVs).
 */
class VoiceSearch(private val activity: Activity, messenger: BinaryMessenger) {
    private var pending: MethodChannel.Result? = null
    private var recognizer: SpeechRecognizer? = null

    init {
        MethodChannel(messenger, "com.harish.homeflix/voice").setMethodCallHandler { call, result ->
            when (call.method) {
                "available" -> result.success(hasDialog() || hasService())
                "listen" -> listen(result)
                "cancel" -> {
                    finish(null)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun dialogIntent() = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).putExtra(
        RecognizerIntent.EXTRA_LANGUAGE_MODEL,
        RecognizerIntent.LANGUAGE_MODEL_WEB_SEARCH,
    )

    private fun hasDialog() = dialogIntent().resolveActivity(activity.packageManager) != null

    private fun hasService() = SpeechRecognizer.isRecognitionAvailable(activity)

    private fun listen(result: MethodChannel.Result) {
        finish(null)
        pending = result
        if (hasDialog()) {
            try {
                @Suppress("DEPRECATION")
                activity.startActivityForResult(dialogIntent(), REQUEST)
                return
            } catch (_: ActivityNotFoundException) {
                // Fall through to the speech service.
            } catch (_: SecurityException) {
            }
        }
        if (!hasService()) return fail("Voice search is not available on this device.")
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            startService()
        } else {
            activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQUEST)
        }
    }

    private fun startService() {
        val next = SpeechRecognizer.createSpeechRecognizer(activity)
        recognizer = next
        next.setRecognitionListener(object : RecognitionListener {
            override fun onResults(results: Bundle?) {
                if (recognizer === next) {
                    finish(
                        results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                            ?.firstOrNull(),
                    )
                }
            }

            override fun onError(error: Int) {
                if (recognizer !== next) return
                when (error) {
                    SpeechRecognizer.ERROR_NO_MATCH,
                    SpeechRecognizer.ERROR_SPEECH_TIMEOUT,
                    -> fail("Didn't catch that. Try again.")
                    SpeechRecognizer.ERROR_NETWORK,
                    SpeechRecognizer.ERROR_NETWORK_TIMEOUT,
                    -> fail("Voice search needs an internet connection.")
                    SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> fail(NO_MICROPHONE)
                    else -> fail("Voice search did not work. Try again.")
                }
            }

            override fun onReadyForSpeech(params: Bundle?) {}
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(rmsdB: Float) {}
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onPartialResults(partialResults: Bundle?) {}
            override fun onEvent(eventType: Int, params: Bundle?) {}
        })
        next.startListening(dialogIntent())
    }

    /** Returns true when the result belonged to voice search. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST) return false
        finish(
            data?.takeIf { resultCode == Activity.RESULT_OK }
                ?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
                ?.firstOrNull(),
        )
        return true
    }

    fun onPermissionResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != REQUEST) return false
        if (pending == null) return true
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            startService()
        } else {
            fail(NO_MICROPHONE)
        }
        return true
    }

    private fun finish(text: String?) {
        stop()
        pending?.success(text)
        pending = null
    }

    private fun fail(message: String) {
        stop()
        pending?.error("VOICE", message, null)
        pending = null
    }

    private fun stop() {
        val old = recognizer
        recognizer = null
        old?.destroy()
    }

    fun dispose() = finish(null)

    private companion object {
        const val REQUEST = 4108
        const val NO_MICROPHONE = "Allow the microphone for HomeFlix in Android settings."
    }
}
