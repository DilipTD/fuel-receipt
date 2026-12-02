package com.dilip.carobd

import android.content.Intent
import android.os.Handler
import android.os.Looper
import androidx.car.app.CarAppService
import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.Session
import androidx.car.app.model.Action
import androidx.car.app.model.CarColor
import androidx.car.app.model.ItemList
import androidx.car.app.model.ListTemplate
import androidx.car.app.model.Pane
import androidx.car.app.model.PaneTemplate
import androidx.car.app.model.Row
import androidx.car.app.model.Template
import androidx.car.app.validation.HostValidator
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner

/** Android Auto (the Android counterpart of CarPlay): live readings on the car display. The phone app keeps the OBD link. */
class DiagCarService : CarAppService() {
    override fun createHostValidator(): HostValidator = HostValidator.ALLOW_ALL_HOSTS_VALIDATOR
    override fun onCreateSession(): Session = object : Session() {
        override fun onCreateScreen(intent: Intent): Screen = CarMenuScreen(carContext)
    }
}

class LiveCarScreen(ctx: CarContext) : Screen(ctx) {
    private val handler = Handler(Looper.getMainLooper())
    private val tick = object : Runnable {
        override fun run() { invalidate(); handler.postDelayed(this, 1500) }
    }

    init {
        ObdManager.init(ctx.applicationContext)
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) { handler.post(tick) }
            override fun onStop(owner: LifecycleOwner) { handler.removeCallbacks(tick) }
        })
    }

    private fun row(t: String, v: String) = Row.Builder().setTitle(t).addText(v).build()

    override fun onGetTemplate(): Template {
        val m = ObdManager
        val v = m.values
        val pane = Pane.Builder()
        if (m.state != ObdManager.State.CONNECTED) {
            pane.addRow(row("Not connected", "Open ${AppInfo.NAME} on the phone and connect to the adapter."))
        } else {
            val spd = v[0x0D]; val rpm = v[0x0C]
            pane.addRow(row("Speed  ·  Engine", "${spd?.let { "%.0f %s".format(Units.spd(it), Units.spdLabel) } ?: "--"}   ·   ${rpm?.let { "%.0f rpm".format(it) } ?: "--"}"))
            pane.addRow(row("Coolant  ·  Intake air",
                "${v[0x05]?.let { "%.0f%s".format(Units.temp(it), Units.tempLabel) } ?: "--"}   ·   ${v[0x0F]?.let { "%.0f%s".format(Units.temp(it), Units.tempLabel) } ?: "--"}"))
            val fuel = v[0x2F]
            pane.addRow(row("12 V battery  ·  Fuel level",
                "${(m.batteryV ?: v[0x42])?.let { "%.1f V".format(it) } ?: "--"}   ·   ${fuel?.let { "%.0f %%".format(it) } ?: "--"}"))
            val t = m.engine.current
            pane.addRow(row("Economy  ·  Range",
                "${Units.econ(m.engine.instantKmpl ?: t?.kmpl ?: 0.0).takeIf { (m.engine.instantKmpl ?: t?.kmpl) != null } ?: "--"}   ·   ${m.rangeKm()?.let { "%.0f %s".format(Units.km(it), Units.distLabel) } ?: "--"}"))
        }
        return PaneTemplate.Builder(pane.build())
            .setTitle("Live data")
            .setHeaderAction(Action.BACK)
            .build()
    }
}

/** Shared base: refreshes every 1.5 s while visible, builds a pane from rows. */
abstract class CarPane(ctx: CarContext, private val title: String) : Screen(ctx) {
    private val handler = Handler(Looper.getMainLooper())
    private val tick = object : Runnable { override fun run() { invalidate(); handler.postDelayed(this, 1500) } }
    init {
        ObdManager.init(ctx.applicationContext)
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) { handler.post(tick) }
            override fun onStop(owner: LifecycleOwner) { handler.removeCallbacks(tick) }
        })
    }
    protected fun row(t: String, v: String) = Row.Builder().setTitle(t).addText(v).build()
    protected abstract fun rows(): List<Row>
    override fun onGetTemplate(): Template {
        val pane = Pane.Builder()
        val list = try { rows() } catch (_: Exception) { listOf(row("No data", "Try again in a moment")) }
        for (r in list.take(4)) pane.addRow(r)
        return PaneTemplate.Builder(pane.build()).setTitle(title).setHeaderAction(Action.BACK).build()
    }
}

/** Speed limit, road name, next limit and hazard ahead. */
class SpeedCarScreen(ctx: CarContext) : CarPane(ctx, "Speed limit") {
    override fun rows(): List<Row> {
        val ra = RoadAssist
        val info = ra.info
        val spd = if (ObdManager.state == ObdManager.State.CONNECTED) ObdManager.values[0x0D] else null
        val spdKmh = spd ?: ra.speedKmh
        val lim = info?.limit
        val over = lim != null && spdKmh > lim + 2
        val out = ArrayList<Row>()
        out.add(row("Speed  ·  Limit", "%.0f %s   ·   %s".format(Units.spd(spdKmh), Units.spdLabel,
            lim?.let { "%.0f %s%s".format(Units.spd(it.toDouble()), Units.spdLabel, if (info?.estimated == true) " (est.)" else "") } ?: "--")))
        out.add(row("Status", when { lim == null -> ra.status; over -> "Over the limit by %.0f %s".format(Units.spd(spdKmh - lim), Units.spdLabel); else -> "Within the limit" }))
        out.add(row("Road", info?.let { listOf(it.road, it.ref).filter { x -> x.isNotBlank() }.joinToString(" · ").ifBlank { it.highway } } ?: "--"))
        val nx = ra.next; val cv = ra.curve
        out.add(row("Ahead", when {
            cv != null -> "${cv.first.label.ifBlank { cv.first.kind }} in ${cv.second} m"
            nx != null -> "Limit ${"%.0f".format(Units.spd(nx.limit.toDouble()))} ${Units.spdLabel} in ${nx.dist} m"
            else -> "Nothing reported" }))
        return out
    }
}

/** Current trip (or the last one) plus odometer. */
class TripCarScreen(ctx: CarContext) : CarPane(ctx, "Trip") {
    override fun rows(): List<Row> {
        val live = ObdManager.engine.current
        val t = live ?: Db.trips(ObdManager.vehicle.id, 0, 1).firstOrNull()
        val v = Db.activeVehicle()
        if (t == null) return listOf(row("No trips yet", "Connect to the adapter and drive."), row("Odometer", Units.dStr(v.odoKm)))
        val mins = (t.durationS / 60).toInt()
        return listOf(
            row(if (live != null) "Current trip" else "Last trip", "${Units.dStr(t.distanceKm, 1)}   ·   ${mins / 60} h ${mins % 60} min"),
            row("Average  ·  Max speed", "%.0f   ·   %.0f %s".format(Units.spd(t.avgSpeed), Units.spd(t.maxSpeed), Units.spdLabel)),
            row("Economy  ·  Score", "${t.kmpl?.let { Units.econ(it) } ?: "--"}   ·   ${t.score}/100   ·   ${t.events} events"),
            row("Odometer", Units.dStr(v.odoKm)))
    }
}

/** Fuel log summary. */
class FuelCarScreen(ctx: CarContext) : CarPane(ctx, "Fuel") {
    override fun rows(): List<Row> {
        val v = Db.activeVehicle()
        val logs = Db.fuelLogs(v.id)
        val cur = Prefs.currency
        val out = ArrayList<Row>()
        val last = logs.firstOrNull()
        out.add(row("Last fill-up", last?.let { "%.1f %s   ·   %s%.0f   ·   %s".format(Units.vol(it.qty), Units.volLabel(), cur, it.cost,
            java.text.SimpleDateFormat("d MMM", java.util.Locale.getDefault()).format(java.util.Date(it.t))) } ?: "No fill-ups yet"))
        val full = logs.filter { it.full && it.odo > 0 }.sortedBy { it.odo }
        if (full.size >= 2) {
            val km = full.last().odo - full.first().odo
            val q = full.drop(1).sumOf { it.qty }
            if (km > 0 && q > 0) out.add(row("Average economy", Units.econ(km / q)))
        }
        val monthAgo = System.currentTimeMillis() - 30L * 86400000
        out.add(row("Last 30 days", "$cur%.0f   ·   ${logs.count { it.t >= monthAgo }} fill-ups".format(logs.filter { it.t >= monthAgo }.sumOf { it.cost })))
        out.add(row("Range  ·  Fuel level", "${ObdManager.rangeKm()?.let { "%.0f %s".format(Units.km(it), Units.distLabel) } ?: "--"}   ·   ${ObdManager.values[0x2F]?.let { "%.0f %%".format(it) } ?: "--"}"))
        return out
    }
}

/** Service items and document expiry. */
class ServiceCarScreen(ctx: CarContext) : CarPane(ctx, "Service and documents") {
    override fun rows(): List<Row> {
        val v = Db.activeVehicle()
        val out = ArrayList<Row>()
        for (d in Maint.dueList(v).take(3)) out.add(row(d.item.name, d.text))
        if (out.isEmpty()) out.add(row("Service", "No service items set up"))
        val doc = Db.docs(v.id).filter { it.expiry > 0 }.sortedBy { it.expiry }.firstOrNull()
        val n = doc?.let { Docs.days(it) }
        out.add(row(doc?.title?.ifBlank { doc.type } ?: "Documents",
            if (doc == null || n == null) "No expiry dates saved" else if (n < 0) "expired ${-n} days ago" else if (n == 0L) "expires today" else "$n days left"))
        return out.take(4)
    }
}

/** Main menu on the car display: every phone feature that fits the car templates. */
class CarMenuScreen(ctx: CarContext) : Screen(ctx) {
    private fun item(t: String, sub: String, next: (CarContext) -> Screen) =
        Row.Builder().setTitle(t).addText(sub).setBrowsable(true)
            .setOnClickListener { screenManager.push(next(carContext)) }.build()

    override fun onGetTemplate(): Template {
        val l = ItemList.Builder()
            .addItem(item("Live data", "Speed, engine, temperatures, battery") { LiveCarScreen(it) })
            .addItem(item("Speed limit", "Limit, road, next limit, hazard ahead") { SpeedCarScreen(it) })
            .addItem(item("Trip", "Current or last trip, score, odometer") { TripCarScreen(it) })
            .addItem(item("Fuel", "Last fill-up, economy, range") { FuelCarScreen(it) })
            .addItem(item("Service and documents", "Due items and expiry dates") { ServiceCarScreen(it) })
            .build()
        return ListTemplate.Builder().setSingleList(l).setTitle(AppInfo.NAME).setHeaderAction(Action.APP_ICON).build()
    }
}
