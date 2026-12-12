package com.dilip.carobd

import android.content.Context
import android.content.Intent
import android.location.Location
import android.os.Build
import java.io.Writer
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.LinkedBlockingQueue
import kotlin.math.sqrt

/** Fixed-size history buffer for live graphs. */
class Ring(private val size: Int = 240) {
    private val buf = FloatArray(size)
    private var n = 0
    private var head = 0

    @Synchronized
    fun add(v: Float) {
        buf[head] = v; head = (head + 1) % size; if (n < size) n++
    }

    @Synchronized
    fun values(): FloatArray = FloatArray(n) { buf[(head - n + it + size) % size] }
}

object ObdManager {
    enum class State { DISCONNECTED, CONNECTING, CONNECTED }

    @Volatile var state = State.DISCONNECTED
        private set
    @Volatile var status = "Not connected"
    @Volatile var deviceName = ""
    val values = ConcurrentHashMap<Int, Double>()
    val texts = ConcurrentHashMap<Int, String>()
    val history = ConcurrentHashMap<Int, Ring>()
    @Volatile var monitorRaw: IntArray? = null
    @Volatile var supported: Set<Int> = emptySet()
    @Volatile var batteryV: Double? = null
    @Volatile var elmVersion = ""
    @Volatile var protocol = ""
    @Volatile var vin = ""
    /** "Lock to this car": called when the connected car's VIN differs from the active vehicle's saved VIN. Arguments: saved VIN, VIN just read, saved vehicle that has that VIN (or null). */
    @Volatile var vinListener: ((String, String, Vehicle?) -> Unit)? = null
    /** VIN the user chose to keep using in this app run, so the question is not asked again on every reconnect. */
    private var vinKept = ""
    @Volatile var diagText = "Connect to the car, then choose an action above."
    @Volatile var busy = false
    private val pendingDiag = java.util.concurrent.atomic.AtomicInteger(0)
    @Volatile var cycleMs = 0L
    @Volatile var logFile = ""
    @Volatile var engineOn = false
        set(v) { field = v; try { ObdService.refreshWake() } catch (_: Exception) {} }
    /** True while the app is on screen; live screens (gauges, drive mode…) want fast data, everything else can poll slowly. */
    @Volatile var appVisible = true
    @Volatile var livePage = true
    @Volatile var wakeUntil = 0L
    private var lastPrio = -1
    @Volatile var ecuReady = false
    @Volatile var lastEvent: DriveEvent? = null
    @Volatile var lastEventAt = 0L
    @Volatile var vehicle: Vehicle = Vehicle()
    val engine = TripEngine()
    val battHist = Ring(900)
    @Volatile var perfMode = false
    @Volatile var lastCrank: Pair<Double, Double>? = null   // (min during crank, resting before)
    private val vSamples = ArrayDeque<Pair<Long, Double>>()
    @Volatile private var preCrankUntil = 0L
    @Volatile private var preCrank = false
    private var fuelChecked = false
    private var ltKmpl: Double? = null
    private var ltKmplAt = 0L

    private val logLines = ArrayDeque<String>()
    private val jobs = LinkedBlockingQueue<(Elm327) -> Unit>()
    private val idleRpm = ArrayDeque<Double>()
    @Volatile private var transport: ObdTransport? = null
    @Volatile private var userStopped = false
    @Volatile private var odoFromEcu = false
    lateinit var app: Context
        private set

    private val FAST = listOf(0x0C, 0x0D, 0x10, 0x0B, 0x11, 0x04, 0x5E, 0x44, 0x05)

    /** Readings that stay meaningful after the car is off; the last value of each is kept on the phone. */
    private val keepIds = intArrayOf(0x05, 0x0F, 0x2F, 0x42, 0x46, 0x5C, 0x06, 0x07)
    private val savedVals = java.util.concurrent.ConcurrentHashMap<Int, Double>()
    @Volatile private var savedAt = 0L
    @Volatile private var savedDirty = false
    /** Live reading, else the last known one (for the kept readings). */
    fun shown(p: Int): Double? = values[p] ?: savedVals[p]
    private fun saveVals() {
        for (p in keepIds) values[p]?.let { savedVals[p] = it }
        batteryV?.let { savedVals[0x42] = it }
        Prefs.lastValues = savedVals.entries.joinToString(";") { "${it.key}=${it.value}" }
        savedAt = System.currentTimeMillis(); savedDirty = false
    }

    fun init(ctx: Context) {
        if (::app.isInitialized) return
        app = ctx.applicationContext
        Prefs.init(app)
        Prefs.battHistSnap.split(",").forEach { x -> x.toFloatOrNull()?.let { battHist.add(it) } }
        Prefs.lastValues.split(";").forEach { e -> val kv = e.split("="); if (kv.size == 2) { val k = kv[0].toIntOrNull(); val d = kv[1].toDoubleOrNull(); if (k != null && d != null) savedVals[k] = d } }
        Db.init(app)
        Alerts.init(app)
        vehicle = Db.activeVehicle()
        engine.onEvent = { e -> onDriveEvent(e) }
    }

    /** The user chose to keep the active vehicle although the VIN differs (do not ask again until the app restarts). */
    fun keepVin(v: String) { vinKept = v }

    fun reloadVehicle() {
        vehicle = Db.activeVehicle()
    }

    fun log(s: String) {
        synchronized(logLines) {
            logLines.addLast(s)
            while (logLines.size > 200) logLines.removeFirst()
        }
    }

    fun logText(): String = synchronized(logLines) { logLines.joinToString("\n") }

    /* ---------------- connection ---------------- */

    fun connect(ctx: Context, factory: () -> ObdTransport) {
        init(ctx)
        if (state != State.DISCONNECTED) return
        userStopped = false
        userDisconnected = false
        state = State.CONNECTING
        status = "Connecting…"
        values.clear(); texts.clear(); history.clear(); batteryV = null
        SpecEngine.reset()
        AlertCenter.resetSession()
        jobs.clear()
        reloadVehicle()
        try {
            val i = Intent(app, ObdService::class.java)
            if (Build.VERSION.SDK_INT >= 26) app.startForegroundService(i) else app.startService(i)
        } catch (e: Exception) {
            log("Service start failed: ${e.message}")
        }
        Thread({ runLoop(factory) }, "obd-worker").start()
    }

    @Volatile var userDisconnected = false

    /** Link in use: 0 classic Bluetooth, 1 Bluetooth LE, 2 WiFi (-1 until a link is opened). */
    @Volatile var linkType = -1

    fun disconnect() {
        userDisconnected = true
        userStopped = true
        transport?.close()
    }

    private val vinRe = Regex("[A-HJ-NPR-Z0-9]{17}")

    /** Looks for the 17-character VIN: Mode 09 PID 02, then (deep) other ECU addresses and UDS F190. */
    fun readVin(e: Elm327, deep: Boolean): String? {
        fun pick(s: String) = vinRe.find(s.replace(" ", "").uppercase())?.value
        try { pick(e.info09(0x02))?.let { return it } } catch (_: Exception) {}
        if (!deep) return null
        try {
            if (e.isCan) {
                for (h in listOf("7E0", "7E1", "7E2", "7E3")) try { pick(e.info09(0x02, h))?.let { return it } } catch (_: Exception) {}
                for (h in listOf("7E0", "7E1", "7E2", "7E3", "7E4")) try { pick(e.udsVin(h))?.let { return it } } catch (_: Exception) {}
            } else try { pick(e.info09(0x02))?.let { return it } } catch (_: Exception) {}
        } finally { try { e.setHeader(null) } catch (_: Exception) {} }
        return null
    }

    /** Searches the car for its VIN and stores it on the active vehicle. Callback runs on the main thread. */
    fun fetchVin(cb: (String?, String) -> Unit) {
        val main = android.os.Handler(android.os.Looper.getMainLooper())
        if (state != State.CONNECTED) { cb(null, "Connect to the car first (ignition ON), then try again."); return }
        jobs.add { e ->
            val v = readVin(e, deep = true)
            if (v != null) {
                vin = v; vehicle.vin = v; Db.saveVehicle(vehicle)
                main.post { cb(v, "VIN read from the car's ECU") }
            } else main.post { cb(null, "This car did not share its VIN over OBD (common on some models). Enter it from the RC book or the windscreen plate.") }
        }
    }

    fun runDiag(title: String, block: (Elm327) -> String) {
        if (state != State.CONNECTED) {
            diagText = "Not connected."
            return
        }
        pendingDiag.incrementAndGet()
        busy = true
        diagText = "$title…"
        jobs.add { e ->
            diagText = try {
                diagText = "$title…"
                block(e)
            } catch (ex: Exception) {
                "Error: ${ex.message}"
            }
            // stay busy while other diagnostic jobs are still queued
            busy = pendingDiag.decrementAndGet() > 0
        }
    }

    fun terminal(cmd: String) {
        if (state != State.CONNECTED) return
        jobs.add { e -> e.raw(cmd.trim().uppercase(), 5000) }
    }

    /** Delay between poll cycles: adapts to what the user is looking at and whether the car is standing still. */
    private fun adaptiveDelay(): Int {
        val base = Prefs.pollDelayMs
        if (Prefs.powerMode == 0 || perfMode) return base
        val eco = Prefs.powerMode == 2
        val still = (values[0x0D] ?: 0.0) < 1.0
        return when {
            appVisible && livePage -> base
            appVisible -> if (eco) 300 else 80
            else -> (if (eco) 1800 else 700) + (if (still) (if (eco) 1200 else 500) else 0)
        }
    }

    /** True when nobody needs the full live data set (screen off or a non-live page). */
    private fun lightPolling() = Prefs.powerMode > 0 && !(appVisible && livePage) && !perfMode

    private fun applyBlePriority(parked: Boolean) {
        val want = when {
            Prefs.powerMode == 0 -> 1
            parked -> 2
            appVisible && livePage -> 1
            Prefs.powerMode == 2 || !appVisible -> 2
            else -> 0
        }
        if (want == lastPrio) return
        lastPrio = want
        (transport as? BleTransport)?.setPriority(want)
    }

    private fun sleepCheck(ms: Long, breakOnJob: Boolean = false) {
        var left = ms
        while (left > 0 && !userStopped && !(breakOnJob && (jobs.isNotEmpty() || (appVisible && livePage)))) {
            Thread.sleep(minOf(250L, left)); left -= 250
        }
    }

    private fun runLoop(factory: () -> ObdTransport) {
        var attempt = 0
        try {
            while (!userStopped) {
                val ok = try {
                    session(factory) { attempt = 0 }
                    true
                } catch (e: Exception) {
                    status = "Error: ${e.message}"
                    log("ERROR: ${e.message}")
                    if (!userStopped && engineOn && state == State.CONNECTED)
                        AlertCenter.raise(app, "link", AlertCenter.WARN, "OBD adapter disconnected",
                            "Lost connection to ${deviceName.ifEmpty { "the adapter" }} while the engine was running" +
                                    (if (Prefs.autoReconnect) " – reconnecting automatically." else "."), 5 * 60_000L)
                    false
                } finally {
                    try { transport?.close() } catch (_: Exception) {}
                    transport = null
                }
                if (userStopped || !Prefs.autoReconnect) break
                attempt++
                if (attempt > 40) break
                state = State.CONNECTING
                status = (if (ok) "Link closed" else status) + " – reconnecting in 10 s (try $attempt)"
                // back off when the car/adapter stays away: 10 s, then 30 s, then 60 s (saves phone battery)
                sleepCheck(if (Prefs.powerMode == 0) 10_000L else when { attempt <= 5 -> 10_000L; attempt <= 15 -> 30_000L; else -> 60_000L })
            }
        } finally {
            stopTrip()
            if (odoFromEcu) try { Db.saveVehicle(vehicle) } catch (_: Exception) {}
            if (!Prefs.gpsKeep) Gps.stop()
            if (!Prefs.gpsKeep && (!Prefs.backgroundWatch || userDisconnected)) try { app.stopService(Intent(app, ObdService::class.java)) } catch (_: Exception) {}
            else if (!Prefs.gpsKeep) ObdService.update(app, AppInfo.NAME, "Waiting for the car – will connect automatically")
            else if (Prefs.gpsAlways && !Prefs.roadAssist) ObdService.update(app, AppInfo.NAME, "GPS on · waiting for the adapter")
            if (!status.startsWith("Error")) status = "Disconnected"
            jobs.clear(); pendingDiag.set(0)
            busy = false
            engineOn = false
            saveVals(); saveBattHist()
            state = State.DISCONNECTED
            CarWidget.update(app)
        }
    }

    /** Initialises the ECU side; returns false if the ECU is asleep (ignition off). */
    private fun prepareEcu(elm: Elm327): Boolean {
        try {
            elm.init()
        } catch (e: Exception) {
            if (!transportUp()) throw e
            log("ECU not ready: ${e.message}")
            return false
        }
        elmVersion = elm.version
        protocol = elm.protocol
        supported = elm.supportedPids()
        try {
            val found = if (Prefs.skipVin) null else readVin(elm, deep = false)
            vin = found ?: ""
            if (found != null && vehicle.vin.isEmpty()) {
                vehicle.vin = found; Db.saveVehicle(vehicle)   // first time: remember this VIN for the active vehicle
            } else if (found != null && !vehicle.vin.equals(found, ignoreCase = true) && !found.equals(vinKept, ignoreCase = true)) {
                // a different car than the one saved: look for another saved vehicle with this VIN and ask the user what to do
                val match = Db.vehicles().firstOrNull { it.id != vehicle.id && it.vin.equals(found, ignoreCase = true) }
                vinListener?.invoke(vehicle.vin, found, match)
            }
        } catch (_: Exception) {
        }
        // the standard odometer is tried even when the car does not list it as supported
        try {
            elm.pid01(0xA6)?.let { d ->
                Pids.byId[0xA6]?.decode?.invoke(d)?.let { odo ->
                    if (odo > 0) {
                        vehicle.odoKm = odo; odoFromEcu = true; Db.saveVehicle(vehicle)
                        if (0xA6 !in supported) supported = supported + 0xA6
                    }
                }
            }
        } catch (_: Exception) {}
        ecuReady = true
        engineOn = true
        CarWidget.update(app)
        if (Prefs.autoDtc) autoDtcScan(elm)
        return true
    }

    private fun transportUp() = transport?.connected == true

    private fun session(factory: () -> ObdTransport, onConnected: () -> Unit) {
        val t = factory()
        transport = t
        linkType = when (t) { is WifiTransport -> 2; is BleTransport -> 1; else -> 0 }
        deviceName = t.name
        status = "Opening ${t.name}…"
        t.open()
        val elm = Elm327(t, ::log, Prefs.protocol)
        status = "Initialising ELM327…"
        ecuReady = false
        odoFromEcu = false
        prepareEcu(elm)
        state = State.CONNECTED
        onConnected()
        Gps.start(app)
        var csv: Writer? = if (Prefs.csvLogging) openCsv() else null

        val slow = supported.filter { it < 0x10000 && !Pids.isBitmap(it) && it !in FAST }.toMutableList()
        if (0x01 !in slow) slow.add(0, 0x01)
        if (Prefs.voltMethod == "ECU" && 0x42 in supported && 0x42 !in slow) slow.add(0x42)
        var slowIdx = 0
        var cycle = 0
        var lastCsv = 0L
        var lastTrack = 0L
        var lastSave = 0L
        var lastOk = System.currentTimeMillis()
        var zeroRpmSince = 0L
        var waitTick = 0
        var lastNotif = 0L
        var parkedSince = 0L
        var gpsOn = true
        lastPrio = -1

        try {
            while (!userStopped) {
                while (true) {
                    val j = jobs.poll() ?: break
                    j(elm)
                }
                if (!transportUp()) throw java.io.IOException("Connection lost")
                val now0 = System.currentTimeMillis()

                if (!engineOn) {
                    // Ignition off: sample battery quickly (parked monitor + crank capture); a jump above
                    // 13.1 V means the alternator is charging, i.e. the engine has just been started.
                    if (parkedSince == 0L) parkedSince = now0
                    val eco = Prefs.powerMode == 2
                    // Balanced/Eco: after the first minutes parked, check the battery only now and then instead of continuously.
                    val slowPark = Prefs.powerMode > 0 && !(appVisible && livePage) && now0 - parkedSince > (if (eco) 20_000L else 120_000L) && now0 > wakeUntil
                    status = if (slowPark) "Ignition off – low-power parked monitor" else "Ignition off – parked battery monitor"
                    applyBlePriority(slowPark)
                    waitTick++
                    var samples = 0
                    var charging = false
                    if (slowPark) {
                        if (gpsOn && !Prefs.gpsKeep) { Gps.stop(); gpsOn = false }
                        elm.batteryVoltage()?.let { bv -> samples = 1; recordVolt(bv); if (bv > 13.1) charging = true }
                        if (!charging) sleepCheck(if (eco) 15_000 else 8_000, breakOnJob = true)
                    } else {
                        val until = System.currentTimeMillis() + 5000
                        while (!userStopped && System.currentTimeMillis() < until && jobs.isEmpty()) {
                            val bv = elm.batteryVoltage() ?: break
                            samples++
                            recordVolt(bv)
                            if (bv > 13.1) { charging = true; break }
                            Thread.sleep(150)
                        }
                        if (samples == 0) sleepCheck(5000)
                    }
                    AlertCenter.check(app)
                    if (waitTick % 3 == 0) updateNotification()
                    val woke = if (!ecuReady) prepareEcu(elm)
                    else (elm.pid01(0x0C) ?: (if (vehicle.isEv) elm.pid01(0x0D) else null)) != null || ((charging || waitTick % 6 == 0) && prepareEcu(elm))
                    if (woke) {
                        parkedSince = 0L
                        if (!gpsOn) { Gps.start(app); gpsOn = true }
                        engineOn = true; lastOk = System.currentTimeMillis(); status = "Connected"
                        preCrank = true; preCrankUntil = System.currentTimeMillis() + 45_000
                        if (charging) analyseCrank()
                        if (slow.size <= 1) {
                            slow.clear()
                            slow.addAll(supported.filter { it < 0x10000 && !Pids.isBitmap(it) && it !in FAST })
                            if (0x01 !in slow) slow.add(0, 0x01)
                            if (Prefs.voltMethod == "ECU" && 0x42 in supported && 0x42 !in slow) slow.add(0x42)
                        }
                    }
                    if (!engineOn) continue
                }
                status = "Connected"

                var rpmOk = false
                val crankWatch = preCrank && now0 < preCrankUntil
                if (perfMode || crankWatch) {
                    // fast path: speed + RPM only (performance timing / crank-voltage capture)
                    val okR = readPid(elm, 0x0C)
                    val okS = readPid(elm, 0x0D)
                    rpmOk = okR || okS
                    if (crankWatch) {
                        elm.batteryVoltage()?.let { recordVolt(it) }
                        if ((values[0x0C] ?: 0.0) > 400) {
                            analyseCrank(); preCrank = false
                        }
                    }
                } else {
                    for (p in FAST) if (p in supported) {
                        val ok = readPid(elm, p)
                        if (p == 0x0C && ok) rpmOk = true
                    }
                    if (0x0C !in supported && 0x0D in supported) rpmOk = true
                    val light = lightPolling()
                    repeat(1) {
                        if (slow.isNotEmpty()) {
                            readPid(elm, slow[slowIdx % slow.size]); slowIdx++
                        }
                    }
                    if (cycle % 10 == 0) elm.batteryVoltage()?.let { recordVolt(it) }
                    if (preCrank && (values[0x0C] ?: 0.0) > 400) preCrank = false
                }
                cycle++
                AltLog.sample()

                val now = System.currentTimeMillis()
                if (rpmOk) lastOk = now
                else if (now - lastOk > 20_000) {
                    log("No ECU response for 20 s – ignition off")
                    parkedSince = 0L
                    stopTrip()
                    engineOn = false
                    values.remove(0x0C); values.remove(0x0D)
                    continue
                }

                CarWidget.maybeUpdate(app)
                val rpm = values[0x0C]
                val spd = values[0x0D]
                val running = if (vehicle.isEv) (spd ?: 0.0) > 0.5 else (rpm ?: 0.0) > 400
                if (vehicle.isEv) engine.current?.let { tc ->
                    val soc = values[0x2F]
                    if (soc != null && tc.fuelStartPct >= 0 && soc <= tc.fuelStartPct) tc.fuel = (tc.fuelStartPct - soc) / 100.0 * vehicle.tankL
                }
                if (spd != null && spd < 1 && running) {
                    synchronized(idleRpm) {
                        rpm?.let { idleRpm.addLast(it) }
                        while (idleRpm.size > 120) idleRpm.removeFirst()
                    }
                }
                if (Prefs.autoTrip && engine.current == null && running) startTrip()
                if (engine.current != null && Prefs.autoTrip) {
                    if (!running) {
                        if (zeroRpmSince == 0L) zeroRpmSince = now
                        if (now - zeroRpmSince > Prefs.drvOffSecs * 1000L) stopTrip()
                    } else zeroRpmSince = 0L
                }
                engine.update(spd, rpm, fuelRate(), values[0x05])
                AlertCenter.check(app)
                if (now - lastNotif >= 5000) { lastNotif = now; updateNotification() }
                val tr0 = engine.current
                if (tr0 != null && !fuelChecked && now - tr0.start > 90_000) {
                    fuelChecked = true
                    val f = values[0x2F]
                    if (f != null) {
                        val prev = Db.trips(vehicle.id, 0, 3).firstOrNull { it.id != tr0.id && it.end > 0 }
                        if (prev != null) AlertCenter.checkFuelJump(app, prev.fuelEndPct, f, vehicle.tankL, vehicle.spec.unit)
                    }
                }

                val tr = engine.current
                if (tr != null && now - lastTrack >= 1000) {
                    lastTrack = now
                    val g = Gps.fresh()
                    try {
                        val extra = HashMap<Int, Double>()
                        for (p in TRACK_PIDS) values[p]?.let { extra[p] = it }
                        if (0x23 !in extra) values[0x22]?.let { extra[0x23] = it }
                        if (0x42 !in extra) batteryV?.let { extra[0x42] = it }
                        g?.takeIf { it.hasAltitude() }?.let { extra[TrackKeys.ALT] = it.altitude }
                        NoiseMeter.setActive(true); NoiseMeter.latest(now)?.let { extra[TrackKeys.NOISE] = it }
                        Db.insertTrack(tr.id, TrackPoint(now, g?.latitude, g?.longitude, spd ?: 0.0, rpm ?: 0.0,
                            g?.let { if (it.hasSpeed()) it.speed * 3.6 else null }, extra,
                            RoadAssist.info?.takeIf { now - RoadAssist.lastFix < 10_000 }?.limit, RoadAssist.info?.takeIf { now - RoadAssist.lastFix < 10_000 }?.wayId ?: 0L))
                    } catch (_: Exception) {
                    }
                }
                if (tr != null && now - lastSave >= 30_000) {
                    lastSave = now
                    try { Db.updateTrip(tr) } catch (_: Exception) {}
                }
                if (csv != null && now - lastCsv >= 1000) {
                    lastCsv = now
                    writeCsvRow(csv)
                }
                cycleMs = now - now0
                applyBlePriority(false)
                val d = adaptiveDelay()
                if (d > 0) Thread.sleep(d.toLong())
            }
        } finally {
            try { csv?.close() } catch (_: Exception) {}
        }
    }

    /* ---------------- trips & events ---------------- */

    /** Something happened that may mean the car just woke (e.g. car Bluetooth connected): poll normally for a while. */
    fun wakeNow(ms: Long = 3 * 60_000L) {
        wakeUntil = System.currentTimeMillis() + ms
        try { ObdService.refreshWake() } catch (_: Exception) {}
    }

    @Synchronized
    fun startTrip() {
        if (engine.current != null) return
        fuelChecked = false
        val merge = Prefs.tripMergeMin
        if (merge > 0) {
            try {
                val last = Db.trips(vehicle.id, 0, 1).firstOrNull()
                if (last != null && last.end > 0 && System.currentTimeMillis() - last.end < merge * 60_000L) {
                    engine.resume(vehicle, last)
                    fuelChecked = true
                    log("Trip resumed (stop shorter than $merge min)")
                    return
                }
            } catch (_: Exception) {
            }
        }
        val t = engine.start(vehicle, values[0x2F])
        try { Db.insertTrip(t) } catch (e: Exception) { log("DB: ${e.message}") }
    }

    /** Range left from fuel level and recent economy (trip average once > 5 km, else 30-day average). */
    /** Readings saved with every second of a drive so the trip can be exported to Excel with the full table. */
    val TRACK_PIDS = intArrayOf(0x49, 0x11, 0x23, 0x10, 0x2F, 0x63, 0x04, 0x0B, 0x5C, 0x05, 0x06, 0x08, 0x07, 0x09, 0x46, 0x33, 0x5B, 0x7A, 0x7C, 0x0F, 0x78, 0x79, 0x42)

    fun rangeKm(): Double? {
        val f = shown(0x2F) ?: return null
        val t = engine.current
        val k = t?.kmpl?.takeIf { t.distanceKm > 5 } ?: longTermKmpl() ?: vehicle.ratedKmpl.takeIf { it > 0 } ?: return null
        return f / 100.0 * vehicle.tankL * k
    }

    fun longTermKmpl(): Double? {
        val now = System.currentTimeMillis()
        if (now - ltKmplAt > 10 * 60_000L) {
            ltKmplAt = now
            ltKmpl = try {
                val tr = Db.trips(vehicle.id, now - 30 * 86_400_000L)
                val km = tr.sumOf { it.distanceKm }
                val fu = tr.sumOf { it.fuel }
                if (km > 10 && fu > 0.3) km / fu else null
            } catch (_: Exception) { null }
        }
        return ltKmpl
    }

    private var battSaveN = 0
    /** Keeps the last 300 battery readings in the preferences (see Prefs.battHistSnap). */
    fun saveBattHist() { try { Prefs.battHistSnap = battHist.values().takeLast(300).joinToString(",") { "%.2f".format(java.util.Locale.US, it) } } catch (_: Exception) {} }

    @Volatile private var ecuVoltAt = 0L
    private fun recordVolt(v: Double, fromEcu: Boolean = false) {
        if (fromEcu) ecuVoltAt = System.currentTimeMillis()
        else if (Prefs.voltMethod == "ECU" && System.currentTimeMillis() - ecuVoltAt < 15_000) return
        batteryV = v
        battHist.add(v.toFloat())
        if (++battSaveN >= 20) { battSaveN = 0; saveBattHist() }
        val now = System.currentTimeMillis()
        synchronized(vSamples) {
            vSamples.addLast(now to v)
            while (vSamples.isNotEmpty() && now - vSamples.first().first > 25_000) vSamples.removeFirst()
        }
    }

    /** Engine has just started: the lowest voltage in the last seconds is the cranking dip. */
    private fun analyseCrank() {
        val list = synchronized(vSamples) { vSamples.toList() }
        if (list.size < 4) return
        val now = System.currentTimeMillis()
        val recent = list.filter { now - it.first < 10_000 }
        val minP = recent.minByOrNull { it.second } ?: return
        val before = list.filter { it.first < minP.first - 300 }
        val rest = (before.maxOfOrNull { it.second } ?: list.first().second).coerceAtMost(13.0)
        if (rest - minP.second < 0.4) return   // no visible dip – crank happened between samples
        lastCrank = minP.second to rest
        log("Crank: %.2f V (rest %.2f V)".format(minP.second, rest))
        try {
            val a = org.json.JSONArray(Prefs.crankHistory)
            a.put(org.json.JSONObject().put("t", now).put("min", minP.second).put("rest", rest).put("vid", vehicle.id))
            val out = org.json.JSONArray()
            for (i in maxOf(0, a.length() - 30) until a.length()) out.put(a.get(i))
            Prefs.crankHistory = out.toString()
        } catch (_: Exception) {
        }
        if (minP.second < Prefs.crankLowV)
            AlertCenter.raise(app, "crank", AlertCenter.WARN, "Weak battery – cranking %.1f V".format(minP.second),
                "Voltage dropped to %.1f V while starting (rested %.1f V). A healthy battery stays above about %.1f V. Get the battery tested.".format(minP.second, rest, Prefs.crankLowV),
                6 * 3600_000L, "Battery is weak")
    }

    private fun updateNotification() {
        if (!::app.isInitialized) return
        val t = engine.current
        val text = when {
            t != null -> "▶ Trip %.1f km · %s · %s · score %d".format(t.distanceKm, hmsS(t.durationS),
                t.kmpl?.let { "%.1f km/%s".format(it, vehicle.spec.unit) } ?: "--", t.score)
            engineOn -> "Engine on · ${values[0x0D]?.let { "%.0f km/h".format(it) } ?: ""} · ${batteryV?.let { "%.1f V".format(it) } ?: ""}"
            else -> "Ignition off · battery ${batteryV?.let { "%.2f V".format(it) } ?: "--"}"
        }
        ObdService.update(app, "${vehicle.name} – ${AppInfo.NAME}", text)
    }

    private fun hmsS(s: Double): String {
        val x = s.toLong()
        return "%d:%02d:%02d".format(x / 3600, (x % 3600) / 60, x % 60)
    }

    @Synchronized
    fun stopTrip() {
        val t = engine.stop(values[0x2F]) ?: return
        lastTripEnd = System.currentTimeMillis()
        try {
            val tooShort = (Prefs.drvMinLenMin > 0 && t.durationS < Prefs.drvMinLenMin * 60.0) ||
                    (Prefs.drvMinDistKm > 0f && t.distanceKm < Prefs.drvMinDistKm)
            if ((t.distanceKm > 0.05 || t.durationS > 60) && !tooShort) {
                Db.updateTrip(t)
                if (!odoFromEcu) {
                    vehicle.odoKm += t.distanceKm - t.odoCounted
                    t.odoCounted = t.distanceKm
                    Db.updateTrip(t)
                    Db.saveVehicle(vehicle)
                } else Db.saveVehicle(vehicle)
                (Gps.fresh() ?: Gps.last)?.let { g ->
                    Prefs.parkLat = g.latitude; Prefs.parkLon = g.longitude; Prefs.parkT = System.currentTimeMillis()
                }
                if (Prefs.tripNotify && ::app.isInitialized) {
                    val k = t.kmpl
                    Alerts.notify(
                        app, 2000, "Trip saved – %.1f km".format(t.distanceKm),
                        "Economy: ${if (k != null) "%.1f km/${vehicle.spec.unit}".format(k) else "--"} · " +
                                "Score ${t.score} · ${t.events} events · cost %.0f".format(t.cost)
                    )
                    Maint.checkAndNotify(app)
                }
                if (::app.isInitialized) AutoExport.run(app, t)
                Sync.kick()   // send the finished drive to the other phone
            } else Db.deleteTrip(t.id)
        } catch (e: Exception) {
            log("DB: ${e.message}")
        }
    }

    private fun onDriveEvent(e: DriveEvent) {
        Gps.fresh()?.let { e.lat = it.latitude; e.lon = it.longitude }
        lastEvent = e
        lastEventAt = System.currentTimeMillis()
        try { Db.insertEvent(e) } catch (_: Exception) {}
        if (e.type == DriveEvent.EV_BRAKE || e.type == DriveEvent.EV_ACC) Alerts.beepIfQuiet()
        if (::app.isInitialized)
            AlertCenter.raise(app, "ev_${e.type}", if (e.type == DriveEvent.EV_SUDDEN) AlertCenter.WARN else AlertCenter.INFO,
                e.label, "Driving event during trip on ${vehicle.name}.", 0L, notify = Prefs.notifyDrivingEvents)
    }

    // ---- trips from GPS alone, when the adapter is not connected ----
    private var gpsMoveN = 0
    @Volatile private var lastTripEnd = 0L
    private var gpsStillSince = 0L
    private var gpsTripOn = false
    private var gpsTrackAt = 0L
    /** True while a trip is being recorded from GPS only. */
    val gpsOnlyTrip: Boolean get() = gpsTripOn

    private fun gpsDrive(l: Location) {
        if (!Prefs.gpsTrips) { if (gpsTripOn) { gpsTripOn = false; stopTrip() }; return }
        if (state == State.CONNECTED && engineOn) { gpsTripOn = false; gpsMoveN = 0; return }   // the adapter records this drive
        if (!l.hasSpeed() || l.accuracy > 30f) return
        val kmh = l.speed * 3.6; val now = System.currentTimeMillis()
        if (engine.current == null) {
            gpsMoveN = if (kmh >= Prefs.drvStartSpeed) gpsMoveN + 1 else 0
            if (gpsMoveN >= Prefs.drvStartSecs && now - lastTripEnd >= Prefs.drvCooldownS * 1000L) { startTrip(); gpsTripOn = engine.current != null; gpsStillSince = 0L; gpsTrackAt = 0L; log("Trip started from GPS (adapter not connected)") }
            return
        }
        if (!gpsTripOn) return
        engine.update(kmh, null, null, null)
        if (now - gpsTrackAt >= 1000) {
            gpsTrackAt = now
            try { Db.insertTrack(engine.current!!.id, TrackPoint(now, l.latitude, l.longitude, kmh, 0.0, kmh, HashMap<Int, Double>().also { m -> if (l.hasAltitude()) m[TrackKeys.ALT] = l.altitude; NoiseMeter.setActive(true); NoiseMeter.latest(now)?.let { m[TrackKeys.NOISE] = it } }, null, 0L)) } catch (_: Exception) {}
        }
        if (kmh < 2) {
            if (gpsStillSince == 0L) gpsStillSince = now
            else if (now - gpsStillSince > Prefs.drvEndMin * 60_000L && now - (engine.current?.start ?: now) > Prefs.drvIgnoreEarlyMin * 60_000L) { gpsTripOn = false; gpsMoveN = 0; stopTrip(); log("GPS trip saved") }
        } else gpsStillSince = 0L
    }

    fun onGps(l: Location) {
        try { gpsDrive(l) } catch (_: Exception) {}
        val src = Prefs.speedSource
        if (src == "gps" || (src == "auto" && 0x0D !in supported)) values[0x0D] = SpeedAvg.add(System.currentTimeMillis(), l.speed * 3.6)
        engine.onGps(l, values[0x0D])
    }

    private fun autoDtcScan(elm: Elm327) {
        try {
            val all = elm.readDtcs("03", "Stored") + elm.readDtcs("07", "Pending")
            val fresh = all.filter { Db.insertDtc(vehicle.id, it) }
            if (fresh.isNotEmpty()) {
                val txt = fresh.joinToString("\n") { "${it.code} ${DtcDb.describe(it.code)}" }
                AlertCenter.raise(app, "dtc", AlertCenter.CRIT, "New fault code(s) – ${vehicle.name}", txt, 60_000L,
                    "Warning. New engine fault code detected.")
                diagText = "Auto-scan found new codes:\n$txt\n\nOpen 'Read DTCs' for details."
            }
        } catch (e: Exception) {
            log("Auto DTC scan failed: ${e.message}")
        }
    }

    /* ---------------- reading ---------------- */

    @Volatile private var odoSavedAt = 0L

    /** The car's own odometer (PID A6) is the truth: follow it while driving and keep it on the vehicle. */
    private fun updateOdometer(km: Double) {
        val v = vehicle
        odoFromEcu = true
        if (Math.abs(v.odoKm - km) < 0.05) return
        v.odoKm = km
        val now = System.currentTimeMillis()
        if (now - odoSavedAt >= 30_000) { odoSavedAt = now; try { Db.saveVehicle(v) } catch (_: Exception) {} }
    }

    private fun readPid(elm: Elm327, p: Int): Boolean {
        val d = elm.pid01(p) ?: return false
        val def = Pids.byId[p]
        try {
            if (p == 0x01) monitorRaw = d
            if (def == null) {
                texts[p] = d.joinToString(" ") { "%02X".format(it) }
                return true
            }
            def.decode?.let {
                var v = it(d)
                if (p == 0x0D) {
                    v *= 1.0 + Prefs.speedCorrPct / 100.0
                    if (Prefs.speedSource == "gps") Gps.fresh()?.let { v = it.speed * 3.6 }
                    v = SpeedAvg.add(System.currentTimeMillis(), v)
                }
                if (p == 0x42 && Prefs.voltMethod == "ECU") recordVolt(v, true)
                values[p] = v
                if (p in keepIds) { savedDirty = true; if (System.currentTimeMillis() - savedAt > 10_000) saveVals() }
                if (p == 0xA6 && v > 0) updateOdometer(v)
                if (p == 0x5B && vehicle.isEv) values[0x2F] = v
                history.getOrPut(p) { Ring() }.add(v.toFloat())
                SpecEngine.feed(p, v)
                if (p == 0x0D) PerfMeter.onSpeed(System.currentTimeMillis(), v)
            }
            def.text?.let { texts[p] = it(d) }
        } catch (_: Exception) {
        }
        return true
    }

    /**
     * Fuel consumption per hour in the vehicle's fuel unit (L/h, or kg/h for CNG).
     * Uses PID 5E if available, else MAF, else speed-density (MAP/IAT/RPM).
     */
    fun fuelRate(): Double? {
        val v = vehicle
        val spec = v.spec
        if (v.isEv) return null
        val corr = v.fuelCorr
        values[0x5E]?.let { return it * corr }
        val rpm = values[0x0C] ?: return null
        if (rpm < 300) return 0.0
        val fs = values[0x03]?.toInt()
        val thr = values[0x11] ?: 100.0
        if (fs == 4 && thr < 20 && rpm > 1100) return 0.0      // deceleration fuel cut
        val lambda = (values[0x44] ?: values[0x24] ?: values[0x34] ?: spec.lambda).coerceIn(0.6, 4.0)
        val afr = spec.afr * lambda
        values[0x10]?.let { AutoLearn.feedVe(v, rpm, values[0x0B], values[0x0F], it, values[0x05]) }
        val maf = values[0x10] ?: run {
            val map = values[0x0B] ?: return null
            val iat = values[0x0F] ?: 30.0
            val imap = rpm * map / (iat + 273.15) / 2.0
            (imap / 60.0) * v.ve * v.dispL * 28.97 / 8.314
        }
        return maf * 3600.0 / (afr * spec.density) * corr
    }

    fun idleRpmStdDev(): Double? {
        val l = synchronized(idleRpm) { idleRpm.toList() }
        if (l.size < 20) return null
        val m = l.average()
        return sqrt(l.sumOf { (it - m) * (it - m) } / l.size)
    }

    private val CSV_COLS = listOf(0x0C, 0x0D, 0x05, 0x0F, 0x0B, 0x10, 0x04, 0x11, 0x0E, 0x06, 0x07, 0x14, 0x15, 0x2F, 0x42, 0x5C, 0x3C)

    private fun openCsv(): Writer? {
        val name = "carobd_log_${stamp()}.csv"
        val os = Exporter.open(app, name) ?: return null
        logFile = "Downloads/CarOBD/$name"
        val w = os.bufferedWriter()
        w.write("time_ms,lat,lon," + CSV_COLS.joinToString(",") { Pids.nameOf(it).replace(",", "") } +
                ",battery_v,fuel_rate,inst_economy,accel_g,trip_km,trip_fuel\n")
        return w
    }

    private fun writeCsvRow(w: Writer) {
        try {
            val t = engine.current
            val g = Gps.fresh()
            w.write(
                System.currentTimeMillis().toString() + "," + (g?.latitude?.toString() ?: "") + "," +
                        (g?.longitude?.toString() ?: "") + "," +
                        CSV_COLS.joinToString(",") { values[it]?.let { v -> "%.2f".format(v) } ?: "" } + "," +
                        (batteryV?.toString() ?: "") + "," +
                        (fuelRate()?.let { "%.3f".format(it) } ?: "") + "," +
                        (engine.instantKmpl?.let { "%.2f".format(it) } ?: "") + "," +
                        "%.3f".format(engine.liveAccelG) + "," +
                        (t?.let { "%.3f".format(it.distanceKm) } ?: "") + "," +
                        (t?.let { "%.3f".format(it.fuel) } ?: "") + "\n"
            )
            w.flush()
        } catch (_: Exception) {
        }
    }
}
