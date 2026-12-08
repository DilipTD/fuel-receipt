package com.dilip.carobd

import android.annotation.SuppressLint
import android.app.AlertDialog
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.view.Gravity
import android.view.View
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** Thin bar showing where a reading sits inside its normal band (green), watch band (amber) and out-of-spec zones (red). */
class SpecBar(ctx: Context) : View(ctx) {
    private var spec: Spec? = null
    private var value: Double? = null
    private var level = 0
    var tall = false
    private val p = Paint(Paint.ANTI_ALIAS_FLAG)
    private val r = RectF()
    private val d = ctx.resources.displayMetrics.density

    fun set(s: Spec?, v: Double?, lvl: Int) {
        spec = s; value = v; level = lvl
        visibility = if (s == null) GONE else VISIBLE
        invalidate()
    }

    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(MeasureSpec.getSize(w), ((if (tall) 14 else 8) * d).toInt())

    override fun onDraw(c: Canvas) {
        val s = spec ?: return
        val span = (s.barMax - s.barMin).takeIf { it > 0 } ?: return
        val th = (if (tall) 8 else 5) * d
        val top = (height - th) / 2f
        val w = width.toFloat()
        fun x(v: Double) = (((v - s.barMin) / span).coerceIn(0.0, 1.0) * w).toFloat()
        val zones = listOf(
            Triple(s.barMin, s.wLo, Ui.alpha(Ui.BAD, 150)), Triple(s.wLo, s.lo, Ui.alpha(Ui.WARN, 150)),
            Triple(s.lo, s.hi, Ui.alpha(Ui.GOOD, 190)), Triple(s.hi, s.wHi, Ui.alpha(Ui.WARN, 150)), Triple(s.wHi, s.barMax, Ui.alpha(Ui.BAD, 150))
        )
        val clip = android.graphics.Path().apply { addRoundRect(RectF(0f, top, w, top + th), th / 2, th / 2, android.graphics.Path.Direction.CW) }
        c.save(); c.clipPath(clip)
        for ((a, b, col) in zones) {
            val x1 = x(a); val x2 = x(b)
            if (x2 - x1 < 0.5f && s.lo == s.hi && col == zones[2].third) {
                // a zero-width normal band (e.g. "must be 0"): draw a small tick
                p.color = col; c.drawRect(x1 - 2 * d, top, x1 + 2 * d, top + th, p)
            } else if (x2 > x1) { p.color = col; r.set(x1, top, x2, top + th); c.drawRect(r, p) }
        }
        c.restore()
        val v = value ?: return
        val mx = x(v)
        p.color = Color.WHITE; c.drawCircle(mx, height / 2f, (if (tall) 6f else 4.5f) * d, p)
        p.color = when (level) { 0 -> Ui.GOOD; 1 -> Ui.WARN; else -> Ui.BAD }
        c.drawCircle(mx, height / 2f, (if (tall) 3.6f else 2.6f) * d, p)
    }
}

/**
 * Half-circle dial for one reading. The ring is drawn in the reading's own zones (red, amber, green, amber, red) and the part
 * up to the current value is bright, so you see "how far" and "is it OK" in one glance. A reading with no known normal range
 * is scaled to what it did over the last minutes and drawn in one neutral colour (no claim is made about it).
 */
class DialView(ctx: Context) : View(ctx) {
    private var spec: Spec? = null
    private var value: Double? = null
    private var level = 0
    private var series = FloatArray(0)
    private var accent = Ui.ACC
    private var text = "…"
    private var unit = ""
    private var textColor = Color.WHITE
    private val d = ctx.resources.displayMetrics.density
    private val sd = ctx.resources.displayMetrics.scaledDensity
    private val arc = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeCap = Paint.Cap.BUTT }
    private val dot = Paint(Paint.ANTI_ALIAS_FLAG)
    private val big = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER; typeface = Typeface.DEFAULT_BOLD }
    private val small = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER; color = Ui.DIM }
    private val box = RectF()

    fun set(s: Spec?, v: Double?, lvl: Int, ser: FloatArray, acc: Int, txt: String, un: String, tc: Int) {
        spec = s; value = v; level = lvl; series = ser; accent = acc; text = txt; unit = un; textColor = tc
        invalidate()
    }

    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(MeasureSpec.getSize(w), (86 * d).toInt())

    override fun onDraw(c: Canvas) {
        val w = width.toFloat()
        val stroke = 9 * d
        val cy = height - 20 * d                       // centre of the half circle; the value text sits just above it
        val r = minOf(w / 2 - 6 * d, cy - 4 * d)
        if (r < 20 * d) return
        val cx = w / 2
        val rad = r - stroke / 2                       // radius of the ring's centre line
        box.set(cx - rad, cy - rad, cx + rad, cy + rad)

        // scale and zones: the reading's own range when known, else the recent min..max in one neutral colour
        val s = spec
        val mn: Double; val mx: Double
        val v: Double?
        val zones: List<Triple<Double, Double, Int>>
        if (s != null && s.barMax > s.barMin) {
            mn = s.barMin; mx = s.barMax; v = value
            zones = listOf(Triple(s.barMin, s.wLo, Ui.BAD), Triple(s.wLo, s.lo, Ui.WARN), Triple(s.lo, s.hi, Ui.GOOD),
                Triple(s.hi, s.wHi, Ui.WARN), Triple(s.wHi, s.barMax, Ui.BAD))
        } else {
            var lo = if (series.isNotEmpty()) series.min().toDouble() else 0.0
            var hi = if (series.isNotEmpty()) series.max().toDouble() else 1.0
            val flat = series.isEmpty() || hi - lo < 1e-6
            v = if (flat) null else series.last().toDouble()     // no history, or it has not moved (or is text): only the neutral track, no marker
            if (flat) { val pad = maxOf(1.0, Math.abs(lo) * 0.1); lo -= pad; hi += pad }
            mn = lo; mx = hi
            zones = listOf(Triple(lo, hi, accent))
        }
        fun f(x: Double) = ((x - mn) / (mx - mn)).coerceIn(0.0, 1.0)

        arc.strokeWidth = stroke
        val fv = if (v != null) f(v) else -1.0
        for ((a, b, col) in zones) {
            var f0 = f(a); var f1 = f(b)
            if (col == Ui.GOOD && f1 - f0 < 0.01) { f0 = maxOf(0.0, f0 - 0.0083); f1 = minOf(1.0, f1 + 0.0083) }   // "must be 0": a small tick
            if (f1 <= f0) continue
            arc.color = Ui.alpha(col, 70)              // dim track: the whole zone
            c.drawArc(box, (180 + f0 * 180).toFloat(), ((f1 - f0) * 180).toFloat(), false, arc)
            if (fv > f0) {                             // bright part: the zone up to the value
                arc.color = Ui.alpha(col, 235)
                c.drawArc(box, (180 + f0 * 180).toFloat(), ((minOf(f1, fv) - f0) * 180).toFloat(), false, arc)
            }
        }
        if (fv >= 0) {                                 // marker on the ring, same look as the range bar
            val ang = Math.PI * (1 + fv)
            val mxp = (cx + rad * Math.cos(ang)).toFloat(); val myp = (cy + rad * Math.sin(ang)).toFloat()
            dot.color = Color.WHITE; c.drawCircle(mxp, myp, 6.2f * d, dot)
            val core = when { s == null -> accent; level == 0 -> Ui.GOOD; level == 1 -> Ui.WARN; else -> Ui.BAD }
            dot.color = core
            c.drawCircle(mxp, myp, 3.6f * d, dot)
        }
        // value and unit inside the ring; long texts shrink to fit
        big.textSize = 21 * sd; big.color = textColor
        val maxW = r * 1.45f
        while (big.measureText(text) > maxW && big.textSize > 10 * sd) big.textSize -= sd
        c.drawText(text, cx, cy - 4 * d, big)
        small.textSize = 11 * sd
        c.drawText(unit, cx, cy + 12 * d, small)
    }
}

/** Live data: range check for every reading, AI summary and suggestions, grouped signals, info sheet, recording. */
@SuppressLint("SetTextI18n")
class LivePage(a: MainActivity) : Page(a) {
    override val parent = "More"

    private class Entry(val key: String, val name: String, val unit: String, val cat: String, val pid: Int?) {
        val specPid: Int? get() = pid ?: if (key == "calc:batt") SpecEngine.BATT else null
    }

    /** How one reading looks right now. Every view style (cards, dials, list, tiles, words) paints itself from this. */
    private class Look(val e: Entry, val text: String, val unit: String, val data: FloatArray, val trend: String, val trendColor: Int,
                       val st: Status?, val spec: Spec?, val raw: Double?, val pinned: Boolean, val sel: Boolean, val cmp: Boolean) {
        val warming: Boolean get() = st?.label == "Warming up"
        val level: Int get() = st?.level ?: 0
        val bad: Boolean get() = st != null && st.level >= 1 && !warming
    }

    /** One drawn reading: its view and the function that repaints it from a [Look]. */
    private class Cell(val card: LinearLayout, val paint: (Look) -> Unit)

    private lateinit var head: TextView
    private lateinit var summaryBox: LinearLayout
    private lateinit var sugBox: LinearLayout
    private lateinit var attnBox: LinearLayout
    private lateinit var catRow: LinearLayout
    private lateinit var styleRow: LinearLayout
    private lateinit var insightBox: LinearLayout
    private lateinit var grid: LinearLayout
    private lateinit var chart1: LineChart
    private lateinit var chart2: LineChart
    private lateinit var statsBox: LinearLayout
    private lateinit var recBtn: android.widget.Button
    private lateinit var evBox: LinearLayout
    private val cells = HashMap<String, Cell>()
    private val groupDots = LinkedHashMap<String, View>()
    private val groupEntries = HashMap<String, List<Entry>>()
    private val calcHist = HashMap<String, Ring>()
    private var entries: List<Entry> = emptyList()
    private var sig = ""
    private var cat = "All"
    private var pid1 = "p${0x0C}"
    private var pid2: String? = null
    private var lastSlow = 0L
    private var lastIssueN = -1
    private val cats = listOf("Issues", "Pinned", "All", "Engine", "Fuel", "Air", "Temp", "Electrical", "Emission", "Custom")
    private val groups = listOf("Engine", "Fuel", "Air", "Temp", "Electrical", "Emission", "Custom")
    /** The ways a reading can be drawn; the choice is remembered in Prefs.liveStyle. */
    private val styles = listOf("cards" to "Cards", "dials" to "Dials", "list" to "List", "tiles" to "Tiles", "words" to "Words")
    private val hms = SimpleDateFormat("HH:mm:ss", Locale.US)

    private fun lc(l: Int) = when (l) { 0 -> Ui.GOOD; 1 -> Ui.WARN; else -> Ui.BAD }

    private fun pins(): Set<String> = Prefs.livePins.split(",").filter { it.isNotBlank() }.toSet()
    private fun setPin(k: String, on: Boolean) {
        val s = pins().toMutableSet(); if (on) s.add(k) else s.remove(k)
        Prefs.livePins = s.joinToString(","); sig = ""
    }

    override fun build(): View {
        val c = ui.col()
        head = ui.tv("", 12f, Ui.DIM)
        c.addView(head, ui.lp(4))
        summaryBox = ui.vbox()
        c.addView(summaryBox, ui.lp(4))

        c.addView(ui.section("AI suggestions", Ic.SHIELD))
        sugBox = ui.vbox()
        c.addView(sugBox)
        attnBox = ui.vbox()
        c.addView(attnBox, ui.lp(4))

        c.addView(ui.section("Readings", Ic.GRID))
        catRow = LinearLayout(a)
        c.addView(HorizontalScrollView(a).apply { isHorizontalScrollBarEnabled = false; addView(catRow) }, ui.lp(4))
        styleRow = LinearLayout(a).apply { gravity = Gravity.CENTER_VERTICAL }
        c.addView(HorizontalScrollView(a).apply { isHorizontalScrollBarEnabled = false; addView(styleRow) }, ui.lp(8))
        c.addView(ui.hint("Tap a card to graph it · ⓘ or long-press for range, history and explanation", 11f), ui.lp(6))
        grid = ui.vbox()
        c.addView(grid, ui.lp(6))

        c.addView(ui.section("Graph", Ic.CHART))
        statsBox = ui.vbox()
        c.addView(statsBox)
        chart1 = LineChart(a, 150); chart2 = LineChart(a, 120)
        c.addView(chart1, ui.lp(8))
        c.addView(chart2, ui.lp(8))

        c.addView(ui.section("More analysis", Ic.PULSE))
        insightBox = ui.vbox()
        c.addView(insightBox)

        c.addView(ui.section("Out-of-spec log", Ic.FLAG))
        evBox = ui.vbox()
        c.addView(evBox)

        c.addView(ui.section("Record & share", Ic.DOWNLOAD))
        recBtn = ui.btn("Record session", Ui.BAD) { toggleRecord() }
        c.addView(recBtn, ui.lp(4))
        c.addView(ui.row(
            ui.btn("Snapshot CSV", Ui.CARD) { snapshot() },
            ui.btn("Report PDF", Ui.CARD) { report() }
        ), ui.lp(8))
        c.addView(ui.btn("Reset learned norms", Ui.CARD) { SpecEngine.resetBaseline(); ui.toast("Your car's norms will be learned again"); lastSlow = 0L }, ui.lp(8))
        c.addView(ui.hint("Ranges are typical values for a healthy car, not factory data for one model. Treat them as a guide.", 11f), ui.lp(10))
        return ui.scroll(c)
    }

    override fun onShow() { sig = ""; lastSlow = 0L; paintCats(); paintStyles() }

    /** "View: Cards · Dials · List · Tiles · Words": the same readings drawn in a different way. */
    private fun paintStyles() {
        styleRow.removeAllViews()
        styleRow.addView(ui.tv("View", 12f, Ui.DIM).apply { setPadding(0, 0, ui.dp(10), 0) })
        for ((k, label) in styles) {
            val on = Prefs.liveStyle == k
            styleRow.addView(ui.tv(label, 12.5f, if (on) Ui.WHITE else Ui.DIM, on).apply {
                background = ui.rounded(if (on) Ui.VIOLET else Ui.CARD, 16)
                setPadding(ui.dp(12), ui.dp(6), ui.dp(12), ui.dp(6))
                setOnClickListener { Prefs.liveStyle = k; sig = ""; paintStyles() }
            }, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { rightMargin = ui.dp(6) })
        }
    }

    private fun paintCats() {
        catRow.removeAllViews()
        val n = if (lastIssueN > 0) lastIssueN else 0
        for (cn in cats) {
            val on = cn == cat
            val label = if (cn == "Issues" && n > 0) "Issues $n" else cn
            val col = if (cn == "Issues" && n > 0) Ui.BAD else Ui.ACC
            catRow.addView(ui.tv(label, 13f, if (on) Ui.WHITE else Ui.DIM, on).apply {
                background = ui.rounded(if (on) col else Ui.CARD, 18)
                setPadding(ui.dp(14), ui.dp(8), ui.dp(14), ui.dp(8))
                setOnClickListener { cat = cn; sig = ""; paintCats() }
            }, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { rightMargin = ui.dp(8) })
        }
        val sortOn = Prefs.liveSortIssues
        catRow.addView(ui.tv(if (sortOn) "Sort: issues first" else "Sort: default", 12f, Ui.DIM).apply {
            background = ui.outlined(Ui.BG, Ui.STROKE, 18, 1)
            setPadding(ui.dp(12), ui.dp(8), ui.dp(12), ui.dp(8))
            setOnClickListener { Prefs.liveSortIssues = !Prefs.liveSortIssues; sig = ""; paintCats() }
        })
    }

    private fun category(p: Int): String = when (p) {
        0x05, 0x5C, 0x3C, 0x3D, 0x3E, 0x3F -> "Temp"
        0x0F, 0x10, 0x0B, 0x33, 0x46, 0x68, 0x6B -> "Air"
        0x42, 0x43, 0x4D, 0x4E, 0x10001, 0x10002, 0x10003 -> "Electrical"
        0x03, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x22, 0x23, 0x2F, 0x51, 0x52, 0x5E, 0x2D -> "Fuel"
        in 0x13..0x1B, in 0x24..0x2B, in 0x34..0x3B, 0x2C, 0x2E, 0x78, 0x79 -> "Emission"
        else -> "Engine"
    }

    private fun catColor(c: String) = when (c) {
        "Fuel" -> Ui.ORANGE; "Air" -> Ui.CYAN; "Temp" -> Ui.BAD; "Electrical" -> Ui.WARN; "Emission" -> Ui.GOOD; "Custom" -> Ui.PINK; else -> Ui.ACC
    }

    private fun catIcon(c: String) = when (c) {
        "Fuel" -> Ic.FUEL; "Air" -> Ic.WIND; "Temp" -> Ic.THERM; "Electrical" -> Ic.BATTERY; "Emission" -> Ic.LEAF; "Custom" -> Ic.CODE; "Pinned" -> Ic.PIN; else -> Ic.ENGINE
    }

    private fun ring(key: String) = calcHist.getOrPut(key) { Ring(120) }

    private fun series(e: Entry): FloatArray {
        val m = ObdManager
        return if (e.pid != null) m.history[e.pid]?.values() ?: FloatArray(0) else ring(e.key).values()
    }

    private fun rawOf(e: Entry): Double? = when {
        e.pid != null -> ObdManager.values[e.pid]
        e.key == "calc:batt" -> ObdManager.batteryV
        else -> null
    }

    private fun stOf(e: Entry, c: SpecCtx): Status? {
        val sp = e.specPid ?: return null
        val v = rawOf(e) ?: return null
        return SpecEngine.status(sp, v, c)
    }

    private fun textOf(e: Entry): String {
        val m = ObdManager
        if (e.pid != null) {
            val def = Pids.byId[e.pid]
            return m.texts[e.pid] ?: m.values[e.pid]?.let { val (cv, _) = Units.conv(e.unit, it); "%.${def?.decimals ?: 1}f".format(cv) } ?: "…"
        }
        return when (e.key) {
            "calc:fuel" -> m.fuelRate()?.let { "%.2f".format(Units.vol(it, "L")) } ?: "--"
            "calc:econ" -> m.engine.instantKmpl?.let { "%.1f".format(it) } ?: "--"
            "calc:acc" -> "%+.2f".format(m.engine.liveAccelG)
            "calc:batt" -> ui.f(m.batteryV, 2)
            else -> "…"
        }
    }

    private fun allEntries(): List<Entry> {
        val m = ObdManager
        val u = m.vehicle.spec.unit
        val list = mutableListOf<Entry>()
        list += Entry("calc:fuel", "Fuel rate", "$u/h", "Fuel", null)
        list += Entry("calc:econ", "Instant economy", "km/$u", "Fuel", null)
        list += Entry("calc:acc", "Acceleration", "g", "Engine", null)
        list += Entry("calc:batt", "Battery (pin 16)", "V", "Electrical", null)
        for (p in m.supported.filter { !Pids.isBitmap(it) }) { val d = Pids.byId[p]; list += Entry("p$p", d?.name ?: Pids.nameOf(p), d?.unit ?: "", category(p), p) }
        return list
    }

    private fun rebuild() {
        val c = SpecEngine.ctx(true)
        val all = allEntries()
        val pn = pins()
        var list = when (cat) {
            "Issues" -> all.filter { (stOf(it, c)?.level ?: 0) >= 1 }
            "Pinned" -> all.filter { it.key in pn }
            "All" -> all
            else -> all.filter { it.cat == cat }
        }
        if (Prefs.liveSortIssues) list = list.sortedByDescending { stOf(it, c)?.level ?: 0 }
        entries = list
        grid.removeAllViews(); cells.clear(); groupDots.clear(); groupEntries.clear()
        if (list.isEmpty()) {
            grid.addView(ui.tv(when (cat) {
                "Issues" -> "No readings outside the typical range. 👍"
                "Pinned" -> "Nothing pinned yet. Open a reading's ⓘ sheet and tap Pin."
                else -> "No readings in this group yet."
            }, 13f, Ui.DIM).apply { setPadding(0, ui.dp(8), 0, ui.dp(8)) })
            return
        }
        if (cat == "All") {
            val pinned = list.filter { it.key in pn }
            if (pinned.isNotEmpty()) addGroup("Pinned", pinned)
            for (g in groups) addGroup(g, list.filter { it.cat == g && it.key !in pn })
        } else addCells(list)
    }

    private fun addGroup(name: String, list: List<Entry>) {
        if (list.isEmpty()) return
        val dot = View(a).apply { background = android.graphics.drawable.GradientDrawable().apply { shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(Ui.GOOD) } }
        groupDots[name] = dot; groupEntries[name] = list
        grid.addView(LinearLayout(a).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(ui.iconView(catIcon(name), catColor(name), 16), LinearLayout.LayoutParams(ui.dp(16), ui.dp(16)).apply { rightMargin = ui.dp(8) })
            addView(ui.tv(name + "  ·  ${list.size}", 13f, Ui.DIM, true), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            addView(dot, LinearLayout.LayoutParams(ui.dp(10), ui.dp(10)))
        }, ui.lp(14))
        addCells(list)
    }

    private fun addCells(list: List<Entry>) {
        // cards and dials sit two to a row, tiles three, list and words one per row
        val style = Prefs.liveStyle
        val per = if (style == "tiles") 3 else if (style == "list" || style == "words") 1 else 2
        list.chunked(per).forEach { chunk ->
            val views = chunk.map { e -> makeCell(e) }.toMutableList<View>()
            while (views.size < per) views.add(View(a))
            grid.addView(ui.grid(*views.toTypedArray()), ui.lp(if (per == 1) 6 else 8))
        }
    }

    private fun makeCell(e: Entry): View {
        val cell = when (Prefs.liveStyle) {
            "dials" -> dialCell(e)
            "list" -> listCell(e)
            "tiles" -> tileCell(e)
            "words" -> wordsCell(e)
            else -> cardCell(e)
        }
        cells[e.key] = cell
        return cell.card
    }

    /** Tap = graph this reading, long-press = info sheet (the same in every style). */
    private fun wire(card: View, e: Entry) {
        if (e.pid != null || e.key.startsWith("calc")) {
            card.setOnClickListener { pid1 = e.key; if (pid2 == e.key) pid2 = null }
            card.setOnLongClickListener { showInfo(e); true }
        }
    }

    private fun infoIcon(e: Entry): View? =
        if (e.specPid != null || e.pid != null) ui.iconView(Ic.INFO, Ui.DIM, 15).apply { setOnClickListener { showInfo(e) } } else null

    private fun addInfo(row: LinearLayout, e: Entry) {
        infoIcon(e)?.let { row.addView(it, LinearLayout.LayoutParams(ui.dp(15), ui.dp(15)).apply { leftMargin = ui.dp(6) }) }
    }

    /** Border: selected (cyan) / compared (pink) / out of range (amber or red) / none. */
    private fun cardBg(l: Look, r: Int) =
        if (l.sel) ui.outlined(Ui.SEL, Ui.CYAN, r, 2) else if (l.cmp) ui.outlined(Ui.SEL, Ui.PINK, r, 2)
        else if (l.bad) ui.outlined(Ui.CARD, Ui.alpha(lc(l.level), 200), r, 2) else ui.rounded(Ui.CARD, r)

    private fun nameView(e: Entry, size: Float = 11.5f, color: Int = Ui.DIM) =
        ui.tv(e.name, size, color).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END }

    private fun starView() = ui.tv("★", 12f, Ui.WARN, true).apply { visibility = View.GONE }

    /** Plain-language version of the status label. */
    private fun verdict(s: Status?): String = if (s == null) "" else Lang.t(when (s.label) {
        "OK" -> "normal"
        "Low" -> "a little low"
        "High" -> "a little high"
        "Out of spec ↓" -> "too low"
        "Out of spec ↑" -> "too high"
        "Off your norm" -> if (s.dir > 0) "higher than usual for your car" else "lower than usual for your car"
        "Warming up" -> "still warming up"
        "MIL ON" -> "check-engine lamp is ON"
        "Fuel system fault" -> "fuel system fault"
        "Still open loop" -> "still in open loop"
        else -> s.label
    })

    private fun statusColor(l: Look) = if (l.st == null) Ui.DIM else if (l.warming) Ui.CYAN else lc(l.level)

    /* ---- style 1: cards (value, range bar, status, small graph) ---- */

    private fun cardCell(e: Entry): Cell {
        val value = ui.tv("…", 21f, Ui.WHITE, true)
        val unit = ui.tv(Units.label(e.unit), 11.5f, Ui.DIM)
        val trend = ui.tv("", 14f, Ui.DIM, true)
        val spark = SparkView(a).apply { color = catColor(e.cat) }
        val bar = SpecBar(a).apply { visibility = View.GONE }
        val st = ui.tv("", 10.5f, Ui.DIM, true)
        val star = starView()
        val card = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(ui.dp(12), ui.dp(10), ui.dp(12), ui.dp(8))
            addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL
                addView(nameView(e), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(star, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { leftMargin = ui.dp(4) })
                addInfo(this, e)
            })
            addView(LinearLayout(a).apply {
                gravity = Gravity.BOTTOM
                addView(value); addView(unit, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { leftMargin = ui.dp(4); bottomMargin = ui.dp(3) })
                addView(View(a), LinearLayout.LayoutParams(0, 1, 1f)); addView(trend)
            }, ui.lp(2))
            addView(bar, ui.lp(4))
            addView(st, ui.lp(0))
            addView(spark, ui.lp(2))
            wire(this, e)
        }
        return Cell(card) { l ->
            value.text = l.text
            unit.text = l.unit
            spark.set(l.data)
            if (l.trend.isNotEmpty()) { trend.text = l.trend; trend.setTextColor(l.trendColor) }
            bar.set(l.spec, l.raw, l.level)
            if (l.st != null) { st.text = l.st.label; st.setTextColor(if (l.warming) Ui.CYAN else lc(l.level)) } else st.text = ""
            value.setTextColor(if (l.bad) Ui.lighten(lc(l.level), 1.2f) else Ui.WHITE)
            star.visibility = if (l.pinned) View.VISIBLE else View.GONE
            card.background = cardBg(l, 16)
        }
    }

    /* ---- style 2: dials (half-circle gauge in the reading's own zones) ---- */

    private fun dialCell(e: Entry): Cell {
        val trend = ui.tv("", 13f, Ui.DIM, true)
        val star = starView()
        val dial = DialView(a)
        val st = ui.tv("", 10.5f, Ui.DIM, true).apply { gravity = Gravity.CENTER_HORIZONTAL }
        val card = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(ui.dp(10), ui.dp(10), ui.dp(10), ui.dp(8))
            addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL
                addView(nameView(e), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(star, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { leftMargin = ui.dp(4) })
                addView(trend, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { leftMargin = ui.dp(4) })
                addInfo(this, e)
            })
            addView(dial, ui.lp(2))
            addView(st, ui.lp(0))
            wire(this, e)
        }
        return Cell(card) { l ->
            dial.set(l.spec, l.raw, l.level, l.data, catColor(l.e.cat), l.text, l.unit, if (l.bad) Ui.lighten(lc(l.level), 1.2f) else Ui.WHITE)
            if (l.trend.isNotEmpty()) { trend.text = l.trend; trend.setTextColor(l.trendColor) }
            if (l.st != null) { st.text = l.st.label; st.setTextColor(statusColor(l)) } else st.text = ""
            star.visibility = if (l.pinned) View.VISIBLE else View.GONE
            card.background = cardBg(l, 16)
        }
    }

    /* ---- style 3: list (one compact line per reading) ---- */

    private fun listCell(e: Entry): Cell {
        val dot = View(a)
        val value = ui.tv("…", 15f, Ui.WHITE, true).apply { maxLines = 1; gravity = Gravity.END }
        val unit = ui.tv(Units.label(e.unit), 10.5f, Ui.DIM)
        val trend = ui.tv("", 13f, Ui.DIM, true)
        val bar = SpecBar(a).apply { visibility = View.GONE }
        val star = starView()
        val card = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(ui.dp(12), ui.dp(9), ui.dp(12), ui.dp(9))
            addView(dot, LinearLayout.LayoutParams(ui.dp(9), ui.dp(9)).apply { rightMargin = ui.dp(10) })
            addView(nameView(e, 13f, Ui.WHITE), LinearLayout.LayoutParams(0, Ui.WRAP, 1f).apply { rightMargin = ui.dp(8) })
            addView(star, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { rightMargin = ui.dp(4) })
            addView(bar, LinearLayout.LayoutParams(ui.dp(66), Ui.WRAP).apply { rightMargin = ui.dp(8) })
            // value and unit share one box of a minimum width, so the range bars of all rows line up
            addView(LinearLayout(a).apply {
                gravity = Gravity.END or Gravity.BOTTOM
                minimumWidth = ui.dp(76)
                addView(value, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP))
                addView(unit, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { leftMargin = ui.dp(3); bottomMargin = ui.dp(1) })
            }, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP))
            addView(trend, LinearLayout.LayoutParams(ui.dp(16), Ui.WRAP).apply { leftMargin = ui.dp(4) })
            infoIcon(e)?.let { addView(it, LinearLayout.LayoutParams(ui.dp(15), ui.dp(15)).apply { leftMargin = ui.dp(6) }) }
            wire(this, e)
        }
        return Cell(card) { l ->
            dot.background = android.graphics.drawable.GradientDrawable().apply {
                shape = android.graphics.drawable.GradientDrawable.OVAL
                setColor(if (l.st == null) Ui.alpha(Ui.DIM, 120) else statusColor(l))
            }
            value.text = l.text; unit.text = l.unit
            value.setTextColor(if (l.bad) Ui.lighten(lc(l.level), 1.2f) else Ui.WHITE)
            trend.text = if (l.trend == "▬") "" else l.trend      // a short row only shows rising or falling
            trend.setTextColor(l.trendColor)
            bar.set(l.spec, l.raw, l.level)
            star.visibility = if (l.pinned) View.VISIBLE else View.GONE
            card.background = cardBg(l, 12)
        }
    }

    /* ---- style 4: tiles (a colour-coded board: green fine, amber watch, red out of range) ---- */

    private fun tileCell(e: Entry): Cell {
        val value = ui.tv("…", 17f, Ui.WHITE, true).apply { maxLines = 1 }
        val unit = ui.tv(Units.label(e.unit), 10f, Ui.DIM).apply { maxLines = 1 }
        val star = starView()
        val card = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            minimumHeight = ui.dp(66)
            setPadding(ui.dp(10), ui.dp(8), ui.dp(10), ui.dp(8))
            addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL
                addView(nameView(e, 10.5f), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(star, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { leftMargin = ui.dp(3) })
            })
            addView(LinearLayout(a).apply {
                gravity = Gravity.BOTTOM
                addView(value); addView(unit, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { leftMargin = ui.dp(3); bottomMargin = ui.dp(2) })
            }, ui.lp(6))
            wire(this, e)
        }
        return Cell(card) { l ->
            value.text = l.text; unit.text = l.unit
            // long texts (e.g. "Closed loop (O2)") get a smaller size so they still fit the tile
            value.textSize = when { l.text.length <= 6 -> 17f; l.text.length <= 9 -> 14f; l.text.length <= 13 -> 12f; else -> 10.5f }
            value.setTextColor(if (l.bad) Ui.lighten(lc(l.level), 1.3f) else Ui.WHITE)
            star.visibility = if (l.pinned) View.VISIBLE else View.GONE
            val tint = when {
                l.st == null -> Ui.CARD
                l.warming -> Ui.alpha(Ui.CYAN, 55)
                l.level == 0 -> Ui.alpha(Ui.GOOD, 48)
                l.level == 1 -> Ui.alpha(Ui.WARN, 85)
                else -> Ui.alpha(Ui.BAD, 105)
            }
            card.background = if (l.sel) ui.outlined(Ui.SEL, Ui.CYAN, 14, 2) else if (l.cmp) ui.outlined(Ui.SEL, Ui.PINK, 14, 2)
            else android.graphics.drawable.LayerDrawable(arrayOf<android.graphics.drawable.Drawable>(ui.rounded(Ui.CARD, 14), ui.rounded(tint, 14)))
        }
    }

    /* ---- style 5: words (the value, a plain-language verdict and the usual range) ---- */

    private fun wordsCell(e: Entry): Cell {
        val value = ui.tv("…", 17f, Ui.WHITE, true).apply { maxLines = 1 }
        val says = ui.tv("", 13f, Ui.DIM, true)
        val usual = ui.tv("", 11.5f, Ui.DIM)
        val star = starView()
        val card = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(ui.dp(12), ui.dp(10), ui.dp(12), ui.dp(10))
            addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL
                addView(nameView(e), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(star, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { leftMargin = ui.dp(4) })
                addInfo(this, e)
            })
            addView(LinearLayout(a).apply {
                gravity = Gravity.BOTTOM
                addView(value)
                addView(says, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { leftMargin = ui.dp(8); bottomMargin = ui.dp(1) })
            }, ui.lp(2))
            addView(usual, ui.lp(2))
            wire(this, e)
        }
        return Cell(card) { l ->
            value.text = (l.text + " " + l.unit).trim()
            value.setTextColor(if (l.bad) Ui.lighten(lc(l.level), 1.2f) else Ui.WHITE)
            val v = verdict(l.st)
            says.text = if (v.isEmpty()) "" else "· $v"
            says.setTextColor(statusColor(l))
            val sp = l.e.specPid
            val range = if (sp != null && l.spec != null) SpecEngine.rangeText(sp, l.spec) else ""
            usual.text = if (range.isEmpty()) "" else Lang.t("Usual:") + " " + range
            usual.visibility = if (range.isEmpty()) View.GONE else View.VISIBLE
            star.visibility = if (l.pinned) View.VISIBLE else View.GONE
            card.background = cardBg(l, 16)
        }
    }

    /* ---------------------------- info sheet ---------------------------- */

    private fun showInfo(e: Entry) {
        val c = SpecEngine.ctx(true)
        val sp = e.specPid
        val raw = rawOf(e)
        val st = stOf(e, c)
        val l = ui.vbox().apply { setPadding(ui.dp(16), ui.dp(14), ui.dp(16), ui.dp(4)) }
        l.addView(LinearLayout(a).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(ui.tv(e.name, 17f, Ui.WHITE, true), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            if (st != null) addView(ui.chip(st.label, lc(st.level)))
        })
        l.addView(LinearLayout(a).apply {
            gravity = Gravity.BOTTOM
            addView(ui.tv(textOf(e), 32f, Ui.WHITE, true))
            addView(ui.tv(Units.label(e.unit), 14f, Ui.DIM), LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { leftMargin = ui.dp(6); bottomMargin = ui.dp(6) })
        }, ui.lp(6))
        val spec = if (sp != null) SpecEngine.specFor(sp, c) else null
        if (spec != null) {
            l.addView(SpecBar(a).apply { tall = true; set(spec, raw, st?.level ?: 0) }, ui.lp(4))
            l.addView(ui.tv("Normal range: " + SpecEngine.rangeText(sp!!, spec), 12.5f, Color.parseColor("#D5DEE8")), ui.lp(6))
        } else if (sp != null) l.addView(ui.hint("No fixed range applies in the current situation (for example the engine is off or not warm).", 12f), ui.lp(6))
        else l.addView(ui.tv("No specification for this signal.", 12f, Ui.DIM), ui.lp(6))

        // this-drive statistics
        val dec = e.pid?.let { Pids.byId[it]?.decimals } ?: 1
        val tri: Triple<Double, Double, Double>? = if (e.pid != null) SpecEngine.statOf(e.pid)?.let { Triple(Units.conv(e.unit, it.first).first, Units.conv(e.unit, it.second).first, Units.conv(e.unit, it.third).first) }
        else series(e).let { s -> if (s.isEmpty()) null else Triple(s.min().toDouble(), s.average(), s.max().toDouble()) }
        if (tri != null) {
            val (x1, t1) = ui.stat(Ic.DOWNLOAD, "Min", Ui.CYAN); t1.text = "%.${dec}f".format(tri.first)
            val (x2, t2) = ui.stat(Ic.GAUGE, "Average", Ui.ACC); t2.text = "%.${dec}f".format(tri.second)
            val (x3, t3) = ui.stat(Ic.BOLT, "Max", Ui.ORANGE); t3.text = "%.${dec}f".format(tri.third)
            l.addView(ui.tv("THIS DRIVE", 11f, Ui.DIM), ui.lp(14))
            l.addView(ui.row(x1, x2, x3), ui.lp(4))
        }
        val ser = series(e)
        if (ser.size >= 3) {
            val ch = LineChart(a, 110); ch.set(ser, e.name, if (e.unit.isNotEmpty()) " ${Units.label(e.unit)}" else "", catColor(e.cat))
            l.addView(ch, ui.lp(8))
        }

        // own-car baseline
        if (e.pid != null && SpecEngine.learnable(e.pid)) {
            val b = SpecEngine.baseline(e.pid, c)
            val txt = if (b != null) "Your car's usual: %s (±%s) from %d samples".format(SpecEngine.fmt(e.pid, b.mean), SpecEngine.fmt(e.pid, b.sd), b.n)
            else "Learning your car's normal for this reading. It needs about ${SpecEngine.BASE_READY} samples in the right conditions (warm engine, idle or steady driving)."
            l.addView(ui.tv("YOUR CAR", 11f, Ui.DIM), ui.lp(14))
            l.addView(ui.tv(txt, 12.5f, Color.parseColor("#D5DEE8")), ui.lp(4))
        }

        // explanation
        val inf = if (sp != null) SpecEngine.infoFor(sp) else null
        l.addView(ui.tv("WHAT IS THIS?", 11f, Ui.DIM), ui.lp(14))
        if (inf != null) {
            l.addView(ui.tv(inf.what, 12.5f, Color.parseColor("#D5DEE8")), ui.lp(4))
            if (inf.low.isNotBlank()) l.addView(ui.tv("Low: ${inf.low}", 12.5f, Color.parseColor("#D5DEE8")), ui.lp(6))
            if (inf.high.isNotBlank()) l.addView(ui.tv("High: ${inf.high}", 12.5f, Color.parseColor("#D5DEE8")), ui.lp(6))
            if (inf.check.isNotBlank()) l.addView(ui.tv("What to check: ${inf.check}", 12.5f, Ui.VIOLET), ui.lp(6))
        } else l.addView(ui.tv(if (e.pid != null) "Standard OBD-II reading reported by the engine computer." else "Value calculated by the app from other readings.", 12.5f, Color.parseColor("#D5DEE8")), ui.lp(4))
        val cyc = ObdManager.cycleMs
        l.addView(ui.tv(
            (if (e.pid != null) "PID 0x%02X · Mode 01 · direct ECU value".format(e.pid) else "Calculated by the app") +
                    (if (cyc > 0) " · refreshed about every %.1f s".format(cyc / 1000.0) else ""), 11f, Ui.DIM), ui.lp(10))

        val pinned = e.key in pins()
        val dlg = AlertDialog.Builder(a).setView(ScrollView(a).apply { addView(l) }).setPositiveButton("Close", null).create()
        l.addView(ui.row(
            ui.btn(if (pinned) "Unpin" else "Pin", Ui.CARD) { setPin(e.key, !pinned); dlg.dismiss() },
            ui.btn("Graph", Ui.CARD) { pid1 = e.key; if (pid2 == e.key) pid2 = null; dlg.dismiss() },
            ui.btn("Compare", Ui.CARD) { pid2 = e.key; dlg.dismiss() }
        ), ui.lp(12))
        dlg.show()
        dlg.window?.setBackgroundDrawable(ColorDrawable(Ui.BG))
        dlg.getButton(AlertDialog.BUTTON_POSITIVE)?.setTextColor(Ui.ACC)
    }

    /* ---------------------------- summary, suggestions, log ---------------------------- */

    private fun contextLabel(c: SpecCtx): String = when {
        !c.running -> "Engine off"
        c.idle && !c.warm -> "Idling, warming up"
        c.idle -> "Idling, warm"
        !c.warm -> "Driving, warming up"
        else -> "Driving, warm"
    }

    private fun slow() {
        val m = ObdManager
        val c = SpecEngine.ctx(true)
        // summary
        summaryBox.removeAllViews()
        if (m.state != ObdManager.State.CONNECTED || c.v.isEmpty()) {
            summaryBox.addView(ui.iconCard(Ic.PLUG, Ui.DIM, "Waiting for live data", "Connect to the car to see readings checked against their normal range"))
        } else {
            val h = SpecEngine.health(c)
            val lvl = if (h.out > 0) 2 else if (h.watch > 0) 1 else 0
            val col = lc(lvl)
            val title = when {
                h.out > 0 -> "${h.out} reading${if (h.out == 1) "" else "s"} out of spec"
                h.watch > 0 -> "${h.watch} reading${if (h.watch == 1) "" else "s"} to watch"
                else -> "All readings in range"
            }
            val box = ui.vbox().apply {
                background = ui.outlined(Ui.CARD, Ui.alpha(col, 160), 18, 2)
                setPadding(ui.dp(14), ui.dp(12), ui.dp(14), ui.dp(12))
                addView(LinearLayout(a).apply {
                    gravity = Gravity.CENTER_VERTICAL
                    addView(ui.badge(if (lvl == 0) Ic.CHECK else Ic.WARN, col, 38), LinearLayout.LayoutParams(ui.dp(38), ui.dp(38)).apply { rightMargin = ui.dp(12) })
                    addView(ui.vbox().apply {
                        addView(ui.tv(title, 16f, Ui.WHITE, true))
                        addView(ui.hint("${contextLabel(c)} · ${h.total} readings checked", 12f))
                    }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                })
                if (h.total > 0) addView(LinearLayout(a).apply {
                    if (h.ok > 0) addView(View(a).apply { setBackgroundColor(Ui.GOOD) }, LinearLayout.LayoutParams(0, ui.dp(5), h.ok.toFloat()))
                    if (h.watch > 0) addView(View(a).apply { setBackgroundColor(Ui.WARN) }, LinearLayout.LayoutParams(0, ui.dp(5), h.watch.toFloat()))
                    if (h.out > 0) addView(View(a).apply { setBackgroundColor(Ui.BAD) }, LinearLayout.LayoutParams(0, ui.dp(5), h.out.toFloat()))
                }, ui.lp(10))
                addView(LinearLayout(a).apply {
                    addView(ui.chip("${h.ok} OK", Ui.GOOD), LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { rightMargin = ui.dp(8) })
                    addView(ui.chip("${h.watch} watch", Ui.WARN), LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { rightMargin = ui.dp(8) })
                    addView(ui.chip("${h.out} out", Ui.BAD))
                }, ui.lp(10))
                val prog = SpecEngine.baselineProgress()
                addView(ui.tv(if (prog >= 100) "Your car's norms learned (${SpecEngine.baselineCount()} readings)"
                else "Learning your car's normal: $prog %" + if (SpecEngine.baselineCount() > 0) " · ${SpecEngine.baselineCount()} ready" else "", 11.5f, Ui.DIM), ui.lp(8))
                if (h.out + h.watch > 0) setOnClickListener { cat = "Issues"; sig = ""; paintCats() }
            }
            summaryBox.addView(box)
        }

        // suggestions
        sugBox.removeAllViews()
        if (m.state == ObdManager.State.CONNECTED && c.v.isNotEmpty()) {
            val sg = SpecEngine.suggestions(c)
            if (sg.isEmpty()) sugBox.addView(ui.iconCard(Ic.CHECK, Ui.GOOD, "Nothing to fix", "Every reading is inside its normal range for what the car is doing."), ui.lp(0))
            else for (s in sg.take(5)) {
                val ent = s.pids.firstNotNullOfOrNull { p -> allEntries().firstOrNull { it.specPid == p } }
                sugBox.addView(ui.iconCard(if (s.sev >= 2) Ic.WARN else Ic.INFO, lc(if (s.sev >= 2) 2 else 1), s.title,
                    s.why + "\nWhat to do: " + s.fix, Ui.CARD, if (ent != null) ({ showInfo(ent) }) else null), ui.lp(6))
            }
        } else sugBox.addView(ui.hint("Suggestions appear once the engine is running.", 12f))

        // issues count for chip
        val issues = if (c.v.isEmpty()) 0 else SpecEngine.findings(c).size
        if (issues != lastIssueN) { lastIssueN = issues; paintCats() }

        // group dots
        for ((g, dot) in groupDots) {
            val worst = groupEntries[g]?.maxOfOrNull { stOf(it, c)?.takeIf { s -> s.label != "Warming up" }?.level ?: 0 } ?: 0
            dot.background = android.graphics.drawable.GradientDrawable().apply { shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(lc(worst)) }
        }

        // out-of-spec log
        evBox.removeAllViews()
        val evs = SpecEngine.eventList().takeLast(15).reversed()
        if (evs.isEmpty()) evBox.addView(ui.tv("Nothing outside the range this drive.", 12f, Ui.DIM))
        else for (ev in evs) evBox.addView(ui.tv("${hms.format(Date(ev.t))}  ${ev.name}: ${ev.text}", 12f, if (ev.level >= 2) Ui.BAD else Ui.WARN).apply { setPadding(0, ui.dp(3), 0, ui.dp(3)) })

        // more analysis
        insightBox.removeAllViews()
        val ins = insights()
        if (ins.isEmpty()) insightBox.addView(ui.tv("No extra analysis yet.", 12f, Ui.DIM))
        else for (i in ins) insightBox.addView(ui.iconCard(i.ic, lc(i.status), i.title, i.body), ui.lp(6))

        recBtn.text = if (SpecEngine.recording) "Stop & save (${SpecEngine.recordingSeconds()} s)" else "Record session"
    }

    private class Insight(val ic: Ic, val status: Int, val title: String, val body: String)

    private fun insights(): List<Insight> {
        val m = ObdManager; val v = m.values; val veh = m.vehicle
        val out = mutableListOf<Insight>()
        m.idleRpmStdDev()?.let { sd ->
            out += Insight(Ic.ENGINE, if (sd < 40) 0 else if (sd < 90) 1 else 2, "Idle stability ±%.0f rpm".format(sd),
                if (sd < 40) "Smooth idle" else "Unsteady idle – check plugs, throttle body, vacuum leaks")
        }
        val rpm = v[0x0C]; val maf = v[0x10]
        if (rpm != null && rpm > 500 && maf != null && veh.dispL > 0) {
            val ve = maf * 120.0 / rpm / (veh.dispL * 1.184) * 100
            out += Insight(Ic.WIND, 0, "Volumetric efficiency ≈ %.0f %%".format(ve), "Air %.1f g/s at %.0f rpm".format(maf, rpm))
        }
        val iat = v[0x0F]; val amb = v[0x46]
        if (iat != null && amb != null) out += Insight(Ic.WIND, 0, "Intake air %s".format(Units.tStr(iat)),
            "%.0f° above ambient".format(if (Units.tempF) (iat - amb) * 1.8 else iat - amb))
        val load = v[0x04]; val thr = v[0x11]
        if (load != null && thr != null) out += Insight(Ic.GAUGE, 0, "Load %.0f %% · throttle %.0f %%".format(load, thr), "Engine demand")
        out += Insight(Ic.TIMER, if (m.cycleMs in 1..400) 0 else 1, "Refresh %d ms".format(m.cycleMs),
            "%.1f updates/s · ${m.supported.count { !Pids.isBitmap(it) }} signals".format(if (m.cycleMs > 0) 1000.0 / m.cycleMs else 0.0))
        return out
    }

    /* ---------------------------- refresh ---------------------------- */

    override fun refresh() {
        val m = ObdManager
        val pids = m.supported.filter { !Pids.isBitmap(it) }
        val c = SpecEngine.ctx()
        val issueKey = if (cat == "Issues") allEntries().filter { (stOf(it, c)?.level ?: 0) >= 1 }.joinToString(",") { it.key } else ""
        val s = pids.joinToString(",") + "|" + "|" + cat + "|" + Prefs.liveSortIssues + "|" + Prefs.livePins + "|" + issueKey + "|" + Prefs.liveStyle
        if (s != sig) { sig = s; rebuild() }
        head.text = "${pids.size} signals · ${m.cycleMs} ms cycle"

        m.fuelRate()?.let { ring("calc:fuel").add(it.toFloat()) }
        m.engine.instantKmpl?.let { ring("calc:econ").add(it.toFloat()) }
        ring("calc:acc").add(m.engine.liveAccelG.toFloat())
        m.batteryV?.let { ring("calc:batt").add(it.toFloat()) }

        val pn = pins()
        for (e in entries) {
            val cl = cells[e.key] ?: continue
            val d = series(e)
            var tr = ""; var trc = Ui.DIM
            if (d.size >= 12) {
                val n = d.size
                val recent = d.takeLast(6).average(); val prev = d.drop(n - 12).take(6).average()
                val rng = (d.max() - d.min()).coerceAtLeast(1e-6f)
                val dlt = (recent - prev) / rng
                tr = if (dlt > 0.08) "▲" else if (dlt < -0.08) "▼" else "▬"
                trc = if (dlt > 0.08) Ui.WARN else if (dlt < -0.08) Ui.CYAN else Ui.DIM
            }
            val sp = e.specPid
            val spec = if (sp != null) SpecEngine.specFor(sp, c) else null
            cl.paint(Look(e, textOf(e), Units.label(e.unit), d, tr, trc, stOf(e, c), spec, rawOf(e), e.key in pn, e.key == pid1, e.key == pid2))
        }

        // graphs
        val e1 = entries.firstOrNull { it.key == pid1 } ?: allEntry(pid1)
        if (e1 != null) {
            val d1 = series(e1)
            chart1.set(d1, e1.name, if (e1.unit.isNotEmpty()) " ${e1.unit}" else "", Color.parseColor("#4FC3F7"))
            statsBox.removeAllViews()
            if (d1.isNotEmpty()) {
                val avg = d1.average(); val sd = Math.sqrt(d1.map { (it - avg) * (it - avg) }.average())
                val (x1, t1) = ui.stat(Ic.DOWNLOAD, "Min", Ui.CYAN); t1.text = "%.1f".format(d1.min())
                val (x2, t2) = ui.stat(Ic.GAUGE, "Avg", Ui.ACC); t2.text = "%.1f".format(avg)
                val (x3, t3) = ui.stat(Ic.BOLT, "Max", Ui.ORANGE); t3.text = "%.1f".format(d1.max())
                val (x4, t4) = ui.stat(Ic.PULSE, "σ", Ui.VIOLET); t4.text = "%.1f".format(sd)
                statsBox.addView(ui.row(x1, x2, x3, x4), ui.lp(2))
            }
        }
        val e2 = pid2?.let { k -> entries.firstOrNull { it.key == k } ?: allEntry(k) }
        if (e2 != null) { chart2.visibility = View.VISIBLE; chart2.set(series(e2), e2.name, if (e2.unit.isNotEmpty()) " ${e2.unit}" else "", Color.parseColor("#FF80AB")) }
        else chart2.visibility = View.GONE

        val now = System.currentTimeMillis()
        if (now - lastSlow > 1500) { lastSlow = now; slow() }
    }

    private fun allEntry(k: String): Entry? {
        val p = k.removePrefix("p").toIntOrNull()
        return if (k.startsWith("p") && p != null) Entry(k, Pids.byId[p]?.name ?: Pids.nameOf(p), Pids.byId[p]?.unit ?: "", category(p), p)
        else if (k.startsWith("calc:")) Entry(k, k.removePrefix("calc:"), "", "Engine", null) else null
    }

    /* ---------------------------- record / export ---------------------------- */

    private fun toggleRecord() {
        if (!SpecEngine.recording) {
            if (ObdManager.state != ObdManager.State.CONNECTED) { ui.toast("Connect to the car first"); return }
            SpecEngine.startRecording(); ui.toast("Recording one row per second. Tap again to stop and save.")
        } else {
            val csv = SpecEngine.stopRecording()
            if (csv == null) ui.toast("Nothing was recorded")
            else {
                val path = Exporter.writeText(a, "carobd_live_${stamp()}.csv", "text/csv", csv)
                ui.toast(if (path != null) "Saved to $path" else "Export failed – check storage permission")
            }
        }
        lastSlow = 0L
    }

    private fun snapshot() {
        val m = ObdManager
        val c = SpecEngine.ctx(true)
        val sb = StringBuilder("pid,name,value,unit,status,normal range\n")
        for ((p, v) in m.values.toSortedMap()) {
            val d = Pids.byId[p]
            val st = SpecEngine.status(p, v, c)
            val rg = SpecEngine.specFor(p, c)?.let { SpecEngine.rangeText(p, it) } ?: ""
            sb.append("%02X,\"%s\",%.3f,%s,%s,\"%s\"\n".format(p, d?.name ?: Pids.nameOf(p), v, d?.unit ?: "", st?.label ?: "", rg))
        }
        sb.append("\n# ${AppInfo.credit}\n")
        val path = ReportFmt.exportCsvText(a, "carobd_snapshot_${stamp()}", "Live data snapshot", ObdManager.vehicle.title, sb.toString())
        ui.toast(if (path != null) "Saved to $path" else "Export failed")
    }

    private fun report() {
        val p = Reports.liveData(a)
        ui.toast(if (p == null) "Connect to the car first, or check storage permission" else "Saved to $p")
    }
}
