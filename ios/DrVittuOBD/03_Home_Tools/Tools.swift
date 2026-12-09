// ═══════════════════════════════════════════════════════════
// FILE: Tools.swift
// WHAT: Tools pages: AI diagnosis, OBD data, terminal, performance (0-100), G meter, smart
//        gauges, map review.
// DEBUG: Each tool is a struct ending in View. PerfMeter and GMeter hold the measuring logic.
// ═══════════════════════════════════════════════════════════

import SwiftUI
import CoreMotion
import MapKit

// MARK: - AI diagnosis of all fault codes

struct AiDiagnosisView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var store: Store
    @State var extra = ""
    @State var share: PDFItem?
    @State var open: Set<String> = []

    var codes: [String] {
        var c = obd.dtcs + obd.pending + obd.permanent + obd.uds.flatMap { $0.codes.map { $0.code } }
        if c.isEmpty { c = Array(Set(store.dtcLog.filter { Date().timeIntervalSince($0.date) < 30 * 86400 }.map { $0.code })) }
        return c + extra.uppercased().split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init)
    }

}

// MARK: - Every OBD reading as a table

struct ObdDataView: View {
    @EnvironmentObject var obd: OBDManager
}

// MARK: - Terminal: send any AT / OBD command

struct TerminalView: View {
    @EnvironmentObject var obd: OBDManager
    @State var cmd = ""
    @State var lines: [String] = []
    @State var running = false
    let quick = ["ATRV", "ATDP", "ATI", "0100", "010C", "010D", "0902", "03", "07"]

    func send(_ c: String) {
        let t = c.trimmingCharacters(in: .whitespaces).uppercased()
        guard !t.isEmpty, !running else { return }
        running = true; lines.append("> " + t); cmd = ""
        Task { let r = await obd.raw(t); lines += r.components(separatedBy: CharacterSet(charactersIn: "\r\n")).filter { !$0.isEmpty }; running = false }
    }
}

// MARK: - Performance timing (0–100, 0–60, ¼ mile, braking)

@MainActor
final class PerfMeter: ObservableObject {
    /// What the meter is doing: waiting, or armed / running for acceleration (launch), rolling start (roll) or braking.
    enum Mode { case idle, armedLaunch, runLaunch, armedRoll, runRoll, armedBrake, runBrake }
    @Published var mode = Mode.idle                      // current state of the test
    @Published var status = "Choose a test below."       // sentence shown under the timer
    @Published var liveT = 0.0                           // running time of the test, seconds
    @Published var liveDist = 0.0                        // distance covered in the test, metres
    @Published var splits: [(String, Double)] = []       // finished results: name and time in seconds
    @Published var notes: [String] = []                  // extra result lines (stopping distance, average braking g)
    @Published var newBest: Set<String> = []             // result names that beat the saved personal best in this run
    @Published var history: [String] = UserDefaults.standard.stringArray(forKey: "perfHist") ?? []                                    // earlier runs as text
    @Published var bests: [String: Double] = (UserDefaults.standard.dictionary(forKey: "perfBest") as? [String: Double]) ?? [:]       // personal best time per result name
    var ready = false, t0 = Date(), lastT: Date?, lastV = 0.0, dist = 0.0, brakeV0 = 0.0

    /// Speed targets for the acceleration test, in km/h, with the name shown to the driver (follows the km/h or mph setting).
    static var launchTargets: [(String, Double)] {
        Units.speedMph ? [("0–30 mph", 48.28), ("0–60 mph", 96.56), ("0–80 mph", 128.75)]          // mph users: 0-60 mph is the classic number
                       : [("0–60 km/h", 60), ("0–100 km/h", 100), ("0–120 km/h", 120)]              // km/h users: 0-100 is the classic number
    }
    /// Rolling start: the clock starts when this speed is passed (km/h) and stops at each target (km/h).
    static var rollStart: (String, Double) { Units.speedMph ? ("40 mph", 64.37) : ("60 km/h", 60) }
    static var rollTargets: [(String, Double)] {
        Units.speedMph ? [("40–60 mph", 96.56), ("40–80 mph", 128.75)]                              // mph: 40 to 60 and 40 to 80
                       : [("60–100 km/h", 100), ("60–120 km/h", 120)]                               // km/h: 60 to 100 and 60 to 120
    }

    /// The target the car is heading for now (for the progress bar): the first one not reached yet, in km/h. nil when idle.
    var nextTarget: Double? {
        switch mode {
        case .runLaunch, .armedLaunch: return Self.launchTargets.first { t in !splits.contains { $0.0 == t.0 } }?.1   // first launch target without a result
        case .runRoll, .armedRoll: return Self.rollTargets.first { t in !splits.contains { $0.0 == t.0 } }?.1         // first rolling target without a result
        default: return nil
        }
    }

    func armLaunch(_ obd: OBDManager) { reset(); mode = .armedLaunch; status = "Stop the car completely. The timer starts the moment you move."; obd.perfMode = true }
    func armRoll(_ obd: OBDManager) { reset(); mode = .armedRoll; status = "Drive steadily below the start speed, then accelerate hard when safe."; obd.perfMode = true }
    func armBrake(_ obd: OBDManager) { reset(); mode = .armedBrake; status = "Drive above 100 km/h (only where safe and legal), then brake firmly to a stop."; obd.perfMode = true }
    func cancel(_ obd: OBDManager) { mode = .idle; status = "Cancelled."; obd.perfMode = false }
    func reset() { splits = []; notes = []; newBest = []; liveT = 0; liveDist = 0; ready = false; dist = 0; lastT = nil }

    /// Time at which the speed crossed `target`, found by straight-line interpolation between the last two readings (more exact than the reading time).
    func cross(_ target: Double, _ v: Double, _ t: Date) -> Double {
        guard let lt = lastT, v - lastV > 1e-6 else { return t.timeIntervalSince(t0) }                                  // no earlier reading: use now
        return lt.timeIntervalSince(t0) + (target - lastV) / (v - lastV) * t.timeIntervalSince(lt)                      // fraction of the gap
    }

    /// Called with every new speed reading (km/h) while a test is armed or running.
    func onSpeed(_ v: Double, _ obd: OBDManager) {
        let t = Date()                                                      // time of this reading
        let dt = lastT.map { t.timeIntervalSince($0) } ?? 0                 // seconds since the previous reading
        switch mode {
        case .idle: break
        case .armedLaunch:
            if v < 0.5 { if !ready { Haptic.tap() }; ready = true; status = "READY – launch when safe!"; t0 = t }       // stopped: ready, buzz once
            else if ready { mode = .runLaunch; dist = v / 2 / 3.6 * dt; status = "Running…" }                          // moved: the run starts
        case .runLaunch:
            let prevDist = dist, prevT = liveT                              // distance and time before this reading
            dist += (v + lastV) / 2 / 3.6 * dt                              // add the distance of this step (m)
            liveT = t.timeIntervalSince(t0); liveDist = dist                // update the live display
            for (name, target) in Self.launchTargets where lastV < target && v >= target && !splits.contains(where: { $0.0 == name }) {
                splits.append((name, cross(target, v, t)))                  // speed target reached: exact crossing time
            }
            for (name, m) in [("100 m", 100.0), ("201 m (⅛ mile)", 201.0), ("402 m (¼ mile)", 402.0)] where dist >= m && !splits.contains(where: { $0.0.hasPrefix(name) }) {
                let frac = dist > prevDist ? (m - prevDist) / (dist - prevDist) : 1             // how far into this step the distance mark was passed
                splits.append((name + String(format: " @ %.0f %@", Units.speed(v), Units.speedLabel), prevT + frac * (liveT - prevT)))   // exact time and trap speed
            }
            if dist >= 402 || liveT > 60 || (v < 2 && liveT > 3) { finish(obd) }               // ¼ mile done, too long, or stopped again
        case .armedRoll:
            let start = Self.rollStart.1                                    // speed where the clock starts (km/h)
            if v < start - 3 { ready = true; status = "Drive steadily below the start speed, then accelerate hard when safe." }   // below the start: ready
            if ready && lastV < start && v >= start { mode = .runRoll; t0 = t; dist = 0; liveT = 0; status = "Running…"; Haptic.tap() }   // passed the start speed: go
        case .runRoll:
            dist += (v + lastV) / 2 / 3.6 * dt                              // distance since the start speed (m)
            liveT = t.timeIntervalSince(t0); liveDist = dist                // live display
            for (name, target) in Self.rollTargets where lastV < target && v >= target && !splits.contains(where: { $0.0 == name }) {
                splits.append((name, cross(target, v, t)))                  // target reached: exact crossing time
            }
            if splits.count >= Self.rollTargets.count || liveT > 40 || v < Self.rollStart.1 - 8 { finish(obd) }   // all done, too slow, or lifted off
        case .armedBrake:
            if v >= 100 { ready = true; status = "Brake firmly when safe." }                                           // fast enough: waiting for the brake
            if ready && v < lastV - 1 && lastV >= 95 { mode = .runBrake; t0 = t; dist = 0; brakeV0 = lastV; status = "Braking…" }   // speed is dropping: start
        case .runBrake:
            dist += (v + lastV) / 2 / 3.6 * dt                              // braking distance so far (m)
            liveT = t.timeIntervalSince(t0); liveDist = dist                // live display
            if v < 1 {                                                      // stopped: report
                splits.append((String(format: "%.0f–0 km/h", brakeV0), liveT))                                           // time from start speed to a stop
                notes.append(Lf("Stopping distance: %@ m", String(format: "%.1f", dist)))                              // metres
                notes.append(Lf("Average braking: %@ g", String(format: "%.2f", brakeV0 / 3.6 / max(liveT, 0.1) / 9.81)))   // mean deceleration in g
                finish(obd)
            }
        }
        lastV = v; lastT = t                                                // remember this reading for the next step
    }

    /// Result name without the trap speed, used as the key for personal bests ("402 m (¼ mile) @ 140 km/h" -> "402 m (¼ mile)").
    func baseName(_ s: String) -> String { s.components(separatedBy: " @").first ?? s }

    func finish(_ obd: OBDManager) {
        mode = .idle; obd.perfMode = false                                  // stop the test and go back to normal polling
        status = splits.isEmpty ? "Run ended – no split reached." : "Done."
        if splits.isEmpty { return }                                        // nothing to save
        Haptic.done()                                                       // success buzz
        for (n, t) in splits {                                              // check every result against the saved best
            let k = baseName(n)
            if bests[k] == nil || t < bests[k]! { bests[k] = t; newBest.insert(n) }
        }
        UserDefaults.standard.set(bests, forKey: "perfBest")                // keep the bests
        history.insert(Date().text("dd MMM HH:mm") + "  " + splits.map { String(format: "%@ %.2f s", $0.0, $0.1) }.joined(separator: " · "), at: 0)
        if history.count > 30 { history.removeLast() }                      // keep the last 30 runs
        UserDefaults.standard.set(history, forKey: "perfHist")
    }

    func clearHistory() { history = []; UserDefaults.standard.removeObject(forKey: "perfHist") }
    func clearBests() { bests = [:]; UserDefaults.standard.removeObject(forKey: "perfBest") }

    /// Plain-text summary of the last run, for the Share button.
    var summary: String {
        (["Dr. Vittu OBDII Pro – performance run"] + splits.map { String(format: "%@: %.2f s", $0.0, $0.1) } + notes).joined(separator: "\n")
    }
}

/// Small helper for the short buzzes used by the performance meter.
enum Haptic {
    @MainActor static func tap() { UIImpactFeedbackGenerator(style: .heavy).impactOccurred() }                       // "go" / "ready"
    @MainActor static func done() { UINotificationFeedbackGenerator().notificationOccurred(.success) }               // run finished
}

struct PerformanceView: View {
    @EnvironmentObject var obd: OBDManager
    @StateObject var pm = PerfMeter()

}

// MARK: - Smart gauges: G-meter, gear, eco score and live coaching

/// G-meter from the phone's motion sensor with the mounting learned by itself (like the Android app):
///  - gravity is removed and the car's acceleration is taken on the flat plane;
///  - the forward direction is learned while driving: whenever the speed-based acceleration is clear (> 0.08 g) the phone's flat
///    acceleration is added up, weighted by it, so the sum points forward however the phone sits in the holder;
///  - if the phone is moved (gravity direction jumps > 25 degrees) learning starts again; the mounting is saved between drives.
/// Runs only while the Smart gauges page is open, at 20 Hz, and only publishes real changes so the page is not redrawn for noise.
@MainActor
final class GMeter: ObservableObject {
    let mm = CMMotionManager()
    @Published var x = 0.0          // sideways, positive = turning right
    @Published var y = 0.0          // forward, positive = accelerating
    @Published var peak = 0.0
    @Published var learned = false
    /// speed in km/h from the adapter or GPS, set by the page
    var speed: () -> Double? = { nil }
    var f = [0.0, 0.0, 0.0]
    var n = 0
    var gRef = [0.0, 0.0, 0.0]
    var lastV: Double?
    var lastT = Date()
    var refAcc = 0.0
    var sx = 0.0, sy = 0.0
    var tickN = 0

    func dot(_ a: [Double], _ b: [Double]) -> Double { a[0] * b[0] + a[1] * b[1] + a[2] * b[2] }
    func len(_ a: [Double]) -> Double { dot(a, a).squareRoot() }

    func start() {
        guard mm.isDeviceMotionAvailable else { return }
        let d = UserDefaults.standard.array(forKey: "gMount") as? [Double] ?? []
        if d.count == 7 { f = Array(d[0...2]); n = Int(d[3]); gRef = Array(d[4...6]) }
        learned = n >= 60
        mm.deviceMotionUpdateInterval = 1.0 / 20
        mm.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let self, let m else { return }
            self.handle(m)
        }
    }

    func stop() {
        mm.stopDeviceMotionUpdates()
        if n > 0 { UserDefaults.standard.set(f + [Double(n)] + gRef, forKey: "gMount") }
    }

    func handle(_ m: CMDeviceMotion) {
        let ua = [m.userAcceleration.x, m.userAcceleration.y, m.userAcceleration.z]
        let gr = [m.gravity.x, m.gravity.y, m.gravity.z]
        let gl = len(gr); guard gl > 0.5 else { return }
        let u = [-gr[0] / gl, -gr[1] / gl, -gr[2] / gl]                  // up
        if len(gRef) > 0.5 {
            if acos(max(-1, min(1, dot(u, gRef) / len(gRef)))) > 25 * Double.pi / 180 { f = [0, 0, 0]; n = 0; learned = false; gRef = u }
        } else { gRef = u }
        let up = dot(ua, u)
        let h = [ua[0] - up * u[0], ua[1] - up * u[1], ua[2] - up * u[2]]    // flat-plane acceleration, in g
        // acceleration from the speed (reference for learning)
        let now = Date(), dt = now.timeIntervalSince(lastT)
        if let v = speed() {
            if let lv = lastV, dt > 0.2 { refAcc = refAcc * 0.6 + ((v - lv) / 3.6 / dt / 9.81) * 0.4; lastV = v; lastT = now }
            else if lastV == nil { lastV = v; lastT = now }
        } else { lastV = nil; refAcc = 0 }
        if abs(refAcc) > 0.08, (lastV ?? 0) > 5 {
            for i in 0..<3 { f[i] = f[i] * 0.9995 + h[i] * refAcc }
            n += 1
            if n >= 60 && !learned { learned = true }
        }
        guard learned else { return }
        let fl = len(f); guard fl > 1e-6 else { return }
        let fw = [f[0] / fl, f[1] / fl, f[2] / fl]
        let right = [fw[1] * u[2] - fw[2] * u[1], fw[2] * u[0] - fw[0] * u[2], fw[0] * u[1] - fw[1] * u[0]]
        sy = sy * 0.65 + dot(h, fw) * 0.35
        sx = sx * 0.65 + dot(h, right) * 0.35
        tickN += 1
        // publish about 10 times a second, and only when the picture really changes
        if tickN % 2 == 0, abs(sx - x) > 0.01 || abs(sy - y) > 0.01 {
            x = sx; y = sy
            peak = max(peak, (x * x + y * y).squareRoot())
        }
    }
}

struct SmartGaugesView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var store: Store
    @EnvironmentObject var rec: Recorder
    @StateObject var g = GMeter()
    @State var ratios: [Double] = UserDefaults.standard.array(forKey: "gearRatios") as? [Double] ?? []

    var gear: Int? {
        guard let s = obd.speed, s > 8, let r = obd.values[0x0C], r > 700 else { return nil }
        let k = r / s
        if ratios.isEmpty { return nil }
        return (ratios.enumerated().min { abs($0.1 - k) < abs($1.1 - k) }?.offset).map { $0 + 1 }
    }

    var eco: Int {
        let load = obd.values[0x04] ?? 30, rpm = obd.values[0x0C] ?? 1500, thr = obd.values[0x11] ?? 20
        var s = 100.0
        if rpm > (store.vehicle.diesel ? 2500 : 3000) { s -= (rpm - 2500) / 60 }
        if load > 70 { s -= (load - 70) * 0.8 }
        if thr > 60 { s -= (thr - 60) * 0.6 }
        return Int(max(0, min(100, s)))
    }

    var tip: String {
        let rpm = obd.values[0x0C] ?? 0, spd = obd.speed ?? 0, load = obd.values[0x04] ?? 0
        if !obd.connected { return "Connect the adapter to get live coaching." }
        if spd < 2 && rpm > 500 { return "Idling – switch off at long stops to save fuel." }
        if rpm > (store.vehicle.diesel ? 2600 : 3200) && load < 60 { return "Shift up earlier – lower rpm saves fuel." }
        if load > 85 { return "Heavy load – ease the throttle for better economy." }
        if spd > Double(store.vehicle.speedAlert) { return "Above your speed alert – slow down." }
        if (g.x * g.x + g.y * g.y).squareRoot() > 0.3 { return "Harsh manoeuvre – smoother inputs are safer and cheaper." }
        return "Smooth driving – keep it up."
    }

    func learnGear() {
        guard let s = obd.speed, s > 8, let r = obd.values[0x0C], r > 700 else { return }
        ratios.append(r / s); ratios.sort(by: >)
        UserDefaults.standard.set(ratios, forKey: "gearRatios")
    }
}

// MARK: - Map review: every speed-limit correction and reported hazard (same flow as the Android Review page)

struct MapReviewView: View {
    @ObservedObject var road = RoadAssist.shared
    @State var cam: MapCameraPosition = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 22.3, longitude: 70.0), span: MKCoordinateSpan(latitudeDelta: 20, longitudeDelta: 20)))
    @State var showSaved = false
    @State var reviewed: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "reviewedKeys") ?? [])
    @State var pending: CLLocationCoordinate2D?
    @State var dropSheet = false
    @State var limitSheet = false
    @State var editStretch: Stretch?
    @State var removeAll = false
    @State var note = ""

    /// A run of corrected points with the same limit, one row on the list.
    struct Stretch: Identifiable {
        let id: String
        let pts: [(Double, Double)]
        let limit: Int
        var la: Double { pts[0].0 }
        var lo: Double { pts[0].1 }
    }

    static let kinds: [(String, String)] = [
        ("bump", "Speed breaker"), ("camera", "Speed camera"), ("pothole", "Bad road"), ("cross", "Crossing"),
        ("animal", "Animals"), ("work", "Road work"), ("accident", "Accident"), ("rail", "Level crossing")
    ]

    func stretches() -> [Stretch] {
        var out: [Stretch] = []
        var cur: [(Double, Double)] = []
        var lim = 0
        func flush() { if !cur.isEmpty { out.append(Stretch(id: String(format: "s%.5f,%.5f", cur[0].0, cur[0].1), pts: cur, limit: lim)) }; cur = [] }
        for p in road.spans {
            if let l = cur.last, p.lim == lim, RoadGeo.meters(l.0, l.1, p.la, p.lo) <= 60 { cur.append((p.la, p.lo)) }
            else { flush(); cur = [(p.la, p.lo)]; lim = p.lim }
        }
        flush()
        return out
    }

    func look(_ la: Double, _ lo: Double, _ span: Double = 0.01) {
        cam = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: la, longitude: lo), span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)))
    }
    func saveReviewed(_ r: Set<String>) { reviewed = r; UserDefaults.standard.set(Array(r), forKey: "reviewedKeys") }
    func hIcon(_ k: String) -> String {
        switch k { case "camera": return "camera.fill"; case "bump": return "arrow.up.right.and.arrow.down.left"; case "cross": return "figure.walk"
        case "animal": return "pawprint.fill"; case "work": return "cone.fill"; case "rail": return "tram.fill"; default: return "exclamationmark.triangle.fill" }
    }

}

// MARK: - Help

struct HelpContent: View {
    let items: [(String, String, String)] = [
        ("cable.connector", "Connecting", "Plug a Bluetooth LE or WiFi ELM327 adapter into the OBD port (under the dashboard), switch the ignition on and tap the car card on Home. Classic-Bluetooth adapters cannot work with an iPhone."),
        ("location.fill", "Drive recording", "Allow location (\"Always\" keeps recording with the screen off). Drives start above the start speed in Settings and end after the set time standing still."),
        ("waveform.path.ecg", "Fault codes", "Diagnose → Read DTCs. Tap a code for its meaning and checks; AI diagnosis ranks the likely causes. Deep scan reads engine and gearbox modules on CAN cars."),
        ("battery.100", "Battery", "Connect with the engine off, then start the car: the start dip is recorded and Battery AI estimates its strength."),
        ("leaf.fill", "Emission test", "Emission readiness shows which self-tests the car has completed and how to finish the rest before a PUC test."),
        ("fuelpump.fill", "Fuel", "Log each fill-up (mark full tanks). Economy is measured between full tanks; Stats suggests a correction so trip fuel matches the pump."),
        ("signpost.right.fill", "Road assistant", "Speed limits and hazards from OpenStreetMap, sharp-curve warnings, voice reports and a camera that reads limit signs. Warnings only."),
        ("antenna.radiowaves.left.and.right", "Web dashboard", "Settings → Web dashboard (MQTT): live data, drives, fill-ups and service to your broker; settings can be changed from the dashboard. Home Assistant discovery is optional."),
        ("car.2.fill", "Several vehicles", "More → Garage: add vehicles from the catalogue; each keeps its own data."),
        ("doc.text.fill", "Documents", "More → Documents: store registration, insurance and certificates with reminders before expiry.")
    ]
}
