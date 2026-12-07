package com.dilip.carobd

import android.content.Context
import android.graphics.*
import android.view.View
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin

/** Live "AI" helpers for the gauge page: driving mode, learned gear, eco score, trends and advice. */
object SmartLive {
    private class S(val t: Long, val cool: Double?, val volt: Double?)
    private val samples = ArrayDeque<S>()
    @Volatile var eco = 70f
    private val ratios = ArrayList<Double>()
    private var ratiosFor = -1L
    private var stableR = 0.0; private var stableN = 0
    @Volatile var gear = 0
    private var idleSince = 0L
    private var st: SmartAi.Status? = null
    private var stAt = 0L

    private fun sp() = ObdManager.app.getSharedPreferences("car_obd", Context.MODE_PRIVATE)

    private fun loadRatios() {
        val id = ObdManager.vehicle.id
        if (id == ratiosFor) return
        ratiosFor = id; ratios.clear()
        sp().getString("gear_$id", "")?.split(",")?.mapNotNull { it.toDoubleOrNull() }?.let { ratios.addAll(it) }
    }

    fun resetGears() { ratios.clear(); sp().edit().remove("gear_${ObdManager.vehicle.id}").apply(); gear = 0 }

    fun tick() {
        val m = ObdManager; val v = m.values
        val spd = v[0x0D] ?: 0.0; val rpm = v[0x0C] ?: 0.0; val thr = v[0x11] ?: v[0x45] ?: 0.0
        val now = System.currentTimeMillis()
        samples.addLast(S(now, v[0x05], m.batteryV ?: v[0x42]))
        while (samples.isNotEmpty() && now - samples.first().t > 120_000) samples.removeFirst()
        loadRatios()
        // gear learning
        if (m.engineOn && spd >= 8 && rpm >= 900) {
            val r = rpm / spd
            if (stableN > 0 && abs(r - stableR) / stableR < 0.02) { stableN++; stableR = stableR * 0.8 + r * 0.2 } else { stableR = r; stableN = 1 }
            if (stableN == 8) {
                val i = ratios.indexOfFirst { abs(it - stableR) / it < 0.07 }
                if (i >= 0) ratios[i] = ratios[i] * 0.9 + stableR * 0.1 else if (ratios.size < 8) ratios.add(stableR)
                ratios.sortDescending()
                sp().edit().putString("gear_${ratiosFor}", ratios.joinToString(",") { "%.2f".format(java.util.Locale.US, it) }).apply()
            }
            val idx = ratios.indexOfFirst { abs(it - r) / it < 0.08 }
            gear = if (ratios.size >= 2 && idx >= 0) idx + 1 else 0
        } else gear = 0
        // eco score
        var tgt = 100.0
        if (m.engineOn) {
            if (rpm > 2500) tgt -= (rpm - 2500) / 40.0
            if (thr > 50) tgt -= (thr - 50) * 0.7
            if (spd > 100) tgt -= (spd - 100) * 0.8
            if (spd < 1) tgt -= 30
        } else tgt = 70.0
        eco += ((tgt.coerceIn(0.0, 100.0) - eco) * 0.12).toFloat()
        if (spd < 1 && m.engineOn) { if (idleSince == 0L) idleSince = now } else idleSince = 0L
    }

    fun idleSeconds() = if (idleSince == 0L) 0L else (System.currentTimeMillis() - idleSince) / 1000

    fun mode(): Pair<String, Int> {
        val m = ObdManager; val v = m.values
        val spd = v[0x0D] ?: 0.0; val rpm = v[0x0C] ?: 0.0; val thr = v[0x11] ?: 0.0; val load = v[0x04] ?: 0.0
        return when {
            m.state != ObdManager.State.CONNECTED -> "Offline" to Ui.DIM
            !m.engineOn -> "Ignition off" to Ui.WARN
            spd < 1 -> "Idling" to Ui.ACC
            rpm > 3800 || load > 75 || thr > 75 -> "Spirited" to Ui.ORANGE
            spd < 45 -> "City" to Ui.CYAN
            else -> "Highway" to Ui.GOOD
        }
    }

    /** °C per minute over the last ~90 s, or null. */
    fun coolantSlope(): Double? {
        val l = samples.filter { it.cool != null }
        if (l.size < 8) return null
        val a = l.first(); val b = l.last()
        val dt = (b.t - a.t) / 60000.0
        return if (dt < 0.4) null else (b.cool!! - a.cool!!) / dt
    }

    fun voltTrend(): Double? {
        val l = samples.filter { it.volt != null }
        if (l.size < 8) return null
        val dt = (l.last().t - l.first().t) / 60000.0
        return if (dt < 0.4) null else (l.last().volt!! - l.first().volt!!) / dt
    }

    fun shiftHint(): Int {
        val v = ObdManager.values
        val rpm = v[0x0C] ?: return 0; val spd = v[0x0D] ?: return 0; val thr = v[0x11] ?: 0.0
        if (gear == 0) return 0
        if (gear < ratios.size && rpm > 2600 && thr < 55 && spd > 15) return 1
        if (gear > 1 && rpm < 1100 && thr > 45) return -1
        return 0
    }

    fun status(): SmartAi.Status {
        val now = System.currentTimeMillis()
        if (st == null || now - stAt > 6000) { st = SmartAi.status(); stAt = now }
        return st!!
    }

    /** Up to two live tips: (icon, text, severity 0 good / 1 tip / 2 warn). */
    fun advice(): List<Triple<Ic, String, Int>> {
        val m = ObdManager; val v = m.values
        val out = ArrayList<Triple<Ic, String, Int>>()
        if (m.state != ObdManager.State.CONNECTED) return listOf(Triple(Ic.PLUG, "Connect the adapter for live AI coaching.", 1))
        val spd = v[0x0D] ?: 0.0; val rpm = v[0x0C] ?: 0.0; val thr = v[0x11] ?: 0.0
        val lim = RoadAssist.info?.limit
        if (lim != null && RoadAssist.info?.estimated != true && spd > lim + Prefs.speedMargin) out += Triple(Ic.WARN, "Over the $lim km/h limit on this road – ease off.", 2)
        val sl = coolantSlope(); val cool = v[0x05] ?: 0.0
        if (sl != null && sl > 4 && cool > 88) out += Triple(Ic.THERM, "Coolant rising fast (+%.0f°/min) – ease off and watch the temperature.".format(if (Units.tempF) sl * 1.8 else sl), 2)
        if (cool in 1.0..60.0 && rpm > 3000) out += Triple(Ic.THERM, "Engine is cold – keep revs low until it warms up.", 1)
        when (shiftHint()) {
            1 -> out += Triple(Ic.BOLT, "Revs are high for the load – ease the throttle so it upshifts (gear ${gear + 1}).", 1)
            -1 -> out += Triple(Ic.ENGINE, "Engine is lugging in gear $gear – lift off or let it downshift.", 1)
        }
        if (idleSeconds() > 60) out += Triple(Ic.FUEL, "Stopped for ${idleSeconds()} s – switching off saves fuel.", 1)
        if (spd > 95) out += Triple(Ic.WIND, "Fuel use rises sharply above ~90 km/h.", 1)
        if (thr > 85 && spd < 40) out += Triple(Ic.BOLT, "Heavy throttle at low speed – squeeze it gently.", 1)
        val bv = m.batteryV ?: v[0x42]
        if (m.engineOn && bv != null && bv < Prefs.chargeMinV) out += Triple(Ic.BATTERY, "Charging voltage is low (%.1f V) – check the alternator/battery.".format(bv), 2)
        if (out.isEmpty()) EmissionAi.liveTip()?.let { out += Triple(Ic.LEAF, it, 1) }
        if (out.isEmpty() && spd in 30.0..90.0 && rpm in 1200.0..2300.0) out += Triple(Ic.LEAF, "In the efficient band – hold a steady speed.", 0)
        if (out.isEmpty()) out += Triple(Ic.SHIELD, "AI is watching: all readings are normal.", 0)
        return out.sortedByDescending { it.third }.take(2)
    }
}

