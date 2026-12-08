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
    @State private var extra = ""
    @State private var share: PDFItem?
    @State private var open: Set<String> = []

    private var codes: [String] {
        var c = obd.dtcs + obd.pending + obd.permanent + obd.uds.flatMap { $0.codes.map { $0.code } }
        if c.isEmpty { c = Array(Set(store.dtcLog.filter { Date().timeIntervalSince($0.date) < 30 * 86400 }.map { $0.code })) }
        return c + extra.uppercased().split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init)
    }

    var body: some View {
        let reps = SmartAi.analyze(codes, obd: obd, store: store)
        ScrollView {
            VStack(spacing: 10) {
                CardBox {
                    Text("AI root-cause analysis").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                    Text("Ranks the likely causes of each fault code using live data, your service history and the other codes present. Runs on the phone.").font(.system(size: 12)).foregroundColor(Theme.dim)
                    TextField("Add codes, e.g. P0171 P0300", text: $extra).textInputAutocapitalization(.characters).padding(10).background(Theme.bg).clipShape(RoundedRectangle(cornerRadius: 10)).foregroundColor(.white)
                }
                if reps.isEmpty { CardBox { Text("No fault codes. Read DTCs in Diagnose first, or type codes above.").font(.system(size: 13)).foregroundColor(Theme.dim) } }
                if let rc = SmartAi.rootCause(reps) {
                    HStack(spacing: 10) { IconBadge(icon: "target", color: Theme.violet, size: 40); Text("Most likely common root cause: " + rc).font(.system(size: 13, weight: .semibold)).foregroundColor(.white); Spacer() }
                        .padding(12).background(Theme.violet.opacity(0.18)).clipShape(RoundedRectangle(cornerRadius: 16))
                }
                ForEach(reps) { r in report(r) }
                if !reps.isEmpty {
                    Button { if let u = DiagSuite.pdf(SmartAi.text(reps, vehicle: store.vehicle.name), name: "AI_diagnosis_\(Date().text("yyyyMMdd_HHmm")).pdf") { share = PDFItem(url: u) } } label: {
                        Label("Share AI report (PDF)", systemImage: "square.and.arrow.up").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                Text("A guide, not a guarantee – confirm with tests before replacing parts.").font(.system(size: 11)).foregroundColor(Theme.dim)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("AI diagnosis").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $share) { ShareSheet(items: [$0.url]) }
    }

    private func report(_ r: SmartAi.Report) -> some View {
        let col = r.urgency >= 2 ? Theme.bad : (r.urgency == 1 ? Theme.warn : Theme.acc)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(r.code.loc).font(.system(size: 18, weight: .heavy, design: .monospaced)).foregroundColor(.white)
                Text(r.urgencyText.loc).font(.system(size: 11, weight: .bold)).padding(.horizontal, 8).padding(.vertical, 3).background(col).foregroundColor(.white).clipShape(Capsule())
                Spacer()
                if r.repeats >= 2 { Text(Lf("seen %@×", "\(r.repeats)")).font(.system(size: 11)).foregroundColor(Theme.warn) }
            }
            Text(r.desc.loc).font(.system(size: 13)).foregroundColor(Theme.dim)
            ForEach(r.causes.prefix(4)) { c in cause(c) }
        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func cause(_ c: SmartAi.Cause) -> some View {
        let isOpen = open.contains(c.rc)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(c.name.loc).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                Spacer()
                Text("\(c.prob) %").font(.system(size: 13, weight: .bold)).foregroundColor(Theme.acc)
                Image(systemName: isOpen ? "chevron.up" : "chevron.down").foregroundColor(Theme.dim).font(.system(size: 11))
            }
            GeometryReader { g in Capsule().fill(Theme.acc).frame(width: g.size.width * CGFloat(c.prob) / 100) }.frame(height: 4)
            if let w = c.why { Text("Why: " + w).font(.system(size: 11)).foregroundColor(Theme.warn) }
            if isOpen {
                ForEach(Array(c.steps.enumerated()), id: \.offset) { i, s in Text("\(i + 1). \(s)").font(.system(size: 12)).foregroundColor(.white) }
                if !c.parts.isEmpty { Text(Lf("Parts: %@ · %@", "\(c.parts)", (c.diy ? "DIY possible" : "workshop").loc)).font(.system(size: 11)).foregroundColor(Theme.dim) }
                Text(c.rc.loc).font(.system(size: 10, design: .monospaced)).foregroundColor(Theme.dim)
            }
        }
        .padding(10).background(Theme.bg.opacity(0.6)).clipShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture { if isOpen { open.remove(c.rc) } else { open.insert(c.rc) } }
    }
}

// MARK: - Every OBD reading as a table

struct ObdDataView: View {
    @EnvironmentObject var obd: OBDManager
    var body: some View {
        List {
            Section {
                if let v = obd.batteryV { row("ATRV", "Adapter voltage", String(format: "%.2f", v), "V") }
                ForEach(Pids.all.filter { obd.values[$0.id] != nil }, id: \.id) { p in
                    row(String(format: "01 %02X", p.id), p.name, String(format: "%.\(p.decimals)f", obd.values[p.id] ?? 0), p.unit)
                }
            } header: { Text(obd.connected ? Lf("%@ live readings", "\(obd.values.count)") : "Not connected".loc) }
            if !obd.supported.isEmpty {
                Section(Lf("Supported PIDs (%@)", "\(obd.supported.count)")) {
                    Text(obd.supported.sorted().map { String(format: "%02X", $0) }.joined(separator: " ")).font(.system(size: 12, design: .monospaced))
                }
            }
            if !obd.vin.isEmpty { Section("VIN") { Text(obd.vin.loc).font(.system(size: 14, design: .monospaced)).textSelection(.enabled) } }
        }
        .navigationTitle("OBD data").navigationBarTitleDisplayMode(.inline)
    }
    private func row(_ a: String, _ n: String, _ v: String, _ u: String) -> some View {
        HStack {
            Text(a.loc).font(.system(size: 11, design: .monospaced)).foregroundColor(.secondary).frame(width: 44, alignment: .leading)
            Text(n.loc).font(.system(size: 14))
            Spacer()
            Text(v.loc).font(.system(size: 14, weight: .bold)); Text(u.loc).font(.system(size: 12)).foregroundColor(.secondary)
        }
    }
}

// MARK: - Terminal: send any AT / OBD command

struct TerminalView: View {
    @EnvironmentObject var obd: OBDManager
    @State private var cmd = ""
    @State private var lines: [String] = []
    @State private var running = false
    private let quick = ["ATRV", "ATDP", "ATI", "0100", "010C", "010D", "0902", "03", "07"]

    var body: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) { ForEach(quick, id: \.self) { q in Button(q) { send(q) }.font(.system(size: 12, weight: .semibold, design: .monospaced)).padding(.horizontal, 10).padding(.vertical, 6).background(Theme.card).clipShape(Capsule()) } }
            }
            ScrollViewReader { sp in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                            Text(l.loc).font(.system(size: 12, design: .monospaced)).foregroundColor(l.hasPrefix(">") ? Theme.acc : .white).textSelection(.enabled).id(i)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                .background(Color.black).clipShape(RoundedRectangle(cornerRadius: 12))
                .onChange(of: lines.count) { _, n in sp.scrollTo(n - 1) }
            }
            HStack {
                TextField("e.g. ATRV or 010C", text: $cmd).textInputAutocapitalization(.characters).autocorrectionDisabled().font(.system(size: 15, design: .monospaced))
                    .padding(10).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 10)).onSubmit { send(cmd) }
                Button { send(cmd) } label: { Image(systemName: "paperplane.fill").padding(12).background(Theme.acc).clipShape(RoundedRectangle(cornerRadius: 10)) }.disabled(running || cmd.isEmpty)
            }
            Text(obd.connected ? "Live polling pauses while a command runs." : "Connect the adapter first.").font(.system(size: 11)).foregroundColor(Theme.dim)
        }
        .foregroundColor(.white).padding(16).background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Terminal").navigationBarTitleDisplayMode(.inline)
    }

    private func send(_ c: String) {
        let t = c.trimmingCharacters(in: .whitespaces).uppercased()
        guard !t.isEmpty, !running else { return }
        running = true; lines.append("> " + t); cmd = ""
        Task { let r = await obd.raw(t); lines += r.components(separatedBy: CharacterSet(charactersIn: "\r\n")).filter { !$0.isEmpty }; running = false }
    }
}

// MARK: - Performance timing (0–100, 0–60, ¼ mile, braking)

@MainActor
final class PerfMeter: ObservableObject {
    enum Mode { case idle, armedLaunch, runLaunch, armedBrake, runBrake }
    @Published var mode = Mode.idle
    @Published var status = "Choose a test below."
    @Published var liveT = 0.0
    @Published var liveDist = 0.0
    @Published var splits: [(String, Double)] = []
    @Published var history: [String] = UserDefaults.standard.stringArray(forKey: "perfHist") ?? []
    private var ready = false, t0 = Date(), lastT: Date?, lastV = 0.0, dist = 0.0, brakeV0 = 0.0

    func armLaunch(_ obd: OBDManager) { reset(); mode = .armedLaunch; status = "Stop the car completely. The timer starts the moment you move."; obd.perfMode = true }
    func armBrake(_ obd: OBDManager) { reset(); mode = .armedBrake; status = "Drive above 100 km/h (only where safe and legal), then brake firmly to a stop."; obd.perfMode = true }
    func cancel(_ obd: OBDManager) { mode = .idle; status = "Cancelled."; obd.perfMode = false }
    private func reset() { splits = []; liveT = 0; liveDist = 0; ready = false; dist = 0; lastT = nil }

    private func cross(_ target: Double, _ v: Double, _ t: Date) -> Double {
        guard let lt = lastT, v - lastV > 1e-6 else { return t.timeIntervalSince(t0) }
        return lt.timeIntervalSince(t0) + (target - lastV) / (v - lastV) * t.timeIntervalSince(lt)
    }

    func onSpeed(_ v: Double, _ obd: OBDManager) {
        let t = Date()
        let dt = lastT.map { t.timeIntervalSince($0) } ?? 0
        switch mode {
        case .idle: break
        case .armedLaunch:
            if v < 0.5 { ready = true; status = "READY – launch when safe!"; t0 = t }
            else if ready { mode = .runLaunch; dist = v / 2 / 3.6 * dt; status = "Running…" }
        case .runLaunch:
            dist += (v + lastV) / 2 / 3.6 * dt
            liveT = t.timeIntervalSince(t0); liveDist = dist
            for (name, target) in [("0–60 km/h", 60.0), ("0–100 km/h", 100.0), ("0–120 km/h", 120.0)] where lastV < target && v >= target && !splits.contains(where: { $0.0 == name }) {
                splits.append((name, cross(target, v, t)))
            }
            for (name, m) in [("100 m", 100.0), ("201 m (⅛ mile)", 201.0), ("402 m (¼ mile)", 402.0)] where dist >= m && !splits.contains(where: { $0.0 == name }) {
                splits.append((name + String(format: " @ %.0f km/h", v), liveT))
            }
            if dist >= 402 || liveT > 60 || (v < 2 && liveT > 3) { finish(obd) }
        case .armedBrake:
            if v >= 100 { ready = true; status = "Brake firmly when safe." }
            if ready && v < lastV - 1 && lastV >= 95 { mode = .runBrake; t0 = t; dist = 0; brakeV0 = lastV; status = "Braking…" }
        case .runBrake:
            dist += (v + lastV) / 2 / 3.6 * dt
            liveT = t.timeIntervalSince(t0); liveDist = dist
            if v < 1 { splits.append((String(format: "%.0f–0 km/h", brakeV0), liveT)); splits.append((String(format: "Stopping distance %.1f m", dist), liveT)); finish(obd) }
        }
        lastV = v; lastT = t
    }

    private func finish(_ obd: OBDManager) {
        mode = .idle; obd.perfMode = false
        status = splits.isEmpty ? "Run ended – no split reached." : "Done."
        if !splits.isEmpty {
            history.insert(Date().text("dd MMM HH:mm") + "  " + splits.map { String(format: "%@ %.2f s", $0.0, $0.1) }.joined(separator: " · "), at: 0)
            if history.count > 30 { history.removeLast() }
            UserDefaults.standard.set(history, forKey: "perfHist")
        }
    }
}

struct PerformanceView: View {
    @EnvironmentObject var obd: OBDManager
    @StateObject private var pm = PerfMeter()

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                VStack(spacing: 4) {
                    Text(String(format: "%.2f s", pm.liveT)).font(.system(size: 54, weight: .heavy, design: .rounded)).foregroundColor(.white)
                    Text(String(format: "%.0f %@ · %.0f m", Units.speed(obd.speed ?? 0), Units.speedLabel, pm.liveDist)).font(.system(size: 15)).foregroundColor(Theme.acc)
                    Text(pm.status.loc).font(.system(size: 13, weight: .semibold)).foregroundColor(pm.mode == .idle ? Theme.dim : Theme.warn).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity).padding(18).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                HStack(spacing: 10) {
                    Button { pm.armLaunch(obd) } label: { big("Acceleration", "flag.checkered", Theme.acc) }
                    Button { pm.armBrake(obd) } label: { big("Braking", "exclamationmark.octagon.fill", Theme.bad) }
                }.disabled(!obd.connected || pm.mode != .idle)
                if pm.mode != .idle { Button("Cancel") { pm.cancel(obd) }.foregroundColor(Theme.warn) }
                if !pm.splits.isEmpty {
                    SectionTitle(text: "Results", icon: "stopwatch.fill")
                    ForEach(Array(pm.splits.enumerated()), id: \.offset) { _, s in
                        HStack { Text(s.0.loc).foregroundColor(.white); Spacer(); Text(String(format: "%.2f s", s.1)).bold().foregroundColor(Theme.acc) }.font(.system(size: 14))
                            .padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
                if !pm.history.isEmpty {
                    SectionTitle(text: "Earlier runs", icon: "clock.arrow.circlepath")
                    CardBox { ForEach(pm.history, id: \.self) { Text($0).font(.system(size: 12)).foregroundColor(.white) } }
                }
                Text("Only on a closed road or track, where it is safe and legal. Timing uses OBD speed (about 5–10 readings a second), so expect ±0.2 s.").font(.system(size: 11)).foregroundColor(Theme.dim)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Performance").navigationBarTitleDisplayMode(.inline)
        .onReceive(obd.$values) { v in if pm.mode != .idle, let s = v[0x0D] { pm.onSpeed(s, obd) } }
        .onDisappear { pm.cancel(obd) }
    }
    private func big(_ t: String, _ i: String, _ c: Color) -> some View {
        VStack(spacing: 6) { Image(systemName: i).font(.system(size: 22)); Text(t.loc).font(.system(size: 14, weight: .bold)) }.frame(maxWidth: .infinity).padding(.vertical, 16).background(c).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 16))
    }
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
    private let mm = CMMotionManager()
    @Published var x = 0.0          // sideways, positive = turning right
    @Published var y = 0.0          // forward, positive = accelerating
    @Published var peak = 0.0
    @Published var learned = false
    /// speed in km/h from the adapter or GPS, set by the page
    var speed: () -> Double? = { nil }
    private var f = [0.0, 0.0, 0.0]
    private var n = 0
    private var gRef = [0.0, 0.0, 0.0]
    private var lastV: Double?
    private var lastT = Date()
    private var refAcc = 0.0
    private var sx = 0.0, sy = 0.0
    private var tickN = 0

    private func dot(_ a: [Double], _ b: [Double]) -> Double { a[0] * b[0] + a[1] * b[1] + a[2] * b[2] }
    private func len(_ a: [Double]) -> Double { dot(a, a).squareRoot() }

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

    private func handle(_ m: CMDeviceMotion) {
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
    @StateObject private var g = GMeter()
    @State private var ratios: [Double] = UserDefaults.standard.array(forKey: "gearRatios") as? [Double] ?? []

    private var gear: Int? {
        guard let s = obd.speed, s > 8, let r = obd.values[0x0C], r > 700 else { return nil }
        let k = r / s
        if ratios.isEmpty { return nil }
        return (ratios.enumerated().min { abs($0.1 - k) < abs($1.1 - k) }?.offset).map { $0 + 1 }
    }

    private var eco: Int {
        let load = obd.values[0x04] ?? 30, rpm = obd.values[0x0C] ?? 1500, thr = obd.values[0x11] ?? 20
        var s = 100.0
        if rpm > (store.vehicle.diesel ? 2500 : 3000) { s -= (rpm - 2500) / 60 }
        if load > 70 { s -= (load - 70) * 0.8 }
        if thr > 60 { s -= (thr - 60) * 0.6 }
        return Int(max(0, min(100, s)))
    }

    private var tip: String {
        let rpm = obd.values[0x0C] ?? 0, spd = obd.speed ?? 0, load = obd.values[0x04] ?? 0
        if !obd.connected { return "Connect the adapter to get live coaching." }
        if spd < 2 && rpm > 500 { return "Idling – switch off at long stops to save fuel." }
        if rpm > (store.vehicle.diesel ? 2600 : 3200) && load < 60 { return "Shift up earlier – lower rpm saves fuel." }
        if load > 85 { return "Heavy load – ease the throttle for better economy." }
        if spd > Double(store.vehicle.speedAlert) { return "Above your speed alert – slow down." }
        if (g.x * g.x + g.y * g.y).squareRoot() > 0.3 { return "Harsh manoeuvre – smoother inputs are safer and cheaper." }
        return "Smooth driving – keep it up."
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 18) {
                    ArcGauge(value: Units.speed(obd.speed ?? 0), maxValue: Units.speedMph ? 120 : 200, unit: Units.speedLabel, color: Theme.acc)
                    ArcGauge(value: obd.values[0x0C] ?? 0, maxValue: 7000, unit: "rpm", color: Theme.cyan)
                }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                HStack(spacing: 10) {
                    StatTile(icon: "gearshape.fill", label: "Gear (learned)", value: gear.map { "\($0)" } ?? "--", color: Theme.violet)
                    StatTile(icon: "leaf.fill", label: "Eco score", value: obd.connected ? "\(eco)" : "--", color: eco >= 70 ? Theme.good : Theme.warn)
                    StatTile(icon: "gauge.with.needle", label: "Load", value: obd.values[0x04].map { String(format: "%.0f %%", $0) } ?? "--", color: Theme.orange)
                }
                HStack(spacing: 10) {
                    IconBadge(icon: "lightbulb.fill", color: Theme.warn, size: 40)
                    Text(tip.loc).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                    Spacer()
                }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16))
                SectionTitle(text: "G-meter", icon: "scope")
                ZStack {
                    ForEach([0.2, 0.4, 0.6], id: \.self) { r in Circle().stroke(Color.white.opacity(0.12)).frame(width: CGFloat(r) * 400, height: CGFloat(r) * 400) }
                    Path { p in p.move(to: CGPoint(x: 0, y: 120)); p.addLine(to: CGPoint(x: 240, y: 120)); p.move(to: CGPoint(x: 120, y: 0)); p.addLine(to: CGPoint(x: 120, y: 240)) }
                        .stroke(Color.white.opacity(0.12)).frame(width: 240, height: 240)
                    Circle().fill(Theme.acc).frame(width: 18, height: 18).offset(x: CGFloat(max(-0.6, min(0.6, g.x))) * 200, y: CGFloat(max(-0.6, min(0.6, -g.y))) * 200)
                }.frame(width: 240, height: 240).frame(maxWidth: .infinity).padding(10).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                Text(g.learned ? String(format: "Now %.2f g · peak %.2f g  (mounting learned)", (g.x * g.x + g.y * g.y).squareRoot(), g.peak) : "Learning how the phone is mounted – accelerate and brake a few times while driving.").font(.system(size: 11)).foregroundColor(Theme.dim)
                Button("Learn gears from this drive") { learnGear() }.font(.system(size: 14, weight: .semibold)).foregroundColor(Theme.acc)
                Text(Lf("Drive a short while in each gear at a steady speed and tap the button once per gear (1st first). Learned: %@ gear(s).", "\(ratios.count)")).font(.system(size: 11)).foregroundColor(Theme.dim)
                if !ratios.isEmpty { Button("Forget learned gears") { ratios = []; UserDefaults.standard.set(ratios, forKey: "gearRatios") }.font(.system(size: 12)).foregroundColor(Theme.dim) }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Smart gauges").navigationBarTitleDisplayMode(.inline)
        .onAppear { g.speed = { obd.speed ?? rec.loc.speedKmh }; g.start(); UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { g.stop(); UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func learnGear() {
        guard let s = obd.speed, s > 8, let r = obd.values[0x0C], r > 700 else { return }
        ratios.append(r / s); ratios.sort(by: >)
        UserDefaults.standard.set(ratios, forKey: "gearRatios")
    }
}

// MARK: - Map review: every speed-limit correction and reported hazard (same flow as the Android Review page)

struct MapReviewView: View {
    @ObservedObject private var road = RoadAssist.shared
    @State private var cam: MapCameraPosition = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 22.3, longitude: 70.0), span: MKCoordinateSpan(latitudeDelta: 20, longitudeDelta: 20)))
    @State private var showSaved = false
    @State private var reviewed: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "reviewedKeys") ?? [])
    @State private var pending: CLLocationCoordinate2D?
    @State private var dropSheet = false
    @State private var limitSheet = false
    @State private var editStretch: Stretch?
    @State private var removeAll = false
    @State private var note = ""

    /// A run of corrected points with the same limit, one row on the list.
    struct Stretch: Identifiable {
        let id: String
        let pts: [(Double, Double)]
        let limit: Int
        var la: Double { pts[0].0 }
        var lo: Double { pts[0].1 }
    }

    private static let kinds: [(String, String)] = [
        ("bump", "Speed breaker"), ("camera", "Speed camera"), ("pothole", "Bad road"), ("cross", "Crossing"),
        ("animal", "Animals"), ("work", "Road work"), ("accident", "Accident"), ("rail", "Level crossing")
    ]

    private func stretches() -> [Stretch] {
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

    private func look(_ la: Double, _ lo: Double, _ span: Double = 0.01) {
        cam = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: la, longitude: lo), span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)))
    }
    private func saveReviewed(_ r: Set<String>) { reviewed = r; UserDefaults.standard.set(Array(r), forKey: "reviewedKeys") }
    private func hIcon(_ k: String) -> String {
        switch k { case "camera": return "camera.fill"; case "bump": return "arrow.up.right.and.arrow.down.left"; case "cross": return "figure.walk"
        case "animal": return "pawprint.fill"; case "work": return "cone.fill"; case "rail": return "tram.fill"; default: return "exclamationmark.triangle.fill" }
    }

    var body: some View {
        let all = stretches()
        let st = showSaved ? all : all.filter { !reviewed.contains($0.id) }
        let allHz = road.myHazards
        let hz = showSaved ? allHz : allHz.filter { !reviewed.contains("h" + $0.id) }
        let savedN = all.filter { reviewed.contains($0.id) }.count + allHz.filter { reviewed.contains("h" + $0.id) }.count
        VStack(spacing: 0) {
            MapReader { proxy in
                Map(position: $cam) {
                    ForEach(st) { s in
                        Annotation("", coordinate: CLLocationCoordinate2D(latitude: s.la, longitude: s.lo)) {
                            Text("\(Int(Units.speed(Double(s.limit)).rounded()))").font(.system(size: 13, weight: .heavy)).foregroundColor(.black)
                                .frame(width: 30, height: 30).background(Color.white).clipShape(Circle()).overlay(Circle().stroke(Color.red, lineWidth: 3))
                        }
                    }
                    ForEach(hz) { h in
                        Annotation("", coordinate: CLLocationCoordinate2D(latitude: h.lat, longitude: h.lon)) {
                            Image(systemName: hIcon(h.kind)).foregroundColor(.yellow).padding(5).background(Color.black.opacity(0.7)).clipShape(Circle())
                        }
                    }
                    if let c = pending { Marker("", coordinate: c).tint(.blue) }
                }
                .gesture(LongPressGesture(minimumDuration: 0.6).sequenced(before: DragGesture(minimumDistance: 0)).onEnded { v in
                    if case .second(true, let d?) = v, let c = proxy.convert(d.location, from: .local) { pending = c; dropSheet = true }
                })
            }.frame(height: 300)
            List {
                Section {
                    Text("Long-press the map to drop a pin, then set the speed limit or report a hazard. Tap a row to find it on the map.").font(.caption).foregroundColor(.secondary)
                    Text(Lf("%@ road limits · %@ hazards", "\(st.count)", "\(hz.count)")).font(.system(size: 13, weight: .semibold))
                    if !note.isEmpty { Text(note).font(.caption).foregroundColor(Theme.good) }
                    if st.isEmpty && hz.isEmpty {
                        Text(savedN > 0 ? "Nothing to review – all your corrections are saved and stay in force. Use Show saved to see them again." : "Road limits you correct and hazards you report appear here.").foregroundColor(.secondary)
                    }
                    if !showSaved && (!st.isEmpty || !hz.isEmpty) {
                        Button("Save corrections") {
                            saveReviewed(reviewed.union(st.map { $0.id }).union(hz.map { "h" + $0.id }))
                            note = "Saved – they stay in force and are removed from this list"
                        }
                    }
                    if savedN > 0 || showSaved { Button(showSaved ? "Hide saved corrections" : Lf("Show saved (%@)", "\(savedN)")) { showSaved.toggle() } }
                }
                if !st.isEmpty {
                    Section("Road speed limits") {
                        ForEach(st) { s in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.pts.count > 1 ? "Stretch of road" : "Spot on the road").font(.system(size: 15, weight: .semibold))
                                    Text("Limit \(Int(Units.speed(Double(s.limit)).rounded())) \(Units.speedLabel) · set by you").font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Button("Correct") { editStretch = s; limitSheet = true }.buttonStyle(.borderless)
                                Button("Remove") { road.setSpan(s.pts, nil); note = "Correction removed" }.buttonStyle(.borderless).foregroundColor(.red)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { look(s.la, s.lo) }
                        }
                    }
                }
                if !hz.isEmpty {
                    Section("Hazard reports") {
                        ForEach(hz) { h in
                            HStack {
                                if let p = h.photo, let img = Receipts.load(p) { Image(uiImage: img).resizable().scaledToFill().frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 8)) }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(h.label.loc).font(.system(size: 15, weight: .semibold))
                                    Text(String(format: "%.5f, %.5f", h.lat, h.lon)).font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Button("Delete") { road.deleteMine(h.id); note = "Hazard deleted" }.buttonStyle(.borderless).foregroundColor(.red)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { look(h.lat, h.lon) }
                        }
                    }
                }
                if road.fixCount > 0 || !all.isEmpty || !allHz.isEmpty {
                    Section { Button("Remove all corrections and hazards", role: .destructive) { removeAll = true } }
                }
            }
        }
        .navigationTitle("Map review").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let s = all.first { look(s.la, s.lo, 0.2) }
            else if let h = allHz.first { look(h.lat, h.lon, 0.2) }
            else if road.lat != 0 { look(road.lat, road.lon, 0.05) }
        }
        .confirmationDialog("Drop pin here", isPresented: $dropSheet, titleVisibility: .visible) {
            Button("Set speed limit here") { editStretch = nil; limitSheet = true }
            ForEach(Self.kinds, id: \.0) { k in
                Button("Report: " + k.1) {
                    if let c = pending { road.report(k.0, k.1, at: c.latitude, c.longitude); note = "Hazard added" }
                    pending = nil
                }
            }
            Button("Cancel", role: .cancel) { pending = nil }
        }
        .sheet(isPresented: $limitSheet) {
            LimitPicker(current: editStretch?.limit, canRemove: editStretch != nil, place: "") { v in
                if let e = editStretch { road.setSpan(e.pts, v) }
                else if let c = pending {
                    if let w = road.wayNear(c.latitude, c.longitude) { road.setFix(w, v) }
                    road.setSpan([(c.latitude, c.longitude)], v)
                }
                pending = nil; editStretch = nil; limitSheet = false; note = "Saved"
            }
        }
        .alert("Remove everything listed?", isPresented: $removeAll) {
            Button("Remove all", role: .destructive) {
                road.setSpan(road.spans.map { ($0.la, $0.lo) }, nil)
                road.clearFixes()
                for h in road.myHazards { road.deleteMine(h.id) }
                saveReviewed([])
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Roads go back to the saved map limit and all your hazard reports are deleted. This cannot be undone.") }
    }
}

// MARK: - Help

struct HelpContent: View {
    private let items: [(String, String, String)] = [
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
    var body: some View {
            VStack(spacing: 10) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, i in
                    HStack(alignment: .top, spacing: 12) {
                        IconBadge(icon: i.0, color: Theme.acc, size: 40)
                        VStack(alignment: .leading, spacing: 3) { Text(i.1.loc).font(.system(size: 15, weight: .bold)).foregroundColor(.white); Text(i.2.loc).font(.system(size: 13)).foregroundColor(Theme.dim) }
                        Spacer()
                    }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
    }
}
