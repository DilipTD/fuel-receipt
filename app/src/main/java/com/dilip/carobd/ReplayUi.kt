package com.dilip.carobd

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.Path
import android.view.View
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** One thing that can be shown in the replay's Drive Data panel: a recorded reading, per second of the drive. */
class ReplaySig(val key: String, val group: String, val name: String, val unit: String, val decimals: Int, val get: (TrackPoint) -> Double?) {
    var count = 0
}

object ReplaySigs {
    val COLORS = intArrayOf(Color.parseColor("#2F9BFF"), Color.parseColor("#FFB300"), Color.parseColor("#2EBD85"), Color.parseColor("#E5383B"),
        Color.parseColor("#8E6BFF"), Color.parseColor("#00D4E8"), Color.parseColor("#FF8A3D"), Color.parseColor("#E85DA8"))
    const val MAX = 8

    /** The readings this trip actually has, most recorded first. */
    fun build(track: List<TrackPoint>): List<ReplaySig> {
        val out = ArrayList<ReplaySig>()
        out += ReplaySig("spd", "Standard OBD-II", "Vehicle Speed Sensor", "km/h", 0) { it.speed }
        out += ReplaySig("rpm", "Standard OBD-II", "Engine RPM", "rpm", 0) { it.rpm }
        if (track.any { it.gpsSpeed != null }) out += ReplaySig("gps", "Misc.", "GPS speed", "km/h", 0) { it.gpsSpeed }
        if (track.any { RoadData.effectiveAt(it.wid, it.lim, it.lat, it.lon) != null }) out += ReplaySig("lim", "Misc.", "Road speed limit", "km/h", 0) { RoadData.effectiveAt(it.wid, it.lim, it.lat, it.lon)?.toDouble() }
        val ids = LinkedHashSet<Int>()
        for (p in track) p.pids?.keys?.let { ids.addAll(it) }
        for (id in ids.sorted()) {
            val d = Pids.byId[id]
            out += ReplaySig("p%X".format(id), "Standard OBD-II", d?.name ?: (if (id == TrackKeys.ALT) "Altitude" else if (id == TrackKeys.NOISE) "Noise level" else "PID %02X".format(id)), d?.unit ?: (if (id == TrackKeys.ALT) "m" else if (id == TrackKeys.NOISE) "dB" else ""), d?.decimals ?: 1) { it.pids?.get(id) }
        }
        for (s in out) s.count = track.count { s.get(it) != null }
        return out.filter { it.count > 0 }.sortedByDescending { it.count }
    }

    /** Converts for display when "imperial" is chosen: km/h → mph, °C → °F, kPa → psi. */
    fun conv(v: Double, unit: String, imperial: Boolean): Pair<Double, String> {
        if (!imperial) return v to unit
        return when (unit) {
            "km/h" -> v * 0.621371 to "mph"
            "°C", "C" -> v * 9 / 5 + 32 to "°F"
            "kPa" -> v * 0.145038 to "psi"
            "km" -> v * 0.621371 to "mi"
            else -> v to unit
        }
    }

    fun fmt(v: Double, decimals: Int): String = if (decimals <= 0 || abs(v) >= 1000) "%,.0f".format(v) else "%.${decimals}f".format(v)

    fun selected(all: List<ReplaySig>): List<ReplaySig> {
        val keys = Prefs.replaySel.split(",").filter { it.isNotBlank() }
        val sel = keys.mapNotNull { k -> all.firstOrNull { it.key == k } }
        return (if (sel.isEmpty()) all.filter { it.key == "spd" || it.key == "rpm" } else sel).take(MAX)
    }
}

/** Lines of the chosen readings around the replay position, with a cursor at "now" and values on the focused line. */
class ReplayGraph(ctx: Context) : View(ctx) {
    class Line(val name: String, val unit: String, val decimals: Int, val color: Int, val values: DoubleArray, val lo: Double, val hi: Double)
    private val d = ctx.resources.displayMetrics.density
    private var lines: List<Line> = emptyList()
    private var cursor = 0
    private var focus = 0
    private var imperial = false
    private val axis = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.parseColor("#7C8794"); textSize = 11f * d }
    private val grid = Paint().apply { color = Color.parseColor("#2A333D"); strokeWidth = 1f }
    private val ln = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = 2f * d; strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND }
    private val dotP = Paint(Paint.ANTI_ALIAS_FLAG)
    private val cur = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.parseColor("#88FFFFFF"); strokeWidth = 1.2f * d; pathEffect = DashPathEffect(floatArrayOf(4 * d, 4 * d), 0f) }
    var window = 120   // samples shown (one per second)
    /** Dragging along the graph moves the replay: called with the sample to jump to. */
    var onSeek: ((Int) -> Unit)? = null
    private var downX = 0f; private var downCursor = 0; private var lastN = 0

    override fun onTouchEvent(e: android.view.MotionEvent): Boolean {
        if (onSeek == null || lines.isEmpty()) return super.onTouchEvent(e)
        val pw = (width - 56 * d).coerceAtLeast(1f)
        when (e.actionMasked) {
            android.view.MotionEvent.ACTION_DOWN -> { downX = e.x; downCursor = cursor; parent?.requestDisallowInterceptTouchEvent(true); return true }
            android.view.MotionEvent.ACTION_MOVE -> {
                val n = lines.maxOf { it.values.size }
                val i = (downCursor - Math.round((e.x - downX) / pw * window)).coerceIn(0, max(0, n - 1))
                if (i != cursor) onSeek?.invoke(i)
                return true
            }
            android.view.MotionEvent.ACTION_UP, android.view.MotionEvent.ACTION_CANCEL -> { parent?.requestDisallowInterceptTouchEvent(false); return true }
        }
        return true
    }

    fun set(l: List<Line>, cursor: Int, focus: Int, imperial: Boolean) { lines = l; this.cursor = cursor; this.focus = focus.coerceIn(0, max(0, l.size - 1)); this.imperial = imperial; invalidate() }
    fun focusIndex() = focus
    fun lineCount() = lines.size

    override fun onMeasure(w: Int, h: Int) { setMeasuredDimension(MeasureSpec.getSize(w), (190 * d).toInt()) }

    override fun onDraw(c: Canvas) {
        val w = width.toFloat(); val h = height.toFloat()
        val l = 44 * d; val r = 12 * d; val t = 12 * d; val b = 24 * d
        val pw = w - l - r; val ph = h - t - b
        if (lines.isEmpty()) { c.drawText("Choose data with Select", l, h / 2, axis); return }
        val n = lines.maxOf { it.values.size }
        val from = (cursor - window / 2).coerceIn(0, max(0, n - window)); val to = min(n - 1, from + window)
        fun x(i: Int) = l + pw * (i - from).toFloat() / max(1, to - from)
        val f = lines[focus]
        val fr = ReplaySigsRange(f, imperial)
        for (k in 0..3) {
            val yy = t + ph * k / 3f
            c.drawLine(l, yy, w - r, yy, grid)
            val vv = fr.hi - (fr.hi - fr.lo) * k / 3.0
            c.drawText(ReplaySigs.fmt(vv, if (fr.hi - fr.lo < 10) 1 else 0), 2 * d, yy + 4 * d, axis)
        }
        for ((idx, ls) in lines.withIndex()) {
            val lo = ls.lo; val hi = if (ls.hi - ls.lo < 1e-9) ls.lo + 1 else ls.hi
            val path = Path(); var started = false
            for (i in from..min(to, ls.values.size - 1)) {
                val v = ls.values[i]; if (v.isNaN()) { started = false; continue }
                val px = x(i); val py = t + ph * (1 - ((v - lo) / (hi - lo)).toFloat())
                if (!started) { path.moveTo(px, py); started = true } else path.lineTo(px, py)
            }
            ln.color = ls.color; ln.alpha = if (idx == focus) 255 else 120; ln.strokeWidth = (if (idx == focus) 2.6f else 1.6f) * d
            c.drawPath(path, ln)
        }
        // values on the focused line at the start, the cursor and the end of the window
        for (i in listOf(from, cursor.coerceIn(from, to), to).distinct()) {
            if (i >= f.values.size || f.values[i].isNaN()) continue
            val lo = f.lo; val hi = if (f.hi - f.lo < 1e-9) f.lo + 1 else f.hi
            val px = x(i); val py = t + ph * (1 - ((f.values[i] - lo) / (hi - lo)).toFloat())
            dotP.color = Color.WHITE; c.drawCircle(px, py, 4.5f * d, dotP); dotP.color = f.color; c.drawCircle(px, py, 3f * d, dotP)
            val (cv, _) = ReplaySigs.conv(f.values[i], f.unit, imperial)
            val s = ReplaySigs.fmt(cv, f.decimals)
            val tx = (px - axis.measureText(s) / 2).coerceIn(l, w - r - axis.measureText(s))
            c.drawText(s, tx, py - 8 * d, axis)
        }
        val cx = x(cursor.coerceIn(from, to))
        c.drawLine(cx, t, cx, t + ph, cur)
        // time marks: seconds relative to now
        axis.textAlign = Paint.Align.CENTER
        c.drawText("-${(cursor - from)}s", l + 14 * d, h - 6 * d, axis); c.drawText("now", cx, h - 6 * d, axis); c.drawText("+${(to - cursor).coerceAtLeast(0)}s", w - r - 14 * d, h - 6 * d, axis)
        axis.textAlign = Paint.Align.LEFT
    }

    private class ReplaySigsRange(ls: Line, imperial: Boolean) {
        val lo = ReplaySigs.conv(ls.lo, ls.unit, imperial).first; val hi = ReplaySigs.conv(if (ls.hi - ls.lo < 1e-9) ls.lo + 1 else ls.hi, ls.unit, imperial).first
    }
}


/** Round road-speed-limit sign with your current speed under it; red when over the limit. */
class LimitSign(ctx: Context) : View(ctx) {
    private val d = ctx.resources.displayMetrics.density
    /** What is shown, for tests: "limit | speed", or "-" when no limit is known. */
    var shown = "-"
    private var limit: Int? = null
    private var speedText = ""
    private var over = false
    private val p = Paint(Paint.ANTI_ALIAS_FLAG)

    fun set(limitKmh: Int?, speedKmh: Double) {
        limit = limitKmh?.let { Units.spd(it.toDouble()).toInt() }
        val sp = Units.spd(speedKmh).toInt()
        speedText = "$sp ${Units.spdLabel}"
        over = limitKmh != null && speedKmh > limitKmh + Prefs.speedMargin
        shown = if (limit == null) "-" else "$limit | $sp"
        invalidate()
    }

    override fun onMeasure(w: Int, h: Int) { setMeasuredDimension((78 * d).toInt(), (108 * d).toInt()) }

    override fun onDraw(c: Canvas) {
        val cx = width / 2f; val r = 34 * d; val cy = r + 2 * d
        p.style = Paint.Style.FILL; p.color = Color.argb(60, 0, 0, 0); c.drawCircle(cx, cy + 2 * d, r + 2 * d, p)
        p.color = Color.WHITE; c.drawCircle(cx, cy, r, p)
        p.style = Paint.Style.STROKE; p.strokeWidth = 7 * d; p.color = if (limit == null) Color.parseColor("#9AA0AC") else Color.parseColor("#E5383B"); c.drawCircle(cx, cy, r - 3.5f * d, p)
        p.style = Paint.Style.FILL; p.color = Color.parseColor("#141B27"); p.typeface = Typeface.DEFAULT_BOLD; p.textAlign = Paint.Align.CENTER
        val t = limit?.toString() ?: "–"
        p.textSize = (if (t.length >= 3) 23f else 28f) * d
        c.drawText(t, cx, cy + p.textSize * 0.35f, p)
        // current speed pill
        val pill = RectF(2 * d, cy + r + 8 * d, width - 2 * d, cy + r + 32 * d)
        p.color = if (over) Color.parseColor("#E5383B") else Color.parseColor("#E61B2430"); c.drawRoundRect(pill, 12 * d, 12 * d, p)
        p.color = Color.WHITE; p.textSize = 12 * d; c.drawText(speedText, cx, pill.centerY() + 4.3f * d, p)
    }
}
