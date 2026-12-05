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
    var battHist: [Double] = []
    /// (volts, rpm, load %) while the engine runs, for the charging-circuit analysis.
    var altSamples: [(Double, Double, Double)] = []
    private var restV: [Double] = []
    private var lastRpm = 0.0
    /// Performance timing: poll only vehicle speed, as fast as the adapter allows.
    var perfMode = false

    let ble = BLEManager()
    private var bleSink: AnyCancellable?

    init() {
        // the connect screen watches this object: pass on every change of the Bluetooth scanner (state, adapters found)
        bleSink = ble.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }
    var link: ELMLink?
    private var transport: Transport?
    private var pollTask: Task<Void, Never>?

    var connected: Bool { state == .connected }
    var engineOn: Bool { connected && (values[0x0C] ?? 0) > 300 }
    var speed: Double? { values[0x0D] }
    var batteryV: Double? { values[0x42] }
    var fuelLevel: Double? { values[0x2F] }

    /// Distance left in the tank from the fuel level and the average economy.
    func rangeKm(store: Store) -> Double? {
        guard let f = fuelLevel, let e = store.avgEconomy() else { return nil }
        return f / 100 * store.vehicle.tankL * e
    }

    /// Classic Bluetooth (MFi adapters only, through External Accessory).
    func connectClassic(_ acc: ExternalAccessoryRef) {
        guard state == .disconnected else { return }
        state = .connecting; status = "Connecting to \(acc.name)…"; adapterName = acc.name
        let t = ClassicBTTransport()
        if t.open(acc.acc) { begin(t) } else { fail("\(acc.name) did not open an OBD session. Only MFi (Made for iPhone) classic-Bluetooth adapters can be used.") }
    }

    func connectWiFi(host: String, port: Int) {
        guard state == .disconnected else { return }
        state = .connecting; status = "Connecting to \(host)…"; adapterName = "WiFi adapter"
        let t = WiFiTransport()
        t.open(host: host, port: port) { [weak self] ok in
            Task { @MainActor in
                guard let self = self else { return }
                if ok { self.begin(t) } else { self.fail("Could not reach \(host):\(port). Join the adapter's WiFi network first.") }
            }
        }
    }

    func connectBLE(id: UUID, name: String) {
        guard state == .disconnected else { return }
        state = .connecting; status = "Connecting to \(name)…"; adapterName = name
        ble.connect(id: id) { [weak self] ok in
            Task { @MainActor in
                guard let self = self else { return }
                if ok { self.begin(self.ble) } else { self.fail("Bluetooth connect failed – is the adapter plugged in and the ignition on?") }
            }
        }
    }

    func disconnect() {
        pollTask?.cancel(); pollTask = nil
        transport?.close(); transport = nil; link = nil
        state = .disconnected; status = "Not connected"; values = [:]; texts = [:]; UIApplication.shared.isIdleTimerDisabled = false
    }

    private func fail(_ msg: String) {
        pollTask?.cancel(); pollTask = nil
        transport?.close(); transport = nil; link = nil
        state = .disconnected; status = msg; values = [:]; texts = [:]
    }

    private func lost() {
        if state == .disconnected { return }
        fail("Connection lost")
    }

    private func begin(_ t: Transport) {
        transport = t
        let l = ELMLink(t)
        link = l
        t.onClosed = { [weak self] in Task { @MainActor in self?.lost() } }
        status = "Initialising adapter…"
        pollTask = Task { [weak self] in
            guard let self = self else { return }
            let ok = await l.initialise()
            if Task.isCancelled { return }
            if !ok { self.fail("The adapter answered but the car did not – switch the ignition on and retry."); return }
            let sup = await l.allSupported()
            let vin = await l.vin()
            if Task.isCancelled { return }
            self.supported = sup; self.vin = vin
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
            if perfMode { batch = [0x0D] } else { for _ in 0..<min(3, slow.count) { batch.append(slow[i % slow.count]); i += 1 } }
            for p in batch {
                if Task.isCancelled || busy { break }
                if let b = await l.pid(p), let v = Pids.decode(p, b) {
                    values[p] = v; fails = 0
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
            AlertCenter.shared.check(self)
            if busy { try? await Task.sleep(nanoseconds: 300_000_000) }
            if Prefs.pollDelayMs > 0 && !perfMode { try? await Task.sleep(nanoseconds: UInt64(Prefs.pollDelayMs * 1_000_000)) }
            if fails >= 12 { lost(); return }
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
