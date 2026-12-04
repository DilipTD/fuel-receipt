package com.dilip.carobd

import android.app.AlertDialog
import android.content.DialogInterface
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.EditText
import android.widget.Spinner
import android.widget.TextView
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config
import org.robolectric.annotation.LooperMode
import org.robolectric.shadows.ShadowDialog
import java.io.File
import java.time.Duration

/** Collects findings for every simulation run into app/build/sim-report.md (one file, appended per test). */
object Report {
    val lines = ArrayList<String>()
    var problems = 0
    @Synchronized fun ok(s: String) { lines += "- ✅ $s" }
    @Synchronized fun info(s: String) { lines += "- ℹ️ $s" }
    @Synchronized fun bad(s: String, e: Throwable? = null) {
        problems++
        lines += "- ❌ $s" + (e?.let { "\n\n```\n" + stack(it) + "\n```\n" } ?: "")
    }
    @Synchronized fun head(s: String) { lines += "\n## $s\n" }
    fun stack(e: Throwable): String {
        var c: Throwable? = e; val sb = StringBuilder()
        var depth = 0
        while (c != null && depth < 3) {
            sb.append(c.javaClass.name).append(": ").append(c.message).append('\n')
            c.stackTrace.filter { it.className.startsWith("com.dilip") }.take(8).forEach { sb.append("    at ").append(it).append('\n') }
            c = c.cause; depth++
        }
        return sb.toString()
    }
    @Synchronized fun flush(name: String) {
        val f = File("build/sim-report.md")
        f.parentFile?.mkdirs()
        f.appendText("\n# $name\n" + lines.joinToString("\n") + "\n\nProblems in this run: $problems\n")
        lines.clear(); problems = 0
    }
}

abstract class SimBase {
    lateinit var ctl: ActivityController<MainActivity>
    val act: MainActivity get() = ctl.get()
    val workerErrors = ArrayList<Throwable>()

    fun idle(ms: Long = 50) {
        try { shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(ms)) }
        catch (e: Throwable) { Report.bad("Main-thread exception while idling", e) }
    }

    fun prep() {
        val app = RuntimeEnvironment.getApplication()
        Prefs.init(app)
        Prefs.consentVersion = LegalText.VERSION
        Prefs.autoConnect = false
        PdfBuilder.testCanvas = { android.graphics.Canvas(android.graphics.Bitmap.createBitmap(595, 842, android.graphics.Bitmap.Config.ARGB_8888)) }
        Prefs.roadAssist = false; Prefs.roadMode = "always"   // tests drive the road assistant without an adapter unless a test says otherwise
        Prefs.limitSource = "est"   // the older road tests check the estimates; the sign and direction tests set their own mode
        Thread.setDefaultUncaughtExceptionHandler { t, e -> synchronized(workerErrors) { workerErrors += e }; Report.bad("Uncaught on thread ${t.name}", e) }
    }

    fun launch() {
        ctl = Robolectric.buildActivity(MainActivity::class.java).setup()
        idle(2500)
    }

    fun relaunch() {
        try { ctl.pause().stop().destroy() } catch (_: Throwable) {}
        launch()
    }

    fun dismissDialogs() {
        try { ShadowDialog.getShownDialogs().toList().forEach { try { it.dismiss() } catch (_: Throwable) {} } } catch (_: Throwable) {}
        idle(20)
    }

    fun showPage(k: String): Boolean = try { act.show(k); idle(600); true } catch (e: Throwable) { Report.bad("Opening page '$k' crashed", e); false }

    fun allViews(v: View, out: MutableList<View> = ArrayList()): MutableList<View> {
        if (v.visibility != View.VISIBLE) return out
        out += v
        if (v is ViewGroup) for (i in 0 until v.childCount) allViews(v.getChildAt(i), out)
        return out
    }

    fun label(v: View): String = when (v) {
        is TextView -> v.text.toString()
        is ViewGroup -> allViews(v).filterIsInstance<TextView>().joinToString(" ") { it.text.toString() }.take(60)
        else -> v.javaClass.simpleName
    }

    private val skip = Regex("(?i)delete|remove|clear all|erase|reset|restore|disconnect|wipe|exit|uninstall|clear data|factory")

    /** Clicks every clickable control on a page, filling and confirming any form dialog that opens. */
    fun monkey(k: String, maxClicks: Int = 45): Int {
        if (!showPage(k)) return 0
        val root = act.pages[k]!!.view
        val n = allViews(root).count { it.hasOnClickListeners() && it !is Spinner && it !is EditText }
        var clicked = 0
        for (i in 0 until minOf(n, maxClicks)) {
            if (act.current != k) { if (!showPage(k)) return clicked }
            val list = allViews(act.pages[k]!!.view).filter { it.hasOnClickListeners() && it !is Spinner && it !is EditText }
            val v = list.getOrNull(i) ?: break
            val lbl = label(v)
            if (skip.containsMatchIn(lbl)) continue
            try {
                v.performClick(); clicked++
                idle(250)
                handleDialog("$k → '$lbl'")
            } catch (e: Throwable) {
                Report.bad("Page '$k': tapping '$lbl' crashed", e)
            }
            dismissDialogs()
        }
        return clicked
    }

    private fun handleDialog(where: String) {
        val d = try { ShadowDialog.getLatestDialog() } catch (_: Throwable) { null } ?: return
        if (!d.isShowing) return
        val title = try { shadowOf(d).title?.toString() } catch (_: Throwable) { null } ?: ""
        val deco = d.window?.decorView
        if (deco != null && tagged(deco, "make:Manual Entry") != null) { driveWizard(deco, where); return }
        if (d is AlertDialog && !skip.containsMatchIn(title)) {
            val pos = d.getButton(DialogInterface.BUTTON_POSITIVE)
            if (pos != null && pos.visibility == View.VISIBLE && !skip.containsMatchIn(pos.text.toString())) {
                try { pos.performClick(); idle(300) } catch (e: Throwable) { Report.bad("$where: confirming dialog '$title' crashed", e) }
            }
        }
    }

    /** The Add vehicle wizard: picks the first manufacturer and model and registers, like a user adding a car. */
    private fun driveWizard(deco: View, where: String) {
        try {
            tagged(deco, "make:", "make:Manual Entry")?.performClick(); idle(300)
            tagged(deco, "model:", "model:manual")?.performClick(); idle(300)
            allViews(deco).firstOrNull { it is android.widget.Button && it.text.toString().contains("Register") }?.performClick(); idle(500)
        } catch (e: Throwable) { Report.bad("$where: the Add vehicle wizard crashed", e) }
    }

    private fun tagged(root: View, prefix: String, not: String? = null): View? =
        allViews(root).firstOrNull { val t = it.tag as? String; t != null && t.startsWith(prefix) && t != not }

    fun refreshAll(tag: String) {
        for (k in act.pages.keys.toList()) {
            if (!showPage(k)) continue
            try { repeat(3) { act.pages[k]!!.refresh(); idle(520) } } catch (e: Throwable) { Report.bad("[$tag] page '$k' refresh crashed", e) }
        }
    }

    fun setState(s: ObdManager.State) {
        val f = ObdManager::class.java.getDeclaredField("state"); f.isAccessible = true; f.set(ObdManager, s)
    }

    fun waitFor(maxMs: Long, cond: () -> Boolean): Boolean {
        val end = System.currentTimeMillis() + maxMs
        while (System.currentTimeMillis() < end) { if (cond()) return true; Thread.sleep(200); idle(200) }
        return cond()
    }

    fun disconnectAndWait() {
        ObdManager.disconnect()
        if (!waitFor(25_000) { ObdManager.state == ObdManager.State.DISCONNECTED }) Report.bad("OBD worker did not stop within 25 s after disconnect")
    }
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "w411dp-h891dp-port")
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class SimulationTest : SimBase() {

    private val petrolPids = setOf(0x01, 0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x11, 0x1C, 0x1F, 0x20, 0x21, 0x2F,
        0x30, 0x31, 0x33, 0x3C, 0x40, 0x42, 0x46, 0x4E)

    /** 0-5 s idle, rapid acceleration to 105 (over-rev blip), over-speed cruise, sudden brake, cruise, hard brake, idle. */
    private fun drive(t: Double): EmuTransport.Car = when {
        t < 5 -> EmuTransport.Car(820.0, 0.0, coolant = 55.0)
        t < 12 -> { val s = (t - 5) * 15; EmuTransport.Car(if (t in 8.0..9.5) 6400.0 else 1500 + s * 30, s, throttle = 90.0, load = 85.0, maf = 40.0) }
        t < 24 -> EmuTransport.Car(2700.0, 108.0, throttle = 40.0, load = 50.0, maf = 22.0)
        t < 27 -> { val s = 108 - (t - 24) * 28; EmuTransport.Car(1800.0, s.coerceAtLeast(20.0), throttle = 0.0, load = 10.0, maf = 3.0) }
        t < 34 -> EmuTransport.Car(1600.0, 40.0, throttle = 18.0)
        t < 37 -> { val s = 40 - (t - 34) * 13.3; EmuTransport.Car(1000.0, s.coerceAtLeast(0.0), throttle = 0.0) }
        t < 48 -> EmuTransport.Car(800.0, 0.0)
        else -> EmuTransport.Car(1800.0, 50.0, throttle = 15.0)   // steady cruise until the test switches the ignition off
    }

    @Test
    fun fullApplication() {
        prep()
        Report.head("1. Start-up and every page offline")
        try { launch(); Report.ok("App starts (${act.pages.size} pages registered)") } catch (e: Throwable) { Report.bad("App start-up crashed", e); Report.flush("Full application"); return }
        refreshAll("offline")
        Report.ok("All pages opened and refreshed offline")

        Report.head("2. Every button on every page (offline)")
        var total = 0
        for (k in act.pages.keys.toList()) total += monkey(k)
        Report.ok("Tapped $total controls across all pages")
        disconnectAndWait()

        Report.head("3. Live drive with emulated ELM327 car (petrol, CAN)")
        Prefs.speedSource = "car"; Prefs.voltMethod = "ADAPTER"; Prefs.speedCorrPct = 0.0
        val v = Db.activeVehicle(); v.fuel = "Petrol"; v.speedLimit = 90; v.rpmLimit = 6000; Db.saveVehicle(v); ObdManager.reloadVehicle()
        val tripsBefore = Db.trips(v.id).size
        lateinit var emu: EmuTransport
        ObdManager.connect(act) { EmuTransport(::drive, petrolPids).also { emu = it } }
        if (!waitFor(20_000) { ObdManager.state == ObdManager.State.CONNECTED }) {
            Report.bad("Did not connect to the emulator (status: ${ObdManager.status})")
            Report.info("Log: " + synchronized(emu.log) { emu.log.takeLast(25).joinToString(" ¦ ") })
        } else Report.ok("Connected: ELM ${ObdManager.elmVersion}, protocol '${ObdManager.protocol}', ${ObdManager.supported.size} PIDs, VIN '${ObdManager.vin}'")
        val keys = listOf("Home", "Dash", "Live", "HUD", "Car", "Health", "Battery", "Perf", "Trips", "Diag", "Alerts", "Analysis", "Road")
        var ki = 0
        val start = System.currentTimeMillis()
        var maxSpd = 0.0; var sawTrip = false; var runV = 0.0
        while (System.currentTimeMillis() - start < 46_000) {
            val k = keys[ki++ % keys.size]
            showPage(k)
            try { act.pages[k]!!.refresh() } catch (e: Throwable) { Report.bad("[live] '$k' refresh crashed", e) }
            maxSpd = maxOf(maxSpd, ObdManager.values[0x0D] ?: 0.0)
            ObdManager.batteryV?.let { runV = maxOf(runV, it) }
            if (ObdManager.engine.current != null) sawTrip = true
            Thread.sleep(1500)
        }
        val m = ObdManager
        if (sawTrip) Report.ok("Trip started automatically") else Report.bad("No trip was started while driving")
        if (maxSpd >= 100) Report.ok("Speed decoded (max %.0f km/h)".format(maxSpd)) else Report.bad("Max speed only %.0f km/h".format(maxSpd))
        val cur = m.engine.current
        if (cur != null) {
            Report.info("Live trip: %.2f km, fuel %.3f L, max %.0f km/h, max %.0f rpm, events: acc %d, brake %d, sudden %d, overspeed %d (%.0f s), over-rev %d, cold-rev %d".format(
                cur.distanceKm, cur.fuel, cur.maxSpeed, cur.maxRpm, cur.rapidAcc, cur.hardBrake, cur.suddenBrake, cur.overspeed, cur.overspeedS, cur.overRev, cur.coldRev))
            val expectKm = (7 * 52.5 + 12 * 108 + 3 * 66 + 7 * 40 + 3 * 20) / 3600.0
            if (cur.distanceKm in expectKm * 0.7..expectKm * 1.3) Report.ok("Distance %.2f km ≈ expected %.2f km".format(cur.distanceKm, expectKm))
            else Report.bad("Distance %.2f km, expected about %.2f km".format(cur.distanceKm, expectKm))
            if (cur.rapidAcc >= 1) Report.ok("Rapid acceleration detected") else Report.bad("Rapid acceleration (0→105 km/h in 7 s) was not detected")
            if (cur.suddenBrake + cur.hardBrake >= 1) Report.ok("Braking events detected (${cur.hardBrake} hard, ${cur.suddenBrake} sudden)") else Report.bad("No braking event for 108→24 km/h in 3 s")
            if (cur.overspeedS > 5) Report.ok("Over-speed time counted") else Report.bad("Over-speed above 90 km/h not counted")
            if (cur.overRev >= 1) Report.ok("Over-rev detected") else Report.bad("Over-rev (6400 rpm) not detected")
            if (cur.fuel > 0.005) Report.ok("Fuel use computed from MAF") else Report.bad("Fuel use is zero")
        }
        if (runV in 13.8..14.4) Report.ok("Charging voltage read from adapter while driving: %.1f V".format(runV)) else Report.bad("Charging voltage while driving was %.2f V (expected 14.1)".format(runV))
        if (m.monitorRaw != null) Report.ok("Monitor status read") else Report.bad("PID 01 monitor status never read")
        val dtcs = Db.dtcHistory(v.id).map { it.code }.distinct()
        if (dtcs.containsAll(listOf("P0420", "P0301"))) Report.ok("Auto DTC scan stored ${dtcs.joinToString()}") else Report.bad("Auto DTC scan stored only $dtcs")
        val em = EmissionAi.analyse()
        Report.info("Emission AI: level ${em.level}, '${em.headline}', ${em.monitors.size} monitors")
        if (em.level == 2) Report.ok("Emission readiness reports 'not ready' while the MIL is on") else Report.bad("Emission readiness should be 'not ready' with MIL on, got level ${em.level}")
        val hs = HealthScore.compute()
        Report.info("Health score ${hs.score}: " + hs.items.joinToString { "${it.name}=${it.status}" })

        Report.head("4. Diagnostics with the car connected")
        showPage("Diag")
        monkey("Diag", 30)
        if (!waitFor(15_000) { !ObdManager.busy }) Report.bad("Diagnostic job still busy after 15 s")
        Report.info("Last diagnostic output: " + ObdManager.diagText.take(160).replace("\n", " ⏎ "))
        ObdManager.runDiag("Clear") { e -> if (e.clearDtcs()) "cleared" else "fail" }
        waitFor(8000) { !ObdManager.busy }
        if (ObdManager.diagText == "cleared") Report.ok("Clear codes accepted") else Report.bad("Clear codes returned '${ObdManager.diagText}'")
        ObdManager.runDiag("Readiness") { e -> Health.readiness(e.pid01(0x01)) }
        waitFor(8000) { !ObdManager.busy }
        val em2 = EmissionAi.analyse()
        if (em2.level == 1 && em2.incomplete >= 3) Report.ok("After clearing, readiness shows ${em2.incomplete} monitors pending") else Report.bad("After clearing expected pending monitors, got level ${em2.level} '${em2.headline}'")
        ObdManager.runDiag("Full AI scan") { e -> DiagSuite.run(e, DiagSuite.tests.map { it.id }) { }; "scan done" }
        if (!waitFor(60_000) { !ObdManager.busy }) Report.bad("Full AI scan still busy after 60 s")
        val ds = DiagSuite.results
        if (ds.size == DiagSuite.tests.size) Report.ok("Full AI scan produced ${ds.size} test results") else Report.bad("Full AI scan produced ${ds.size} results")
        Report.info("AI scan: " + ds.joinToString { "${it.id}=${it.status}" })
        val sm = DiagSuite.summarize()
        if (sm.verdict.isNotBlank() && DiagSuite.toText().contains("VERDICT")) Report.ok("AI summary: ${sm.verdict}; ${sm.actions.size} action(s), ${sm.links.size} link(s)") else Report.bad("AI summary empty")
        monkey("Diag", 20)
        if (Reports.diagnosis(act) != null) Report.ok("AI diagnostic PDF created") else Report.bad("AI diagnostic PDF not created")
        run {
            val st = DiagSuite.results.firstOrNull { it.id == "stab" }; val tr = DiagSuite.results.firstOrNull { it.id == "trend" }
            if (st != null && tr != null) Report.ok("Advanced tests ran: stability '${st.summary}', trends '${tr.summary}'") else Report.bad("Advanced tests missing: stab=${st != null} trend=${tr != null}")
        }
        for (k in listOf("Dash", "Health", "Live", "Car", "HUD", "Battery", "Perf")) monkey(k, 25)

        Report.head("4b. Corrections while cruising at 50 km/h")
        waitFor(20_000) { !ObdManager.busy }
        Report.info("Before correction: speed ${ObdManager.values[0x0D]}, engineOn=${ObdManager.engineOn}, busy=${ObdManager.busy}, emu ignition=${emu.ignition}")
        Prefs.speedCorrPct = 10.0
        waitFor(4000) { (ObdManager.values[0x0D] ?: 0.0) > 54 }
        val cs = ObdManager.values[0x0D] ?: 0.0
        if (cs in 54.5..55.5) Report.ok("Speed correction +10 %%: 50 → %.1f km/h".format(cs)) else Report.bad("Speed correction +10 %% gave %.1f km/h (expected 55)".format(cs))
        Prefs.speedCorrPct = 0.0
        Prefs.voltMethod = "ECU"
        Thread.sleep(9000); idle(100)
        val ev = ObdManager.batteryV ?: 0.0
        if (ev in 13.9..14.0) Report.ok("Voltage source ECU (PID 42): %.2f V".format(ev)) else Report.bad("Voltage source ECU gave %.2f V (expected 13.98 from PID 42)".format(ev))
        Prefs.voltMethod = "ADAPTER"
        emu.ignition = false

        Report.head("5. Ignition off and trip end")
        if (waitFor(40_000) { !ObdManager.engineOn }) Report.ok("Ignition-off detected (engine off)") else Report.bad("Engine still 'on' 40 s after the ECU stopped answering")
        waitFor(5000) { ObdManager.engine.current == null }
        val trips = Db.trips(v.id)
        if (trips.size > tripsBefore) {
            val t = trips.first()
            Report.ok("Trip saved: %.2f km, %d events, score %d".format(t.distanceKm, t.events, t.score))
            val evs = Db.events(t.id)
            Report.info("Saved events: " + evs.groupBy { it.type }.map { "${it.key}×${it.value.size}" }.joinToString())
            val track = Db.track(t.id)
            if (track.size > 5) Report.ok("${track.size} track points saved") else Report.bad("Only ${track.size} track points saved")
            act.selectedTripId = t.id
            for (k in listOf("TripDetail", "TripReplay")) { monkey(k, 20); try { act.pages[k]!!.refresh() } catch (e: Throwable) { Report.bad("'$k' refresh crashed", e) } }
        } else Report.bad("No trip saved after the drive")
        disconnectAndWait()
        Report.ok("Disconnected cleanly")

        Report.head("6. Reports")
        val rs = listOf<Pair<String, () -> String?>>(
            "Seller's" to { Reports.seller(act) },
            "Custom" to { Reports.custom(act, Reports.Custom(0, Long.MAX_VALUE, true, true, true, true, true, true, "All time")) },
            "Cost of ownership" to { Prefs.purchasePrice = 900000.0; Prefs.currentValue = 700000.0; Reports.cost(act) },
            "Trip CSV" to { Reports.tripCsv(act, 0, Long.MAX_VALUE) },
            "Trip PDF" to { Reports.tripLogPdf(act, 0, Long.MAX_VALUE, Reports.tripCols.take(7), "All time") },
            "Annual" to { Reports.annual(act, java.util.Calendar.getInstance().get(java.util.Calendar.YEAR)) },
            "Fuel efficiency" to { Reports.fuelEfficiency(act) },
            "Maintenance" to { Reports.maintenance(act) })
        for ((n, f) in rs) try { val p = f(); if (p != null) Report.ok("$n report → $p") else Report.info("$n report returned no path (file storage not available in the simulator)") }
            catch (e: Throwable) { Report.bad("$n report crashed", e) }

        Report.head("7. Units, Hindi, light theme, 12-hour clock")
        Prefs.unitDist = "mi"; Prefs.unitTemp = "°F"; Prefs.unitPress = "psi"; Prefs.unitTorque = "lb-ft"; Prefs.unitFuel = "Gallon (US)"
        Prefs.economyUnit = "MPG (US)"; Prefs.currency = "$"; Prefs.time24 = false; Prefs.language = "hi"; Prefs.theme = "light"
        try { relaunch(); Report.ok("Restarted in light theme / Hindi") } catch (e: Throwable) { Report.bad("Restart with new display settings crashed", e) }
        if (Units.econ(15.0) == "35.3 MPG") Report.ok("15 km/L = ${Units.econ(15.0)}") else Report.bad("15 km/L shown as ${Units.econ(15.0)}, expected 35.3 MPG")
        if (Units.spd(100.0).toInt() == 62) Report.ok("100 km/h = 62 mph") else Report.bad("100 km/h -> ${Units.spd(100.0)}")
        refreshAll("imperial/hi/light")
        for (k in act.pages.keys.toList()) monkey(k, 20)
        Prefs.unitDist = "km"; Prefs.unitTemp = "°C"; Prefs.unitPress = "kPa"; Prefs.unitTorque = "Nm"; Prefs.unitFuel = "Litre (L)"
        Prefs.economyUnit = "km/L"; Prefs.currency = "₹"; Prefs.time24 = true; Prefs.language = "en"; Prefs.theme = "dark"
        relaunch()

        Report.head("8. Fuel types")
        for (fuel in Fuels.all.map { it.name }) {
            val vv = Db.activeVehicle(); vv.fuel = fuel; Db.saveVehicle(vv); ObdManager.reloadVehicle()
            try {
                for (k in listOf("Home", "Dash", "Health", "Garage", "Calc", "Fuel", "Battery", "Car", "HUD", "Maint")) { showPage(k); act.pages[k]!!.refresh(); idle(300) }
                val d = Maint.defaultsFor(fuel).map { it.first }
                val txt = EmissionAi.text()
                Report.ok("$fuel: pages OK, ${d.size} service items, emission: ${EmissionAi.analyse().headline}")
                if (fuel == "Diesel" && d.any { it.startsWith("Spark") }) Report.bad("Diesel schedule contains spark plugs")
                if (fuel.startsWith("Electric") && d.any { it.startsWith("Engine oil") }) Report.bad("EV schedule contains engine oil")
                if (txt.isBlank()) Report.bad("$fuel: empty emission text")
            } catch (e: Throwable) { Report.bad("$fuel: crashed", e) }
        }
        val vv = Db.activeVehicle(); vv.fuel = "Petrol"; Db.saveVehicle(vv); ObdManager.reloadVehicle()
        Report.head("9. Car health is remembered after a restart")
        Prefs.healthSnap = ""
        setState(ObdManager.State.CONNECTED); ObdManager.engineOn = true
        ObdManager.values[0x05] = 112.0; ObdManager.values[0x2F] = 7.0; ObdManager.values[0x0F] = 40.0; ObdManager.batteryV = 12.0
        val live = HealthScore.compute()
        Report.info("Live: score ${live.score}, " + live.items.joinToString { "${it.name}=${it.status}" })
        setState(ObdManager.State.DISCONNECTED); ObdManager.engineOn = false
        ObdManager.values.clear(); ObdManager.batteryV = null; ObdManager.monitorRaw = null
        relaunch()
        val hs2 = HealthScore.compute()
        val kept = hs2.items.filter { it.detail.endsWith("last reading") }
        if (kept.any { it.name == "Cooling" && it.status == 2 } && hs2.score == live.score) Report.ok("Restored after restart: " + kept.joinToString { "${it.name} (${it.detail})" } + ", score ${hs2.score}")
        else Report.bad("Health after restart differs: score ${hs2.score} vs ${live.score}; " + hs2.items.joinToString { "${it.name}=${it.status}" })
        showPage("Health"); monkey("Health", 10)
        Report.flush("Full application (phone portrait)")
    }

    @Test
    fun electricCarDrive() {
        prep()
        launch()
        Report.head("EV drive (no RPM PID)")
        val v = Db.activeVehicle(); v.fuel = "Electric (EV)"; v.tankL = 40.0; Db.saveVehicle(v); ObdManager.reloadVehicle()
        val pids = setOf(0x01, 0x0D, 0x20, 0x2F, 0x40, 0x42, 0x46)
        ObdManager.connect(act) { EmuTransport({ t -> EmuTransport.Car(null, if (t < 8) 0.7 else if (t < 20) 40.0 else 0.0, fuelPct = 80 - t / 10) }, pids, monitor = intArrayOf(0, 0, 0, 0)) }
        val ok = waitFor(20_000) { ObdManager.state == ObdManager.State.CONNECTED }
        if (ok) Report.ok("EV connected") else Report.bad("EV did not connect: ${ObdManager.status}")
        val start = System.currentTimeMillis()
        while (System.currentTimeMillis() - start < 25_000) {
            for (k in listOf("Home", "Dash", "Car", "Battery", "Health")) { showPage(k); try { act.pages[k]!!.refresh() } catch (e: Throwable) { Report.bad("EV page $k crashed", e) } }
            Thread.sleep(800)
        }
        if (ObdManager.state == ObdManager.State.CONNECTED && ObdManager.status.startsWith("Connected")) Report.ok("EV link stayed up while creeping at 0.7 km/h")
        else Report.bad("EV link dropped: ${ObdManager.status}")
        if (workerErrors.isEmpty()) Report.ok("No worker-thread crashes")
        disconnectAndWait()
        Report.flush("Electric car")
    }
}

/** Landscape layout checks for Drive mode and HUD on common phone sizes. */
@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "w740dp-h360dp-land")
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class DriveModeLayoutTest : SimBase() {
    @Test fun layout() = check("740×360 dp landscape")
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "w411dp-h891dp-port")
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class HudPortraitLayoutTest : SimBase() {
    @Test fun layout() = check("411×891 dp portrait")
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "w640dp-h320dp-land")
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class DriveModeSmallLayoutTest : SimBase() {
    @Test fun layout() = check("640×320 dp landscape (small phone)")
}

fun SimBase.check(name: String) {
    prep(); launch()
    Report.head("Drive mode layout – $name")
    setState(ObdManager.State.CONNECTED)
    ObdManager.values[0x0C] = 2500.0; ObdManager.values[0x0D] = 88.0; ObdManager.values[0x05] = 90.0; ObdManager.values[0x2F] = 55.0
    ObdManager.values[0x04] = 40.0; ObdManager.values[0x0F] = 33.0
    for (k in if (name.contains("portrait")) listOf("HUD") else listOf("Car", "HUD")) {
        showPage(k); act.pages[k]!!.refresh(); idle(800)
        val root = act.window.decorView
        val h = root.height; val w = root.width
        val dens = act.resources.displayMetrics.density
        val vs = allViews(act.pages[k]!!.view).filter { it.width > 0 }
        val clipped = vs.filter { v -> val p = IntArray(2); v.getLocationInWindow(p); (p[1] + v.height > h + 2 || p[0] + v.width > w + 2) && v !is ViewGroup }
        val text = vs.filterIsInstance<TextView>().filter { it.height in 1..((it.textSize * 0.9).toInt()) }
        val gauges = vs.filter { it is GaugeView || it is RingGauge }
        Report.info("$k: window ${(w / dens).toInt()}×${(h / dens).toInt()} dp; gauges: " +
            gauges.joinToString { "${it.javaClass.simpleName} ${(it.width / dens).toInt()}×${(it.height / dens).toInt()}dp" })
        val small = gauges.filter { it.height / dens < 90 }
        if (k == "Car" && small.isNotEmpty()) Report.bad("$k: ${small.size} gauge(s) squeezed under 90 dp tall") else if (k == "Car") Report.ok("$k: gauges have room")
        if (clipped.isEmpty()) Report.ok("$k: nothing drawn off-screen") else Report.bad("$k: ${clipped.size} view(s) cut off the screen: " + clipped.take(6).joinToString { label(it).ifBlank { it.javaClass.simpleName } })
        if (text.isNotEmpty()) Report.bad("$k: ${text.size} text(s) squashed vertically: " + text.take(5).joinToString { it.text.toString() })
        val st = act.window.decorView.systemUiVisibility
        if (st and View.SYSTEM_UI_FLAG_FULLSCREEN != 0 && st and View.SYSTEM_UI_FLAG_HIDE_NAVIGATION != 0) Report.ok("$k: full-screen flags set") else Report.bad("$k: not full screen")
    }
    act.show("Home"); idle(300)
    if (act.window.decorView.systemUiVisibility and View.SYSTEM_UI_FLAG_FULLSCREEN == 0) Report.ok("Leaving Drive mode restores the status bar") else Report.bad("Status bar still hidden after leaving Drive mode")
    setState(ObdManager.State.DISCONNECTED)
    Report.flush("Layout $name")
}


/** Road AI: heading-aware road matching, saved maps, limit correction and own hazards. */
@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class RoadAiTest : SimBase() {
    private fun fix(la: Double, lo: Double, bearing: Float, kmh: Double) = android.location.Location("gps").apply {
        latitude = la; longitude = lo; this.bearing = bearing; speed = (kmh / 3.6).toFloat(); accuracy = 5f; time = System.currentTimeMillis()
    }

    @Test
    fun roadAi() {
        prep()
        launch()
        Report.head("Road AI")
        Prefs.roadAssist = true
        val t = RoadAssist.Tile(0.5010, -30.0000, 1500.0, System.currentTimeMillis(), listOf(
            RoadAssist.Way(1, "Main Road", "", "primary", 60, false, doubleArrayOf(0.5000, -30.0010, 0.5000, -29.9980)),
            RoadAssist.Way(2, "Flyover", "", "motorway_link", 40, true, doubleArrayOf(0.50025, -30.0010, 0.50025, -29.9980))
        ), listOf(RoadAssist.Hazard("bump", 0.50015, -29.9988, "Speed breaker")))
        RoadAssist.installTile(t)
        RoadAssist.onLocation(fix(0.50022, -30.0000, 90f, 30.0))
        val east = RoadAssist.info
        if (east?.road == "Flyover") Report.ok("Heading east on the one-way flyover → matched the flyover (limit ${east.limit})") else Report.bad("East match wrong: ${east?.road}")
        RoadAssist.onLocation(fix(0.50022, -30.0000, 270f, 30.0))
        RoadAssist.onLocation(fix(0.50022, -30.0000, 270f, 30.0))
        val west = RoadAssist.info
        if (west?.road == "Main Road") Report.ok("Heading west → matched Main Road, not the one-way flyover") else Report.bad("West match wrong: ${west?.road}")
        RoadAssist.setLimitFix(1, 45)
        RoadAssist.onLocation(fix(0.50022, -30.0000, 270f, 30.0))
        val fx = RoadAssist.info
        if (fx?.limit == 45 && fx.source == "you" && !fx.estimated) Report.ok("User limit correction applied (45)") else Report.bad("Correction not applied: ${fx?.limit} ${fx?.source}")
        RoadAssist.setLimitFix(1, null)
        if (RoadAssist.reportHazard("pothole")) Report.ok("Own hazard saved") else Report.bad("Own hazard not saved")
        RoadAssist.onLocation(fix(0.50022, -29.9998, 90f, 30.0))
        Thread.sleep(3200)
        RoadAssist.onLocation(fix(0.50022, -29.9998, 90f, 30.0))
        val hz = RoadAssist.hazards
        if (hz.any { it.kind == "bump" } && hz.any { it.mine }) Report.ok("Hazards include the map speed breaker and my pothole (${hz.size})") else Report.bad("Hazards missing: ${hz.map { it.kind }}")
        val ahead = RoadAssist.ahead()
        if (ahead.any { it.first.kind == "bump" }) Report.ok("Speed breaker detected ahead at ${ahead.first { it.first.kind == "bump" }.second} m") else Report.bad("Speed breaker not ahead")
        if (RoadAssist.savedInfo().contains("saved area")) Report.ok("Saved map persisted: ${RoadAssist.savedInfo()}") else Report.bad("Saved map not persisted: ${RoadAssist.savedInfo()}")
        showPage("Road")
        try { act.pages["Road"]!!.refresh(); Report.ok("Road page renders") } catch (e: Throwable) { Report.bad("Road page crashed", e) }
        RoadAssist.removeMyHazardsHere()
        RoadAssist.clearSaved()
        Prefs.roadAssist = false
        Report.flush("Road AI")
    }
}


/** Live data analysis: context-aware ranges, suggestions, own-car baseline, recording and the redesigned page. */
@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class LiveSpecTest : SimBase() {
    private fun ctx(vararg kv: Pair<Int, Double>) = SpecCtx(mapOf(*kv), ObdManager.vehicle, true, null)

    @Test
    fun liveSpec() {
        prep()
        launch()
        Report.head("Live data analysis")
        val base = arrayOf(0x0C to 800.0, 0x0D to 0.0, 0x05 to 90.0, 0x1F to 1200.0, 0x03 to 2.0)
        fun c(vararg extra: Pair<Int, Double>) = ctx(*(base.filter { b -> extra.none { it.first == b.first } } + extra).toTypedArray())

        var s = SpecEngine.status(0x05, 90.0, c())
        if (s?.level == 0) Report.ok("Coolant 90 °C is in spec") else Report.bad("Coolant 90 → ${s?.label}")
        s = SpecEngine.status(0x05, 118.0, c(0x05 to 118.0))
        if (s?.level == 2) Report.ok("Coolant 118 °C is out of spec (${s.label})") else Report.bad("Coolant 118 → ${s?.label}")
        s = SpecEngine.status(0x05, 50.0, c(0x05 to 50.0, 0x1F to 100.0))
        if (s?.label == "Warming up") Report.ok("Cold coolant right after start = Warming up, not a fault") else Report.bad("Cold coolant → ${s?.label}")
        s = SpecEngine.status(0x0C, 800.0, c())
        if (s?.level == 0) Report.ok("Warm idle 800 rpm in spec") else Report.bad("Idle 800 → ${s?.label}")
        s = SpecEngine.status(0x0C, 1250.0, c(0x0C to 1250.0))
        if (s != null && s.level >= 1 && s.dir > 0) Report.ok("Warm idle 1250 rpm flagged high (${s.label})") else Report.bad("Idle 1250 → ${s?.label}")
        val sCruise = SpecEngine.status(0x0C, 2500.0, c(0x0C to 2500.0, 0x0D to 80.0))
        if (sCruise?.level == 0) Report.ok("2500 rpm at 80 km/h is normal while driving (same rpm would be wrong at idle)") else Report.bad("Cruise 2500 → ${sCruise?.label}")
        s = SpecEngine.status(0x0B, 70.0, c(0x0B to 70.0))
        if (s != null && s.level >= 1) Report.ok("MAP 70 kPa at warm idle flagged (${s.label})") else Report.bad("MAP idle 70 → ${s?.label}")
        s = SpecEngine.status(0x0B, 70.0, c(0x0B to 70.0, 0x0D to 60.0, 0x0C to 2000.0))
        if (s?.level == 0) Report.ok("MAP 70 kPa while driving is fine") else Report.bad("MAP driving → ${s?.label}")
        s = SpecEngine.status(0x07, 25.0, c(0x07 to 25.0))
        if (s?.level == 2) Report.ok("LTFT +25 % out of spec") else Report.bad("LTFT 25 → ${s?.label}")
        s = SpecEngine.status(0x01, 130.0, c())
        if (s?.level == 2) Report.ok("MIL bit → out of spec") else Report.bad("MIL → ${s?.label}")
        s = SpecEngine.status(0x42, 12.5, c(0x42 to 12.5))
        if (s != null && s.level >= 1) Report.ok("12.5 V while running = low charging (${s.label})") else Report.bad("Charging 12.5 → ${s?.label}")

        val sg = SpecEngine.suggestions(c(0x07 to 16.0, 0x06 to 9.0, 0x0B to 70.0))
        if (sg.any { it.title.contains("air leak") }) Report.ok("AI: LTFT +16 with high idle MAP → air-leak suggestion") else Report.bad("No air-leak suggestion: ${sg.map { it.title }}")
        val sg2 = SpecEngine.suggestions(c(0x05 to 60.0, 0x1F to 1500.0))
        if (sg2.any { it.title.contains("operating temperature") }) Report.ok("AI: thermostat suggestion after 25 min at 60 °C") else Report.bad("No thermostat suggestion: ${sg2.map { it.title }}")
        val h = SpecEngine.health(c(0x07 to 25.0))
        if (h.out >= 1 && h.ok >= 1) Report.ok("Health summary ${h.ok} ok / ${h.watch} watch / ${h.out} out") else Report.bad("Health ${h.ok}/${h.watch}/${h.out}")

        // baseline
        SpecEngine.learnGapMs = 0
        SpecEngine.resetBaseline()
        ObdManager.values.clear(); for ((k, v) in base) ObdManager.values[k] = v
        for (i in 0 until 200) { ObdManager.values[0x0C] = 800.0 + (i % 5); SpecEngine.ctx(true); SpecEngine.feed(0x0C, 800.0 + (i % 5)) }
        val b = SpecEngine.baseline(0x0C, c())
        if (b != null && Math.abs(b.mean - 802.0) < 3) Report.ok("Learned warm idle ${"%.0f".format(b.mean)} rpm from ${b.n} samples") else Report.bad("Baseline not learned: ${b?.n} ${b?.mean}")
        for (i in 0 until 120) { ObdManager.values[0x0C] = 920.0; SpecEngine.ctx(true); SpecEngine.feed(0x0C, 920.0) }
        val ds = SpecEngine.status(0x0C, 920.0, c(0x0C to 920.0))
        if (ds?.label == "Off your norm") Report.ok("920 rpm is inside the generic range but flagged: off your car's norm") else Report.bad("Drift not flagged: ${ds?.label}")
        SpecEngine.resetBaseline(); SpecEngine.learnGapMs = 2000

        // recording
        SpecEngine.reset()
        ObdManager.supported = setOf(0x05, 0x0C, 0x0D)
        SpecEngine.startRecording()
        ObdManager.values[0x05] = 118.0
        SpecEngine.ctx(true); SpecEngine.feed(0x05, 118.0)
        val csv = SpecEngine.stopRecording()
        if (csv != null && csv.startsWith("seconds,") && csv.contains("Coolant")) Report.ok("Recording CSV written with flags column") else Report.bad("Recording CSV wrong: ${csv?.take(80)}")

        // page
        ObdManager.supported = setOf(0x05, 0x0C, 0x0D, 0x04, 0x07, 0x0B)
        for ((k, v) in mapOf(0x05 to 118.0, 0x0C to 800.0, 0x0D to 0.0, 0x04 to 20.0, 0x07 to 22.0, 0x0B to 70.0, 0x1F to 1200.0, 0x03 to 2.0)) ObdManager.values[k] = v
        showPage("Live")
        try { act.pages["Live"]!!.refresh(); idle(100); act.pages["Live"]!!.refresh(); Report.ok("Live data page renders with range bars and suggestions") } catch (e: Throwable) { Report.bad("Live page crashed", e) }
        try { val pdf = Reports.liveData(act); if (pdf != null) Report.ok("Live data PDF report built") else Report.bad("Live PDF null") } catch (e: Throwable) { Report.bad("Live PDF crashed", e) }
        showPage("Dash")
        try { act.pages["Dash"]!!.refresh(); Report.ok("Gauges page colours readings by spec") } catch (e: Throwable) { Report.bad("Dash crashed", e) }
        ObdManager.values.clear(); ObdManager.supported = emptySet()
        Report.flush("Live data analysis")
    }
}


/** Road AI v2: estimated limits (same road, regional default), limit change ahead, sharp curves, drive stats. */
@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class RoadEstimateTest : SimBase() {
    private fun fix(la: Double, lo: Double, bearing: Float, kmh: Double) = android.location.Location("gps").apply {
        latitude = la; longitude = lo; this.bearing = bearing; speed = (kmh / 3.6).toFloat(); accuracy = 5f; time = System.currentTimeMillis()
    }

    @Test
    fun roadEstimates() {
        prep()
        launch()
        Report.head("Road AI estimates")
        Prefs.roadAssist = true
        RoadAssist.clearSaved()
        // 1. untagged section of a road whose neighbour section is marked 80
        RoadAssist.installTile(RoadAssist.Tile(0.5000, -30.0000, 1500.0, System.currentTimeMillis(), listOf(
            RoadAssist.Way(1, "Ring Road", "NH1", "primary", 80, false, doubleArrayOf(0.5, -30.0100, 0.5, -30.0050)),
            RoadAssist.Way(2, "Ring Road", "NH1", "primary", -1, false, doubleArrayOf(0.5, -30.0050, 0.5, -29.9980))
        ), emptyList()))
        RoadAssist.onLocation(fix(0.5, -30.0000, 90f, 40.0))
        val a = RoadAssist.info
        if (a?.limit == 80 && !a.estimated && a.conf == 85 && a.basis.contains("same road")) Report.ok("Untagged section inherits 80 from the same road (${a.basis})") else Report.bad("Inherit failed: ${a?.limit} ${a?.basis}")
        // 2. regional default in India, rural secondary road
        RoadAssist.installTile(RoadAssist.Tile(20.0000, 78.0000, 1500.0, System.currentTimeMillis(), listOf(
            RoadAssist.Way(3, "", "SH5", "secondary", -1, false, doubleArrayOf(20.0, 77.9990, 20.0, 78.0010))
        ), emptyList()))
        RoadAssist.onLocation(fix(20.0, 78.0000, 90f, 40.0))
        val b = RoadAssist.info
        if (b?.limit == 60 && b.estimated && b.basis.contains("India")) Report.ok("India default for a rural secondary road: 60 (${b.basis})") else Report.bad("India default failed: ${b?.limit} ${b?.basis}")
        // 3. sharp curve
        RoadAssist.installTile(RoadAssist.Tile(0.7000, -30.0000, 1500.0, System.currentTimeMillis(), listOf(
            RoadAssist.Way(4, "Hill Road", "", "tertiary", 40, false, doubleArrayOf(0.7, -30.0030, 0.7, -29.9990, 0.70045, -29.9990))
        ), emptyList()))
        RoadAssist.onLocation(fix(0.7, -30.0000, 90f, 40.0))
        val cv = RoadAssist.curve
        if (cv != null && cv.first.kind == "curve" && cv.first.adv == 30) Report.ok("Sharp 90° curve detected ${cv.second} m ahead, advice ease to ${cv.first.adv}") else Report.bad("Curve not detected: ${cv?.second}")
        if (RoadAssist.ahead().any { it.first.kind == "curve" }) Report.ok("Curve is listed in the hazards ahead") else Report.bad("Curve missing from ahead()")
        // 4. limit change ahead
        RoadAssist.installTile(RoadAssist.Tile(0.9000, -30.0000, 1500.0, System.currentTimeMillis(), listOf(
            RoadAssist.Way(5, "Main St", "", "secondary", 60, false, doubleArrayOf(0.9, -30.0040, 0.9, -30.0020)),
            RoadAssist.Way(6, "Main St", "", "secondary", 40, false, doubleArrayOf(0.9, -30.0020, 0.9, -29.9990))
        ), emptyList()))
        RoadAssist.onLocation(fix(0.9, -30.0030, 90f, 70.0))
        val nx = RoadAssist.next
        if (nx != null && nx.limit == 40) Report.ok("Limit change ahead detected: 40 in ${nx.dist} m") else Report.bad("Next limit not detected: ${nx?.limit}")
        // 5. stats
        RoadAssist.resetStats()
        RoadAssist.onLocation(fix(0.9, -30.0030, 90f, 70.0))
        Thread.sleep(1100)
        RoadAssist.onLocation(fix(0.9, -30.0029, 90f, 70.0))
        if (RoadAssist.statSec > 0.5 && RoadAssist.overSec > 0.5 && RoadAssist.maxOver >= 9) Report.ok("Drive stats: ${"%.1f".format(RoadAssist.statSec)} s moving, ${"%.1f".format(RoadAssist.overSec)} s over, worst +${"%.0f".format(RoadAssist.maxOver)}") else Report.bad("Stats wrong: ${RoadAssist.statSec} ${RoadAssist.overSec} ${RoadAssist.maxOver}")
        showPage("Road")
        try { act.pages["Road"]!!.refresh(); Report.ok("Road page renders (speed bar, next limit, drive stats)") } catch (e: Throwable) { Report.bad("Road page crashed", e) }
        RoadAssist.clearSaved()
        Prefs.roadAssist = false
        Report.flush("Road AI estimates")
    }
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class SignVisionTest : SimBase() {
    private fun scene(draw: (android.graphics.Canvas) -> Unit): Triple<IntArray, Int, Int> {
        val w = 320; val h = 240
        val bm = android.graphics.Bitmap.createBitmap(w, h, android.graphics.Bitmap.Config.ARGB_8888)
        val c = android.graphics.Canvas(bm)
        c.drawColor(android.graphics.Color.rgb(96, 110, 100))
        draw(c)
        val px = IntArray(w * h); bm.getPixels(px, 0, w, 0, 0, w, h)
        return Triple(px, w, h)
    }

    private fun limitSign(c: android.graphics.Canvas, cx: Float, cy: Float, r: Float, v: Int, tf: android.graphics.Typeface, br: Int) {
        val p = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)
        p.color = android.graphics.Color.rgb(205 * br / 255, 20 * br / 255, 30 * br / 255); c.drawCircle(cx, cy, r, p)
        p.color = android.graphics.Color.rgb(240 * br / 255, 240 * br / 255, 240 * br / 255); c.drawCircle(cx, cy, r * 0.74f, p)
        p.color = android.graphics.Color.rgb(15, 15, 15); p.typeface = tf; p.textAlign = android.graphics.Paint.Align.CENTER
        p.textSize = r * (if (v >= 100) 0.62f else 0.78f)
        c.drawText(v.toString(), cx, cy + p.textSize * 0.36f, p)
    }

    private fun warnSign(c: android.graphics.Canvas, cx: Float, cy: Float, r: Float, br: Int) {
        val p = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)
        p.color = android.graphics.Color.rgb(205 * br / 255, 20 * br / 255, 30 * br / 255); c.drawCircle(cx, cy, r, p)
        p.color = android.graphics.Color.rgb(240 * br / 255, 240 * br / 255, 240 * br / 255); c.drawCircle(cx, cy, r * 0.74f, p)
        p.color = android.graphics.Color.rgb(15, 15, 15); c.drawRect(cx - r * 0.45f, cy - r * 0.08f, cx + r * 0.45f, cy + r * 0.08f, p)
        c.drawRect(cx - r * 0.08f, cy - r * 0.4f, cx + r * 0.08f, cy - r * 0.1f, p)
    }

    @Test
    fun signs() {
        prep(); launch()
        Report.head("Sign camera")
        SignLib.load(true)
        SignLib.entries.clear(); SignLib.save()
        var okN = 0; var tot = 0
        for (v in listOf(40, 60, 80, 100)) for ((tf, rr, br) in listOf(Triple(android.graphics.Typeface.DEFAULT_BOLD, 34f, 255), Triple(android.graphics.Typeface.SANS_SERIF, 26f, 255), Triple(android.graphics.Typeface.DEFAULT_BOLD, 42f, 200))) {
            tot++
            val (px, w, h) = scene { limitSign(it, 160f, 120f, rr, v, tf, br) }
            val cs = SignVision.detect(px, w, h)
            val rd = cs.firstNotNullOfOrNull { SignVision.readLimit(px, w, h, it) }
            if (rd?.value == v) okN++ else Report.bad("Limit $v (r=$rr br=$br) read as ${rd?.value} from ${cs.size} candidate(s): ${SignVision.why}")
        }
        if (okN == tot) Report.ok("Offline digit reading: $okN of $tot synthetic limit signs read correctly") else Report.bad("Digit reading: only $okN of $tot correct")
        // teach once
        SignEngine.reset()
        val (p1, w, h) = scene { warnSign(it, 160f, 120f, 34f, 255) }
        for (i in 0 until 6) SignEngine.process(p1, w, h)
        if (SignEngine.canTeach()) Report.ok("Sign held steady can be taught" + (if (SignEngine.pendingFromBuiltin.isNotEmpty()) " (built-in model calls it ${SignEngine.pendingFromBuiltin}; teaching overrides it)" else " (new sign card)")) else Report.bad("Unknown sign never became pending (dets=${SignEngine.dets.size})")
        val e = SignEngine.teach("Test hazard", "warn", 0, "Careful ahead")
        if (e != null && SignLib.entries.size == 1) Report.ok("Taught once and stored in the library") else Report.bad("Teach failed")
        SignEngine.reset()
        val (p2, w2, h2) = scene { warnSign(it, 150f, 110f, 27f, 215) }
        for (i in 0 until 5) SignEngine.process(p2, w2, h2)
        if (SignEngine.lastKnown == "Test hazard") Report.ok("Taught sign recognised again at another size and brightness") else Report.bad("Not recognised again: '${SignEngine.lastKnown}' pending=${SignEngine.hasPending()}")
        // a different sign must not match as the taught one
        SignEngine.reset()
        val (p3, w3, h3) = scene { limitSign(it, 160f, 120f, 34f, 60, android.graphics.Typeface.DEFAULT_BOLD, 255) }
        for (i in 0 until 5) SignEngine.process(p3, w3, h3)
        if (SignEngine.lastKnown != "Test hazard" && SignEngine.lastLimit == 60) Report.ok("A speed-limit sign is not mistaken for the taught sign") else Report.bad("Wrong match: known='${SignEngine.lastKnown}' limit=${SignEngine.lastLimit}")
        // persistence
        val raw = Prefs.signLib
        SignLib.entries.clear(); SignLib.load(true)
        if (raw.isNotEmpty() && SignLib.entries.size == 1 && SignLib.entries[0].name == "Test hazard") Report.ok("Library survives save and load (${raw.length} chars, goes with Backup & cloud)") else Report.bad("Library roundtrip failed: ${SignLib.entries.size}")
        // page
        showPage("Signs")
        try { act.pages["Signs"]!!.refresh(); Report.ok("Sign camera page renders") } catch (t: Throwable) { Report.bad("Sign page crashed", t) }
        SignLib.entries.clear(); SignLib.save(); SignEngine.reset()
        Report.flush("Sign camera")
    }
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class WideMapTest : SimBase() {
    @Test
    fun wideMap() {
        prep(); launch()
        Report.head("Wide highway map")
        Prefs.roadAssist = true; Prefs.mapAuto = false
        RoadAssist.clearSaved()
        val n200 = RoadAssist.areasFor(200); val n50 = RoadAssist.areasFor(50)
        if (n200 in 300..800 && n50 in 20..80) Report.ok("Grid size: 50 km = $n50 areas, 200 km = $n200 areas") else Report.bad("Unexpected grid: 50 km=$n50, 200 km=$n200")
        RoadAssist.installTile(RoadAssist.Tile(10.0, 77.0, 12000.0, System.currentTimeMillis(), listOf(
            RoadAssist.Way(11, "Highway", "NH44", "trunk", -1, false, doubleArrayOf(10.0, 76.99, 10.0, 77.01))
        ), emptyList(), true))
        val l = android.location.Location("gps").apply { latitude = 10.0; longitude = 77.0; bearing = 90f; speed = 25f; accuracy = 5f; time = System.currentTimeMillis() }
        RoadAssist.onLocation(l)
        val i = RoadAssist.info
        if (i?.road == "Highway" && i.limit != null) Report.ok("Wide highway map gives the road and limit with no town map (limit ${i.limit}, ${i.basis})") else Report.bad("Wide map not used: ${i?.road}")
        if (RoadAssist.savedInfo().contains("wide highway")) Report.ok("Saved-map line shows the wide highway area: ${RoadAssist.savedInfo()}") else Report.bad("Saved info: ${RoadAssist.savedInfo()}")
        showPage("Road")
        try { act.pages["Road"]!!.refresh(); Report.ok("Road page renders with the download controls") } catch (e: Throwable) { Report.bad("Road page crashed", e) }
        RoadAssist.clearSaved(); Prefs.roadAssist = false
        Report.flush("Wide highway map")
    }
}

/** Robustness: bad adapter, corrupted storage, lifecycle, extreme values, GPS chaos, camera noise, backup, text quality, threads. */
@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "w360dp-h640dp-port")
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class RobustnessTest : SimBase() {
    private val pids = setOf(0x04, 0x05, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x11, 0x1F, 0x2F, 0x42, 0x46)
    private val badText = Regex("NaN|Infinity|\\bnull\\b|\\$\\{|%[sd.]|(?i)tata|(?i)nexon")

    private fun textScan(tag: String) {
        val hits = LinkedHashSet<String>()
        for (k in act.pages.keys.toList()) {
            if (!showPage(k)) continue
            try { act.pages[k]!!.refresh(); idle(300) } catch (e: Throwable) { Report.bad("[$tag] '$k' refresh crashed", e); continue }
            for (v in allViews(act.pages[k]!!.view)) if (v is TextView) {
                val t = v.text.toString()
                badText.find(t)?.let { hits += "$k: …${t.substring(maxOf(0, it.range.first - 25), minOf(t.length, it.range.last + 25)).replace('\n', ' ')}…" }
            }
        }
        if (hits.isEmpty()) Report.ok("[$tag] no NaN / null / Infinity / format leftovers / brand names on any page")
        else hits.take(12).forEach { Report.bad("[$tag] bad text $it") }
    }

    @Test
    fun robustness() {
        prep()
        val app = RuntimeEnvironment.getApplication()
        val thr0 = Thread.activeCount()

        // A. corrupted storage
        Report.head("A. Corrupted saved data")
        val sp = app.getSharedPreferences("car_obd", android.content.Context.MODE_PRIVATE)
        val jsonKeys = listOf("crankHist", "perfRuns", "roadFix", "roadUserHaz", "signLib", "roadCam", "liveBaseline", "resetProfiles", "custom", "healthSnap", "lastDiag", "livePins")
        sp.edit().apply { jsonKeys.forEach { putString(it, "{not json[[") }; putString("spdCorr", "abc"); putString("protocol", "zz"); putString("uDist", "parsec") }.commit()
        try { java.io.File(app.filesDir, "road_areas.json").writeText("{\"v\":1,\"tiles\":[{\"la\":\"x\"") } catch (_: Exception) {}
        try { launch(); Report.ok("Starts with every saved JSON corrupted") } catch (e: Throwable) { Report.bad("Start-up crashed on corrupted data", e); return }
        refreshAll("corrupt")
        for (k in listOf("Road", "Signs", "Live", "Garage", "Settings", "Backup")) monkey(k, 15)
        try { SignLib.load(true); RoadAssist.savedInfo(); SpecEngine.reset(); Report.ok("Sign library, saved maps and live norms recover from corrupted data") } catch (e: Throwable) { Report.bad("Recovery from corrupted data crashed", e) }
        sp.edit().apply { jsonKeys.forEach { remove(it) }; remove("spdCorr"); remove("protocol"); remove("uDist") }.commit()
        RoadAssist.clearSaved()

        // B. faulty adapter
        Report.head("B. Faulty adapter (30 % garbage replies, slow)")
        var emu: EmuTransport? = null
        ObdManager.connect(act) { EmuTransport({ t -> EmuTransport.Car(900 + (t % 10) * 300, (t % 20) * 4) }, pids).also { it.chaos = 0.3; it.delayMs = 15; emu = it } }
        val up = waitFor(25_000) { ObdManager.state == ObdManager.State.CONNECTED || ObdManager.state.name.contains("LIVE", true) || ObdManager.values.isNotEmpty() }
        if (up) Report.ok("Connects through a noisy adapter (state ${ObdManager.state})") else Report.bad("Did not connect through a noisy adapter (state ${ObdManager.state})")
        val end = System.currentTimeMillis() + 20_000
        var bad = ""
        while (System.currentTimeMillis() < end) {
            idle(400); Thread.sleep(150)
            for ((pid, v) in ObdManager.values) {
                if (v.isNaN() || v.isInfinite()) bad = "PID %02X = $v".format(pid)
                if (pid == 0x0C && (v < 0 || v > 16383)) bad = "RPM out of range $v"
                if (pid == 0x0D && (v < 0 || v > 255)) bad = "Speed out of range $v"
            }
            try { act.pages[act.current]?.refresh() } catch (e: Throwable) { Report.bad("Refresh crashed under a noisy adapter", e); break }
        }
        if (bad.isEmpty()) Report.ok("20 s of garbage replies: no NaN or out-of-range values (${ObdManager.values.size} PIDs live)") else Report.bad("Garbage reached the values: $bad")
        for (k in listOf("Dash", "Live", "Diag", "HUD", "Health")) { showPage(k); try { act.pages[k]!!.refresh() } catch (e: Throwable) { Report.bad("'$k' crashed with a noisy adapter", e) } }
        emu?.chaos = 1.0
        idle(3000); Thread.sleep(3000); idle(500)
        Report.ok("Adapter answering only garbage for 3 s: state ${ObdManager.state}, no crash")
        emu?.chaos = 0.0
        disconnectAndWait()
        if (ObdManager.state == ObdManager.State.DISCONNECTED) Report.ok("Disconnects cleanly after faults")

        // C. extreme values into the live analysis
        Report.head("C. Extreme sensor values")
        try {
            SpecEngine.reset()
            val ext = listOf(Double.NaN, Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY, -1e9, 1e9, 0.0, -40.0, 65535.0)
            for (pid in (0x04..0x5F) + listOf(-1)) for (v in ext) SpecEngine.feed(pid, v)
            showPage("Live"); act.pages["Live"]!!.refresh(); idle(300)
            Report.ok("NaN, ±Infinity and ±1e9 fed to every PID: live analysis did not crash")
        } catch (e: Throwable) { Report.bad("Extreme values crashed the live analysis", e) }
        textScan("after extreme values")
        SpecEngine.reset(); SpecEngine.resetBaseline()

        // D. GPS chaos
        Report.head("D. GPS chaos")
        Prefs.roadAssist = true; Prefs.mapAuto = false
        RoadAssist.installTile(RoadAssist.Tile(12.0, 77.0, 1500.0, System.currentTimeMillis(), listOf(
            RoadAssist.Way(91, "Test Road", "", "primary", 60, false, doubleArrayOf(12.0, 76.99, 12.0, 77.01))), emptyList()))
        val rnd = java.util.Random(3)
        val t0 = System.nanoTime(); var worst = 0L
        try {
            for (i in 0 until 1500) {
                val l = android.location.Location(if (i % 7 == 0) "network" else "gps").apply {
                    latitude = when (i % 50) { 0 -> 89.9999; 1 -> -89.9999; 2 -> 0.0; else -> 12.0 + rnd.nextGaussian() * 0.002 }
                    longitude = when (i % 50) { 3 -> 179.9999; 4 -> -180.0; else -> 77.0 + rnd.nextGaussian() * 0.002 }
                    if (i % 5 != 0) bearing = rnd.nextFloat() * 360
                    speed = (if (i % 97 == 0) 120f else rnd.nextFloat() * 35f)
                    accuracy = if (i % 9 == 0) 500f else 4f + rnd.nextFloat() * 20
                    time = System.currentTimeMillis()
                }
                val s = System.nanoTime(); RoadAssist.onLocation(l); worst = maxOf(worst, System.nanoTime() - s)
            }
            Report.ok("1500 random fixes (poles, 180°, 0/0, 500 m accuracy, 430 km/h, no bearing): no crash, ${"%.2f".format((System.nanoTime() - t0) / 1.5e9)} ms average, worst ${worst / 1_000_000} ms")
            if (worst / 1_000_000 > 400) Report.bad("A single GPS fix took ${worst / 1_000_000} ms (should be well under a second)")
        } catch (e: Throwable) { Report.bad("GPS chaos crashed the road assistant", e) }
        showPage("Road"); try { act.pages["Road"]!!.refresh(); Report.ok("Road page fine after GPS chaos") } catch (e: Throwable) { Report.bad("Road page crashed after GPS chaos", e) }
        var msg = ""
        RoadAssist.downloadWide(10) { msg = it }
        waitFor(5000) { msg.isNotEmpty() || RoadAssist.dlBusy }
        Report.ok("Download map with no network: '${msg.ifEmpty { "started" }}' (busy=${RoadAssist.dlBusy})")
        RoadAssist.cancelDownload(); waitFor(20_000) { !RoadAssist.dlBusy }
        RoadAssist.clearSaved(); Prefs.roadAssist = false

        // E. camera noise
        Report.head("E. Sign camera on noise and odd frames")
        try {
            var falseLim = 0; var maxMs = 0L
            for ((w, h) in listOf(1 to 1, 2 to 3, 17 to 9, 320 to 240, 240 to 320, 640 to 480)) for (k in 0 until 6) {
                val px = IntArray(w * h) { when (k) { 0 -> 0; 1 -> -1; 2 -> android.graphics.Color.RED; 3 -> android.graphics.Color.BLUE; else -> rnd.nextInt() or (0xFF shl 24) } }
                val s = System.nanoTime()
                val cs = SignVision.detect(px, w, h)
                for (c in cs) { if (SignVision.readLimit(px, w, h, c) != null) falseLim++; SignVision.fingerprint(px, w, h, c) }
                SignEngine.process(px, w, h)
                maxMs = maxOf(maxMs, (System.nanoTime() - s) / 1_000_000)
            }
            val nv = ByteArray(640 * 480 * 3 / 2) { rnd.nextInt().toByte() }
            for (rot in listOf(0, 90, 180, 270)) SignVision.fromNv21(nv, 640, 480, rot)
            if (falseLim == 0) Report.ok("No speed limit invented from blank, solid red/blue or random-noise frames") else Report.bad("$falseLim false speed limits from noise")
            if (maxMs < 1500) Report.ok("Slowest frame ${maxMs} ms on the test machine; tiny and odd frame sizes handled") else Report.bad("A frame took $maxMs ms")
        } catch (e: Throwable) { Report.bad("Sign vision crashed on odd input", e) }
        SignEngine.reset(); SignLib.entries.clear(); SignLib.save()

        // F. lifecycle on every page
        Report.head("F. Rotate, pause and resume on every page")
        var lc = 0
        for (k in act.pages.keys.toList()) {
            if (!showPage(k)) continue
            try {
                ctl.pause(); idle(100); ctl.resume(); idle(200)
                act.pages[act.current]?.refresh()
                lc++
            } catch (e: Throwable) { Report.bad("Pause/resume on '$k' crashed", e) }
        }
        Report.ok("Pause → resume survived on $lc pages")
        try {
            RuntimeEnvironment.setQualifiers("+land"); ctl.configurationChange(); idle(800)
            refreshAll("landscape")
            RuntimeEnvironment.setQualifiers("+port"); ctl.configurationChange(); idle(800)
            Report.ok("Rotation to landscape and back")
        } catch (e: Throwable) { Report.bad("Rotation crashed", e) }
        try { ctl.recreate(); idle(1500); act.pages[act.current]?.refresh(); Report.ok("Activity recreated (system kill) and restored") } catch (e: Throwable) { Report.bad("Recreate crashed", e) }

        // G. rapid navigation
        Report.head("G. 300 random page switches")
        val keys = act.pages.keys.toList()
        try {
            for (i in 0 until 300) { act.show(keys[rnd.nextInt(keys.size)]); idle(30); if (i % 3 == 0) act.pages[act.current]?.refresh() ; if (i % 25 == 0) @Suppress("DEPRECATION") act.onBackPressed() }
            Report.ok("300 rapid switches with back presses: no crash")
        } catch (e: Throwable) { Report.bad("Rapid navigation crashed", e) }

        // H. backup round trip
        Report.head("H. Backup and restore round trip")
        try {
            Prefs.mapRadiusKm = 100; Prefs.speedMargin = 7
            Prefs.roadFix = "{\"123\":45}"; Prefs.signLib = "[]"
            val bos = java.io.ByteArrayOutputStream(); Backup.write(app, bos)
            Prefs.mapRadiusKm = 10; Prefs.speedMargin = 2; Prefs.roadFix = "{}"
            val err = Backup.restore(app, java.io.ByteArrayInputStream(bos.toByteArray()))
            idle(500)
            if (Prefs.mapRadiusKm == 100 && Prefs.speedMargin == 7 && Prefs.roadFix.contains("45")) Report.ok("Backup ${bos.size() / 1024} KB restores settings and road corrections${err?.let { " ($it)" } ?: ""}")
            else {
                val zi = java.util.zip.ZipInputStream(java.io.ByteArrayInputStream(bos.toByteArray())); val names = ArrayList<String>(); var setJs = ""
                var e = zi.nextEntry; while (e != null) { names += e.name; if (e.name == "settings.json") setJs = String(zi.readBytes()); e = zi.nextEntry }
                val o = try { org.json.JSONObject(setJs).optJSONObject("car_obd") } catch (_: Exception) { null }
                Report.bad("Restore lost data: radius ${Prefs.mapRadiusKm}, margin ${Prefs.speedMargin}, fix ${Prefs.roadFix} ($err); zip=$names; saved radius=${o?.optJSONObject("mapRadiusKm")}, margin=${o?.optJSONObject("speedMargin")}, keys=${o?.length()}; sp now=${app.getSharedPreferences("car_obd", 0).all["mapRadiusKm"]}")
            }
            val badRes = Backup.restore(app, java.io.ByteArrayInputStream("not a zip".toByteArray()))
            Report.ok("Garbage backup file rejected safely: ${badRes ?: "no message"}")
        } catch (e: Throwable) { Report.bad("Backup round trip crashed", e) }
        try { relaunch(); Report.ok("Restarts after restore") } catch (e: Throwable) { Report.bad("Restart after restore crashed", e) }

        // I. text quality on every page
        Report.head("I. Text quality on every page")
        textScan("normal")

        // J. threads
        Report.head("J. Background threads")
        idle(1000)
        val thr1 = Thread.activeCount()
        if (thr1 - thr0 < 40) Report.ok("Thread count $thr0 → $thr1 after the whole run (no runaway threads)") else Report.bad("Thread count grew from $thr0 to $thr1")
        synchronized(workerErrors) { if (workerErrors.isEmpty()) Report.ok("No uncaught background exceptions") }
        Report.flush("Robustness")
    }
}

/** Large text on a small phone. */
@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "w320dp-h568dp-port", fontScale = 1.4f)
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class LargeTextTest : SimBase() {
    @Test
    fun largeText() {
        prep(); launch()
        Report.head("Every page at 140 % text size on a 320 dp phone")
        refreshAll("large text")
        var clipped = 0; val where = LinkedHashSet<String>()
        for (k in act.pages.keys.toList()) {
            if (!showPage(k)) continue
            val root = act.pages[k]!!.view
            root.measure(View.MeasureSpec.makeMeasureSpec(act.resources.displayMetrics.widthPixels, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED))
            for (v in allViews(root)) if (v is Button && v.width > 0 && v.layout != null && v.layout.lineCount > 0 && v.layout.getEllipsisCount(v.layout.lineCount - 1) > 0) { clipped++; where += "$k: '${v.text}'" }
        }
        if (clipped == 0) Report.ok("No button text cut off") else where.take(8).forEach { Report.info("Button text shortened at large size: $it") }
        for (k in listOf("Road", "Signs", "Live", "Dash", "Garage")) monkey(k, 15)
        Report.flush("Large text")
    }
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class VehicleClassTest : SimBase() {
    private fun at(lat: Double, lon: Double, hd: Float) {
        val l = android.location.Location("gps").apply { latitude = lat; longitude = lon; bearing = hd; speed = 20f; accuracy = 4f; time = System.currentTimeMillis() }
        RoadAssist.onLocation(l)
    }
    @Test
    fun classes() {
        prep(); launch()
        Report.head("Speed limit by vehicle type")
        if (Prefs.welcomed && Prefs.permsPrompted) Report.ok("Welcome screen and permission prompt are marked as shown after the first start") else Report.bad("First-run flags not set: welcomed=${Prefs.welcomed}, perms=${Prefs.permsPrompted}")
        Prefs.roadAssist = true; Prefs.mapAuto = false
        RoadAssist.clearSaved()
        RoadAssist.installTile(RoadAssist.Tile(10.0, 77.0, 3000.0, System.currentTimeMillis(), listOf(
            RoadAssist.Way(21, "Tagged", "", "primary", 100, false, doubleArrayOf(10.0, 76.99, 10.0, 77.01), 0, 70, 60),
            RoadAssist.Way(22, "Car only", "", "motorway", 100, false, doubleArrayOf(10.01, 76.99, 10.01, 77.01)),
            RoadAssist.Way(23, "Untagged", "", "primary", -1, false, doubleArrayOf(10.02, 76.99, 10.02, 77.01))
        ), emptyList()))
        val id = ObdManager.vehicle.id
        fun lim(la: Double, c: String): Int? { Prefs.setVehicleClass(id, c); RoadAssist.reloadUserData(); at(la, 77.0, 90f); return RoadAssist.info?.limit }
        val a = lim(10.0, "Car"); val b = lim(10.0, "Truck"); val d = lim(10.0, "Bus")
        if (a == 100 && b == 70 && d == 60) Report.ok("Road with truck and bus tags: car 100, truck 70, bus 60") else Report.bad("Tagged road gave car=$a truck=$b bus=$d")
        val c1 = lim(10.01, "Car"); val c2 = lim(10.01, "Truck")
        if (c1 == 100 && c2 == 80) Report.ok("Car-only 100 limit is capped to 80 for a truck") else Report.bad("Car-only road gave car=$c1 truck=$c2")
        val e1 = lim(10.02, "Car"); val e2 = lim(10.02, "Truck")
        if (e1 != null && e2 != null && e2 < e1) Report.ok("Estimated limit for a truck ($e2) is lower than for a car ($e1)") else Report.bad("Estimate car=$e1 truck=$e2")
        Prefs.setVehicleClass(id, "Car")
        showPage("Garage"); try { act.pages["Garage"]!!.refresh(); Report.ok("Garage renders") } catch (t: Throwable) { Report.bad("Garage crashed", t) }
        RoadAssist.clearSaved(); Prefs.roadAssist = false
        Report.flush("Vehicle class")
    }
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class WelcomeTest : SimBase() {
    @Test
    fun welcome() {
        val app = RuntimeEnvironment.getApplication()
        Prefs.init(app)
        Report.head("First-run Welcome page")
        // fresh install: nothing saved yet
        app.getSharedPreferences("car_obd", 0).edit().clear().commit()
        Prefs.initSetup()
        if (!Prefs.setupDone) Report.ok("Fresh install: setup guide is due") else Report.bad("Fresh install should show the setup guide")
        app.getSharedPreferences("car_obd", 0).edit().clear().putInt("consentV", 1).commit()
        Prefs.initSetup()
        if (Prefs.setupDone) Report.ok("Existing user (already accepted privacy text) is not shown the guide again") else Report.bad("Existing user would see the guide")
        prep(); launch()
        Prefs.setupDone = false
        showPage("Welcome")
        try { act.pages["Welcome"]!!.onShow(); act.pages["Welcome"]!!.refresh(); Report.ok("Welcome page renders") } catch (e: Throwable) { Report.bad("Welcome page crashed", e) }
        monkey("Welcome", 40)
        if (act.current == "Welcome") {
            Report.ok("Welcome page survives random taps")
        }
        // backup with offline map, restore into an empty map store
        Report.head("Backup includes offline maps")
        Prefs.roadAssist = true
        RoadAssist.clearSaved()
        RoadAssist.installTile(RoadAssist.Tile(10.0, 77.0, 12000.0, System.currentTimeMillis(), listOf(
            RoadAssist.Way(5, "Map Road", "NH9", "trunk", 80, false, doubleArrayOf(10.0, 76.99, 10.0, 77.01), 0, 60, -1)
        ), emptyList(), true))
        val bos = java.io.ByteArrayOutputStream(); Backup.write(app, bos)
        var hasMap = false
        java.util.zip.ZipInputStream(java.io.ByteArrayInputStream(bos.toByteArray())).use { z -> var e = z.nextEntry; while (e != null) { if (e.name == "maps/road_areas.json") hasMap = true; e = z.nextEntry } }
        if (hasMap) Report.ok("Backup file contains the offline map") else Report.bad("Offline map missing from the backup")
        RoadAssist.clearSaved()
        if (!RoadAssist.savedInfo().contains("wide")) Report.ok("Map store emptied before restore") else Report.bad("Map store not emptied")
        val err = Backup.restore(app, java.io.ByteArrayInputStream(bos.toByteArray()))
        if (RoadAssist.savedInfo().contains("wide highway") && Prefs.setupDone) Report.ok("Restore brings the offline map back and ends the first-run guide (${RoadAssist.savedInfo()})") else Report.bad("Map not restored: ${RoadAssist.savedInfo()} ($err), setupDone=${Prefs.setupDone}")
        // same-version backup file written to a real file, then restored twice from its Uri
        Report.head("Backup file round trip (same version)")
        try {
            val bf = java.io.File(app.cacheDir, "same_version.carobd")
            val u = android.net.Uri.fromFile(bf)
            val e1 = Backup.toUri(app, u, "test")
            if (e1 == null && bf.length() > 100) Report.ok("Backup written and read back (${bf.length()} bytes)") else Report.bad("Backup write failed: $e1")
            val r1 = Backup.restoreUri(app, u)
            if (r1 == null) Report.ok("Restore from the same backup file works") else Report.bad("Restore of own backup failed: $r1")
            val r2 = Backup.restoreUri(app, u)
            if (r2 == null) Report.ok("Restoring the same file a second time works") else Report.bad("Second restore failed: $r2")
            val empty = java.io.File(app.cacheDir, "empty.carobd"); empty.writeBytes(ByteArray(0))
            val r3 = Backup.restoreUri(app, android.net.Uri.fromFile(empty))
            if (r3 != null && r3.contains("empty")) Report.ok("Empty file gives a clear message") else Report.bad("Empty file message: $r3")
            val r4 = Backup.restoreUri(app, android.net.Uri.fromFile(java.io.File(app.cacheDir, "missing.carobd")))
            if (r4 != null) Report.ok("Missing file gives a message: ${r4.take(60)}") else Report.bad("Missing file not reported")
        } catch (e: Throwable) { Report.bad("Backup round trip crashed", e) }
        // a backup from an older version: odd value types and no maps
        val old = java.io.ByteArrayOutputStream()
        java.util.zip.ZipOutputStream(old).use { z ->
            z.putNextEntry(java.util.zip.ZipEntry("settings.json"))
            z.write("""{"car_obd":{"speedMargin":{"t":"s","v":"oops"},"unitDist":{"t":"zzz"},"mapAuto":{"t":"b","v":false},"junk":5}}""".toByteArray()); z.closeEntry()
        }
        val e2 = Backup.restore(app, java.io.ByteArrayInputStream(old.toByteArray()))
        if (e2 == null && !Prefs.mapAuto) Report.ok("Older/odd backup restores what it can without failing") else Report.bad("Older backup restore: $e2, mapAuto=${Prefs.mapAuto}")
        RoadAssist.clearSaved(); Prefs.roadAssist = false
        Report.flush("Welcome")
    }
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class DriveLogTest : SimBase() {
    @Test
    fun driveLog() {
        prep(); launch()
        Report.head("Drive report")
        Prefs.roadAssist = true; Prefs.mapAuto = false
        RoadAssist.clearSaved()
        RoadAssist.installTile(RoadAssist.Tile(10.0, 77.0, 3000.0, System.currentTimeMillis(), listOf(
            RoadAssist.Way(31, "Report Road", "SH1", "primary", 60, false, doubleArrayOf(10.0, 76.99, 10.0, 77.01))), emptyList()))
        DriveLog.start()
        for (i in 0 until 3) {
            val l = android.location.Location("gps").apply { latitude = 10.0; longitude = 76.995 + i * 0.001; bearing = 90f; speed = 15f; accuracy = 6f; time = System.currentTimeMillis() }
            RoadAssist.onLocation(l); Thread.sleep(1100)
        }
        DriveLog.mark()
        val txt = DriveLog.stop()
        if (txt != null && txt.contains("Drive report") && txt.contains("Report Road") && txt.contains("MARK") && txt.contains("Rows")) Report.ok("Drive report has summary, matched road, marker and rows") else Report.bad("Drive report incomplete: ${txt?.take(300)}")
        if (txt != null && Regex("Road matched: (\\d+)%").find(txt)?.groupValues?.get(1)?.toInt() ?: 0 >= 60) Report.ok("Report shows the road was matched") else Report.bad("Matched percentage low: ${txt?.take(400)}")
        showPage("Road")
        try { act.pages["Road"]!!.onShow(); act.pages["Road"]!!.refresh(); Report.ok("Road page renders with the drive report button") } catch (e: Throwable) { Report.bad("Road page crashed", e) }
        monkey("Road", 30)
        RoadAssist.clearSaved(); Prefs.roadAssist = false
        Report.flush("Drive report")
    }
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class SignNetTest : SimBase() {
    private class Vec(val n: Int, val img: Array<FloatArray>, val y: IntArray, val ref: Array<FloatArray>)

    private fun vectors(): Vec {
        val b = java.nio.ByteBuffer.wrap(javaClass.classLoader!!.getResourceAsStream("signnet_vectors.bin")!!.readBytes()).order(java.nio.ByteOrder.LITTLE_ENDIAN)
        val n = b.int
        val raw = ByteArray(n * 3072); b.get(raw)
        val ys = ByteArray(n); b.get(ys)
        val img = Array(n) { i -> FloatArray(3072).also { f ->
            for (p in 0 until 1024) for (c in 0 until 3) f[c * 1024 + p] = (raw[i * 3072 + p * 3 + c].toInt() and 0xFF) / 255f } }
        val ref = Array(n) { FloatArray(44) { b.float } }
        return Vec(n, img, IntArray(n) { ys[it].toInt() and 0xFF }, ref)
    }

    @Test
    fun signNet() {
        prep(); launch()
        Report.head("Standard sign recogniser")
        val ctx = org.robolectric.RuntimeEnvironment.getApplication()
        if (SignNet.load(ctx)) Report.ok("Model loads from the app (offline, no network)") else { Report.bad("Model did not load: ${SignNet.error}"); Report.flush("Standard sign recogniser"); return }
        val v = vectors()
        var right = 0; var maxDiff = 0f
        for (i in 0 until v.n) {
            val p = SignNet.forward(v.img[i])
            var best = 0; for (k in 1 until 44) if (p[k] > p[best]) best = k
            if (best == v.y[i]) right++
            for (k in 0 until 44) maxDiff = maxOf(maxDiff, Math.abs(p[k] - v.ref[i][k]))
        }
        if (maxDiff < 0.02f) Report.ok("Kotlin runner matches the trained network (largest difference %.4f over %d pictures)".format(maxDiff, v.n)) else Report.bad("Kotlin runner differs from the trained network by %.3f".format(maxDiff))
        val acc = right * 100.0 / v.n
        if (acc >= 94.0) Report.ok("Recognises %d of %d held-out German sign pictures (%.1f%%)".format(right, v.n, acc)) else Report.bad("Only %d of %d correct (%.1f%%)".format(right, v.n, acc))
        val bg = FloatArray(3072) { 0.4f + 0.2f * ((it * 7919) % 13) / 13f }
        val pb = SignNet.forward(bg)
        var bb = 0; for (k in 1 until 44) if (pb[k] > pb[bb]) bb = k
        if (bb == 43 || pb[bb] < 0.9f) Report.ok("Plain background is not taken for a sign") else Report.bad("Background read as ${SignNet.KB[bb].name} (%.2f)".format(pb[bb]))

        // scene test: pictures enlarged and placed on a road-like background, through the whole engine
        SignLib.load(true); SignLib.entries.clear(); SignLib.save()
        var found = 0; var tried = 0
        val want = listOf(14, 17, 13, 27, 28, 25, 11, 18)
        for (cls in want) {
            val idx = (0 until v.n).firstOrNull { v.y[it] == cls } ?: continue
            tried++
            val small = android.graphics.Bitmap.createBitmap(32, 32, android.graphics.Bitmap.Config.ARGB_8888)
            val sp = IntArray(1024) { p -> android.graphics.Color.rgb((v.img[idx][p] * 255).toInt(), (v.img[idx][1024 + p] * 255).toInt(), (v.img[idx][2048 + p] * 255).toInt()) }
            small.setPixels(sp, 0, 32, 0, 0, 32, 32)
            val big = android.graphics.Bitmap.createScaledBitmap(small, 72, 72, true)
            val bm = android.graphics.Bitmap.createBitmap(320, 240, android.graphics.Bitmap.Config.ARGB_8888)
            val cv = android.graphics.Canvas(bm); cv.drawColor(android.graphics.Color.rgb(96, 110, 100)); cv.drawBitmap(big, 150f, 80f, null)
            val px = IntArray(320 * 240); bm.getPixels(px, 0, 320, 0, 0, 320, 240)
            SignEngine.reset()
            for (i in 0 until 6) SignEngine.process(px, 320, 240)
            if (SignEngine.recent.any { it.name == SignNet.KB[cls].name }) found++
            else {
                val cs = SignNet.propose(px, 320, 240)
                val d = cs.joinToString { c -> val p = SignNet.forward(SignNet.crop(px, 320, 240, c, 1.0)); var b = 0; for (k in 1 until 44) if (p[k] > p[b]) b = k; "k${c.kind}@${c.x},${c.y} ${c.w}x${c.h}->${b}:%.2f".format(p[b]) }
                Report.info("Scene ${SignNet.KB[cls].name}: ${cs.size} candidate(s) [$d] dets=${SignEngine.dets.size} seen=${SignEngine.recent.map { it.name }}")
            }
        }
        if (tried > 0 && found * 2 >= tried) Report.ok("Whole camera path found $found of $tried standard signs in a synthetic scene (stop, no entry, yield, school and others)") else Report.bad("Scene test found only $found of $tried standard signs")
        Report.info("Scene test uses enlarged 32x32 pictures, so real camera results will be lower; glare, night and angle reduce them")

        // sign map: seen on two separate passes becomes a confirmed warning
        Prefs.signMap = "[]"; SignMap.reload()
        RoadAssist.lat = 12.9000; RoadAssist.lon = 77.6000; RoadAssist.speedKmh = 40.0; RoadAssist.heading = 90f; RoadAssist.lastFix = System.currentTimeMillis()
        val stop = SignNet.KB[14]
        SignMap.observe(stop, 1_000_000L)
        if (SignMap.count() == 1 && SignMap.confirmedCount() == 0) Report.ok("First sighting is saved but not yet trusted") else Report.bad("First sighting: ${SignMap.count()} / ${SignMap.confirmedCount()}")
        RoadAssist.lastFix = System.currentTimeMillis()
        SignMap.observe(stop, 1_000_000L + 400_000L)
        if (SignMap.count() == 1 && SignMap.confirmedCount() == 1) Report.ok("Second pass merges into one confirmed sign") else Report.bad("Second pass: ${SignMap.count()} / ${SignMap.confirmedCount()}")
        val hz = SignMap.hazards(12.9000, 77.6000)
        if (hz.size == 1 && hz[0].kind == "sign" && hz[0].label.isNotEmpty()) Report.ok("Confirmed sign becomes a road warning: ${hz[0].label}") else Report.bad("Hazards from sign map: ${hz.size}")
        if (SignMap.hazards(13.5, 77.6).isEmpty()) Report.ok("Far-away signs are not warned about") else Report.bad("Far sign leaked into hazards")
        SignMap.clear()
        if (SignMap.count() == 0) Report.ok("Sign map can be cleared") else Report.bad("Clear failed")

        showPage("Signs")
        try { act.pages["Signs"]!!.refresh(); Report.ok("Sign page renders with the standard sign option") } catch (t: Throwable) { Report.bad("Sign page crashed", t) }
        SignLib.entries.clear(); SignLib.save(); SignEngine.reset()
        Report.flush("Standard sign recogniser")
    }
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class AdasTest : SimBase() {
    private fun road(shift: Int = 0, car: Int = 0, night: Boolean = false, shadowOnly: Int = 0): Triple<IntArray, Int, Int> {
        val w = 320; val h = 240
        val bm = android.graphics.Bitmap.createBitmap(w, h, android.graphics.Bitmap.Config.ARGB_8888)
        val c = android.graphics.Canvas(bm)
        val p = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)
        c.drawColor(if (night) android.graphics.Color.rgb(8, 10, 14) else android.graphics.Color.rgb(150, 180, 220))
        p.color = if (night) android.graphics.Color.rgb(30, 32, 36) else android.graphics.Color.rgb(100, 100, 104)
        val rp = android.graphics.Path().apply { moveTo(160f + shift, 110f); lineTo(330f, 240f); lineTo(-10f, 240f); close() }
        c.drawPath(rp, p)
        p.color = android.graphics.Color.rgb(235, 235, 235); p.style = android.graphics.Paint.Style.STROKE; p.strokeWidth = 5f
        if (!night) { c.drawLine(160f + shift, 110f, 70f + shift, 215f, p); c.drawLine(160f + shift, 110f, 250f + shift, 215f, p) }
        else { p.color = android.graphics.Color.rgb(150, 150, 150); c.drawLine(160f + shift, 110f, 70f + shift, 215f, p); c.drawLine(160f + shift, 110f, 250f + shift, 215f, p) }
        p.style = android.graphics.Paint.Style.FILL
        if (car > 0) {
            val cw = car; val cx = 160 + shift; val bottom = 190 - (60 - car).coerceAtLeast(0) / 2
            if (!night) {
                p.color = android.graphics.Color.rgb(15, 15, 18); c.drawRect(cx - cw / 2f - 2, bottom.toFloat(), cx + cw / 2f + 2, bottom + 6f, p)
                // back of a car: body, rear window, two tail lights, number plate, bumper
                val l = cx - cw / 2f; val r = cx + cw / 2f; val b = bottom.toFloat()
                p.color = android.graphics.Color.rgb(200, 200, 205); c.drawRect(l, b - cw * 0.7f, r, b, p)
                p.color = android.graphics.Color.rgb(40, 45, 55); c.drawRect(cx - cw * 0.36f, b - cw * 0.64f, cx + cw * 0.36f, b - cw * 0.42f, p)
                p.color = android.graphics.Color.rgb(225, 30, 30); c.drawRect(l, b - cw * 0.36f, l + cw * 0.16f, b - cw * 0.27f, p); c.drawRect(r - cw * 0.16f, b - cw * 0.36f, r, b - cw * 0.27f, p)
                p.color = android.graphics.Color.rgb(245, 245, 240); c.drawRect(cx - cw * 0.15f, b - cw * 0.21f, cx + cw * 0.15f, b - cw * 0.12f, p)
                p.color = android.graphics.Color.rgb(50, 50, 55); c.drawRect(l, b - cw * 0.08f, r, b, p)
            } else {
                p.color = android.graphics.Color.rgb(255, 30, 30)
                c.drawRect(cx - cw / 2f, bottom - 10f, cx - cw / 2f + cw * 0.18f, bottom - 4f, p); c.drawRect(cx + cw / 2f - cw * 0.18f, bottom - 10f, cx + cw / 2f, bottom - 4f, p)
            }
        }
        if (shadowOnly > 0) {   // a dark patch on the road (tree shadow, wet tar) – no car above it
            p.color = android.graphics.Color.rgb(15, 15, 18); c.drawRect(160f - shadowOnly / 2f, 184f, 160f + shadowOnly / 2f, 192f, p)
        }
        val px = IntArray(w * h); bm.getPixels(px, 0, w, 0, 0, w, h)
        return Triple(px, w, h)
    }

    /** Lane picture with chosen road/line colours, optional dashed lines, a hidden side and road noise. */
    private fun laneRoad(roadC: Int, leftC: Int?, rightC: Int?, dashed: Boolean = false, noise: Int = 0, shift: Int = 0): IntArray {
        val w = 320; val h = 240
        val bm = android.graphics.Bitmap.createBitmap(w, h, android.graphics.Bitmap.Config.ARGB_8888)
        val c = android.graphics.Canvas(bm); val p = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)
        c.drawColor(android.graphics.Color.rgb(150, 180, 220))
        p.color = roadC
        c.drawPath(android.graphics.Path().apply { moveTo(160f + shift, 110f); lineTo(330f, 240f); lineTo(-10f, 240f); close() }, p)
        p.style = android.graphics.Paint.Style.STROKE; p.strokeWidth = 5f
        if (dashed) p.pathEffect = android.graphics.DashPathEffect(floatArrayOf(18f, 14f), 0f)
        if (leftC != null) { p.color = leftC; c.drawLine(160f + shift, 110f, 70f + shift, 215f, p) }
        if (rightC != null) { p.color = rightC; c.drawLine(160f + shift, 110f, 250f + shift, 215f, p) }
        val px = IntArray(w * h); bm.getPixels(px, 0, w, 0, 0, w, h)
        if (noise > 0) {
            val r = java.util.Random(3)
            for (i in px.indices) {
                val n = r.nextInt(noise * 2 + 1) - noise
                val q = px[i]
                val rr = ((q shr 16 and 0xFF) + n).coerceIn(0, 255)
                val gg = ((q shr 8 and 0xFF) + n).coerceIn(0, 255)
                val bb = ((q and 0xFF) + n).coerceIn(0, 255)
                px[i] = (0xFF shl 24) or (rr shl 16) or (gg shl 8) or bb
            }
        }
        return px
    }

    /** Motorway: dashed lane lines next to the car, continuous heavy edge lines (kerb, guard rail) further out. */
    private fun motorway(shift: Int = 0, phase: Float = 0f): IntArray {
        val w = 320; val h = 240
        val bm = android.graphics.Bitmap.createBitmap(w, h, android.graphics.Bitmap.Config.ARGB_8888)
        val c = android.graphics.Canvas(bm); val p = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)
        c.drawColor(android.graphics.Color.rgb(150, 180, 220))
        p.color = android.graphics.Color.rgb(100, 100, 104)
        c.drawPath(android.graphics.Path().apply { moveTo(160f + shift, 110f); lineTo(400f, 240f); lineTo(-80f, 240f); close() }, p)
        p.style = android.graphics.Paint.Style.STROKE
        val wh = android.graphics.Color.rgb(235, 235, 235)
        // continuous outer lines
        p.color = wh; p.strokeWidth = 6f
        c.drawLine(160f + shift, 110f, 10f + shift, 215f, p); c.drawLine(160f + shift, 110f, 310f + shift, 215f, p)
        // dashed inner lines
        p.strokeWidth = 5f; p.pathEffect = android.graphics.DashPathEffect(floatArrayOf(14f, 22f), phase)
        c.drawLine(160f + shift, 110f, 90f + shift, 215f, p); c.drawLine(160f + shift, 110f, 230f + shift, 215f, p)
        val px = IntArray(w * h); bm.getPixels(px, 0, w, 0, 0, w, h)
        return px
    }

    @Test
    fun laneHardCases() {
        prep(); launch()
        Report.head("Lane detection: hard cases")
        Prefs.adasHood = 86; Prefs.adasLane = true; Prefs.signSpeak = false
        val g = android.graphics.Color.rgb(100, 100, 104); val wh = android.graphics.Color.rgb(235, 235, 235)
        @Suppress("UNUSED_PARAMETER") fun run(name: String, px: IntArray, frames: Int = 4, expectPartial: Boolean = false) {
            Adas.reset(); Adas.hfovDeg = 60.0
            for (i in 0 until frames) Adas.process(px, 320, 240)
            val ln = Adas.lane
            if (ln != null && Math.abs((ln.xl + ln.xr) / 2 - 160) < 22 && ln.xr - ln.xl > 100) Report.ok("$name: lane found (left ${ln.xl.toInt()}, right ${ln.xr.toInt()})")
            else Report.bad("$name: lane not found or wrong (${ln?.xl}, ${ln?.xr})")
        }
        run("Faint worn lines", laneRoad(g, android.graphics.Color.rgb(135, 135, 140), android.graphics.Color.rgb(135, 135, 140)))
        run("Yellow lines", laneRoad(g, android.graphics.Color.rgb(230, 190, 40), android.graphics.Color.rgb(230, 190, 40)))
        run("Dusk (dark road, dim lines)", laneRoad(android.graphics.Color.rgb(35, 36, 40), android.graphics.Color.rgb(95, 95, 100), android.graphics.Color.rgb(95, 95, 100)))
        run("Light concrete road", laneRoad(android.graphics.Color.rgb(170, 170, 172), android.graphics.Color.rgb(250, 250, 250), android.graphics.Color.rgb(250, 250, 250)))
        run("Rough asphalt (noise)", laneRoad(g, wh, wh, noise = 18))
        run("Dashed lines", laneRoad(g, wh, wh, dashed = true), frames = 6)
        // one line hidden: the lane is kept from the earlier frames
        Adas.reset(); Adas.hfovDeg = 60.0
        val both = laneRoad(g, wh, wh); val onlyL = laneRoad(g, wh, null)
        for (i in 0 until 3) Adas.process(both, 320, 240)
        for (i in 0 until 2) Adas.process(onlyL, 320, 240)
        val h1 = Adas.lane
        if (h1 != null && h1.xr - h1.xl > 100) Report.ok("One line hidden: lane kept (right line follows the left)") else Report.bad("Lane lost when one line is hidden")
        for (i in 0 until 10) Adas.process(laneRoad(g, null, null), 320, 240)
        if (Adas.lane == null) Report.ok("No lines for a while: lane is dropped, no stale lane") else Report.bad("Stale lane kept without any line")
        // empty road with no markings
        Adas.reset(); for (i in 0 until 4) Adas.process(laneRoad(g, null, null, noise = 10), 320, 240)
        if (Adas.lane == null && Adas.departing == 0) Report.ok("Unmarked road: no lane and no departure warning") else Report.bad("Phantom lane on an unmarked road")
        // steady frames should not wobble
        Adas.reset(); val px = laneRoad(g, wh, wh, noise = 12); val xs = ArrayList<Float>()
        for (i in 0 until 8) { Adas.process(px, 320, 240); Adas.lane?.let { xs += it.xl } }
        if (xs.size >= 6 && (xs.max() - xs.min()) < 6f) Report.ok("Lane position is steady between frames (spread %.1f px)".format(xs.max() - xs.min())) else Report.bad("Lane jitters: ${xs.map { it.toInt() }}")
        // motorway: the lane is between the dashed lines, not the heavy outer edge lines; dashes move from picture to picture
        Adas.reset(); Adas.hfovDeg = 60.0
        for (i in 0 until 6) Adas.process(motorway(phase = i * 9f), 320, 240)
        val mw = Adas.lane
        if (mw != null && mw.xr - mw.xl in 95f..140f && Math.abs((mw.xl + mw.xr) / 2 - 160) < 20) Report.ok("Motorway: lane between the dashed lines (left ${mw.xl.toInt()}, right ${mw.xr.toInt()}), outer edge lines ignored")
        else Report.bad("Motorway: wrong lane (${mw?.xl}, ${mw?.xr}); expected about 102 to 218")
        for (i in 0 until 14) Adas.process(motorway(shift = 20 + i * 3, phase = i * 9f), 320, 240)   // drifting gradually
        if (Adas.departing > 0 || Adas.departing < 0) Report.ok("Motorway: drifting flagged") else Report.bad("Motorway: drift not flagged (offset %.2f)".format(Adas.offset))
        // only the left line is visible from the start: still tracked, and drifting is flagged
        Adas.reset(); for (i in 0 until 3) Adas.process(laneRoad(g, wh, null), 320, 240)
        val one = Adas.lane
        if (one != null && one.partial) Report.ok("Only one line visible: lane assumed from it") else Report.bad("Single line not used (lane=${one != null})")
        for (i in 0 until 8) Adas.process(laneRoad(g, wh, null, shift = 60), 320, 240)
        if (Adas.departing != 0) Report.ok("Drifting flagged with a single visible line") else Report.bad("Drift not flagged with one line (offset %.2f)".format(Adas.offset))
        // slow drift (about 3 px per frame) must not be absorbed by the centre calibration
        Adas.reset(); for (i in 0 until 6) Adas.process(laneRoad(g, wh, wh), 320, 240)
        for (i in 0..40) Adas.process(laneRoad(g, wh, wh, shift = i * 2), 320, 240)
        if (Adas.departing != 0) Report.ok("Slow drift is flagged (offset %.2f)".format(Adas.offset)) else Report.bad("Slow drift missed (offset %.2f)".format(Adas.offset))
        // drifting is still flagged with the new detector
        Adas.reset(); for (i in 0 until 3) Adas.process(laneRoad(g, wh, wh), 320, 240)
        for (i in 0 until 5) Adas.process(laneRoad(g, wh, wh, shift = 60), 320, 240)
        if (Adas.departing != 0) Report.ok("Drift still flagged") else Report.bad("Drift not flagged (offset %.2f)".format(Adas.offset))
    }

    @Test
    fun adas() {
        prep(); launch()
        Report.head("Driver assist (lane, vehicle, distance)")
        Prefs.adasHood = 86; Prefs.adasLane = true; Prefs.adasFcw = true; Prefs.signSpeak = false
        Adas.reset(); Adas.hfovDeg = 60.0
        val (p0, w, h) = road()
        for (i in 0 until 3) Adas.process(p0, w, h)
        val ln = Adas.lane
        if (ln != null) Report.ok("Lane lines found (left ${ln.xl.toInt()}, right ${ln.xr.toInt()} at the bottom)") else Report.bad("No lane found on a clear synthetic road")
        if (Adas.departing == 0) Report.ok("Centred in the lane: no departure warning") else Report.bad("False departure warning while centred (${Adas.departing}, offset %.2f)".format(Adas.offset))
        val (p1, _, _) = road(shift = 60)
        for (i in 0 until 5) Adas.process(p1, w, h)
        if (Adas.departing != 0) Report.ok("Drifting is flagged (offset %.2f, direction ${Adas.departing})".format(Adas.offset)) else Report.bad("Drift of 60 px not flagged (offset %.2f, lane=${Adas.lane != null})".format(Adas.offset))
        Adas.reset()
        val (p2, _, _) = road(car = 50)
        for (i in 0 until 3) Adas.process(p2, w, h)
        val v = Adas.veh
        if (v != null && Math.abs((v.x + v.w / 2) - 160) < 25) Report.ok("Vehicle ahead found, about %.1f m (box width ${v.w}px)".format(v.dist)) else Report.bad("Vehicle ahead not found (veh=${v?.x},${v?.w})")
        val (pn, _, _) = road(car = 50, night = true)
        Adas.reset()
        for (i in 0 until 3) Adas.process(pn, w, h)
        if (Adas.veh != null && Adas.veh!!.night) Report.ok("Vehicle ahead found at night from its red lights, about %.1f m".format(Adas.veh!!.dist)) else Report.bad("Night vehicle not found")
        // nearer vehicle gives a shorter distance
        val (pf, _, _) = road(car = 30)
        Adas.reset(); for (i in 0 until 3) Adas.process(pf, w, h)
        val far = Adas.veh?.dist ?: 0.0
        Adas.reset(); for (i in 0 until 3) Adas.process(p2, w, h)
        val near = Adas.veh?.dist ?: 0.0
        if (far > near && near > 0) Report.ok("Smaller car in the picture reads farther (%.1f m vs %.1f m)".format(far, near)) else Report.bad("Distance ordering wrong: far=$far near=$near")
        // empty road
        Adas.reset(); for (i in 0 until 4) Adas.process(p0, w, h)
        if (Adas.veh == null && Adas.level == 0) Report.ok("Empty road: no vehicle and no warning") else Report.bad("Phantom vehicle on empty road")
        // closing in: simulate shrinking distance with own speed
        Adas.reset(); RoadAssist.speedKmh = 60.0
        val t0 = System.currentTimeMillis()
        var seen2 = false
        for ((i, cw) in listOf(30, 36, 42, 50, 60, 72).withIndex()) { val (pp, _, _) = road(car = cw); Adas.process(pp, w, h, t0 + i * 450L); if (Adas.level >= 1) seen2 = true }
        if (seen2) Report.ok("Closing in fast on a vehicle raises a warning (level ${Adas.level}, ttc %.1f s)".format(Adas.ttc)) else Report.bad("No warning while closing (ttc %.1f, dist %.1f)".format(Adas.ttc, Adas.veh?.dist ?: -1.0))
        RoadAssist.speedKmh = 0.0
        // shape check: a dark patch on the road is not a vehicle
        Report.head("Vehicle shape and 'vehicle ahead moving'")
        Adas.reset(); var phantom = false
        for (i in 0 until 6) { val (ps, _, _) = road(shadowOnly = 50 + (i % 2) * 4); Adas.process(ps, w, h); if (Adas.veh != null) phantom = true }
        if (!phantom) Report.ok("Dark shadow patch on the road is not taken for a vehicle") else Report.bad("Shadow patch accepted as a vehicle")
        Adas.reset(); for (i in 0 until 4) Adas.process(p2, w, h)
        val sc = Adas.veh?.score ?: 0.0
        if (Adas.veh != null && sc >= Adas.SHAPE_MIN) Report.ok("Back of a car recognised by its shape (score %.2f: symmetry, edges, tail lights)".format(sc)) else Report.bad("Car shape not recognised (score %.2f)".format(sc))
        // vehicle ahead moving while we wait
        Prefs.adasLight = true; Perception.reset(); Adas.reset(); RoadAssist.speedKmh = 0.0
        var tt = 1_000_000L
        val stay = road(car = 60).first
        for (i in 0 until 10) { Adas.process(stay, w, h, tt); tt += 200 }
        val falseGo = Perception.started
        for (cw in listOf(50, 44, 38, 33, 29, 26)) { Adas.process(road(car = cw).first, w, h, tt); tt += 200 }
        if (!falseGo && Perception.started) Report.ok("'Vehicle ahead moving' only when the car in front really drives away") else Report.bad("Vehicle-moving wrong: before=$falseGo after=${Perception.started}")
        Perception.reset(); Adas.reset(); var go2 = false
        for (i in 0 until 12) { Adas.process(road(shadowOnly = 50 + (i % 3) * 6).first, w, h, tt); tt += 200; if (Perception.started) go2 = true }
        if (!go2) Report.ok("No 'vehicle ahead moving' from a shadow or a flickering patch") else Report.bad("Vehicle-moving fired without a vehicle")
        Perception.reset(); Adas.reset()
        Report.info("Synthetic scenes only: real roads, glare, rain, faded lines and trucks will give lower accuracy.")
        // icons + page
        var icons = 0
        val bm = android.graphics.Bitmap.createBitmap(120, 120, android.graphics.Bitmap.Config.ARGB_8888)
        val cv = android.graphics.Canvas(bm)
        for (s in SignNet.KB) { try { SignIcon.draw(cv, s, 60f, 60f, 40f); icons++ } catch (t: Throwable) { Report.bad("Icon ${s.name} failed", t) } }
        if (icons == SignNet.KB.size) Report.ok("Icons drawn for all $icons standard signs")
        SignEngine.reset()
        showPage("Vision")
        try { act.pages["Vision"]!!.refresh(); Report.ok("Drive vision page renders (full screen, landscape)") } catch (t: Throwable) { Report.bad("Vision page crashed", t) }
        act.pages["Vision"]!!.onHide()
        Report.flush("Driver assist")
    }
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class SignStressTest : SimBase() {
    private lateinit var imgs: Array<IntArray>
    private lateinit var ys: IntArray

    private fun loadVectors() {
        val b = java.nio.ByteBuffer.wrap(javaClass.classLoader!!.getResourceAsStream("signnet_vectors.bin")!!.readBytes()).order(java.nio.ByteOrder.LITTLE_ENDIAN)
        val n = b.int
        val raw = ByteArray(n * 3072); b.get(raw)
        val y = ByteArray(n); b.get(y)
        imgs = Array(n) { i -> IntArray(1024) { p -> val o = i * 3072 + p * 3; android.graphics.Color.rgb(raw[o].toInt() and 0xFF, raw[o + 1].toInt() and 0xFF, raw[o + 2].toInt() and 0xFF) } }
        ys = IntArray(n) { y[it].toInt() and 0xFF }
    }

    private fun signBitmap(i: Int, size: Int, blur: Boolean): android.graphics.Bitmap {
        val small = android.graphics.Bitmap.createBitmap(32, 32, android.graphics.Bitmap.Config.ARGB_8888)
        small.setPixels(imgs[i], 0, 32, 0, 0, 32, 32)
        return if (blur) android.graphics.Bitmap.createScaledBitmap(android.graphics.Bitmap.createScaledBitmap(small, 16, 16, true), size, size, true)
        else android.graphics.Bitmap.createScaledBitmap(small, size, size, true)
    }

    /** A road-like 320x240 picture with signs drawn in; returns pixels. */
    private fun scene(signs: List<Triple<Int, Int, Pair<Float, Float>>>, bright: Float = 1f, rotDeg: Float = 0f, noise: Int = 0, blur: Boolean = false, seed: Int = 1): IntArray {
        val bm = android.graphics.Bitmap.createBitmap(320, 240, android.graphics.Bitmap.Config.ARGB_8888)
        val c = android.graphics.Canvas(bm)
        c.drawColor(android.graphics.Color.rgb(150, 175, 205))
        val p = android.graphics.Paint()
        p.color = android.graphics.Color.rgb(95, 100, 92); c.drawRect(0f, 120f, 320f, 240f, p)
        p.color = android.graphics.Color.rgb(70, 110, 60); c.drawRect(0f, 100f, 320f, 125f, p)
        for ((i, size, pos) in signs) {
            c.save(); c.rotate(rotDeg, pos.first + size / 2f, pos.second + size / 2f)
            c.drawBitmap(signBitmap(i, size, blur), pos.first, pos.second, null); c.restore()
        }
        val px = IntArray(320 * 240); bm.getPixels(px, 0, 320, 0, 0, 320, 240)
        val r = java.util.Random(seed.toLong())
        if (bright != 1f || noise > 0) for (k in px.indices) {
            val q = px[k]
            fun ch(v: Int) = ((v * bright) + if (noise > 0) r.nextInt(noise * 2 + 1) - noise else 0).toInt().coerceIn(0, 255)
            px[k] = android.graphics.Color.rgb(ch(q shr 16 and 0xFF), ch(q shr 8 and 0xFF), ch(q and 0xFF))
        }
        return px
    }

    private fun seen(px: IntArray, cls: Int): Boolean {
        SignEngine.reset()
        for (k in 0 until 6) SignEngine.process(px, 320, 240)
        return SignEngine.recent.any { it.id == cls }
    }

    @Test
    fun stress() {
        prep(); launch()
        Report.head("Sign camera stress test")
        val ctx = org.robolectric.RuntimeEnvironment.getApplication()
        if (!SignNet.load(ctx)) { Report.bad("Model did not load"); Report.flush("Sign camera stress test"); return }
        loadVectors()
        Prefs.signBuiltin = true; Prefs.signSpeak = false
        SignLib.load(true); SignLib.entries.clear(); SignLib.save()

        // 1. crash fuzzing: odd sizes and random pictures through every stage
        var crashes = 0
        val rnd = java.util.Random(42)
        val sizes = listOf(1 to 1, 8 to 6, 15 to 15, 31 to 31, 32 to 32, 64 to 48, 100 to 33, 320 to 240, 240 to 320, 480 to 360)
        for (k in 0 until 200) {
            val (w, h) = sizes[k % sizes.size]
            val px = IntArray(w * h)
            when (k % 4) {
                0 -> for (i in px.indices) px[i] = rnd.nextInt() or (0xFF shl 24)
                1 -> px.fill(android.graphics.Color.BLACK)
                2 -> px.fill(android.graphics.Color.WHITE)
                else -> for (i in px.indices) px[i] = if ((i / max(1, w / 7) + i / max(1, w * h / 9)) % 3 == 0) android.graphics.Color.RED else android.graphics.Color.rgb(20, 60, 200)
            }
            try { SignEngine.process(px, w, h); Adas.process(px, w, h); SignVision.detect(px, w, h); SignNet.propose(px, w, h) } catch (t: Throwable) { crashes++; if (crashes <= 2) Report.bad("Crash on ${w}x$h picture type ${k % 4}", t) }
        }
        if (crashes == 0) Report.ok("200 odd and random pictures (1x1 up to 480x360, noise, black, white, colour blocks): no crash")

        // 2. NV21 camera conversion, all rotations
        try {
            val w = 320; val h = 240; val nv = ByteArray(w * h * 3 / 2) { (it % 251).toByte() }
            for (rot in listOf(0, 90, 180, 270)) {
                val (o, ow, oh) = SignVision.fromNv21(nv, w, h, rot)
                if (o.size != ow * oh || (rot % 180 == 90 && ow > oh)) throw IllegalStateException("rot $rot gave ${ow}x$oh")
                SignEngine.process(o, ow, oh); Adas.process(o, ow, oh)
            }
            Report.ok("Camera frames convert correctly at 0, 90, 180 and 270 degrees and run through the engine")
        } catch (t: Throwable) { Report.bad("Camera frame conversion failed", t) }

        // 3. recognition under hard conditions
        val test = listOf(14, 17, 13, 25, 28, 18, 33, 34, 35, 38, 39, 40, 12, 1, 9)
        fun idx(c: Int) = ys.indices.first { ys[it] == c }
        val conds = linkedMapOf<String, (Int) -> IntArray>(
            "normal 72px" to { i -> scene(listOf(Triple(i, 72, 150f to 40f))) },
            "small 40px" to { i -> scene(listOf(Triple(i, 40, 200f to 50f))) },
            "large 110px" to { i -> scene(listOf(Triple(i, 110, 120f to 20f))) },
            "dark (x0.6)" to { i -> scene(listOf(Triple(i, 72, 150f to 40f)), bright = 0.6f) },
            "bright (x1.3)" to { i -> scene(listOf(Triple(i, 72, 150f to 40f)), bright = 1.3f) },
            "tilted 8 deg" to { i -> scene(listOf(Triple(i, 72, 150f to 40f)), rotDeg = 8f) },
            "camera noise" to { i -> scene(listOf(Triple(i, 72, 150f to 40f)), noise = 18) },
            "motion blur" to { i -> scene(listOf(Triple(i, 72, 150f to 40f)), blur = true) },
            "at the edge" to { i -> scene(listOf(Triple(i, 64, 252f to 4f))) }
        )
        var total = 0; var hit = 0
        val line = StringBuilder()
        for ((name, mk) in conds) {
            var h = 0
            for (c in test) { if (seen(mk(idx(c)), c)) h++ }
            total += test.size; hit += h
            line.append("$name $h/${test.size}; ")
        }
        Report.info("Recognition by condition: $line")
        val rate = hit * 100.0 / total
        if (rate >= 50) Report.ok("Standard signs recognised in %.0f%% of %d hard synthetic pictures".format(rate, total)) else Report.bad("Recognition only %.0f%% under hard conditions".format(rate))

        // 4. two signs in one picture
        val two = scene(listOf(Triple(idx(14), 64, 40f to 40f), Triple(idx(38), 64, 210f to 40f)))
        SignEngine.reset(); for (k in 0 until 6) SignEngine.process(two, 320, 240)
        val ids = SignEngine.recent.map { it.id }.toSet()
        if (14 in ids && 38 in ids) Report.ok("Two signs in one picture both recognised (stop and keep right)") else if (ids.isNotEmpty()) Report.info("Two signs: found ${SignEngine.recent.map { it.name }}") else Report.bad("Neither of two signs found")

        // 5. false alarms on sign-free busy scenes (red cars, blue boards, yellow taxis, brake lights)
        var falseHits = 0
        val fr = java.util.Random(7)
        for (k in 0 until 40) {
            val bm = android.graphics.Bitmap.createBitmap(320, 240, android.graphics.Bitmap.Config.ARGB_8888)
            val c = android.graphics.Canvas(bm); c.drawColor(android.graphics.Color.rgb(140, 170, 200))
            val p = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)
            p.color = android.graphics.Color.rgb(90, 92, 90); c.drawRect(0f, 120f, 320f, 240f, p)
            for (j in 0 until 6) {
                p.color = listOf(android.graphics.Color.rgb(200, 30, 35), android.graphics.Color.rgb(30, 70, 190), android.graphics.Color.rgb(240, 200, 20), android.graphics.Color.rgb(230, 230, 230), android.graphics.Color.rgb(40, 40, 40))[fr.nextInt(5)]
                val x = fr.nextInt(300).toFloat(); val y = 60f + fr.nextInt(160); val ww = 15f + fr.nextInt(80); val hh = 10f + fr.nextInt(50)
                if (fr.nextBoolean()) c.drawRect(x, y, x + ww, y + hh, p) else c.drawRoundRect(x, y, x + ww, y + hh, 12f, 12f, p)
            }
            val px = IntArray(320 * 240); bm.getPixels(px, 0, 320, 0, 0, 320, 240)
            SignEngine.reset(); for (q in 0 until 6) SignEngine.process(px, 320, 240)
            if (SignEngine.recent.isNotEmpty()) { falseHits++; if (falseHits <= 3) Report.info("False sign in busy scene $k: ${SignEngine.recent.map { it.name }}") }
        }
        if (falseHits <= 2) Report.ok("Busy sign-free scenes (cars, boards, taxis): $falseHits false signs in 40") else Report.bad("Too many false signs: $falseHits of 40 busy scenes")

        // 6. one sign held in view is announced once, not every frame
        val stop = scene(listOf(Triple(idx(14), 72, 150f to 40f)))
        SignEngine.reset(); for (k in 0 until 25) SignEngine.process(stop, 320, 240)
        val n = SignEngine.recent.count { it.id == 14 }
        if (n == 1) Report.ok("Sign held in view for 25 pictures is announced once") else Report.bad("Stop sign announced $n times in 25 pictures")

        // 7. speed per picture (sign engine + driver assist together)
        val busy = scene(listOf(Triple(idx(14), 64, 40f to 40f), Triple(idx(25), 64, 210f to 40f), Triple(idx(38), 48, 130f to 60f)))
        SignEngine.reset(); Adas.reset()
        val t0 = System.nanoTime()
        for (k in 0 until 20) { SignEngine.process(busy, 320, 240); Adas.process(busy, 320, 240) }
        val ms = (System.nanoTime() - t0) / 20e6
        Report.info("Processing time on the test machine: %.0f ms per picture with 3 signs (a phone is usually 2–4 times slower)".format(ms))
        if (ms < 600) Report.ok("Fast enough for live use (%.0f ms per picture here)".format(ms)) else Report.bad("Too slow: %.0f ms per picture".format(ms))

        // 8. direction signs carry a spoken text and become map warnings
        val dirs = (33..40).map { SignNet.KB[it] }
        if (dirs.all { it.kind == 'D' && it.say.isNotEmpty() }) Report.ok("All 8 direction signs have spoken warnings (turn left/right, keep left/right, roundabout…)") else Report.bad("Direction signs missing spoken text")

        SignEngine.reset(); Adas.reset()
        Report.flush("Sign camera stress test")
    }

    private fun max(a: Int, b: Int) = if (a > b) a else b
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class SetupWizardTest : SimBase() {
    private fun texts(): String = allViews(act.pages["Welcome"]!!.view).filterIsInstance<android.widget.TextView>().joinToString(" | ") { it.text.toString() }

    @Test
    fun wizard() {
        val app = RuntimeEnvironment.getApplication()
        app.getSharedPreferences("car_obd", 0).edit().clear().commit()
        Prefs.init(app); Prefs.initSetup()
        Prefs.autoConnect = false; Prefs.roadAssist = false
        Report.head("Setup wizard and quick hazard")
        launch()
        // fresh install: no pop-ups, no automatic permission request
        val dlg = ShadowDialog.getShownDialogs().count { it.isShowing }
        if (dlg == 0) Report.ok("Fresh install opens the setup with no pop-up") else Report.bad("$dlg pop-up(s) on a fresh install")
        val asked = shadowOf(act).lastRequestedPermission
        if (asked == null) Report.ok("No permission is asked until you tap Allow") else Report.bad("Permissions asked automatically: ${asked.requestedPermissions.joinToString()}")
        if (act.current == "Welcome") Report.ok("Fresh install starts at Welcome") else Report.bad("Fresh install opened ${act.current}")
        val w = act.pages["Welcome"] as WelcomePage
        if (w.step == 0 && texts().contains("Step 1 of 4")) Report.ok("Step 1 of 4: privacy and new/restore choice") else Report.bad("Not on step 1: ${w.step}")
        // walk the four steps by tapping the buttons
        fun tap(label: String): Boolean {
            val b = allViews(w.view).firstOrNull { it is android.widget.TextView && it.text.toString().startsWith(label) && it.hasOnClickListeners() } ?: return false
            b.performClick(); idle(200); return true
        }
        if (tap("I agree – set up as new") && w.step == 1 && Prefs.consentVersion == LegalText.VERSION) Report.ok("Agreeing moves to step 2 (vehicle) and records consent") else Report.bad("Agree did not advance (step ${w.step})")
        val name = allViews(w.view).filterIsInstance<android.widget.EditText>().firstOrNull()
        name?.setText("Wizard car")
        if (tap("Next") && w.step == 2) Report.ok("Vehicle saved, step 3 (permissions)") else Report.bad("Vehicle step did not advance")
        if (ObdManager.vehicle.name == "Wizard car") Report.ok("Vehicle name from the wizard is saved") else Report.bad("Vehicle name not saved: ${ObdManager.vehicle.name}")
        val t3 = texts()
        if (t3.contains("Location (precise)") && t3.contains("Camera (optional)") && t3.contains("Allow")) Report.ok("Each permission has its own Allow button and reason") else Report.bad("Permission rows missing: ${t3.take(200)}")
        tap("Allow")
        val req = shadowOf(act).lastRequestedPermission
        if (req != null) Report.ok("Tapping Allow asks Android for just that permission (${req.requestedPermissions.size} item(s))") else Report.bad("Allow did not ask")
        shadowOf(app).grantPermissions(android.Manifest.permission.ACCESS_FINE_LOCATION, android.Manifest.permission.ACCESS_COARSE_LOCATION, android.Manifest.permission.BLUETOOTH_SCAN, android.Manifest.permission.BLUETOOTH_CONNECT, android.Manifest.permission.POST_NOTIFICATIONS)
        w.onPermsResult(); idle(100)
        if (texts().contains("✓ Allowed")) Report.ok("Granted permissions turn green on the page") else Report.bad("Granted state not shown")
        if (tap("Next") && w.step == 3) Report.ok("Step 4: road assistant and offline map") else Report.bad("Permissions step did not advance (step ${w.step})")
        if (Prefs.roadAssist) Report.ok("Road assistant switched on automatically because location is allowed") else Report.bad("Road assistant not on after location allowed")
        if (tap("Finish setup") && Prefs.setupDone && act.current != "Welcome") Report.ok("Finish ends setup and opens ${act.current}") else Report.bad("Finish did not end setup")
        // restart after setup: still no pop-ups
        relaunch()
        if (ShadowDialog.getShownDialogs().none { it.isShowing }) Report.ok("Next start: no pop-ups") else Report.bad("Pop-up on the next start")
        // restore path: only the permissions step
        Prefs.setupDone = true; Prefs.setupAfterRestore = true
        shadowOf(app).denyPermissions(android.Manifest.permission.ACCESS_FINE_LOCATION, android.Manifest.permission.ACCESS_COARSE_LOCATION)
        relaunch()
        val w2 = act.pages["Welcome"] as WelcomePage
        if (act.current == "Welcome" && w2.step == 2 && texts().contains("Backup restored") && !texts().contains("Step 1 of 4")) Report.ok("After a restore only the permissions step is shown") else Report.bad("Restore path showed ${act.current} step ${w2.step}")
        shadowOf(app).grantPermissions(android.Manifest.permission.ACCESS_FINE_LOCATION, android.Manifest.permission.ACCESS_COARSE_LOCATION)
        Prefs.setupAfterRestore = true
        relaunch()
        if (act.current != "Welcome" && !Prefs.setupAfterRestore) Report.ok("After a restore with everything already allowed, setup is skipped completely") else Report.bad("Restore with permissions still showed setup")
        // quick hazard
        RoadAssist.lat = 12.95; RoadAssist.lon = 77.6; RoadAssist.lastFix = System.currentTimeMillis()
        Prefs.roadUserHaz = "[]"
        val msg = HazardQuick.save("pothole")
        if (msg.contains("saved") && Prefs.roadUserHaz.contains("pothole")) Report.ok("One-tap hazard saved at the GPS position: $msg") else Report.bad("Hazard not saved: $msg")
        RoadAssist.lastFix = 0L; RoadAssist.lat = 0.0; RoadAssist.lon = 0.0
        if (HazardQuick.save("bump").contains("No GPS")) Report.ok("Without GPS it says so instead of saving a wrong place") else Report.bad("Saved without GPS")
        try { val tv = AdasTune.build(act); if (tv.childCount >= 8) Report.ok("ADAS teaching panel builds (${tv.childCount} controls)") else Report.bad("ADAS teaching panel too small") } catch (e: Throwable) { Report.bad("ADAS teaching panel crashed", e) }
        try { HazardQuick.show(act); idle(100); val d = ShadowDialog.getLatestDialog(); if (d != null && d.isShowing) Report.ok("Hazard picker opens with ${HazardQuick.kinds.size} big buttons") else Report.bad("Hazard picker not shown"); dismissDialogs() } catch (t: Throwable) { Report.bad("Hazard picker crashed", t) }
        Prefs.roadAssist = true
        val n = ObdService.build(app, "t", "x")
        if ((n.actions?.size ?: 0) >= 3) Report.ok("Drive notification has quick hazard buttons (${n.actions.joinToString { it.title }})") else Report.bad("Notification actions missing")
        for (pg in listOf("Vision", "Car", "Home")) {
            showPage(pg)
            val has = allViews(act.pages[pg]!!.view).any { it is android.widget.TextView && it.text.toString().contains("Hazard", true) && it.hasOnClickListeners() } ||
                allViews(act.pages[pg]!!.view).any { it.hasOnClickListeners() && label(it).contains("hazard", true) }
            if (has) Report.ok("$pg has a hazard button") else Report.bad("$pg has no hazard button")
            act.pages[pg]!!.onHide()
        }
        Prefs.roadAssist = false; Prefs.roadUserHaz = "[]"
        Report.flush("Setup wizard")
    }
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class PerceptionTest : SimBase() {
    private fun frame(w: Int, h: Int, bg: Int = 0x808080) = IntArray(w * h) { bg or 0xFF000000.toInt() }
    private fun rect(px: IntArray, w: Int, x0: Int, y0: Int, x1: Int, y1: Int, c: Int) { for (y in y0 until y1) for (x in x0 until x1) px[y * w + x] = c or 0xFF000000.toInt() }
    private fun disc(px: IntArray, w: Int, cx: Int, cy: Int, r: Int, c: Int) { for (y in cy - r..cy + r) for (x in cx - r..cx + r) if ((x - cx) * (x - cx) + (y - cy) * (y - cy) <= r * r) px[y * w + x] = c or 0xFF000000.toInt() }

    @Test
    fun perception() {
        val app = RuntimeEnvironment.getApplication(); Prefs.init(app)
        Report.head("Traffic light and pedestrian detection (synthetic pictures)")
        val w = 320; val h = 240
        for ((name, col, want) in listOf(Triple("red", 0xFF2020, 1), Triple("amber", 0xFFB400, 2), Triple("green", 0x20E070, 3))) {
            val px = frame(w, h); rect(px, w, 150, 20, 175, 85, 0x181818); disc(px, w, 162, 34, 7, col)
            val d = Perception.detectLight(px, w, h)
            if (d != null && d.first == want) Report.ok("$name light recognised") else Report.bad("$name light not recognised (got ${d?.first})")
        }
        val none = frame(w, h); val dn = Perception.detectLight(none, w, h)
        if (dn == null) Report.ok("Plain scene: no false traffic light") else Report.bad("False traffic light on plain scene")
        val red = frame(w, h); disc(red, w, 60, 40, 7, 0xFF2020)
        if (Perception.detectLight(red, w, h) == null) Report.ok("Red spot without a dark housing (e.g. a sign or sky) ignored") else Report.bad("Red spot without housing accepted")
        // pedestrian: a walking person (head, body, two legs) crosses in front
        Perception.reset(); Prefs.adasPed = true; Prefs.adasLight = true; RoadAssist.speedKmh = 0.0
        fun person(px: IntArray, cx: Int, step: Int) {
            disc(px, w, cx, 122, 6, 0x202830)
            rect(px, w, cx - 9, 129, cx + 9, 162, 0x2A3A60)
            rect(px, w, cx - 8 + step, 162, cx - 2 + step, 192, 0x202830); rect(px, w, cx + 2 - step, 162, cx + 8 - step, 192, 0x202830)
        }
        var hit = false
        for (i in 0 until 10) {
            val px = frame(w, h); if (i > 0) person(px, 110 + i * 6, if (i % 2 == 0) 2 else -2)
            Perception.process(px, w, h, 1000L + i * 250)
            if (Perception.pedNear) hit = true
        }
        if (hit) Report.ok("Walking person (head, body, legs) recognised as a pedestrian") else Report.bad("Walking person not recognised")
        Perception.reset()
        var box = false
        for (i in 0 until 10) { val px = frame(w, h); if (i > 0) rect(px, w, 110 + i * 6, 120, 128 + i * 6, 192, 0x202830); Perception.process(px, w, h, 1000L + i * 250); if (Perception.pedNear) box = true }
        if (!box) Report.ok("Moving block or pole is not taken for a person") else Report.bad("Moving block flagged as pedestrian")
        Perception.reset()
        var fp = false
        for (i in 0 until 8) { val px = frame(w, h, 0x808080 + (i % 2) * 0x050505); Perception.process(px, w, h, 1000L + i * 250); if (Perception.pedNear) fp = true }
        if (!fp) Report.ok("Still scene: no false pedestrian") else Report.bad("False pedestrian on still scene")
        Perception.reset()
        var fp2 = false
        for (i in 0 until 8) { val px = frame(w, h); rect(px, w, 0, 0, w, h, if (i % 2 == 0) 0x404040 else 0xB0B0B0); Perception.process(px, w, h, 1000L + i * 250); if (Perception.pedNear) fp2 = true }
        if (!fp2) Report.ok("Whole picture changing (car moving): no false pedestrian") else Report.bad("False pedestrian when whole scene changed")
        // road assistant mode: always, or only with the ELM327 connected
        Prefs.roadAssist = true
        Prefs.roadMode = "always"
        if (RoadAssist.active()) Report.ok("Always-on mode: road assistant active without the adapter") else Report.bad("Always mode inactive")
        Prefs.roadMode = "elm"
        if (!RoadAssist.active() && RoadAssist.modeText().contains("ELM327")) Report.ok("ELM327-only mode: waits while the adapter is not connected (${RoadAssist.modeText()})") else Report.bad("ELM327-only mode still active")
        Prefs.roadMode = "always"
        // voice commands (text part) and ADAS teaching
        Report.head("Voice commands and ADAS teaching")
        fun hz(x: String) = VoiceCmd.handle(x).let { it.contains("saved") || it.contains("No GPS") }
        if (hz("report pothole") && hz("there is a speed breaker") && hz("report police check") && hz("accident ahead")) Report.ok("Spoken hazards understood (pothole, speed breaker, police, accident)") else Report.bad("Spoken hazard not understood")
        if (VoiceCmd.handle("speed report").startsWith("Speed") && VoiceCmd.handle("how fast am I going").startsWith("Speed")) Report.ok("Spoken speed report answered: ${VoiceCmd.handle("speed report")}") else Report.bad("Speed report phrase not understood")
        if (VoiceCmd.handle("blah blah").contains("did not understand") && VoiceCmd.handle("").contains("did not hear")) Report.ok("Unknown or empty phrase handled") else Report.bad("Unknown phrase handled badly")
        Prefs.adasDep = 30; Prefs.adasHorizon = 52; Prefs.adasCarW = 180
        Adas.reset(); if (Adas.teachDistance(20.0) == null) Report.ok("Teach distance refuses when no vehicle is tracked") else Report.bad("Teach distance without a vehicle")
        Prefs.adasDep = 99; Prefs.adasHorizon = 1; Prefs.adasCarW = 9999
        if (Prefs.adasDep == 45 && Prefs.adasHorizon == 35 && Prefs.adasCarW == 300) Report.ok("Tuning values are kept in safe limits") else Report.bad("Tuning limits wrong")
        Prefs.adasDep = 30; Prefs.adasHorizon = 52; Prefs.adasCarW = 180
        // hazard picker draws every symbol
        prep(); launch()
        try { HazardQuick.show(act); Report.ok("Hazard picker with symbols opens"); val bmp = android.graphics.Bitmap.createBitmap(120, 120, android.graphics.Bitmap.Config.ARGB_8888)
            for (k in HazardQuick.kinds) HazardQuick.drawSymbol(android.graphics.Canvas(bmp), k, 60f, 60f, 40f, android.graphics.Color.CYAN)
            Report.ok("All ${HazardQuick.kinds.size} hazard symbols draw") } catch (e: Throwable) { Report.bad("Hazard picker crashed", e) }
        dismissDialogs()
        Report.flush("Traffic light, pedestrian and hazard symbols")
    }
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class ProTest : SimBase() {
    @Test
    fun pro() {
        val app = RuntimeEnvironment.getApplication(); Prefs.init(app)
        Report.head("Pro unlock")
        val was = Pro.gated
        try {
            Pro.gated = false
            if (Pro.isPro()) Report.ok("Sideload build: everything unlocked") else Report.bad("Sideload build locked")
            Pro.gated = true; Prefs.proLifetime = false; Prefs.proSub = false; Prefs.proChecked = 0L
            if (!Pro.isPro()) Report.ok("Play build: free user is not Pro") else Report.bad("Free user treated as Pro")
            Prefs.proLifetime = true
            if (Pro.isPro()) Report.ok("Lifetime purchase unlocks Pro") else Report.bad("Lifetime did not unlock")
            Prefs.proLifetime = false; Prefs.proSub = true; Prefs.proChecked = System.currentTimeMillis()
            if (Pro.isPro()) Report.ok("Active yearly subscription unlocks Pro") else Report.bad("Subscription did not unlock")
            Prefs.proChecked = System.currentTimeMillis() - 8L * 24 * 3600 * 1000
            if (!Pro.isPro()) Report.ok("Subscription not re-checked for 8 days: Pro lapses") else Report.bad("Stale subscription still Pro")
            Prefs.proSub = false
            if (!RoadAssist.active() || !Prefs.roadAssist) Report.ok("Road assistant locked for free users") else Report.bad("Road assistant active without Pro")
            if (Pro.pages.keys.containsAll(listOf("Vision", "Signs", "TripReplay"))) Report.ok("Pro pages listed") else Report.bad("Pro page list wrong")
            val txt = LegalText.terms.joinToString { it.first + it.second }
            if (txt.contains("Pro purchases") && LegalText.dataSafety.joinToString { it.second }.contains("Google Play")) Report.ok("Legal text mentions Pro purchases") else Report.bad("Legal text lacks Pro")
        } finally { Pro.gated = was; Prefs.proLifetime = false; Prefs.proSub = false }
        Report.flush("Pro unlock")
    }
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class HazardSignTest : SimBase() {
    @Test
    fun signs() {
        Report.head("Hazard road-sign symbols")
        for (k in HazardQuick.kinds) {
            try {
                val bm = android.graphics.Bitmap.createBitmap(120, 120, android.graphics.Bitmap.Config.ARGB_8888)
                HazardQuick.drawSymbol(android.graphics.Canvas(bm), k, 60f, 60f, 40f, 0)
                var dark = 0; var red = 0
                for (y in 0 until 120) for (x in 0 until 120) { val c = bm.getPixel(x, y); if (android.graphics.Color.alpha(c) > 0 && android.graphics.Color.red(c) < 60 && android.graphics.Color.blue(c) < 60 && android.graphics.Color.green(c) < 60) dark++; if (android.graphics.Color.red(c) > 190 && android.graphics.Color.green(c) < 80) red++ }
                val info = k in listOf("camera", "police", "hospital", "toll")
                if (info || red > 200) Report.ok("$k sign drawn") else Report.bad("$k sign has no red border")
            } catch (e: Throwable) { Report.bad("$k sign failed", e) }
        }
        Report.flush("Hazard road-sign symbols")
    }
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class ReportFormatTest : SimBase() {
    @Test
    fun formats() {
        val app = RuntimeEnvironment.getApplication(); Prefs.init(app)
        Report.head("Excel and PDF report formats")
        val ops = listOf(Op(0, "Totals"), Op(1, "Spent", "1,234"), Op(2, "Note & <check>"), Op(3, headers = listOf("Date", "Qty", "VIN"), rows = listOf(listOf("01 Jan", "12.5", "007ABC"), listOf("02 Jan", "9", "x"))))
        val bytes = XlsxWriter.build("Test report", "My car", ops)
        val names = ArrayList<String>(); var sheet = ""
        java.util.zip.ZipInputStream(java.io.ByteArrayInputStream(bytes)).use { z ->
            var e = z.nextEntry
            while (e != null) { names += e.name; if (e.name == "xl/worksheets/sheet1.xml") sheet = String(z.readBytes()); e = z.nextEntry }
        }
        if (names.containsAll(listOf("[Content_Types].xml", "xl/workbook.xml", "xl/worksheets/sheet1.xml", "xl/styles.xml"))) Report.ok("Excel file has all required parts") else Report.bad("Excel parts missing: $names")
        if (sheet.contains("<v>1234</v>") && sheet.contains("<v>12.5</v>")) Report.ok("Numbers are stored as numbers") else Report.bad("Numbers not numeric")
        if (sheet.contains("007ABC") && !sheet.contains("<v>007ABC</v>")) Report.ok("Codes with leading zeros stay text") else Report.bad("Leading zero text broken")
        if (sheet.contains("Note &amp; &lt;check&gt;")) Report.ok("Special characters are escaped") else Report.bad("Escaping broken")
        try { javax.xml.parsers.DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(java.io.ByteArrayInputStream(sheet.toByteArray())); Report.ok("Sheet XML is well formed") } catch (e: Exception) { Report.bad("Sheet XML invalid: ${e.message}") }
        val csv = ReportFmt.parseCsv("a,b,c\n1,\"x, y\",\"say \"\"hi\"\"\"\n# credit\n")
        if (csv.size == 2 && csv[1][1] == "x, y" && csv[1][2] == "say \"hi\"") Report.ok("CSV text with quotes and commas is read correctly") else Report.bad("CSV parse wrong: $csv")
        Prefs.reportFormat = "xlsx"; val x = ReportFmt.xlsx(); val p = ReportFmt.pdf()
        Prefs.reportFormat = "both"; val bx = ReportFmt.xlsx(); val bp = ReportFmt.pdf()
        Prefs.reportFormat = "pdf"; val px = ReportFmt.xlsx(); val pp = ReportFmt.pdf()
        if (x && !p && bx && bp && !px && pp) Report.ok("Format choice: PDF, Excel and both") else Report.bad("Format choice logic wrong")
        SmartAi.record(listOf(Dtc("P0300", "Engine", "Stored"), Dtc("P0171", "Engine", "Pending"), Dtc("P0420", "Engine", "Permanent"), Dtc("P0300", "Engine", "Pending")))
        val k = SmartAi.kinds
        if (k["P0300"] == setOf("Stored", "Pending") && k["P0171"] == setOf("Pending") && k["P0420"] == setOf("Permanent")) Report.ok("Codes are grouped as stored, temporary and permanent") else Report.bad("Kinds wrong: $k")
        SmartAi.kinds = emptyMap()
        val wk = listOf("Hi Vittu report pothole" to "report pothole", "hey vittu, speed breaker" to "speed breaker", "Hi Vittu" to "", "hello vitu" to "", "hi bittu pothole" to "pothole", "hi victor speed report" to "speed report", "hi there" to null, "report pothole" to null, "hi video" to null, "hello world" to null)
        val bad = wk.filter { WakeWord.find(it.first) != it.second }
        if (bad.isEmpty()) Report.ok("Wake phrase \"Hi Vittu\" is recognised with or without a command") else Report.bad("Wake phrase wrong for $bad")
        if (VoiceCmd.handle(WakeWord.find("hi vittu report pothole") ?: "").isNotBlank()) Report.ok("Command after the wake phrase is understood") else Report.bad("Command after wake phrase lost")
        // advanced ADAS warnings
        Report.head("Advanced ADAS warnings")
        Prefs.adasPlus = true; AdasPlus.reset(); SignEngine.reset(); Perception.reset()
        val t0 = 10_000_000L
        SignEngine.recent.add(0, SignEngine.Seen("Stop", 'R', t0, 14)); AdasPlus.update(t0, 50.0)
        if (AdasPlus.top?.text?.contains("STOP") == true) Report.ok("Stop sign at 50 km/h gives STOP SIGN – SLOW DOWN") else Report.bad("Stop warning missing: ${AdasPlus.top?.text}")
        AdasPlus.update(t0 + 500, 10.0)
        if (AdasPlus.all.none { it.key == "ap-stop" }) Report.ok("No stop warning when already slow") else Report.bad("Stop warning at low speed")
        SignEngine.recent.clear(); SignEngine.recent.add(0, SignEngine.Seen("No overtaking", 'R', t0 + 1000, 9)); AdasPlus.update(t0 + 1000, 60.0)
        val held = 9 in AdasPlus.rules
        SignEngine.recent.add(0, SignEngine.Seen("End of no overtaking", 'I', t0 + 60_000, 41)); AdasPlus.update(t0 + 60_000, 60.0)
        if (held && 9 !in AdasPlus.rules) Report.ok("No-overtaking stays in force until its end sign") else Report.bad("Rule hold wrong: held=$held now=${AdasPlus.rules}")
        SignEngine.recent.clear(); SignEngine.recent.add(0, SignEngine.Seen("Speed limit 50", 'L', t0 + 70_000, 2))
        SignEngine.lastLimit = 50; SignEngine.lastLimitAt = t0 + 70_000; AdasPlus.update(t0 + 70_000, 90.0)
        if (AdasPlus.top?.level == 2 && AdasPlus.top?.text?.contains("OVER SPEED") == true) Report.ok("90 in a 50 zone is a red over-speed warning") else Report.bad("Over-speed wrong: ${AdasPlus.top?.text}")
        AdasPlus.reset(); SignEngine.reset()
        var tt = t0; while (tt < t0 + 125 * 60_000L) { AdasPlus.update(tt, 70.0); tt += 60_000 }
        if (AdasPlus.all.any { it.key == "ap-break" }) Report.ok("Break reminder after two hours of driving") else Report.bad("No break reminder after ${AdasPlus.drivingMin} min")
        Prefs.adasPlus = false; AdasPlus.update(tt, 70.0)
        if (AdasPlus.top == null) Report.ok("Advanced warnings can be switched off") else Report.bad("Switch off ignored")
        Prefs.adasPlus = true; AdasPlus.reset(); SignEngine.reset()
        Report.flush("Excel and PDF report formats")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class AlertGateTest : SimBase() {
    @Test
    fun gate() {
        val app = RuntimeEnvironment.getApplication(); Prefs.init(app)
        Report.head("Voice warnings: no repeated sounds")
        Thread.sleep(1700)   // other tests may have just spoken; the safety-warning gap is 1.5 s
        val a = Alerts.allow("t-ped", "Gate test sentence one", 6000, true)
        val b = Alerts.allow("t-ped", "Gate test sentence one", 6000, true)
        if (a && !b) Report.ok("Same warning is not repeated straight away") else Report.bad("Repeat allowed: first=$a second=$b")
        val c = Alerts.allow("t-sign", "Speed limit 50", 60_000, false)
        if (!c) Report.ok("Normal announcement waits after a safety warning") else Report.bad("Announcement spoken right after a warning")
        Thread.sleep(1700)
        val d = Alerts.allow("t-other", "Gate test sentence one", 6000, true)
        if (!d) Report.ok("Same sentence under another name is suppressed") else Report.bad("Same sentence repeated under a different key")
        Report.flush("Voice warnings gate")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class MapWarningsTest : SimBase() {
    @Test
    fun mapWarnings() {
        val app = RuntimeEnvironment.getApplication(); Prefs.init(app)
        Report.head("Map warnings from OpenStreetMap data")
        fun node(id: Int, lat: Double, tags: String) = """{"type":"node","id":$id,"lat":$lat,"lon":77.5,"tags":{$tags}}"""
        val els = listOf(
            node(1, 12.001, "\"highway\":\"speed_camera\""),
            node(2, 12.002, "\"traffic_calming\":\"table\""),
            node(3, 12.003, "\"traffic_calming\":\"rumble_strip\""),
            node(4, 12.004, "\"hazard\":\"roadworks\""),
            node(5, 12.005, "\"hazard\":\"dangerous_junction\""),
            node(6, 12.006, "\"hazard\":\"slippery_road\""),
            node(7, 12.007, "\"hazard\":\"turn\""),
            node(8, 12.008, "\"highway\":\"crossing\",\"crossing\":\"zebra\""),
            node(9, 12.009, "\"enforcement\":\"traffic_signals\""),
            node(10, 12.010, "\"hazard\":\"falling_rocks\""),
            """{"type":"way","id":20,"tags":{"highway":"construction"},"geometry":[{"lat":12.02,"lon":77.5},{"lat":12.021,"lon":77.5},{"lat":12.022,"lon":77.5}]}""",
            """{"type":"way","id":21,"tags":{"highway":"primary","incline":"10%","tunnel":"yes"},"geometry":[{"lat":12.03,"lon":77.5},{"lat":12.031,"lon":77.5}]}""",
            """{"type":"way","id":22,"tags":{"highway":"secondary","junction":"roundabout"},"geometry":[{"lat":12.04,"lon":77.5},{"lat":12.0401,"lon":77.5002},{"lat":12.0402,"lon":77.5}]}""")
        val body = """{"elements":[${els.joinToString(",")}]}"""
        val t = RoadAssist.parseTile(body, 12.0, 77.5, 3000.0, false)
        val kinds = t?.hz?.map { it.kind }?.groupingBy { it }?.eachCount() ?: emptyMap()
        for ((k, n) in listOf("camera" to 2, "bump" to 1, "rumble" to 1, "work" to 2, "junction" to 1, "slip" to 1, "curve" to 1, "cross" to 1, "rocks" to 1, "hill" to 2, "tunnel" to 2, "round" to 1))
            if ((kinds[k] ?: 0) == n) Report.ok("Map warning '$k' found ($n)") else Report.bad("Map warning '$k': expected $n, got ${kinds[k] ?: 0}")
        val roads = t?.ways?.size ?: -1
        if (roads == 2) Report.ok("Road under construction is a warning, not a road ($roads roads kept)") else Report.bad("Roads kept: $roads (expected 2)")
        if (RoadAssist.labelFor("work") == "Road work" && RoadAssist.labelFor("cross") == "Pedestrian crossing" && RoadAssist.labelFor("rumble") == "Rumble strip") Report.ok("Warning names are readable") else Report.bad("Warning names missing")
        Report.flush("Map warnings")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class GermanLimitTest : SimBase() {
    @Test
    fun german() {
        val app = RuntimeEnvironment.getApplication(); Prefs.init(app)
        Report.head("Estimated limits by German rules (StVO)")
        Prefs.roadRules = "DE"
        fun way(hw: String, fl: Int = 0, oneway: Boolean = false) = RoadAssist.Way(1L, "", "", hw, -1, oneway, doubleArrayOf(50.0, 8.0, 50.001, 8.001), fl)
        fun est(w: RoadAssist.Way, near: Int, vc: String = "Car") = RoadAssist.estimateFor(w, near, emptyList(), vc)
        fun chk(name: String, l: RoadAssist.Lim, v: Int, src: String = "est") = if (l.limit == v && l.src == src) Report.ok("$name: $v (${l.basis})") else Report.bad("$name: expected $v/$src, got ${l.limit}/${l.src} (${l.basis})")
        chk("Town street (primary, built-up)", est(way("primary", 1 or 2), 30), 50)
        chk("Town residential street", est(way("residential", 1 or 2), 30), 30)
        chk("Country road outside town", est(way("secondary"), 2), 100)
        chk("Minor road outside town", est(way("tertiary"), 2), 100)
        chk("Autobahn, car: advised", est(way("motorway", 2 shl 8, true), 2), 130, "adv")
        chk("Autobahn, truck", est(way("motorway", 2 shl 8, true), 2, "Truck"), 80)
        chk("Autobahn, bus", est(way("motorway", 2 shl 8, true), 2, "Bus"), 100)
        chk("Country road, truck", est(way("primary"), 2, "Truck"), 60)
        chk("Living street", est(way("living_street"), 30), 7)
        chk("Map says built-up (DE:urban)", est(way("secondary", 1 shl 12), 2), 50)
        chk("Map says no limit (none)", est(way("trunk", (1 shl 14) or (2 shl 8), true), 2), 130, "adv")
        chk("Autobahn slip road", est(way("motorway_link", 0, true), 2), 80)
        chk("Divided Kraftfahrstrasse outside town", est(way("trunk", (1 shl 16) or (2 shl 8), true), 2), 130, "adv")
        if (RoadAssist.inGermany(52.52, 13.405) && RoadAssist.inGermany(48.14, 11.58) && RoadAssist.inGermany(50.11, 8.68) && !RoadAssist.inGermany(28.6, 77.2) && !RoadAssist.inGermany(48.85, 2.35))
            Report.ok("Germany is recognised by position (Berlin, Munich, Frankfurt yes; Delhi, Paris no)") else Report.bad("Germany position check wrong")
        Prefs.roadRules = "auto"
        Report.flush("German limit rules")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class SignOnlyLimitTest : SimBase() {
    @Test
    fun signsOnly() {
        val app = RuntimeEnvironment.getApplication(); Prefs.init(app)
        Report.head("Speed limit from road signs only")
        Prefs.limitSource = "signs"; Prefs.roadAssist = true; Prefs.roadMode = "always"
        fun fix(la: Double, lo: Double, kmh: Double) { val l = android.location.Location("t"); l.latitude = la; l.longitude = lo; l.speed = (kmh / 3.6).toFloat(); l.bearing = 90f; l.accuracy = 5f; RoadAssist.onLocation(l) }
        RoadAssist.reloadUserData()
        fix(50.0, 8.0, 60.0)
        if (RoadAssist.info?.limit == null) Report.ok("No sign read yet: no limit is shown, no map estimate") else Report.bad("Limit ${RoadAssist.info?.limit} shown without a sign")
        RoadAssist.signSeen(50)
        fix(50.0, 8.0005, 60.0)
        if (RoadAssist.info?.limit == 50 && RoadAssist.info?.source == "cam") Report.ok("Limit 50 comes from the sign the camera read, even without a map") else Report.bad("Sign limit not used: ${RoadAssist.info?.limit} ${RoadAssist.info?.source}")
        RoadAssist.signEnd(32)
        fix(50.0, 8.001, 60.0)
        if (RoadAssist.info?.limit == null) Report.ok("End-of-limit sign cancels the limit") else Report.bad("Limit kept after the end sign: ${RoadAssist.info?.limit}")
        Prefs.limitSource = "signs"
        Report.flush("Speed limit from signs only")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class DirectionLimitTest : SimBase() {
    @Test
    fun byDirection() {
        val app = RuntimeEnvironment.getApplication(); Prefs.init(app)
        Report.head("Speed limit of the road by direction of travel")
        Prefs.roadAssist = true; Prefs.roadMode = "always"; Prefs.limitSource = "map"
        val body = """{"elements":[
            {"type":"way","id":501,"tags":{"highway":"primary","maxspeed:forward":"80","maxspeed:backward":"50"},"geometry":[{"lat":50.0,"lon":8.0},{"lat":50.0,"lon":8.01},{"lat":50.0,"lon":8.02}]},
            {"type":"way","id":502,"tags":{"highway":"secondary","maxspeed":"60"},"geometry":[{"lat":50.01,"lon":8.0},{"lat":50.01,"lon":8.01},{"lat":50.01,"lon":8.02}]},
            {"type":"way","id":503,"tags":{"highway":"tertiary"},"geometry":[{"lat":50.02,"lon":8.0},{"lat":50.02,"lon":8.01},{"lat":50.02,"lon":8.02}]}]}"""
        val tile = RoadAssist.parseTile(body, 50.01, 8.01, 3000.0, false)
        if (tile != null) RoadAssist.addTileForTest(tile)
        RoadAssist.reloadUserData()
        fun fix(la: Double, lo: Double, kmh: Double, bearing: Float) { val l = android.location.Location("t"); l.latitude = la; l.longitude = lo; l.speed = (kmh / 3.6).toFloat(); l.bearing = bearing; l.accuracy = 5f; RoadAssist.onLocation(l) }
        fun settle(la: Double, lo: Double, bearing: Float) { for (i in 0 until 4) fix(la, lo + i * 0.00002 * (if (bearing < 180f) 1 else -1), 60.0, bearing) }
        settle(50.0, 8.01, 90f)
        val east = RoadAssist.info?.limit
        if (east == 80) Report.ok("Driving east (with the road): 80 from the map") else Report.bad("East: expected 80, got $east (${RoadAssist.info?.basis})")
        settle(50.0, 8.01, 270f)
        val west = RoadAssist.info?.limit
        if (west == 50) Report.ok("Driving west (against the drawing direction): 50 from the map") else Report.bad("West: expected 50, got $west (${RoadAssist.info?.basis})")
        settle(50.01, 8.01, 90f)
        if (RoadAssist.info?.limit == 60) Report.ok("Same limit both ways: 60") else Report.bad("Expected 60, got ${RoadAssist.info?.limit}")
        settle(50.02, 8.01, 90f)
        if (RoadAssist.info?.limit == null) Report.ok("Road without a marked limit: nothing shown, no guess") else Report.bad("Guessed ${RoadAssist.info?.limit} for an unmarked road")
        Prefs.limitSource = "est"; RoadAssist.setRules("DE")
        settle(50.02, 8.01, 90f)
        if (RoadAssist.info?.limit != null && RoadAssist.info?.estimated == true) Report.ok("Estimates mode still guesses for an unmarked road (${RoadAssist.info?.limit})") else Report.bad("Estimates mode gave nothing")
        Prefs.limitSource = "map"; RoadAssist.setRules("auto")
        // a sign read going east does not apply when driving back west
        settle(50.0, 8.01, 90f); RoadAssist.cameraLimit(70)
        settle(50.0, 8.01, 90f)
        val e2 = RoadAssist.info?.limit
        settle(50.0, 8.01, 270f)
        val w2 = RoadAssist.info?.limit
        if (e2 == 70 && w2 == 50) Report.ok("A sign read going east (70) does not change the limit going west (50)") else Report.bad("Sign by direction wrong: east $e2, west $w2")
        Report.flush("Limit by direction")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class RoadChainTest : SimBase() {
    @Test
    fun oneSetForTheWholeRoad() {
        val app = RuntimeEnvironment.getApplication(); Prefs.init(app)
        Report.head("One limit set carries along the whole road until it ends")
        Prefs.roadAssist = true; Prefs.roadMode = "always"; Prefs.limitSource = "map"
        val body = """{"elements":[
            {"type":"way","id":611,"tags":{"highway":"tertiary","name":"Main Road","maxspeed":"60"},"geometry":[{"lat":51.0,"lon":8.0},{"lat":51.0,"lon":8.01}]},
            {"type":"way","id":612,"tags":{"highway":"tertiary","name":"Main Road"},"geometry":[{"lat":51.0,"lon":8.01},{"lat":51.0,"lon":8.02}]},
            {"type":"way","id":613,"tags":{"highway":"tertiary","name":"Main Road","maxspeed":"70"},"geometry":[{"lat":51.0,"lon":8.02},{"lat":51.0,"lon":8.03}]},
            {"type":"way","id":614,"tags":{"highway":"tertiary","name":"Side Street"},"geometry":[{"lat":51.0,"lon":8.03},{"lat":51.0,"lon":8.04}]}]}"""
        val tile = RoadAssist.parseTile(body, 51.0, 8.02, 3000.0, false)
        if (tile != null) RoadAssist.addTileForTest(tile)
        RoadAssist.reloadUserData()
        fun fix(la: Double, lo: Double, bearing: Float) { for (i in 0 until 4) { val l = android.location.Location("t"); l.latitude = la; l.longitude = lo + i * 0.00002; l.speed = 16f; l.bearing = bearing; l.accuracy = 5f; RoadAssist.onLocation(l) } }
        RoadData.setFix(611L, 45, "", 51.0, 8.005)
        RoadAssist.reloadUserData()
        fix(51.0, 8.005, 90f)
        if (RoadAssist.info?.limit == 45) Report.ok("The section you set shows 45") else Report.bad("Set section: ${RoadAssist.info?.limit}")
        fix(51.0, 8.015, 90f)
        if (RoadAssist.info?.limit == 45) Report.ok("The next section of the same road gets 45 too, no need to set it again") else Report.bad("Next section: ${RoadAssist.info?.limit} (${RoadAssist.info?.basis})")
        fix(51.0, 8.025, 90f)
        if (RoadAssist.info?.limit == 45) Report.ok("A later section, even with its own marked limit, follows your setting: 45") else Report.bad("Later section: ${RoadAssist.info?.limit} (${RoadAssist.info?.basis})")
        fix(51.0, 8.035, 90f)
        if (RoadAssist.info?.limit != 45) Report.ok("Where the road ends (another street), your limit does not carry over") else Report.bad("Carried onto another street")
        RoadData.setFix(611L, null, "", 51.0, 8.005)
        RoadAssist.reloadUserData()
        Report.flush("One limit for the whole road")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class WebDashboardTest : SimBase() {
    @Test
    fun speedAverage() {
        Report.head("Speed moving average")
        val r = listOf(10.0, 20.0, 30.0).mapIndexed { i, v -> SpeedAvg.add(i * 1000L, v, 3) }
        if (Math.abs(r[2] - 20.0) < 0.01) Report.ok("3 s moving average of 10, 20, 30 is 20") else Report.bad("Average gave $r")
        if (SpeedAvg.add(4000L, 0.0, 3) == 0.0) Report.ok("A stop shows 0 at once") else Report.bad("Ghost speed after stop")
        if (SpeedAvg.add(5000L, 50.0, 0) == 50.0) Report.ok("Off passes the raw speed") else Report.bad("Off changed the speed")
        Report.flush("Speed moving average")
    }

    @Test
    fun cloudPage() {
        val app = RuntimeEnvironment.getApplication(); Prefs.init(app)
        Report.head("Web dashboard page"); launch()
        Prefs.mqttHost = "abc123.s1.eu.hivemq.cloud"; Prefs.mqttUser = "carbot"; Prefs.dashUrl = "https://example.com/dashboard.html"
        act.show("Cloud"); idle(300)
        val x = allViews(act.pages["Cloud"]!!.view).filterIsInstance<android.widget.TextView>().joinToString(" | ") { it.text.toString() }
        if (x.contains("Web dashboard") && x.contains("Cluster address") && x.contains("Share link")) Report.ok("Web dashboard page shows setup and share link") else Report.bad("Cloud page: ${x.take(400)}")
        if (x.contains("https://example.com/dashboard.html#h=abc123.s1.eu.hivemq.cloud") && x.contains("&u=carbot") && !x.contains("password=")) Report.ok("Dashboard link carries host, topic and user but no password") else Report.bad("Link: ${x.takeLast(300)}")
        if (x.contains("Use free public server")) Report.ok("Quick start with the free public server is offered") else Report.bad("No quick start: ${x.take(300)}")
        run {   // typing must survive page refreshes
            val ed = allViews(act.pages["Cloud"]!!.view).filterIsInstance<android.widget.EditText>().first()
            ed.setText("typed-here"); act.pages["Cloud"]!!.refresh(); idle(100)
            val ed2 = allViews(act.pages["Cloud"]!!.view).filterIsInstance<android.widget.EditText>().first()
            if (ed2 === ed && ed2.text.toString() == "typed-here") Report.ok("Refreshing the Web dashboard page keeps what you typed") else Report.bad("Refresh wiped the input field")
        }
        Prefs.dashUrl = ""
        allViews(act.pages["Cloud"]!!.view).filterIsInstance<android.widget.TextView>().first { it.text.toString() == "Use free public server" }.performClick(); idle(300)
        val x2 = allViews(act.pages["Cloud"]!!.view).filterIsInstance<android.widget.TextView>().joinToString(" | ") { it.text.toString() }
        if (Prefs.mqttHost == "broker.emqx.io" && Prefs.mqttTls && Prefs.mqttBase.startsWith("carobd-") && Prefs.mqttBase.length >= 27) Report.ok("Public server set with a secret random topic") else Report.bad("Settings: ${Prefs.mqttHost} ${Prefs.mqttBase}")
        if (x2.contains("broker.emqx.io:8084/carobd-")) Report.ok("Pairing code shown for the dashboard") else Report.bad("Pairing: ${x2.take(500)}")
        if (x2.contains("Open dashboard in browser") && x2.contains("raw.githack.com/DilipTD/fuel-receipt")) Report.ok("Built-in dashboard address and Open dashboard button are offered") else Report.bad("Open button/default link: ${x2.takeLast(300)}")
        Prefs.mqttOn = false; Prefs.mqttBase = "carobd"
        Prefs.mqttHost = ""; Prefs.mqttUser = ""; Prefs.dashUrl = ""
        Report.flush("Web dashboard")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class MoreAlertsTest : SimBase() {
    @Test
    fun more() {
        val app = RuntimeEnvironment.getApplication(); Prefs.init(app)
        Report.head("More road alert banners")
        Prefs.roadAssist = true; Prefs.roadMode = "always"; Prefs.adasPlus = true; Prefs.alertMap = true; Prefs.alertTrip = true; Prefs.limitSource = "map"
        val body = """{"elements":[
            {"type":"way","id":701,"tags":{"highway":"secondary"},"geometry":[{"lat":50.0,"lon":8.0},{"lat":50.0,"lon":8.01},{"lat":50.0,"lon":8.02}]},
            {"type":"node","id":1,"lat":50.0,"lon":8.0112,"tags":{"highway":"speed_camera"}},
            {"type":"node","id":2,"lat":50.0,"lon":8.0115,"tags":{"hazard":"animal_crossing"}},
            {"type":"node","id":3,"lat":50.0,"lon":8.0118,"tags":{"hazard":"flooding"}}]}"""
        val tile = RoadAssist.parseTile(body, 50.0, 8.01, 3000.0, false)
        if (tile != null) RoadAssist.addTileForTest(tile)
        Thread.sleep(3200)
        fun fix(lo: Double) { val l = android.location.Location("t"); l.latitude = 50.0; l.longitude = lo; l.speed = (50 / 3.6).toFloat(); l.bearing = 90f; l.accuracy = 5f; RoadAssist.onLocation(l) }
        for (i in 0 until 5) fix(8.0098 + i * 0.00004)
        AdasPlus.update(System.currentTimeMillis(), 50.0)
        val keys = AdasPlus.all.map { it.key }
        for (k in listOf("ap-m-camera", "ap-m-animal", "ap-m-flood")) if (k in keys) Report.ok("Banner $k shown") else Report.bad("Banner $k missing (have $keys)")
        Prefs.alertMap = false
        AdasPlus.update(System.currentTimeMillis(), 50.0)
        if (AdasPlus.all.none { it.key.startsWith("ap-m-") }) Report.ok("Switch off: no extra hazard banners") else Report.bad("Banners although switched off")
        Report.flush("More alerts")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class TrafficTest : SimBase() {
    @Test
    fun traffic() {
        val app = RuntimeEnvironment.getApplication(); Prefs.init(app)
        Report.head("Traffic signals and traffic jams")
        Prefs.roadAssist = true; Prefs.roadMode = "always"; Prefs.adasPlus = true; Prefs.alertTraffic = true; Prefs.limitSource = "map"; Prefs.trafficKey = ""
        val body = """{"elements":[
            {"type":"way","id":801,"tags":{"highway":"secondary"},"geometry":[{"lat":50.0,"lon":8.0},{"lat":50.0,"lon":8.01},{"lat":50.0,"lon":8.02}]},
            {"type":"node","id":1,"lat":50.0,"lon":8.0108,"tags":{"highway":"traffic_signals"}}]}"""
        val tile = RoadAssist.parseTile(body, 50.0, 8.01, 3000.0, false)
        if (tile != null) RoadAssist.addTileForTest(tile)
        Thread.sleep(3200)   // hazards refresh at most every 3 s, also across tests
        fun fix(lo: Double) { val l = android.location.Location("t"); l.latitude = 50.0; l.longitude = lo; l.speed = (40 / 3.6).toFloat(); l.bearing = 90f; l.accuracy = 5f; RoadAssist.onLocation(l) }
        for (i in 0 until 5) fix(8.0098 + i * 0.00004)
        AdasPlus.update(System.currentTimeMillis(), 40.0)
        val s = AdasPlus.all.firstOrNull { it.key == "ap-signal" }
        if (s != null) Report.ok("Banner: ${s.text}") else Report.bad("Traffic signal from the map not found ahead")
        val r = Traffic.parseFlow("""{"flowSegmentData":{"currentSpeed":8,"freeFlowSpeed":60,"roadClosure":false}}""")
        if (r != null && r.first == 8 && r.second == 60) Report.ok("Live traffic answer read (8 of 60 km/h)") else Report.bad("Flow answer not read")
        if (r != null && Traffic.isJam(r.first, r.second, r.third)) Report.ok("8 of 60 km/h is a jam") else Report.bad("Jam not recognised")
        if (!Traffic.isJam(50, 60, false)) Report.ok("50 of 60 km/h is not a jam") else Report.bad("False jam")
        if (Traffic.isJam(5, 10, false) == false) Report.ok("Slow road (free flow 10): no jam") else Report.bad("False jam on a slow road")
        Traffic.reset()
        val t0 = 1_000_000L
        Traffic.ownJam(t0, 50.0)
        val early = Traffic.ownJam(t0 + 20_000, 5.0); val late = Traffic.ownJam(t0 + 70_000, 6.0)
        if (!early && late) Report.ok("Own driving: crawling for 45 s after fast driving = jam") else Report.bad("Own-speed jam wrong (early=$early late=$late)")
        if (!Traffic.ownJam(t0 + 80_000, 40.0)) Report.ok("Jam ends when speed returns") else Report.bad("Jam stuck")
        Report.flush("Traffic")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class HighwayLimitTest : SimBase() {
    @Test
    fun highway() {
        val app = RuntimeEnvironment.getApplication(); Prefs.init(app)
        Report.head("Highway limit from another section of the same road")
        Prefs.roadAssist = true; Prefs.roadMode = "always"; Prefs.limitSource = "map"
        val body = """{"elements":[
            {"type":"way","id":1001,"tags":{"highway":"trunk","ref":"NH48","maxspeed":"80"},"geometry":[{"lat":12.0,"lon":77.0},{"lat":12.0,"lon":77.01}]},
            {"type":"way","id":1002,"tags":{"highway":"trunk","ref":"NH48"},"geometry":[{"lat":12.0,"lon":77.01},{"lat":12.0,"lon":77.02}]},
            {"type":"way","id":1003,"tags":{"highway":"trunk","ref":"NH44"},"geometry":[{"lat":12.01,"lon":77.0},{"lat":12.01,"lon":77.02}]}]}"""
        val tile = RoadAssist.parseTile(body, 12.0, 77.01, 3000.0, false)
        if (tile != null) RoadAssist.addTileForTest(tile)
        RoadAssist.reloadUserData()
        fun fix(la: Double, lo: Double) { val l = android.location.Location("t"); l.latitude = la; l.longitude = lo; l.speed = (60 / 3.6).toFloat(); l.bearing = 90f; l.accuracy = 5f; RoadAssist.onLocation(l) }
        for (i in 0 until 4) fix(12.0, 77.014 + i * 0.00005)
        val v = RoadAssist.info?.limit
        if (v == 80) Report.ok("Untagged NH48 section: 80 from the next section (${RoadAssist.info?.conf}% sure)") else Report.bad("Expected 80, got $v (${RoadAssist.info?.basis})")
        for (i in 0 until 4) fix(12.01, 77.01 + i * 0.00005)
        if (RoadAssist.info?.limit == null) Report.ok("Other highway (NH44) with no limit: nothing shown") else Report.bad("Wrong limit ${RoadAssist.info?.limit} on NH44")
        Report.flush("Highway limit")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class StickyLimitTest : SimBase() {
    @Test
    fun sticky() {
        val app = RuntimeEnvironment.getApplication(); Prefs.init(app)
        Report.head("A real limit stays real on the next section")
        Prefs.roadAssist = true; Prefs.roadMode = "always"; Prefs.limitSource = "est"
        val body = """{"elements":[
            {"type":"way","id":2001,"tags":{"highway":"primary","ref":"SH9","name":"Mysore Road","maxspeed":"60"},"geometry":[{"lat":13.0,"lon":77.0},{"lat":13.0,"lon":77.01}]},
            {"type":"way","id":2002,"tags":{"highway":"primary","ref":"SH9","name":"Mysore Road"},"geometry":[{"lat":13.0,"lon":77.01},{"lat":13.0,"lon":77.02}]}]}"""
        val tile = RoadAssist.parseTile(body, 13.0, 77.01, 3000.0, false)
        if (tile != null) RoadAssist.addTileForTest(tile)
        RoadAssist.reloadUserData()
        fun fix(lo: Double) { val l = android.location.Location("t"); l.latitude = 13.0; l.longitude = lo; l.speed = (60 / 3.6).toFloat(); l.bearing = 90f; l.accuracy = 5f; RoadAssist.onLocation(l) }
        for (i in 0 until 4) fix(77.006 + i * 0.0003)
        var bad = 0; var seen60 = 0
        for (i in 0 until 40) { fix(77.0072 + i * 0.0003); val inf = RoadAssist.info; if (inf?.limit == 60 && !inf.estimated) seen60++ else bad++ }
        if (bad == 0) Report.ok("Crossing into the untagged section: limit stays 60, never an estimate ($seen60 fixes)") else Report.bad("$bad fixes showed another or an estimated limit (${RoadAssist.info?.limit} ${RoadAssist.info?.basis})")
        Report.flush("Sticky limit")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class FuelImportTest : SimBase() {
    @Test
    fun importCsv() {
        prep(); launch()
        Report.head("Fuel log CSV import (Fuelio)")
        val csv = "\"## Vehicle\"\n\"Name\",\"DistUnit\",\"FuelUnit\",\"ConsumptionUnit\",\"ImportCSVDateFormat\"\n\"Dilip Kumar TD\",\"0\",\"0\",\"3\",\"yyyy-MM-dd\"\n\"## Log\"\n" +
            "\"Date\",\"Odo (km)\",\"Fuel (l)\",\"Full\",\"Price\",\"km/l\",\"latitude\",\"longitude\",\"City\",\"Notes\",\"Missed\"\n" +
            "\"2024-08-23\",\"10.0\",\"40.19\",\"1\",\"3798.88\",\"0.0\",\"\",\"\",\"\",\"\",\"0\"\n" +
            "\"2024-09-05\",\"370.0\",\"35.35\",\"1\",\"3321.85\",\"10.18\",\"\",\"\",\"\",\"\",\"0\"\n" +
            "\"2026-01-03\",\"15587.0\",\"36.83\",\"0\",\"3625.91\",\"11.1\",\"22.47072\",\"70.0517\",\"Jamnagar, Gujarat\",\"note, with comma\",\"1\"\n" +
            "\"bad-date\",\"1\",\"1\",\"1\",\"1\",\"\",\"\",\"\",\"\",\"\",\"0\"\n" +
            "\"## CostCategories\"\n\"CostTypeID\",\"Name\"\n\"1\",\"Service\"\n"
        val p = FuelImport.parse(csv)
        if (p.rows.size == 3 && p.skipped == 1) Report.ok("3 fill-ups read, 1 bad row ignored, other sections not mixed in") else Report.bad("Rows ${p.rows.size}, skipped ${p.skipped}")
        val r0 = p.rows.firstOrNull()
        if (r0 != null && Math.abs(r0.qty - 40.19) < 1e-9 && Math.abs(r0.cost - 3798.88) < 1e-9 && r0.odo == 10.0 && r0.full) Report.ok("First fill-up: 40.19 l, 3798.88, odometer 10, full tank") else Report.bad("First row wrong")
        val r2 = p.rows.getOrNull(2)
        if (r2 != null && !r2.full && r2.missed && r2.note == "note, with comma" && r2.place == "Jamnagar, Gujarat" && r2.lat != null) Report.ok("Partial fill, missed flag, quoted comma in note, city and position read") else Report.bad("Third row wrong")
        val vid = ObdManager.vehicle.id
        val before = Db.fuelLogs(vid).size
        val res = FuelImport.import(vid, p.rows)
        val after = Db.fuelLogs(vid).size
        if (res.added == 3 && after == before + 3) Report.ok("Imported 3 into the vehicle's fuel log") else Report.bad("Added ${res.added}, count $before -> $after")
        val again = FuelImport.import(vid, p.rows)
        if (again.added == 0 && again.duplicates == 3 && Db.fuelLogs(vid).size == after) Report.ok("Importing the same file again adds nothing (3 duplicates)") else Report.bad("Duplicates not detected: added ${again.added}")
        val mi = FuelImport.parse("\"## Vehicle\"\n\"Name\",\"DistUnit\",\"FuelUnit\"\n\"x\",\"1\",\"1\"\n\"## Log\"\n\"Date\",\"Odo (km)\",\"Fuel (l)\",\"Full\",\"Price\"\n\"2025-01-01\",\"100\",\"10\",\"1\",\"50\"\n")
        val m = mi.rows.firstOrNull()
        if (m != null && Math.abs(m.odo - 160.9344) < 0.01 && Math.abs(m.qty - 37.85411784) < 0.01) Report.ok("Miles and US gallons converted to km and litres") else Report.bad("Unit conversion wrong")
        if (FuelImport.parse("hello,world\n1,2").rows.isEmpty()) Report.ok("A non-fuel file is refused") else Report.bad("Accepted a wrong file")
        val fl = FuelImport.parse("\"## Vehicle\"\n\"Name\",\"DistUnit\",\"FuelUnit\",\"ConsumptionUnit\",\"ImportCSVDateFormat\"\n\"x\",\"0\",\"0\",\"0\",\"yyyy-MM-dd\"\n\"## Log\"\n" +
            "\"Data\",\"Odo (km)\",\"Fuel (litres)\",\"Full\",\"Price (optional)\",\"l/100km (optional)\",\"latitude (optional)\",\"longitude (optional)\",\"City (optional)\",\"Notes (optional)\",\"Missed\",\"TankNumber\",\"FuelType\",\"VolumePrice\",\"StationID\",\"ExcludeDistance\",\"UniqueId\",\"TripId\"\n" +
            "\"2025-03-01\",\"500\",\"30.5\",\"1\",\"3000\",\"0\",\"\",\"\",\"\",\"\",\"0\",\"1\",\"100\",\"98.36\",\"0\",\"0\",\"5\",\"0\"\n")
        if (fl.rows.size == 1 && Math.abs(fl.rows[0].qty - 30.5) < 1e-9 && Math.abs(fl.rows[0].cost - 3000.0) < 1e-9) Report.ok("Fuelio export header names (Data, Fuel (litres), Price (optional)) read") else Report.bad("Fuelio header not read: ${fl.rows.size} ${fl.note}")
        val sc = FuelImport.parse("Date;Odometer;Litres;Total cost;Full\n01/03/2025 10:15;1.000,5;32,40;3.150,75;yes\n02/04/2025 09:00;1.400;28,10;2.700;no\n")
        if (sc.rows.size == 2 && Math.abs(sc.rows[0].odo - 1000.5) < 1e-9 && Math.abs(sc.rows[0].qty - 32.4) < 1e-9 && Math.abs(sc.rows[0].cost - 3150.75) < 1e-9 && !sc.rows[1].full) Report.ok("Semicolon file with decimal commas, thousand dots and dd/MM/yyyy read") else Report.bad("Semicolon file: ${sc.rows.size}")
        val up = FuelImport.parse("date,odo,fuel,unit price\n2025-05-01,100,10,95.5\n")
        if (up.rows.size == 1 && Math.abs(up.rows[0].cost - 955.0) < 1e-9) Report.ok("Cost worked out from price per litre when no total column") else Report.bad("Unit price cost wrong")
        val u16 = FuelImport.decode(byteArrayOf(0xFF.toByte(), 0xFE.toByte()) + "Date,Odo,Fuel,Price\n2025-01-01,1,1,1\n".toByteArray(Charsets.UTF_16LE))
        if (FuelImport.parse(u16).rows.size == 1) Report.ok("UTF-16 file decoded") else Report.bad("UTF-16 not read")
        val bad = FuelImport.parse("foo,bar\n1,2")
        if (bad.rows.isEmpty() && bad.note.contains("foo")) Report.ok("Wrong file reports the columns it found") else Report.bad("No column list in error: ${bad.note}")
        val vid2 = ObdManager.vehicle.id
        val out = FuelImport.export("Test car", Db.fuelLogs(vid2))
        val back = FuelImport.parse(out)
        val src = Db.fuelLogs(vid2)
        if (back.rows.size == src.size && back.rows.size >= 3 && back.rows.sumOf { it.qty }.let { Math.abs(it - src.sumOf { l -> l.qty }) < 0.05 * src.size } && back.rows.count { it.missed } == src.count { it.note.contains("[missed]") }) Report.ok("Export writes a CSV that imports back with the same ${src.size} fill-ups") else Report.bad("Export round trip: ${back.rows.size} vs ${src.size}")
        Report.flush("Fuel import")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class AutoLearnTest : SimBase() {
    @Test
    fun learn() {
        prep(); launch()
        Report.head("Auto-learn fuel factor and volumetric efficiency")
        val v = ObdManager.vehicle; val vid = v.id
        v.fuelCorr = 1.0; v.ve = 0.85; v.dispL = 1.2; Db.saveVehicle(v); ObdManager.reloadVehicle()
        Prefs.autoLearn = true; Prefs.autoLearnT = 0L; Prefs.autoLearnLog = ""
        val t0 = System.currentTimeMillis() - 10 * 86_400_000L
        Db.saveFuel(FuelLog(0, vid, t0, 1000.0, 40.0, 4000.0, true, "", "", null, null, ""))
        val tr = Trip(t0 + 86_400_000L, vid); tr.distanceKm = 480.0; tr.fuel = 36.0; tr.end = tr.start + 3_600_000L
        Db.insertTrip(tr)
        Db.saveFuel(FuelLog(0, vid, t0 + 5 * 86_400_000L, 1500.0, 40.0, 4000.0, true, "", "", null, null, ""))
        val msg = AutoLearn.onFill(vid)
        val c = Db.vehicle(vid)!!.fuelCorr
        if (msg != null && Math.abs(c - 1.0556) < 0.002) Report.ok("Fuel factor moved from 1.000 to %.3f (app 36 l, pump 40 l, half way)".format(c)) else Report.bad("Fuel factor $c, message $msg")
        if (AutoLearn.onFill(vid) == null && Math.abs(Db.vehicle(vid)!!.fuelCorr - c) < 1e-9) Report.ok("The same fill-up is not used twice") else Report.bad("Fill-up used twice")
        // trips that do not cover the distance: no change
        Prefs.autoLearnT = 0L; val keep = Db.vehicle(vid)!!.fuelCorr
        Db.saveFuel(FuelLog(0, vid, t0 + 9 * 86_400_000L, 2500.0, 60.0, 6000.0, true, "", "", null, null, ""))
        if (AutoLearn.onFill(vid) == null && Math.abs(Db.vehicle(vid)!!.fuelCorr - keep) < 1e-9) Report.ok("No change when the trips cover only a part of the distance driven") else Report.bad("Learned from incomplete trips")
        Prefs.autoLearn = false; Prefs.autoLearnT = 0L
        if (AutoLearn.onFill(vid) == null) Report.ok("Switched off: nothing is learned") else Report.bad("Learned while switched off")
        Prefs.autoLearn = true
        // volumetric efficiency: air flow that matches 0.92 at 2000 rpm, 60 kPa, 30 C
        val v2 = Db.vehicle(vid)!!; v2.ve = 0.85; v2.dispL = 1.2
        val imap = 2000.0 * 60.0 / 303.15 / 2.0; val maf = imap / 60.0 * 0.92 * 1.2 * 28.97 / 8.314
        var out: Double? = null
        for (i in 1..300) out = AutoLearn.feedVe(v2, 2000.0, 60.0, 30.0, maf, 90.0, i * 1500L + 1_000_000L)
        if (out != null && Math.abs(out - 0.871) < 0.003) Report.ok("Volumetric efficiency moved from 0.850 to %.3f towards the measured 0.920".format(out)) else Report.bad("VE result $out")
        val cold = AutoLearn.feedVe(v2, 2000.0, 60.0, 30.0, maf, 40.0, 9_000_000L)
        if (cold == null) Report.ok("Cold engine samples are ignored") else Report.bad("Cold sample used")
        Report.flush("Auto learn")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class FuelTypesTest : SimBase() {
    private fun rate(fuel: String, maf: Double): Double? {
        val v = ObdManager.vehicle; v.fuel = fuel; v.fuelCorr = 1.0
        for (p in intArrayOf(0x5E, 0x03, 0x11, 0x44, 0x24, 0x34, 0x0B, 0x0F)) ObdManager.values.remove(p)
        ObdManager.values[0x0C] = 2500.0; ObdManager.values[0x10] = maf
        return ObdManager.fuelRate()
    }

    @Test
    fun fuelTypes() {
        prep(); launch()
        Report.head("Fuel types")
        val names = Fuels.all.map { it.name }
        if (names.size >= 20 && names.distinct().size == names.size) Report.ok("${names.size} fuel types, all names unique") else Report.bad("Fuel list: $names")
        val old = listOf("Petrol", "Diesel", "E20 petrol", "CNG", "LPG", "Hybrid (petrol)", "Electric (EV)")
        if (old.all { it in names } && names[0] == "Petrol") Report.ok("Fuel names stored by earlier versions are still valid") else Report.bad("Old fuel names missing")
        val must = listOf("Premium petrol", "E10 petrol", "E85 flex-fuel", "Ethanol (E100)", "Methanol (M100)", "Premium diesel", "Biodiesel B20", "Biodiesel B100",
            "Methane / biogas", "LNG", "Plug-in hybrid (petrol)", "Hybrid (diesel)", "Hydrogen (fuel cell)")
        if (must.all { it in names }) Report.ok("Premium, ethanol, methanol, biodiesel, methane, LNG, plug-in, diesel hybrid and hydrogen are offered") else Report.bad("Missing: ${must.filter { it !in names }}")
        val bad = Fuels.all.filter { (it.kind != "ev" && it.kind != "h2" && (it.afr <= 0 || it.density <= 0 || it.co2PerUnit <= 0)) }
        if (bad.isEmpty()) Report.ok("Every engine fuel has air-fuel ratio, density and CO2 values") else Report.bad("Bad specs: ${bad.map { it.name }}")
        if (Fuels.get("Hydrogen (fuel cell)").co2PerUnit == 0.0 && Fuels.get("Hydrogen (fuel cell)").unit == "kg") Report.ok("Hydrogen: kg, no tailpipe CO2") else Report.bad("Hydrogen spec")
        if (Fuels.get("no such fuel").name == "Petrol") Report.ok("An unknown stored fuel name falls back to Petrol") else Report.bad("Fallback")

        val v = ObdManager.vehicle
        fun flags(f: String): String { v.fuel = f; return "${v.isEv}/${v.isHybrid}/${v.isGas}/${v.isDiesel}" }
        val exp = mapOf("Petrol" to "false/false/false/false", "Biodiesel B20" to "false/false/false/true", "LNG" to "false/false/true/false",
            "Plug-in hybrid (petrol)" to "false/true/false/false", "Hybrid (diesel)" to "false/true/false/true", "Hydrogen (fuel cell)" to "true/false/false/false",
            "Electric (EV)" to "true/false/false/false", "E85 flex-fuel" to "false/false/false/false")
        val wrong = exp.filter { (k, e) -> flags(k) != e }
        if (wrong.isEmpty()) Report.ok("Engine / hybrid / gas / diesel / no-engine flags are right for every group") else Report.bad("Flags: ${wrong.map { (k, _) -> k + "=" + flags(k) }}")

        val rp = rate("Petrol", 10.0); val re = rate("Ethanol (E100)", 10.0); val r85 = rate("E85 flex-fuel", 10.0); val rd = rate("Diesel", 10.0)
        if (rp != null && re != null && Math.abs(re / rp - 1.54) < 0.06) Report.ok("Same air flow burns %.2f L/h of ethanol against %.2f L/h of petrol".format(re, rp)) else Report.bad("Ethanol $re petrol $rp")
        if (rp != null && r85 != null && r85 > rp * 1.2 && re != null && r85 < re) Report.ok("E85 sits between petrol and pure ethanol (%.2f L/h)".format(r85)) else Report.bad("E85 $r85")
        if (rp != null && rd != null && rd < rp) Report.ok("Diesel uses less fuel for the same air flow because it runs lean (%.2f L/h)".format(rd)) else Report.bad("Diesel $rd")
        if (rate("Hydrogen (fuel cell)", 10.0) == null && rate("Electric (EV)", 10.0) == null) Report.ok("Hydrogen and electric cars have no engine fuel rate") else Report.bad("EV fuel rate")

        fun names(f: String) = Maint.defaultsFor(f).map { it.first }
        val h2 = names("Hydrogen (fuel cell)")
        if (h2.none { it.startsWith("Engine oil") || it.startsWith("Spark") } && h2.any { it.startsWith("Hydrogen tank") }) Report.ok("Hydrogen service plan: tank and leak check, no engine oil or spark plugs") else Report.bad("H2 plan $h2")
        val hd = names("Hybrid (diesel)")
        if (hd.none { it.startsWith("Spark") } && hd.any { it.startsWith("Hybrid battery") } && hd.any { it.startsWith("DPF") }) Report.ok("Diesel hybrid plan: no spark plugs, hybrid battery and DPF checks") else Report.bad("Diesel hybrid plan $hd")
        if (names("Plug-in hybrid (petrol)").any { it.startsWith("Charging port") }) Report.ok("Plug-in hybrid plan includes the charging port") else Report.bad("PHEV plan")
        if (names("Biodiesel B20").any { it.contains("biodiesel") } && names("E85 flex-fuel").any { it.startsWith("Fuel lines") }) Report.ok("Biodiesel and E85 get their own fuel-system checks") else Report.bad("Bio/E85 plan")
        if (names("LNG").any { it.startsWith("LNG kit") } && names("Methane / biogas").any { it.startsWith("Methane / biogas kit") }) Report.ok("Gas fuels get a kit and cylinder check named after the fuel") else Report.bad("Gas plan")

        v.fuel = "Petrol"
        val t1 = EmissionAi.fuelTips("E85 flex-fuel", emptyList(), true)
        val t2 = EmissionAi.fuelTips("Hybrid (diesel)", emptyList(), true)
        val t3 = EmissionAi.fuelTips("Biodiesel B20", emptyList(), true)
        if (t1.any { it.contains("E85") } && t2.any { it.contains("diesel engine") } && t3.any { it.contains("DPF") && true } && t3.any { it.contains("Biodiesel") }) Report.ok("Emission tips follow the fuel: E85, diesel hybrid, biodiesel") else Report.bad("Tips $t1 / $t2 / $t3")

        val st = Fuels.suggestFor("Toyota"); val te = Fuels.suggestFor("tesla"); val un = Fuels.suggestFor("Zzyzx")
        if ("Hybrid (petrol)" in st && te == listOf("Electric (EV)") && un.isEmpty() && Fuels.suggestFor("").isEmpty()) Report.ok("Make-based suggestions: hybrid first for a hybrid maker, electric only for an EV maker, none for an unknown make") else Report.bad("Suggest $st $te $un")
        if (Fuels.suggestFor("Ford F-150").contains("E85 flex-fuel") && Fuels.suggestFor("Ashok Leyland").first() == "Diesel") Report.ok("Make text with a model or a company word still matches") else Report.bad("Partial make match")
        if (Fuels.suggestFor("Maruti Suzuki").contains("CNG") && Fuels.suggestFor("Mahindra").contains("Diesel")) Report.ok("Common local makes are covered (CNG, diesel)") else Report.bad("Local makes")
        if (Fuels.fromObd(3) == "Ethanol (E100)" && Fuels.fromObd(19) == "Hybrid (diesel)" && Fuels.fromObd(6) == "CNG" && Fuels.fromObd(99) == null) Report.ok("The fuel type the car reports maps onto the list") else Report.bad("fromObd")

        v.fuel = "Hybrid (diesel)"; v.make = "Toyota"; Db.saveVehicle(v)
        if (Db.vehicle(v.id)!!.fuel == "Hybrid (diesel)") Report.ok("A new fuel type is saved and loaded with the vehicle") else Report.bad("Save fuel")
        v.fuel = "Petrol"; Db.saveVehicle(v); ObdManager.reloadVehicle()
        Report.flush("Fuel types")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class VehicleWizardTest : SimBase() {
    private var cur: VehicleWizard? = null
    private fun top(): android.view.View = cur!!.decor!!
    private fun tap(tag: String): Boolean {
        val v = top().findViewWithTag<android.view.View>(tag) ?: return false
        return v.performClick()
    }
    private fun png(): ByteArray {
        val b = android.graphics.Bitmap.createBitmap(40, 20, android.graphics.Bitmap.Config.ARGB_8888)
        val o = java.io.ByteArrayOutputStream(); b.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, o); return o.toByteArray()
    }

    @Test
    fun wizard() {
        prep(); launch()
        Report.head("Add vehicle wizard")
        val cat = VehicleCatalog.makes
        if (cat.size >= 50 && cat.map { it.name }.distinct().size == cat.size && cat.all { it.name.isNotBlank() }) Report.ok("Catalogue: ${cat.size} manufacturers, ${cat.sumOf { it.models.size }} models") else Report.bad("Catalogue ${cat.size}")
        val tata = VehicleCatalog.make("tata")
        val nex = VehicleCatalog.model("Tata", "nexon")
        if (tata != null && listOf("Harrier", "Hexa", "Indica", "Aria", "Bolt", "Ace", "Magic", "Movus", "Indigo").all { m -> tata.models.any { it.name == m } } && nex != null && "Electric (EV)" in nex.fuels)
            Report.ok("Manufacturer and model lists hold the models of the screenshots, with the fuels each is sold with") else Report.bad("Tata models")
        if (VehicleCatalog.makes.flatMap { m -> m.models.flatMap { it.fuels } }.all { it in Fuels.all.map { f -> f.name } }) Report.ok("Every fuel named in the catalogue exists in the fuel list") else Report.bad("Unknown fuel in catalogue")
        if (VehicleCatalog.searchMakes("mer").any { it.name == "Mercedes-Benz" } && VehicleCatalog.searchModels(tata, "har").map { it.name } == listOf("Harrier")) Report.ok("Search narrows makes and models while typing") else Report.bad("Search")
        if (VehicleCatalog.defaultTank(nex, "Electric (EV)") == 40.0 && VehicleCatalog.defaultTank(nex, "CNG") == 12.0 && VehicleCatalog.defaultDisp(nex, "Electric (EV)") == 0.0 && VehicleCatalog.defaultTank(nex, "Petrol") == 44.0)
            Report.ok("Tank defaults follow the fuel: kWh for electric, kg for CNG, litres otherwise") else Report.bad("Tank defaults")

        val summaries = ArrayList<String>()
        RefImage.http = { u ->
            summaries += u
            when {
                u.contains("api/rest_v1/page/summary/Tata_Nexon") -> """{"type":"standard","thumbnail":{"source":"https://img.test/nexon.png"}}""".toByteArray()
                u.contains("w/api.php") -> """{"query":{"search":[]}}""".toByteArray()
                u == "https://img.test/nexon.png" -> png()
                else -> null
            }
        }
        val before = Db.vehicles().size
        var done = false
        val w = VehicleWizard(GaragePage(act)) { done = true }
        cur = w; w.show(); idle(300)
        if (w.step == 1 && top().findViewWithTag<android.view.View>("make:Manual Entry") != null && top().findViewWithTag<android.view.View>("make:Tata") != null && top().findViewWithTag<android.view.View>("search") != null)
            Report.ok("Step 1 shows Manual Entry, a search box and a tile for each manufacturer") else Report.bad("Step 1 content")
        tap("make:Tata"); idle(300)
        if (w.step == 2 && w.make == "Tata" && top().findViewWithTag<android.view.View>("model:Harrier") != null && top().findViewWithTag<android.view.View>("model:manual") != null)
            Report.ok("Choosing a manufacturer opens step 2 with its models and Manual Entry") else Report.bad("Step 2 content step=${w.step} make=${w.make}")
        tap("model:Nexon"); idle(300)
        val ok3 = w.step == 3 && w.model == "Nexon" && w.fuel == "Petrol" && top().findViewWithTag<android.view.View>("fuel:Hydrogen (fuel cell)") != null && top().findViewWithTag<android.view.View>("fuel:Diesel") != null
        if (ok3) Report.ok("Choosing a model opens step 3 with the fuel list and the model's first fuel selected") else Report.bad("Step 3 content step=${w.step} fuel=${w.fuel}")
        val gotImage = waitFor(6000) { top().findViewWithTag<android.view.View>("refimage") != null }
        if (gotImage && summaries.any { it.contains("Tata_Nexon") }) Report.ok("A reference picture is found and shown") else Report.bad("Reference picture missing: $summaries")
        tap("fuel:Electric (EV)"); idle(200)
        if (w.fuel == "Electric (EV)") Report.ok("The fuel type can be changed in step 3") else Report.bad("Fuel not changed ${w.fuel}")
        val regBtn = findButton(top(), "Register")
        if (regBtn != null) regBtn.performClick() else Report.bad("Register button missing")
        idle(500)
        val v = Db.vehicles().maxByOrNull { it.id }
        if (done && Db.vehicles().size == before + 1 && v != null && v.make == "Tata" && v.model == "Nexon" && v.fuel == "Electric (EV)" && v.tankL == 40.0 && v.name == "Tata Nexon" && v.id == Prefs.activeVehicle)
            Report.ok("Register saves Tata Nexon as an electric vehicle with a 40 kWh battery and makes it the active vehicle") else Report.bad("Saved vehicle: ${v?.name} ${v?.fuel} ${v?.tankL} done=$done")
        if (v != null && RefImage.file(act, v.id).exists() && RefImage.load(act, v.id) != null) Report.ok("The reference picture is kept with the vehicle") else Report.bad("Picture not kept")
        if (v != null && Maint.defaultsFor(v.fuel).isNotEmpty() && Db.maintItems(v.id).isNotEmpty()) Report.ok("The service plan for the chosen fuel is created") else Report.bad("Service plan")

        // manual entry of a make and a model that are not in the list, and a failed picture search
        RefImage.http = { null }
        var done2 = false
        val w2 = VehicleWizard(GaragePage(act)) { done2 = true }
        cur = w2; w2.show(); idle(200)
        tap("make:Manual Entry"); idle(200)
        val dlgNow = org.robolectric.shadows.ShadowAlertDialog.getLatestAlertDialog()
        val et = dlgNow?.window?.decorView?.let { findEdit(it) }
        et?.setText("Zzyzx Motors"); dlgNow?.getButton(android.app.AlertDialog.BUTTON_POSITIVE)?.performClick(); idle(300)
        if (w2.step == 2 && w2.make == "Zzyzx Motors") Report.ok("Manual Entry accepts a manufacturer that is not listed") else Report.bad("Manual make step=${w2.step} make=${w2.make}")
        tap("model:manual"); idle(200)
        val d2 = org.robolectric.shadows.ShadowAlertDialog.getLatestAlertDialog()
        findEdit(d2!!.window!!.decorView)?.setText("Rover 9"); d2.getButton(android.app.AlertDialog.BUTTON_POSITIVE).performClick(); idle(500)
        if (w2.step == 3 && w2.model == "Rover 9") Report.ok("Manual Entry accepts a model that is not listed") else Report.bad("Manual model step=${w2.step}")
        waitFor(6000) { (top().findViewWithTag<android.view.View>("refstatus") as? android.widget.TextView)?.text?.toString().orEmpty().startsWith("No reference") }
        idle(300)
        val st = (top().findViewWithTag<android.view.View>("refstatus") as? android.widget.TextView)?.text?.toString().orEmpty()
        if (st.startsWith("No reference picture") && findButton(top(), "Search the web") != null) Report.ok("When no picture is found the wizard says so and offers a web search") else Report.bad("Failed search state: '$st'")
        w2.back(); idle(100)
        if (w2.step == 2) Report.ok("Back returns to the previous step") else Report.bad("Back step=${w2.step}")
        RefImage.http = { null }
        Report.flush("Vehicle wizard")
    }

    private fun findButton(root: android.view.View, text: String): android.widget.Button? {
        if (root is android.widget.Button && root.text.toString().contains(text)) return root
        if (root is android.view.ViewGroup) for (i in 0 until root.childCount) findButton(root.getChildAt(i), text)?.let { return it }
        return null
    }
    private fun findEdit(root: android.view.View): android.widget.EditText? {
        if (root is android.widget.EditText) return root
        if (root is android.view.ViewGroup) for (i in 0 until root.childCount) findEdit(root.getChildAt(i))?.let { return it }
        return null
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class VehiclePhotoTest : SimBase() {
    private fun imageFile(w: Int, h: Int, orientation: Int? = null): android.net.Uri {
        val f = java.io.File(act.cacheDir, "pic_${w}x${h}_${orientation ?: 0}.jpg")
        val b = android.graphics.Bitmap.createBitmap(w, h, android.graphics.Bitmap.Config.ARGB_8888)
        f.outputStream().use { b.compress(android.graphics.Bitmap.CompressFormat.JPEG, 90, it) }
        if (orientation != null) { val e = android.media.ExifInterface(f.path); e.setAttribute(android.media.ExifInterface.TAG_ORIENTATION, orientation.toString()); e.saveAttributes() }
        return android.net.Uri.fromFile(f)
    }
    private fun pickFirstOption() {
        val d = org.robolectric.shadows.ShadowAlertDialog.getLatestAlertDialog()
        org.robolectric.Shadows.shadowOf(d).clickOnItem(1); idle(200)
    }

    @Test
    fun photo() {
        prep(); launch()
        Report.head("Vehicle photo")
        RefImage.http = { null }
        val up = imageFile(40, 20)
        val d1 = VehiclePhoto.decode(act, up)
        if (d1 != null && d1.width == 40 && d1.height == 20) Report.ok("A photo is read at its own size") else Report.bad("Decode ${d1?.width}x${d1?.height}")
        val d2 = VehiclePhoto.decode(act, imageFile(40, 20, android.media.ExifInterface.ORIENTATION_ROTATE_90))
        if (d2 != null && d2.width == 20 && d2.height == 40) Report.ok("A sideways phone photo is turned upright using its orientation tag") else Report.bad("Rotate ${d2?.width}x${d2?.height}")
        val big = VehiclePhoto.decode(act, imageFile(3000, 2000))
        if (big != null && maxOf(big.width, big.height) <= 1500 && maxOf(big.width, big.height) >= 1000) Report.ok("A large photo is shrunk (%dx%d) to keep the app light".format(big.width, big.height)) else Report.bad("Big ${big?.width}x${big?.height}")
        if (VehiclePhoto.decode(act, android.net.Uri.parse("file:///no/such/file.jpg")) == null) Report.ok("A missing or unreadable file gives no picture instead of a crash") else Report.bad("Missing file decoded")

        // wizard step 3: own photo replaces the reference picture and is kept
        val w = VehicleWizard(GaragePage(act)) { }
        w.show(); idle(200)
        w.decor!!.findViewWithTag<android.view.View>("make:Tata").performClick(); idle(200)
        w.decor!!.findViewWithTag<android.view.View>("model:Nexon").performClick(); idle(200)
        waitFor(6000) { (w.decor!!.findViewWithTag<android.view.View>("refstatus") as? android.widget.TextView)?.text?.toString().orEmpty().startsWith("No reference") }
        val btn = w.decor!!.findViewWithTag<android.view.View>("ownphoto")
        if (btn != null) Report.ok("Step 3 offers 'Add my own photo' even when no reference picture is found") else Report.bad("Own photo button missing")
        btn?.performClick(); idle(200)
        val dlg = org.robolectric.shadows.ShadowAlertDialog.getLatestAlertDialog()
        if (dlg != null && dlg.isShowing) Report.ok("It asks: take a photo or choose from gallery") else Report.bad("Chooser not shown")
        pickFirstOption()
        val started = org.robolectric.Shadows.shadowOf(act).peekNextStartedActivityForResult()
        if (started != null && started.intent.action == android.content.Intent.ACTION_OPEN_DOCUMENT && started.requestCode == VehiclePhoto.REQ_PICK) Report.ok("Choose from gallery opens the phone's image picker") else Report.bad("Gallery intent ${started?.intent?.action} ${started?.requestCode}")
        VehiclePhoto.result(act, VehiclePhoto.REQ_PICK, true, up); idle(300)
        if (w.decor!!.findViewWithTag<android.view.View>("refimage") != null) Report.ok("The chosen photo is shown in step 3") else Report.bad("Photo not shown")
        w.decor!!.findViewWithTag<android.view.View>("ownphoto")?.let { Report.ok("The button changes to 'Change my photo'") } ?: Report.bad("Button gone")
        val before = Db.vehicles().map { it.id }.toSet()
        (allButtons(w.decor!!).firstOrNull { it.text.toString().contains("Register") })?.performClick(); idle(400)
        val nv = Db.vehicles().firstOrNull { it.id !in before }
        val kept = nv?.let { RefImage.load(act, it.id) }
        if (nv != null && kept != null && kept.width == 40) Report.ok("Register keeps the user's own photo with the new vehicle") else Report.bad("Own photo not kept: ${nv?.name} ${kept?.width}")

        // Garage: tapping the picture changes the photo of an existing vehicle
        if (nv != null) {
            showPage("Garage")
            val thumb = act.pages["Garage"]!!.view.findViewWithTag<android.view.View>("photo:${nv.id}")
            if (thumb != null) Report.ok("Each vehicle's picture in Garage can be tapped") else Report.bad("No thumbnail tag")
            thumb?.performClick(); idle(200)
            pickFirstOption()
            VehiclePhoto.result(act, VehiclePhoto.REQ_PICK, true, imageFile(80, 60)); idle(400)
            val again = RefImage.load(act, nv.id)
            if (again != null && again.width == 80 && again.height == 60) Report.ok("The new photo replaces the old one for that vehicle") else Report.bad("Replace failed ${again?.width}x${again?.height}")
            // cancelled and failed picks change nothing
            thumb?.let { showPage("Garage"); act.pages["Garage"]!!.view.findViewWithTag<android.view.View>("photo:${nv.id}")?.performClick(); idle(200) }
            pickFirstOption()
            VehiclePhoto.result(act, VehiclePhoto.REQ_PICK, false, null); idle(200)
            if (RefImage.load(act, nv.id)?.width == 80) Report.ok("Cancelling the picker leaves the photo as it was") else Report.bad("Cancel changed photo")
        }
        Report.flush("Vehicle photo")
    }

    private fun allButtons(root: android.view.View, out: MutableList<android.widget.Button> = ArrayList()): List<android.widget.Button> {
        if (root is android.widget.Button) out += root
        if (root is android.view.ViewGroup) for (i in 0 until root.childCount) allButtons(root.getChildAt(i), out)
        return out
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class OdometerPidTest : SimBase() {
    @Test
    fun odometer() {
        prep(); launch()
        Report.head("Odometer from the car (PID A6)")
        val v = Db.activeVehicle(); v.fuel = "Petrol"; v.odoKm = 1000.0; Db.saveVehicle(v); ObdManager.reloadVehicle()
        val pids = setOf(0x01, 0x04, 0x05, 0x0C, 0x0D, 0x0F, 0x10, 0x11, 0x2F, 0x20, 0x40, 0x60, 0x80, 0xA0, 0xA6)
        lateinit var emu: EmuTransport
        ObdManager.connect(act) { EmuTransport({ EmuTransport.Car(820.0, 0.0) }, pids).also { emu = it } }
        if (!waitFor(20_000) { ObdManager.state == ObdManager.State.CONNECTED }) { Report.bad("Did not connect to the emulator"); Report.flush("Odometer PID"); return }
        if (0xA6 in ObdManager.supported) Report.ok("The car reports the odometer PID as supported") else Report.bad("A6 not in supported PIDs: ${ObdManager.supported}")
        if (Math.abs(ObdManager.vehicle.odoKm - 45230.5) < 0.06) Report.ok("At connect the vehicle odometer is taken from the car: %.1f km (was 1000)".format(ObdManager.vehicle.odoKm)) else Report.bad("Odometer at connect ${ObdManager.vehicle.odoKm}")
        emu.odoKm = 45233.7
        val moved = waitFor(30_000) { Math.abs(ObdManager.vehicle.odoKm - 45233.7) < 0.06 }
        if (moved) Report.ok("While connected the odometer follows the car: %.1f km".format(ObdManager.vehicle.odoKm)) else Report.bad("Odometer stayed at ${ObdManager.vehicle.odoKm}")
        if (Math.abs((ObdManager.values[0xA6] ?: 0.0) - 45233.7) < 0.06) Report.ok("The live value of PID A6 is %.1f km".format(ObdManager.values[0xA6])) else Report.bad("values[A6]=${ObdManager.values[0xA6]}")
        disconnectAndWait()
        val saved = Db.vehicle(v.id)!!.odoKm
        if (Math.abs(saved - 45233.7) < 0.06) Report.ok("The odometer is saved with the vehicle when the connection ends (%.1f km)".format(saved)) else Report.bad("Saved odometer $saved")
        Report.flush("Odometer PID")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class HomeWidgetsTest : SimBase() {
    private fun distinct(b: android.graphics.Bitmap): Int {
        val seen = HashSet<Int>()
        var y = 0
        while (y < b.height) { var x = 0; while (x < b.width) { seen.add(b.getPixel(x, y)); x += 3 }; y += 3 }
        return seen.size
    }

    private fun sig(b: android.graphics.Bitmap): Long {
        var h = 1125899906842597L
        var y = 0
        while (y < b.height) { var x = 0; while (x < b.width) { h = 31 * h + b.getPixel(x, y); x += 2 }; y += 2 }
        return h
    }

    @Test
    fun widgets() {
        prep(); launch()
        Report.head("Home-screen widgets (7 extra types)")
        val ctx = act.applicationContext
        val v = Db.activeVehicle(); v.fuel = "Petrol"; v.odoKm = 20000.0; v.tankL = 40.0; Db.saveVehicle(v); ObdManager.reloadVehicle()
        val offline = HashMap<String, Long>()
        for (cls in Widgets.providers) {
            val w = cls.getDeclaredConstructor().newInstance() as CardWidget
            val b = w.render(ctx)
            if (b.width > 100 && b.height > 100 && distinct(b) > 6) Report.ok("${w.label}: draws a ${b.width}x${b.height} picture while not connected") else Report.bad("${w.label}: empty picture while offline")
            offline[w.label] = sig(b)
        }
        Report.ok("${Widgets.providers.size} widget types are registered")
        val pids = setOf(0x01, 0x04, 0x05, 0x0C, 0x0D, 0x0F, 0x10, 0x11, 0x2F, 0x20, 0x40, 0x60, 0x80, 0xA0)
        ObdManager.connect(act) { EmuTransport({ EmuTransport.Car(2100.0, 54.0) }, pids) }
        if (!waitFor(20_000) { ObdManager.state == ObdManager.State.CONNECTED && ObdManager.values[0x0D] != null && ObdManager.values[0x2F] != null }) {
            Report.bad("Did not connect to the emulator"); Report.flush("Home widgets"); return
        }
        for (cls in listOf(SpeedWidget::class.java, FuelWidget::class.java, BatteryWidget::class.java)) {
            val w = cls.getDeclaredConstructor().newInstance() as CardWidget
            val now = sig(w.render(ctx))
            if (now != offline[w.label]) Report.ok("${w.label}: the picture changes when the car is connected") else Report.bad("${w.label}: no change after connecting")
        }
        disconnectAndWait()
        val t = Trip(System.currentTimeMillis() - 3_600_000L, v.id).apply { end = System.currentTimeMillis() - 1_800_000L; distanceKm = 24.0; fuel = 2.0; movingS = 1500.0; maxSpeed = 88.0; fuelPrice = 100.0 }
        Db.insertTrip(t)
        val item = MaintItem(0, v.id, "Test oil change", 1000.0, 0, 15000.0, System.currentTimeMillis())
        Db.maintItems(v.id).forEach { Db.deleteMaint(it.id) }
        Db.saveMaint(item)
        Db.saveDoc(VDoc(0, v.id, "Insurance", "Insurance", "P1", "", 0, System.currentTimeMillis() + 10 * 86_400_000L, "", "", "", System.currentTimeMillis()))
        for (cls in listOf(LastTripWidget::class.java, ServiceWidget::class.java, DocsWidget::class.java, MonthWidget::class.java)) {
            val w = cls.getDeclaredConstructor().newInstance() as CardWidget
            val now = sig(w.render(ctx))
            if (now != offline[w.label]) Report.ok("${w.label}: shows the saved data (picture differs from the empty state)") else Report.bad("${w.label}: still the empty picture after data was saved")
        }
        try { Widgets.updateAll(ctx, true); Report.ok("Refreshing all widgets runs without error") } catch (e: Exception) { Report.bad("updateAll failed: $e") }
        Report.flush("Home widgets")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class TripExcelAndMapZoomTest : SimBase() {
    private fun xml(zip: ByteArray, name: String): String {
        val z = java.util.zip.ZipInputStream(java.io.ByteArrayInputStream(zip))
        while (true) { val e = z.nextEntry ?: return ""; if (e.name == name) return z.readBytes().toString(Charsets.UTF_8) }
    }

    private fun ev(down: Long, t: Long, action: Int, xs: FloatArray, ys: FloatArray): android.view.MotionEvent {
        val n = xs.size
        val pp = Array(n) { android.view.MotionEvent.PointerProperties().apply { id = it; toolType = android.view.MotionEvent.TOOL_TYPE_FINGER } }
        val pc = Array(n) { android.view.MotionEvent.PointerCoords().apply { x = xs[it]; y = ys[it]; pressure = 1f; size = 1f } }
        return android.view.MotionEvent.obtain(down, t, action, n, pp, pc, 0, 0, 1f, 1f, 0, 0, 0, 0)
    }

    @Test
    fun excelAndZoom() {
        prep(); launch()
        Report.head("Trip Excel export and replay-map pinch zoom")
        val v = Db.activeVehicle()
        val t0 = System.currentTimeMillis() - 3_600_000L
        val t = Trip(t0, v.id).apply { end = t0 + 23 * 60_000L; distanceKm = 12.03; fuel = 0.49; movingS = 1200.0; maxSpeed = 41.0; maxRpm = 2614.0; maxCoolant = 90.0; hardBrake = 1; idleS = 120.0 }
        Db.insertTrip(t)
        for (i in 0 until 120) Db.insertTrack(t.id, TrackPoint(t0 + i * 1000L, 22.3797 + i * 0.0001, 69.8375 + i * 0.0001, 20.0 + i % 20, 1500.0 + i * 5, 20.0, mapOf(0x49 to 22.4, 0x2F to 7.5, 0x05 to 57.0, 0x42 to 14.1, 0x7A to 1.25)))
        val track = Db.track(t.id)
        val withPids = track.count { it.pids?.get(0x05) == 57.0 && it.pids?.get(0x42) == 14.1 }
        if (withPids == 120) Report.ok("Every recorded second keeps its extra readings in the database (120 of 120)") else Report.bad("Only $withPids of ${track.size} points kept their PID readings")
        val bytes = XlsxBook.build(XlsxBook.tripBook(t, track, "Test Town GJ Start Road", "Other Town GJ End Road"))
        val wb = xml(bytes, "xl/workbook.xml")
        if (wb.contains("Driving records") && wb.contains("Driving Details")) Report.ok("The workbook has the two sheets: Driving records and Driving Details") else Report.bad("Sheets missing: $wb")
        val s1 = xml(bytes, "xl/worksheets/sheet1.xml"); val s2 = xml(bytes, "xl/worksheets/sheet2.xml")
        val summaryOk = listOf("Departure time", "Arrival time", "Safety score", "Rapid Decel.", "Max RPM", "23 minutes", "12.03").all { s1.contains(it) }
        if (summaryOk) Report.ok("The summary sheet carries departure, arrival, time, distance, scores, events, speeds and RPM") else Report.bad("Summary sheet incomplete")
        val rows = Regex("<row ").findAll(s2).count()
        if (rows == 122) Report.ok("The details sheet has a heading, a header row and ${rows - 2} second-by-second rows") else Report.bad("Details rows = $rows (expected 122)")
        if (s2.contains("<v>22.3797</v>")) Report.ok("Latitude is stored as a number so Excel can sort and chart it") else Report.bad("Latitude cell not numeric: ${s2.take(900)}")
        val hdr = Regex("<c r=\"[A-Z]+2\" t=\"inlineStr\" s=\"2\">").findAll(s2).count()
        if (hdr == 28) Report.ok("The details header row has all 28 columns in grey bold, like the original file") else Report.bad("Header cells: $hdr (expected 28)")
        if (s2.contains("Control Module Voltage") && s2.contains("Exhaust Gas Temperature - Bank2 Sensor1") && s2.contains("Particulate Filter (PF) Bank1 Inlet Temperature")) Report.ok("Column names match the original (…Control Module Voltage as the last one)") else Report.bad("Column names differ")
        if (s2.contains("<v>14.1</v>") && s2.contains("<v>57</v>") && s2.contains("<v>22.4</v>") && s2.contains("<v>1.3</v>")) Report.ok("PID readings (voltage, coolant, pedal, filter pressure) are written into their columns") else Report.bad("PID values missing in sheet 2")
        if (s1.contains("Test Town GJ Start Road") && s1.contains("Other Town GJ End Road")) Report.ok("Departure and arrival place names are written") else Report.bad("Place names missing")
        if (s1.contains("<mergeCell ref=\"A1:D1\"/>") && s2.contains("<mergeCell ref=\"A1:AB1\"/>")) Report.ok("Title rows are merged across the table like the original") else Report.bad("Merged title cells missing")
        // speed profile card on the trip page: 10 s stopped, 20 s at 30, 30 s at 60, 40 s at 100 km/h
        val t2 = Trip(t0 + 7_200_000L, v.id).apply { end = t0 + 7_300_000L; distanceKm = 5.0 }
        Db.insertTrip(t2)
        val sp = doubleArrayOf(0.0, 30.0, 60.0, 100.0); val len = intArrayOf(11, 20, 30, 40)
        var spT = t2.start
        for (b in 0..3) for (k in 0 until len[b]) { Db.insertTrack(t2.id, TrackPoint(spT, 22.3 + spT % 1000 * 1e-6, 69.8, sp[b], 1500.0, sp[b])); spT += 1000L }
        act.selectedTripId = t2.id
        act.show("TripDetail"); idle(500); val dp = act.pages["TripDetail"]!!
        val dt = allViews(dp.view).filterIsInstance<android.widget.TextView>().joinToString(" | ") { it.text.toString() }
        if (dt.contains("Speed profile") && dt.contains("City speed") && dt.contains("Road speed") && dt.contains("Highway speed") && dt.contains("Stopped")) Report.ok("Trip details show the Speed profile card with Stopped, City, Road and Highway rows") else Report.bad("Speed profile card missing: ${dt.take(600)}")
        if (dt.contains("1 stop") && Regex("2.\\d km|1\\.[0-9] km|0\\.[0-9] km").containsMatchIn(dt)) Report.ok("Stop count and per-band distance are shown") else Report.bad("Stop count or distance missing: ${dt.take(900)}")
        TripPlaces.lookup = { _, _, _ -> "Fake Place GJ Spot" }
        if (TripPlaces.name(act, 22.38, 69.84) == "Fake Place GJ Spot") Report.ok("Place lookup can be replaced and is used for names") else Report.bad("Place lookup")
        TripPlaces.lookup = { _, _, _ -> null }
        if (TripPlaces.name(act, 22.38, 69.84).startsWith("22.38")) Report.ok("Without a place name (offline) the coordinates are written instead") else Report.bad("Offline fallback missing")
        val tmp = java.io.File.createTempFile("trip", ".xlsx"); tmp.writeBytes(bytes)
        try {
            val zf = java.util.zip.ZipFile(tmp); val n = zf.size(); zf.close()
            Report.ok("The .xlsx is a valid zip package with $n parts")
        } catch (e: Exception) { Report.bad("Not a valid zip: $e") }
        tmp.delete()

        val m = TileMapView(act)
        m.measure(android.view.View.MeasureSpec.makeMeasureSpec(1000, android.view.View.MeasureSpec.EXACTLY), android.view.View.MeasureSpec.makeMeasureSpec(1000, android.view.View.MeasureSpec.EXACTLY))
        m.layout(0, 0, 1000, 1000)
        m.setRoute(track.map { it.lat!! to it.lon!! }, track.map { it.speed }, emptyList(), "Start", "End")
        val z0 = m.zoomLevel()
        m.zoomBy(2f)
        if (m.zoomLevel() == z0 + 1) Report.ok("Zooming in by 2x moves the map one level closer ($z0 → ${m.zoomLevel()})") else Report.bad("zoom ${m.zoomLevel()} after zoom in from $z0")
        m.zoomBy(0.5f)
        if (m.zoomLevel() == z0) Report.ok("Zooming out by 2x goes back to level $z0") else Report.bad("zoom ${m.zoomLevel()} after zoom out")
        m.panBy(100f, 50f); Report.ok("Dragging the map moves it without error")

        // real finger gestures
        var tt = 1000L
        m.dispatchTouchEvent(ev(tt, tt, android.view.MotionEvent.ACTION_DOWN, floatArrayOf(400f), floatArrayOf(500f)))
        m.dispatchTouchEvent(ev(tt, tt + 40, android.view.MotionEvent.ACTION_UP, floatArrayOf(400f), floatArrayOf(500f)))
        m.dispatchTouchEvent(ev(tt + 120, tt + 120, android.view.MotionEvent.ACTION_DOWN, floatArrayOf(400f), floatArrayOf(500f)))
        m.dispatchTouchEvent(ev(tt + 120, tt + 160, android.view.MotionEvent.ACTION_UP, floatArrayOf(400f), floatArrayOf(500f)))
        if (m.zoomLevel() == z0 + 1) Report.ok("Double-tap zooms in one level") else Report.bad("Double-tap: zoom ${m.zoomLevel()} (was $z0)")
        val zb = m.zoomLevel()
        tt = 5000L
        val d0 = tt
        m.dispatchTouchEvent(ev(d0, tt, android.view.MotionEvent.ACTION_DOWN, floatArrayOf(450f), floatArrayOf(500f)))
        tt += 20
        m.dispatchTouchEvent(ev(d0, tt, android.view.MotionEvent.ACTION_POINTER_DOWN or (1 shl android.view.MotionEvent.ACTION_POINTER_INDEX_SHIFT), floatArrayOf(450f, 550f), floatArrayOf(500f, 500f)))
        for (step in 1..14) {
            tt += 20
            val gap = 100f + step * 40f
            m.dispatchTouchEvent(ev(d0, tt, android.view.MotionEvent.ACTION_MOVE, floatArrayOf(500f - gap / 2, 500f + gap / 2), floatArrayOf(500f, 500f)))
        }
        tt += 20
        m.dispatchTouchEvent(ev(d0, tt, android.view.MotionEvent.ACTION_POINTER_UP or (1 shl android.view.MotionEvent.ACTION_POINTER_INDEX_SHIFT), floatArrayOf(250f, 750f), floatArrayOf(500f, 500f)))
        m.dispatchTouchEvent(ev(d0, tt + 20, android.view.MotionEvent.ACTION_UP, floatArrayOf(250f), floatArrayOf(500f)))
        if (m.zoomLevel() > zb) Report.ok("Spreading two fingers zooms in ($zb → ${m.zoomLevel()})") else Report.bad("Pinch out: zoom ${m.zoomLevel()} (was $zb)")
        val zc = m.zoomLevel()
        tt = 9000L
        val d1 = tt
        m.dispatchTouchEvent(ev(d1, tt, android.view.MotionEvent.ACTION_DOWN, floatArrayOf(250f), floatArrayOf(500f)))
        tt += 20
        m.dispatchTouchEvent(ev(d1, tt, android.view.MotionEvent.ACTION_POINTER_DOWN or (1 shl android.view.MotionEvent.ACTION_POINTER_INDEX_SHIFT), floatArrayOf(250f, 750f), floatArrayOf(500f, 500f)))
        for (step in 1..14) {
            tt += 20
            val gap = 500f - step * 30f
            m.dispatchTouchEvent(ev(d1, tt, android.view.MotionEvent.ACTION_MOVE, floatArrayOf(500f - gap / 2, 500f + gap / 2), floatArrayOf(500f, 500f)))
        }
        tt += 20
        m.dispatchTouchEvent(ev(d1, tt, android.view.MotionEvent.ACTION_POINTER_UP or (1 shl android.view.MotionEvent.ACTION_POINTER_INDEX_SHIFT), floatArrayOf(425f, 575f), floatArrayOf(500f, 500f)))
        m.dispatchTouchEvent(ev(d1, tt + 20, android.view.MotionEvent.ACTION_UP, floatArrayOf(425f), floatArrayOf(500f)))
        if (m.zoomLevel() < zc) Report.ok("Pinching two fingers together zooms out ($zc → ${m.zoomLevel()})") else Report.bad("Pinch in: zoom ${m.zoomLevel()} (was $zc)")
        m.draw(android.graphics.Canvas(android.graphics.Bitmap.createBitmap(1000, 1000, android.graphics.Bitmap.Config.ARGB_8888)))
        Report.ok("The map still draws after zooming")
        Report.flush("Trip Excel and map zoom")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class FuelioExcelTest : SimBase() {
    private fun sheet(bytes: ByteArray): String {
        val z = java.util.zip.ZipInputStream(java.io.ByteArrayInputStream(bytes))
        while (true) { val e = z.nextEntry ?: return ""; if (e.name == "xl/worksheets/sheet1.xml") return z.readBytes().toString(Charsets.UTF_8) }
    }

    @Test
    fun fuelio() {
        prep(); launch()
        Report.head("Fuel log in Fuelio layout (Excel and CSV)")
        act.show("Fuel"); idle(500)
        val fv = act.pages["Fuel"]!!.view
        val imp = fv.findViewWithTag<android.view.View>("fuel_import"); val exp = fv.findViewWithTag<android.view.View>("fuel_export")
        val par = imp?.parent as? android.view.ViewGroup
        if (imp != null && exp != null && par != null && exp.parent === par && par.indexOfChild(imp) == par.childCount - 3 && par.indexOfChild(exp) == par.childCount - 2) Report.ok("Import and Export are icons placed just left of the + button") else Report.bad("Import/Export icons not in place (import=$imp export=$exp)")
        val labels = allViews(fv).filterIsInstance<android.widget.TextView>().map { it.text.toString() }
        if (labels.none { it == "Import CSV" || it == "Export CSV" || it == "Import" || it == "Export" }) Report.ok("The old text buttons are gone from the Fuel page") else Report.bad("Old buttons still present: $labels")
        // 1. a Fuelio .xlsx exactly as exported by another app (dates as real dates, many numbers stored as text)
        val src = javaClass.classLoader!!.getResourceAsStream("fuelio_sample.xlsx")!!.readBytes()
        val p = FuelImport.parse(FuelImport.decodeAny(src))
        if (p.rows.size == 6) Report.ok("A Fuelio .xlsx file is read: ${p.rows.size} fill-ups") else Report.bad("xlsx rows = ${p.rows.size}, note ${p.note}")
        val f0 = p.rows.firstOrNull()
        val cal = java.util.Calendar.getInstance().apply { timeInMillis = f0?.t ?: 0L }
        if (f0 != null && cal.get(java.util.Calendar.YEAR) == 2024 && cal.get(java.util.Calendar.MONTH) == 7 && cal.get(java.util.Calendar.DAY_OF_MONTH) == 23) Report.ok("Date cells (dd-mm-yyyy) are read as 23 Aug 2024") else Report.bad("First date wrong")
        val l5 = p.rows.getOrNull(5)
        if (l5 != null && Math.abs(l5.qty - 36.73) < 0.001 && Math.abs(l5.cost - 3911.75) < 0.001 && l5.odo == 24959.0) Report.ok("Numbers stored as text (36.730000000000004) are read as numbers") else Report.bad("Row 6: ${l5?.qty} ${l5?.cost}")
        if (l5 != null && l5.place == "Town" && l5.note == "Note & more" && l5.lat != null && Math.abs(l5.lat!! - 22.370175753759682) < 1e-9) Report.ok("City, notes (with &) and GPS position are read") else Report.bad("City/notes/lat not read")
        if (p.rows.sumOf { it.qty }.let { Math.abs(it - (40.19 + 35.35 + 39.01 + 15.58 + 42.16 + 36.73)) < 0.01 }) Report.ok("Fuel total matches the file") else Report.bad("Fuel total differs")

        // 2. export from the app
        val vid = ObdManager.vehicle.id
        val mk = { d: Int, odo: Double, q: Double, c: Double, full: Boolean, note: String -> FuelLog(0, vid, System.currentTimeMillis() - d * 86_400_000L, odo, q, c, full, note, "Pump A", 22.37, 69.84, "") }
        val logs = listOf(mk(30, 1000.0, 40.0, 4000.0, true, ""), mk(20, 1400.0, 20.0, 2000.0, false, ""), mk(10, 1800.0, 20.0, 2100.0, true, "after trip"), mk(2, 2200.0, 35.0, 3600.0, true, "last [missed]"))
        val x = FuelImport.exportXlsx("Test car", logs, "fuel-log-2026-12-01")
        val sx = sheet(x)
        val head = Regex("<c r=\"[A-U]5\" t=\"inlineStr\" s=\"0\"><is><t xml:space=\"preserve\">([^<]*)</t>").findAll(sx).map { it.groupValues[1] }.toList()
        if (head == FuelImport.COLUMNS && head.size == 21 && head[5] == "km/l" && head[20] == "lastupdated") Report.ok("The Excel header row has the 21 Fuelio columns in the same order (Date … lastupdated)") else Report.bad("Header: $head")
        val st = java.util.zip.ZipInputStream(java.io.ByteArrayInputStream(x)).let { z -> var r = ""; while (true) { val e = z.nextEntry ?: break; if (e.name == "xl/styles.xml") r = z.readBytes().toString(Charsets.UTF_8) }; r }
        if (st.contains("numFmtId=\"164\" formatCode=\"dd\\-mm\\-yyyy\"")) Report.ok("The dd-mm-yyyy date format is defined in the workbook styles") else Report.bad("Date format 164 missing from styles")
        if (sx.contains("## Vehicle") && sx.contains("## Log") && sx.contains("ImportCSVDateFormat") && sx.contains("yyyy-MM-dd HH:mm")) Report.ok("The ## Vehicle and ## Log blocks are written like the original") else Report.bad("Vehicle / Log blocks missing")
        if (Regex("<c r=\"A6\" s=\"5\"><v>[0-9.]+</v></c>").containsMatchIn(sx)) Report.ok("Dates are real Excel dates formatted dd-mm-yyyy") else Report.bad("Date cell: ${sx.substringAfter("r=\"A6\"").take(80)}")
        val back = FuelImport.parse(FuelImport.decodeAny(x))
        if (back.rows.size == 4 && Math.abs(back.rows.sumOf { it.qty } - 115.0) < 0.01 && back.rows.count { it.missed } == 1) Report.ok("The exported .xlsx imports back into the app with the same 4 fill-ups") else Report.bad("Round trip ${back.rows.size}")
        val csv = FuelImport.export("Test car", logs)
        val csvHead = csv.lines().first { it.startsWith("\"Date\"") }
        if (csvHead.split(",").size == 21 && csvHead.contains("\"km/l\"") && csvHead.endsWith("\"lastupdated\"")) Report.ok("The CSV export has the same 21 columns") else Report.bad("CSV header $csvHead")
        val kml = Regex("<c r=\"F8\" s=\"0\"><v>([0-9.]+)</v>").find(sx)?.groupValues?.get(1)?.toDoubleOrNull()
        // third log (row 8): odo 1800 − 1000 = 800 km over 40 litres (20 partial + 20) = 20 km/l
        if (kml != null && Math.abs(kml - 800.0 / 40.0) < 0.01) Report.ok("km/l is worked out like Fuelio: distance since the last full tank ÷ fuel since then (%.2f)".format(kml)) else Report.bad("km/l cell: $kml")
        if (FuelImport.parse(csv).rows.size == 4) Report.ok("The CSV export still imports back (4 fill-ups)") else Report.bad("CSV round trip failed")
        Report.flush("Fuelio Excel")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class FuelStatsPageTest : SimBase() {
    private fun day(y: Int, m: Int, d: Int): Long = java.util.Calendar.getInstance().apply { clear(); set(y, m - 1, d, 12, 0, 0) }.timeInMillis
    private fun near(a: Double?, b: Double, tol: Double = 0.01) = a != null && Math.abs(a - b) <= tol

    private fun texts(v: android.view.View): String = allViews(v).filterIsInstance<android.widget.TextView>().joinToString(" | ") { it.text.toString() }
    private fun tap(v: android.view.View, label: String): Boolean {
        val b = allViews(v).firstOrNull { it is android.widget.TextView && it.text.toString() == label && it.hasOnClickListeners() } ?: return false
        b.performClick(); idle(400); return true
    }

    @Test
    fun stats() {
        prep(); launch()
        Report.head("Fuel stats: Fill-ups, Costs, Distance and charts")
        fun fi(t: Long, odo: Double, q: Double, c: Double, since: Double, econ: Double?) = FillInfo(FuelLog(0, 1, t, odo, q, c, true, "", "", null, null, ""), since, econ, 0.0, 0.0, 0)
        val info = listOf(fi(day(2025, 11, 10), 1000.0, 30.0, 3000.0, 0.0, null), fi(day(2025, 12, 5), 1400.0, 20.0, 2000.0, 400.0, 20.0),
            fi(day(2026, 11, 20), 2000.0, 40.0, 4000.0, 600.0, 15.0), fi(day(2026, 12, 2), 2300.0, 30.0, 3300.0, 300.0, 10.0)).reversed()
        val r = FuelStats.compute(info, day(2026, 12, 15))
        if (r.count.total == 4.0 && r.count.thisYear == 2.0 && r.count.thisMonth == 1.0 && r.count.prevYear == 2.0 && r.count.prevMonth == 1.0) Report.ok("Fill-up counts split correctly: 4 total, 2 this year, 1 this month, 2 previous year, 1 previous month") else Report.bad("counts ${r.count.total}/${r.count.thisYear}/${r.count.thisMonth}/${r.count.prevYear}/${r.count.prevMonth}")
        if (near(r.cost.total, 12300.0) && near(r.cost.thisYear, 7300.0) && near(r.cost.prevYear, 5000.0) && near(r.cost.thisMonth, 3300.0) && near(r.cost.prevMonth, 4000.0)) Report.ok("Costs split by year and month (12,300 / 7,300 / 5,000 / 3,300 / 4,000)") else Report.bad("costs ${r.cost.total} ${r.cost.thisYear} ${r.cost.prevYear}")
        if (near(r.distTotal, 1300.0) && near(r.dist.thisMonth, 300.0) && near(r.dist.prevMonth, 600.0) && near(r.dist.thisYear, 900.0) && near(r.lastOdo, 2300.0)) Report.ok("Distance: 1,300 km overall, last odometer 2,300, 300 km this month") else Report.bad("dist ${r.distTotal} ${r.dist.thisMonth}")
        if (near(r.minFill, 20.0) && near(r.maxFill, 40.0) && near(r.econAvg, 15.0) && near(r.econBest, 20.0) && near(r.econWorst, 10.0)) Report.ok("Min / max fill-up and average / best / worst consumption are right") else Report.bad("fill/econ ${r.minFill} ${r.maxFill} ${r.econAvg}")
        if (near(r.lowBill, 2000.0) && near(r.highBill, 4000.0) && near(r.bestPrice, 100.0) && near(r.worstPrice, 110.0)) Report.ok("Lowest / highest bill and best / worst price are right") else Report.bad("bills ${r.lowBill} ${r.highBill} ${r.bestPrice} ${r.worstPrice}")
        if (near(r.ckmBest, 5.0) && near(r.ckmWorst, 11.0) && near(r.ckmAvg, (5.0 + 4000.0 / 600 + 11.0) / 3, 0.001)) Report.ok("Cost per kilometre: best 5.00, worst 11.00, average %.3f".format(r.ckmAvg)) else Report.bad("ckm ${r.ckmAvg} ${r.ckmBest} ${r.ckmWorst}")
        if (r.days == 387 && near(r.costPerDay, 12300.0 / 387, 0.01) && near(r.kmPerDay, 1300.0 / 387, 0.01)) Report.ok("Average cost and distance per day use the 387 days between first and last fill-up") else Report.bad("days ${r.days} ${r.costPerDay}")
        if (r.months.size == 12 && near(r.months.last().cost, 3300.0) && near(r.months[10].cost, 4000.0)) Report.ok("The 12-month chart data has this month's 3,300 and last month's 4,000") else Report.bad("months ${r.months.map { it.cost }}")
        val ma = FuelStats.movingAvg(listOf(20.0, 15.0, 10.0, 16.0), 3)
        if (near(ma[0], 20.0) && near(ma[1], 17.5) && near(ma[2], 15.0) && near(ma[3], 13.6667, 0.001)) Report.ok("3-fill moving average is right") else Report.bad("moving avg $ma")

        // the page itself
        val v = ObdManager.vehicle
        val now = System.currentTimeMillis()
        val rows = listOf(fi(now - 200 * 86_400_000L, 1000.0, 30.0, 3000.0, 0.0, null), fi(now - 150 * 86_400_000L, 1400.0, 20.0, 2000.0, 400.0, 20.0),
            fi(now - 60 * 86_400_000L, 2000.0, 40.0, 4000.0, 600.0, 15.0), fi(now - 5 * 86_400_000L, 2300.0, 30.0, 3300.0, 300.0, 10.0))
        for (x in rows) Db.saveFuel(FuelLog(0, v.id, x.log.t, x.log.odo, x.log.qty, x.log.cost, true, "", "", null, null, ""))
        act.show("Fuel"); idle(500)
        val pv = act.pages["Fuel"]!!.view
        if (!tap(pv, "Stats")) { Report.bad("No Stats button"); Report.flush("Fuel stats"); return }
        var t = texts(pv)
        val ok1 = listOf("Fill-ups", "Costs", "Distance", "This year", "This month", "Previous year", "Previous month", "Min fill-up", "Max fill-up", "Average fuel consumption", "Best fuel consumption", "Worst fuel consumption").all { t.contains(it) }
        if (ok1) Report.ok("Fill-ups tab shows the Fill-ups, Fuel and Average fuel consumption cards with all period labels") else Report.bad("Fill-ups tab text: ${t.take(400)}")
        tap(pv, "Costs"); t = texts(pv)
        val ok2 = listOf("BILLS", "FUEL PRICE", "Lowest bill", "Highest bill", "Best price", "Worst price", "Average cost per kilometre", "AVERAGE COST PER DAY", "AVERAGE COST PER MONTH").all { t.contains(it) }
        if (ok2) Report.ok("Costs tab shows bills, fuel price, cost per kilometre and cost per day / month") else Report.bad("Costs tab text: ${t.take(500)}")
        tap(pv, "Distance"); t = texts(pv)
        val ok3 = listOf("Distance driven", "Last odo counter value", "AVG MILEAGE PER DAY", "AVG MILEAGE PER MONTH").all { t.contains(it) }
        if (ok3) Report.ok("Distance tab shows distance driven, last odometer and average mileage per day / month") else Report.bad("Distance tab text: ${t.take(400)}")
        tap(pv, "Charts"); t = texts(pv)
        val charts = allViews(pv).count { it is LineChart } to allViews(pv).count { it is BarChart }
        if (charts.first >= 4 && charts.second >= 3) Report.ok("Charts page has ${charts.first} line charts and ${charts.second} bar charts (economy, trend, price, cost per km, fill size, monthly spend / fuel / distance / fill-ups)") else Report.bad("Charts: $charts ${t.take(300)}")
        Report.flush("Fuel stats")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class LimitVsActualTest : SimBase() {
    @Test
    fun limits() {
        prep(); launch()
        Report.head("Road speed limit vs actual, corrected limits and hazards in the database")
        val v = Db.activeVehicle()
        val now = System.currentTimeMillis()
        val t0 = now - 200_000L
        val t = Trip(t0, v.id).apply { end = now + 20_000L; distanceKm = 4.0 }
        Db.insertTrip(t)
        var tt = t0
        fun pt(speed: Double, lim: Int?, wid: Long) { Db.insertTrack(t.id, TrackPoint(tt, 22.30 + (tt - t0) * 1e-6, 69.8, speed, 1500.0, speed, null, lim, wid)); tt += 1000L }
        pt(0.0, null, 0)
        repeat(60) { pt(60.0, 50, 111) }      // over by 10 on road 111
        repeat(30) { pt(80.0, 60, 222) }      // over by 20 on road 222
        repeat(40) { pt(40.0, 50, 333) }      // within on road 333
        repeat(20) { pt(45.0, null, 0) }      // no limit data
        RoadData.addHazard("pothole", 22.30, 69.8, "Pothole")
        act.selectedTripId = t.id
        act.show("TripDetail"); idle(500)
        fun txt() = allViews(act.pages["TripDetail"]!!.view).filterIsInstance<android.widget.TextView>().joinToString(" | ") { it.text.toString() }
        var x = txt()
        if (x.contains("Road speed limit vs actual") && x.contains("Within the limit") && x.contains("Over by more than 10") && x.contains("No limit data")) Report.ok("Trip details show the limit-vs-actual card with all four bands") else Report.bad("Card missing: ${x.take(700)}")
        val over0 = Regex("Over the limit for ([^|(]+)\\((\\d+) %").find(x)
        if (over0 != null && over0.groupValues[2] == "69") Report.ok("Time over the limit: ${over0.groupValues[1].trim()} = 69 % of the 130 s with a known limit (90 s over)") else Report.bad("Over-limit line: ${over0?.value} / ${x.take(500)}")
        if (allViews(act.pages["TripDetail"]!!.view).filterIsInstance<android.widget.TextView>().any { it.text.toString() == "PDF" }) Report.ok("Trip details have a PDF button") else Report.bad("PDF button missing")
        if (allViews(act.pages["TripDetail"]!!.view).filterIsInstance<android.widget.TextView>().none { it.text.toString() == "Delete trip" }) Report.ok("Trip details have no Delete trip button") else Report.bad("Delete trip still shown")
        if (!x.contains("Correct ›") && !x.contains("Wrong limit?") && !x.contains("Hazards you reported")) Report.ok("Trip details no longer list roads to correct or hazards (they live in Review)") else Report.bad("Old list still shown: ${x.take(600)}")
        // your real limit for road 222 is 90: saved in the database and applied to this trip at once
        RoadData.setFix(222L, 90, "Test road", 22.3, 69.8)
        if (Db.limitFixes().any { it.way == 222L && it.limit == 90 }) Report.ok("The corrected limit is stored in the database (road 222 → 90)") else Report.bad("Not in the database: ${Db.limitFixes().size} rows")
        if (RoadData.fix(222L) == 90 && Prefs.roadFix.contains("222")) Report.ok("The correction is also mirrored into the settings backup") else Report.bad("Mirror: ${Prefs.roadFix}")
        act.show("Trips"); idle(100); act.show("TripDetail"); idle(500)
        x = txt()
        val over1 = Regex("Over the limit for ([^|(]+)\\((\\d+) %").find(x)
        if (!x.contains("Over by more than 10") && over1 != null && over1.groupValues[2] == "46") Report.ok("After the correction road 222 is within the limit: over only 60 s = 46 %") else Report.bad("After correction: ${over1?.value} / ${x.take(600)}")
        if (!x.contains("set by you") && !x.contains("Remove all")) Report.ok("Trip details show no correction rows or Remove buttons") else Report.bad("Correction rows on trip details")
        act.show("Review"); idle(300)
        val rp = act.pages["Review"] as ReviewPage
        fun rtxt() = allViews(rp.view).filterIsInstance<android.widget.TextView>().joinToString(" | ") { it.text.toString() }
        var rx = rtxt()
        if (rx.contains("Road speed limits") && rx.contains("set by you") && rx.contains("Hazard reports") && rx.contains("Remove all corrections")) Report.ok("Review page lists the corrected limit and the hazard") else Report.bad("Review: ${rx.take(500)}")
        if (rx.contains("No speed limit set")) Report.ok("Review page has the No speed limit set list") else Report.bad("No-limit list missing: ${rx.take(400)}")
        idle(800); rx = rtxt()
        var tries = 0
        while (rx.contains("Checking recent trips") && tries++ < 12) { Thread.sleep(300); idle(300); rx = rtxt() }
        if (rx.contains("No limit") || rx.contains("No gaps") || rx.contains("without a limit")) Report.ok("No-limit list filled from recent trips") else Report.bad("No-limit list not filled: ${rx.takeLast(300)}")
        if (rp.map != null && !rp.map!!.hasRoute() && rp.map!!.pinCount() >= 2) Report.ok("Review map shows ${rp.map!!.pinCount()} pins and no trip route") else Report.bad("Review map: ${rp.map?.pinCount()} route=${rp.map?.hasRoute()}")
        allViews(rp.view).filterIsInstance<android.widget.TextView>().first { it.text.toString() == "Remove" }.performClick(); idle(200)
        if (Db.limitFixes().none { it.way == 222L }) Report.ok("Remove on the Review page deletes the correction") else Report.bad("Fix not removed from Review")
        rp.setLimitAt(22.31, 69.81, 40)
        val pinFix = Db.limitFixes().firstOrNull { it.limit == 40 && Math.abs(it.lat - 22.31) < 1e-6 }
        if (pinFix != null) Report.ok("A pin placed on the map saves a road limit of 40 at that spot") else Report.bad("Pin limit not saved")
        act.show("Review"); idle(200)
        rx = rtxt()
        if (rx.contains("Correct") && rx.contains("Remove")) Report.ok("Review rows have Correct and Remove") else Report.bad("Review rows: ${rx.take(300)}")
        rp.locate(0); idle(50)
        if (rp.map!!.selectedPin() == 0) Report.ok("Tapping a row selects and centres its sign on the map") else Report.bad("locate: ${rp.map!!.selectedPin()}")
        pinFix?.let { RoadData.setFix(it.way, null, "", it.lat, it.lon) }
        RoadData.setFix(222L, 90, "Test road", 22.3, 69.8)
        // the road assistant uses the same stored limit
        if (RoadData.effective(222L, 60) == 90 && RoadData.effective(111L, 50) == 50) Report.ok("Stored limits override the recorded ones; other roads keep theirs") else Report.bad("effective() wrong")
        RoadData.setFix(222L, null, "", 0.0, 0.0)
        if (Db.limitFixes().none { it.way == 222L }) Report.ok("Removing the correction deletes it from the database") else Report.bad("Fix still stored")
        // hazards
        RoadData.reload()
        val before = Db.count("hz_user")
        RoadData.addHazard("bump", 22.31, 69.81, "Speed breaker")
        if (Db.count("hz_user") == before + 1 && Prefs.roadUserHaz.contains("bump")) Report.ok("A reported hazard is stored in the database (and mirrored to the settings)") else Report.bad("Hazard rows ${Db.count("hz_user")} / ${Prefs.roadUserHaz}")
        val id = RoadData.hazardList().first { it.kind == "bump" }.id
        RoadData.deleteHazard(id)
        if (RoadData.hazardList().none { it.kind == "bump" } && Db.count("hz_user") == before) Report.ok("Deleting a hazard removes it from the database") else Report.bad("Hazard not deleted")
        Report.flush("Limit vs actual")
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class ReplayScreenTest : SimBase() {
    @Test
    fun replay() {
        prep(); launch()
        Report.head("Trip replay: player, 3D view, event pins and Drive Data")
        val v = Db.activeVehicle()
        val now = System.currentTimeMillis(); val t0 = now - 400_000L
        val t = Trip(t0, v.id).apply { end = t0 + 130_000L; distanceKm = 3.0 }
        Db.insertTrip(t)
        for (i in 0 until 130) {
            val sp = 30.0 + 20 * Math.sin(i / 10.0)
            Db.insertTrack(t.id, TrackPoint(t0 + i * 1000L, 22.30 + i * 0.0004, 69.80 + i * 0.0002, sp, 1200.0 + 300 * Math.sin(i / 8.0), sp + 1, mapOf(0x11 to 15.0 + i % 20, 0x05 to 88.0, 0x0B to 40.0), 50, 77L))
        }
        Db.insertEvent(DriveEvent("Rapid decel.", 0.4, 40.0, t0 + 60_000L, 22.30 + 60 * 0.0004, 69.80 + 60 * 0.0002, t.id, v.id))
        Prefs.replaySel = "spd,rpm"; Prefs.replayImperial = false; Prefs.replaySpeed = 11
        act.selectedTripId = t.id
        act.show("TripReplay"); idle(600)
        fun txt() = allViews(act.pages["TripReplay"]!!.view).filterIsInstance<android.widget.TextView>().map { it.text.toString() }
        fun click(label: String): Boolean { val tv = allViews(act.pages["TripReplay"]!!.view).filterIsInstance<android.widget.TextView>().firstOrNull { it.text.toString() == label }; return tv?.performClick() ?: false }
        var x = txt().joinToString(" | ")
        if (x.contains("Drive Data") && x.contains("Graph") && x.contains("Text") && x.contains("Select ▾") && x.contains("● Vehicle Speed Sensor") && x.contains("● Engine RPM")) Report.ok("Drive Data panel with Graph/Text tabs, Select and the two default readings") else Report.bad("Panel: ${x.take(500)}")
        if (x.contains("11 x") && x.contains("3D")) Report.ok("Player shows the speed (11 x) and the 3D button") else Report.bad("Player controls missing: ${x.take(300)}")
        click("11 x"); idle(50)
        if (txt().contains("1 x") && Prefs.replaySpeed == 1) Report.ok("Tapping the speed steps it on (11 x → 1 x) and remembers it") else Report.bad("Speed step: ${Prefs.replaySpeed}")
        click("1 x"); click("3 x"); click("7 x"); click("9 x"); idle(50)
        Prefs.replaySpeed = 11
        val t1 = txt().first { Regex("\\d\\d:\\d\\d:\\d\\d").matches(it) }
        click("▶"); idle(3000)
        val t2 = txt().first { Regex("\\d\\d:\\d\\d:\\d\\d").matches(it) }
        if (t1 != t2 && txt().contains("❚❚")) Report.ok("Playing moves the clock ($t1 → $t2)") else Report.bad("Clock did not move: $t1 / $t2")
        click("❚❚"); idle(100)
        // text tab shows the values at this moment
        click("Text"); idle(100)
        x = txt().joinToString(" | ")
        if (x.contains("Vehicle Speed Sensor") && x.contains("km/h") && x.contains("rpm")) Report.ok("Text tab lists the chosen readings with their units at the current moment") else Report.bad("Text tab: ${x.take(500)}")
        click("Graph"); idle(100)
        // 3D view
        val mapV = allViews(act.pages["TripReplay"]!!.view).filterIsInstance<TileMapView>().first()
        click("3D"); idle(100)
        val bmp = android.graphics.Bitmap.createBitmap(600, 800, android.graphics.Bitmap.Config.ARGB_8888)
        mapV.measure(android.view.View.MeasureSpec.makeMeasureSpec(600, android.view.View.MeasureSpec.EXACTLY), android.view.View.MeasureSpec.makeMeasureSpec(800, android.view.View.MeasureSpec.EXACTLY)); mapV.layout(0, 0, 600, 800)
        try { mapV.draw(android.graphics.Canvas(bmp)); if (mapV.isTilt() && txt().contains("2D")) Report.ok("3D view draws (tilted, follows the car) and the button turns into 2D") else Report.bad("3D state: ${mapV.isTilt()}") } catch (e: Throwable) { Report.bad("3D drawing crashed", e) }
        click("2D"); idle(100)
        // road speed limit on the replay map: the data has a 50 limit; the sign follows the replay position
        val rSign = allViews(act.pages["TripReplay"]!!.view).filterIsInstance<LimitSign>().firstOrNull()
        if (rSign != null && rSign.shown.startsWith("50 |")) Report.ok("A road speed limit rSign (${rSign.shown}) is shown on the replay map") else Report.bad("Limit rSign: ${rSign?.shown}")
        RoadData.setFix(77L, 40, "Test", 22.3, 69.8)
        act.show("TripReplay"); idle(400)
        val rSign2 = allViews(act.pages["TripReplay"]!!.view).filterIsInstance<LimitSign>().first()
        if (rSign2.shown.startsWith("40 |")) Report.ok("A limit you corrected is what the replay rSign shows (40)") else Report.bad("Sign after correction: ${rSign2.shown}")
        RoadData.setFix(77L, null, "", 0.0, 0.0)
        // the replay car stays on the map in 2D while playing/seeking
        run {
            val fm = allViews(act.pages["TripReplay"]!!.view).filterIsInstance<TileMapView>().first()
            fm.measure(android.view.View.MeasureSpec.makeMeasureSpec(600, android.view.View.MeasureSpec.EXACTLY), android.view.View.MeasureSpec.makeMeasureSpec(800, android.view.View.MeasureSpec.EXACTLY)); fm.layout(0, 0, 600, 800)
            var outside = 0
            for (i in 0..100) { fm.setProgress(i / 100f); val m = fm.markerScreen(); if (m == null || m.first < 0 || m.first > 600 || m.second < 0 || m.second > 800) outside++ }
            fm.setProgress(1f); fm.setProgress(0f); val m0 = fm.markerScreen()
            if (outside == 0 && m0 != null && m0.first in 0f..600f && m0.second in 0f..800f) Report.ok("The replay car stays on the map while playing and after jumping back to the start") else Report.bad("Car left the map $outside times, start at $m0")
        }
        // event pins: large, tap shows the name
        val map2 = allViews(act.pages["TripReplay"]!!.view).filterIsInstance<TileMapView>().first()
        map2.measure(android.view.View.MeasureSpec.makeMeasureSpec(600, android.view.View.MeasureSpec.EXACTLY), android.view.View.MeasureSpec.makeMeasureSpec(800, android.view.View.MeasureSpec.EXACTLY)); map2.layout(0, 0, 600, 800)
        val pp = map2.pinScreenPos(0)
        if (pp != null && map2.tapAt(pp.first, pp.second) && map2.selectedPin() == 0) Report.ok("Tapping an event pin selects it and shows its name") else Report.bad("Pin tap: $pp / ${map2.selectedPin()}")
        try { map2.draw(android.graphics.Canvas(bmp)); map2.zoomBy(1.8f); map2.draw(android.graphics.Canvas(bmp)); map2.zoomBy(0.4f); map2.draw(android.graphics.Canvas(bmp)); Report.ok("Pins draw at every zoom level (in, out)") } catch (e: Throwable) { Report.bad("Pin drawing crashed", e) }
        map2.tapAt(1f, 1f)
        try { mapV.draw(android.graphics.Canvas(bmp)); if (!mapV.isTilt()) Report.ok("Back to 2D draws normally with the event pin") else Report.bad("Still tilted") } catch (e: Throwable) { Report.bad("2D drawing crashed", e) }
        // Select: pick more data
        click("Select ▾"); idle(200)
        val rDlg = org.robolectric.shadows.ShadowDialog.getLatestDialog()
        val dv = rDlg?.window?.decorView
        val dt = dv?.let { allViews(it).filterIsInstance<android.widget.TextView>().map { tv -> tv.text.toString() } } ?: emptyList()
        if (rDlg != null && dt.contains("Data to display") && dt.any { it.startsWith("change unit") } && dt.any { it.startsWith("Requests:") }) Report.ok("'Data to display' opens with change unit and request counts") else Report.bad("Picker: ${dt.take(20)}")
        val names = dt.filter { it == "Absolute Throttle Position" || it == "Engine Coolant Temperature" || it == "Intake Air Temperature" || it == "Accelerator Pedal Position D" || it.contains("Throttle") || it.contains("Coolant") }
        if (names.isNotEmpty()) Report.ok("Recorded extra readings are offered: ${names.take(3).joinToString(", ")}") else Report.bad("No extra readings offered: ${dt.take(40)}")
        // search
        val search = allViews(dv!!).filterIsInstance<android.widget.EditText>().first()
        search.setText("coolant"); idle(100)
        val after = allViews(dv).filterIsInstance<android.widget.TextView>().map { it.text.toString() }.filter { it.startsWith("Requests:") }
        if (after.size == 1) Report.ok("Search narrows the list (coolant → 1 reading)") else Report.bad("Search left ${after.size} readings")
        search.setText("")
        // tick Coolant, switch units, save
        val coolRow = allViews(dv).filterIsInstance<android.widget.TextView>().first { it.text.toString().contains("Coolant") }
        (coolRow.parent.parent as android.view.View).performClick()
        allViews(dv).filterIsInstance<android.widget.TextView>().first { it.text.toString().startsWith("change unit") }.performClick()
        allViews(dv).filterIsInstance<android.widget.TextView>().first { it.text.toString() == "Save" || false }.let { } 
        allViews(dv).filterIsInstance<android.widget.Button>().first { it.text.toString() == "Save" }.performClick(); idle(200)
        if (Prefs.replaySel.contains("p5") && Prefs.replayImperial) Report.ok("Save keeps the choice (${Prefs.replaySel}) and the unit setting (imperial)") else Report.bad("Saved: ${Prefs.replaySel} / imperial=${Prefs.replayImperial}")
        x = txt().joinToString(" | ")
        if (x.contains("● Coolant temperature")) Report.ok("The new reading appears as a chip") else Report.bad("Chip missing: ${x.take(400)}")
        click("Text"); idle(100)
        x = txt().joinToString(" | ")
        if (x.contains("mph") && x.contains("°F")) Report.ok("Imperial units applied: speed in mph, temperature in °F") else Report.bad("Units: ${x.take(500)}")
        Prefs.replayImperial = false
        val mSign = allViews(act.pages["TripReplay"]!!.view).filterIsInstance<LimitSign>().firstOrNull()
        mSign?.performClick(); idle(100)
        val mDlg = org.robolectric.shadows.ShadowAlertDialog.getLatestAlertDialog()
        if (mSign != null && mDlg != null && mDlg.isShowing) {
            mDlg.listView.performItemClick(null, 3, 3L); idle(100)
            if (RoadData.fix(77L) == 50) Report.ok("Tapping the road mSign opens the limit list; picking 50 saves the correction for that road") else Report.bad("Correction not saved: ${RoadData.fix(77L)}")
            RoadData.setFix(77L, null, "", 22.3, 69.8)
        } else Report.bad("Tap on the limit mSign opened no list (mSign=$mSign)")
        Report.flush("Trip replay")
    }
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class AndroidAutoScreensTest : SimBase() {
    @Test
    fun screens() {
        prep(); launch()
        Report.head("Android Auto: menu and feature screens")
        val v = Db.activeVehicle()
        val now = System.currentTimeMillis()
        val tripRow = Trip(now - 900_000L, v.id).apply { end = now - 300_000L; distanceKm = 12.0; fuel = 1.0; maxSpeed = 80.0 }
        Db.insertTrip(tripRow)
        Db.saveFuel(FuelLog(vehicleId = v.id, t = now - 86_400_000L, odo = 1000.0, qty = 30.0, cost = 3000.0))
        val ctx = androidx.car.app.testing.TestCarContext.createCarContext(org.robolectric.RuntimeEnvironment.getApplication())
        val menu = CarMenuScreen(ctx).onGetTemplate() as androidx.car.app.model.ListTemplate
        val titles = (menu.singleList?.items ?: emptyList()).map { (it as androidx.car.app.model.Row).title.toString() }
        if (titles == listOf("Live data", "Speed limit", "Trip", "Fuel and service", "Report hazard", "Correct speed limit")) Report.ok("Main menu lists the 6 car entries") else Report.bad("Menu: $titles")
        fun rows(s: androidx.car.app.Screen): List<String> =
            (s.onGetTemplate() as androidx.car.app.model.PaneTemplate).pane.rows.map { "${it.title} = ${it.texts.joinToString(" ")}" }
        for ((name, s) in listOf("Live data" to LiveCarScreen(ctx), "Speed limit" to SpeedCarScreen(ctx), "Trip" to TripCarScreen(ctx), "Fuel and service" to FuelCarScreen(ctx), "Service" to ServiceCarScreen(ctx))) {
            val r = try { rows(s) } catch (e: Throwable) { Report.bad("$name screen threw $e"); continue }
            if (r.isNotEmpty() && r.size <= 4) Report.ok("$name screen: ${r.joinToString(" | ").take(160)}") else Report.bad("$name rows: $r")
        }
        val before = RoadData.hazardList().size
        RoadAssist.lat = 22.3; RoadAssist.lon = 69.8; RoadAssist.lastFix = System.currentTimeMillis()
        val hz = HazardCarScreen(ctx).onGetTemplate() as androidx.car.app.model.ListTemplate
        if (hz.singleList!!.items.size == 6) Report.ok("Hazard screen lists 6 one-tap hazard kinds") else Report.bad("Hazard rows ${hz.singleList!!.items.size}")
        RoadAssist.reportHazard("bump")
        if (RoadData.hazardList().size == before + 1) Report.ok("Car hazard row saves a hazard at the GPS position") else Report.bad("Hazard not saved: ${RoadData.hazardList().size}")
        RoadData.hazardList().lastOrNull()?.let { RoadData.deleteHazard(it.id) }
        val lim = LimitCarScreen(ctx, false).onGetTemplate() as androidx.car.app.model.ListTemplate
        val limMore = LimitCarScreen(ctx, true).onGetTemplate() as androidx.car.app.model.ListTemplate
        if (lim.singleList!!.items.size == 6 && limMore.singleList!!.items.size == 6) Report.ok("Limit correction lists 6 values, 'More' gives the other 5 plus Remove") else Report.bad("Limit rows ${lim.singleList!!.items.size}/${limMore.singleList!!.items.size}")
        val tr = rows(TripCarScreen(ctx)).joinToString(" | ")
        if (tr.contains("12.0")) Report.ok("Trip screen shows the last trip distance") else Report.bad("Trip: $tr")
        // leave no data behind: the database is shared by the other simulation tests
        Db.deleteTrip(tripRow.id)
        Db.fuelLogs(v.id).forEach { Db.deleteFuel(it.id) }
    }
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class IosThemeTest : SimBase() {
    @Test
    fun themes() {
        prep(); launch()
        Report.head("iOS 27 themes")
        for ((name, bg, rad) in listOf(Triple("ios_dark", "#000000", 20), Triple("ios_light", "#0C0C11", 20), Triple("dark", "#0A0F14", 12))) {
            Prefs.theme = name
            try { relaunch(); Report.ok("Restarted in theme $name") } catch (e: Throwable) { Report.bad("Theme $name crashed", e); continue }
            if (Ui.BG == android.graphics.Color.parseColor(bg) && Ui.RAD == rad) Report.ok("$name palette and corner radius applied") else Report.bad("$name palette wrong: ${Integer.toHexString(Ui.BG)} r=${Ui.RAD}")
        }
        Prefs.theme = "dark"
    }
}

@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class TomTomKeyMessagesTest : SimBase() {
    @Test
    fun messages() {
        prep(); launch()
        Report.head("TomTom key messages")
        if (Traffic.explain(403).contains("Traffic API") && Traffic.explain(429).contains("limit") && Traffic.explain(200) == "OK") Report.ok("403 tells the person to tick the Traffic API product; 429 means the daily limit") else Report.bad("Messages: ${Traffic.explain(403)}")
        if (Traffic.test("   ", 12.9, 77.5) == "No key entered") Report.ok("An empty key is reported without a network call") else Report.bad("Empty key not handled")
        // incidents: one behind us, one road-works 800 m north (heading 0), one accident as a line 1.2 km north
        val la0 = 12.9000; val lo0 = 77.5000
        val body = """{"incidents":[
          {"geometry":{"type":"Point","coordinates":[77.5000,12.8950]},"properties":{"iconCategory":1,"events":[{"description":"Behind us"}]}},
          {"geometry":{"type":"Point","coordinates":[77.5000,12.9072]},"properties":{"iconCategory":9,"events":[{"description":"Road works"}]}},
          {"geometry":{"type":"LineString","coordinates":[[77.5001,12.9108],[77.5002,12.9120]]},"properties":{"iconCategory":1,"events":[{"description":"Stationary traffic"}]}},
          {"geometry":{"type":"Point","coordinates":[77.5000,12.9050]},"properties":{"iconCategory":6,"events":[]}}]}"""
        val inc = Traffic.parseIncidents(body, la0, lo0, 0.0)
        if (inc != null && inc.kind == "Road works" && inc.distM in 780..820 && !inc.severe) Report.ok("Nearest incident ahead is picked (road works ~800 m); the one behind and the plain jam are ignored") else Report.bad("Incident: ${inc?.kind} ${inc?.distM}")
        val acc = Traffic.parseIncidents(body.replace("\"iconCategory\":9", "\"iconCategory\":0"), la0, lo0, 0.0)
        if (acc != null && acc.kind == "Accident" && acc.severe && acc.distM in 1180..1260) Report.ok("An accident given as a line is read from its first point and flagged severe") else Report.bad("Accident: ${acc?.kind} ${acc?.distM}")
        if (Traffic.parseIncidents(body, la0, lo0, 180.0)?.kind == "Accident") Report.ok("Driving the other way, only the incident now ahead is reported") else Report.bad("Reverse heading: ${Traffic.parseIncidents(body, la0, lo0, 180.0)?.kind}")
        val snap = """{"projectedPoints":[],"route":[{"type":"Feature","geometry":{"type":"LineString","coordinates":[]},"properties":{"id":"a","speedLimits":{"value":60,"unit":"kmph","type":"Recommended"}}},{"type":"Feature","geometry":{"type":"LineString","coordinates":[]},"properties":{"id":"b","speedLimits":{"value":50,"unit":"kmph","type":"Maximum"}}}]}"""
        if (TomLimit.parseLimit(snap) == 50) Report.ok("Snap to Roads answer: the Maximum limit (50) is read, the Recommended one is ignored") else Report.bad("Snap limit ${TomLimit.parseLimit(snap)}")
        if (TomLimit.parseLimit(snap.replace("kmph", "mph").replace("Recommended", "Maximum")) == 97) Report.ok("A limit in mph is converted to km/h (60 mph = 97)") else Report.bad("mph conversion")
        if (TomLimit.parseLimit("{\"route\":[{\"properties\":{}}]}") == null && TomLimit.parseLimit("not json") == null) Report.ok("No limit / bad answer gives nothing and no crash") else Report.bad("Empty snap answer")
        val u = TomLimit.url("K", 12.9, 77.5, 12.901, 77.501)
        if (u.contains("points=77.500000,12.900000;77.501000,12.901000") && u.contains("speedLimits")) Report.ok("Snap to Roads request uses lon,lat pairs and asks for speedLimits") else Report.bad("URL: $u")
        // fresh install default: only with the adapter
        val sp0 = org.robolectric.RuntimeEnvironment.getApplication().getSharedPreferences("car_obd", 0)
        sp0.edit().remove("roadMode").apply()
        if (Prefs.roadMode == "elm") Report.ok("Road assistant default is 'only with the ELM327 adapter'") else Report.bad("Default mode ${Prefs.roadMode}")
        Prefs.roadMode = "elm"; Prefs.roadAssist = true
        if (!RoadAssist.active()) Report.ok("Road assistant is off while the adapter is not connected") else Report.bad("Road assistant active without adapter")
        // limits set where the saved map has no road, and alerts shown on the car display
        val cl = 22.3000; val co = 69.8000
        RoadData.setFix(RoadData.cellId(cl, co), 40, "", cl, co)
        if (RoadData.pointFix(cl + 0.0002, co) == 40 && RoadData.effectiveAt(0L, null, cl, co) == 40 && RoadData.pointFix(cl + 0.01, co) == null) Report.ok("A limit set on the map with no road id is found again at that spot (and not 1 km away)") else Report.bad("Point fix: ${RoadData.pointFix(cl + 0.0002, co)}")
        RoadData.setFix(RoadData.cellId(cl, co), null, "", cl, co)
        if (RoadData.pointFix(cl, co) == null) Report.ok("Removing a spot limit works") else Report.bad("Spot limit not removed")
        val rec = AlertRec(1L, System.currentTimeMillis(), AlertCenter.WARN, "test", "Engine overheating", "Stop safely")
        val acts = AlertCenter.carActions(act, rec)
        if (acts.size == 2 && AlertCenter.carStyle(rec) is android.app.Notification.MessagingStyle) Report.ok("Alerts are posted as car messages with Reply and Mark as read, so Android Auto reads them aloud") else Report.bad("Car notification: ${acts.size}")
        Prefs.trafficKey = "abc"; act.show("Road"); idle(300); act.toggleConfig(); idle(100)
        val x = allViews(act.pages["Road"]!!.view).filterIsInstance<android.widget.TextView>().joinToString(" | ") { it.text.toString() }
        if (x.contains("TomTom: ")) Report.ok("Road page shows the TomTom status line once a key is set") else Report.bad("No TomTom status line: ${x.take(300)}")
        Prefs.trafficKey = ""
    }
}


@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34])
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class TataOdometerTest : SimBase() {
    @Test
    fun tata() {
        prep(); launch()
        Report.head("Alternator analysis and standard data")
        val v = Db.activeVehicle(); val oldMake = v.make; val oldModel = v.model; val oldName = v.name
        v.model = ""; v.name = "My car"
        // alternator analysis
        fun ss(vv: Double, rpm: Double, ld: Double = 30.0) = AltLog.S(0L, vv, rpm, ld)
        val good = AltLog.analyze((0 until 20).map { ss(14.2 + (it % 2) * 0.05, if (it < 10) 800.0 else 2200.0) })
        if (good != null && good.findings.all { it.level == 0 }) Report.ok("Healthy charging (14.2 V, steady) gives no warnings") else Report.bad("Good case: ${good?.findings?.map { it.title }}")
        val dead = AltLog.analyze((0 until 20).map { ss(12.3, 900.0) })
        if (dead != null && dead.findings.any { it.level == 2 && it.title == "Not charging" }) Report.ok("12.3 V with the engine running is reported as not charging") else Report.bad("Dead case: ${dead?.findings?.map { it.title }}")
        val over = AltLog.analyze((0 until 20).map { ss(15.8, 1500.0) })
        if (over != null && over.findings.any { it.title == "Over-voltage" }) Report.ok("15.8 V is reported as over-voltage") else Report.bad("Over case")
        val weakIdle = AltLog.analyze((0 until 20).map { ss(if (it < 10) 12.9 else 14.1, if (it < 10) 800.0 else 2300.0) })
        if (weakIdle != null && weakIdle.findings.any { it.title == "Low output at idle" }) Report.ok("Low voltage at idle but normal when revved is flagged (belt / weak alternator)") else Report.bad("Idle case: ${weakIdle?.findings?.map { it.title }}")
        if (AltLog.analyze(listOf(ss(14.0, 900.0))) == null) Report.ok("Too few readings: no verdict yet") else Report.bad("Verdict from one reading")
        // advanced analysis
        fun sx(vv: Double, rpm: Double, ecu: Double?, soc: Double?) = AltLog.S(0L, vv, rpm, 30.0, ecu, 25.0, soc)
        val adv = AltLog.analyze((0 until 30).map { sx(if (it % 6 == 0) 13.2 else 14.1, if (it < 10) 800.0 else 2000.0, 13.5, 70.0 + it / 5.0) })
        if (adv != null && adv.dips >= 3 && adv.wiring != null && Math.abs(adv.wiring!! - 0.45) < 0.1 && adv.socDelta != null && adv.socDelta!! > 1 && adv.bins.any { it.second != null } && adv.score in 0..100)
            Report.ok("Advanced analysis: ${adv.dips} dips, wiring difference %.2f V, charge level +%.0f, score ${adv.score}".format(adv.wiring, adv.socDelta)) else Report.bad("Advanced: ${adv?.dips} ${adv?.wiring} ${adv?.socDelta} ${adv?.findings?.map { it.title }}")
        val falling = AltLog.analyze((0 until 30).map { sx(14.0, 1500.0, null, 80.0 - it / 3.0) })
        if (falling != null && falling.findings.any { it.title == "Charge level falling while charging" }) Report.ok("A falling charge level while the voltage is normal is flagged") else Report.bad("Falling case: ${falling?.findings?.map { it.title }}")
        v.make = "Tata"; Db.saveVehicle(v); ObdManager.reloadVehicle()
        act.show("Battery"); idle(200)
        val bt = allViews(act.pages["Battery"]!!.view).filterIsInstance<android.widget.TextView>().joinToString(" | ") { it.text.toString() }
        if (bt.contains("Alternator & charging circuit") && bt.contains("Charging PIDs") && (bt.contains("All normal") || bt.contains("No readings yet")) && bt.contains("AI battery analysis")) Report.ok("Battery page now has the alternator analysis and the charging PIDs under the battery analysis") else Report.bad("Battery page: PIDs=${bt.contains("Charging PIDs")} verdict=${bt.contains("Verdict")} adapter=${bt.contains("Adapter voltage")} ai=${bt.contains("AI battery analysis")} tail=${bt.substringAfter("Alternator & charging", "none").take(900)}")
        if (act.pages["Alternator"] == null && !bt.contains("Raw")) Report.ok("Battery and alternator are one page now (no separate Alternator page, no raw data)") else Report.bad("Alternator page still exists or raw data shown")
        v.make = oldMake; v.model = oldModel; v.name = oldName; Db.saveVehicle(v); ObdManager.reloadVehicle()
        // speed source
        fun fix(): android.location.Location = android.location.Location("gps").apply { latitude = 22.3; longitude = 69.8; speed = 10f; time = System.currentTimeMillis(); elapsedRealtimeNanos = android.os.SystemClock.elapsedRealtimeNanos() }
        val oldSrc = Prefs.speedSource
        ObdManager.values[0x0D] = 5.0
        Prefs.speedSource = "car"; ObdManager.onGps(fix())
        if (ObdManager.values[0x0D] == 5.0) Report.ok("Speed source Car: GPS does not change the speed") else Report.bad("Car source changed: ${ObdManager.values[0x0D]}")
        Prefs.speedSource = "gps"; ObdManager.onGps(fix())
        if (Math.abs((ObdManager.values[0x0D] ?: 0.0) - 36.0) < 0.01) Report.ok("Speed source GPS: 10 m/s shows 36 km/h") else Report.bad("GPS source: ${ObdManager.values[0x0D]}")
        Prefs.speedSource = oldSrc; ObdManager.values.remove(0x0D)
        // GPS-only trip when the adapter is not connected
        val oldMerge = Prefs.tripMergeMin; val oldGT = Prefs.gpsTrips; Prefs.tripMergeMin = 0; Prefs.gpsTrips = true
        val tripsBefore = Db.trips(v.id, 0, 50).size
        repeat(5) { ObdManager.onGps(fix()) }
        if (ObdManager.gpsOnlyTrip) Report.ok("Moving at 36 km/h with no adapter starts a trip from GPS") else Report.bad("No GPS trip started")
        Prefs.gpsTrips = false; ObdManager.onGps(fix())
        if (!ObdManager.gpsOnlyTrip) Report.ok("Switching GPS trips off ends the GPS trip") else Report.bad("GPS trip still on")
        Db.trips(v.id, 0, 50).drop(tripsBefore).forEach { Db.deleteTrip(it.id) }
        Prefs.tripMergeMin = oldMerge; Prefs.gpsTrips = oldGT
        val oldMode = Prefs.roadMode; val oldAlways = Prefs.gpsAlways
        Prefs.roadMode = "elm"; Prefs.gpsAlways = false
        if (!Prefs.gpsKeep) Report.ok("By default GPS is not kept on when the adapter is disconnected") else Report.bad("gpsKeep on by default")
        Prefs.gpsAlways = true
        if (Prefs.gpsKeep) Report.ok("The optional keep-GPS-on switch keeps it on") else Report.bad("gpsAlways ignored")
        Prefs.gpsAlways = oldAlways; Prefs.roadMode = oldMode
        run {
            act.searchBtn.performClick(); idle(200)
            val d = org.robolectric.shadows.ShadowDialog.getLatestDialog()
            val root = d?.window?.decorView
            if (d != null && d.isShowing && root != null) {
                val ed = allViews(root).filterIsInstance<EditText>().firstOrNull()
                ed?.setText("oil"); idle(200)
                val txt = allViews(root).filterIsInstance<TextView>().joinToString(" ") { it.text.toString() }
                if (txt.contains("Maintenance")) Report.ok("Top-right search finds Maintenance for 'oil'") else Report.bad("Search 'oil': $txt")
                ed?.setText("zzzq"); idle(200)
                val t2 = allViews(root).filterIsInstance<TextView>().joinToString(" ") { it.text.toString() }
                if (t2.contains("Nothing found")) Report.ok("Search shows Nothing found for a bad word") else Report.bad("Search empty state: $t2")
                d.dismiss()
            } else Report.bad("Search dialog did not open")
        }
        run {
            val la = 22.3000; val lo = 69.6000
            val id = RoadData.cellId(la, lo)
            RoadData.setFix(id, 40, "", la, lo)
            val near = RoadData.segFix(la + 0.0003, lo)      // about 33 m away
            val far = RoadData.segFix(la + 0.0020, lo)       // about 220 m away
            if (near == 40 && far == null) Report.ok("A limit set on the map covers about 100 m of road, not the whole road") else Report.bad("Segment limit near=$near far=$far")
            RoadData.setFix(id, null, "", la, lo)
            if (RoadData.segFix(la, lo) == null) Report.ok("Removing the segment limit clears it") else Report.bad("Segment limit not removed")
            val sp = (0..4).map { 22.4000 + it * 0.0007 to 69.7000 }     // a straight stretch, about 78 m between points
            RoadData.setSpan(sp, 60, "span:1")
            val mid = RoadData.effectiveAt(0L, null, 22.4000 + 0.0010, 69.7000)
            if (mid == 60 && RoadData.effectiveAt(0L, null, 22.4000 + 0.0100, 69.7000) == null) Report.ok("A limit set on a straight stretch shows at every point along it, and not beyond the stretch") else Report.bad("Stretch limit mid=$mid")
            RoadData.setSpan(sp, null, "span:1")
            if (RoadData.effectiveAt(0L, null, 22.4000 + 0.0010, 69.7000) == null) Report.ok("Removing the stretch clears it") else Report.bad("Stretch not cleared")
            RoadData.setFix(9001L, 50, "", 22.5, 69.5)
            act.show("Review"); idle(200)
            val rv0 = act.pages["Review"]!!
            fun rvt() = allViews(rv0.view).filterIsInstance<TextView>().joinToString(" | ") { it.text.toString() }
            if (rvt().contains("Save corrections") && rvt().contains("Correct")) Report.ok("Review lists the new correction with a Save corrections button") else Report.bad("Review before save: ${rvt().take(300)}")
            allViews(rv0.view).filterIsInstance<TextView>().first { it.text.toString() == "Save corrections" }.performClick(); idle(200)
            if (!rvt().contains("Save corrections") && !rvt().contains("Correct |") && rvt().contains("Nothing to review") && RoadData.fix(9001L) == 50) Report.ok("After Save the correction leaves the list but stays in force") else Report.bad("After save: ${rvt().take(300)}")
            allViews(rv0.view).filterIsInstance<TextView>().first { it.text.toString().startsWith("Show saved") }.performClick(); idle(200)
            if (rvt().contains("Hide saved corrections") && rvt().contains("Correct")) Report.ok("Show saved brings the saved corrections back to the list") else Report.bad("Show saved: ${rvt().take(300)}")
            RoadData.setFix(9001L, null, "", 22.5, 69.5); Prefs.reviewedKeys = emptySet()
            act.show("ObdData"); idle(200)
            val ot = allViews(act.pages["ObdData"]!!.view).filterIsInstance<TextView>().joinToString(" | ") { it.text.toString() }
            if (ot.contains("Name") && ot.contains("Address") && ot.contains("Value") && ot.contains("Unit") && ot.contains("Adapter voltage")) Report.ok("OBD Data page shows the table: name, address, value, unit") else Report.bad("OBD Data: ${ot.take(300)}")
            act.show("Road"); idle(300)
            val cv = act.pages["Road"]!!.configViews()
            if (act.gearBtn.visibility == View.VISIBLE && cv.isNotEmpty() && cv.all { it.visibility == View.GONE }) Report.ok("Road page hides its settings; the gear is at the top right") else Report.bad("Gear: vis=${act.gearBtn.visibility} cv=${cv.size}")
            act.toggleConfig(); idle(100)
            if (cv.all { it.visibility == View.VISIBLE }) Report.ok("Tapping the gear shows the settings") else Report.bad("Gear did not open the settings")
            act.show("Home"); idle(100)
            if (act.gearBtn.visibility == View.GONE) Report.ok("Pages without settings have no gear") else Report.bad("Gear on Home")
        }
        Report.flush("Tata odometer")
    }
}
