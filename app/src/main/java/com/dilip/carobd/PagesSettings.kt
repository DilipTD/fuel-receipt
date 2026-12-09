package com.dilip.carobd

import android.annotation.SuppressLint
import android.app.AlertDialog
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.view.Gravity
import android.view.View
import android.widget.ArrayAdapter
import android.widget.EditText
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.Spinner
import android.widget.Switch
import java.io.File

/**
 * All configuration in one place, grouped by function:
 * Connection · Trips · Alerts · Driving · Auto · PIDs · Data · About.
 * Edits are applied with "Save settings" (and automatically when you switch group).
 */
@SuppressLint("MissingPermission")
class SettingsPage(a: MainActivity) : Page(a) {
    override val parent: String? get() = if (tab >= 0) "Settings" else "More"

    companion object {
        const val REQ_RESTORE = 77
    }

    private lateinit var body: LinearLayout
    private lateinit var saveBar: LinearLayout
    private val saves = ArrayList<() -> Unit>()
    private var tab = -1   // -1 = card list, otherwise the open section
    private lateinit var cur: LinearLayout
    /** Starts a new rounded card for the next settings section; its heading goes inside it. */
    private fun newCard(header: View) {
        val c = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            background = ui.rounded(Ui.CARD, 18)
            setPadding(ui.dp(14), ui.dp(4), ui.dp(14), ui.dp(12))
        }
        body.addView(c, LinearLayout.LayoutParams(Ui.MATCH, Ui.WRAP).apply { topMargin = ui.dp(12) })
        header.setPadding(ui.dp(2), ui.dp(12), 0, ui.dp(8))
        c.addView(header)
        cur = c
    }

    private val tabDefs = listOf(
        Ic.PLUG to "Connection", Ic.SUN to "Display & units", Ic.SLIDERS to "Corrections", Ic.ROUTE to "Trips & driving", Ic.BELL to "Alerts",
        Ic.HOME to "Home Assistant", Ic.DATABASE to "Data"
    )

    override fun build(): View {
        val root = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        body = ui.col(0)
        root.addView(ui.scroll(body), LinearLayout.LayoutParams(Ui.MATCH, 0, 1f))
        saveBar = LinearLayout(a).apply {
            setBackgroundColor(Color.parseColor("#0F161D"))
            setPadding(ui.dp(14), ui.dp(8), ui.dp(14), ui.dp(8))
            addView(ui.btn("Save settings", Ui.GOOD) { applySaves(); ui.toast("Settings saved") },
                LinearLayout.LayoutParams(Ui.MATCH, Ui.WRAP))
        }
        root.addView(saveBar)
        return root
    }

    override fun onShow() { if (tab >= 0) applySaves(); tab = -1; populate() }

    private fun applySaves() {
        try { saves.forEach { it() } } catch (e: Exception) { ui.toast("Could not save: ${e.message}") }
        if (Theme.applied != Prefs.theme + Prefs.language) a.recreate()
    }

    private fun pick(label: String, items: List<String>, cur: String, onSave: (String) -> Unit): View =
        spinner(label, items, items.indexOf(cur).coerceAtLeast(0)) { onSave(items[it]) }

    private fun display() {
        body.addView(ui.section("Language & theme", Ic.SUN))
        body.addView(ui.row(
            spinner("Language", Lang.options.map { it.second }, Lang.options.indexOfFirst { it.first == Prefs.language }) { Prefs.language = Lang.options[it].first },
            spinner("Theme", Theme.options.map { it.second }, Theme.options.indexOfFirst { it.first == Prefs.theme }) { Prefs.theme = Theme.options[it].first }
        ), ui.lp(8))
        hint("Hindi covers the main menus and labels; longer texts stay in English. Theme and language apply after saving.")
        body.addView(ui.section("Units", Ic.GAUGE))
        body.addView(ui.row(
            pick("Distance & speed", Units.distances, Prefs.unitDist) { Prefs.unitDist = it },
            pick("Fuel volume", Units.fuels, Prefs.unitFuel) { Prefs.unitFuel = it }
        ), ui.lp(8))
        body.addView(ui.row(
            pick("Economy unit", Units.economies, Prefs.economyUnit) { Prefs.economyUnit = it },
            pick("Currency", Units.currencies, Prefs.currency) { Prefs.currency = it }
        ), ui.lp(10))
        body.addView(ui.row(
            pick("Temperature", Units.temps, Prefs.unitTemp) { Prefs.unitTemp = it },
            pick("Pressure", Units.pressures, Prefs.unitPress) { Prefs.unitPress = it }
        ), ui.lp(10))
        body.addView(ui.row(
            pick("Torque", Units.torques, Prefs.unitTorque) { Prefs.unitTorque = it },
            spinner("Time format", listOf("24-hour", "12-hour (AM/PM)"), if (Prefs.time24) 0 else 1) { Prefs.time24 = it == 0 }
        ), ui.lp(10))
        hint("Data is stored in km, litres and °C; only the display changes.")
    }

    private fun corrections() {
        body.addView(ui.section("Corrections", Ic.SLIDERS))
        body.addView(spinner("Vehicle speed from", listOf("Car (OBD)", "GPS", "Auto (car, else GPS)"), listOf("car", "gps", "auto").indexOf(Prefs.speedSource).coerceAtLeast(0)) {
            Prefs.speedSource = listOf("car", "gps", "auto")[it]
        }, ui.lp(8))
        hint("Car uses the speed the car reports over OBD. GPS uses the phone's GPS speed (works without the adapter). Auto uses the car's speed and falls back to GPS if the car does not report it. Trip distance follows this choice (GPS needs location permission and uses the car's speed when there is no fix).")
        val avgOpts = listOf(0, 2, 3, 5, 10)
        body.addView(spinner("Speed smoothing (moving average)", listOf("Off (raw speed)", "2 seconds", "3 seconds", "5 seconds", "10 seconds"), avgOpts.indexOf(Prefs.speedAvgSec).let { if (it < 0) 0 else it }) {
            Prefs.speedAvgSec = avgOpts[it]
        }, ui.lp(8))
        hint("Averages the vehicle speed over the last few seconds so the gauge and numbers do not jump. A longer window is smoother but reacts later. Stopping always shows 0 straight away. Trip data uses the same speed.")
        body.addView(num("Speed correction (%)", "%.1f".format(java.util.Locale.US, Prefs.speedCorrPct)) { Prefs.speedCorrPct = it.coerceIn(-30.0, 30.0) }, ui.lp(8))
        hint("Scales the ECU speed. Use a positive value if the car shows less than the true (GPS) speed, e.g. with larger tyres.")
        body.addView(spinner("Battery voltage measurement", listOf("Adapter (OBD socket, ATRV)", "ECU (PID 0x42)"), if (Prefs.voltMethod == "ECU") 1 else 0) {
            Prefs.voltMethod = if (it == 1) "ECU" else "ADAPTER"
        }, ui.lp(12))
        hint("ECU voltage is used only if the car supports PID 0x42; otherwise the adapter reading is kept.")
        val v = ObdManager.vehicle
        body.addView(num("Fuel efficiency correction (%)", "%.1f".format(java.util.Locale.US, (v.fuelCorr - 1.0) * 100.0)) {
            v.fuelCorr = (1.0 + it / 100.0).coerceIn(0.3, 3.0); Db.saveVehicle(v); ObdManager.reloadVehicle()
        }, ui.lp(12))
        hint("Positive = the car uses more fuel than estimated. Matches the calibration in the fuel log (stored as a factor).")
        toggle("Learn fuel factor and volumetric efficiency automatically", { Prefs.autoLearn }) { Prefs.autoLearn = it }
        hint("Fuel factor: adjusted after each new full-tank fill-up when your trips cover the distance driven. Volumetric efficiency: adjusted while driving, only on cars that report air flow (MAF). Both are in Garage > vehicle.")
        if (Prefs.autoLearnLog.isNotBlank()) hint("Recent changes:\n" + Prefs.autoLearnLog)
    }

    private fun populate() {
        body.removeAllViews(); cur = body
        saves.clear()
        a.setPageTitle(if (tab >= 0) tabDefs[tab].second else "Settings")
        if (tab < 0) {
            saveBar.visibility = View.GONE
            val colors = listOf(Ui.GOOD, Ui.CYAN, Ui.ORANGE, Ui.ACC, Ui.PINK, Ui.VIOLET, Ui.CYAN, Ui.ORANGE, Ui.ACC)
            tabDefs.chunked(3).forEachIndexed { r, rowDefs ->
                val tiles = rowDefs.mapIndexed { c, (ic, name) ->
                    ui.menuTile(ic, name, colors[(r * 3 + c) % colors.size]) { tab = r * 3 + c; populate() }
                }
                if (tiles.size == 3) body.addView(ui.grid(*tiles.toTypedArray()), ui.lp(10))
                else {
                    // an incomplete last row (the single "Data" tile) is centred, each tile keeping the width of a full-row tile
                    val side = (3 - tiles.size) / 2f
                    val rowBox = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; isBaselineAligned = false }
                    rowBox.addView(View(a), LinearLayout.LayoutParams(0, 1, side))
                    tiles.forEachIndexed { i, t -> rowBox.addView(t, LinearLayout.LayoutParams(0, Ui.MATCH, 1f).apply { if (i > 0) leftMargin = ui.dp(10) }) }
                    rowBox.addView(View(a), LinearLayout.LayoutParams(0, 1, side))
                    body.addView(rowBox, ui.lp(10))
                }
            }
            return
        }
        when (tab) {
            0 -> connection()
            1 -> display()
            2 -> corrections()
            3 -> { trips(); automation(); driving() }
            4 -> alerts()
            5 -> homeAssistant()
            else -> data()
        }
        saveBar.visibility = if (tab in 0..5) View.VISIBLE else View.GONE
    }

    /* ---------- field helpers ---------- */

    private fun toggle(label: String, get: () -> Boolean, set: (Boolean) -> Unit): Switch {
        val sw = ui.check(label, get())
        saves += { set(sw.isChecked) }
        cur.addView(sw)
        return sw
    }

    private fun num(label: String, value: String, onSave: (Double) -> Unit): View {
        val et = ui.edit("", value, true)
        saves += { et.num()?.let(onSave) }
        return ui.labeled(label, et)
    }

    private fun spinner(label: String, items: List<String>, sel: Int, onSave: (Int) -> Unit): View {
        val sp = Spinner(a).apply {
            adapter = ArrayAdapter(a, android.R.layout.simple_spinner_dropdown_item, items)
            setSelection(sel.coerceIn(0, items.size - 1))
            background = ui.rounded(Ui.CARD, 10)
            setPadding(ui.dp(8), ui.dp(6), ui.dp(8), ui.dp(6))
        }
        saves += { onSave(sp.selectedItemPosition) }
        return ui.labeled(label, sp)
    }

    @Suppress("UNUSED_PARAMETER")
    private fun hint(t: String) { /* hint text is not shown (same as the iPhone app) */ }

    /* ---------- groups ---------- */

    private fun connection() {
        newCard(ui.section("Adapter type", Ic.PLUG))
        val types = listOf(Triple(Ic.BLUETOOTH, "Bluetooth", "Classic"), Triple(Ic.BLE, "BLE 4.0", "Low energy"), Triple(Ic.WIFI, "WiFi", "TCP"))
        val cards = ArrayList<LinearLayout>()
        val row = LinearLayout(a)
        fun paint() = cards.forEachIndexed { i, c ->
            c.background = if (i == Prefs.lastType) ui.outlined(Ui.SEL, Ui.CYAN, 14, 2) else ui.rounded(Ui.CARD, 14)
        }
        types.forEachIndexed { i, (ic, n, sub) ->
            val c = LinearLayout(a).apply {
                orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL
                setPadding(ui.dp(6), ui.dp(12), ui.dp(6), ui.dp(10))
                addView(ui.iconView(ic, Ui.WHITE, 30))
                addView(ui.tv(n, 13.5f, Ui.WHITE, true), ui.lp(6))
                addView(ui.tv(sub, 11f, Ui.DIM))
                setOnClickListener { Prefs.lastType = i; paint() }
            }
            cards.add(c)
            row.addView(c, LinearLayout.LayoutParams(0, Ui.WRAP, 1f).apply { if (i > 0) leftMargin = ui.dp(8) })
        }
        paint()
        cur.addView(row)

        val saved = if (Prefs.lastAddr.isEmpty()) "No adapter chosen yet – pick one on the Connect screen"
        else Prefs.lastAddr
        cur.addView(ui.iconCard(Ic.BLUETOOTH, Ui.ACC, "Saved Bluetooth adapter", saved) { a.show("Connect") }, ui.lp(10))
        cur.addView(ui.iconCard(Ic.PLUG, Ui.GOOD, "Connect / disconnect now", "Pick the adapter once – the app reconnects by itself afterwards") { a.show("Connect") }, ui.lp(8))

        newCard(ui.section("WiFi adapter address", Ic.WIFI))
        val host = ui.edit("192.168.0.10", Prefs.wifiHost)
        val port = ui.edit("35000", Prefs.wifiPort.toString(), true)
        saves += {
            Prefs.wifiHost = host.text.toString().trim().ifEmpty { "192.168.0.10" }
            Prefs.wifiPort = port.text.toString().toIntOrNull() ?: 35000
        }
        cur.addView(ui.row(ui.labeled("IP address", host), ui.labeled("Port", port)))
        hint("Common: 192.168.0.10 : 35000, 192.168.0.123 : 35000, 192.168.4.1 : 35000. Join the adapter's WiFi first.")

        newCard(ui.section("Protocol & speed", Ic.CODE))
        val protos = listOf("0" to "Auto", "6" to "6 · CAN 11-bit 500k", "8" to "8 · CAN 11-bit 250k", "7" to "7 · CAN 29-bit 500k",
            "9" to "9 · CAN 29-bit 250k", "5" to "5 · KWP fast", "4" to "4 · KWP 5-baud", "3" to "3 · ISO 9141-2", "1" to "1 · J1850 PWM", "2" to "2 · J1850 VPW")
        val pr = spinner("OBD protocol", protos.map { it.second }, protos.indexOfFirst { it.first == Prefs.protocol }.coerceAtLeast(0)) {
            Prefs.protocol = protos[it].first
        }
        val pd = num("Extra poll delay (ms)", Prefs.pollDelayMs.toString()) { Prefs.pollDelayMs = it.toInt().coerceIn(0, 2000) }
        cur.addView(ui.row(pr, pd))
        hint("Auto works for nearly every car. A poll delay helps slow clone adapters.")

        newCard(ui.section("Power saver", Ic.BATTERY))
        val modes = listOf("Performance – fastest data, most power", "Balanced – recommended", "Eco – lowest power")
        cur.addView(spinner("Power mode", modes, Prefs.powerMode.coerceIn(0, 2)) { Prefs.powerMode = it; ObdService.refreshWake(); ObdManager.wakeNow(1000) })
        hint("Balanced polls fast only on live screens (Dash, Live, Drive mode, HUD, Health) and slows down with the screen off or while parked. " +
            "Eco also checks the car only every few seconds when parked and lets the phone sleep until the engine starts – trips may start up to ~15 s late. " +
            "Use a BLE adapter for the lowest radio power. Auto-connect retries back off (30 s → 5 min) while the car is away.")

        newCard(ui.section("Behaviour", Ic.GEAR))
        toggle("Auto-connect to the last adapter when the app opens", { Prefs.autoConnect }) { Prefs.autoConnect = it }
        toggle("Auto-reconnect if the link drops", { Prefs.autoReconnect }) { Prefs.autoReconnect = it }
        toggle("Keep screen on while connected", { Prefs.keepScreenOn }) { Prefs.keepScreenOn = it }
        hint("Protocol and logging changes apply the next time you connect.")
    }

    private fun trips() {
        newCard(ui.section("Trip logging", Ic.ROUTE))
        toggle("Auto start/stop trips with the engine", { Prefs.autoTrip }) { Prefs.autoTrip = it }
        toggle("GPS route tracking & cornering detection", { Prefs.gpsEnabled }) { Prefs.gpsEnabled = it }
        toggle("Notification with trip summary", { Prefs.tripNotify }) { Prefs.tripNotify = it }
        toggle("Scan fault codes automatically on connect", { Prefs.autoDtc }) { Prefs.autoDtc = it }
        toggle("Log live data to CSV (Downloads/CarOBD)", { Prefs.csvLogging }) { Prefs.csvLogging = it }
        toggle("Record a trip from GPS when the adapter is not connected (moving 8 km/h or more)", { Prefs.gpsTrips }) { Prefs.gpsTrips = it }
        cur.addView(num("Merge stops shorter than (min)", Prefs.tripMergeMin.toString()) { Prefs.tripMergeMin = it.toInt().coerceIn(0, 60) }, ui.lp(10))
        hint("Stops shorter than the merge time (fuel stop, traffic light) continue the same trip.")
        newCard(ui.section("GPS trip start & end", Ic.PULSE))
        cur.addView(num("GPS auto-start speed (km/h)", Prefs.drvStartSpeed.toString()) { Prefs.drvStartSpeed = it.toInt().coerceIn(3, 60) }, ui.lp(10))
        cur.addView(num("GPS auto-start sustained for (s)", Prefs.drvStartSecs.toString()) { Prefs.drvStartSecs = it.toInt().coerceIn(1, 30) }, ui.lp(10))
        cur.addView(num("Wait after a trip before the next auto-start (s)", Prefs.drvCooldownS.toString()) { Prefs.drvCooldownS = it.toInt().coerceIn(0, 600) }, ui.lp(10))
        cur.addView(num("Auto-end a GPS trip after standing still (min)", Prefs.drvEndMin.toString()) { Prefs.drvEndMin = it.toInt().coerceIn(1, 60) }, ui.lp(10))
        cur.addView(num("Ignore stops in the first (min, 0 = off)", Prefs.drvIgnoreEarlyMin.toString()) { Prefs.drvIgnoreEarlyMin = it.toInt().coerceIn(0, 60) }, ui.lp(10))
        cur.addView(num("Adapter trips end after engine off for (s)", Prefs.drvOffSecs.toString()) { Prefs.drvOffSecs = it.toInt().coerceIn(15, 900) }, ui.lp(10))
        cur.addView(num("Auto-delete trips shorter than (min, 0 = off)", Prefs.drvMinLenMin.toString()) { Prefs.drvMinLenMin = it.toInt().coerceIn(0, 60) }, ui.lp(10))
        cur.addView(num("Auto-delete trips shorter than (km, 0 = off)", Prefs.drvMinDistKm.toString()) { Prefs.drvMinDistKm = it.toFloat().coerceIn(0f, 50f) }, ui.lp(10))
    }

    private fun alerts() {
        newCard(ui.section("Notifications & voice", Ic.BELL))
        toggle("Show alert notifications (overheat, charging, low fuel, check-engine…)", { Prefs.alertNotify }) { Prefs.alertNotify = it }
        toggle("Driving alerts (overspeed, over-rev, braking, faults)", { Prefs.eventAlerts }) { Prefs.eventAlerts = it }
        toggle("Voice alerts (text-to-speech)", { Prefs.voiceAlerts }) { Prefs.voiceAlerts = it }
        val genders = listOf("any" to "Any", "female" to "Female", "male" to "Male")
        val accents = listOf("auto" to "Automatic", "en-GB" to "UK English", "en-US" to "US English", "en-IN" to "India English")
        cur.addView(ui.row(
            spinner("Voice gender", genders.map { it.second }, genders.indexOfFirst { it.first == Prefs.voiceGender }) { Prefs.voiceGender = genders[it].first; Alerts.applyVoice() },
            spinner("English accent", accents.map { it.second }, accents.indexOfFirst { it.first == Prefs.voiceAccent }) { Prefs.voiceAccent = accents[it].first; Alerts.applyVoice() }
        ))
        cur.addView(ui.btn("Test voice (save settings first)", Ui.CARD) { Alerts.applyVoice(); Alerts.reply("Voice alerts are working") })
        toggle("Beep when voice is off", { Prefs.beepAlerts }) { Prefs.beepAlerts = it }
        toggle("Also notify every driving event (hard braking, overspeed…)", { Prefs.notifyDrivingEvents }) { Prefs.notifyDrivingEvents = it }

        newCard(ui.section("Alert limits", Ic.SLIDERS))
        cur.addView(ui.row(
            num("Overheat at (°C)", Prefs.coolantMax.toString()) { Prefs.coolantMax = it.coerceIn(85.0, 130.0) },
            num("Low fuel below (%)", Prefs.lowFuelPct.toString()) { Prefs.lowFuelPct = it.coerceIn(0.0, 50.0) }
        ))
        cur.addView(ui.row(
            num("Charging min (V)", Prefs.chargeMinV.toString()) { Prefs.chargeMinV = it.coerceIn(11.5, 14.5) },
            num("Charging max (V)", Prefs.chargeMaxV.toString()) { Prefs.chargeMaxV = it.coerceIn(14.0, 16.5) }
        ), ui.lp(10))
        cur.addView(ui.row(
            num("Parked battery low (V)", Prefs.parkLowV.toString()) { Prefs.parkLowV = it.coerceIn(10.5, 13.5) },
            num("Weak crank below (V)", Prefs.crankLowV.toString()) { Prefs.crankLowV = it.coerceIn(7.0, 12.5) }
        ), ui.lp(10))
        hint("Lead-acid defaults: 13.0 / 15.2 / 12.2 / 9.6 V. For an LFP starter battery try 13.4 / 14.8 / 13.0 / 11.0 V.")
        cur.addView(ui.btn("Test notification", Ui.CARD) {
            AlertCenter.raise(a, "test${System.currentTimeMillis()}", AlertCenter.WARN, "Test alert",
                "Notifications are working. ${AppInfo.credit}", 0L, "This is a test alert")
        }, ui.lp(12))
    }

    private fun driving() {
        newCard(ui.section("Driving-event thresholds", Ic.PULSE))
        cur.addView(ui.row(
            num("Rapid acceleration (g)", Prefs.accelG.toString()) { Prefs.accelG = it.coerceIn(0.1, 1.0) },
            num("Hard braking (g)", Prefs.brakeG.toString()) { Prefs.brakeG = it.coerceIn(0.1, 1.0) }
        ))
        cur.addView(ui.row(
            num("Sudden braking (g)", Prefs.suddenG.toString()) { Prefs.suddenG = it.coerceIn(0.2, 1.2) },
            num("Harsh cornering (g)", Prefs.cornerG.toString()) { Prefs.cornerG = it.coerceIn(0.1, 1.0) }
        ), ui.lp(10))
        cur.addView(num("Long idle (seconds)", Prefs.longIdleS.toString()) { Prefs.longIdleS = it.toInt().coerceAtLeast(30) }, ui.lp(10))
        hint("Defaults 0.22 g and 0.24 g follow published telematics calibration (about 7.8 and 8.5 km/h per second).")
        val v = ObdManager.vehicle
        newCard(ui.section("Vehicle limits", Ic.CAR))
        cur.addView(ui.iconCard(Ic.GAUGE, Ui.ORANGE, "${v.title}", "Speed limit ${v.speedLimit} km/h · RPM limit ${v.rpmLimit}") { a.show("Garage") })
        hint("Overspeed and over-rev alerts use the limits set for each vehicle in the Garage.")
    }

    private fun automation() {
        newCard(ui.section("Auto-start & background running", Ic.BOLT))
        cur.addView(ui.iconCard(Ic.CAR, Ui.CYAN, "How it works",
            "Car on → phone joins the car's Bluetooth → app connects to the OBD adapter in the background → trip starts with the engine → trip saved after it stops."))
        toggle("Keep running after the app is closed (auto-connect and log trips)", { Prefs.backgroundWatch }) {
            Prefs.backgroundWatch = it
            if (it) ObdService.start(a) else if (ObdManager.state == ObdManager.State.DISCONNECTED) a.stopService(android.content.Intent(a, ObdService::class.java))
        }
        toggle("Keep GPS on even when the adapter is disconnected or out of reach", { Prefs.gpsAlways }) {
            Prefs.gpsAlways = it
            if (it) { Gps.start(a); ObdService.start(a) }
            else if (!Prefs.gpsKeep && ObdManager.state == ObdManager.State.DISCONNECTED) {
                // switched off while no adapter is connected: stop the GPS (and the service if nothing else needs it)
                Gps.stop()
                if (!Prefs.backgroundWatch) a.stopService(android.content.Intent(a, ObdService::class.java))
            }
        }
        hint("GPS keeps running in the background, so speed, the route and trips continue without the adapter. Uses more battery; switch both off to save power.")
        val carBt = toggle("Auto-start when the phone connects to the car's Bluetooth", { Prefs.autoStartCarBt }) { }
        val btList = mutableListOf("" to "– select car stereo / hands-free –")
        try {
            a.btAdapter?.bondedDevices?.forEach { d -> btList += d.address to (d.name ?: d.address) }
        } catch (_: Exception) {
        }
        if (Prefs.carBtAddr.isNotEmpty() && btList.none { it.first == Prefs.carBtAddr }) btList += Prefs.carBtAddr to (Prefs.carBtName.ifBlank { Prefs.carBtAddr } + " (saved)")
        val sp = Spinner(a).apply {
            adapter = ArrayAdapter(a, android.R.layout.simple_spinner_dropdown_item, btList.map { it.second })
            setSelection(btList.indexOfFirst { it.first == Prefs.carBtAddr }.coerceAtLeast(0))
            background = ui.rounded(Ui.CARD, 10)
            setPadding(ui.dp(8), ui.dp(6), ui.dp(8), ui.dp(6))
        }
        cur.addView(ui.labeled("Car Bluetooth device (not the OBD adapter)", sp), ui.lp(8))
        saves.removeAt(saves.size - 1)   // replace the generic toggle save with a combined one
        saves += {
            val sel = btList.getOrNull(sp.selectedItemPosition) ?: ("" to "")
            Prefs.carBtAddr = sel.first
            Prefs.carBtName = if (sel.first.isEmpty()) "" else sel.second.removeSuffix(" (saved)")
            Prefs.autoStartCarBt = carBt.isChecked && sel.first.isNotEmpty()
            if (carBt.isChecked && sel.first.isEmpty()) ui.toast("Select the car's Bluetooth device to enable auto-start")
        }
        hint("Keep 'Auto-reconnect' on and allow the app to run without battery restrictions.")
        cur.addView(ui.btn("Allow background running (battery optimisation)", Ui.CARD) {
            try { a.startActivity(Intent(android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)) } catch (_: Exception) {}
        }, ui.lp(10))
    }

    private fun data() {
        newCard(ui.section("Backup & restore", Ic.DATABASE))
        cur.addView(ui.iconCard(Ic.DATABASE, Ui.VIOLET, "Backup, restore & cloud", "All trips, fuel log, service, settings and parameters", Ui.CARD) { a.show("Backup") })
        newCard(ui.section("Clear", Ic.TRASH))
        cur.addView(ui.btn("Clear alert log", Ui.BAD) { Db.clearAlerts(); ui.toast("Alert log cleared") })
    }

    private fun homeAssistant() {
        newCard(ui.section("Home Assistant (MQTT)", Ic.HOME))
        cur.addView(ui.hint("Publishes live car data to your MQTT broker (for example Mosquitto). Home Assistant finds the car by itself through MQTT discovery – no YAML needed.", 12f), ui.lp(4))
        toggle("Send data to Home Assistant", { Prefs.mqttOn }, { Prefs.mqttOn = it })
        fun text(label: String, hint: String, value: String, pass: Boolean = false, onSave: (String) -> Unit): View {
            val et = ui.edit(hint, value)
            if (pass) et.inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD
            saves += { onSave(et.text.toString().trim()) }
            return ui.labeled(label, et)
        }
        cur.addView(text("Broker address", "e.g. 192.168.1.10 or homeassistant.local", Prefs.mqttHost) { Prefs.mqttHost = it }, ui.lp(8))
        cur.addView(num("Port (1883 plain, 8883 TLS)", Prefs.mqttPort.toString()) { Prefs.mqttPort = it.toInt().coerceIn(1, 65535) }, ui.lp(6))
        toggle("Use TLS (encrypted, certificate checked)", { Prefs.mqttTls }, { Prefs.mqttTls = it })
        cur.addView(text("User name", "MQTT user (optional)", Prefs.mqttUser) { Prefs.mqttUser = it }, ui.lp(6))
        cur.addView(text("Password", "MQTT password", Prefs.mqttPass, true) { Prefs.mqttPass = it }, ui.lp(6))
        cur.addView(text("Topic prefix", "carobd", Prefs.mqttBase) { Prefs.mqttBase = it.ifEmpty { "carobd" } }, ui.lp(6))
        cur.addView(text("Discovery prefix", "homeassistant", Prefs.mqttDisc) { Prefs.mqttDisc = it.ifEmpty { "homeassistant" } }, ui.lp(6))
        cur.addView(num("Update every (seconds, 1–60)", Prefs.mqttSec.toString()) { Prefs.mqttSec = it.toInt().coerceIn(1, 60) }, ui.lp(6))
        saves += { Mqtt.apply(a) }
        newCard(ui.section("Status", Ic.PULSE))
        val st = Mqtt.status
        val col = if (st.startsWith("Connected")) Ui.GOOD else if (st.startsWith("Off")) Ui.DIM else Ui.WARN
        cur.addView(ui.iconCard(Ic.PLUG, col, st, if (Mqtt.sent > 0) "${Mqtt.sent} messages sent · tap to refresh" else "Tap to refresh", Ui.CARD) { populate() }, ui.lp(6))
        cur.addView(ui.row(
            ui.btn("Test connection", Ui.GOOD) { applySaves(); ui.toast("Testing…"); Mqtt.test { m -> a.runOnUiThread { ui.toast(m) } } },
            ui.btn("Re-send discovery", Ui.CARD) { applySaves(); Mqtt.resendDiscovery(a); ui.toast("Discovery messages sent") }
        ), ui.lp(8))
        newCard(ui.section("What Home Assistant gets", Ic.INFO))
        cur.addView(ui.card("Sensors: speed, engine speed, coolant, intake and ambient temperature, throttle, engine load, fuel level, battery voltage, range, trip distance and economy, instant economy, fuel rate, odometer, driving score, car health score, fault-code count, road speed limit.\n" +
            "Binary sensors: engine running, OBD adapter connected, check-engine lamp, over-speed.\n" +
            "Device tracker: GPS location of the car.\n\n" +
            "Topics: ${Prefs.mqttBase.ifEmpty { "carobd" }}/${Mqtt.deviceId()}/<sensor>. The app must be running (it keeps running in the background while the road assistant or background watching is on). " +
            "The password is stored only on this phone and is not included in backups. Turn on TLS when the broker is outside your home network.", 12f), ui.lp(6))
    }

    private fun backup() {
        try {
            Db.close()
            val f = Db.file(a)
            val os = Exporter.open(a, "carobd_backup_${stamp()}.db", "application/octet-stream")
            if (os == null) ui.toast("Backup failed")
            else {
                os.use { o -> f.inputStream().use { it.copyTo(o) } }
                ui.toast("Saved to Downloads/CarOBD")
            }
        } catch (e: Exception) {
            ui.toast("Backup failed: ${e.message}")
        } finally {
            Db.reopen(a)
        }
    }

    fun restore(uri: Uri) {
        if (ObdManager.state != ObdManager.State.DISCONNECTED) {
            ui.toast("Disconnect first, then restore."); return
        }
        AlertDialog.Builder(a).setTitle("Replace all current data with this backup?")
            .setPositiveButton("Restore") { _, _ ->
                try {
                    Db.close()
                    val f = Db.file(a)
                    val tmp = File(f.parentFile, "restore.tmp")
                    a.contentResolver.openInputStream(uri)?.use { i -> tmp.outputStream().use { i.copyTo(it) } }
                    val head = tmp.inputStream().use { s -> ByteArray(16).also { s.read(it) } }
                    if (!String(head, Charsets.US_ASCII).startsWith("SQLite format 3")) {
                        tmp.delete(); ui.toast("Not a Car OBD backup file")
                    } else {
                        File(f.path + "-wal").delete(); File(f.path + "-shm").delete()
                        tmp.copyTo(f, overwrite = true); tmp.delete()
                        ui.toast("Restored")
                    }
                } catch (e: Exception) {
                    ui.toast("Restore failed: ${e.message}")
                } finally {
                    Db.reopen(a)
                    ObdManager.reloadVehicle()
                }
            }.setNegativeButton("Cancel", null).show()
    }
}
