// ═══════════════════════════════════════════════════════════
// FILE: LiveSpec.swift
// WHAT: Live data analysis: typical ranges per reading, idle/driving/warm context, learned
//        baselines, out-of-spec log, suggestions.
// DEBUG: SpecEngine.specFor gives the range for a PID (diesel-aware); status() turns a value
//        into OK/watch/out. Pseudo PIDs: BATT = -1, SOOT = -2 (diesel soot estimate).
// ═══════════════════════════════════════════════════════════

import Foundation

/// Live data analysis (port of the Android LiveSpec): typical range per reading, context-aware status (idle / driving /
/// warming up), your-car baseline learning, per-drive min/avg/max, an out-of-spec log and rule-based suggestions.
/// The ranges are typical values for a healthy car, not factory data of one model.

/// What the car is doing right now; decides which range applies.
struct SpecCtx {
    let v: [Int: Double]
    let veh: Vehicle
    let battV: Double?
    var rpm: Double { v[0x0C] ?? 0 }
    var spd: Double { v[0x0D] ?? 0 }
    var cool: Double? { v[0x05] }
    var runS: Double { v[0x1F] ?? 0 }
    var diesel: Bool { veh.diesel }
    var running: Bool { rpm > 400 }
    var idle: Bool { running && spd < 2 && rpm < 1300 }
    var warm: Bool { (cool ?? 0) >= 80 }
    var closedLoop: Bool { Int(v[0x03] ?? 0) == 2 }
}

/// [lo, hi] normal, [wLo, wHi] watch, outside that out of spec; bar* is the drawn range.
struct LSpec { let lo: Double; let hi: Double; let wLo: Double; let wHi: Double; let barMin: Double; let barMax: Double; var note = "" }

/// level 0 ok, 1 watch, 2 out of spec; dir -1 low, +1 high.
struct LStatus { let level: Int; let dir: Int; let label: String; let spec: LSpec? }
struct LInfo { let what: String; let low: String; let high: String; let check: String }
struct LSug: Identifiable { let id = UUID(); let sev: Int; let title: String; let why: String; let fix: String; let pids: [Int] }
struct LEv: Identifiable { let id = UUID(); let t: Date; let pid: Int; let name: String; let level: Int; let text: String }
struct LBase: Codable { var n = 0; var mean = 0.0; var m2 = 0.0; var sd: Double { n > 1 ? (m2 / Double(n - 1)).squareRoot() : 0 } }

@MainActor
enum SpecEngine {
    nonisolated static let BATT = -1
    nonisolated static let SOOT = -2
    static let BASE_READY = 150
    static let rpmLimitPetrol = 6000.0, rpmLimitDiesel = 4500.0

    private static var stats: [Int: [Double]] = [:]   // n, min, max, sum
    private static var ema: [Int: Double] = [:]
    private static var lastLevel: [Int: Int] = [:]
    private static var streak: [Int: Int] = [:]
    private static var lastBaseAt: [String: Date] = [:]
    static private(set) var events: [LEv] = []
    private static var bases: [String: LBase] = loadBases()
    private static var savedAt = Date.distantPast

    static private(set) var recording = false
    private static var recRows: [String] = []
    private static var recLast = Date.distantPast
    private static var recStart = Date()
    private static var recPids: [Int] = []

    static var chargeMinV: Double { UserDefaults.standard.object(forKey: "chargeMinV") as? Double ?? 13.2 }
    static var chargeMaxV: Double { UserDefaults.standard.object(forKey: "chargeMaxV") as? Double ?? 14.8 }

    static func ctx(_ obd: OBDManager) -> SpecCtx {
        var v: [Int: Double] = [:]
        for (k, x) in obd.values { v[Int(k)] = x }
        return SpecCtx(v: v, veh: Store.shared.vehicle, battV: obd.batteryV)
    }

    static func reset() { stats = [:]; ema = [:]; lastLevel = [:]; streak = [:]; events = [] }

    // MARK: ranges

    static func specFor(_ pid: Int, _ c: SpecCtx) -> LSpec? {
        let veh = c.veh
        let d = max(veh.dispL, 0.6)
        let rl = veh.diesel ? rpmLimitDiesel : rpmLimitPetrol
        let sl = Double(veh.speedAlert)
        switch pid {
        case 0x05: return LSpec(lo: 80, hi: min(102, veh.coolantMax - 3), wLo: 65, wHi: veh.coolantMax, barMin: 40, barMax: 125, note: "warm engine")
        case 0x5C: return LSpec(lo: 70, hi: 115, wLo: 40, wHi: 130, barMin: 20, barMax: 150, note: "warm engine")
        case 0x0F: return LSpec(lo: -10, hi: 55, wLo: -30, wHi: 70, barMin: -20, barMax: 90)
        case 0x0C:
            if !c.running { return nil }
            if c.idle && c.warm { return c.diesel ? LSpec(lo: 700, hi: 950, wLo: 550, wHi: 1100, barMin: 0, barMax: 1500, note: "warm idle") : LSpec(lo: 650, hi: 950, wLo: 550, wHi: 1100, barMin: 0, barMax: 1500, note: "warm idle") }
            if c.idle { return LSpec(lo: 700, hi: 1500, wLo: 500, wHi: 1800, barMin: 0, barMax: 2000, note: "cold idle") }
            return LSpec(lo: 0, hi: rl * 0.9, wLo: 0, wHi: rl, barMin: 0, barMax: rl * 1.1, note: "driving")
        case 0x0D: return LSpec(lo: 0, hi: sl, wLo: 0, wHi: sl * 1.1, barMin: 0, barMax: max(160, sl * 1.3), note: "your speed limit")
        case 0x04:
            if !c.running { return nil }
            return c.idle ? LSpec(lo: 12, hi: 40, wLo: 5, wHi: 55, barMin: 0, barMax: 100, note: "idle") : LSpec(lo: 5, hi: 85, wLo: 0, wHi: 95, barMin: 0, barMax: 100, note: "driving")
        case 0x11:
            if !c.running { return nil }
            return c.idle ? LSpec(lo: 0, hi: 22, wLo: -1, wHi: 32, barMin: 0, barMax: 100, note: "idle") : LSpec(lo: 0, hi: 85, wLo: -1, wHi: 98, barMin: 0, barMax: 100, note: "driving")
        case 0x06, 0x08: return (c.diesel || !c.closedLoop) ? nil : LSpec(lo: -10, hi: 10, wLo: -20, wHi: 20, barMin: -30, barMax: 30, note: "closed loop")
        case 0x07, 0x09: return (c.diesel || !c.running) ? nil : LSpec(lo: -10, hi: 10, wLo: -20, wHi: 20, barMin: -30, barMax: 30)
        case 0x0B:
            if !c.running { return LSpec(lo: 85, hi: 105, wLo: 60, wHi: 110, barMin: 0, barMax: 120, note: "engine off") }
            if c.diesel { return c.idle ? LSpec(lo: 90, hi: 115, wLo: 75, wHi: 130, barMin: 0, barMax: 300, note: "idle") : nil }
            if c.idle && c.warm { return LSpec(lo: 25, hi: 48, wLo: 18, wHi: 58, barMin: 0, barMax: 120, note: "warm idle") }
            if c.idle { return nil }
            return LSpec(lo: 15, hi: 230, wLo: 10, wHi: 280, barMin: 0, barMax: 300, note: "driving")
        case 0x10:
            return (c.idle && c.warm && !c.diesel) ? LSpec(lo: 1.3 * d, hi: 4.5 * d, wLo: 0.8 * d, wHi: 6.5 * d, barMin: 0, barMax: 10 * d, note: String(format: "warm idle, %.1f L", d)) : nil
        case 0x0E:
            if !c.running { return nil }
            return c.idle ? LSpec(lo: 5, hi: 22, wLo: 0, wHi: 30, barMin: -10, barMax: 60, note: "idle") : LSpec(lo: -5, hi: 45, wLo: -10, wHi: 55, barMin: -10, barMax: 60, note: "driving")
        case 0x42, BATT: return voltSpec(c)
        case SOOT: return c.diesel ? LSpec(lo: 0, hi: 70, wLo: 0, wHi: 90, barMin: 0, barMax: 100, note: "estimate; a regeneration is due near 100") : nil
        case 0x7A: return nil
        case 0x2F, 0x5B: return LSpec(lo: 25, hi: 100, wLo: veh.lowFuelPct, wHi: 100, barMin: 0, barMax: 100)
        case 0x33: return LSpec(lo: 85, hi: 105, wLo: 70, wHi: 110, barMin: 60, barMax: 110, note: "altitude dependent")
        case 0x3C, 0x3D, 0x3E: return c.warm ? LSpec(lo: 250, hi: 850, wLo: 150, wHi: 950, barMin: 0, barMax: 1000, note: "warm engine") : nil
        case 0x15: return (c.warm && c.closedLoop && !c.diesel) ? LSpec(lo: 0.40, hi: 0.80, wLo: 0.20, wHi: 0.90, barMin: 0, barMax: 1, note: "after catalyst") : nil
        case 0x24, 0x34: return (c.warm && c.closedLoop && !c.diesel) ? LSpec(lo: 0.97, hi: 1.03, wLo: 0.90, wHi: 1.10, barMin: 0.7, barMax: 1.3, note: "closed loop") : nil
        case 0x2D: return LSpec(lo: -10, hi: 10, wLo: -20, wHi: 20, barMin: -30, barMax: 30)
        case 0x21, 0x4D: return LSpec(lo: 0, hi: 0, wLo: 0, wHi: 100, barMin: 0, barMax: 100, note: "MIL off")
        default: return nil
        }
    }

    private static func voltSpec(_ c: SpecCtx) -> LSpec {
        c.running ? LSpec(lo: chargeMinV, hi: chargeMaxV, wLo: 12.6, wHi: chargeMaxV + 0.5, barMin: 10, barMax: 16, note: "engine running")
            : LSpec(lo: 12.4, hi: 13.3, wLo: 11.9, wHi: 14.8, barMin: 10, barMax: 16, note: "engine off")
    }

    static func status(_ pid: Int, _ value: Double, _ c: SpecCtx) -> LStatus? {
        if pid == 0x01 { return value >= 128 ? LStatus(level: 2, dir: 1, label: "MIL ON", spec: nil) : LStatus(level: 0, dir: 0, label: "OK", spec: nil) }
        if pid == 0x03 {
            let code = Int(value)
            if code == 8 || code == 16 { return LStatus(level: 2, dir: 0, label: "Fuel system fault", spec: nil) }
            if code == 1 { return c.warm ? LStatus(level: 1, dir: 0, label: "Still open loop", spec: nil) : LStatus(level: 0, dir: 0, label: "Warming up", spec: nil) }
            return LStatus(level: 0, dir: 0, label: "OK", spec: nil)
        }
        guard let s = specFor(pid, c) else { return nil }
        let warming = !c.warm && (pid == 0x05 || pid == 0x5C || (0x3C...0x3E).contains(pid))
        var st: LStatus
        if value >= s.lo && value <= s.hi { st = LStatus(level: 0, dir: 0, label: "OK", spec: s) }
        else if value < s.lo {
            if warming { st = LStatus(level: 0, dir: -1, label: "Warming up", spec: s) }
            else if value < s.wLo { st = LStatus(level: 2, dir: -1, label: "Out of spec ↓", spec: s) }
            else { st = LStatus(level: 1, dir: -1, label: "Low", spec: s) }
        } else {
            st = value > s.wHi ? LStatus(level: 2, dir: 1, label: "Out of spec ↑", spec: s) : LStatus(level: 1, dir: 1, label: "High", spec: s)
        }
        if st.level == 0 && st.label == "OK", let dr = drift(pid, c) { return LStatus(level: 1, dir: dr.1, label: "Off your norm", spec: s) }
        return st
    }

    // MARK: baseline

    private static let baseMinDelta: [String: Double] = ["idle_rpm": 60, "cool": 6, "chg_v": 0.35, "ltft": 4, "idle_load": 6, "idle_map": 5, "idle_maf": 0.8, "idle_adv": 4, "idle_thr": 4]

    private static func baseKey(_ pid: Int, _ c: SpecCtx) -> String? {
        switch pid {
        case 0x0C: return c.idle && c.warm ? "idle_rpm" : nil
        case 0x05: return c.running && c.warm && c.runS > 900 ? "cool" : nil
        case 0x42: return c.rpm > 600 ? "chg_v" : nil
        case 0x07: return c.running && c.warm && c.closedLoop && !c.diesel ? "ltft" : nil
        case 0x04: return c.idle && c.warm ? "idle_load" : nil
        case 0x0B: return c.idle && c.warm && !c.diesel ? "idle_map" : nil
        case 0x10: return c.idle && c.warm && !c.diesel ? "idle_maf" : nil
        case 0x0E: return c.idle && c.warm ? "idle_adv" : nil
        case 0x11: return c.idle && c.warm ? "idle_thr" : nil
        default: return nil
        }
    }

    static let baseNames: [String: String] = ["idle_rpm": "Warm idle RPM", "cool": "Operating coolant temp", "chg_v": "Charging voltage", "ltft": "Long-term fuel trim",
        "idle_load": "Idle load", "idle_map": "Idle MAP", "idle_maf": "Idle air flow", "idle_adv": "Idle timing", "idle_thr": "Idle throttle"]

    private static func loadBases() -> [String: LBase] { Store.load("liveBaseline") ?? [:] }
    private static func saveBases() { Store.save("liveBaseline", bases) }
    static func resetBaseline() { bases = [:]; saveBases() }

    private static func learn(_ pid: Int, _ v: Double, _ c: SpecCtx, _ now: Date) {
        guard let k = baseKey(pid, c) else { return }
        if now.timeIntervalSince(lastBaseAt[k] ?? .distantPast) < 2 { return }
        lastBaseAt[k] = now
        var b = bases[k] ?? LBase()
        if b.n >= BASE_READY && abs(v - b.mean) > max(3 * b.sd, baseMinDelta[k] ?? 0) { return }
        if b.n < 5000 {
            b.n += 1
            let dl = v - b.mean
            b.mean += dl / Double(b.n)
            b.m2 += dl * (v - b.mean)
        } else { b.mean += (v - b.mean) / 5000 }
        bases[k] = b
        if now.timeIntervalSince(savedAt) > 90 { savedAt = now; saveBases() }
    }

    static func baseline(_ pid: Int, _ c: SpecCtx) -> LBase? {
        guard let k = baseKey(pid, c), let b = bases[k], b.n >= BASE_READY else { return nil }
        return b
    }

    static func baselineProgress() -> Int {
        if bases.isEmpty { return 0 }
        let sum = bases.values.reduce(0) { $0 + min($1.n, BASE_READY) }
        return max(0, min(100, sum * 100 / (BASE_READY * bases.count)))
    }
    static func baselineCount() -> Int { bases.values.filter { $0.n >= BASE_READY }.count }
    static func learnable(_ pid: Int) -> Bool { [0x0C, 0x05, 0x42, 0x07, 0x04, 0x0B, 0x10, 0x0E, 0x11].contains(pid) }

    static func unitOf(_ pid: Int) -> String { pid == SOOT ? "%" : pid == BATT ? "V" : (Pids.byId[UInt8(truncatingIfNeeded: pid)]?.unit ?? "") }

    /// Value converted to the display unit (miles / °F) and its label.
    static func conv(_ unit: String, _ v: Double) -> (Double, String) {
        switch unit {
        case "km/h": return (Units.speed(v), Units.speedLabel)
        case "°C": return (Units.temp(v), Units.tempLabel)
        case "km": return (Units.dist(v), Units.distLabel)
        default: return (v, unit)
        }
    }

    static func rangeText(_ pid: Int, _ s: LSpec) -> String {
        let u = unitOf(pid)
        let (a, lb) = conv(u, s.lo)
        let b = conv(u, s.hi).0
        let span = abs(b - a)
        let dec = span == 0 ? 0 : (span < 3 ? 2 : (span < 40 ? 1 : 0))
        let core: String = s.lo == s.hi ? String(format: "%.\(dec)f %@", a, lb) : String(format: "%.\(dec)f–%.\(dec)f %@", a, b, lb)
        return core.trimmingCharacters(in: .whitespaces) + (s.note.isEmpty ? "" : " (" + s.note + ")")
    }

    /// Smoothed value far from your car's usual: (usual, direction).
    static func drift(_ pid: Int, _ c: SpecCtx) -> (LBase, Int)? {
        guard let k = baseKey(pid, c), let b = baseline(pid, c), let cur = ema[pid] else { return nil }
        let lim = max(3 * b.sd, baseMinDelta[k] ?? 0)
        return abs(cur - b.mean) > lim ? (b, cur > b.mean ? 1 : -1) : nil
    }

    // MARK: feed from the polling loop

    static func feed(_ pid: Int, _ v: Double, _ obd: OBDManager) {
        let now = Date()
        var s = stats[pid] ?? [0, v, v, 0]
        s[0] += 1
        if v < s[1] { s[1] = v }
        if v > s[2] { s[2] = v }
        s[3] += v
        stats[pid] = s
        ema[pid] = ema[pid].map { $0 + (v - $0) * 0.08 } ?? v
        let c = ctx(obd)
        learn(pid, v, c, now)
        if let st = status(pid, v, c) {
            if st.level == 2 {
                let k = (streak[pid] ?? 0) + 1
                streak[pid] = k
                if k == 4 && (lastLevel[pid] ?? 0) != 2 { log(pid, v, st); lastLevel[pid] = 2 }
            } else { streak[pid] = 0; lastLevel[pid] = st.level }
        }
        if recording && now.timeIntervalSince(recLast) >= 1 { record(now, c) }
    }

    static func fmt(_ pid: Int, _ v: Double) -> String {
        let d = pid == SOOT ? 0 : pid == BATT ? 2 : (Pids.byId[UInt8(truncatingIfNeeded: pid)]?.decimals ?? 1)
        let (cv, lb) = conv(unitOf(pid), v)
        return String(format: "%.\(d)f %@", cv, lb).trimmingCharacters(in: .whitespaces)
    }

    static func nameOf(_ pid: Int) -> String { pid == SOOT ? "Soot load (estimate)" : pid == BATT ? "Battery voltage" : Pids.nameOf(UInt8(truncatingIfNeeded: pid)) }

    private static func log(_ pid: Int, _ v: Double, _ st: LStatus) {
        events.append(LEv(t: Date(), pid: pid, name: nameOf(pid), level: 2, text: fmt(pid, v) + " · " + st.label))
        if events.count > 200 { events.removeFirst() }
    }

    static func statOf(_ pid: Int) -> (Double, Double, Double)? {
        guard let s = stats[pid], s[0] >= 1 else { return nil }
        return (s[1], s[3] / s[0], s[2])
    }

    static func smooth(_ pid: Int) -> Double? { ema[pid] }

    // MARK: session recording

    static func startRecording(_ obd: OBDManager) {
        recRows = []
        recPids = obd.supported.filter { !Pids.isBitmap($0) && Pids.byId[$0] != nil }.sorted().map { Int($0) }
        recStart = Date(); recLast = .distantPast; recording = true
    }

    static func recordingSeconds() -> Int { recording ? Int(Date().timeIntervalSince(recStart)) : 0 }

    private static func record(_ now: Date, _ c: SpecCtx) {
        recLast = now
        if recRows.count > 20000 { return }
        var row = String(format: "%.1f", now.timeIntervalSince(recStart))
        var flagged: [String] = []
        for p in recPids {
            let v = c.v[p]
            row += "," + (v.map { String(format: "%.3f", $0) } ?? "")
            if let v = v, let st = status(p, v, c), st.level >= 1 { flagged.append(nameOf(p) + ":" + st.label) }
        }
        row += ",\"" + flagged.joined(separator: "; ") + "\""
        recRows.append(row)
    }

    static func stopRecording() -> String? {
        recording = false
        if recRows.isEmpty { return nil }
        let head = "seconds," + recPids.map { "\"" + nameOf($0) + "\"" }.joined(separator: ",") + ",flags"
        let csv = head + "\n" + recRows.joined(separator: "\n") + "\n\n# Flags = readings outside the typical range at that moment\n# Dr. Vittu OBDII Pro – software developed by Dilip Kumar TD\n"
        recRows = []
        return csv
    }

    // MARK: explanations

    private static let info: [Int: LInfo] = [
        0x05: LInfo(what: "Engine coolant temperature measured at the thermostat housing. The ECU uses it for fuelling, fan control and warm-up.",
                    low: "Thermostat stuck open or a faulty sensor: slow warm-up, poor economy, weak cabin heat.",
                    high: "Overheating: low coolant, failed fan, blocked radiator, weak water pump or thermostat stuck closed.",
                    check: "Check coolant level and fan operation; stop driving if it keeps climbing."),
        0x5C: LInfo(what: "Engine oil temperature, usually calculated or read from a sensor in the oil circuit.",
                    low: "Engine not fully warm, short trips.", high: "Heavy load or low oil level, cooling problem.", check: "Check the oil level and avoid hard driving until it is back in range."),
        0x0F: LInfo(what: "Temperature of the air going into the engine.", low: "Very cold air, or a sensor reading low.", high: "Heat soak in traffic, or hot air being drawn in: less power and economy.",
                    check: "Check the intake ducting and air box; it falls again once you are moving."),
        0x0C: LInfo(what: "Engine speed. Idle should be steady once the engine is warm.",
                    low: "Rough or low idle: dirty throttle body, weak spark, vacuum leak or low fuel pressure.",
                    high: "High idle: vacuum leak, throttle body problem, or the ECU holding revs for a cold start or cat heat-up.",
                    check: "Clean the throttle body, check for intake air leaks and the spark plugs."),
        0x0D: LInfo(what: "Vehicle speed from the ECU.", low: "", high: "Above the speed limit you set for this car.", check: "Slow down."),
        0x04: LInfo(what: "Calculated engine load: how much of the maximum air the engine is using.",
                    low: "Very low load at idle can mean a sensor fault.", high: "High load at idle means the engine works hard for no reason: air leak, dragging accessory or clogged exhaust.",
                    check: "Compare with the MAP and MAF readings."),
        0x11: LInfo(what: "Throttle plate opening.", low: "", high: "High throttle at idle: dirty or sticking throttle body.", check: "Clean the throttle body and run a throttle relearn."),
        0x06: LInfo(what: "Short-term fuel trim: the quick correction the ECU adds or removes to keep the mixture at the ideal ratio.",
                    low: "Negative: the ECU is removing fuel because the mixture is rich.", high: "Positive: the ECU is adding fuel because the mixture is lean (extra air or too little fuel).",
                    check: "Large swings together with a high long-term trim point to an air leak or a fuel delivery problem."),
        0x07: LInfo(what: "Long-term fuel trim: the learned correction the ECU keeps over time.",
                    low: "Negative: running rich: leaking injector, stuck purge valve or a faulty oxygen sensor.",
                    high: "Positive: running lean: vacuum or intake leak, dirty MAF sensor or weak fuel pump.", check: "Check for air leaks first, then the MAF sensor and fuel pressure."),
        0x0B: LInfo(what: "Absolute pressure in the intake manifold. Low means high vacuum.",
                    low: "Lower than normal at idle: engine is sealed well, or a sensor reads low.", high: "High at idle: vacuum leak, late valve timing or a leaking gasket.",
                    check: "Spray-test or smoke-test the intake for leaks."),
        0x10: LInfo(what: "Mass of air entering the engine.", low: "Low for the engine size: dirty or failing MAF sensor, intake restriction.",
                    high: "High at idle: air leak after the sensor or throttle stuck open.", check: "Clean the MAF sensor with proper cleaner and check the air filter."),
        0x0E: LInfo(what: "Ignition timing relative to top dead centre.", low: "Retarded timing: knock control, heat, poor fuel or a sensor fault.", high: "Too much advance is rare at idle; check codes.",
                    check: "Use good fuel and look for knock-related codes."),
        0x42: LInfo(what: "Supply voltage seen by the engine computer.",
                    low: "Low while running: weak alternator, slipping belt or poor connection. With engine off: discharged battery.",
                    high: "High: faulty voltage regulator, or the charge limiter is set too high.", check: "Test the alternator output and the battery."),
        0x2F: LInfo(what: "Fuel tank level (or battery state of charge on EVs).", low: "Low: refuel soon.", high: "", check: "Refuel."),
        0x33: LInfo(what: "Atmospheric pressure at the sensor. Falls with altitude.", low: "Normal in the mountains.", high: "Unusually high is a sensor fault.", check: "Compare with the weather pressure at sea level."),
        0x3C: LInfo(what: "Catalytic converter temperature.", low: "Cold: engine not warm, or a misfire cooled the exhaust.", high: "Very hot: misfire or rich mixture burning in the catalyst.", check: "Check for misfire codes."),
        0x15: LInfo(what: "Oxygen sensor after the catalyst. A healthy converter keeps it steady.", low: "Very low and steady: lean exhaust or a dead sensor.", high: "Switching like the front sensor: the catalyst is worn.", check: "Test the catalyst efficiency."),
        0x24: LInfo(what: "Air-fuel ratio in lambda; 1.00 is the ideal ratio.", low: "Rich (below 1): too much fuel.", high: "Lean (above 1): too much air.", check: "Check trims and air leaks."),
        0x2D: LInfo(what: "Difference between the commanded and measured EGR flow.", low: "", high: "Large error: clogged or sticking EGR valve.", check: "Clean the EGR valve and passages."),
        0x21: LInfo(what: "Distance driven with the check-engine lamp on.", low: "", high: "Above zero: the lamp has been on.", check: "Read the fault codes in Diagnostics."),
        0x01: LInfo(what: "Check-engine lamp state and the number of stored codes.", low: "", high: "MIL ON: a fault is stored.", check: "Read the fault codes in Diagnostics."),
        0x03: LInfo(what: "Fuel system loop status. Closed loop uses the oxygen sensor to adjust fuel.", low: "", high: "Staying open loop when warm points to an oxygen sensor or coolant sensor fault.", check: "Check the sensors."),
    ]

    static func infoFor(_ pid: Int) -> LInfo? {
        if let i = info[pid] { return i }
        switch pid {
        case 0x08: return info[0x06]
        case 0x09: return info[0x07]
        case BATT: return info[0x42]
        case 0x5B: return info[0x2F]
        case 0x3D, 0x3E: return info[0x3C]
        case 0x34: return info[0x24]
        case 0x4D: return info[0x21]
        case 0x43: return info[0x04]
        default: return nil
        }
    }

    struct Finding { let pid: Int; let name: String; let st: LStatus; let value: Double }

    static func findings(_ c: SpecCtx) -> [Finding] {
        var out: [Finding] = []
        for (p, v) in c.v where p % 0x20 != 0 {
            if let s = status(p, v, c), s.level >= 1 { out.append(Finding(pid: p, name: nameOf(p), st: s, value: v)) }
        }
        if let b = c.battV, c.v[0x42] == nil, let s = status(BATT, b, c), s.level >= 1 { out.append(Finding(pid: BATT, name: nameOf(BATT), st: s, value: b)) }
        return out.sorted { $0.st.level > $1.st.level }
    }

    struct Health { let ok: Int; let watch: Int; let out: Int; var total: Int { ok + watch + out } }

    static func health(_ c: SpecCtx) -> Health {
        var ok = 0, w = 0, o = 0
        for (p, v) in c.v where p % 0x20 != 0 {
            guard let s = status(p, v, c), s.label != "Warming up" else { continue }
            if s.level == 0 { ok += 1 } else if s.level == 1 { w += 1 } else { o += 1 }
        }
        return Health(ok: ok, watch: w, out: o)
    }

    // MARK: suggestions

    static func suggestions(_ c: SpecCtx, _ obd: OBDManager) -> [LSug] {
        var out: [LSug] = []
        let v = c.v
        let st = v[0x06], lt = v[0x07], map = v[0x0B], maf = v[0x10]
        let rpm = c.rpm
        let ltLvl = lt.flatMap { status(0x07, $0, c) }?.level ?? 0
        var mapHigh = false
        if c.idle && c.warm && !c.diesel, let m = map, (status(0x0B, m, c)?.dir ?? 0) > 0 { mapHigh = true }
        if let lt = lt, lt > 10, ltLvl >= 1 {
            if mapHigh || (st ?? 0) > 5 {
                let extra = mapHigh ? "high idle manifold pressure" : String(format: "short-term trim %+.1f %%", st ?? 0)
                out.append(LSug(sev: lt > 20 ? 2 : 1, title: "Likely air leak after the MAF sensor", why: String(format: "Long-term trim %+.1f %% (the ECU adds fuel) together with ", lt) + extra + ".",
                                fix: "Smoke-test the intake and hoses; check the PCV hose and the intake gasket.", pids: [0x07, 0x0B]))
            } else {
                out.append(LSug(sev: lt > 20 ? 2 : 1, title: "Mixture is running lean", why: String(format: "Long-term trim %+.1f %%.", lt), fix: "Clean the MAF sensor, check the fuel pressure and the air filter.", pids: [0x07, 0x10]))
            }
        } else if let lt = lt, lt < -10, ltLvl >= 1 {
            out.append(LSug(sev: lt < -20 ? 2 : 1, title: "Mixture is running rich", why: String(format: "Long-term trim %+.1f %% (the ECU removes fuel).", lt),
                            fix: "Check the purge valve, injectors and the front oxygen sensor; a dirty air filter also does this.", pids: [0x07]))
        }
        if let cool = c.cool {
            if c.runS > 900 && cool < 70 && c.running {
                out.append(LSug(sev: 1, title: "Engine is not reaching operating temperature", why: "Coolant " + fmt(0x05, cool) + " after \(Int(c.runS / 60)) min running.",
                                fix: "Thermostat probably stuck open; replace it. Economy and heater suffer meanwhile.", pids: [0x05]))
            }
            if cool >= c.veh.coolantMax - 3 && c.running {
                out.append(LSug(sev: cool >= c.veh.coolantMax ? 2 : 1, title: "Engine running hot", why: "Coolant " + fmt(0x05, cool) + String(format: " with %.0f %% load.", v[0x04] ?? 0),
                                fix: "Check coolant level and that the cooling fan runs. Pull over if it keeps rising.", pids: [0x05]))
            }
        }
        if let bv = c.battV ?? v[0x42] {
            if c.running {
                if bv < chargeMinV - 0.4 {
                    out.append(LSug(sev: 2, title: "Charging voltage is low", why: String(format: "%.2f V while the engine runs; expected %.1f–%.1f V.", bv, chargeMinV, chargeMaxV),
                                    fix: "Test the alternator, belt and battery terminals. Do this soon so the battery does not drain.", pids: [0x42]))
                } else if bv > chargeMaxV + 0.3 {
                    out.append(LSug(sev: 2, title: "Charging voltage is too high", why: String(format: "%.2f V while running.", bv),
                                    fix: "Faulty regulator or wrong charge-limit setting; a high voltage can damage the battery and electronics.", pids: [0x42]))
                }
            } else if bv < 11.9 {
                out.append(LSug(sev: 2, title: "Battery is nearly flat", why: String(format: "%.2f V with the engine off.", bv), fix: "Charge the battery and then test it; it may not start the car again.", pids: [0x42]))
            } else if bv < 12.3 {
                out.append(LSug(sev: 1, title: "Battery is low", why: String(format: "%.2f V at rest.", bv), fix: "Take a longer drive or charge it; test it if this repeats.", pids: [0x42]))
            }
        }
        if c.idle && c.warm {
            if let ir = status(0x0C, rpm, c), ir.level >= 1 {
                if ir.dir > 0 {
                    out.append(LSug(sev: 1, title: "Idle speed is high", why: String(format: "%.0f rpm with a warm engine.", rpm),
                                    fix: mapHigh ? "High idle plus high manifold pressure: look for a vacuum leak." : "Clean the throttle body; a stuck idle valve or a vacuum leak also raises idle.", pids: [0x0C]))
                } else if ir.dir < 0 {
                    out.append(LSug(sev: 1, title: "Idle speed is low", why: String(format: "%.0f rpm with a warm engine.", rpm), fix: "Clean the throttle body and check the spark plugs and the MAF sensor.", pids: [0x0C]))
                }
            }
            if let sd = obd.idleRpmStdDev(), sd > 90 {
                out.append(LSug(sev: 1, title: "Idle is hunting", why: String(format: "RPM varies by ±%.0f.", sd), fix: "Check spark plugs, coils and vacuum leaks.", pids: [0x0C]))
            }
        }
        if let iat = v[0x0F], iat > 65 {
            out.append(LSug(sev: 1, title: "Intake air is hot", why: fmt(0x0F, iat) + " at the intake.", fix: "Heat soak lowers power and economy; it clears once you move. Check the air box if it stays high.", pids: [0x0F]))
        }
        if let ct = v[0x3C], ct > 950 {
            out.append(LSug(sev: 2, title: "Catalytic converter is overheating", why: fmt(0x3C, ct) + " at the catalyst.", fix: "Possible misfire or rich mixture. Avoid hard driving and read the fault codes.", pids: [0x3C]))
        }
        if let maf = maf, rpm > 1500, c.spd > 20, c.veh.dispL > 0, !c.diesel, let load = v[0x04] {
            let ve: Double = maf * 120 / rpm / (c.veh.dispL * 1.184) * 100
            if load > 55 && ve < 35 {
                out.append(LSug(sev: 1, title: "Low air flow for this load", why: String(format: "Airflow equals %.0f %% volumetric efficiency at %.0f %% load.", ve, load),
                                fix: "A dirty MAF sensor or a clogged air filter; check both.", pids: [0x10, 0x04]))
            }
        }
        for f in findings(c) {
            if out.contains(where: { $0.pids.contains(f.pid) }) { continue }
            if f.pid == 0x0D || (f.pid == 0x0C && !c.idle) { continue }
            guard let inf = infoFor(f.pid) else { continue }
            let txt = f.st.dir < 0 ? inf.low : inf.high
            if txt.isEmpty { continue }
            let lab = f.st.label.lowercased()
            let label = lab.prefix(1).uppercased() + lab.dropFirst()
            out.append(LSug(sev: f.st.level, title: f.name + ": " + label, why: fmt(f.pid, f.value) + ": " + txt, fix: inf.check, pids: [f.pid]))
        }
        for k in [0x0C, 0x05, 0x42, 0x07, 0x04, 0x0B, 0x10] {
            guard let d = drift(k, c), !out.contains(where: { $0.pids.contains(k) }), let key = baseKey(k, c) else { continue }
            out.append(LSug(sev: 1, title: (baseNames[key] ?? nameOf(k)) + " differs from your car's usual",
                            why: "Now " + fmt(k, ema[k] ?? 0) + ", your car normally runs " + fmt(k, d.0.mean) + " (±" + fmt(k, d.0.sd) + ").",
                            fix: "Still inside the general range, so it is only a hint. Watch whether it keeps drifting.", pids: [k]))
        }
        return out.sorted { $0.sev > $1.sev }
    }
}
