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

@MainActor
final class GMeter: ObservableObject {
    private let mm = CMMotionManager()
    @Published var x = 0.0
    @Published var y = 0.0
    @Published var peak = 0.0
    func start() {
        guard mm.isDeviceMotionAvailable else { return }
        mm.deviceMotionUpdateInterval = 1.0 / 20
        mm.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let self, let a = m?.userAcceleration else { return }
            self.x = self.x * 0.7 + a.x * 0.3; self.y = self.y * 0.7 + a.z * 0.3
            self.peak = max(self.peak, (self.x * self.x + self.y * self.y).squareRoot())
        }
    }
    func stop() { mm.stopDeviceMotionUpdates() }
}

struct SmartGaugesView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var store: Store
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
                Text(String(format: "Now %.2f g · peak %.2f g  (mount the phone upright, screen facing you)", (g.x * g.x + g.y * g.y).squareRoot(), g.peak)).font(.system(size: 11)).foregroundColor(Theme.dim)
                Button("Learn gears from this drive") { learnGear() }.font(.system(size: 14, weight: .semibold)).foregroundColor(Theme.acc)
                Text(Lf("Drive a short while in each gear at a steady speed and tap the button once per gear (1st first). Learned: %@ gear(s).", "\(ratios.count)")).font(.system(size: 11)).foregroundColor(Theme.dim)
                if !ratios.isEmpty { Button("Forget learned gears") { ratios = []; UserDefaults.standard.set(ratios, forKey: "gearRatios") }.font(.system(size: 12)).foregroundColor(Theme.dim) }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Smart gauges").navigationBarTitleDisplayMode(.inline)
        .onAppear { g.start(); UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { g.stop(); UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func learnGear() {
        guard let s = obd.speed, s > 8, let r = obd.values[0x0C], r > 700 else { return }
        ratios.append(r / s); ratios.sort(by: >)
        UserDefaults.standard.set(ratios, forKey: "gearRatios")
    }
}

// MARK: - Map review: every speed-limit correction and reported hazard

struct MapReviewView: View {
    @ObservedObject private var road = RoadAssist.shared
    @State private var cam: MapCameraPosition = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 20.6, longitude: 78.9), span: MKCoordinateSpan(latitudeDelta: 20, longitudeDelta: 20)))

    var body: some View {
        let hz = road.myHazards
        VStack(spacing: 0) {
            Map(position: $cam) {
                ForEach(hz) { h in
                    Annotation("", coordinate: CLLocationCoordinate2D(latitude: h.lat, longitude: h.lon)) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.yellow).padding(5).background(Color.black.opacity(0.7)).clipShape(Circle())
                    }
                }
            }.frame(height: 280)
            List {
                Section(Lf("Hazards you reported (%@)", "\(hz.count)")) {
                    if hz.isEmpty { Text("None yet – report hazards from Road assistant, Drive vision or by voice.").foregroundColor(.secondary) }
                    ForEach(hz) { h in
                        HStack {
                            if let p = h.photo, let img = Receipts.load(p) { Image(uiImage: img).resizable().scaledToFill().frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 8)) }
                            VStack(alignment: .leading) { Text(h.label.loc).bold(); Text(String(format: "%.5f, %.5f", h.lat, h.lon)).font(.caption).foregroundColor(.secondary) }
                        }
                        .onTapGesture { cam = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: h.lat, longitude: h.lon), span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01))) }
                    }.onDelete { idx in for i in idx { road.deleteMine(hz[i].id) } }
                }
                Section(Lf("Speed limits you set (%@)", "\(road.fixCount)")) {
                    if road.fixCount == 0 { Text("None yet – tap the limit sign in Road assistant to correct a road's limit.").foregroundColor(.secondary) }
                    else { Button("Remove all my speed-limit corrections", role: .destructive) { road.clearFixes() } }
                }
            }
        }
        .navigationTitle("Map review").navigationBarTitleDisplayMode(.inline)
        .onAppear { if let h = hz.first { cam = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: h.lat, longitude: h.lon), span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2))) } }
    }
}

// MARK: - Help

struct HelpView: View {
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
        ScrollView {
            VStack(spacing: 10) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, i in
                    HStack(alignment: .top, spacing: 12) {
                        IconBadge(icon: i.0, color: Theme.acc, size: 40)
                        VStack(alignment: .leading, spacing: 3) { Text(i.1.loc).font(.system(size: 15, weight: .bold)).foregroundColor(.white); Text(i.2.loc).font(.system(size: 13)).foregroundColor(Theme.dim) }
                        Spacer()
                    }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Help").navigationBarTitleDisplayMode(.inline)
    }
}
