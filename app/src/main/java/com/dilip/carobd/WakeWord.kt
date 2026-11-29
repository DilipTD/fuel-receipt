package com.dilip.carobd

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer

/**
 * Hands-free "Hi Vittu": while the drive service runs, the phone's own speech recogniser listens in short rounds for the wake phrase.
 * "Hi Vittu, report pothole" works in one sentence; "Hi Vittu" alone gives a short beep and then listens for the command.
 * No audio is stored or sent by the app. Depending on the phone the recogniser works offline or through the phone maker's speech service.
 */
object WakeWord {
    private val h = Handler(Looper.getMainLooper())
    private var rec: SpeechRecognizer? = null
    private var app: Context? = null
    @Volatile var on = false
    @Volatile private var commandMode = false
    @Volatile private var pausedUntil = 0L
    @Volatile var lastHeard = ""

    private val wake = Regex("""\b(hi|hey|hai|hello|ok|okay)[\s,]*(vittu|vitu|vittoo|vithu|vitthu|vitoo|vithoo|victor|bittu|wittu|vidhu|vettu)\b""")

    fun find(text: String): String? {
        val t = text.lowercase().replace(Regex("[^a-z0-9\\s,]"), " ")
        val m = wake.find(t) ?: return null
        return t.substring(m.range.last + 1).trim(' ', ',')
    }

    /** Called when the drive service starts or the setting changes. Does nothing unless the option is on, the microphone is allowed and Pro is active. */
    fun start(ctx: Context) {
        if (on || !Prefs.wakeWord || !Pro.isPro()) return
        if (ctx.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) return
        if (!SpeechRecognizer.isRecognitionAvailable(ctx)) return
        app = ctx.applicationContext; on = true
        try { Gps.start(ctx) } catch (_: Throwable) {}
        h.post { listen() }
    }

    fun stop() { on = false; commandMode = false; h.post { destroy() } }

    /** The manual voice button needs the microphone: give it way for a moment. */
    fun pauseFor(ms: Long) { pausedUntil = System.currentTimeMillis() + ms; h.post { destroy() } }

    private fun destroy() { try { rec?.destroy() } catch (_: Throwable) {}; rec = null }

    private fun retry(ms: Long) { if (on) h.postDelayed({ listen() }, ms) }

    private fun listen() {
        if (!on) return
        val c = app ?: return
        val wait = pausedUntil - System.currentTimeMillis()
        if (wait > 0 || VoiceCmd.listening) { retry(maxOf(wait, 1500L)); return }
        destroy()
        try {
            val r = SpeechRecognizer.createSpeechRecognizer(c); rec = r
            r.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(p: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(v: Float) {}
                override fun onBufferReceived(b: ByteArray?) {}
                override fun onEndOfSpeech() {}
                override fun onError(e: Int) {
                    if (commandMode) { commandMode = false; say("I did not hear a command") }
                    retry(if (e == SpeechRecognizer.ERROR_NO_MATCH || e == SpeechRecognizer.ERROR_SPEECH_TIMEOUT) 300L else 2500L)
                }
                override fun onResults(b: Bundle?) {
                    val list = b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION).orEmpty()
                    if (commandMode) {
                        commandMode = false
                        var reply = "I did not hear a command"
                        if (list.isNotEmpty()) {
                            reply = VoiceCmd.handle(list[0])
                            if (reply.startsWith("I did not understand")) list.drop(1).firstNotNullOfOrNull { t -> VoiceCmd.handle(t).takeIf { !it.startsWith("I did not understand") } }?.let { reply = it }
                        }
                        say(reply); retry(700); return
                    }
                    for (t in list) {
                        val rest = find(t) ?: continue
                        lastHeard = t
                        if (rest.isNotBlank()) { say(VoiceCmd.handle(rest)); retry(700) }
                        else { beep(); commandMode = true; retry(250) }
                        return
                    }
                    retry(150)
                }
                override fun onPartialResults(b: Bundle?) {}
                override fun onEvent(t: Int, b: Bundle?) {}
            })
            r.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 5)
                putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, false)
            })
        } catch (_: Throwable) { retry(4000) }
    }

    private fun beep() { try { ToneGenerator(AudioManager.STREAM_NOTIFICATION, 80).startTone(ToneGenerator.TONE_PROP_ACK, 160) } catch (_: Throwable) {} }

    private fun say(msg: String) { try { Alerts.announce("wake-${System.currentTimeMillis() / 1500}", msg, 0) } catch (_: Throwable) {} }
}
