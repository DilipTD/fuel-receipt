package com.dilip.carobd

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max

/*
 * FILE: TripAnalysis.kt
 * WHAT: Trip Details analysis cards (insights, stat grid, time at speed, speed over time, G-force,
 *       stops, distance by hour, sprints, limit violations, accel/braking, turns, max-speed place).
 *       Same maths as the iPhone TripAnalysis.swift.
 */

/** Everything the analysis cards show, computed once from a trip's track. */
class TripAn(p: List<TrackPoint>, limits: List<Int?>?, margin: Int) {
    class Stop(val start: Long, val dur: Double)
    val secB = DoubleArray(6); val kmB = DoubleArray(6)
    var moveS = 0.0; var idleS = 0.0; var distKm = 0.0
    var maxSpeed = 0.0; var maxIdx = 0; var avgMoving = 0.0
    val stops = ArrayList<Stop>()
    var peakAcc = 0.0; var peakBrake = 0.0; var hardAcc = 0; var hardBrake = 0
    val hours = ArrayList<Pair<Int, Double>>()
    /** Timed acceleration runs: label, best seconds, number of runs (0→40, 0→60, 20→60, 40→80, 0→100). */
    val sprints = ArrayList<Triple<String, Double?, Int>>()
    var left = 0; var right = 0
    var series = FloatArray(0)
    val viol = ArrayList<Double>()   // peak km/h over the limit of each violation

    companion object {
        /** Upper edges of the speed buckets in km/h; labels are shown in the user's unit. */
        fun edges(): DoubleArray { val f = Units.spd(1.0).coerceAtLeast(0.0001); return doubleArrayOf(20.0, 40.0, 60.0, 80.0, 100.0).map { it / f }.toDoubleArray() }
        val names = arrayOf("0–20", "20–40", "40–60", "60–80", "80–100", "100+")
        val cols = intArrayOf(Color.rgb(255, 199, 51), Color.rgb(255, 153, 51), Color.rgb(255, 115, 51), Color.rgb(242, 77, 77), Color.rgb(217, 51, 102), Color.rgb(153, 51, 128))
    }

    init {
        if (p.size > 1) {
            val ed = edges()
            fun bucket(v: Double): Int { var b = 0; while (b < 5 && v >= ed[b]) b++; return b }
            var stopStart = -1L; var firstMove = -1L
            var accFlag = false; var brkFlag = false
            val runs = listOf(SprintTrack(0.0, 40.0), SprintTrack(0.0, 60.0), SprintTrack(20.0, 60.0), SprintTrack(40.0, 80.0), SprintTrack(0.0, 100.0))
            val hourKm = HashMap<Int, Double>()
            var bearingPrev: Double? = null; var lastBP: TrackPoint? = null; var acc = 0.0
            var inViol = false; var violPeak = 0.0
            val cal = java.util.Calendar.getInstance()
            for (i in 1 until p.size) {
                val a = p[i - 1]; val b = p[i]
                val dtRaw = (b.t - a.t) / 1000.0
                val dt = dtRaw.coerceIn(0.0, 5.0); val v = b.speed
                if (v > maxSpeed) { maxSpeed = v; maxIdx = i }
                if (v >= 1) { moveS += dt; if (firstMove < 0) firstMove = b.t } else idleS += dt
                val km = v * dt / 3600.0
                distKm += km
                val bk = bucket(v); secB[bk] += dt; kmB[bk] += km
                cal.timeInMillis = b.t
                val hr = cal.get(java.util.Calendar.HOUR_OF_DAY)
                hourKm[hr] = (hourKm[hr] ?: 0.0) + km

                // stops, only between the first movement and the end
                if (v < 1) { if (stopStart < 0) stopStart = a.t }
                else if (stopStart >= 0) {
                    if (firstMove >= 0 && (b.t - stopStart) / 1000.0 >= 8 && stopStart > firstMove) stops.add(Stop(stopStart, (b.t - stopStart) / 1000.0))
                    stopStart = -1L
                }

                // g-force from the speed change
                if (dtRaw in 0.5..3.0) {
                    val g = (v - a.speed) / 3.6 / dtRaw / 9.81
                    if (abs(g) < 1.2) {
                        if (g > peakAcc) peakAcc = g
                        if (-g > peakBrake) peakBrake = -g
                        if (g > 0.25) { if (!accFlag) { hardAcc++; accFlag = true } } else if (g < 0.12) accFlag = false
                        if (g < -0.30) { if (!brkFlag) { hardBrake++; brkFlag = true } } else if (g > -0.15) brkFlag = false
                    }
                }

                // sprints: every class watches the speed and times its own run
                for (r in runs) r.feed(a.speed, v, b.t / 1000.0)

                // turns from the change of heading
                val la = b.lat; val lo = b.lon
                if (v > 5 && la != null && lo != null) {
                    val lp = lastBP
                    if (lp?.lat != null && lp.lon != null) {
                        val dLat = (la - lp.lat) * 111320.0; val dLon = (lo - lp.lon) * 111320.0 * cos(la * Math.PI / 180)
                        if (dLat * dLat + dLon * dLon > 64) {
                            val brg = atan2(dLon, dLat) * 180 / Math.PI
                            val bp = bearingPrev
                            if (bp != null) {
                                var d = brg - bp
                                while (d > 180) d -= 360; while (d < -180) d += 360
                                if (abs(d) >= 2) {
                                    if ((d > 0) != (acc > 0) && acc != 0.0) acc = 0.0
                                    acc += d
                                    if (abs(acc) >= 60) { if (acc > 0) right++ else left++; acc = 0.0 }
                                } else acc *= 0.8
                            }
                            bearingPrev = brg; lastBP = b
                        }
                    } else lastBP = b
                }

                // limit violations
                val lim = limits?.getOrNull(i)
                if (limits != null && v >= 3 && lim != null && lim > 0) {
                    val over = v - lim
                    if (over > margin) { inViol = true; violPeak = max(violPeak, over) }
                    else if (inViol) { viol.add(violPeak); inViol = false; violPeak = 0.0 }
                } else if (inViol) { viol.add(violPeak); inViol = false; violPeak = 0.0 }
            }
            if (inViol) viol.add(violPeak)
            avgMoving = if (moveS > 0) distKm / (moveS / 3600.0) else 0.0
            for (r in runs) sprints.add(Triple("${r.from.toInt()} → ${r.to.toInt()}", r.times.minOrNull(), r.times.size))
            if (hourKm.isNotEmpty()) for (h in hourKm.keys.min()..hourKm.keys.max()) hours.add(h to (hourKm[h] ?: 0.0))
            val step = max(1, p.size / 70)
            series = FloatArray((p.size + step - 1) / step) { p[it * step].speed.toFloat() }
        }
    }
}

/** Donut ring with a total in the middle (used by the Time at Speed card). */
class RingView(ctx: Context) : View(ctx) {
    private var vals = DoubleArray(0); private var top = ""; private var bottom = ""
    private val arc = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val big = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE; textSize = 22f * ctx.resources.displayMetrics.scaledDensity; textAlign = Paint.Align.CENTER; typeface = android.graphics.Typeface.DEFAULT_BOLD }
    private val small = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.parseColor("#9AA7B4"); textSize = 11f * ctx.resources.displayMetrics.scaledDensity; textAlign = Paint.Align.CENTER }
    private val rect = RectF()
    fun set(v: DoubleArray, t: String, b: String) { vals = v; top = t; bottom = b; invalidate() }
    override fun onDraw(c: Canvas) {
        val d = minOf(width, height).toFloat()
        val st = d * 0.16f
        rect.set(st / 2 + (width - d) / 2, st / 2 + (height - d) / 2, (width + d) / 2 - st / 2, (height + d) / 2 - st / 2)
        arc.strokeWidth = st
        arc.color = Color.parseColor("#1FFFFFFF"); c.drawArc(rect, 0f, 360f, false, arc)
        val total = vals.sum()
        if (total > 0) {
            var a = -90f
            for (i in vals.indices) {
                val sw = (vals[i] / total * 360).toFloat()
                arc.color = TripAn.cols[i]
                if (sw > 0.6f) c.drawArc(rect, a, sw - 1.2f, false, arc)
                a += sw
            }
        }
        c.drawText(top, rect.centerX(), rect.centerY() + 6f * resources.displayMetrics.density, big)
        c.drawText(bottom, rect.centerX(), rect.centerY() + 22f * resources.displayMetrics.density, small)
    }
}

class TripAnalysis(private val a: MainActivity, private val ui: Ui) {
    private fun card(pad: Int = 16): LinearLayout = LinearLayout(a).apply {
        orientation = LinearLayout.VERTICAL
        background = ui.rounded(Ui.CARD, 20); setPadding(ui.dp(pad), ui.dp(14), ui.dp(pad), ui.dp(14))
    }

    private fun title(parent: LinearLayout, t: String, sub: String) {
        parent.addView(ui.vbox().apply {
            setPadding(ui.dp(2), ui.dp(14), 0, 0)
            addView(ui.tv(t, 17f, Ui.WHITE, true)); addView(ui.tv(sub, 12f, Ui.DIM))
        }, ui.lp(0))
    }

    /** Card heading: small icon and title; an optional [trailing] view (for example a chevron) sits at the right end. */
    private fun head(c: LinearLayout, ic: Ic, color: Int, t: String, trailing: View? = null) {
        c.addView(LinearLayout(a).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(ui.iconView(ic, color, 18), LinearLayout.LayoutParams(ui.dp(18), ui.dp(18)).apply { rightMargin = ui.dp(8) })
            if (trailing == null) addView(ui.tv(t, 16f, Ui.WHITE, true))
            else {
                addView(ui.tv(t, 16f, Ui.WHITE, true), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))   // title takes the free width so the chevron stays at the right edge
                addView(trailing)
            }
        })
    }

    private fun mins(s: Double): String { val m = Math.round(s / 60.0).toInt(); return if (m >= 60) "${m / 60}h ${m % 60}m" else "$m min" }
    private fun dur(s: Double): String { val t = Math.round(s).toInt(); return if (t < 60) "${t}s" else if (t % 60 == 0) "${t / 60}m" else "${t / 60}m ${t % 60}s" }

    private fun cell(cap: String, v: String, unit: String, ic: Ic): LinearLayout = ui.vbox().apply {
        addView(LinearLayout(a).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(ui.iconView(ic, Ui.ACC, 12), LinearLayout.LayoutParams(ui.dp(12), ui.dp(12)).apply { rightMargin = ui.dp(4) })
            addView(ui.tv(cap, 9.5f, Ui.ACC, true))
        })
        addView(LinearLayout(a).apply {
            gravity = Gravity.BOTTOM
            addView(ui.tv(v, 21f, Ui.WHITE, true)); if (unit.isNotEmpty()) addView(ui.tv(" $unit", 10f, Ui.DIM))
        }, ui.lp(3))
    }

    private fun headline(t: Trip, an: TripAn): Pair<String, String> {
        val dur = (t.end - t.start) / 1000.0
        val idle = max(t.idleS, an.idleS)
        val idleShare = if (dur > 0) idle / dur else 0.0
        val tot = an.secB.sum()
        val hi = if (tot > 0) (an.secB[3] + an.secB[4] + an.secB[5]) / tot else 0.0
        val hard = an.hardAcc + an.hardBrake
        return when {
            dur < 300 || t.distanceKm < 1.5 -> "Quick hop" to "A short drive of ${(dur / 60).toInt()} min over ${ui.dist(t.distanceKm, 1)}."
            hard >= 4 || an.peakBrake > 0.45 -> "Spirited drive" to "Several hard accelerations or brakings. Smoother pedal work saves fuel and brake wear."
            an.stops.size >= 4 || idleShare > 0.25 -> "Stop-and-go traffic" to "You stopped ${an.stops.size} times and idled for ${(idle / 60).toInt()} min."
            hi > 0.4 -> "Highway cruise" to "Most of the drive was at higher speed with few stops."
            an.stops.isEmpty() -> "Steady drive" to "You drove without stopping for the whole trip."
            else -> "Everyday run" to "You drove steady for a while and then rested for a short pause."
        }
    }

    /** Insights headline and the stat grid (placed under the route map). */
    fun top(parent: LinearLayout, t: Trip, an: TripAn) {
        val (h, sub) = headline(t, an)
        if (TripSections.on("insights")) parent.addView(card().apply {
            addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL
                addView(ui.iconView(Ic.BOLT, Ui.ACC, 16), LinearLayout.LayoutParams(ui.dp(16), ui.dp(16)).apply { rightMargin = ui.dp(8) })
                addView(ui.tv("Trip insights", 15f, Ui.WHITE, true))
                addView(ui.tv("  AUTO", 9f, Ui.ACC, true))
            })
            addView(ui.tv(h, 22f, Ui.WHITE, true), ui.lp(6))
            addView(ui.tv(sub, 14f, Ui.DIM), ui.lp(2))
        }, ui.lp(6))
        val elapsed = max(1.0, (t.end - t.start) / 1000.0)
        val idle = max(t.idleS, an.idleS); val moving = max(0.0, elapsed - idle)
        val avgMv = if (an.avgMoving > 0) an.avgMoving else if (t.movingS > 0) t.distanceKm / (t.movingS / 3600.0) else 0.0
        val avg = if (t.movingS > 0) t.distanceKm / (t.movingS / 3600.0) else 0.0
        fun spdv(v: Double) = "%.0f".format(Units.spd(v))
        if (TripSections.on("grid")) parent.addView(card().apply {
            addView(ui.grid(cell("DISTANCE", "%.1f".format(Units.km(t.distanceKm)), Units.distLabel, Ic.ROUTE), cell("AVG SPEED", spdv(avg), Units.spdLabel, Ic.GAUGE), cell("MAX SPEED", spdv(t.maxSpeed), Units.spdLabel, Ic.GAUGE)))
            addView(ui.grid(cell("DURATION", mins(elapsed), "", Ic.CLOCK), cell("IDLE", mins(idle), "", Ic.TIMER), cell("MOVING", mins(moving), "", Ic.PLAY)), ui.lp(14))
            addView(ui.grid(cell("STOPS", "${an.stops.size}", "", Ic.STOP), cell("AVG MOVING", spdv(avgMv), Units.spdLabel, Ic.NAV), cell("FUEL", "%.2f".format(t.fuel), "L", Ic.FUEL)), ui.lp(14))
        }, ui.lp(8))
    }

    /** All other analysis cards (placed after the speed-limit report). */
    fun more(parent: LinearLayout, t: Trip, track: List<TrackPoint>, limits: List<Int?>?, an: TripAn) {
        if (TripSections.on("speed")) { title(parent, "Time at Speed", "How long and how far you drove in each speed range")
        parent.addView(timeAtSpeed(an), ui.lp(6)) }
        if (an.series.size > 2) {
            // Speed Over Time and G-Force each follow their own switch (as on the iPhone), only the data check is shared
            if (TripSections.on("speedtime")) {
            title(parent, "Speed Over Time", "Speed through the drive")
            parent.addView(card().apply {
                head(this, Ic.CHART, Ui.ACC, "Speed Over Time")
                addView(LineChart(a, 130).apply { set(FloatArray(an.series.size) { Units.spd(an.series[it].toDouble()).toFloat() }, "", Units.spdLabel, Ui.ACC) }, ui.lp(8))
                addView(ui.row(ui.tv("Peak %.0f %s".format(Units.spd(an.maxSpeed), Units.spdLabel), 12f, Ui.DIM), ui.tv("Avg moving %.0f %s".format(Units.spd(an.avgMoving), Units.spdLabel), 12f, Ui.DIM).apply { gravity = Gravity.END }), ui.lp(6))
            }, ui.lp(6))
            }   // end of the Speed Over Time switch
            if (TripSections.on("gforce")) { title(parent, "G-Force", "Forward push when speeding up and braking, from the speed change")
            parent.addView(card().apply {
                head(this, Ic.PULSE, Ui.ACC, "G-Force")
                addView(ui.row(
                    ui.vbox().apply { addView(ui.tv("↗ %.2f G".format(an.peakAcc), 20f, Ui.GOOD, true)); addView(ui.tv("Peak acceleration", 12f, Ui.DIM)) },
                    ui.vbox().apply { gravity = Gravity.END; addView(ui.tv("↘ %.2f G".format(an.peakBrake), 20f, Ui.BAD, true)); addView(ui.tv("Peak braking", 12f, Ui.DIM)) }), ui.lp(10))
            }, ui.lp(6)) }
        }
        if (an.stops.isNotEmpty() && TripSections.on("stops")) {
            title(parent, "Stops", "Where the car stood still during the drive")
            parent.addView(card().apply {
                head(this, Ic.STOP, Ui.DIM, "Stops")
                an.stops.take(8).forEachIndexed { i, s ->
                    addView(LinearLayout(a).apply {
                        gravity = Gravity.CENTER_VERTICAL; setPadding(0, ui.dp(7), 0, ui.dp(7))
                        addView(ui.tv("${i + 1}", 11f, Ui.WHITE, true).apply { gravity = Gravity.CENTER; background = ui.rounded(Color.parseColor("#1FFFFFFF"), 20) }, LinearLayout.LayoutParams(ui.dp(22), ui.dp(22)).apply { rightMargin = ui.dp(10) })
                        addView(ui.tv(ui.date(s.start, "HH:mm:ss"), 15f, Ui.WHITE), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                        addView(ui.tv(dur(s.dur), 15f, Ui.WHITE, true))
                    })
                }
                addView(ui.tv("${an.stops.size} stops · ${dur(an.stops.sumOf { it.dur })} in total", 12f, Ui.DIM), ui.lp(4))
            }, ui.lp(6))
        }
        if (an.hours.isNotEmpty() && an.distKm > 0.05 && TripSections.on("hours")) {
            title(parent, "Distance by Hour", "How the distance was spread over the clock")
            val peak = an.hours.maxByOrNull { it.second }
            parent.addView(card().apply {
                addView(ui.row(ui.tv("Distance by Hour", 16f, Ui.WHITE, true), ui.tv("PEAK %.1f %s".format(Units.km(peak?.second ?: 0.0), Units.distLabel), 12f, Ui.ACC, true).apply { gravity = Gravity.END }))
                addView(BarChart(a, 150).apply { set(an.hours.map { "%02d".format(it.first) }, an.hours.map { Units.km(it.second).toFloat() }, "") }, ui.lp(8))
            }, ui.lp(6))
        }
        if (TripSections.on("sprint")) {
        title(parent, "Sprint Results", "Best acceleration runs found in the drive")
        parent.addView(card().apply {
            head(this, Ic.BOLT, Ui.ACC, "Sprint Results")
            fun srow(label: String, best: Double?, n: Int) = ui.row(
                ui.vbox().apply { addView(ui.tv("$label km/h", 16f, Ui.WHITE, true)); addView(ui.tv("$n sprints", 11f, Ui.DIM)) },
                ui.vbox().apply { gravity = Gravity.END; addView(ui.tv(if (best == null) "–" else "%.2f s".format(best), 20f, if (best == null) Ui.DIM else Ui.GOOD, true).apply { gravity = Gravity.END }); addView(ui.tv("Best", 11f, Ui.DIM).apply { gravity = Gravity.END }) })
            for (sp in an.sprints) addView(srow(sp.first, sp.second, sp.third), ui.lp(10))
            addView(ui.tv("${an.sprints.sumOf { it.third }} sprints", 12f, Ui.DIM), ui.lp(8))
        }, ui.lp(6))
        }
        if (TripSections.on("viol")) { title(parent, "Speed Limit Violations", "Counted against the road limit when it is known")
        parent.addView(violations(an, limits).apply {
            if (limits != null && limits.any { (it ?: 0) > 0 }) {
                setOnClickListener { a.selectedTripId = t.id; a.show("Violations") }
                ui.pressAnim(this)
            }
        }, ui.lp(6)) }
        if (TripSections.on("accbrake")) {
        title(parent, "Acceleration & Braking", "Hard moments counted from the speed change")
        val acc = t.rapidAcc; val brk = t.hardBrake + t.suddenBrake
        parent.addView(card().apply {
            head(this, Ic.GAUGE, Ui.ACC, "Acceleration & Braking")
            fun mini(cap: String, v: Int, sub: String, c: Int) = ui.vbox().apply {
                background = ui.rounded(Color.parseColor("#0DFFFFFF"), 14); setPadding(ui.dp(12), ui.dp(10), ui.dp(12), ui.dp(10))
                addView(ui.tv(cap, 12f, Ui.DIM)); addView(ui.tv("$v", 28f, c, true)); addView(ui.tv(sub, 11f, Ui.DIM))
            }
            addView(ui.row(mini("Acceleration", acc, "peak %.2f G".format(an.peakAcc), Ui.GOOD), mini("Braking", brk, "peak %.2f G".format(an.peakBrake), Ui.BAD)), ui.lp(10))
            addView(ui.tv("Hard events per 10 ${Units.distLabel}: %.1f".format((acc + brk) / max(Units.km(t.distanceKm) / 10.0, 0.1)), 12f, Ui.DIM), ui.lp(8))
        }, ui.lp(6))
        }
        if (TripSections.on("turns")) { title(parent, "Turns", "Left and right turns from the change of direction")
        parent.addView(turns(an), ui.lp(6)) }
        val gps = track.filter { it.lat != null && it.lon != null }
        val mp = track.getOrNull(an.maxIdx)
        if (TripSections.on("maxloc") && an.maxSpeed > 1 && mp?.lat != null && mp.lon != null && gps.size > 1) {
            title(parent, "Max Speed Location", "Where the top speed was reached")
            val place = ui.tv("…", 12f, Ui.DIM)
            parent.addView(LinearLayout(a).apply {
                orientation = LinearLayout.VERTICAL
                background = ui.rounded(Ui.CARD, 20); clipToOutline = true
                addView(TileMapView(a, true).apply { setPlace(mp.lat, mp.lon, 15) }, LinearLayout.LayoutParams(Ui.MATCH, ui.dp(150)))
                addView(LinearLayout(a).apply {
                    gravity = Gravity.CENTER_VERTICAL
                    setPadding(ui.dp(14), ui.dp(12), ui.dp(14), ui.dp(12))
                    addView(ui.vbox().apply {
                        addView(ui.tv("MAX SPEED", 10f, Ui.DIM, true))
                        addView(ui.tv("%.0f %s".format(Units.spd(an.maxSpeed), Units.spdLabel), 28f, Ui.WHITE, true))
                        addView(place)
                    }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                    addView(ui.tv(ui.date(mp.t, "HH:mm:ss"), 12f, Ui.DIM))
                    addView(ui.iconView(Ic.CHEV, Ui.DIM, 16), LinearLayout.LayoutParams(ui.dp(16), ui.dp(16)).apply { leftMargin = ui.dp(8); gravity = Gravity.CENTER_VERTICAL })
                })
                setOnClickListener { a.selectedTripId = t.id; a.replayMaxIdx = an.maxIdx; a.show("TripReplay") }
                ui.pressAnim(this)
            }, ui.lp(6))
            Geo.name(a, mp.lat, mp.lon) { place.text = it }
        }
    }

    private fun timeAtSpeed(an: TripAn): View {
        var byDist = false
        val root = card()
        val ring = RingView(a)
        val legend = ui.vbox()
        val hdr = LinearLayout(a).apply { gravity = Gravity.CENTER_VERTICAL }
        val tTime = ui.tv("Time", 12f, Ui.WHITE, true); val tDist = ui.tv("Distance", 12f, Ui.DIM, true)
        fun refresh() {
            val vals = if (byDist) an.kmB else an.secB
            val total = vals.sum()
            ring.set(vals, if (byDist) "%.1f".format(Units.km(total)) else mins(total), if (byDist) Units.distLabel else "Total")
            legend.removeAllViews()
            for (i in 0..5) legend.addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL; setPadding(0, ui.dp(4), 0, ui.dp(4))
                addView(View(a).apply { background = ui.rounded(TripAn.cols[i], 20) }, LinearLayout.LayoutParams(ui.dp(8), ui.dp(8)).apply { rightMargin = ui.dp(6) })
                addView(ui.tv(TripAn.names[i], 12f, Ui.WHITE), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(ui.tv(if (byDist) "%.1f".format(Units.km(vals[i])) else mins(vals[i]), 11f, Ui.DIM))
                addView(ui.tv("%.0f%%".format(if (total > 0) vals[i] * 100 / total else 0.0), 11f, Ui.DIM).apply { gravity = Gravity.END }, LinearLayout.LayoutParams(ui.dp(38), Ui.WRAP))
            })
            tTime.setTextColor(if (byDist) Ui.DIM else Ui.WHITE); tDist.setTextColor(if (byDist) Ui.WHITE else Ui.DIM)
            tTime.background = if (byDist) null else ui.rounded(Color.parseColor("#33FFFFFF"), 10)
            tDist.background = if (byDist) ui.rounded(Color.parseColor("#33FFFFFF"), 10) else null
        }
        tTime.setPadding(ui.dp(12), ui.dp(6), ui.dp(12), ui.dp(6)); tDist.setPadding(ui.dp(12), ui.dp(6), ui.dp(12), ui.dp(6))
        tTime.setOnClickListener { byDist = false; refresh() }; tDist.setOnClickListener { byDist = true; refresh() }
        hdr.addView(ui.vbox().apply { addView(ui.tv("Time at Speed", 16f, Ui.WHITE, true)); addView(ui.tv(Units.spdLabel, 12f, Ui.DIM)) }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
        hdr.addView(tTime); hdr.addView(tDist)
        root.addView(hdr)
        root.addView(LinearLayout(a).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(ring, LinearLayout.LayoutParams(ui.dp(130), ui.dp(130)).apply { rightMargin = ui.dp(14) })
            addView(legend, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
        }, ui.lp(10))
        refresh()
        return root
    }

    private fun violations(an: TripAn, limits: List<Int?>?): View = card().apply {
        val hasData = limits != null && limits.any { (it ?: 0) > 0 }
        // a dim chevron at the right of the heading shows that the card opens the full report (only when there is limit data), as on the iPhone
        head(this, Ic.WARN, Ui.BAD, "Speed Limit Violations", if (hasData) ui.iconView(Ic.CHEV, Ui.DIM, 16) else null)
        if (!hasData) {
            addView(ui.tv("No road speed-limit data was recorded on this drive. Turn on the Road assistant before driving to see violations.", 13f, Ui.DIM), ui.lp(8))
        } else {
            val peak = an.viol.maxOrNull() ?: 0.0
            val minor = an.viol.count { it <= 10 }; val mod = an.viol.count { it > 10 && it <= 20 }; val sev = an.viol.count { it > 20 }
            addView(ui.row(
                ui.vbox().apply { addView(ui.tv("${an.viol.size}", 32f, if (an.viol.isEmpty()) Ui.GOOD else Ui.BAD, true)); addView(ui.tv("violations", 11f, Ui.DIM)) },
                ui.vbox().apply { gravity = Gravity.END; addView(ui.tv("+%.0f %s".format(Units.spd(peak), Units.spdLabel), 22f, Ui.WHITE, true).apply { gravity = Gravity.END }); addView(ui.tv("peak over limit", 11f, Ui.DIM).apply { gravity = Gravity.END }) }), ui.lp(8))
            // the three counts, each with its own coloured dot (yellow, orange, red), like the iPhone
            val dots = android.text.SpannableStringBuilder()
            fun part(col: Int, txt: String) {
                val at = dots.length
                dots.append("●")
                dots.setSpan(android.text.style.ForegroundColorSpan(col), at, at + 1, android.text.Spannable.SPAN_EXCLUSIVE_EXCLUSIVE)
                dots.append(" ").append(txt)
            }
            part(Ui.WARN, "$minor minor"); dots.append("   ")
            part(Color.parseColor("#FF9500"), "$mod moderate"); dots.append("   ")
            part(Ui.BAD, "$sev severe")
            addView(ui.tv("", 11f, Ui.DIM).apply { text = dots }, ui.lp(8))
        }
    }

    private fun turns(an: TripAn): View = card().apply {
        head(this, Ic.NAV, Ui.ACC, "Turns")
        val tot = an.left + an.right
        val bal = when { tot == 0 -> "No clear turns found"; abs(an.left - an.right) <= max(1, tot / 10) -> "Nicely balanced"; an.left > an.right -> "Mostly left turns"; else -> "Mostly right turns" }
        val frac = if (tot == 0) 0.5f else an.left.toFloat() / tot
        addView(ui.row(
            ui.vbox().apply { addView(ui.tv("${an.left}", 32f, Ui.ACC, true)); addView(ui.tv("Left", 11f, Ui.DIM)) },
            ui.vbox().apply { gravity = Gravity.END; addView(ui.tv("${an.right}", 32f, Color.rgb(255, 153, 51), true).apply { gravity = Gravity.END }); addView(ui.tv("Right", 11f, Ui.DIM).apply { gravity = Gravity.END }) }), ui.lp(6))
        addView(LinearLayout(a).apply {
            addView(View(a).apply { background = ui.rounded(Ui.ACC, 8) }, LinearLayout.LayoutParams(0, ui.dp(8), max(frac, 0.04f)))
            addView(View(a).apply { background = ui.rounded(Color.rgb(255, 153, 51), 8) }, LinearLayout.LayoutParams(0, ui.dp(8), max(1f - frac, 0.04f)))
        }, ui.lp(10))
        addView(ui.tv(bal, 14f, Ui.WHITE, true).apply { gravity = Gravity.CENTER }, ui.lp(10))
    }
}


/** Timed acceleration run between two speeds (km/h), found while walking through a drive's GPS points. */
class SprintTrack(val from: Double, val to: Double) {
    private var armed = false; private var t0 = 0.0; private var top = 0.0   // run under way, start time, best speed so far
    val times = ArrayList<Double>()                                        // seconds taken by every clean run
    /** Feed the next point: previous speed, this speed and the time in seconds. */
    fun feed(prev: Double, v: Double, t: Double) {
        if (from <= 0) { if (v <= 2) { armed = true; t0 = t; top = v; return } }          // from standstill: clock starts at the last stopped point
        else if (!armed && prev < from && v >= from && v < to) { armed = true; t0 = t; top = v; return }   // rolling start
        if (!armed) return
        top = maxOf(top, v)
        if (v < top - 8) armed = false                                      // lifted off or braked: not a clean run
        else if (v >= to) { val d = t - t0; if (d > 0 && d <= 60) times.add(d); armed = false }
    }
}
