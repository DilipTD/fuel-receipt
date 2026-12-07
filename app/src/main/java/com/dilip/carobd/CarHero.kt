package com.dilip.carobd

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.DashPathEffect
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.os.SystemClock
import android.view.View
import kotlin.math.cos
import kotlin.math.sin

/**
 * Home vehicle card with a live link status (no car illustration):
 *  state 0 = offline, 1 = connecting, 2 = connected (road lines move with speed), 3 = ignition off.
 */
class CarHeroView(ctx: Context, private val compact: Boolean = false) : View(ctx) {
    var state = 0
        set(v) { if (field != v) { field = v; postInvalidateOnAnimation() } }
    var title = ""
    var subtitle = ""
    var speed = 0.0
    var linkIc = Ic.BLUETOOTH
    var chips: List<Pair<Ic, String>> = emptyList()

    private val d = ctx.resources.displayMetrics.density
    private val bg = Paint(Paint.ANTI_ALIAS_FLAG)
    private val line = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val txt = Paint(Paint.ANTI_ALIAS_FLAG)
    private val path = Path()
    private val rect = RectF()
    private val badgeIcon = HashMap<Ic, IconDrawable>()

    override fun onMeasure(w: Int, h: Int) {
        setMeasuredDimension(MeasureSpec.getSize(w), (150 * d).toInt())
    }

    private fun accent() = when (state) {
        2 -> Color.parseColor("#00E5FF")
        1 -> Color.parseColor("#FFB300")
        3 -> Color.parseColor("#26C6B0")
        else -> Color.parseColor("#8E9BAA")
    }

    override fun onDraw(c: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        val now = SystemClock.uptimeMillis()
        val t = now / 1000.0
        val acc = accent()

        // background card
        rect.set(0f, 0f, w, h)
        bg.shader = LinearGradient(0f, 0f, w, h, Color.parseColor("#17324F"), Color.parseColor("#0A1016"), Shader.TileMode.CLAMP)
        c.drawRoundRect(rect, 18 * d, 18 * d, bg)
        c.save()
        path.reset(); path.addRoundRect(rect, 18 * d, 18 * d, Path.Direction.CW); c.clipPath(path)

        // soft glow
        fill.shader = RadialGradient(w * 0.62f, h * 0.62f, w * 0.5f,
            Color.argb(if (state == 0) 30 else 85, Color.red(acc), Color.green(acc), Color.blue(acc)), Color.TRANSPARENT, Shader.TileMode.CLAMP)
        c.drawRect(0f, 0f, w, h, fill)
        fill.shader = null

        // road
        val roadTop = h * 0.80f
        fill.color = Color.parseColor("#0C1116")
        c.drawRect(0f, roadTop, w, h, fill)
        line.color = Color.parseColor("#33414F"); line.strokeWidth = 2 * d; line.pathEffect = null
        c.drawLine(0f, roadTop, w, roadTop, line)
        line.color = Color.parseColor("#55657A"); line.strokeWidth = 2.5f * d
        val dash = 26 * d
        line.pathEffect = DashPathEffect(floatArrayOf(dash, dash), 0f)
        val off = if (state == 2) ((t * (30 + speed * 2.2)) * d % (2 * dash)).toFloat() else 0f
        c.save(); c.translate(-off, 0f)
        c.drawLine(0f, roadTop + (h - roadTop) * 0.55f, w + 2 * dash, roadTop + (h - roadTop) * 0.55f, line)
        c.restore()
        line.pathEffect = null

        // texts
        val pad = 16 * d
        txt.typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        txt.color = Color.WHITE
        txt.textSize = (if (compact) 17 else 21) * d
        val maxW = w * (if (compact) 0.5f else 0.52f)
        c.drawText(ellipsize(title, maxW), pad, pad + 18 * d, txt)
        txt.typeface = Typeface.DEFAULT
        txt.color = acc
        txt.textSize = 12.5f * d
        var y = pad + 38 * d
        for (ln in wrap(subtitle, maxW).take(if (compact) 2 else 3)) {
            c.drawText(ln, pad, y, txt); y += 16 * d
        }
        // chips
        var cxp = pad
        val cyp = h * 0.80f - 26 * d
        txt.textSize = 11f * d
        for ((ic, s) in chips) {
            if (compact) break
            val tw = txt.measureText(s)
            val bw = tw + 38 * d
            if (cxp + bw > w * 0.60f) break
            fill.color = Color.argb(60, 255, 255, 255)
            rect.set(cxp, cyp, cxp + bw, cyp + 26 * d)
            c.drawRoundRect(rect, 13 * d, 13 * d, fill)
            val dr = badgeIcon.getOrPut(ic) { IconDrawable(ic, Color.WHITE, (15 * d).toInt()) }
            val ix = (cxp + 8 * d).toInt(); val iy = (cyp + 5.5f * d).toInt()
            dr.setBounds(ix, iy, ix + (15 * d).toInt(), iy + (15 * d).toInt()); dr.draw(c)
            txt.color = Color.WHITE
            c.drawText(s, cxp + 27 * d, cyp + 17.5f * d, txt)
            cxp += bw + 6 * d
        }
        // link badge (top right)
        val br = 19 * d
        val bx = w - pad - br
        val by = pad + br
        fill.color = Color.argb(70, Color.red(acc), Color.green(acc), Color.blue(acc))
        c.drawCircle(bx, by, br + (if (state == 1) (((t * 2) % 1.0).toFloat() * 6 * d) else 0f), fill)
        fill.color = Color.parseColor("#0E161E"); c.drawCircle(bx, by, br, fill)
        line.color = acc; line.strokeWidth = 2 * d; c.drawCircle(bx, by, br, line)
        val dr = badgeIcon.getOrPut(linkIc) { IconDrawable(linkIc, acc, (22 * d).toInt()) }
        dr.color = acc
        val ix = (bx - 11 * d).toInt(); val iy = (by - 11 * d).toInt()
        dr.setBounds(ix, iy, ix + (22 * d).toInt(), iy + (22 * d).toInt()); dr.draw(c)
        c.restore()

        if (state == 1 || state == 2) postInvalidateOnAnimation()
    }

    private fun ellipsize(s: String, maxW: Float): String {
        if (txt.measureText(s) <= maxW) return s
        var e = s
        while (e.length > 3 && txt.measureText("$e…") > maxW) e = e.dropLast(1)
        return "$e…"
    }

    private fun wrap(s: String, maxW: Float): List<String> {
        val out = ArrayList<String>()
        var cur = ""
        for (word in s.split(" ", "\n")) {
            val test = if (cur.isEmpty()) word else "$cur $word"
            if (txt.measureText(test) > maxW && cur.isNotEmpty()) { out.add(cur); cur = word } else cur = test
        }
        if (cur.isNotEmpty()) out.add(cur)
        return out
    }
}
