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

    private val greet = setOf("hi", "hii", "hey", "hay", "hai", "high", "hello", "ok", "okay", "o", "hi,")
    private val names = setOf("vittu", "vitu", "vittoo", "vithu", "vitthu", "vitoo", "vithoo", "victor", "bittu", "wittu", "vidhu", "vettu", "veetu", "veetoo", "weetu", "witu",
        "wetu", "bitu", "betu", "vito", "vitto", "vidu", "vittoh", "bhittu", "bhitu", "fitu", "fittu", "vitto", "vithu", "vishu", "vistu")

    private fun lev(a: String, b: String): Int {
        var p = IntArray(b.length + 1) { it }
        for (i in 1..a.length) { val c = IntArray(b.length + 1); c[0] = i
            for (j in 1..b.length) c[j] = minOf(p[j] + 1, c[j - 1] + 1, p[j - 1] + if (a[i - 1] == b[j - 1]) 0 else 1)
            p = c }
        return p[b.length]
    }
    private fun isName(w: String) = w in names || (w.length in 3..8 && w[0] in "vbwf" && minOf(lev(w, "vittu"), lev(w, "vitu")) <= 1)

    /** Returns the words spoken after the wake phrase ("" if nothing), or null when the phrase is not in the text. */
    fun find(text: String): String? {
        val words = text.lowercase().replace(Regex("[^a-z0-9\\s]"), " ").split(Regex("\\s+")).filter { it.isNotEmpty() }
        for (i in words.indices) {
            val w = words[i]
            val nameAt = when {
                isName(w) && (i == 0 || words[i - 1] in greet || w in names) -> i
                else -> -1
            }
            val two = if (nameAt < 0 && i + 1 < words.size && (w in greet) && isName(words[i] + words[i + 1])) i + 1 else -1   // "hi vi tu"
            val at = if (nameAt >= 0) nameAt else if (w in greet && i + 1 < words.size && isName(words[i + 1])) i + 1 else two
            if (at >= 0) return words.drop(at + 1).joinToString(" ")
        }
        return null
    }

    @Volatile var status = "Off"
    @Volatile private var offline = true

    private fun errName(e: Int) = when (e) {
        SpeechRecognizer.ERROR_NO_MATCH -> "nothing recognised"; SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "silence"
        SpeechRecognizer.ERROR_AUDIO -> "audio problem"; SpeechRecognizer.ERROR_CLIENT -> "client"; SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "no microphone permission"
        SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "no internet for the speech service"
        SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "recogniser busy"; SpeechRecognizer.ERROR_SERVER -> "speech service error"
        12, 13 -> "language not available offline (switching to online)"; else -> "code $e"
    }

    /** One-time check for the Permissions page: listens for ~6 s and reports what the phone heard. */
    fun test(ctx: Context, cb: (String) -> Unit) {
        if (ctx.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) { cb("Microphone permission is off"); return }
        if (!SpeechRecognizer.isRecognitionAvailable(ctx)) { cb("This phone has no speech recogniser"); return }
        pauseFor(12_000)
        h.postDelayed({
            try {
                val r = SpeechRecognizer.createSpeechRecognizer(ctx.applicationContext)
                var done = false
                fun fin(m: String) { if (!done) { done = true; try { r.destroy() } catch (_: Throwable) {}; cb(m) } }
                r.setRecognitionListener(object : RecognitionListener {
                    override fun onReadyForSpeech(p: Bundle?) { cb("Listening… say \"Hi Vittu\" now") }
                    override fun onBeginningOfSpeech() {}
                    override fun onRmsChanged(v: Float) {}
                    override fun onBufferReceived(b: ByteArray?) {}
                    override fun onEndOfSpeech() {}
                    override fun onError(e: Int) { fin("Heard nothing usable: ${errName(e)}") }
                    override fun onResults(b: Bundle?) {
                        val l = b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION).orEmpty()
                        val hit = l.firstOrNull { find(it) != null }
                        fin(if (hit != null) "✔ Wake word recognised in: “$hit”" else "✘ Heard: " + (if (l.isEmpty()) "nothing" else l.take(3).joinToString(" | ") { "“$it”" }) + " – not recognised as Hi Vittu")
                    }
                    override fun onPartialResults(b: Bundle?) {}
                    override fun onEvent(t: Int, b: Bundle?) {}
                })
                r.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 5)
                })
            } catch (e: Throwable) { cb("Test failed: ${e.message}") }
        }, 400)
    }

    /** Called when the drive service starts or the setting changes. Does nothing unless the option is on, the microphone is allowed and Pro is active. */
    fun start(ctx: Context) {
        if (on) return
        if (!Prefs.wakeWord) { status = "Off"; return }
        if (!Pro.isPro()) { status = "Needs Pro"; return }
        if (ctx.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) { status = "Waiting for the microphone permission"; return }
        if (!SpeechRecognizer.isRecognitionAvailable(ctx)) { status = "This phone has no speech recogniser"; return }
        app = ctx.applicationContext; on = true; status = "Starting…"
        try { Gps.start(ctx) } catch (_: Throwable) {}
        h.post { listen() }
    }

    fun stop() { on = false; status = "Off"; commandMode = false; h.post { destroy() } }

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
                override fun onReadyForSpeech(p: Bundle?) { status = if (commandMode) "Listening for your command…" else "Listening for “Hi Vittu”" }
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(v: Float) {}
                override fun onBufferReceived(b: ByteArray?) {}
                override fun onEndOfSpeech() {}
                override fun onError(e: Int) {
                    if (e == 12 || e == 13) offline = false
                    if (e != SpeechRecognizer.ERROR_NO_MATCH && e != SpeechRecognizer.ERROR_SPEECH_TIMEOUT) status = "Problem: ${errName(e)}"
                    if (commandMode) {
                        if (System.currentTimeMillis() - wokeAt < 8000 && (e == SpeechRecognizer.ERROR_NO_MATCH || e == SpeechRecognizer.ERROR_SPEECH_TIMEOUT)) { retry(200); return }
                        commandMode = false; say("I did not hear a command")
                    }
                    retry(if (e == SpeechRecognizer.ERROR_NO_MATCH || e == SpeechRecognizer.ERROR_SPEECH_TIMEOUT) 300L else 2500L)
                }
                override fun onResults(b: Bundle?) {
                    val list = b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION).orEmpty()
                    if (list.isNotEmpty()) lastHeard = list[0]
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
                        if (rest.isNotBlank()) { say(VoiceCmd.handle(rest)); retry(700) }
                        else { commandMode = true; woke(); retry(350) }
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
                putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, offline)
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, false)
                if (commandMode) {
                    // give the driver time to answer after the beep
                    putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 2500L)
                    putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 2000L)
                    putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_MINIMUM_LENGTH_MILLIS, 2500L)
                }
            })
        } catch (_: Throwable) { retry(4000) }
    }

    private var tone: ToneGenerator? = null
    private fun beep() {
        try { if (tone == null) tone = ToneGenerator(AudioManager.STREAM_MUSIC, 90); tone?.startTone(ToneGenerator.TONE_PROP_ACK, 180) } catch (_: Throwable) {}
    }

    /** "Hi Vittu" heard without a command: beep, show it in the notification and on screen, then listen for the hazard. */
    private fun woke() {
        beep()
        status = "Woke up – listening for your command…"
        app?.let { c ->
            try { ObdService.update(c, AppInfo.NAME, "🎤 Hi! Say the hazard: pothole, speed breaker, school… or \"speed report\"") } catch (_: Throwable) {}
            h.post { try { android.widget.Toast.makeText(c, "🎤 Listening… say the hazard", android.widget.Toast.LENGTH_SHORT).show() } catch (_: Throwable) {} }
        }
        wokeAt = System.currentTimeMillis()
    }
    @Volatile var wokeAt = 0L

    private fun say(msg: String) { try { Alerts.reply(msg) } catch (_: Throwable) {} }
}
