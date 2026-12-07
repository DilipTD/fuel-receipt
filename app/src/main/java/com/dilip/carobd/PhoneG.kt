package com.dilip.carobd

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import kotlin.math.abs
import kotlin.math.acos
import kotlin.math.sqrt

/**
 * G-meter from the phone's own accelerometer, with the mounting learned by itself.
 *  - Gravity is the slow average of the accelerometer; what is left is the car's acceleration, taken on the flat plane (gravity removed).
 *  - The forward direction is learned while driving: whenever the speed-based acceleration is clear (> 0.08 g), the phone's flat
 *    acceleration is added up, weighted by it, so the sum points forward however the phone sits in the holder.
 *  - If the phone is moved (gravity direction jumps more than 25 degrees) the learning starts again.
 *  - The learned mounting is saved, so the G-meter works from the first second next time.
 * Only runs while the Smart gauges page is open. Until the mounting is learned the speed-based values are used.
 */
object PhoneG : SensorEventListener {
    @Volatile var longG = 0.0
    @Volatile var latG = 0.0
    @Volatile var learned = false
    private var sm: SensorManager? = null
    private var on = false
    private val g = DoubleArray(3)          // gravity (points up)
    private var gInit = false
    private val f = DoubleArray(3)          // summed forward direction
    private var n = 0
    private val gRef = DoubleArray(3)
    private var lastSave = 0L

    private fun dot(a: DoubleArray, b: DoubleArray) = a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
    private fun len(a: DoubleArray) = sqrt(dot(a, a))

    fun start(ctx: Context) {
        if (on) return
        val m = ctx.getSystemService(Context.SENSOR_SERVICE) as? SensorManager ?: return
        val s = m.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) ?: return
        sm = m; on = true
        load()
        m.registerListener(this, s, SensorManager.SENSOR_DELAY_GAME)   // about 50 Hz is plenty; not the fastest rate
    }

    fun stop() {
        if (!on) return
        sm?.unregisterListener(this); on = false; gInit = false
        save()
    }

    private fun load() {
        val p = Prefs.gMount.split(",").mapNotNull { it.toDoubleOrNull() }
        if (p.size == 7) { for (i in 0..2) { f[i] = p[i]; gRef[i] = p[4 + i] }; n = p[3].toInt() } else { f.fill(0.0); n = 0; gRef.fill(0.0) }
        learned = n >= 60
    }

    private fun save() {
        if (n == 0) return
        Prefs.gMount = listOf(f[0], f[1], f[2], n.toDouble(), gRef[0], gRef[1], gRef[2]).joinToString(",")
    }

    override fun onAccuracyChanged(s: Sensor?, a: Int) {}

    override fun onSensorChanged(e: SensorEvent) {
        val a = doubleArrayOf(e.values[0].toDouble(), e.values[1].toDouble(), e.values[2].toDouble())
        if (!gInit) { for (i in 0..2) g[i] = a[i]; gInit = true } else for (i in 0..2) g[i] = g[i] * 0.95 + a[i] * 0.05
        val gl = len(g); if (gl < 5.0) return
        val u = doubleArrayOf(g[0] / gl, g[1] / gl, g[2] / gl)
        // phone moved in its holder: learn again
        if (len(gRef) > 0.5) {
            val c = (dot(u, gRef) / len(gRef)).coerceIn(-1.0, 1.0)
            if (acos(c) > Math.toRadians(25.0)) { f.fill(0.0); n = 0; learned = false; for (i in 0..2) gRef[i] = u[i] }
        } else for (i in 0..2) gRef[i] = u[i]
        // flat-plane acceleration without gravity
        val lin = doubleArrayOf(a[0] - g[0], a[1] - g[1], a[2] - g[2])
        val up = dot(lin, u)
        val h = doubleArrayOf(lin[0] - up * u[0], lin[1] - up * u[1], lin[2] - up * u[2])
        // learn the forward direction against the speed-based acceleration
        val ref = ObdManager.engine.liveAccelG
        val spd = ObdManager.values[0x0D] ?: 0.0
        if (abs(ref) > 0.08 && spd > 5.0) {
            for (i in 0..2) f[i] = f[i] * 0.9995 + h[i] * ref
            n++
            if (n >= 60) learned = true
            if (System.currentTimeMillis() - lastSave > 30_000) { save(); lastSave = System.currentTimeMillis() }
        }
        if (!learned) return
        val fl = len(f); if (fl < 1e-6) return
        val fw = doubleArrayOf(f[0] / fl, f[1] / fl, f[2] / fl)
        val right = doubleArrayOf(fw[1] * u[2] - fw[2] * u[1], fw[2] * u[0] - fw[0] * u[2], fw[0] * u[1] - fw[1] * u[0])
        val lo = dot(h, fw) / 9.81; val la = dot(h, right) / 9.81
        longG = longG * 0.65 + lo * 0.35; latG = latG * 0.65 + la * 0.35
    }
}
