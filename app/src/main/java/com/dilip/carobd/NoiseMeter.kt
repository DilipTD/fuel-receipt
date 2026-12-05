package com.dilip.carobd

import android.Manifest
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import kotlin.math.log10
import kotlin.math.sqrt

/*
 * FILE: NoiseMeter.kt
 * WHAT: Cabin noise level during a drive. Measures only the loudness (dB) of a short sample every few
 *       seconds while a trip is recording; no sound is saved or sent. Stored in the track under key ALT/NOISE.
 */
object TrackKeys {
    const val ALT = 0xFFA1   // GPS altitude in metres
    const val NOISE = 0xFFA2 // noise level in dB (relative to the phone's microphone scale)
}

object NoiseMeter {
    @Volatile var db: Double? = null
    @Volatile private var at = 0L
    @Volatile private var on = false
    private var thread: Thread? = null

    fun latest(now: Long): Double? = if (now - at < 12_000) db else null

    /** Call every second while a trip is recording; starts/stops the sampling thread. */
    fun setActive(want: Boolean) {
        on = want
        if (want && thread?.isAlive != true) {
            if (ObdManager.app.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) return
            thread = Thread { loop() }.apply { isDaemon = true; start() }
        }
    }

    private fun loop() {
        val rate = 16000
        val buf = ShortArray(rate / 4)
        val min = AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        while (on) {
            try {
                val r = AudioRecord(MediaRecorder.AudioSource.MIC, rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(min, buf.size * 2))
                if (r.state == AudioRecord.STATE_INITIALIZED) {
                    r.startRecording()
                    val n = r.read(buf, 0, buf.size)
                    r.stop()
                    if (n > 0) {
                        var s = 0.0
                        for (i in 0 until n) s += buf[i].toDouble() * buf[i]
                        val rms = sqrt(s / n) / 32768.0
                        db = (20 * log10(maxOf(rms, 1e-5)) + 90).coerceIn(20.0, 120.0)
                        at = System.currentTimeMillis()
                    }
                }
                r.release()
            } catch (_: Throwable) {}
            try { Thread.sleep(5000) } catch (_: InterruptedException) {}
        }
    }
}
