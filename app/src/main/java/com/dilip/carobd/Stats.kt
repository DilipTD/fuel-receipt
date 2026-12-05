package com.dilip.carobd

import android.app.DatePickerDialog
import android.graphics.Color
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import java.util.Calendar
import java.util.Locale

/* ============================ Statistics: overview, periods, records, trends, achievements ============================ */

object StatCalc {
    class Agg(list: List<Trip>) {
        val n = list.size
        val dist = list.sumOf { it.distanceKm }
        val dur = list.sumOf { it.durationS }
        val moving = list.sumOf { it.movingS }
        val idle = list.sumOf { it.idleS }
        val fuel = list.sumOf { it.fuel }
        val maxSpd = list.maxOfOrNull { it.maxSpeed } ?: 0.0
        val avgDist get() = if (n > 0) dist / n else 0.0
        val avgDur get() = if (n > 0) dur / n else 0.0
        val avgSpeed get() = if (moving > 0) dist / (moving / 3600.0) else 0.0
    }

    class Ach(val group: String, val title: String, val detail: String, val ic: Ic, val cur: Double, val goal: Double) {
        val done get() = cur >= goal
        val progress get() = (cur / goal).coerceIn(0.0, 1.0)
    }

    fun loadAll(): List<Trip> = try { Db.trips(ObdManager.vehicle.id, 0, 6000).filter { it.end > 0 } } catch (_: Exception) { emptyList() }
    fun load(): List<Trip> = try { Db.trips(ObdManager.vehicle.id, 0, 6000).filter { it.end > 0 && !it.excluded } } catch (_: Exception) { emptyList() }

    fun dur(s: Double): String {
        val t = s.toLong().coerceAtLeast(0); val h = t / 3600; val m = (t % 3600) / 60
        return when {
            h >= 24 -> "${h / 24}d ${h % 24}h"
            h > 0 -> "${h}h ${m}m"
            m > 0 -> "${m}m"
            else -> "${t}s"
        }
    }

    fun cal(t: Long): Calendar = Calendar.getInstance().apply { timeInMillis = t }

    fun dayStart(t: Long): Long = cal(t).apply {
        set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
    }.timeInMillis

    private fun dayGap(a: Long, b: Long) = Math.round((b - a) / 86_400_000.0).toInt()

    /** (current, best) run of consecutive days with at least one drive. */
    fun streaks(list: List<Trip>): Pair<Int, Int> {
        val days = list.map { dayStart(it.start) }.distinct().sorted()
        if (days.isEmpty()) return 0 to 0
        var best = 1; var run = 1
        for (i in 1 until days.size) {
            run = if (dayGap(days[i - 1], days[i]) == 1) run + 1 else 1
            if (run > best) best = run
        }
        if (dayGap(days.last(), dayStart(System.currentTimeMillis())) > 1) return 0 to best
        var cur = 1
        var i = days.size - 1
        while (i > 0 && dayGap(days[i - 1], days[i]) == 1) { cur++; i-- }
        return cur to best
    }

    fun achievements(list: List<Trip>): List<Ach> {
        val a = Agg(list)
        val st = streaks(list)
        val hours = a.dur / 3600.0
        val longest = list.maxOfOrNull { it.distanceKm } ?: 0.0
        val smooth = list.count { it.score >= 85 && it.distanceKm >= 2 }.toDouble()
        val early = list.count { cal(it.start).get(Calendar.HOUR_OF_DAY) < 6 }.toDouble()
        val night = list.count { cal(it.start).get(Calendar.HOUR_OF_DAY) >= 22 }.toDouble()
        val weekend = list.count { val d = cal(it.start).get(Calendar.DAY_OF_WEEK); d == Calendar.SATURDAY || d == Calendar.SUNDAY }.toDouble()
        val n = a.n.toDouble()
        val best = st.second.toDouble()
        return listOf(
            Ach("Distance", "Local", "Drive 100 km in total", Ic.PIN, a.dist, 100.0),
            Ach("Distance", "Explorer", "Drive 500 km in total", Ic.NAV, a.dist, 500.0),
            Ach("Distance", "Road Tripper", "Drive 1,000 km in total", Ic.ROUTE, a.dist, 1000.0),
            Ach("Distance", "Cross Country", "Drive 5,000 km in total", Ic.CAR, a.dist, 5000.0),
            Ach("Distance", "Globetrotter", "Drive 10,000 km in total", Ic.CLOUD, a.dist, 10000.0),
            Ach("Distance", "Around the World", "Drive 40,075 km, the Earth's circumference", Ic.FLAG, a.dist, 40075.0),
            Ach("Drives", "First Drive", "Record your first drive", Ic.FLAG, n, 1.0),
            Ach("Drives", "Regular", "Record 10 drives", Ic.REFRESH, n, 10.0),
            Ach("Drives", "Commuter", "Record 50 drives", Ic.CAR, n, 50.0),
            Ach("Drives", "Centurion", "Record 100 drives", Ic.CHECK, n, 100.0),
            Ach("Drives", "Veteran", "Record 500 drives", Ic.SHIELD, n, 500.0),
            Ach("Time", "Ten Hours", "Spend 10 hours driving", Ic.CLOCK, hours, 10.0),
            Ach("Time", "Fifty Hours", "Spend 50 hours driving", Ic.TIMER, hours, 50.0),
            Ach("Time", "Hundred Hours", "Spend 100 hours driving", Ic.TIMER, hours, 100.0),
            Ach("Time", "Long Haul", "One drive of 100 km or more", Ic.ROUTE, longest, 100.0),
            Ach("Time", "Marathon", "One drive of 300 km or more", Ic.NAV, longest, 300.0),
            Ach("Streak", "Consistent", "Drive 3 days in a row", Ic.BOLT, best, 3.0),
            Ach("Streak", "Dedicated", "Drive 7 days in a row", Ic.CALENDAR, best, 7.0),
            Ach("Streak", "Unstoppable", "Drive 30 days in a row", Ic.BOLT, best, 30.0),
            Ach("Driving", "Smooth Operator", "10 smooth drives (score 85+)", Ic.LEAF, smooth, 10.0),
            Ach("Driving", "Calm Master", "50 smooth drives (score 85+)", Ic.LEAF, smooth, 50.0),
            Ach("Habits", "Early Bird", "Start a drive before 6 am", Ic.SUN, early, 1.0),
            Ach("Habits", "Night Owl", "Start a drive after 10 pm", Ic.CLOCK, night, 1.0),
            Ach("Habits", "Weekend Warrior", "Record 10 weekend drives", Ic.SUN, weekend, 10.0)
        )
    }
}

/** Shared drawing helpers for the two statistics pages. */
internal class StatUi(val a: MainActivity) {
    val ui: Ui get() = a.ui
    fun dist(km: Double) = "%.1f %s".format(Locale.US, Units.km(km), Units.distLabel)
    fun spd(kmh: Double) = "%.0f %s".format(Locale.US, Units.spd(kmh), Units.spdLabel)

    fun card(): LinearLayout = LinearLayout(a).apply {
        orientation = LinearLayout.VERTICAL
        background = ui.rounded(Ui.CARD, 18)
        setPadding(ui.dp(14), ui.dp(12), ui.dp(14), ui.dp(12))
    }

    fun group(): LinearLayout = LinearLayout(a).apply {
        orientation = LinearLayout.VERTICAL
        background = ui.rounded(Ui.CARD, 18)
        setPadding(ui.dp(6), ui.dp(4), ui.dp(6), ui.dp(4))
    }

    fun link(box: LinearLayout, ic: Ic, color: Int, title: String, trailing: String, first: Boolean, onClick: () -> Unit) {
        if (!first) box.addView(View(a).apply { setBackgroundColor(Ui.STROKE) }, LinearLayout.LayoutParams(Ui.MATCH, 1).apply { leftMargin = ui.dp(58); rightMargin = ui.dp(10) })
        box.addView(LinearLayout(a).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(ui.dp(10), ui.dp(12), ui.dp(10), ui.dp(12))
            addView(ui.badge(ic, color, 38), LinearLayout.LayoutParams(ui.dp(38), ui.dp(38)).apply { rightMargin = ui.dp(12) })
            addView(ui.tv(title, 15.5f, Ui.WHITE, true), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            if (trailing.isNotEmpty()) addView(ui.tv(trailing, 13f, Ui.DIM), LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { rightMargin = ui.dp(8) })
            addView(ui.iconView(Ic.CHEV, Ui.DIM, 18))
            setOnClickListener { onClick() }
            ui.pressAnim(this)
        })
    }

    fun row(left: String, sub: String, right: String, rightColor: Int = Ui.CYAN): LinearLayout = LinearLayout(a).apply {
        gravity = Gravity.CENTER_VERTICAL
        setPadding(ui.dp(12), ui.dp(11), ui.dp(12), ui.dp(11))
        addView(ui.vbox().apply {
            addView(ui.tv(left, 14.5f, Ui.WHITE, true))
            if (sub.isNotEmpty()) addView(ui.tv(sub, 11.5f, Ui.DIM))
        }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
        addView(ui.tv(right, 15f, rightColor, true))
    }

    fun tiles(box: LinearLayout, items: List<Triple<Ic, String, Pair<String, Int>>>) {
        items.chunked(3).forEach { r ->
            val vs = r.map { (ic, cap, vc) ->
                val (b, v) = ui.stat(ic, cap, vc.second)
                v.text = vc.first; v.textSize = 16f
                b as View
            }.toMutableList()
            while (vs.size < 3) vs.add(View(a))
            box.addView(ui.grid(*vs.toTypedArray()), ui.lp(8))
        }
    }

    fun bar(p: Double, color: Int): View = LinearLayout(a).apply {
        background = ui.rounded(Color.argb(40, 255, 255, 255), 3)
        val f = p.coerceIn(0.0, 1.0).toFloat()
        addView(View(a).apply { background = ui.rounded(color, 3) }, LinearLayout.LayoutParams(0, ui.dp(6), f.coerceAtLeast(0.001f)))
        addView(View(a), LinearLayout.LayoutParams(0, ui.dp(6), (1f - f).coerceAtLeast(0.001f)))
    }

    fun bars(values: List<Double>, labels: List<String>, color: Int): View {
        val top = (values.maxOrNull() ?: 0.0).coerceAtLeast(0.0001)
        val wrap = ui.vbox()
        val row = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.BOTTOM }
        values.forEach { v ->
            val h = ui.dp(maxOf(3, (v / top * 80).toInt()))
            row.addView(View(a).apply { background = ui.rounded(if (v > 0) color else Color.argb(30, 255, 255, 255), 3) },
                LinearLayout.LayoutParams(0, h, 1f).apply { leftMargin = ui.dp(1); rightMargin = ui.dp(1) })
        }
        wrap.addView(row, LinearLayout.LayoutParams(Ui.MATCH, ui.dp(84)))
        if (labels.size == values.size && values.size <= 14) {
            val lr = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL }
            labels.forEach { lr.addView(ui.tv(it, 9f, Ui.DIM).apply { gravity = Gravity.CENTER }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f)) }
            wrap.addView(lr, ui.lp(4))
        }
        return wrap
    }

    fun empty(title: String, body: String): View = card().apply {
        gravity = Gravity.CENTER_HORIZONTAL
        setPadding(ui.dp(14), ui.dp(30), ui.dp(14), ui.dp(30))
        addView(ui.iconView(Ic.CHART, Ui.DIM, 36))
        addView(ui.tv(title, 15f, Ui.WHITE, true).apply { gravity = Gravity.CENTER }, ui.lp(8))
        addView(ui.tv(body, 12f, Ui.DIM).apply { gravity = Gravity.CENTER }, ui.lp(4))
    }
}

/** Opens the detail page for one statistic. */
object StatNav {
    var mode = "month"
    var kind = "max"
    fun open(a: MainActivity, mode: String, kind: String = "max") { this.mode = mode; this.kind = kind; a.show("StatsDetail") }
}

class StatsPage(a: MainActivity) : Page(a) {
    override val parent = "More"
    private lateinit var box: LinearLayout
    private val su = StatUi(a)

    override fun build(): View { box = ui.col(); return ui.scroll(box) }

    override fun onShow() {
        box.removeAllViews()
        val list = StatCalc.load()
        val g = StatCalc.Agg(list)
        val ach = StatCalc.achievements(list)
        val more = StatsMore(a, box, su)
        more.hero(list)
        su.tiles(box, listOf(
            Triple(Ic.ROUTE, "Total dist", "%.1f %s".format(Locale.US, Units.km(g.dist), Units.distLabel) to Ui.CYAN),
            Triple(Ic.FLAG, "Total trips", "${g.n}" to Ui.GOOD),
            Triple(Ic.NAV, "Avg dist", "%.1f %s".format(Locale.US, Units.km(g.avgDist), Units.distLabel) to Ui.ACC),
            Triple(Ic.CLOCK, "Avg duration", StatCalc.dur(g.avgDur) to Ui.CYAN),
            Triple(Ic.TIMER, "Total time", StatCalc.dur(g.dur) to Ui.VIOLET),
            Triple(Ic.GAUGE, "Avg speed", "%.0f %s".format(Locale.US, Units.spd(g.avgSpeed), Units.spdLabel) to Ui.ORANGE),
            Triple(Ic.PLAY, "Moving", StatCalc.dur(g.moving) to Ui.GOOD),
            Triple(Ic.STOP, "Idle", StatCalc.dur(g.idle) to Ui.WARN),
            Triple(Ic.BOLT, "Max speed", "%.0f %s".format(Locale.US, Units.spd(g.maxSpd), Units.spdLabel) to Ui.PINK)
        ))
        more.speedCards(list)
        fun group(title: String, ic: Ic, items: List<Triple<Ic, Int, Triple<String, String, () -> Unit>>>) {
            box.addView(ui.section(title, ic))
            val c = su.group()
            items.forEachIndexed { i, (icon, col, t) -> su.link(c, icon, col, t.first, t.second, i == 0, t.third) }
            box.addView(c)
        }
        fun lk(ic: Ic, col: Int, title: String, trailing: String = "", go: () -> Unit) = Triple(ic, col, Triple(title, trailing, go))
        group("By time period", Ic.CALENDAR, listOf(
            lk(Ic.SUN, Ui.WARN, "Daily Stats") { StatNav.open(a, "day") },
            lk(Ic.CALENDAR, Ui.ACC, "Weekly Stats") { StatNav.open(a, "week") },
            lk(Ic.CALENDAR, Ui.VIOLET, "Monthly Stats") { StatNav.open(a, "month") },
            lk(Ic.CALENDAR, Ui.ORANGE, "Yearly Stats") { StatNav.open(a, "year") },
            lk(Ic.SLIDERS, Ui.CYAN, "Custom Date Range") { StatNav.open(a, "custom") }
        ))
        group("Records & highlights", Ic.FLAG, listOf(
            lk(Ic.BOLT, Ui.ACC, "Speed Records") { StatNav.open(a, "rec", "max") },
            lk(Ic.TIMER, Ui.CYAN, "Sprint Records", list.count { it.best0100 > 0 }.let { if (it > 0) "$it" else "" }) { StatNav.open(a, "sprint") },
            lk(Ic.ROUTE, Ui.ACC, "Top Driving Days", "${more.topDaysList(list).size}") { StatNav.open(a, "topdays") }
        ))
        group("Achievements & goals", Ic.SHIELD, listOf(
            lk(Ic.FLAG, Ui.WARN, "Achievements", "${ach.count { it.done }}/${ach.size}") { StatNav.open(a, "ach") },
            lk(Ic.BOLT, Ui.ORANGE, "Streaks") { StatNav.open(a, "streak") },
            lk(Ic.NAV, Ui.GOOD, "Milestones") { StatNav.open(a, "mile") }
        ))
        group("Trends over time", Ic.CHART, listOf(
            lk(Ic.GAUGE, Ui.ORANGE, "Max Speed") { StatNav.open(a, "rank", "max") },
            lk(Ic.GAUGE, Ui.CYAN, "Average Speed") { StatNav.open(a, "rank", "avg") },
            lk(Ic.ROUTE, Ui.ACC, "Distance") { StatNav.open(a, "rank", "dist") },
            lk(Ic.NAV, Ui.GOOD, "Elevation Gain") { StatNav.open(a, "rank", "elev") },
            lk(Ic.PULSE, Ui.BAD, "Max G-Force") { StatNav.open(a, "rank", "g") }
        ))
        group("Places", Ic.PIN, listOf(
            lk(Ic.PIN, Ui.CYAN, "Cities Explored", "${more.cityCount(list)}") { StatNav.open(a, "cities") }
        ))
        group("Trip library", Ic.ROUTE, listOf(
            lk(Ic.REFRESH, Ui.CYAN, "Compare Trips") { StatNav.open(a, "compare") },
            lk(Ic.DOWNLOAD, Ui.ACC, "GPX Imports", "${list.count { it.imported }}") { StatNav.open(a, "gpx") },
            lk(Ic.MONITOR, Ui.CYAN, "Trip Videos") { StatNav.open(a, "videos") }
        ))
        box.addView(View(a), LinearLayout.LayoutParams(Ui.MATCH, ui.dp(20)))
    }
}

class StatsDetailPage(a: MainActivity) : Page(a) {
    override val parent = "Stats"
    private lateinit var box: LinearLayout
    private val su = StatUi(a)
    private var anchor = Calendar.getInstance()
    private var from = System.currentTimeMillis() - 30L * 86_400_000L
    private var to = System.currentTimeMillis()
    private var shownMode = ""

    override fun build(): View { box = ui.col(); return ui.scroll(box) }

    override fun onShow() {
        if (shownMode != StatNav.mode) { anchor = Calendar.getInstance(); shownMode = StatNav.mode }
        draw()
    }

    private fun draw() {
        box.removeAllViews()
        val list = StatCalc.load()
        when (StatNav.mode) {
            "day", "week", "month", "year", "custom" -> period(list)
            "rec" -> records(list)
            "trend" -> trend(list)
            "rank" -> StatsMore(a, box, su).ranked(list, StatNav.kind) { draw() }
            "sprint" -> StatsMore(a, box, su).sprint(list)
            "topdays" -> StatsMore(a, box, su).topDays(list)
            "cities" -> StatsMore(a, box, su).cities(list) { if (a.current == "StatsDetail") draw() }
            "compare" -> StatsMore(a, box, su).compare(list) { draw() }
            "gpx" -> StatsMore(a, box, su).gpx(StatCalc.loadAll())
            "videos" -> StatsMore(a, box, su).videos()
            "ach" -> achievements(list)
            "streak" -> streaks(list)
            else -> milestones(list)
        }
        box.addView(View(a), LinearLayout.LayoutParams(Ui.MATCH, ui.dp(20)))
    }

    /* ---------- periods ---------- */

    private fun range(): Pair<Long, Long> {
        val c = anchor.clone() as Calendar
        c.firstDayOfWeek = Calendar.MONDAY
        fun midnight() { c.set(Calendar.HOUR_OF_DAY, 0); c.set(Calendar.MINUTE, 0); c.set(Calendar.SECOND, 0); c.set(Calendar.MILLISECOND, 0) }
        midnight()
        return when (StatNav.mode) {
            "day" -> { val s = c.timeInMillis; c.add(Calendar.DAY_OF_YEAR, 1); s to c.timeInMillis }
            "week" -> {
                val back = (c.get(Calendar.DAY_OF_WEEK) + 5) % 7
                c.add(Calendar.DAY_OF_YEAR, -back); val s = c.timeInMillis; c.add(Calendar.DAY_OF_YEAR, 7); s to c.timeInMillis
            }
            "month" -> { c.set(Calendar.DAY_OF_MONTH, 1); val s = c.timeInMillis; c.add(Calendar.MONTH, 1); s to c.timeInMillis }
            "year" -> { c.set(Calendar.DAY_OF_YEAR, 1); val s = c.timeInMillis; c.add(Calendar.YEAR, 1); s to c.timeInMillis }
            else -> {
                val s = StatCalc.dayStart(minOf(from, to))
                val e = StatCalc.cal(StatCalc.dayStart(maxOf(from, to))).apply { add(Calendar.DAY_OF_YEAR, 1) }.timeInMillis
                s to e
            }
        }
    }

    private fun periodTitle(r: Pair<Long, Long>): String = when (StatNav.mode) {
        "day" -> ui.date(r.first, "EEEE, d MMMM yyyy")
        "month" -> ui.date(r.first, "MMMM yyyy")
        "year" -> ui.date(r.first, "yyyy")
        else -> ui.date(r.first, "d MMM yyyy") + " – " + ui.date(r.second - 1, "d MMM yyyy")
    }

    private fun period(all: List<Trip>) {
        val names = listOf("day" to "Day", "week" to "Week", "month" to "Month", "year" to "Year", "custom" to "Custom")
        box.addView(ui.row(*names.map { (k, l) ->
            ui.btn(l, if (StatNav.mode == k) Ui.ACC else Ui.CARD) { StatNav.mode = k; shownMode = k; draw() }
        }.toTypedArray()), ui.lp(6))
        val r = range()
        if (StatNav.mode == "custom") {
            box.addView(ui.row(
                ui.btn("From " + ui.date(from, "d MMM yy"), Ui.CARD) { pickDate(from) { from = it; draw() } },
                ui.btn("To " + ui.date(to, "d MMM yy"), Ui.CARD) { pickDate(to) { to = it; draw() } }), ui.lp(10))
        } else {
            val unit = when (StatNav.mode) { "day" -> Calendar.DAY_OF_YEAR; "week" -> Calendar.WEEK_OF_YEAR; "month" -> Calendar.MONTH; else -> Calendar.YEAR }
            box.addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL
                addView(ui.iconView(Ic.BACK, Ui.WHITE, 22).apply { setPadding(ui.dp(10), ui.dp(10), ui.dp(10), ui.dp(10)); setOnClickListener { anchor.add(unit, -1); draw() } })
                addView(ui.tv(periodTitle(r), 15f, Ui.WHITE, true).apply { gravity = Gravity.CENTER }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(ui.iconView(Ic.CHEV, Ui.WHITE, 22).apply { setPadding(ui.dp(10), ui.dp(10), ui.dp(10), ui.dp(10)); setOnClickListener { anchor.add(unit, 1); draw() } })
            }, ui.lp(10))
            if (StatNav.mode == "day") dayCalendar(all)
            else box.addView(ui.btn("Jump to " + mapOf("week" to "Week", "month" to "Month", "year" to "Year")[StatNav.mode], Ui.CARD) { anchor = Calendar.getInstance(); draw() }, ui.lp(4))
            box.addView(ui.btn("Share Stats Card", Ui.CARD) { StatsMore(a, box, su).cardDialog(all.filter { it.start >= r.first && it.start < r.second }, StatNav.mode.replaceFirstChar { it.uppercase() }, periodTitle(r)) }, ui.lp(4))
        }
        val list = all.filter { it.start >= r.first && it.start < r.second }.sortedByDescending { it.start }
        if (list.isEmpty()) {
            box.addView(su.empty("No trips this period", "Complete trips to see statistics here."), ui.lp(12))
            return
        }
        val g = StatCalc.Agg(list)
        su.tiles(box, listOf(
            Triple(Ic.FLAG, "Trips", "${g.n}" to Ui.GOOD),
            Triple(Ic.ROUTE, "Distance", "%.1f %s".format(Locale.US, Units.km(g.dist), Units.distLabel) to Ui.CYAN),
            Triple(Ic.BOLT, "Max speed", "%.0f %s".format(Locale.US, Units.spd(g.maxSpd), Units.spdLabel) to Ui.PINK),
            Triple(Ic.TIMER, "Duration", StatCalc.dur(g.dur) to Ui.VIOLET),
            Triple(Ic.GAUGE, "Avg speed", "%.0f %s".format(Locale.US, Units.spd(g.avgSpeed), Units.spdLabel) to Ui.ORANGE),
            Triple(Ic.NAV, "Avg dist", "%.1f %s".format(Locale.US, Units.km(g.avgDist), Units.distLabel) to Ui.ACC),
            Triple(Ic.PLAY, "Moving", StatCalc.dur(g.moving) to Ui.GOOD),
            Triple(Ic.STOP, "Idle", StatCalc.dur(g.idle) to Ui.WARN),
            Triple(Ic.NAV, "Elevation", "%.0f m gain".format(Locale.US, list.sumOf { StatX.elevation(it) }) to Ui.GOOD)
        ))
        if (StatNav.mode != "day") StatsMore(a, box, su).periodExtras(list, r)
        if (StatNav.mode != "day") {
            val byMonth = StatNav.mode == "year" || (r.second - r.first) > 62L * 86_400_000L
            val vals = ArrayList<Double>(); val labs = ArrayList<String>()
            val c = StatCalc.cal(r.first)
            while (c.timeInMillis < r.second) {
                val s = c.timeInMillis
                if (byMonth) c.add(Calendar.MONTH, 1) else c.add(Calendar.DAY_OF_YEAR, 1)
                val e = c.timeInMillis
                vals.add(Units.km(list.filter { it.start >= s && it.start < e }.sumOf { it.distanceKm }))
                labs.add(ui.date(s, if (byMonth) "MMM" else "d").take(if (byMonth) 1 else 2))
            }
            val card = su.card()
            card.addView(ui.tv("Distance (${Units.distLabel})", 12f, Ui.DIM, true))
            card.addView(su.bars(vals, labs, Ui.CYAN), ui.lp(8))
            box.addView(card, ui.lp(12))
        }
        val lc = su.group()
        list.forEachIndexed { i, t ->
            if (i > 0) lc.addView(View(a).apply { setBackgroundColor(Ui.STROKE) }, LinearLayout.LayoutParams(Ui.MATCH, 1))
            lc.addView(su.row(ui.date(t.start), StatCalc.dur(t.durationS) + " · max " + su.spd(t.maxSpeed), su.dist(t.distanceKm)))
        }
        box.addView(lc, ui.lp(12))
    }

    private fun dayCalendar(all: List<Trip>) {
        val m = anchor.clone() as Calendar
        m.set(Calendar.DAY_OF_MONTH, 1)
        val lead = (m.get(Calendar.DAY_OF_WEEK) + 5) % 7
        val n = m.getActualMaximum(Calendar.DAY_OF_MONTH)
        val byDay = all.groupBy { StatCalc.dayStart(it.start) }
        val card = su.card()
        card.addView(ui.tv(ui.date(m.timeInMillis, "MMMM yyyy"), 15f, Ui.WHITE, true).apply { gravity = Gravity.CENTER })
        var cell = 0
        var rowL: LinearLayout? = null
        val total = lead + n
        while (cell < ((total + 6) / 7) * 7) {
            if (cell % 7 == 0) { rowL = LinearLayout(a); card.addView(rowL, ui.lp(4)) }
            val d = cell - lead + 1
            if (d in 1..n) {
                val c2 = m.clone() as Calendar; c2.set(Calendar.DAY_OF_MONTH, d)
                val ds = StatCalc.dayStart(c2.timeInMillis)
                val km = byDay[ds]?.sumOf { it.distanceKm } ?: 0.0
                val sel = StatCalc.dayStart(anchor.timeInMillis) == ds
                rowL!!.addView(ui.tv(if (km > 0) "$d\n%.1f".format(Locale.US, Units.km(km)) else "$d", 12f, if (km > 0) Color.BLACK else Ui.DIM, true).apply {
                    gravity = Gravity.CENTER
                    background = ui.rounded(if (km > 0) Ui.CYAN else Color.argb(14, 255, 255, 255), 8)
                    if (sel) foreground = ui.rounded(Color.argb(0, 0, 0, 0), 8)
                    alpha = if (ds > System.currentTimeMillis()) 0.35f else 1f
                    setOnClickListener { anchor = c2; draw() }
                }, LinearLayout.LayoutParams(0, ui.dp(42), 1f).apply { setMargins(3, 3, 3, 3) })
            } else rowL!!.addView(View(a), LinearLayout.LayoutParams(0, ui.dp(42), 1f))
            cell++
        }
        box.addView(card, ui.lp(8))
    }

    private fun pickDate(cur: Long, done: (Long) -> Unit) {
        val c = StatCalc.cal(cur)
        DatePickerDialog(a, { _, y, m, d ->
            val n = Calendar.getInstance().apply { set(y, m, d, 12, 0, 0) }
            done(n.timeInMillis)
        }, c.get(Calendar.YEAR), c.get(Calendar.MONTH), c.get(Calendar.DAY_OF_MONTH)).show()
    }

    /* ---------- records ---------- */

    private fun records(all: List<Trip>) {
        val kinds = listOf("max" to "Max speed", "avg" to "Avg speed", "dist" to "Distance", "dur" to "Duration", "econ" to "Economy", "score" to "Drive score")
        val kr = ui.row(*kinds.take(3).map { (k, l) -> ui.btn(l, if (StatNav.kind == k) Ui.ACC else Ui.CARD) { StatNav.kind = k; draw() } }.toTypedArray())
        val kr2 = ui.row(*kinds.drop(3).map { (k, l) -> ui.btn(l, if (StatNav.kind == k) Ui.ACC else Ui.CARD) { StatNav.kind = k; draw() } }.toTypedArray())
        box.addView(kr, ui.lp(6)); box.addView(kr2, ui.lp(8))
        val card = su.card().apply { gravity = Gravity.CENTER_HORIZONTAL }
        card.addView(ui.iconView(Ic.FLAG, Ui.ORANGE, 30))
        card.addView(ui.tv("Your Best Drives", 17f, Ui.WHITE, true).apply { gravity = Gravity.CENTER }, ui.lp(6))
        card.addView(ui.tv("Your top ten drives for the chosen measure, best first.", 12f, Ui.DIM).apply { gravity = Gravity.CENTER }, ui.lp(4))
        box.addView(card, ui.lp(6))
        val k = StatNav.kind
        fun v(t: Trip): Double? = when (k) {
            "max" -> t.maxSpeed.takeIf { it > 0 }
            "avg" -> t.movingAvgSpeed.takeIf { it > 0 }
            "dist" -> t.distanceKm.takeIf { it > 0 }
            "dur" -> t.durationS
            "econ" -> if (t.distanceKm >= 3) t.kmpl else null
            else -> if (t.distanceKm >= 2) t.score.toDouble() else null
        }
        fun txt(x: Double) = when (k) {
            "max", "avg" -> su.spd(x)
            "dist" -> su.dist(x)
            "dur" -> StatCalc.dur(x)
            "econ" -> ui.econ(x)
            else -> "%.0f / 100".format(Locale.US, x)
        }
        val ranked = all.mapNotNull { t -> v(t)?.let { t to it } }.sortedByDescending { it.second }.take(10)
        if (ranked.isEmpty()) { box.addView(su.empty("No records yet", "Complete trips to see records here."), ui.lp(12)); return }
        val lc = su.group()
        ranked.forEachIndexed { i, (t, x) ->
            if (i > 0) lc.addView(View(a).apply { setBackgroundColor(Ui.STROKE) }, LinearLayout.LayoutParams(Ui.MATCH, 1))
            lc.addView(su.row("#${i + 1}  " + ui.date(t.start, "d MMM yyyy"), su.dist(t.distanceKm) + " · " + StatCalc.dur(t.durationS), txt(x)))
        }
        box.addView(lc, ui.lp(12))
    }

    /* ---------- trends ---------- */

    private fun trend(all: List<Trip>) {
        val k = StatNav.kind
        val titles = mapOf("max" to "Max speed", "avg" to "Average speed", "dist" to "Distance", "econ" to "Fuel economy", "score" to "Drive score")
        val months = ArrayList<Pair<String, List<Trip>>>()
        for (i in 11 downTo 0) {
            val c = Calendar.getInstance().apply { set(Calendar.DAY_OF_MONTH, 1); set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0); add(Calendar.MONTH, -i) }
            val s = c.timeInMillis
            c.add(Calendar.MONTH, 1)
            val e = c.timeInMillis
            months.add(ui.date(s, "MMM yy") to all.filter { it.start >= s && it.start < e })
        }
        fun value(l: List<Trip>): Double {
            if (l.isEmpty()) return 0.0
            val g = StatCalc.Agg(l)
            return when (k) {
                "max" -> g.maxSpd
                "avg" -> g.avgSpeed
                "dist" -> g.dist
                "econ" -> if (g.fuel > 0.05) g.dist / g.fuel else 0.0
                else -> l.sumOf { it.score }.toDouble() / l.size
            }
        }
        fun txt(x: Double): String = if (x <= 0) "--" else when (k) {
            "max", "avg" -> su.spd(x)
            "dist" -> su.dist(x)
            "econ" -> ui.econ(x)
            else -> "%.0f".format(Locale.US, x)
        }
        val vals = months.map { value(it.second) }
        val card = su.card()
        card.addView(ui.tv((titles[k] ?: "Trend") + " · last 12 months", 12f, Ui.DIM, true))
        card.addView(su.bars(vals, months.map { it.first.take(1) }, Ui.ACC), ui.lp(8))
        box.addView(card, ui.lp(8))
        val lc = su.group()
        months.indices.reversed().forEachIndexed { n, i ->
            if (n > 0) lc.addView(View(a).apply { setBackgroundColor(Ui.STROKE) }, LinearLayout.LayoutParams(Ui.MATCH, 1))
            lc.addView(su.row(months[i].first, "", txt(vals[i]), if (vals[i] > 0) Ui.CYAN else Ui.DIM))
        }
        box.addView(lc, ui.lp(12))
    }

    /* ---------- achievements, streaks, milestones ---------- */

    private fun achievements(all: List<Trip>) {
        val list = StatCalc.achievements(all)
        list.map { it.group }.distinct().forEach { g ->
            val items = list.filter { it.group == g }
            box.addView(LinearLayout(a).apply {
                setPadding(ui.dp(4), ui.dp(18), ui.dp(4), ui.dp(6))
                addView(ui.tv(g, 16f, Ui.WHITE, true), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(ui.tv("${items.count { it.done }}/${items.size}", 12f, Ui.DIM))
            })
            items.chunked(2).forEach { r ->
                val vs = r.map { x ->
                    su.card().apply {
                        gravity = Gravity.CENTER_HORIZONTAL
                        minimumHeight = ui.dp(130)
                        addView(ui.iconView(x.ic, if (x.done) Ui.WARN else Ui.DIM, 28))
                        addView(ui.tv(x.title, 13.5f, if (x.done) Ui.WHITE else Ui.DIM, true).apply { gravity = Gravity.CENTER }, ui.lp(6))
                        addView(ui.tv(x.detail, 10.5f, Ui.DIM).apply { gravity = Gravity.CENTER }, ui.lp(3))
                        addView(su.bar(x.progress, if (x.done) Ui.GOOD else Ui.ACC), ui.lp(8))
                    } as View
                }.toMutableList()
                while (vs.size < 2) vs.add(View(a))
                box.addView(ui.grid(*vs.toTypedArray()), ui.lp(8))
            }
        }
    }

    private fun streaks(all: List<Trip>) {
        val (cur, best) = StatCalc.streaks(all)
        val days = all.map { StatCalc.dayStart(it.start) }.distinct().size
        val top = su.card().apply { gravity = Gravity.CENTER_HORIZONTAL }
        top.addView(ui.iconView(Ic.BOLT, Ui.ORANGE, 34))
        top.addView(ui.tv("Daily Driver", 18f, Ui.WHITE, true).apply { gravity = Gravity.CENTER }, ui.lp(6))
        top.addView(ui.tv("Keep driving every day to build your streak.", 12f, Ui.DIM).apply { gravity = Gravity.CENTER }, ui.lp(4))
        box.addView(top, ui.lp(8))
        val c = su.card()
        c.addView(ui.tv("Consecutive Days", 14f, Ui.WHITE, true))
        c.addView(ui.tv("Days in a row with at least one trip", 11.5f, Ui.DIM))
        fun num(n: Int, l: String): View = ui.vbox().apply {
            gravity = Gravity.CENTER_HORIZONTAL
            addView(ui.tv("$n", 30f, Ui.WHITE, true))
            addView(ui.tv(l, 11f, Ui.DIM))
        }
        c.addView(ui.grid(num(cur, "Current"), num(best, "Best"), num(days, "Days driven")), ui.lp(12))
        box.addView(c, ui.lp(12))
    }

    private fun milestones(all: List<Trip>) {
        val g = StatCalc.Agg(all)
        val marks = listOf("100 km" to 100.0, "500 km" to 500.0, "1,000 km" to 1000.0, "5,000 km" to 5000.0, "10,000 km" to 10000.0, "Earth's circumference" to 40075.0, "To the Moon" to 384400.0)
        val c = su.card()
        marks.forEachIndexed { i, (name, km) ->
            val p = (g.dist / km).coerceIn(0.0, 1.0)
            if (i > 0) c.addView(View(a), LinearLayout.LayoutParams(Ui.MATCH, ui.dp(12)))
            c.addView(LinearLayout(a).apply {
                addView(ui.tv((if (p >= 1) "✔ " else "") + name, 14f, Ui.WHITE, true), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(ui.tv("%.0f%%".format(Locale.US, p * 100), 12f, Ui.DIM))
            })
            c.addView(su.bar(p, if (p >= 1) Ui.GOOD else Ui.ACC), ui.lp(5))
            c.addView(ui.tv("%.1f / %.0f km".format(Locale.US, g.dist, km), 10.5f, Ui.DIM), ui.lp(3))
        }
        box.addView(c, ui.lp(8))
        box.addView(ui.section("Fun facts", Ic.INFO))
        val days = all.map { StatCalc.dayStart(it.start) }.distinct().size
        fun fact(ic: Ic, col: Int, title: String, value: String, note: String) {
            val f = LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL
                background = ui.rounded(Ui.CARD, 16)
                setPadding(ui.dp(12), ui.dp(12), ui.dp(12), ui.dp(12))
                addView(ui.badge(ic, col, 40), LinearLayout.LayoutParams(ui.dp(40), ui.dp(40)).apply { rightMargin = ui.dp(12) })
                addView(ui.vbox().apply {
                    addView(ui.tv(title, 12f, Ui.DIM)); addView(ui.tv(value, 18f, Ui.WHITE, true)); addView(ui.tv(note, 10.5f, Ui.DIM))
                })
            }
            box.addView(f, ui.lp(8))
        }
        fact(Ic.NAV, Ui.CYAN, "Distance to the Moon", "%.3f%%".format(Locale.US, g.dist / 384400.0 * 100), "%.1f km of 384,400 km".format(Locale.US, g.dist))
        fact(Ic.USER, Ui.GOOD, "If you walked instead", StatCalc.dur(g.dist / 5.0 * 3600), "At 5 km/h walking speed")
        fact(Ic.STOP, Ui.WARN, "Time in traffic", StatCalc.dur(g.idle), "Total time spent stationary")
        fact(Ic.CALENDAR, Ui.VIOLET, "Days on the road", "$days", "Different days with at least one trip")
        fact(Ic.FUEL, Ui.ORANGE, "Fuel used", "%.1f L".format(Locale.US, g.fuel), "Across all recorded trips")
    }
}
