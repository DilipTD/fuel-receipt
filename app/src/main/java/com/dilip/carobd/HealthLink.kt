package com.dilip.carobd

import android.os.Build
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import androidx.annotation.RequiresApi
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.PermissionController
import androidx.health.connect.client.permission.HealthPermission
import androidx.health.connect.client.records.HeartRateRecord
import androidx.health.connect.client.request.ReadRecordsRequest
import androidx.health.connect.client.time.TimeRangeFilter
import kotlinx.coroutines.runBlocking
import java.time.Instant

/*
 * FILE: HealthLink.kt
 * WHAT: Heart Rate card on Trip Details (Health Connect) and its detail page. Noise level is not
 *       available in Health Connect, so only heart rate is shown here (the iPhone app also shows noise).
 */

/** Data handed from the trip page to the heart-rate detail page. */
object TripHealthData {
    var hr: List<Pair<Long, Double>> = emptyList()
    var track: List<TrackPoint> = emptyList()
    var source = "Health Connect"
}

@RequiresApi(26)
object HealthLink {
    val PERM: String = HealthPermission.getReadPermission(HeartRateRecord::class)
    const val REQ = 95

    fun status(a: MainActivity): Int = HealthConnectClient.getSdkStatus(a)
    fun available(a: MainActivity) = status(a) == HealthConnectClient.SDK_AVAILABLE

    fun granted(a: MainActivity): Boolean = try { runBlocking { HealthConnectClient.getOrCreate(a).permissionController.getGrantedPermissions().contains(PERM) } } catch (_: Throwable) { false }

    fun requestIntent(a: MainActivity) = PermissionController.createRequestPermissionResultContract().createIntent(a, setOf(PERM))

    fun read(a: MainActivity, start: Long, end: Long): Pair<List<Pair<Long, Double>>, String> = try {
        runBlocking {
            val r = HealthConnectClient.getOrCreate(a).readRecords(ReadRecordsRequest(HeartRateRecord::class, TimeRangeFilter.between(Instant.ofEpochMilli(start), Instant.ofEpochMilli(end))))
            val list = r.records.flatMap { rec -> rec.samples.map { it.time.toEpochMilli() to it.beatsPerMinute.toDouble() } }.sortedBy { it.first }
            list to (r.records.firstOrNull()?.metadata?.dataOrigin?.packageName ?: "Health Connect")
        }
    } catch (_: Throwable) { emptyList<Pair<Long, Double>>() to "Health Connect" }
}

class TripHealthCards(private val a: MainActivity, private val ui: Ui) {
    private fun card() = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; background = ui.rounded(Ui.CARD, 20); setPadding(ui.dp(16), ui.dp(14), ui.dp(16), ui.dp(12)) }
    private fun head(c: LinearLayout, t: String) = c.addView(LinearLayout(a).apply {
        gravity = Gravity.CENTER_VERTICAL
        addView(ui.iconView(Ic.PULSE, Ui.BAD, 18), LinearLayout.LayoutParams(ui.dp(18), ui.dp(18)).apply { rightMargin = ui.dp(8) })
        addView(ui.tv(t, 15f, Ui.WHITE, true), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
    })

    private fun stat(v: String, unit: String, cap: String, color: Int) = ui.vbox().apply {
        gravity = Gravity.CENTER_HORIZONTAL
        addView(LinearLayout(a).apply { gravity = Gravity.BOTTOM; addView(ui.tv(v, 24f, color, true)); addView(ui.tv(" $unit", 10f, Ui.DIM)) })
        addView(ui.tv(cap, 11f, Ui.DIM))
    }

    fun add(parent: LinearLayout, t: Trip, track: List<TrackPoint>) {
        val slot = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        parent.addView(slot, ui.lp(10))
        if (Build.VERSION.SDK_INT < 26) return
        if (!HealthLink.available(a)) {
            val c = card(); head(c, "Heart Rate")
            c.addView(ui.tv("Health Connect is not available on this phone. Install or update it from the Play Store to see your heart rate here.", 12.5f, Ui.DIM), ui.lp(6))
            slot.addView(c); return
        }
        Thread {
            val granted = HealthLink.granted(a)
            val data = if (granted) HealthLink.read(a, t.start, if (t.end > 0) t.end else System.currentTimeMillis()) else null
            a.runOnUiThread {
                slot.removeAllViews()
                if (!granted) {
                    val c = card(); head(c, "Heart Rate")
                    c.addView(ui.tv("Allow Health Connect to read your heart rate and it will appear here for every drive (wear a watch that writes to Health Connect while driving).", 12.5f, Ui.DIM), ui.lp(6))
                    c.addView(ui.btn("Connect Health Connect") { @Suppress("DEPRECATION") a.startActivityForResult(HealthLink.requestIntent(a), HealthLink.REQ) }, ui.lp(8))
                    slot.addView(c)
                } else if (data == null || data.first.isEmpty()) {
                    val c = card(); head(c, "Heart Rate")
                    c.addView(ui.tv("No heart-rate readings were found for this drive.", 12.5f, Ui.DIM), ui.lp(6))
                    slot.addView(c)
                } else {
                    val v = data.first.map { it.second }
                    val c = card(); head(c, "Heart Rate")
                    c.addView(ui.row(stat("%.0f".format(v.average()), "BPM", "Average", Ui.WHITE), stat("%.0f".format(v.max()), "BPM", "Peak", Ui.BAD), stat("%.0f".format(v.min()), "BPM", "Lowest", Ui.WHITE)), ui.lp(10))
                    c.addView(ui.tv("From your Health Connect data at the time of this trip. Tap for details.", 11f, Ui.DIM), ui.lp(8))
                    c.setOnClickListener { TripHealthData.hr = data.first; TripHealthData.track = track; TripHealthData.source = data.second; a.show("HeartDetail") }
                    slot.addView(c)
                }
            }
        }.start()
    }
}

class HeartDetailPage(a: MainActivity) : Page(a) {
    override val parent = "TripDetail"
    private lateinit var box: LinearLayout
    override fun build(): View { box = ui.col(); return ui.scroll(box) }

    private fun card() = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; background = ui.rounded(Ui.CARD, 20); setPadding(ui.dp(16), ui.dp(14), ui.dp(16), ui.dp(12)) }
    private fun title(t: String, s: String) { box.addView(ui.vbox().apply { setPadding(ui.dp(2), ui.dp(14), 0, 0); addView(ui.tv(t, 17f, Ui.WHITE, true)); addView(ui.tv(s, 12f, Ui.DIM)) }, ui.lp(0)) }

    private fun speedAt(p: List<TrackPoint>, t: Long): Double = p.minByOrNull { Math.abs(it.t - t) }?.speed ?: 0.0

    override fun onShow() {
        box.removeAllViews()
        val hr = TripHealthData.hr; val tr = TripHealthData.track
        if (hr.isEmpty()) { box.addView(ui.tv("No heart-rate data.", 14f, Ui.DIM)); return }
        val v = hr.map { it.second }
        val t0 = tr.firstOrNull()?.t ?: hr.first().first
        box.addView(card().apply {
            addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL
                addView(ui.badge(Ic.PULSE, Ui.BAD, 52), LinearLayout.LayoutParams(ui.dp(52), ui.dp(52)).apply { rightMargin = ui.dp(14) })
                addView(ui.vbox().apply { addView(ui.tv("%.0f BPM".format(v.average()), 30f, Ui.WHITE, true)); addView(ui.tv("Average Heart Rate", 13f, Ui.DIM)) })
            })
        }, ui.lp(6))
        box.addView(card().apply {
            addView(ui.row(
                ui.vbox().apply { gravity = Gravity.CENTER_HORIZONTAL; addView(ui.tv("%.0f BPM".format(v.max()), 24f, Ui.BAD, true)); addView(ui.tv("Peak", 12f, Ui.DIM)) },
                ui.vbox().apply { gravity = Gravity.CENTER_HORIZONTAL; addView(ui.tv("%.0f BPM".format(v.min()), 24f, Ui.WHITE, true)); addView(ui.tv("Lowest", 12f, Ui.DIM)) }))
        }, ui.lp(8))

        title("Heart Rate & Speed", "Your heart rate next to the speed of the drive")
        box.addView(card().apply {
            val step = Math.max(1, hr.size / 80)
            addView(LineChart(a, 120).apply { set(FloatArray((hr.size + step - 1) / step) { hr[it * step].second.toFloat() }, "Heart rate (BPM)", "BPM", Ui.BAD) })
            if (tr.size > 2) { val st = Math.max(1, tr.size / 80); addView(LineChart(a, 100).apply { set(FloatArray((tr.size + st - 1) / st) { Units.spd(tr[it * st].speed).toFloat() }, "Speed", Units.spdLabel, Ui.ACC) }, ui.lp(8)) }
        }, ui.lp(6))

        title("Heart Rate by Speed", "Average heart rate in each speed range")
        val sums = DoubleArray(3); val n = IntArray(3)
        for (s in hr) { val sp = speedAt(tr, s.first); val b = if (sp < 50) 0 else if (sp < 90) 1 else 2; sums[b] += s.second; n[b]++ }
        val names = arrayOf("Under 50 km/h", "50–90 km/h", "90+ km/h")
        val gap = if (hr.size > 1) hr.zipWithNext { x, y -> (y.first - x.first) / 1000.0 }.sorted()[(hr.size - 1) / 2] else 0.0
        box.addView(card().apply {
            for (i in 0..2) if (n[i] > 0) {
                addView(LinearLayout(a).apply { setPadding(0, ui.dp(6), 0, ui.dp(2)); addView(ui.tv(names[i], 14f, Ui.WHITE), LinearLayout.LayoutParams(0, Ui.WRAP, 1f)); addView(ui.tv("%.0f BPM".format(sums[i] / n[i]), 14f, Ui.WHITE, true)) })
                addView(ui.tv("${Math.round(n[i] * Math.max(gap, 1.0) / 60)} min", 11f, Ui.DIM))
            }
        }, ui.lp(6))

        title("Key Moments", "When your heart rate was highest")
        val hi = hr.maxByOrNull { it.second }!!
        val top = tr.maxByOrNull { it.speed }
        box.addView(card().apply {
            fun row(label: String, sub: String, value: Double) = LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL; setPadding(0, ui.dp(6), 0, ui.dp(6))
                addView(ui.vbox().apply { addView(ui.tv(label, 15f, Ui.WHITE, true)); addView(ui.tv(sub, 11f, Ui.DIM)) }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(ui.tv("%.0f".format(value), 18f, Ui.BAD, true))
            }
            addView(row("Highest", "${ui.date(hi.first, "HH:mm")} · ${ui.spd(speedAt(tr, hi.first), 0)}", hi.second))
            if (top != null) { val near = hr.minByOrNull { Math.abs(it.first - top.t) }!!; addView(row("At Top Speed", "${ui.date(top.t, "HH:mm")} · ${ui.spd(top.speed, 0)}", near.second)) }
        }, ui.lp(6))

        title("About This Data", "Where these readings come from")
        box.addView(card().apply {
            addView(ui.dotRow("Readings", "${hr.size}"))
            addView(ui.dotRow("Each reading", if (gap >= 120) "about every ${(gap / 60).toInt()} min" else "about every ${gap.toInt()} s"))
            addView(ui.dotRow("Time measured", "${((hr.last().first - hr.first().first) / 60000.0).toInt()} min"))
            addView(ui.dotRow("Source", TripHealthData.source))
            addView(ui.tv("From your Health Connect data at the time of this trip.", 11f, Ui.DIM), ui.lp(6))
        }, ui.lp(6))
    }
}

/** Noise level and Elevation & Climb cards, built from what the app recorded during the drive. */
class TripEnvCards(private val a: MainActivity, private val ui: Ui) {
    private fun card() = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; background = ui.rounded(Ui.CARD, 20); setPadding(ui.dp(16), ui.dp(14), ui.dp(16), ui.dp(12)) }
    private fun head(c: LinearLayout, ic: Ic, color: Int, t: String) = c.addView(LinearLayout(a).apply {
        gravity = Gravity.CENTER_VERTICAL
        addView(ui.iconView(ic, color, 18), LinearLayout.LayoutParams(ui.dp(18), ui.dp(18)).apply { rightMargin = ui.dp(8) })
        addView(ui.tv(t, 15f, Ui.WHITE, true), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
    })
    private fun stat(v: String, unit: String, cap: String, color: Int = Ui.WHITE) = ui.vbox().apply {
        gravity = Gravity.CENTER_HORIZONTAL
        addView(LinearLayout(a).apply { gravity = Gravity.BOTTOM; addView(ui.tv(v, 22f, color, true)); addView(ui.tv(" $unit", 10f, Ui.DIM)) })
        addView(ui.tv(cap, 11f, Ui.DIM))
    }

    fun noise(parent: LinearLayout, track: List<TrackPoint>) {
        val v = track.mapNotNull { it.pids?.get(TrackKeys.NOISE) }
        val c = card(); head(c, Ic.VOICE, Ui.ACC, "Noise Level")
        if (v.size < 2) {
            c.addView(ui.tv("No noise readings for this drive. Allow the microphone and it will measure the loudness (dB) on your next drive; no sound is recorded.", 12.5f, Ui.DIM), ui.lp(6))
        } else {
            c.addView(ui.row(stat("%.0f".format(v.average()), "dB", "Average"), stat("%.0f".format(v.max()), "dB", "Loudest", Ui.BAD), stat("%.0f".format(v.min()), "dB", "Quietest")), ui.lp(10))
            val st = Math.max(1, v.size / 80)
            c.addView(LineChart(a, 100).apply { set(FloatArray((v.size + st - 1) / st) { v[it * st].toFloat() }, "Noise", "dB", Ui.ACC) }, ui.lp(8))
            c.addView(ui.tv("Loudness measured by the phone microphone during the drive; it is a relative scale, not a lab reading.", 11f, Ui.DIM), ui.lp(6))
        }
        parent.addView(c, ui.lp(10))
    }

    fun elevation(parent: LinearLayout, track: List<TrackPoint>) {
        val raw = track.mapNotNull { it.pids?.get(TrackKeys.ALT) }
        val c = card(); head(c, Ic.ROUTE, Ui.GOOD, "Elevation & Climb")
        if (raw.size < 3) {
            c.addView(ui.tv("No altitude was recorded for this drive. Drives recorded from now on include it.", 12.5f, Ui.DIM), ui.lp(6))
        } else {
            // light smoothing so GPS noise does not count as climbing
            val s = Elev.smooth(raw)
            val (up, down) = Elev.climbDescent(s)   // shared rule, same as the trip list and statistics
            c.addView(ui.row(stat("%.0f".format(up), "m", "Climb", Ui.GOOD), stat("%.0f".format(down), "m", "Descent", Ui.BAD)), ui.lp(10))
            c.addView(ui.row(stat("%.0f".format(s.max()), "m", "Highest"), stat("%.0f".format(s.min()), "m", "Lowest")), ui.lp(10))
            val st = Math.max(1, s.size / 80)
            c.addView(LineChart(a, 110).apply { set(FloatArray((s.size + st - 1) / st) { s[it * st].toFloat() }, "Elevation", "m", Ui.GOOD) }, ui.lp(8))
        }
        parent.addView(c, ui.lp(10))
    }
}

/** One shared rule for climb and descent, so the trip card, the trip list and the statistics agree. GPS altitude is noisy (±2–3 m),
 *  so a climb or descent only counts once the altitude has really moved by [threshold] metres from the last turning point. */
object Elev {
    /** 5-point moving average of the raw altitude. */
    fun smooth(r: List<Double>): List<Double> = r.indices.map { i -> (maxOf(0, i - 2)..minOf(r.size - 1, i + 2)).map { r[it] }.average() }

    /** (total climb, total descent) in metres from smoothed altitudes. */
    fun climbDescent(s: List<Double>, threshold: Double = 3.0): Pair<Double, Double> {
        if (s.isEmpty()) return 0.0 to 0.0
        var up = 0.0; var down = 0.0
        var pivot = s[0]; var ext = s[0]; var dir = 0     // last turning point, furthest point since it, direction (0 unknown, 1 up, -1 down)
        for (i in 1 until s.size) {
            val v = s[i]
            when (dir) {
                0 -> if (v - pivot >= threshold) { dir = 1; ext = v } else if (pivot - v >= threshold) { dir = -1; ext = v }
                1 -> if (v > ext) ext = v else if (ext - v >= threshold) { up += ext - pivot; pivot = ext; dir = -1; ext = v }
                else -> if (v < ext) ext = v else if (v - ext >= threshold) { down += pivot - ext; pivot = ext; dir = 1; ext = v }
            }
        }
        if (dir == 1) up += ext - pivot else if (dir == -1) down += pivot - ext
        return up to down
    }
}
