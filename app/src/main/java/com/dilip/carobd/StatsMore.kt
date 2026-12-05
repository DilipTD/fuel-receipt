package com.dilip.carobd

// FILE: StatsMore.kt
// WHAT: Statistics extras – speed charts, ranked trip lists (avg speed, distance, elevation, G-force), sprint records,
//       top driving days, cities explored, compare trips, GPX imports, trip videos, period insights, Stats Card editor.
// DEBUG: StatX.* derive elevation / G-force / speed buckets from the saved track; StatX.cities geocodes trip starts once and caches them.

import android.app.AlertDialog
import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import android.view.Gravity
import android.view.View
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import java.util.Calendar
import java.util.Locale

object StatX {
    private val elev = HashMap<Long, Double>()
    private val gf = HashMap<Long, Pair<Double, Double>>()

    fun elevation(t: Trip): Double = elev.getOrPut(t.id) {
        val alts = try { Db.track(t.id).mapNotNull { it.pids?.get(TrackKeys.ALT) } } catch (_: Exception) { emptyList() }
        var gain = 0.0; var ref = alts.firstOrNull() ?: 0.0
        for (v in alts) { if (v - ref >= 2) { gain += v - ref; ref = v } else if (v < ref) ref = v }
        gain
    }

    /** (max acceleration g, max braking g) from the speed trace. */
    fun gforce(t: Trip): Pair<Double, Double> = gf.getOrPut(t.id) {
        val p = try { Db.track(t.id) } catch (_: Exception) { emptyList() }
        var a = 0.0; var b = 0.0
        for (i in 1 until p.size) {
            val dt = (p[i].t - p[i - 1].t) / 1000.0
            if (dt < 0.4 || dt > 3) continue
            val g = (p[i].speed - p[i - 1].speed) / 3.6 / dt / 9.81
            if (g > 0) a = maxOf(a, minOf(g, 1.2)) else b = maxOf(b, minOf(-g, 1.5))
        }
        a to b
    }

    /** seconds and km in 0–20, 20–40, 40–60, 60–80, 80+ km/h */
    fun atSpeed(list: List<Trip>): Pair<DoubleArray, DoubleArray> {
        val tm = DoubleArray(5); val km = DoubleArray(5)
        for (t in list) {
            val p = try { Db.track(t.id) } catch (_: Exception) { continue }
            for (i in 1 until p.size) {
                val dt = minOf((p[i].t - p[i - 1].t) / 1000.0, 5.0)
                if (dt <= 0) continue
                val v = p[i].speed
                val k = when { v >= 80 -> 4; v >= 60 -> 3; v >= 40 -> 2; v >= 20 -> 1; else -> 0 }
                tm[k] += dt; km[k] += v / 3600.0 * dt
            }
        }
        return tm to km
    }

    val binLabels = listOf("0-30", "30-60", "60-90", "90-120", "120-150", "150+")
    fun maxBins(list: List<Trip>): List<Double> { val b = DoubleArray(6); list.filter { it.maxSpeed > 0 }.forEach { b[minOf(5, (it.maxSpeed / 30).toInt())] += 1.0 }; return b.toList() }
    fun hours(list: List<Trip>): List<Double> { val h = DoubleArray(24); list.forEach { h[StatCalc.cal(it.start).get(Calendar.HOUR_OF_DAY)] += 1.0 }; return h.toList() }
    fun weekday(list: List<Trip>): Pair<List<Double>, List<Double>> {
        val d = DoubleArray(7); val n = DoubleArray(7)
        for (t in list) { val w = (StatCalc.cal(t.start).get(Calendar.DAY_OF_WEEK) + 5) % 7; d[w] += Units.km(t.distanceKm); n[w] += 1.0 }
        return d.toList() to n.toList()
    }

    /* ---- cities ---- */
    private fun sp(ctx: Context) = ctx.getSharedPreferences("statcities", Context.MODE_PRIVATE)
    fun city(ctx: Context, t: Trip): String? = sp(ctx).getString(t.id.toString(), null)
    @Volatile private var busy = false
    fun resolve(ctx: Context, list: List<Trip>, done: () -> Unit) {
        if (busy) return
        val todo = list.filter { sp(ctx).getString(it.id.toString(), null) == null }
        if (todo.isEmpty()) return
        busy = true
        Thread {
            try {
                if (!android.location.Geocoder.isPresent()) return@Thread
                val g = android.location.Geocoder(ctx, Locale.getDefault())
                for (t in todo.take(60)) {
                    val p = try { Db.track(t.id).firstOrNull { it.lat != null && it.lon != null } } catch (_: Exception) { null }
                    val name = if (p == null) "" else try {
                        @Suppress("DEPRECATION") val r = g.getFromLocation(p.lat!!, p.lon!!, 1)?.firstOrNull()
                        r?.locality ?: r?.subAdminArea ?: r?.adminArea ?: ""
                    } catch (_: Exception) { null } ?: break
                    sp(ctx).edit().putString(t.id.toString(), name).apply()
                }
            } finally { busy = false }
            (ctx as? android.app.Activity)?.runOnUiThread(done)
        }.start()
    }
}

class StatDonutView(ctx: Context, private val parts: List<Double>, private val center: String, private val sub: String) : View(ctx) {
    private val colors = intArrayOf(Color.rgb(255, 210, 51), Color.rgb(255, 173, 51), Color.rgb(255, 140, 51), Color.rgb(255, 107, 64), Color.rgb(230, 64, 64))
    private val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = 40f }
    private val tp = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE; textAlign = Paint.Align.CENTER; typeface = Typeface.DEFAULT_BOLD }
    override fun onDraw(c: Canvas) {
        val total = parts.sum().coerceAtLeast(0.0001)
        val r = RectF(30f, 30f, width - 30f, height - 30f)
        var start = -90f
        parts.forEachIndexed { i, v -> val sw = (v / total * 360).toFloat(); p.color = colors[i % 5]; if (sw > 0.5f) c.drawArc(r, start, sw - 1f, false, p); start += sw }
        tp.textSize = 46f; c.drawText(center, width / 2f, height / 2f + 8f, tp)
        tp.textSize = 26f; tp.color = Color.GRAY; tp.typeface = Typeface.DEFAULT; c.drawText(sub, width / 2f, height / 2f + 42f, tp); tp.color = Color.WHITE; tp.typeface = Typeface.DEFAULT_BOLD
    }
    companion object { val dotColors = intArrayOf(Color.rgb(255, 210, 51), Color.rgb(255, 173, 51), Color.rgb(255, 140, 51), Color.rgb(255, 107, 64), Color.rgb(230, 64, 64)) }
}

internal class StatsMore(private val a: MainActivity, private val box: LinearLayout, private val su: StatUi) {
    private val ui get() = a.ui

    private fun head(t: String, sub: String = "") {
        box.addView(ui.tv(t, 17f, Ui.WHITE, true), ui.lp(14))
        if (sub.isNotEmpty()) box.addView(ui.tv(sub, 11f, Ui.DIM))
    }
    private fun info(ic: Ic, col: Int, title: String, body: String) {
        box.addView(LinearLayout(a).apply {
            gravity = Gravity.CENTER_VERTICAL; background = ui.rounded(Ui.CARD, 16); setPadding(ui.dp(12), ui.dp(12), ui.dp(12), ui.dp(12))
            addView(ui.badge(ic, col, 40), LinearLayout.LayoutParams(ui.dp(40), ui.dp(40)).apply { rightMargin = ui.dp(12) })
            addView(ui.vbox().apply { addView(ui.tv(title, 14f, Ui.WHITE, true)); addView(ui.tv(body, 12f, Ui.DIM)) }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
        }, ui.lp(8))
    }
    private fun rank(i: Int, date: Long, sub: String, meta: String, value: String, color: Int) {
        box.addView(LinearLayout(a).apply {
            gravity = Gravity.CENTER_VERTICAL; background = ui.rounded(Ui.CARD, 14); setPadding(ui.dp(14), ui.dp(12), ui.dp(14), ui.dp(12))
            addView(ui.tv("#$i", 13f, if (i == 1) Ui.GOOD else Ui.ORANGE, true), LinearLayout.LayoutParams(ui.dp(38), Ui.WRAP))
            addView(ui.vbox().apply {
                addView(ui.tv(ui.date(date, "d MMM yyyy") + if (sub.isNotEmpty()) "  ·  $sub" else "", 14f, Ui.WHITE, true))
                addView(ui.tv(meta, 11f, Ui.DIM))
            }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            addView(ui.tv(value, 17f, if (i == 1) color else Ui.WHITE, true))
        }, ui.lp(6))
    }

    /* ---------- hub cards ---------- */

    fun speedCards(list: List<Trip>) {
        head("Speed Distribution", "Number of trips by max speed reached (${Units.spdLabel})")
        box.addView(su.card().apply { addView(su.bars(StatX.maxBins(list), StatX.binLabels, Ui.ORANGE)) }, ui.lp(6))
        var dist = false
        val (tm, km) = StatX.atSpeed(list)
        val host = su.card()
        fun draw() {
            host.removeAllViews()
            val vals = (if (dist) km else tm).toList(); val total = vals.sum()
            host.addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL
                addView(ui.vbox().apply { addView(ui.tv(if (dist) "Distance at Speed" else "Time at Speed", 15f, Ui.WHITE, true)); addView(ui.tv(Units.spdLabel, 11f, Ui.DIM)) }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(ui.btn("Time", if (!dist) Ui.ACC else Ui.CARD) { dist = false; draw() })
                addView(ui.btn("Distance", if (dist) Ui.ACC else Ui.CARD) { dist = true; draw() })
            })
            val labs = listOf("0–20", "20–40", "40–60", "60–80", "80+")
            host.addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL
                addView(StatDonutView(a, vals, if (dist) "%.1f".format(Locale.US, Units.km(total)) else StatCalc.dur(total), if (dist) Units.distLabel else "Total"), LinearLayout.LayoutParams(ui.dp(120), ui.dp(120)))
                addView(ui.vbox().apply {
                    vals.forEachIndexed { i, v ->
                        addView(LinearLayout(a).apply {
                            gravity = Gravity.CENTER_VERTICAL
                            addView(View(a).apply { background = ui.rounded(StatDonutView.dotColors[i], 4) }, LinearLayout.LayoutParams(ui.dp(8), ui.dp(8)).apply { rightMargin = ui.dp(6) })
                            addView(ui.tv(labs[i], 12f, Ui.WHITE), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                            addView(ui.tv(if (dist) "%.2f %s".format(Locale.US, Units.km(v), Units.distLabel) else StatCalc.dur(v), 11f, Ui.DIM))
                            addView(ui.tv("  %.0f%%".format(Locale.US, if (total > 0) v / total * 100 else 0.0), 11f, Ui.DIM))
                        }, ui.lp(3))
                    }
                }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            }, ui.lp(8))
        }
        draw()
        box.addView(host, ui.lp(10))
    }

    fun hero(list: List<Trip>) {
        val top = list.maxByOrNull { it.maxSpeed } ?: return
        if (top.maxSpeed <= 0) return
        box.addView(su.card().apply {
            gravity = Gravity.CENTER_HORIZONTAL
            addView(ui.tv("%.0f %s".format(Locale.US, Units.spd(top.maxSpeed), Units.spdLabel), 40f, Ui.WHITE, true).apply { gravity = Gravity.CENTER })
            addView(ui.tv(ui.date(top.start, "d MMM yyyy"), 12f, Ui.DIM).apply { gravity = Gravity.CENTER })
        }, ui.lp(2))
    }

    /* ---------- ranked pages ---------- */

    private var braking = false
    fun ranked(list: List<Trip>, kind: String, redraw: () -> Unit) {
        val title = mapOf("max" to "Max Speed", "avg" to "Average Speed", "dist" to "Distance", "elev" to "Elevation Gain", "g" to "Max G-Force")[kind] ?: ""
        val (ic, col, text) = when (kind) {
            "avg" -> Triple(Ic.GAUGE, Ui.CYAN, "The average speed maintained throughout each trip, excluding time spent stationary.")
            "dist" -> Triple(Ic.ROUTE, Ui.ACC, "Total distance covered per trip. Ranked from longest to shortest journey.")
            "elev" -> Triple(Ic.NAV, Ui.GOOD, "Total elevation gained during each trip - the sum of all uphill sections climbed.")
            "g" -> Triple(Ic.PULSE, Ui.PINK, "The hardest acceleration and braking in each trip. Measured via GPS, so cornering is not included.")
            else -> Triple(Ic.BOLT, Ui.ORANGE, "The highest speed reached in each trip, ranked from fastest to slowest.")
        }
        info(ic, col, title, text)
        if (kind == "g") box.addView(ui.row(
            ui.btn("Acceleration", if (!braking) Ui.ACC else Ui.CARD) { braking = false; redraw() },
            ui.btn("Braking", if (braking) Ui.ACC else Ui.CARD) { braking = true; redraw() }), ui.lp(8))
        head(title)
        fun v(t: Trip): Double = when (kind) {
            "avg" -> t.movingAvgSpeed; "dist" -> t.distanceKm; "elev" -> StatX.elevation(t)
            "g" -> StatX.gforce(t).let { if (braking) it.second else it.first }
            else -> t.maxSpeed
        }
        fun txt(x: Double) = when (kind) {
            "avg", "max" -> su.spd(x); "dist" -> su.dist(x); "elev" -> "%.0f m".format(Locale.US, x); else -> "%.2f G".format(Locale.US, x)
        }
        val ranked = list.map { it to v(it) }.filter { it.second > 0 }.sortedByDescending { it.second }.take(10)
        if (ranked.isEmpty()) box.addView(ui.tv("Complete trips to see records here.", 13f, Ui.DIM), ui.lp(12))
        ranked.forEachIndexed { i, (t, x) ->
            rank(i + 1, t.start, StatX.city(a, t) ?: "", StatCalc.dur(t.durationS) + " · " + su.dist(t.distanceKm), txt(x), if (kind == "g") (if (braking) Ui.BAD else Ui.GOOD) else col)
        }
        StatX.resolve(a, list) { }
    }

    fun sprint(list: List<Trip>) {
        info(Ic.BOLT, Ui.CYAN, "How Sprint Records work", "Sprints are timed automatically whenever you accelerate from a standstill. The fastest times are listed first.")
        head("0 → 100 ${Units.spdLabel}")
        val r = list.filter { it.best0100 > 0 }.sortedBy { it.best0100 }.take(10)
        if (r.isEmpty()) box.addView(ui.tv("No sprints recorded yet. Accelerate from a standstill to 100 km/h on a quiet, legal road.", 13f, Ui.DIM), ui.lp(10))
        r.forEachIndexed { i, t -> rank(i + 1, t.start, "", su.dist(t.distanceKm), "%.2f s".format(Locale.US, t.best0100), Ui.CYAN) }
    }

    fun topDaysList(list: List<Trip>): List<Pair<Long, List<Trip>>> = list.groupBy { StatCalc.dayStart(it.start) }.toList().sortedByDescending { it.second.sumOf { t -> t.distanceKm } }

    fun topDays(list: List<Trip>) {
        box.addView(su.card().apply {
            gravity = Gravity.CENTER_HORIZONTAL
            addView(ui.iconView(Ic.ROUTE, Ui.CYAN, 28))
            addView(ui.tv("Your Longest Days", 17f, Ui.WHITE, true).apply { gravity = Gravity.CENTER }, ui.lp(6))
            addView(ui.tv("The 10 days you drove the most distance, ranked from highest to lowest.", 12f, Ui.DIM).apply { gravity = Gravity.CENTER }, ui.lp(4))
        }, ui.lp(4))
        topDaysList(list).take(10).forEachIndexed { i, (d, ts) ->
            box.addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL; background = ui.rounded(Ui.CARD, 14); setPadding(ui.dp(14), ui.dp(12), ui.dp(14), ui.dp(12))
                addView(ui.tv("#${i + 1}", 13f, Ui.ORANGE, true), LinearLayout.LayoutParams(ui.dp(38), Ui.WRAP))
                addView(ui.vbox().apply {
                    addView(ui.tv(su.dist(ts.sumOf { it.distanceKm }), 17f, Ui.WHITE, true))
                    addView(ui.tv(ui.date(d, "EEE, d MMM yyyy") + " · ${ts.size} trip${if (ts.size == 1) "" else "s"} · " + StatCalc.dur(ts.sumOf { it.durationS }), 11f, Ui.DIM))
                })
            }, ui.lp(6))
        }
    }

    /* ---------- cities ---------- */
    private var citiesScope = 0
    private var citiesRecent = false
    fun cityCount(list: List<Trip>) = list.mapNotNull { StatX.city(a, it) }.filter { it.isNotEmpty() }.toSet().size

    fun cities(list: List<Trip>, redraw: () -> Unit) {
        box.addView(ui.row(*listOf("All Time", "Year", "Month").mapIndexed { i, l -> ui.btn(l, if (citiesScope == i) Ui.ACC else Ui.CARD) { citiesScope = i; redraw() } }.toTypedArray()), ui.lp(4))
        val now = Calendar.getInstance()
        val scoped = list.filter { t ->
            val c = StatCalc.cal(t.start)
            citiesScope == 0 || (c.get(Calendar.YEAR) == now.get(Calendar.YEAR) && (citiesScope == 1 || c.get(Calendar.MONTH) == now.get(Calendar.MONTH)))
        }
        val named = scoped.mapNotNull { t -> StatX.city(a, t)?.takeIf { it.isNotEmpty() }?.let { t to it } }
        val grouped = named.groupBy { it.second }
        val count = grouped.size
        val goal = listOf(3, 5, 10, 25, 50, 100).firstOrNull { it > count } ?: (count + 50)
        box.addView(su.card().apply {
            addView(ui.tv("$count", 48f, Ui.WHITE, true)); addView(ui.tv("cities explored", 13f, Ui.DIM))
            addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL
                addView(su.bar(count.toDouble() / goal, Ui.CYAN), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(ui.tv("  $count/$goal", 13f, Ui.WHITE, true))
            }, ui.lp(10))
        }, ui.lp(10))
        named.maxByOrNull { it.first.start }?.let { (t, c) ->
            box.addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL; background = ui.rounded(Ui.CARD, 14); setPadding(ui.dp(14), ui.dp(12), ui.dp(14), ui.dp(12))
                addView(ui.vbox().apply { addView(ui.tv("LATEST", 10f, Ui.DIM, true)); addView(ui.tv(c, 16f, Ui.WHITE, true)) }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(ui.tv(ui.date(t.start, "d MMM yyyy"), 12f, Ui.DIM))
            }, ui.lp(8))
        }
        box.addView(ui.row(ui.btn("Most Visited", if (!citiesRecent) Ui.ACC else Ui.CARD) { citiesRecent = false; redraw() }, ui.btn("Most Recent", if (citiesRecent) Ui.ACC else Ui.CARD) { citiesRecent = true; redraw() }), ui.lp(10))
        val rows = grouped.map { Triple(it.key, it.value.size, it.value.maxOf { p -> p.first.start }) }
            .sortedWith(if (citiesRecent) compareByDescending { it.third } else compareByDescending<Triple<String, Int, Long>> { it.second }.thenByDescending { it.third })
        rows.forEachIndexed { i, (name, n, last) ->
            box.addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL; background = ui.rounded(Ui.CARD, 14); setPadding(ui.dp(14), ui.dp(12), ui.dp(14), ui.dp(12))
                addView(ui.tv("${i + 1}", 13f, Ui.ORANGE, true), LinearLayout.LayoutParams(ui.dp(30), Ui.WRAP))
                addView(ui.vbox().apply { addView(ui.tv(name, 15f, Ui.WHITE, true)); addView(ui.tv(ui.date(last, "d MMM yyyy"), 11f, Ui.DIM)) }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(ui.tv("$n trip${if (n == 1) "" else "s"}", 12f, Ui.DIM))
            }, ui.lp(6))
        }
        if (list.any { StatX.city(a, it) == null }) box.addView(ui.tv("Finding the cities of your trips…", 12f, Ui.DIM), ui.lp(10))
        StatX.resolve(a, list, redraw)
    }

    /* ---------- trip library ---------- */
    private var cmpA: Trip? = null
    private var cmpB: Trip? = null

    fun compare(list: List<Trip>, redraw: () -> Unit) {
        info(Ic.REFRESH, Ui.CYAN, "Compare two trips side-by-side", "Pick two trips to see every difference in distance, speed, time and fuel.")
        fun slot(n: String, t: Trip?, col: Int, set: (Trip) -> Unit) {
            box.addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL; background = ui.rounded(Ui.CARD, 14); setPadding(ui.dp(14), ui.dp(14), ui.dp(14), ui.dp(14))
                addView(ui.tv(n, 15f, col, true), LinearLayout.LayoutParams(ui.dp(34), Ui.WRAP))
                addView(ui.vbox().apply {
                    addView(ui.tv(if (t == null) "Trip $n" else "Trip " + ui.date(t.start, "dd MMM yy HH:mm"), 15f, Ui.WHITE, true))
                    addView(ui.tv(if (t == null) "Tap to choose a trip" else su.dist(t.distanceKm) + " · " + StatCalc.dur(t.durationS), 11f, Ui.DIM))
                }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(ui.iconView(Ic.CHEV, Ui.DIM, 18))
                setOnClickListener {
                    val items = list.sortedByDescending { it.start }.take(60)
                    AlertDialog.Builder(a).setTitle("Choose a trip").setItems(items.map { ui.date(it.start, "dd MMM yyyy HH:mm") + "  ·  " + su.dist(it.distanceKm) }.toTypedArray()) { _, i -> set(items[i]); redraw() }.show()
                }
            }, ui.lp(8))
        }
        slot("A", cmpA, Ui.CYAN) { cmpA = it }
        box.addView(ui.tv("VS", 11f, Ui.DIM, true).apply { gravity = Gravity.CENTER }, ui.lp(6))
        slot("B", cmpB, Ui.ORANGE) { cmpB = it }
        val x = cmpA; val y = cmpB
        if (x != null && y != null) {
            val c = su.card()
            fun row(l: String, p: String, q: String) = c.addView(LinearLayout(a).apply {
                addView(ui.tv(l, 13f, Ui.DIM), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(ui.tv(p, 14f, Ui.WHITE, true).apply { gravity = Gravity.CENTER }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(ui.tv(q, 14f, Ui.ORANGE, true).apply { gravity = Gravity.END }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            }, ui.lp(8))
            row("Distance", su.dist(x.distanceKm), su.dist(y.distanceKm))
            row("Duration", StatCalc.dur(x.durationS), StatCalc.dur(y.durationS))
            row("Avg speed", su.spd(x.movingAvgSpeed), su.spd(y.movingAvgSpeed))
            row("Max speed", su.spd(x.maxSpeed), su.spd(y.maxSpeed))
            row("Idle", StatCalc.dur(x.idleS), StatCalc.dur(y.idleS))
            row("Fuel", "%.2f".format(Locale.US, x.fuel), "%.2f".format(Locale.US, y.fuel))
            row("Economy", x.kmpl?.let { ui.econ(it) } ?: "--", y.kmpl?.let { ui.econ(it) } ?: "--")
            row("Score", "${x.score}", "${y.score}")
            row("Difference", "%+.1f %s".format(Locale.US, Units.km(y.distanceKm - x.distanceKm), Units.distLabel), StatCalc.dur(Math.abs(y.durationS - x.durationS)) + if (y.durationS < x.durationS) " faster" else " slower")
            box.addView(c, ui.lp(10))
        }
    }

    fun gpx(list: List<Trip>) {
        val l = list.filter { it.imported }.sortedByDescending { it.start }
        box.addView(ui.btn("+  Import GPX", Ui.ACC) { TripListTools(a, ui).pickGpx() }, ui.lp(4))
        if (l.isEmpty()) box.addView(ui.tv("No imported GPX trips yet. Tap Import GPX to add one.", 13f, Ui.DIM), ui.lp(30))
        l.forEach { t ->
            box.addView(su.card().apply {
                addView(ui.tv(t.name.ifEmpty { "Trip " + ui.date(t.start, "dd MMM yy HH:mm") }, 16f, Ui.WHITE, true))
                addView(ui.tv(ui.date(t.start, "d MMMM yyyy"), 12f, Ui.DIM))
                addView(ui.tv(ui.date(t.start, "h:mm a") + "   " + StatCalc.dur(t.durationS), 11f, Ui.DIM), ui.lp(4))
                addView(ui.tv(su.dist(t.distanceKm) + "   max " + su.spd(t.maxSpeed) + "   avg " + su.spd(t.movingAvgSpeed), 12f, Ui.WHITE), ui.lp(4))
            }, ui.lp(8))
        }
        box.addView(ui.tv("Stats from imported GPX files are calculated from GPS data and may vary from actual values depending on signal quality and recording conditions.", 10f, Ui.DIM).apply { gravity = Gravity.CENTER }, ui.lp(30))
    }

    fun videos() {
        box.addView(su.card().apply {
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(ui.dp(14), ui.dp(40), ui.dp(14), ui.dp(40))
            addView(ui.iconView(Ic.MONITOR, Ui.DIM, 38))
            addView(ui.tv("No trip videos yet", 16f, Ui.WHITE, true).apply { gravity = Gravity.CENTER }, ui.lp(8))
            addView(ui.tv("Trips you record with Drive Vision will appear here.", 12f, Ui.DIM).apply { gravity = Gravity.CENTER }, ui.lp(4))
        }, ui.lp(20))
    }

    /* ---------- period extras ---------- */

    fun periodExtras(list: List<Trip>, r: Pair<Long, Long>) {
        val hrs = StatX.hours(list)
        val (wd, wn) = StatX.weekday(list)
        val days = listOf("M", "T", "W", "T", "F", "S", "S")
        box.addView(LinearLayout(a).apply {
            gravity = Gravity.CENTER_VERTICAL; background = ui.rounded(Ui.CARD, 16); setPadding(ui.dp(14), ui.dp(12), ui.dp(14), ui.dp(12))
            addView(ui.iconView(Ic.CLOCK, Ui.CYAN, 22), LinearLayout.LayoutParams(ui.dp(30), ui.dp(30)).apply { rightMargin = ui.dp(10) })
            addView(ui.vbox().apply { addView(ui.tv("Time Insights", 14f, Ui.WHITE, true)); addView(ui.tv("Activity clock, hourly bars & daypart breakdown", 11f, Ui.DIM)) }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            addView(ui.iconView(Ic.CHEV, Ui.DIM, 18))
            setOnClickListener { timeInsights(hrs) }
        }, ui.lp(12))
        head("Activity", "Daily driving activity")
        box.addView(su.card().apply { addView(activityGrid(list, r)) }, ui.lp(6))
        head("Distance by Day", "Total distance by day of week (${Units.distLabel})")
        box.addView(su.card().apply { addView(su.bars(wd, days, Ui.CYAN)) }, ui.lp(6))
        head("Day of Week", "Trip count by day")
        box.addView(su.card().apply { addView(su.bars(wn, days, Ui.CYAN)) }, ui.lp(6))
        head("Peak Driving Hours", "Number of trips started by hour of day")
        box.addView(su.card().apply { addView(su.bars(hrs, emptyList(), Ui.CYAN)) }, ui.lp(6))
        head("Trips (${list.size})")
    }

    private fun timeInsights(hrs: List<Double>) {
        val parts = listOf("Night (0–6)" to 0..5, "Morning (6–12)" to 6..11, "Afternoon (12–18)" to 12..17, "Evening (18–24)" to 18..23)
        val txt = parts.joinToString("\n") { (n, r) -> "$n: ${r.sumOf { hrs[it] }.toInt()} trips" }
        AlertDialog.Builder(a).setTitle("Time Insights").setMessage(txt).setPositiveButton("OK", null).show()
    }

    private fun activityGrid(list: List<Trip>, r: Pair<Long, Long>): View {
        var distance = false
        val host = ui.vbox()
        fun draw() {
            host.removeAllViews()
            host.addView(ui.row(ui.btn("Trips", if (!distance) Ui.ACC else Ui.CARD) { distance = false; draw() }, ui.btn("Distance", if (distance) Ui.ACC else Ui.CARD) { distance = true; draw() }))
            val c = StatCalc.cal(r.first).apply { firstDayOfWeek = Calendar.MONDAY; add(Calendar.DAY_OF_YEAR, -((get(Calendar.DAY_OF_WEEK) + 5) % 7)) }
            val end = minOf(r.second, System.currentTimeMillis() + 7 * 86_400_000L)
            val byDay = list.groupBy { StatCalc.dayStart(it.start) }
            val cells = ArrayList<Pair<Long, Double>>()
            while (c.timeInMillis < end && cells.size < 400) {
                val d = StatCalc.dayStart(c.timeInMillis); val l = byDay[d] ?: emptyList()
                cells.add(d to if (distance) Units.km(l.sumOf { it.distanceKm }) else l.size.toDouble())
                c.add(Calendar.DAY_OF_YEAR, 1)
            }
            val top = (cells.maxOfOrNull { it.second } ?: 1.0).coerceAtLeast(1.0)
            cells.chunked(7).forEach { wk ->
                host.addView(LinearLayout(a).apply {
                    wk.forEach { (d, v) ->
                        val inRange = d >= r.first && d < r.second
                        addView(ui.tv(if (cells.size <= 62) StatCalc.cal(d).get(Calendar.DAY_OF_MONTH).toString() else "", 9f, Ui.WHITE).apply {
                            gravity = Gravity.CENTER
                            background = ui.rounded(if (v > 0) Color.argb((90 + 165 * v / top).toInt(), 0, 200, 230) else Color.argb(14, 255, 255, 255), 5)
                            alpha = if (inRange) 1f else 0.35f
                        }, LinearLayout.LayoutParams(0, ui.dp(if (cells.size <= 62) 26 else 8), 1f).apply { setMargins(2, 2, 2, 2) })
                    }
                })
            }
        }
        draw()
        return host
    }

    /* ---------- Stats Card ---------- */

    private class CardOpts { var bg = 1; var title = ""; var overlay = 0; var font = 0; var color = Color.WHITE
        val fields = linkedMapOf("Date Range" to true, "Period" to true, "Trips" to true, "Distance" to true, "Max Speed" to true, "Duration" to true, "Avg Speed" to true) }

    private fun render(o: CardOpts, period: String, range: String, g: StatCalc.Agg): Bitmap {
        val w = 1020; val h = 1020
        val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        val cols = listOf(intArrayOf(Color.rgb(31, 31, 31), Color.rgb(13, 13, 13)), intArrayOf(Color.rgb(0, 140, 166), Color.rgb(5, 31, 51)),
            intArrayOf(Color.rgb(51, 38, 128), Color.rgb(10, 8, 38)), intArrayOf(Color.rgb(191, 89, 13), Color.rgb(38, 13, 5)))[o.bg]
        val bg = Paint(Paint.ANTI_ALIAS_FLAG).apply { shader = android.graphics.LinearGradient(0f, 0f, w.toFloat(), h.toFloat(), cols[0], cols[1], android.graphics.Shader.TileMode.CLAMP) }
        c.drawRoundRect(RectF(0f, 0f, w.toFloat(), h.toFloat()), 70f, 70f, bg)
        if (o.overlay == 1) c.drawRoundRect(RectF(0f, 0f, w.toFloat(), h.toFloat()), 70f, 70f, Paint().apply { color = Color.argb(22, 255, 255, 255) })
        if (o.overlay == 2) c.drawRoundRect(RectF(0f, 0f, w.toFloat(), h.toFloat()), 70f, 70f, Paint().apply { color = Color.argb(90, 0, 0, 0) })
        val face = when (o.font) { 1 -> Typeface.SERIF; 2 -> Typeface.MONOSPACE; 3 -> Typeface.SANS_SERIF; else -> Typeface.create("sans-serif-medium", Typeface.NORMAL) }
        val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = o.color; typeface = Typeface.create(face, Typeface.BOLD) }
        var y = 130f
        if (o.fields["Date Range"] == true || o.title.isNotEmpty()) { p.textSize = 64f; c.drawText(if (o.title.isEmpty()) range else o.title, 66f, y, p); y += 70f }
        if (o.fields["Period"] == true && o.title.isNotEmpty()) { p.textSize = 38f; p.alpha = 200; c.drawText(period, 66f, y, p); p.alpha = 255; y += 60f }
        val items = listOf("Trips" to "${g.n}", "Distance" to "%.1f %s".format(Locale.US, Units.km(g.dist), Units.distLabel), "Max Speed" to "%.0f %s".format(Locale.US, Units.spd(g.maxSpd), Units.spdLabel),
            "Duration" to StatCalc.dur(g.dur), "Avg Speed" to "%.0f %s".format(Locale.US, Units.spd(g.avgSpeed), Units.spdLabel)).filter { o.fields[it.first] == true }
        y = maxOf(y, 250f) + 40f
        items.forEachIndexed { i, (l, v) ->
            val x = if (i % 2 == 0) 66f else 540f
            if (i % 2 == 0 && i > 0) y += 190f
            p.textSize = 30f; p.alpha = 180; c.drawText(l.uppercase(), x, y, p); p.alpha = 255
            p.textSize = 70f; c.drawText(v, x, y + 80f, p)
        }
        p.textSize = 30f; p.alpha = 150; c.drawText("Dr. Vittu OBDII Pro", 66f, h - 60f, p)
        return bmp
    }

    fun cardDialog(list: List<Trip>, period: String, range: String) {
        val o = CardOpts(); val g = StatCalc.Agg(list)
        val col = ui.vbox().apply { setPadding(ui.dp(16), ui.dp(8), ui.dp(16), ui.dp(8)) }
        val img = ImageView(a).apply { adjustViewBounds = true }
        fun refresh() { img.setImageBitmap(render(o, period, range, g)) }
        col.addView(img, LinearLayout.LayoutParams(Ui.MATCH, ui.dp(300)))
        fun picker(label: String, names: List<String>, cur: () -> Int, set: (Int) -> Unit) {
            col.addView(ui.tv(label.uppercase(), 11f, Ui.DIM, true), ui.lp(12))
            col.addView(ui.row(*names.mapIndexed { i, n -> ui.btn(n, if (cur() == i) Ui.ACC else Ui.CARD) { set(i); refresh(); } }.toTypedArray()), ui.lp(4))
        }
        picker("Background", listOf("Dark", "Cyan", "Indigo", "Amber"), { o.bg }) { o.bg = it }
        col.addView(ui.tv("CUSTOM TITLE", 11f, Ui.DIM, true), ui.lp(12))
        val et = ui.edit("Optional title", ""); et.addTextChangedListener(object : android.text.TextWatcher {
            override fun afterTextChanged(s: android.text.Editable?) { o.title = s.toString(); refresh() }
            override fun beforeTextChanged(s: CharSequence?, st: Int, c: Int, af: Int) {}
            override fun onTextChanged(s: CharSequence?, st: Int, b: Int, c: Int) {}
        })
        col.addView(et, ui.lp(4))
        picker("Overlay", listOf("None", "Glass", "Dark"), { o.overlay }) { o.overlay = it }
        picker("Font", listOf("Rounded", "Serif", "Mono", "System"), { o.font }) { o.font = it }
        col.addView(ui.tv("TEXT COLOR", 11f, Ui.DIM, true), ui.lp(12))
        val sw = intArrayOf(Color.WHITE, Color.BLACK, Color.rgb(0, 220, 230), Color.rgb(255, 140, 50), Color.rgb(130, 230, 50), Color.rgb(255, 100, 150))
        col.addView(LinearLayout(a).apply { sw.forEach { cc -> addView(View(a).apply { background = ui.rounded(cc, 20); setOnClickListener { o.color = cc; refresh() } }, LinearLayout.LayoutParams(ui.dp(38), ui.dp(38)).apply { rightMargin = ui.dp(10) }) } }, ui.lp(4))
        col.addView(ui.tv("VISIBLE FIELDS", 11f, Ui.DIM, true), ui.lp(12))
        o.fields.keys.toList().forEach { f -> val s = ui.check(f, true); s.setOnCheckedChangeListener { _, v -> o.fields[f] = v; refresh() }; col.addView(s, ui.lp(4)) }
        refresh()
        fun save(): Uri? {
            val name = "stats_card_" + stamp() + ".png"
            return try {
                val v = ContentValues().apply { put(MediaStore.MediaColumns.DISPLAY_NAME, name); put(MediaStore.MediaColumns.MIME_TYPE, "image/png")
                    if (Build.VERSION.SDK_INT >= 29) put(MediaStore.MediaColumns.RELATIVE_PATH, "Pictures/CarOBD") }
                val u = a.contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, v)
                u?.let { a.contentResolver.openOutputStream(it)?.use { os -> render(o, period, range, g).compress(Bitmap.CompressFormat.PNG, 100, os) } }
                u
            } catch (_: Exception) { null }
        }
        AlertDialog.Builder(a).setTitle("Stats Card").setView(ui.scroll(col))
            .setPositiveButton("Share") { _, _ ->
                val u = save()
                if (u == null) ui.toast("Could not create the picture") else a.startActivity(android.content.Intent.createChooser(android.content.Intent(android.content.Intent.ACTION_SEND).setType("image/png")
                    .putExtra(android.content.Intent.EXTRA_STREAM, u).addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION), "Share stats card"))
            }
            .setNeutralButton("Save") { _, _ -> ui.toast(if (save() != null) "Saved to Pictures/CarOBD" else "Could not save") }
            .setNegativeButton("Close", null).show()
    }
}
