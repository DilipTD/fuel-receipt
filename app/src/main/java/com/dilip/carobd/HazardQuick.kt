package com.dilip.carobd

import android.app.AlertDialog
import android.graphics.Color
import android.view.Gravity
import android.widget.GridLayout
import android.widget.LinearLayout
import android.widget.TextView

/** One-tap hazard reporting at the current GPS position, reachable from Drive vision, Drive mode, Home, Road and the notification. */
object HazardQuick {
    val kinds = listOf("bump", "pothole", "curve", "camera", "school", "rail", "accident", "flood", "work", "animal", "police", "fog", "narrow", "hospital", "toll")
    private val colors = mapOf("bump" to Color.rgb(255, 179, 0), "pothole" to Color.rgb(255, 138, 61), "curve" to Color.rgb(0, 212, 232),
        "camera" to Color.rgb(229, 72, 77), "school" to Color.rgb(31, 164, 99), "rail" to Color.rgb(142, 107, 255),
        "accident" to Color.rgb(229, 72, 77), "flood" to Color.rgb(47, 128, 237), "work" to Color.rgb(255, 179, 0), "animal" to Color.rgb(176, 124, 76),
        "police" to Color.rgb(80, 130, 255), "fog" to Color.rgb(154, 167, 181), "narrow" to Color.rgb(255, 138, 61), "hospital" to Color.rgb(229, 72, 77), "toll" to Color.rgb(142, 107, 255))

    /** Saves and confirms by voice so the driver does not need to look. */
    fun save(kind: String): String {
        val ok = RoadAssist.reportHazard(kind)
        val msg = if (ok) "${RoadAssist.labelFor(kind)} saved" else "No GPS position yet – try again in a moment"
        try { Alerts.announce("hz-saved-${System.currentTimeMillis() / 2000}", msg, 0) } catch (_: Throwable) {}
        return msg
    }

    private val INFO = setOf("camera", "police", "hospital", "toll")
    private val RED = Color.rgb(215, 38, 61)
    private val BLUE = Color.rgb(0, 91, 187)

    /** Draws the hazard as a real road sign: red-bordered warning triangle, or blue information square. r = half the sign width. */
    @Suppress("UNUSED_PARAMETER") fun drawSymbol(c: android.graphics.Canvas, kind: String, cx: Float, cy: Float, r: Float, col: Int) {
        val p = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)
        p.strokeJoin = android.graphics.Paint.Join.ROUND
        val info = kind in INFO
        if (info) {
            val rr = android.graphics.RectF(cx - r * 0.92f, cy - r * 0.92f, cx + r * 0.92f, cy + r * 0.92f)
            p.style = android.graphics.Paint.Style.FILL; p.color = BLUE; c.drawRoundRect(rr, r * 0.2f, r * 0.2f, p)
            p.style = android.graphics.Paint.Style.STROKE; p.strokeWidth = r * 0.07f; p.color = Color.WHITE
            c.drawRoundRect(android.graphics.RectF(rr.left + r * 0.08f, rr.top + r * 0.08f, rr.right - r * 0.08f, rr.bottom - r * 0.08f), r * 0.14f, r * 0.14f, p)
            pictogram(c, kind, cx, cy, r * 0.82f, Color.WHITE, BLUE)
        } else {
            val tri = android.graphics.Path()
            tri.moveTo(cx, cy - r * 1.0f); tri.lineTo(cx + r * 1.05f, cy + r * 0.82f); tri.lineTo(cx - r * 1.05f, cy + r * 0.82f); tri.close()
            p.style = android.graphics.Paint.Style.FILL; p.color = Color.WHITE; c.drawPath(tri, p)
            p.style = android.graphics.Paint.Style.STROKE; p.strokeWidth = r * 0.2f; p.color = RED; c.drawPath(tri, p)
            pictogram(c, kind, cx, cy + r * 0.2f, r * 0.7f, Color.rgb(20, 20, 24), Color.WHITE)
        }
    }

    /** The black (or white on blue) picture inside the sign; r is the radius of the free area, col is the sign's fill. */
    private fun pictogram(c: android.graphics.Canvas, kind: String, cx: Float, cy: Float, r: Float, ink: Int, col: Int) {
        val p = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)
        p.strokeWidth = r * 0.12f; p.strokeCap = android.graphics.Paint.Cap.ROUND; p.strokeJoin = android.graphics.Paint.Join.ROUND; p.color = ink
        val u = r / 10f
        fun fill() { p.style = android.graphics.Paint.Style.FILL }
        fun line() { p.style = android.graphics.Paint.Style.STROKE }
        when (kind) {
            "warn" -> { fill(); c.drawRoundRect(android.graphics.RectF(cx - 1.4f * u, cy - 6 * u, cx + 1.4f * u, cy + 2.5f * u), u, u, p); c.drawCircle(cx, cy + 5.5f * u, 1.5f * u, p) }
            "bump" -> { line(); val pa = android.graphics.Path(); pa.moveTo(cx - 6 * u, cy + 3 * u); pa.cubicTo(cx - 3 * u, cy - 6 * u, cx + 3 * u, cy - 6 * u, cx + 6 * u, cy + 3 * u); c.drawPath(pa, p); c.drawLine(cx - 7 * u, cy + 3 * u, cx + 7 * u, cy + 3 * u, p)
                p.strokeWidth = r * 0.06f; c.drawLine(cx - 5 * u, cy + 6 * u, cx + 5 * u, cy + 6 * u, p) }
            "pothole" -> { fill(); p.color = Color.argb(90, Color.red(ink), Color.green(ink), Color.blue(ink)); c.drawOval(android.graphics.RectF(cx - 6 * u, cy - 1.5f * u, cx + 6 * u, cy + 4 * u), p)
                line(); p.color = ink; c.drawOval(android.graphics.RectF(cx - 6 * u, cy - 1.5f * u, cx + 6 * u, cy + 4 * u), p)
                p.strokeWidth = r * 0.07f; c.drawLine(cx - 3 * u, cy - 4 * u, cx - 1 * u, cy - 2 * u, p); c.drawLine(cx + 2 * u, cy - 5 * u, cx + 3.5f * u, cy - 2.5f * u, p) }
            "curve" -> { line(); val pa = android.graphics.Path(); pa.moveTo(cx - 4 * u, cy + 6 * u); pa.cubicTo(cx - 4 * u, cy - 1 * u, cx + 4 * u, cy + 1 * u, cx + 4 * u, cy - 5 * u); c.drawPath(pa, p)
                val h = android.graphics.Path(); h.moveTo(cx + 4 * u, cy - 7 * u); h.lineTo(cx + 1.5f * u, cy - 3.5f * u); h.lineTo(cx + 6.5f * u, cy - 3.5f * u); h.close(); fill(); c.drawPath(h, p) }
            "camera" -> { line(); c.drawRoundRect(android.graphics.RectF(cx - 7 * u, cy - 3.5f * u, cx + 7 * u, cy + 5 * u), 1.5f * u, 1.5f * u, p); c.drawCircle(cx, cy + 0.8f * u, 2.6f * u, p)
                fill(); c.drawRect(cx - 3 * u, cy - 6 * u, cx + 1 * u, cy - 3.5f * u, p); c.drawCircle(cx + 5 * u, cy - 1.5f * u, 0.8f * u, p) }
            "school" -> { fill(); c.drawCircle(cx - 3 * u, cy - 5 * u, 1.7f * u, p); c.drawCircle(cx + 3.5f * u, cy - 4 * u, 1.4f * u, p)
                line(); c.drawLine(cx - 3 * u, cy - 3 * u, cx - 3 * u, cy + 2 * u, p); c.drawLine(cx - 3 * u, cy + 2 * u, cx - 5 * u, cy + 7 * u, p); c.drawLine(cx - 3 * u, cy + 2 * u, cx - 1 * u, cy + 7 * u, p); c.drawLine(cx - 6 * u, cy - 1 * u, cx, cy - 1 * u, p)
                p.strokeWidth = r * 0.08f; c.drawLine(cx + 3.5f * u, cy - 2.5f * u, cx + 3.5f * u, cy + 1.5f * u, p); c.drawLine(cx + 3.5f * u, cy + 1.5f * u, cx + 2.2f * u, cy + 6 * u, p); c.drawLine(cx + 3.5f * u, cy + 1.5f * u, cx + 5 * u, cy + 6 * u, p) }
            "rail" -> { line(); c.drawLine(cx - 6 * u, cy - 6 * u, cx + 6 * u, cy + 6 * u, p); c.drawLine(cx + 6 * u, cy - 6 * u, cx - 6 * u, cy + 6 * u, p)
                p.strokeWidth = r * 0.07f; c.drawLine(cx - 7 * u, cy + 7.5f * u, cx + 7 * u, cy + 7.5f * u, p) }
            "accident" -> { fill(); val pa = android.graphics.Path(); val pts = floatArrayOf(0f, -8f, 2f, -3f, 7f, -5f, 4f, -1f, 8f, 2f, 3f, 2.5f, 3f, 7f, 0f, 3.5f, -3f, 7f, -3f, 2.5f, -8f, 2f, -4f, -1f, -7f, -5f, -2f, -3f)
                pa.moveTo(cx + pts[0] * u, cy + pts[1] * u); var i = 2; while (i < pts.size) { pa.lineTo(cx + pts[i] * u, cy + pts[i + 1] * u); i += 2 }; pa.close(); c.drawPath(pa, p) }
            "work" -> { fill(); val pa = android.graphics.Path(); pa.moveTo(cx - 6 * u, cy + 6 * u); pa.lineTo(cx - 2 * u, cy - 6 * u); pa.lineTo(cx + 2 * u, cy - 6 * u); pa.lineTo(cx + 6 * u, cy + 6 * u); pa.close(); c.drawPath(pa, p)
                p.color = col; c.drawRect(cx - 4.2f * u, cy - 2 * u, cx + 4.2f * u, cy - 0.2f * u, p); c.drawRect(cx - 5.2f * u, cy + 2.4f * u, cx + 5.2f * u, cy + 4.2f * u, p) }
            "animal" -> { fill(); c.drawOval(android.graphics.RectF(cx - 6 * u, cy - 2 * u, cx + 4 * u, cy + 3 * u), p); c.drawCircle(cx + 5 * u, cy - 3.5f * u, 2 * u, p)
                line(); c.drawLine(cx - 4 * u, cy + 2 * u, cx - 4 * u, cy + 7 * u, p); c.drawLine(cx + 2 * u, cy + 2 * u, cx + 2 * u, cy + 7 * u, p); c.drawLine(cx + 5 * u, cy - 5 * u, cx + 4 * u, cy - 8 * u, p) }
            "police" -> { fill(); val pa = android.graphics.Path(); pa.moveTo(cx, cy - 7 * u); pa.lineTo(cx + 6 * u, cy - 4 * u); pa.lineTo(cx + 5 * u, cy + 3 * u); pa.lineTo(cx, cy + 7.5f * u); pa.lineTo(cx - 5 * u, cy + 3 * u); pa.lineTo(cx - 6 * u, cy - 4 * u); pa.close(); c.drawPath(pa, p)
                p.color = col; c.drawCircle(cx, cy - 0.5f * u, 2 * u, p) }
            "fog" -> { line(); for (k in 0..2) { val y = cy + (k * 4f - 4f) * u; c.drawLine(cx - 6 * u + (k % 2) * 2 * u, y, cx + 6 * u - ((k + 1) % 2) * 2 * u, y, p) } }
            "narrow" -> { line(); c.drawLine(cx - 6 * u, cy - 6.5f * u, cx - 2 * u, cy, p); c.drawLine(cx - 2 * u, cy, cx - 6 * u, cy + 6.5f * u, p); c.drawLine(cx + 6 * u, cy - 6.5f * u, cx + 2 * u, cy, p); c.drawLine(cx + 2 * u, cy, cx + 6 * u, cy + 6.5f * u, p) }
            "signal" -> { line(); c.drawRoundRect(android.graphics.RectF(cx - 3 * u, cy - 6.5f * u, cx + 3 * u, cy + 6.5f * u), 1.5f * u, 1.5f * u, p); fill(); for (k in -1..1) c.drawCircle(cx, cy + k * 4f * u, 1.5f * u, p) }
            "cross" -> { fill(); c.drawCircle(cx, cy - 5.5f * u, 1.6f * u, p); line(); c.drawLine(cx, cy - 3.5f * u, cx, cy + 1.5f * u, p); c.drawLine(cx, cy + 1.5f * u, cx - 2 * u, cy + 5 * u, p); c.drawLine(cx, cy + 1.5f * u, cx + 2 * u, cy + 5 * u, p); c.drawLine(cx - 3 * u, cy - 1.5f * u, cx + 3 * u, cy - 1 * u, p)
                p.strokeWidth = r * 0.1f; for (k in 0..3) c.drawLine(cx - 7 * u + k * 4.6f * u, cy + 7 * u, cx - 5 * u + k * 4.6f * u, cy + 7 * u, p) }
            "rumble" -> { line(); for (k in 0..3) { val y = cy - 6 * u + k * 4 * u; c.drawLine(cx - 6 * u, y, cx + 6 * u, y, p) }; c.drawLine(cx - 6 * u, cy - 7 * u, cx - 6 * u, cy + 7 * u, p); c.drawLine(cx + 6 * u, cy - 7 * u, cx + 6 * u, cy + 7 * u, p) }
            "hill" -> { fill(); val pa = android.graphics.Path(); pa.moveTo(cx - 7 * u, cy + 6 * u); pa.lineTo(cx + 7 * u, cy + 6 * u); pa.lineTo(cx + 7 * u, cy - 4 * u); pa.close(); c.drawPath(pa, p)
                p.color = col; p.textSize = 6 * u; p.textAlign = android.graphics.Paint.Align.CENTER; p.isFakeBoldText = true; c.drawText("%", cx + 3 * u, cy + 4.5f * u, p) }
            "round" -> { line(); c.drawCircle(cx, cy, 4.5f * u, p); fill(); for (k in 0..2) { val a = Math.toRadians(k * 120.0 - 90.0); val px = cx + (4.5f * u) * Math.cos(a).toFloat(); val py = cy + (4.5f * u) * Math.sin(a).toFloat(); c.drawCircle(px, py, 1.4f * u, p) } }
            "tunnel" -> { line(); val pa = android.graphics.Path(); pa.moveTo(cx - 6 * u, cy + 7 * u); pa.lineTo(cx - 6 * u, cy - 1 * u); pa.cubicTo(cx - 6 * u, cy - 9 * u, cx + 6 * u, cy - 9 * u, cx + 6 * u, cy - 1 * u); pa.lineTo(cx + 6 * u, cy + 7 * u); c.drawPath(pa, p); fill(); c.drawRoundRect(android.graphics.RectF(cx - 2.5f * u, cy + 1.5f * u, cx + 2.5f * u, cy + 5.5f * u), u, u, p) }
            "junction" -> { line(); c.drawLine(cx, cy - 7 * u, cx, cy + 7 * u, p); c.drawLine(cx - 7 * u, cy, cx + 7 * u, cy, p); fill(); c.drawCircle(cx, cy, 1.6f * u, p) }
            "rocks" -> { fill(); c.drawCircle(cx - 2 * u, cy - 3 * u, 2.4f * u, p); c.drawCircle(cx + 3 * u, cy - 1 * u, 1.8f * u, p); val pa = android.graphics.Path(); pa.moveTo(cx - 7 * u, cy + 6 * u); pa.lineTo(cx - 1 * u, cy + 1 * u); pa.lineTo(cx + 7 * u, cy + 6 * u); pa.close(); c.drawPath(pa, p) }
            "hospital" -> { fill(); c.drawRect(cx - 1.8f * u, cy - 6 * u, cx + 1.8f * u, cy + 6 * u, p); c.drawRect(cx - 6 * u, cy - 1.8f * u, cx + 6 * u, cy + 1.8f * u, p) }
            "toll" -> { line(); c.drawRect(cx - 6 * u, cy - 1 * u, cx + 6 * u, cy + 6 * u, p); c.drawLine(cx - 7 * u, cy - 4 * u, cx + 4 * u, cy - 4 * u, p); fill(); c.drawCircle(cx + 5.5f * u, cy - 4 * u, 1 * u, p) }
            else -> { line(); for (k in 0..1) { val y = cy + (k * 4.5f - 1.5f) * u; val pa = android.graphics.Path(); pa.moveTo(cx - 7 * u, y)
                pa.cubicTo(cx - 4 * u, y - 3 * u, cx - 2 * u, y - 3 * u, cx, y); pa.cubicTo(cx + 2 * u, y + 3 * u, cx + 4 * u, y + 3 * u, cx + 7 * u, y); c.drawPath(pa, p) }
                fill(); c.drawCircle(cx, cy - 5.5f * u, 1.2f * u, p) }
        }
    }

    /** A road sign as a view. kind "warn" = the plain warning triangle with an exclamation mark. */
    class SignView(ctx: android.content.Context, val kind: String, val sizeDp: Int) : android.view.View(ctx) {
        override fun onMeasure(w: Int, h: Int) { val d = (sizeDp * resources.displayMetrics.density).toInt(); setMeasuredDimension(d, d) }
        override fun onDraw(c: android.graphics.Canvas) { drawSymbol(c, kind, width / 2f, height / 2f - height * 0.03f, width * 0.46f, Color.WHITE) }
    }

    /** A card tile: the road sign with its full name under it (wraps to two lines). */
    private fun signTile(a: MainActivity, kind: String, col: Int, signDp: Int): LinearLayout = LinearLayout(a).apply {
        val ui = a.ui
        orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL
        background = ui.pressable(ui.rounded(Ui.CARD, 16), ui.outlined(Ui.SEL, col, 16, 1))
        setPadding(ui.dp(4), ui.dp(8), ui.dp(4), ui.dp(6))
        addView(SignView(a, kind, signDp))
        addView(ui.tv(RoadAssist.labelFor(kind), 11.5f, Color.WHITE, true).apply { gravity = Gravity.CENTER; maxLines = 2; setLineSpacing(0f, 0.95f) }, ui.lp(4))
    }

    /** Home-style tile for the "Report hazard" entry: shows a real warning sign instead of a generic icon. */
    fun entryTile(a: MainActivity, label: String, onClick: () -> Unit): LinearLayout = LinearLayout(a).apply {
        val ui = a.ui
        orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER
        background = ui.pressable(ui.rounded(Ui.CARD, 20), ui.outlined(Ui.SEL, Ui.WARN, 20, 1))
        setPadding(ui.dp(6), ui.dp(12), ui.dp(6), ui.dp(12)); minimumHeight = ui.dp(104)
        addView(SignView(a, "warn", 46))
        addView(ui.tv(label, 12.5f, Color.WHITE).apply { gravity = Gravity.CENTER; maxLines = 2 }, ui.lp(6))
        setOnClickListener { onClick() }; ui.pressAnim(this)
    }

    /** Wide button with the warning sign, for pages. */
    fun entryRow(a: MainActivity, label: String, sub: String, onClick: () -> Unit): LinearLayout = LinearLayout(a).apply {
        val ui = a.ui
        orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
        background = ui.pressable(ui.rounded(Ui.CARD, 16), ui.outlined(Ui.SEL, Ui.WARN, 16, 1))
        setPadding(ui.dp(12), ui.dp(8), ui.dp(12), ui.dp(8))
        addView(SignView(a, "warn", 44))
        addView(LinearLayout(a).apply { orientation = LinearLayout.VERTICAL
            addView(ui.tv(label, 15f, Color.WHITE, true)); addView(ui.tv(sub, 11.5f, Ui.DIM)) },
            LinearLayout.LayoutParams(0, Ui.WRAP, 1f).apply { leftMargin = ui.dp(12) })
        setOnClickListener { onClick() }; ui.pressAnim(this)
    }

    /** Compact symbol picker (scrolls, fits landscape): one tap reports and closes. */
    fun show(a: MainActivity) {
        val ui = a.ui
        val dm = a.resources.displayMetrics
        val availDp = (dm.widthPixels / dm.density) - 70f
        val tile = if (dm.heightPixels < dm.widthPixels) 84 else 96          // big, easy-to-read signs
        val cols = (availDp / (tile + 8)).toInt().coerceIn(3, 5)
        val grid = GridLayout(a).apply { columnCount = cols; setPadding(ui.dp(6), ui.dp(4), ui.dp(6), ui.dp(4)) }
        var dlg: AlertDialog? = null
        for (k in kinds) {
            val t = signTile(a, k, colors[k] ?: Ui.ACC, tile - 34).apply { setOnClickListener { ui.toast(save(k)); dlg?.dismiss() } }
            grid.addView(t, GridLayout.LayoutParams().apply { width = ui.dp(tile); height = ui.dp(tile + 14); setMargins(ui.dp(3), ui.dp(3), ui.dp(3), ui.dp(3)) })
        }
        val sv = android.widget.ScrollView(a).apply { addView(grid) }
        val box = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL
            addView(sv, LinearLayout.LayoutParams(Ui.MATCH, 0, 1f))
            addView(ui.tv("Saved at your position and warned next time. Report only when safe.", 11f, Ui.DIM).apply { setPadding(ui.dp(16), ui.dp(4), ui.dp(16), ui.dp(2)) }) }
        dlg = AlertDialog.Builder(a, android.R.style.Theme_Material_Dialog_Alert).setTitle("Report hazard here").setView(box)
            .setNeutralButton("Remove mine nearby") { _, _ -> ui.toast("Removed ${RoadAssist.removeMyHazardsHere()} hazard(s) within 80 m") }
            .setNegativeButton("Close", null).create()
        dlg.show()
        val maxH = (dm.heightPixels * 0.78f).toInt()
        dlg.window?.setLayout(Math.min(dm.widthPixels - ui.dp(24), ui.dp(cols * (tile + 6) + 40)), maxH)
    }
}
