package com.dilip.carobd

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.widget.RemoteViews
import java.util.Calendar

/**
 * Seven extra home-screen widgets. Each one is drawn as a picture (like the car card) from the data the app
 * already holds, so they work without any new permission and refresh whenever the car state changes.
 */
object Widgets {
    val providers: List<Class<out AppWidgetProvider>> = listOf(
        SpeedWidget::class.java, FuelWidget::class.java, BatteryWidget::class.java, LastTripWidget::class.java,
        ServiceWidget::class.java, DocsWidget::class.java, MonthWidget::class.java
    )
    private var last = 0L

    /** Refresh every placed widget of the seven kinds (throttled; pass force=true after a state change). */
    fun updateAll(ctx: Context, force: Boolean = false) {
        val now = System.currentTimeMillis()
        if (!force && now - last < 15_000) return
        last = now
        try {
            val app = ctx.applicationContext
            val mgr = AppWidgetManager.getInstance(app)
            for (cls in providers) {
                val ids = mgr.getAppWidgetIds(ComponentName(app, cls))
                if (ids.isEmpty()) continue
                val p = cls.getDeclaredConstructor().newInstance() as CardWidget
                p.push(app, mgr, ids)
            }
        } catch (_: Exception) {
        }
    }
}

/** Shared drawing kit and update plumbing for the card widgets. */
abstract class CardWidget : AppWidgetProvider() {
    abstract val wDp: Int
    abstract val hDp: Int
    abstract val reqCode: Int
    abstract val label: String
    abstract fun draw(k: Kit)

    override fun onUpdate(ctx: Context, mgr: AppWidgetManager, ids: IntArray) {
        Prefs.init(ctx)
        try { Db.init(ctx) } catch (_: Exception) {}
        push(ctx, mgr, ids)
    }

    override fun onEnabled(ctx: Context) {
        Prefs.init(ctx)
        try { Db.init(ctx) } catch (_: Exception) {}
        Widgets.updateAll(ctx, true)
    }

    /** Draws the widget picture; public so the simulation can check what a placed widget would show. */
    fun render(ctx: Context): Bitmap {
        val d = ctx.resources.displayMetrics.density
        val w = (wDp * d).toInt()
        val h = (hDp * d).toInt()
        val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val k = Kit(ctx, Canvas(bmp), w.toFloat(), h.toFloat(), d)
        try {
            k.panel()
            draw(k)
        } catch (_: Exception) {
            k.text("Open the app", wDp / 2f, hDp / 2f, 14f, Ui.DIM, center = true)
        }
        return bmp
    }

    fun push(ctx: Context, mgr: AppWidgetManager, ids: IntArray) {
        val bmp = render(ctx)
        val res = ctx.resources
        val layout = res.getIdentifier("widget_car", "layout", ctx.packageName)
        val img = res.getIdentifier("w_img", "id", ctx.packageName)
        val root = res.getIdentifier("w_root", "id", ctx.packageName)
        val rv = RemoteViews(ctx.packageName, layout)
        rv.setImageViewBitmap(img, bmp)
        rv.setContentDescription(img, label)
        val open = PendingIntent.getActivity(ctx, reqCode, Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        rv.setOnClickPendingIntent(root, open)
        for (id in ids) mgr.updateAppWidget(id, rv)
    }

    /** Small canvas helper: everything is sized in dp. */
    class Kit(val ctx: Context, val c: Canvas, val w: Float, val h: Float, val d: Float) {
        private val p = Paint(Paint.ANTI_ALIAS_FLAG)
        private val r = RectF()

        fun panel() {
            p.shader = LinearGradient(0f, 0f, 0f, h, Color.parseColor("#1A2432"), Color.parseColor("#0C1119"), Shader.TileMode.CLAMP)
            p.style = Paint.Style.FILL
            r.set(0f, 0f, w, h)
            c.drawRoundRect(r, 18 * d, 18 * d, p)
            p.shader = null
            p.style = Paint.Style.STROKE; p.strokeWidth = 1 * d; p.color = Color.parseColor("#26324A")
            r.set(0.5f * d, 0.5f * d, w - 0.5f * d, h - 0.5f * d)
            c.drawRoundRect(r, 18 * d, 18 * d, p)
        }

        fun text(s: String, x: Float, y: Float, sp: Float, color: Int, bold: Boolean = false, center: Boolean = false, right: Boolean = false, maxW: Float = 0f) {
            p.style = Paint.Style.FILL; p.shader = null; p.color = color
            p.textSize = sp * d
            p.typeface = if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
            p.textAlign = if (center) Paint.Align.CENTER else if (right) Paint.Align.RIGHT else Paint.Align.LEFT
            var t = s
            if (maxW > 0f) {
                val lim = maxW * d
                while (t.length > 1 && p.measureText(t) > lim) t = t.dropLast(1)
                if (t.length < s.length) t = t.dropLast(1) + "…"
            }
            c.drawText(t, x * d, y * d, p)
        }

        fun icon(ic: Ic, x: Float, y: Float, size: Float, color: Int) {
            val dr = IconDrawable(ic, color, (size * d).toInt())
            dr.setBounds((x * d).toInt(), (y * d).toInt(), ((x + size) * d).toInt(), ((y + size) * d).toInt())
            dr.draw(c)
        }

        fun title(ic: Ic, s: String, color: Int = Ui.ACC) {
            icon(ic, 12f, 10f, 16f, color)
            text(s, 34f, 23f, 13f, Ui.DIM, true)
        }

        fun bar(x: Float, y: Float, wd: Float, ht: Float, frac: Double, color: Int) {
            p.style = Paint.Style.FILL; p.shader = null
            p.color = Color.parseColor("#26324A")
            r.set(x * d, y * d, (x + wd) * d, (y + ht) * d)
            c.drawRoundRect(r, ht * d / 2, ht * d / 2, p)
            p.color = color
            r.set(x * d, y * d, (x + wd * frac.coerceIn(0.0, 1.0).toFloat()) * d, (y + ht) * d)
            if (r.width() > 0) c.drawRoundRect(r, ht * d / 2, ht * d / 2, p)
        }

        /** Ring gauge: [frac] 0..1 sweeps 270 degrees from the lower left. */
        fun ring(cx: Float, cy: Float, rad: Float, thick: Float, frac: Double, color: Int) {
            p.style = Paint.Style.STROKE; p.shader = null; p.strokeCap = Paint.Cap.ROUND; p.strokeWidth = thick * d
            r.set((cx - rad) * d, (cy - rad) * d, (cx + rad) * d, (cy + rad) * d)
            p.color = Color.parseColor("#26324A")
            c.drawArc(r, 135f, 270f, false, p)
            val sweep = (270.0 * frac.coerceIn(0.0, 1.0)).toFloat()
            if (sweep > 0.5f) { p.color = color; c.drawArc(r, 135f, sweep, false, p) }
            p.strokeCap = Paint.Cap.BUTT
        }

        fun dot(x: Float, y: Float, rad: Float, color: Int) {
            p.style = Paint.Style.FILL; p.shader = null; p.color = color
            c.drawCircle(x * d, y * d, rad * d, p)
        }
    }

    companion object {
        val TXT = Color.parseColor("#E8ECF8")
        fun live(): Boolean = ObdManager.state == ObdManager.State.CONNECTED
        fun veh(): Vehicle = try { Db.activeVehicle() } catch (_: Exception) { ObdManager.vehicle }
    }
}

/* 1 ─ live speed and RPM */
class SpeedWidget : CardWidget() {
    override val wDp = 150; override val hDp = 150; override val reqCode = 81; override val label = "Speed"
    override fun draw(k: Kit) {
        val m = ObdManager
        val v = m.values[0x0D]
        val on = live() && v != null
        k.title(Ic.GAUGE, "Speed")
        k.ring(75f, 82f, 46f, 9f, if (on) (v!! / 200.0) else 0.0, if (!on) Ui.DIM else if (v!! > 100) Ui.WARN else Ui.ACC)
        k.text(if (on) "%.0f".format(Units.spd(v!!)) else "–", 75f, 90f, 32f, TXT, true, center = true)
        k.text(Units.spdLabel, 75f, 106f, 11f, Ui.DIM, center = true)
        val rpm = m.values[0x0C]
        k.text(if (live() && rpm != null) "%.0f rpm".format(rpm) else if (live()) "Ignition off" else "Not connected", 75f, 142f, 11f, Ui.DIM, center = true)
    }
}

/* 2 ─ fuel level and range */
class FuelWidget : CardWidget() {
    override val wDp = 150; override val hDp = 150; override val reqCode = 82; override val label = "Fuel and range"
    override fun draw(k: Kit) {
        val m = ObdManager
        val v = veh()
        val lvl = if (live()) m.values[0x2F] else null
        k.title(if (v.isEv) Ic.BATTERY else Ic.FUEL, if (v.isEv) "Charge" else "Fuel", Ui.WARN)
        k.ring(75f, 82f, 46f, 9f, (lvl ?: 0.0) / 100.0, when { lvl == null -> Ui.DIM; lvl < 15 -> Ui.BAD; lvl < 30 -> Ui.WARN; else -> Ui.GOOD })
        k.text(if (lvl != null) "%.0f%%".format(lvl) else "–", 75f, 90f, 28f, TXT, true, center = true)
        val rg = if (live()) m.rangeKm() else null
        k.text(if (rg != null) "~" + Units.dStr(rg) + " range" else if (lvl != null) "Range: drive a bit" else "Not connected", 75f, 142f, 11f, Ui.DIM, center = true)
    }
}

/* 3 ─ battery voltage and coolant */
class BatteryWidget : CardWidget() {
    override val wDp = 150; override val hDp = 150; override val reqCode = 83; override val label = "Battery and coolant"
    override fun draw(k: Kit) {
        val m = ObdManager
        val b = if (live()) m.batteryV else null
        k.title(Ic.BATTERY, "Battery", Ui.GOOD)
        val col = when { b == null -> Ui.DIM; b < 11.8 -> Ui.BAD; b < 12.3 -> Ui.WARN; b > 15.0 -> Ui.BAD; else -> Ui.GOOD }
        k.text(if (b != null) "%.1f V".format(b) else "–", 75f, 70f, 30f, TXT, true, center = true)
        k.text(when { b == null -> "Not connected"; b < 11.8 -> "Low – check battery"; b < 12.3 -> "Weak"; b > 15.0 -> "Charging too high"; b > 13.4 -> "Charging OK"; else -> "Resting OK" }, 75f, 88f, 11f, col, center = true)
        k.bar(18f, 98f, 114f, 7f, if (b != null) (b - 10.5) / 5.0 else 0.0, col)
        val t = if (live()) m.values[0x05] else null
        k.icon(Ic.THERM, 18f, 116f, 16f, Ui.ACC)
        k.text(if (t != null) "Coolant " + Units.tStr(t) else "Coolant –", 40f, 129f, 12f, if (t != null && t > 105) Ui.BAD else TXT)
    }
}

/* 4 ─ last trip */
class LastTripWidget : CardWidget() {
    override val wDp = 300; override val hDp = 150; override val reqCode = 84; override val label = "Last trip"
    override fun draw(k: Kit) {
        val v = veh()
        k.title(Ic.ROUTE, "Last trip")
        val t = Db.trips(v.id, 0, 3).firstOrNull { it.distanceKm > 0.1 }
        if (t == null) { k.text("No trips recorded yet", 150f, 85f, 14f, Ui.DIM, center = true); return }
        val cal = java.text.SimpleDateFormat("d MMM, HH:mm", java.util.Locale.getDefault()).format(java.util.Date(t.start))
        k.text(cal, 288f, 23f, 12f, Ui.DIM, right = true)
        k.text(Units.dStr(t.distanceKm, 1), 16f, 68f, 30f, TXT, true)
        val mins = (t.durationS / 60).toInt()
        k.text(if (mins >= 60) "${mins / 60} h ${mins % 60} min" else "$mins min", 16f, 88f, 13f, Ui.DIM)
        val sc = t.score
        val sc1 = if (sc >= 80) Ui.GOOD else if (sc >= 60) Ui.WARN else Ui.BAD
        k.ring(240f, 78f, 30f, 7f, sc / 100.0, sc1)
        k.text("$sc", 240f, 85f, 20f, TXT, true, center = true)
        k.text("score", 240f, 126f, 10f, Ui.DIM, center = true)
        val e = t.kmpl?.let { Units.econ(it, v.spec.unit) } ?: "–"
        k.icon(Ic.FUEL, 16f, 108f, 16f, Ui.WARN)
        k.text(e, 38f, 121f, 13f, TXT)
        k.text("max " + Units.sStr(t.maxSpeed), 16f, 142f, 11f, Ui.DIM)
        if (t.events > 0) k.text("${t.events} events", 130f, 142f, 11f, Ui.WARN)
    }
}

/* 5 ─ services due */
class ServiceWidget : CardWidget() {
    override val wDp = 300; override val hDp = 150; override val reqCode = 85; override val label = "Service due"
    override fun draw(k: Kit) {
        val v = veh()
        k.title(Ic.WRENCH, "Service", Ui.WARN)
        k.text(Units.dStr(v.odoKm), 288f, 23f, 12f, Ui.DIM, right = true)
        val list = try { Maint.dueList(v).take(3) } catch (_: Exception) { emptyList() }
        if (list.isEmpty()) { k.text("No service items set up", 150f, 85f, 14f, Ui.DIM, center = true); return }
        var y = 52f
        for (dd in list) {
            val col = if (dd.overdue) Ui.BAD else if (dd.soon) Ui.WARN else Ui.GOOD
            k.dot(20f, y - 4f, 5f, col)
            k.text(dd.item.name, 32f, y, 13f, TXT, true, maxW = 130f)
            k.text(dd.text, 288f, y, 11f, col, right = true, maxW = 125f)
            y += 32f
        }
    }
}

/* 6 ─ document expiry */
class DocsWidget : CardWidget() {
    override val wDp = 300; override val hDp = 150; override val reqCode = 86; override val label = "Documents"
    override fun draw(k: Kit) {
        val v = veh()
        k.title(Ic.DOC, "Documents", Ui.ACC)
        val list = Db.docs(v.id).filter { it.expiry > 0 }.sortedBy { it.expiry }.take(3)
        if (list.isEmpty()) { k.text("No expiry dates saved", 150f, 85f, 14f, Ui.DIM, center = true); return }
        var y = 52f
        for (dc in list) {
            val n = Docs.days(dc) ?: continue
            val col = if (n < 0) Ui.BAD else if (n < 30) Ui.WARN else Ui.GOOD
            k.dot(20f, y - 4f, 5f, col)
            k.text(dc.title.ifBlank { dc.type }, 32f, y, 13f, TXT, true, maxW = 150f)
            k.text(if (n < 0) "expired ${-n} d ago" else if (n == 0L) "expires today" else "$n days left", 288f, y, 11f, col, right = true, maxW = 105f)
            y += 32f
        }
    }
}

/* 7 ─ this month at a glance */
class MonthWidget : CardWidget() {
    override val wDp = 300; override val hDp = 150; override val reqCode = 87; override val label = "This month"
    override fun draw(k: Kit) {
        val v = veh()
        k.title(Ic.CALENDAR, "This month", Ui.ACC)
        val cal = Calendar.getInstance().apply { set(Calendar.DAY_OF_MONTH, 1); set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0) }
        val trips = Db.trips(v.id, cal.timeInMillis, 2000)
        k.text(java.text.SimpleDateFormat("MMMM", java.util.Locale.getDefault()).format(cal.time), 288f, 23f, 12f, Ui.DIM, right = true)
        if (trips.isEmpty()) { k.text("No trips this month", 150f, 85f, 14f, Ui.DIM, center = true); return }
        val km = trips.sumOf { it.distanceKm }
        val fuel = trips.sumOf { it.fuel }
        val cost = trips.sumOf { it.cost }
        val avg = if (fuel > 0.1) km / fuel else null
        val sc = (trips.sumOf { it.score.toDouble() } / trips.size).toInt()
        k.text(Units.dStr(km), 16f, 68f, 30f, TXT, true)
        k.text("${trips.size} trips · score $sc", 16f, 88f, 13f, Ui.DIM)
        k.icon(Ic.FUEL, 16f, 104f, 16f, Ui.WARN)
        k.text(avg?.let { Units.econ(it, v.spec.unit) } ?: "–", 38f, 117f, 13f, TXT)
        k.text("%.1f %s".format(Units.vol(fuel, v.spec.unit), Units.volLabel(v.spec.unit)), 16f, 142f, 11f, Ui.DIM)
        if (cost > 0) k.text("${Prefs.currency} %.0f".format(cost), 288f, 70f, 22f, TXT, true, right = true)
        if (cost > 0) k.text("fuel cost", 288f, 88f, 11f, Ui.DIM, right = true)
    }
}
