// ═══════════════════════════════════════════════════════════
// FILE: LiveView.swift
// WHAT: Live data page: summary card, category chips, reading cards, collapsible
//        graph/analysis/log/record.
// DEBUG: allEntries() lists cards (real PIDs plus calc: entries such as fuel, economy, soot,
//        regeneration, total trim); category() decides the tab; updateSoot() is the diesel soot
//        estimate.
// ═══════════════════════════════════════════════════════════

import SwiftUI
import Charts
import UIKit

func levelColor(_ l: Int) -> Color { l == 0 ? Theme.good : l == 1 ? Theme.warn : Theme.bad }

struct SparkLine: View {
    let data: [Double]
    let color: Color
}

/// Range bar: grey track, amber "watch" band, green normal band and the current value marker.
struct LSpecBar: View {
    let spec: LSpec
    let value: Double?
    let level: Int
    var tall = false
    func px(_ v: Double, _ w: CGFloat) -> CGFloat {
        let span = max(spec.barMax - spec.barMin, 0.0001)
        return CGFloat(min(max((v - spec.barMin) / span, 0), 1)) * w
    }
}

/// Half-circle dial: the ring is drawn in the reading's own zones (red, amber, green, amber, red) and the part up to the
/// value is bright. A reading with no known normal range is scaled to what it did over the last minutes, in one neutral colour.
struct DialGauge: View {
    let spec: LSpec?
    let value: Double?
    let level: Int
    let data: [Double]
    let accent: Color
    let text: String
    let unit: String
    let valueColor: Color

    /// Scale (min, max), zones as (from, to, colour) and the value to point at.
    func layout() -> (Double, Double, [(Double, Double, Color)], Double?) {
        if let s = spec, s.barMax > s.barMin {
            return (s.barMin, s.barMax, [(s.barMin, s.wLo, Theme.bad), (s.wLo, s.lo, Theme.warn), (s.lo, s.hi, Theme.good),
                                         (s.hi, s.wHi, Theme.warn), (s.wHi, s.barMax, Theme.bad)], value)
        }
        var lo = data.min() ?? 0, hi = data.max() ?? 1
        if hi - lo < 1e-6 {                                  // it has not moved (or is text): only the neutral track, no marker
            let pad = max(1, abs(lo) * 0.1); lo -= pad; hi += pad
            return (lo, hi, [(lo, hi, accent)], nil)
        }
        return (lo, hi, [(lo, hi, accent)], data.last)
    }

}

struct LiveEntry: Identifiable, Equatable {
    let key: String
    let name: String
    let unit: String
    let cat: String
    let pid: Int?
    var id: String { key }
    var specPid: Int? { pid ?? (key == "calc:batt" ? SpecEngine.BATT : key == "calc:soot" ? SpecEngine.SOOT : nil) }
}

struct LiveView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var store: Store

    @State var cat = "All"
    @State var pid1 = "p12"
    @State var pid2: String?
    @State var hist: [String: [Double]] = [:]
    @State var info: LiveEntry?
    @State var share: PDFItem?
    @State var msg: String?
    @State var tick = 0
    @State var lastSpeed: (Double, Date)?
    @State var accG = 0.0
    @AppStorage("livePins") var pinsRaw = ""
    @AppStorage("liveSortIssues") var sortIssues = true   // default must match the Android app
    /// How the readings are drawn: cards, dials, list, tiles or words (same names and default as the Android app).
    @AppStorage("liveStyle") var style = "cards"
    static let styles = [("cards", "Cards"), ("dials", "Dials"), ("list", "List"), ("tiles", "Tiles"), ("words", "Words")]

    var dieselCar: Bool { store.vehicle.diesel }
    var cats: [String] { ["Issues", "Pinned", "All"] + (dieselCar ? ["Diesel"] : []) + ["Engine", "Fuel", "Air", "Temp", "Electrical", "Emission", "Custom"] }
    var groups: [String] { (dieselCar ? ["Diesel"] : []) + ["Engine", "Fuel", "Air", "Temp", "Electrical", "Emission", "Custom"] }
    @State var sootEst: Double?
    @State var open: Set<String> = []

    /// Cards and dials sit two to a row, tiles three, list and words one per row.
    var gridCols: [GridItem] {
        let n = style == "tiles" ? 3 : (style == "list" || style == "words") ? 1 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 10), count: n)
    }

    var pins: Set<String> { Set(pinsRaw.split(separator: ",").map(String.init)) }
    func setPin(_ k: String, _ on: Bool) {
        var s = pins
        if on { s.insert(k) } else { s.remove(k) }
        pinsRaw = s.sorted().joined(separator: ",")
    }

    func category(_ p: Int) -> String {
        switch p {
        case 0x05, 0x5C, 0x3C, 0x3D, 0x3E, 0x3F: return "Temp"
        case 0x0F, 0x10, 0x0B, 0x33, 0x46, 0x68, 0x6B: return "Air"
        case 0x42, 0x43, 0x4D, 0x4E: return "Electrical"
        case 0x03, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x22, 0x23, 0x2F, 0x51, 0x52, 0x5E, 0x2D: return "Fuel"
        case 0x78, 0x79, 0x7A, 0x7C, 0x83: return dieselCar ? "Diesel" : "Emission"
        case 0x13...0x1B, 0x24...0x2B, 0x34...0x3B, 0x2C, 0x2E: return "Emission"
        default: return "Engine"
        }
    }
    func catIcon(_ c: String) -> String {
        switch c {
        case "Fuel": return "fuelpump.fill"; case "Air": return "wind"; case "Temp": return "thermometer.medium"; case "Electrical": return "battery.100"
        case "Emission": return "leaf.fill"; case "Diesel": return "smoke.fill"; case "Custom": return "chevron.left.forwardslash.chevron.right"; case "Pinned": return "pin.fill"; default: return "engine.combustion.fill"
        }
    }

    // MARK: entries and values

    func allEntries() -> [LiveEntry] {
        var l: [LiveEntry] = [
            LiveEntry(key: "calc:fuel", name: "Fuel rate", unit: "L/h", cat: "Fuel", pid: nil),
            LiveEntry(key: "calc:econ", name: "Instant economy", unit: "km/L", cat: "Fuel", pid: nil),
            LiveEntry(key: "calc:acc", name: "Acceleration", unit: "g", cat: "Engine", pid: nil),
            LiveEntry(key: "calc:batt", name: "Battery (pin 16)", unit: "V", cat: "Electrical", pid: nil),
        ]
        if dieselCar {
            l.append(LiveEntry(key: "calc:soot", name: "Soot load (estimate)", unit: "%", cat: "Diesel", pid: nil))
            l.append(LiveEntry(key: "calc:regen", name: "DPF regeneration", unit: "", cat: "Diesel", pid: nil))
        } else if obd.supported.contains(0x06) && obd.supported.contains(0x07) {
            l.append(LiveEntry(key: "calc:trim", name: "Total fuel trim (B1)", unit: "%", cat: "Fuel", pid: nil))
        }
        for p in obd.supported.sorted() where !Pids.isBitmap(p) {
            let d = Pids.byId[p]
            l.append(LiveEntry(key: "p\(p)", name: d?.name ?? Pids.nameOf(p), unit: d?.unit ?? "", cat: category(Int(p)), pid: Int(p)))
        }
        return l
    }

    func entry(_ k: String) -> LiveEntry? { allEntries().first { $0.key == k } }

    func fuelRate() -> Double? { obd.values[0x5E] ?? FuelMath.rateLph(obd.values, store.vehicle) }
    func econNow() -> Double? {
        guard let r = fuelRate(), r > 0.05, let s = obd.speed, s > 3 else { return nil }
        return s / r
    }

    func raw(_ e: LiveEntry) -> Double? {
        if let p = e.pid { return obd.values[UInt8(p)] }
        switch e.key {
        case "calc:batt": return obd.batteryV
        case "calc:fuel": return fuelRate()
        case "calc:econ": return econNow()
        case "calc:acc": return accG
        case "calc:soot": return sootEst
        case "calc:regen": return regenActive().map { $0 ? 1 : 0 }
        case "calc:trim": if let a = obd.values[0x06], let b = obd.values[0x07] { return a + b } else { return nil }
        default: return nil
        }
    }

    /// DPF regeneration shows as a very hot filter inlet / exhaust; nil when the car reports neither temperature.
    func regenActive() -> Bool? {
        if let t = obd.values[0x7C] { return t > 500 }
        if let t = obd.values[0x78] { return t > 600 }
        return nil
    }

    /// Soot estimate from the pressure drop across the filter per unit of air flow (clean about 0.02, full about 0.20 kPa per g/s).
    /// Only updated while the engine breathes enough air for the figure to mean something; smoothed.
    func updateSoot() {
        guard dieselCar, let dp = obd.values[0x7A], let maf = obd.values[0x10], maf >= 8, (obd.values[0x0C] ?? 0) > 1200 else { return }
        let x = min(max((dp / maf - 0.02) / 0.18, 0), 1) * 100
        sootEst = sootEst.map { $0 * 0.9 + x * 0.1 } ?? x
    }

    func text(_ e: LiveEntry) -> String {
        if let p = e.pid {
            if let t = obd.texts[UInt8(p)] { return t }
            guard let v = obd.values[UInt8(p)] else { return "…" }
            let dec = Pids.byId[UInt8(p)]?.decimals ?? 1
            return String(format: "%.\(dec)f", SpecEngine.conv(e.unit, v).0)
        }
        switch e.key {
        case "calc:fuel": return fuelRate().map { String(format: "%.2f", $0) } ?? "--"
        case "calc:econ": return econNow().map { String(format: "%.1f", $0) } ?? "--"
        case "calc:acc": return String(format: "%+.2f", accG)
        case "calc:batt": return obd.batteryV.map { String(format: "%.2f", $0) } ?? "--"
        case "calc:soot": return sootEst.map { String(format: "%.0f", $0) } ?? "--"
        case "calc:regen": return regenActive().map { $0 ? "Active".loc : "Idle".loc } ?? "--"
        case "calc:trim": return raw(e).map { String(format: "%+.1f", $0) } ?? "--"
        default: return "…"
        }
    }

    func unitLabel(_ e: LiveEntry) -> String { SpecEngine.conv(e.unit, 0).1 }

    func st(_ e: LiveEntry, _ c: SpecCtx) -> LStatus? {
        guard let sp = e.specPid, let v = raw(e) else { return nil }
        return SpecEngine.status(sp, v, c)
    }

    func series(_ e: LiveEntry) -> [Double] { (hist[e.key] ?? []).map { SpecEngine.conv(e.unit, $0).0 } }

    func shown(_ c: SpecCtx) -> [LiveEntry] {
        let all = allEntries()
        let pn = pins
        var l: [LiveEntry]
        switch cat {
        case "Issues": l = all.filter { (st($0, c)?.level ?? 0) >= 1 }
        case "Pinned": l = all.filter { pn.contains($0.key) }
        case "All": l = all
        default: l = all.filter { $0.cat == cat }
        }
        if sortIssues { l = l.sorted { (st($0, c)?.level ?? 0) > (st($1, c)?.level ?? 0) } }
        return l
    }

    func addHistory() {
        var h = hist
        func push(_ k: String, _ v: Double) { var a = h[k] ?? []; a.append(v); if a.count > 120 { a.removeFirst(a.count - 120) }; h[k] = a }
        for (k, v) in obd.values { push("p\(k)", v) }
        if let s = obd.speed {
            let now = Date()
            if case let (ls, lt)? = lastSpeed, now.timeIntervalSince(lt) > 0.2 { accG = (s - ls) / 3.6 / now.timeIntervalSince(lt) / 9.81; lastSpeed = (s, now) }
            else if lastSpeed == nil { lastSpeed = (s, now) }
        }
        if let r = fuelRate() { push("calc:fuel", r) }
        if let e = econNow() { push("calc:econ", e) }
        push("calc:acc", accG)
        updateSoot()
        if let s = sootEst { push("calc:soot", s) }
        if let t = raw(LiveEntry(key: "calc:trim", name: "", unit: "", cat: "", pid: nil)) { push("calc:trim", t) }
        if let b = obd.batteryV { push("calc:batt", b) }
        hist = h
        tick += 1
    }

    // MARK: body

    // MARK: summary

    func contextLabel(_ c: SpecCtx) -> String {
        if !c.running { return "Engine off" }
        if c.idle { return c.warm ? "Idling, warm" : "Idling, warming up" }
        return c.warm ? "Driving, warm" : "Driving, warming up"
    }

    func healthTitle(_ h: SpecEngine.Health) -> String {
        if h.out > 0 { return "\(h.out) reading" + (h.out == 1 ? "" : "s") + " out of spec" }
        if h.watch > 0 { return "\(h.watch) reading" + (h.watch == 1 ? "" : "s") + " to watch" }
        return "All readings in range"
    }

    // MARK: readings

    func emptyText() -> String {
        if cat == "Issues" { return "No readings outside the typical range. 👍" }
        if cat == "Pinned" { return "Nothing pinned yet. Open a reading's ⓘ sheet and tap Pin." }
        return "No readings in this group yet."
    }

    func groupLevel(_ l: [LiveEntry], _ c: SpecCtx) -> Int {
        l.map { e -> Int in
            guard let s = st(e, c), s.label != "Warming up" else { return 0 }
            return s.level
        }.max() ?? 0
    }

    func trend(_ d: [Double]) -> (String, Color) {
        guard d.count >= 12 else { return ("", Theme.dim) }
        let recent = d.suffix(6).reduce(0, +) / 6
        let prev = d.dropLast(6).suffix(6).reduce(0, +) / 6
        let rng = max((d.max() ?? 0) - (d.min() ?? 0), 1e-6)
        let dl = (recent - prev) / rng
        if dl > 0.08 { return ("▲", Theme.warn) }
        if dl < -0.08 { return ("▼", Theme.cyan) }
        return ("▬", Theme.dim)
    }

    // MARK: other ways to show a reading (dials, list, tiles, words)

    func isBad(_ s: LStatus?) -> Bool { s != nil && s!.level >= 1 && s!.label != "Warming up" }

    /// Plain-language version of the status label.
    func verdict(_ s: LStatus?) -> String {
        guard let s = s else { return "" }
        switch s.label {
        case "OK": return "normal"
        case "Low": return "a little low"
        case "High": return "a little high"
        case "Out of spec ↓": return "too low"
        case "Out of spec ↑": return "too high"
        case "Off your norm": return s.dir > 0 ? "higher than usual for your car" : "lower than usual for your car"
        case "Warming up": return "still warming up"
        case "MIL ON": return "check-engine lamp is ON"
        case "Fuel system fault": return "fuel system fault"
        case "Still open loop": return "still in open loop"
        default: return s.label
        }
    }

    // MARK: graphs

    func sd(_ d: [Double]) -> Double {
        let m = d.reduce(0, +) / Double(max(d.count, 1))
        return (d.reduce(0.0) { $0 + ($1 - m) * ($1 - m) } / Double(max(d.count, 1))).squareRoot()
    }

    // MARK: more analysis

    struct Insight: Identifiable { let id = UUID(); let icon: String; let status: Int; let title: String; let body: String }

    func insights() -> [Insight] {
        var out: [Insight] = []
        let v = obd.values
        let veh = store.vehicle
        if let sd = obd.idleRpmStdDev() {
            out.append(Insight(icon: "engine.combustion.fill", status: sd < 40 ? 0 : (sd < 90 ? 1 : 2), title: String(format: "Idle stability ±%.0f rpm", sd),
                               body: sd < 40 ? "Smooth idle" : "Unsteady idle – check plugs, throttle body, vacuum leaks"))
        }
        if let rpm = v[0x0C], rpm > 500, let maf = v[0x10], veh.dispL > 0 {
            let ve: Double = maf * 120 / rpm / (veh.dispL * 1.184) * 100
            out.append(Insight(icon: "wind", status: 0, title: String(format: "Volumetric efficiency ≈ %.0f %%", ve), body: String(format: "Air %.1f g/s at %.0f rpm", maf, rpm)))
        }
        if let iat = v[0x0F], let amb = v[0x46] {
            let d: Double = Units.tempF ? (iat - amb) * 1.8 : iat - amb
            out.append(Insight(icon: "wind", status: 0, title: "Intake air " + SpecEngine.fmt(0x0F, iat), body: String(format: "%.0f° above ambient", d)))
        }
        if let load = v[0x04], let thr = v[0x11] {
            out.append(Insight(icon: "gauge.medium", status: 0, title: String(format: "Load %.0f %% · throttle %.0f %%", load, thr), body: "Engine demand"))
        }
        let n = obd.supported.filter { !Pids.isBitmap($0) }.count
        let ups: Double = obd.cycleMs > 0 ? 1000 / Double(obd.cycleMs) : 0
        out.append(Insight(icon: "timer", status: obd.cycleMs > 0 && obd.cycleMs <= 400 ? 0 : 1, title: Lf("Refresh %@ ms", "\(obd.cycleMs)"), body: Lf("%@ updates/s · %@ signals", String(format: "%.1f", ups), "\(n)")))
        return out
    }

    // MARK: record & share

    func save(_ name: String, _ d: Data) -> URL? {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        return (try? d.write(to: u)) != nil ? u : nil
    }

    func toggleRecord() {
        if !SpecEngine.recording {
            guard obd.connected else { msg = "Connect to the car first"; return }
            SpecEngine.startRecording(obd)
            msg = "Recording one row per second. Tap again to stop and save."
        } else {
            guard let csv = SpecEngine.stopRecording() else { msg = "Nothing was recorded"; return }
            if let u = save("carobd_live_" + Date().text("yyyyMMdd_HHmmss") + ".csv", Data(csv.utf8)) { share = PDFItem(url: u) }
        }
    }

    func rows() -> [(String, String, String, String)] {
        let c = SpecEngine.ctx(obd)
        var out: [(String, String, String, String)] = []
        for (p, v) in obd.values.sorted(by: { $0.key < $1.key }) {
            let pid = Int(p)
            let s = SpecEngine.status(pid, v, c)
            let rg = SpecEngine.specFor(pid, c).map { SpecEngine.rangeText(pid, $0) } ?? ""
            out.append((Pids.nameOf(p), obd.texts[p] ?? SpecEngine.fmt(pid, v), s?.label ?? "", rg))
        }
        return out
    }

    func snapshot() {
        var s = "pid,name,value,unit,status,normal range\n"
        let c = SpecEngine.ctx(obd)
        for (p, v) in obd.values.sorted(by: { $0.key < $1.key }) {
            let pid = Int(p)
            let st = SpecEngine.status(pid, v, c)
            let rg = SpecEngine.specFor(pid, c).map { SpecEngine.rangeText(pid, $0) } ?? ""
            s += String(format: "%02X,\"%@\",%.3f,%@,%@,\"%@\"\n", p, Pids.nameOf(p), v, Pids.byId[p]?.unit ?? "", st?.label ?? "", rg)
        }
        s += "\n# Dr. Vittu OBDII Pro – software developed by Dilip Kumar TD\n"
        if let u = save("carobd_snapshot_" + Date().text("yyyyMMdd_HHmmss") + ".csv", Data(s.utf8)) { share = PDFItem(url: u) }
    }

    func report() {
        guard obd.connected, !obd.values.isEmpty else { msg = "Connect to the car first"; return }
        let r = rows()
        let W: CGFloat = 595, H: CGFloat = 842, m: CGFloat = 36
        let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: W, height: H)).pdfData { ctx in
            var y: CGFloat = 0
            func page() { ctx.beginPage(); y = m }
            func draw(_ s: String, _ x: CGFloat, _ w: CGFloat, _ size: CGFloat, _ bold: Bool = false, _ col: UIColor = .black) {
                let f = bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size)
                (s as NSString).draw(in: CGRect(x: x, y: y, width: w, height: size * 2.6), withAttributes: [.font: f, .foregroundColor: col])
            }
            page()
            draw("Live data report", m, W - 2 * m, 20, true); y += 30
            draw(store.vehicle.name + " · " + Date().text("dd MMM yyyy HH:mm") + " · " + obd.adapterName, m, W - 2 * m, 11, false, .darkGray); y += 22
            let h = SpecEngine.health(SpecEngine.ctx(obd))
            draw("\(h.ok) OK · \(h.watch) to watch · \(h.out) out of spec", m, W - 2 * m, 12, true); y += 24
            draw("Reading", m, 200, 10, true); draw("Value", m + 205, 110, 10, true); draw("Status", m + 320, 80, 10, true); draw("Normal range", m + 405, W - m - 405 - m, 10, true); y += 16
            for row in r {
                if y > H - m - 20 { page() }
                let col: UIColor = row.2.hasPrefix("Out") ? .systemRed : ((row.2 == "OK" || row.2.isEmpty || row.2 == "Warming up") ? .black : .systemOrange)
                draw(row.0, m, 200, 9.5); draw(row.1, m + 205, 110, 9.5); draw(row.2, m + 320, 80, 9.5, false, col); draw(row.3, m + 405, W - m - 405 - m, 8.5, false, .darkGray)
                y += 16
            }
            y += 10
            if y > H - m - 30 { page() }
            draw("Ranges are typical values for a healthy car, not factory data for one model. Dr. Vittu OBDII Pro – software developed by Dilip Kumar TD", m, W - 2 * m, 8.5, false, .gray)
        }
        if let u = save("carobd_live_report_" + Date().text("yyyyMMdd_HHmmss") + ".pdf", pdf) { share = PDFItem(url: u) }
    }

    // MARK: info sheet

    func statTriple(_ e: LiveEntry, _ data: [Double]) -> (Double, Double, Double)? {
        if let p = e.pid, let s = SpecEngine.statOf(p) {
            return (SpecEngine.conv(e.unit, s.0).0, SpecEngine.conv(e.unit, s.1).0, SpecEngine.conv(e.unit, s.2).0)
        }
        guard !data.isEmpty else { return nil }
        return (data.min() ?? 0, data.reduce(0, +) / Double(data.count), data.max() ?? 0)
    }

    func baseText(_ p: Int, _ c: SpecCtx) -> String {
        if let b = SpecEngine.baseline(p, c) {
            return "Your car's usual: " + SpecEngine.fmt(p, b.mean) + " (±" + SpecEngine.fmt(p, b.sd) + ") from \(b.n) samples"
        }
        return "Learning your car's normal for this reading. It needs about \(SpecEngine.BASE_READY) samples in the right conditions (warm engine, idle or steady driving)."
    }

    func sourceLine(_ e: LiveEntry) -> String {
        let a: String = e.pid.map { String(format: "PID 0x%02X · Mode 01 · direct ECU value", $0) } ?? "Calculated by the app"
        let b: String = obd.cycleMs > 0 ? String(format: " · refreshed about every %.1f s", Double(obd.cycleMs) / 1000) : ""
        return a + b
    }
}
