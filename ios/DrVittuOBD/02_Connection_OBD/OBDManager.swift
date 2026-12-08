// ═══════════════════════════════════════════════════════════
// FILE: OBDManager.swift
// WHAT: Heart of the app: connects the adapter, detects supported PIDs, polls values, tracks
//        trips, battery and ignition.
// DEBUG: pollLoop is the polling loop (fast: rpm and speed; slow: everything else). values[pid]
//        holds decoded readings, supported is the PID list. No data: check state and supported
//        first.
// ═══════════════════════════════════════════════════════════

import Foundation
import SwiftUI
import Combine

@MainActor
final class OBDManager: ObservableObject {
    enum State { case disconnected, connecting, connected }

    @Published var state: State = .disconnected
    @Published var status = "Not connected"
    @Published var values: [UInt8: Double] = [:]
    /// Readings shown as text (fuel system status, OBD standard, fuel type…).
    @Published var texts: [UInt8: String] = [:]
    /// Time for one polling round in ms.
    @Published var cycleMs = 0
    /// RPM samples while standing still with the engine running.
    var idleRpm: [Double] = []
    func idleRpmStdDev() -> Double? {
        guard idleRpm.count >= 20 else { return nil }
        let m = idleRpm.reduce(0, +) / Double(idleRpm.count)
        let v = idleRpm.reduce(0.0) { $0 + ($1 - m) * ($1 - m) } / Double(idleRpm.count)
        return v.squareRoot()
    }
    @Published var vin = ""
    /// Set when the connected car's VIN differs from the active vehicle's saved VIN; the root view shows a question for it.
    @Published var vinMismatch: VinMismatch?
    @Published var supported: Set<UInt8> = []
    @Published var dtcs: [String] = []
    @Published var pending: [String] = []
    @Published var permanent: [String] = []
    @Published var milOn = false
    @Published var busy = false
    @Published var lastScan: Date?
    @Published var adapterName = ""
    @Published var suite: [TestResult] = []
    @Published var suiteTime: Date?
    @Published var suiteProgress = ""
    @Published var freeze: [String] = []
    @Published var uds: [UdsModule] = []
    /// Raw bytes of PID 01 (MIL, code count, readiness monitors).
    @Published var monitorRaw: [UInt8]?
    /// Recent running voltages (for the battery / charging analysis).
    var battHist: [Double] = Store.load("battHist") ?? []
    /// (volts, rpm, load %) while the engine runs, for the charging-circuit analysis.
    var altSamples: [(Double, Double, Double)] = (Store.load("altSamples") as [[Double]]?)?.compactMap { $0.count == 3 ? ($0[0], $0[1], $0[2]) : nil } ?? []
    private var battSaveN = 0
    /// Keeps the running-voltage history and charging samples on the phone so the Battery AI survives restarts and disconnects.
    func saveBattData() {
        Store.save("battHist", Array(battHist.suffix(300)))
        Store.save("altSamples", altSamples.suffix(600).map { [$0.0, $0.1, $0.2] })
    }
    private var restV: [Double] = []
    private var lastRpm = 0.0
    /// Performance timing: poll only vehicle speed, as fast as the adapter allows.
    var perfMode = false

    let ble = BLEManager()
    private var bleSink: AnyCancellable?

    init() {
        // the connect screen watches this object: pass on every change of the Bluetooth scanner (state, adapters found)
        bleSink = ble.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        // like the Android app: connect to the last adapter by itself, and keep trying while it is away
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.autoConnect() }
        // the phone moved while the app was closed/suspended: try the adapter now
        NotificationCenter.default.addObserver(forName: .locationWake, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.autoConnect() } }
        autoTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in Task { @MainActor in self?.autoConnect() } }
    }

    private var autoTimer: Timer?
    private var parkedSince: Date?
    /// False while the app is in the background: no adapter searching then, so a disconnected app uses no power.
    var appActive = true
    /// The user pressed Disconnect: do not reconnect by ourselves until the next manual connect.
    private var userStopped = false
    private var auto = false
    private var lastKind: String {
        get { UserDefaults.standard.string(forKey: "lastKind") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "lastKind") }
    }

    /// Reconnects to the adapter used last time (Bluetooth LE, WiFi or MFi classic).
    func autoConnect() {
        // in the background only when "background logging" is on and the adapter is Bluetooth LE (iOS can wake the app for it)
        // not while the Connect screen is scanning for adapters (an automatic attempt would stop that scan)
        guard state == .disconnected, !userStopped, Prefs.autoConnect, !ble.scanning, appActive || (Prefs.bgLog && lastKind == "ble") else { return }
        auto = true
        switch lastKind {
        case "ble":
            if let id = ble.lastId { connectBLE(id: id, name: UserDefaults.standard.string(forKey: "lastName") ?? "OBD adapter", manual: false) }
        case "wifi":
            let v = Store.shared.vehicle
            if !v.wifiHost.isEmpty { connectWiFi(host: v.wifiHost, port: v.wifiPort, manual: false) }
        case "classic":
            if let a = ClassicBTTransport.accessories().first { connectClassic(ExternalAccessoryRef(acc: a), manual: false) }
        default: auto = false
        }
    }

    private func remember(_ kind: String) {
        lastKind = kind
        UserDefaults.standard.set(adapterName, forKey: "lastName")
    }
    var link: ELMLink?
    private var transport: Transport?
    private var pollTask: Task<Void, Never>?

    var connected: Bool { state == .connected }
    var engineOn: Bool { connected && (values[0x0C] ?? 0) > 300 }
    var speed: Double? { values[0x0D] }
    var batteryV: Double? { values[0x42] }
    /// Readings that are still meaningful after the car is off. They are kept on the phone (UserDefaults) so the dashboards show
    /// the last known value instead of "--" when the adapter is not connected.
    static let keepIds: [UInt8] = [0x05, 0x0F, 0x2F, 0x42, 0x46, 0x5C, 0x06, 0x07]
    private var saved: [UInt8: Double] = {
        let d = UserDefaults.standard.dictionary(forKey: "lastValues") as? [String: Double] ?? [:]
        return Dictionary(uniqueKeysWithValues: d.compactMap { k, v in UInt8(k).map { ($0, v) } })
    }()
    private var savedAt = Date.distantPast
    private var dirty = false
    /// Live readings, with the last known value for the ones kept above.
    var shown: [UInt8: Double] { saved.merging(values) { _, new in new } }
    private func saveValues() {
        saveBattData()
        for p in Self.keepIds { if let v = values[p] { saved[p] = v } }
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: saved.map { (String($0.key), $0.value) }), forKey: "lastValues")
        savedAt = Date(); dirty = false
    }
    /// Fuel level now from the car, else the last level read (kept on the phone, so Fuel and Range still show when the adapter is off).
    var fuelLevel: Double? { values[0x2F] ?? saved[0x2F] ?? Self.savedFuel }
    /// Fuel level only while the car is answering (used for trips, never the saved one).
    var liveFuel: Double? { values[0x2F] }
    private static var savedFuel: Double? {
        let d = UserDefaults.standard
        return d.object(forKey: "lastFuelPct") == nil ? nil : d.double(forKey: "lastFuelPct")
    }
    /// How the phone talks to the adapter: "ble", "classic" or "wifi" (the one in use, else the last one used).
    var linkKind: String { state != .disconnected && !kind.isEmpty ? kind : lastKind }

    /// Distance left in the tank from the fuel level and the average economy.
    func rangeKm(store: Store) -> Double? {
        // economy to use: the measured average, or the rated mileage while there is no measured data yet
        let rated: Double? = store.vehicle.ratedKmpl > 0 ? store.vehicle.ratedKmpl : nil
        guard let f = fuelLevel, let e = store.avgEconomy() ?? rated else { return nil }
        // litres left (level % of the tank) multiplied by km per litre
        return f / 100 * store.vehicle.tankL * e
    }

    // MARK: connection attempts

    /// Number of the running connection attempt. Every callback of an attempt compares it with this number; a cancelled or
    /// replaced attempt sees a different number and does nothing, so an old attempt can never spoil the next one.
    private var attempt = 0
    /// The adapter link that is still being opened (not yet handed to begin()), so Cancel can really stop it.
    private var opening: Transport?

    /// Ends the running attempt: its late callbacks become void and a half-open link is dropped.
    private func cancelAttempt() {
        attempt += 1                                  // a new number: the old attempt is void
        opening?.close(); opening = nil               // drop a link that is still being opened
    }

    /// Drops a connection that is still being set up (state .connecting) and returns to .disconnected.
    private func abortConnecting() {
        guard state == .connecting else { return }    // nothing is being set up
        cancelAttempt()                               // void the attempt and close its half-open link
        pollTask?.cancel(); pollTask = nil            // stop the adapter set-up that may already run
        transport?.close(); transport = nil; link = nil
        state = .disconnected; status = "Not connected"
    }

    /// Classic Bluetooth (MFi adapters only, through External Accessory).
    func connectClassic(_ acc: ExternalAccessoryRef, manual: Bool = true) {
        if manual { abortConnecting() }               // an adapter chosen by hand replaces a running (automatic) attempt
        guard state == .disconnected else { return }
        if manual { userStopped = false; auto = false }
        kind = "classic"
        state = .connecting; status = "Connecting to \(acc.name)…"; adapterName = acc.name
        let t = ClassicBTTransport()
        if t.open(acc.acc) { begin(t) } else { fail("\(acc.name) did not open an OBD session. Only MFi (Made for iPhone) classic-Bluetooth adapters can be used.") }
    }

    func connectWiFi(host: String, port: Int, manual: Bool = true) {
        if manual { abortConnecting() }               // an adapter chosen by hand replaces a running (automatic) attempt
        guard state == .disconnected else { return }
        if manual { userStopped = false; auto = false }
        kind = "wifi"
        state = .connecting; status = "Connecting to \(host)…"; adapterName = "WiFi adapter"
        startWiFi(host: host, port: port, retries: 1)
    }

    /// One WiFi attempt. A quick failure (refused / reset: the adapter's server is still starting) is repeated `retries` more times;
    /// no answer at all is not repeated, a second try would only wait again.
    private func startWiFi(host: String, port: Int, retries: Int) {
        attempt += 1                                  // number of this attempt
        let mine = attempt
        let t = WiFiTransport()
        opening = t                                   // so Cancel can stop it
        t.open(host: host, port: port) { [weak self] ok in
            Task { @MainActor in
                guard let self = self, mine == self.attempt else { return }   // cancelled or replaced meanwhile
                self.opening = nil                    // the link is open (or failed): no longer "opening"
                if ok { self.begin(t); return }       // linked: start talking to the adapter
                let why = t.failReason                // set when iOS told us the reason (for example Local Network switched off)
                let quick = !t.timedOut && why.isEmpty   // refused / reset: worth another try
                t.close()                             // drop the dead connection
                if retries > 0 && quick {
                    // second chance after a short pause; nothing happens when the attempt is cancelled in the meantime
                    Task { [weak self] in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        guard let self = self, mine == self.attempt, self.state == .connecting else { return }
                        self.startWiFi(host: host, port: port, retries: retries - 1)
                    }
                    return
                }
                let extra = why.isEmpty ? "" : " (\(why))"   // the reason, when there is one
                self.fail("Could not reach \(host):\(port). Join the adapter's WiFi network first.\(extra)")
            }
        }
    }

    func connectBLE(id: UUID, name: String, manual: Bool = true) {
        if manual { abortConnecting() }               // an adapter tapped by hand replaces a running (automatic) attempt
        guard state == .disconnected else { return }
        if manual { userStopped = false; auto = false }
        kind = "ble"
        state = .connecting; status = "Connecting to \(name)…"; adapterName = name
        // automatic attempt with background logging on: leave the request waiting (no timeout) so iOS wakes the app when the car starts
        let waiting = !manual && Prefs.bgLog
        if waiting { status = "Waiting for \(name) – connects when the car is on" }
        startBLE(id: id, waiting: waiting, retries: 1)
    }

    /// One Bluetooth attempt. When it fails quickly it is repeated `retries` more times after a short pause: BLE adapters often need a second try.
    private func startBLE(id: UUID, waiting: Bool, retries: Int) {
        attempt += 1                                  // number of this attempt
        let mine = attempt
        let started = Date()                          // when this attempt began
        opening = ble                                 // so Cancel can stop it
        ble.connect(id: id, waiting: waiting) { [weak self] ok in
            Task { @MainActor in
                guard let self = self, mine == self.attempt else { return }   // cancelled or replaced meanwhile
                self.opening = nil                    // the link is open (or failed): no longer "opening"
                if ok { self.begin(self.ble); return }                        // linked: start talking to the adapter
                // a quick failure is a set-up glitch and deserves a second try; a failure after the full wait means the adapter is just not there
                let quick = Date().timeIntervalSince(started) < 10
                if retries > 0 && quick {
                    // second chance after a short pause; nothing happens when the attempt is cancelled in the meantime
                    Task { [weak self] in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        guard let self = self, mine == self.attempt, self.state == .connecting else { return }
                        self.startBLE(id: id, waiting: waiting, retries: retries - 1)
                    }
                    return
                }
                // out of tries: with Bluetooth switched off say so, else the usual hint
                self.fail(self.ble.isOn ? "Bluetooth connect failed – is the adapter plugged in and the ignition on?" : self.ble.btState)
                // an automatic attempt that failed: look again soon (only while Bluetooth is on, so a switched-off Bluetooth does not loop)
                if self.auto, self.ble.isOn { Task { [weak self] in try? await Task.sleep(nanoseconds: 10_000_000_000); self?.autoConnect() } }
            }
        }
    }

    private var kind = ""

    /// App went to the background while no adapter is connected: drop any half-open connection attempt and stop scanning,
    /// so the app can be suspended by iOS and uses no power. Auto-reconnect resumes when the app is opened again.
    func suspendSearch() {
        ble.stopScan()
        // background logging: keep the waiting Bluetooth request, iOS wakes the app when the adapter is powered
        if state == .connecting, !(Prefs.bgLog && kind == "ble" && auto) { abortConnecting() }
    }

    func disconnect() {
        userStopped = true
        saveValues()
        cancelAttempt()                               // also stops an attempt that is still opening (the Cancel connecting button)
        pollTask?.cancel(); pollTask = nil
        transport?.close(); transport = nil; link = nil
        state = .disconnected; status = "Not connected"; values = [:]; texts = [:]; UIApplication.shared.isIdleTimerDisabled = false
    }

    private func fail(_ msg: String) {
        saveValues()
        cancelAttempt()                               // late callbacks of this attempt must not touch the next one
        pollTask?.cancel(); pollTask = nil
        transport?.close(); transport = nil; link = nil
        state = .disconnected; values = [:]; texts = [:]
        // a failed automatic attempt only means the car / adapter is not here yet
        status = auto ? "Waiting for the adapter – reconnects by itself" : msg
    }

    private func lost() {
        if state == .disconnected { return }
        auto = Prefs.autoReconnect
        fail("Connection lost")
        if Prefs.autoReconnect { DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.autoConnect() } }
    }

    private func begin(_ t: Transport) {
        pollTask?.cancel(); pollTask = nil               // never two polling tasks (a duplicate begin() would double the traffic)
        transport = t
        let l = ELMLink(t)
        link = l
        // a close only counts while this link is still THE current one: the late close of an older link must not drop a newer one
        let tid = ObjectIdentifier(t)
        t.onClosed = { [weak self] in
            Task { @MainActor in
                guard let self = self, let cur = self.transport, ObjectIdentifier(cur) == tid else { return }
                self.lost()
            }
        }
        status = "Initialising adapter…"
        pollTask = Task { [weak self] in
            guard let self = self else { return }
            // Bluetooth adapters need a moment after the notifications start before they take the first command
            if self.kind == "ble" { try? await Task.sleep(nanoseconds: 300_000_000) }
            if Task.isCancelled { return }
            var ok = await l.initialise()
            if Task.isCancelled { return }
            // adapter answers but the car is asleep: stay on the adapter and try again, like the Android app
            var dead = 0
            while !ok && !Task.isCancelled {
                self.status = "Adapter connected · waiting for the ignition"
                self.remember(self.kind)
                if await l.batteryVolts() == nil { dead += 1 } else { dead = 0 }
                if dead >= 4 { self.lost(); return }
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                if Task.isCancelled { return }
                ok = await l.initialise()
            }
            if Task.isCancelled { return }
            self.remember(self.kind)
            self.auto = false
            let sup = await l.allSupported()
            var vin = ""
            if !Prefs.skipVin { vin = await l.vin() }
            if Task.isCancelled { return }
            self.supported = sup; self.vin = vin
            self.vinMismatch = Garage.vinCheck(vin)   // "lock to this car": nil when it is the same car
            self.state = .connected; self.status = "Connected · \(self.adapterName)"
            UIApplication.shared.isIdleTimerDisabled = Prefs.keepScreenOn
            if Prefs.autoDtc { await self.scanCodes() }
            await self.pollLoop(l)
        }
    }

    private func pollLoop(_ l: ELMLink) async {
        let fast: [UInt8] = [0x0D, 0x0C]
        let first: [UInt8] = [0x05, 0x04, 0x11, 0x2F, 0x42, 0x10, 0x0F, 0x0B, 0x06, 0x07]
        var slow: [UInt8] = first.filter { supported.contains($0) }
        for p in supported.sorted() where !Pids.isBitmap(p) && !fast.contains(p) && !slow.contains(p) && Pids.byId[p] != nil { slow.append(p) }
        if !slow.contains(0x01) { slow.insert(0x01, at: 0) }
        SpecEngine.reset()
        var roundStart = Date()
        var i = 0
        var fails = 0
        var round = 0
        while !Task.isCancelled && state == .connected {
            var batch = fast.filter { supported.contains($0) }
            if perfMode { batch = [0x0D] } else {
                for _ in 0..<min(1, slow.count) { batch.append(slow[i % slow.count]); i += 1 }
                // coolant and fuel level change slowly but are watched on every dashboard: read them every few rounds
                if round % 4 == 0, supported.contains(0x05), !batch.contains(0x05) { batch.append(0x05) }
                if round % 12 == 6, supported.contains(0x2F), !batch.contains(0x2F) { batch.append(0x2F) }
            }
            for p in batch {
                if Task.isCancelled || busy { break }
                if let b = await l.pid(p), let v = Pids.decode(p, b) {
                    if values[p] != v { values[p] = v }   // an unchanged reading does not redraw the pages
                    if p == 0x2F { UserDefaults.standard.set(v, forKey: "lastFuelPct") }
                    if Self.keepIds.contains(p) { dirty = true }
                    fails = 0
                    if let t = Pids.text(p, b) { texts[p] = t }
                    if !perfMode { SpecEngine.feed(Int(p), v, self) }
                } else if fast.contains(p) { fails += 1 }
            }
            round += 1
            let nowR = Date()
            cycleMs = Int(nowR.timeIntervalSince(roundStart) * 1000)
            roundStart = nowR
            if let r = values[0x0C], r > 400, (values[0x0D] ?? 0) < 1 {
                idleRpm.append(r); if idleRpm.count > 120 { idleRpm.removeFirst(idleRpm.count - 120) }
            }
            if perfMode { continue }
            if !supported.contains(0x42) && round % 8 == 0, !busy, let v = await l.batteryVolts() { values[0x42] = v; SpecEngine.feed(SpecEngine.BATT, v, self) }
            if round % 25 == 1, !busy, let b = await l.pid(0x01), b.count >= 4 { monitorRaw = b; milOn = b[0] & 0x80 != 0 }
            if let bv = values[0x42], (values[0x0C] ?? 0) > 450 {
                battHist.append(bv); if battHist.count > 600 { battHist.removeFirst(battHist.count - 600) }
                altSamples.append((bv, values[0x0C] ?? 0, values[0x04] ?? 0)); if altSamples.count > 900 { altSamples.removeFirst(altSamples.count - 900) }
                battSaveN += 1; if battSaveN >= 25 { battSaveN = 0; saveBattData() }
            }
            // engine off: watch the adapter voltage closely so the start (crank) dip can be recorded
            let rpmNow = values[0x0C] ?? 0
            if rpmNow < 100, !busy, let v = await l.batteryVolts() {
                restV.append(v); if restV.count > 40 { restV.removeFirst(restV.count - 40) }
            } else if lastRpm < 100, rpmNow > 350, restV.count >= 3 {
                let sorted = restV.sorted()
                let rest = sorted[sorted.count * 3 / 4]
                let minV = sorted.first ?? rest
                if rest - minV > 0.3 { BatteryAi.recordCrank(min: minV, rest: rest) }
                restV = []
            }
            lastRpm = rpmNow
            // parked (engine off) and the app not on screen: poll slowly so the adapter and the phone sleep (like the Android power mode)
            if rpmNow < 100 { if parkedSince == nil { parkedSince = Date() } } else { parkedSince = nil }
            if Prefs.powerMode > 0, !appActive, let ps = parkedSince, Date().timeIntervalSince(ps) > (Prefs.powerMode == 2 ? 20 : 120) {
                status = "Ignition off – low-power parked monitor"
                try? await Task.sleep(nanoseconds: (Prefs.powerMode == 2 ? 15 : 8) * 1_000_000_000)
            }
            AlertCenter.shared.check(self)
            if dirty, Date().timeIntervalSince(savedAt) > 10 { saveValues() }
            if busy { try? await Task.sleep(nanoseconds: 150_000_000) }
            if Prefs.pollDelayMs > 0 && !perfMode { try? await Task.sleep(nanoseconds: UInt64(Prefs.pollDelayMs * 1_000_000)) }
            if fails >= 12 {
                // the car stopped answering (ignition off): keep the adapter like the Android app, clear the engine
                // readings so the trip ends, and check every 5 s until the engine runs again
                values.removeValue(forKey: 0x0C); values.removeValue(forKey: 0x0D)
                status = "Connected · ignition off"
                var dead = 0
                while !Task.isCancelled && state == .connected {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    if busy { continue }
                    if let b = await l.pid(0x0C), let v = Pids.decode(0x0C, b) {
                        values[0x0C] = v; fails = 0
                        status = "Connected · \(adapterName)"
                        break
                    }
                    if let v = await l.batteryVolts() { values[0x42] = v; dead = 0 } else { dead += 1 }
                    if dead >= 6 { lost(); return }
                }
                continue
            }
        }
    }

    // MARK: diagnostics (pause polling while the scan runs)

    func scanCodes() async {
        guard let l = link, !busy else { return }
        busy = true
        defer { busy = false }
        try? await Task.sleep(nanoseconds: 600_000_000)
        dtcs = await l.dtcs(mode: "03")
        pending = await l.dtcs(mode: "07")
        permanent = await l.dtcs(mode: "0A")
        if let m = await l.milStatus() { milOn = m.0 }
        lastScan = Date()
        Store.shared.logCodes(dtcs + pending + permanent)
    }

    func clearCodes() async -> Bool {
        guard let l = link, !busy else { return false }
        busy = true
        defer { busy = false }
        try? await Task.sleep(nanoseconds: 600_000_000)
        let ok = await l.clearCodes()
        if ok { dtcs = []; pending = []; milOn = false }
        return ok
    }

    // MARK: AI diagnosis suite

    func runSuite(_ ids: [String], store: Store) async {
        guard let l = link, !busy, connected else { return }
        busy = true
        defer { busy = false; suiteProgress = "" }
        try? await Task.sleep(nanoseconds: 700_000_000)
        for id in ids {
            suiteProgress = "Running: " + (DiagSuite.tests.first { $0.id == id }?.name ?? id) + "…"
            let r = await DiagSuite.run(id, l, self, store)
            if let i = suite.firstIndex(where: { $0.id == id }) { suite[i] = r } else { suite.append(r) }
        }
        suite.sort { a, b in (DiagSuite.tests.firstIndex { $0.id == a.id } ?? 0) < (DiagSuite.tests.firstIndex { $0.id == b.id } ?? 0) }
        suiteTime = Date()
    }

    /// Deep scan: UDS 19 02 FF to the engine, gearbox and other modules at 7E0–7E7.
    func deepScan() async {
        guard let link, connected, !busy else { return }
        busy = true; uds = []
        try? await Task.sleep(nanoseconds: 700_000_000)
        let targets = [("7E0", "Engine ECU"), ("7E1", "Transmission (TCU)"), ("7E2", "Module 7E2"), ("7E3", "Module 7E3"),
                       ("7E4", "Module 7E4"), ("7E5", "Module 7E5"), ("7E6", "Module 7E6"), ("7E7", "Module 7E7")]
        for (h, name) in targets {
            suiteProgress = "Scanning \(name)…"
            let (codes, st) = await link.udsDtcs(header: h)
            uds.append(UdsModule(module: name, header: h, status: st == "ok" ? "\(codes.count) code(s)" : st, codes: codes))
            if !codes.isEmpty { Store.shared.logCodes(codes.map { $0.code }) }
        }
        suiteProgress = ""; busy = false
    }

    func clearModules() async -> String {
        guard let link, connected, !busy else { return "Not connected" }
        busy = true; defer { busy = false }
        try? await Task.sleep(nanoseconds: 700_000_000)
        let x = await link.clearCodes(), y = await link.udsClear(header: "7E0"), z = await link.udsClear(header: "7E1")
        return "OBD clear: \(x ? "ok" : "no reply") · Engine: \(y ? "ok" : "no reply") · Gearbox: \(z ? "ok" : "no reply")"
    }

    /// Terminal: send any AT / OBD command and return the raw answer.
    func raw(_ cmd: String) async -> String {
        guard let link, connected else { return "Not connected" }
        while busy { try? await Task.sleep(nanoseconds: 200_000_000) }
        busy = true; defer { busy = false }
        try? await Task.sleep(nanoseconds: 400_000_000)
        let r = await link.send(cmd, timeout: 5)
        return r.replacingOccurrences(of: ">", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func readFreezeFrame() async {
        guard let l = link, !busy else { return }
        busy = true
        defer { busy = false }
        try? await Task.sleep(nanoseconds: 600_000_000)
        var out: [String] = []
        for p in [UInt8(0x0C), 0x0D, 0x05, 0x04, 0x11, 0x06, 0x07, 0x0B, 0x0F] {
            let r = await l.send(String(format: "02%02X00", p), timeout: 2)
            let key = String(format: "42%02X00", p)
            for line in r.replacingOccurrences(of: " ", with: "").uppercased().components(separatedBy: CharacterSet(charactersIn: "\r\n>")) where line.hasPrefix(key) {
                let b = ELMLink.bytes(String(line.dropFirst(6)))
                if let v = Pids.decode(p, b), let info = Pids.byId[p] { out.append(String(format: "%@: %.\(info.decimals)f %@", info.name, v, info.unit)) }
            }
        }
        freeze = out.isEmpty ? ["No freeze-frame data stored (it exists only after a fault code was set)."] : out
    }
}


struct UdsModule: Identifiable {
    var id: String { header }
    let module: String
    let header: String
    let status: String
    let codes: [ELMLink.UdsCode]
}
