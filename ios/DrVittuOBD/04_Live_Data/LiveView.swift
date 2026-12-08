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
    var body: some View {
        GeometryReader { g in
            Path { p in
                let lo = data.min() ?? 0
                let span = max((data.max() ?? 1) - lo, 0.0001)
                for (i, v) in data.enumerated() {
                    let x = g.size.width * CGFloat(i) / CGFloat(max(data.count - 1, 1))
                    let y = g.size.height * (1 - CGFloat((v - lo) / span))
                    if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                }
            }.stroke(color, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }.frame(height: 22)
    }
}

/// Range bar: grey track, amber "watch" band, green normal band and the current value marker.
struct LSpecBar: View {
    let spec: LSpec
    let value: Double?
    let level: Int
    var tall = false
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Rectangle().fill(Theme.warn.opacity(0.25)).frame(width: max(px(spec.wHi, g.size.width) - px(spec.wLo, g.size.width), 2)).offset(x: px(spec.wLo, g.size.width))
                Rectangle().fill(Theme.good.opacity(0.45)).frame(width: max(px(spec.hi, g.size.width) - px(spec.lo, g.size.width), 2)).offset(x: px(spec.lo, g.size.width))
                if let v = value {
                    Circle().fill(levelColor(level)).frame(width: tall ? 14 : 9, height: tall ? 14 : 9).offset(x: px(v, g.size.width) - (tall ? 7 : 4.5))
                }
            }.clipShape(Capsule())
        }.frame(height: tall ? 14 : 9)
    }
    private func px(_ v: Double, _ w: CGFloat) -> CGFloat {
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
    private func layout() -> (Double, Double, [(Double, Double, Color)], Double?) {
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

    /// One piece of the ring; 0 is the left end, 1 the right end of the half circle.
    private func piece(_ from: Double, _ to: Double, _ col: Color, rad: CGFloat, stroke: CGFloat, cx: CGFloat, cy: CGFloat) -> some View {
        Circle().trim(from: 0.5 + 0.5 * from, to: 0.5 + 0.5 * to)
            .stroke(col, style: StrokeStyle(lineWidth: stroke, lineCap: .butt))
            .frame(width: rad * 2, height: rad * 2)
            .position(x: cx, y: cy)
    }

    var body: some View {
        GeometryReader { g in
            let stroke: CGFloat = 9
            let cx = g.size.width / 2
            let cy = g.size.height - 20                      // centre of the half circle; the value text sits just above it
            let r = min(g.size.width / 2 - 6, cy - 4)
            let rad = r - stroke / 2                         // radius of the ring's centre line
            let (mn, mx, zones, v) = layout()
            let f: (Double) -> Double = { min(max(($0 - mn) / (mx - mn), 0), 1) }
            let fv: Double? = v.map { f($0) }
            // zones as 0...1 positions on the half circle; a "must be 0" normal band has no width, so it gets a small tick
            let fz: [(Double, Double, Color)] = zones.map { z in
                var a = f(z.0), b = f(z.1)
                if z.2 == Theme.good && b - a < 0.01 { a = max(0, a - 0.0083); b = min(1, b + 0.0083) }
                return (a, b, z.2)
            }
            ZStack {
                ForEach(0..<fz.count, id: \.self) { i in
                    let z = fz[i]
                    if z.1 > z.0 {
                        piece(z.0, z.1, z.2.opacity(0.28), rad: rad, stroke: stroke, cx: cx, cy: cy)                                  // dim track: the whole zone
                        if let fv = fv, fv > z.0 { piece(z.0, min(z.1, fv), z.2.opacity(0.92), rad: rad, stroke: stroke, cx: cx, cy: cy) }   // bright: up to the value
                    }
                }
                if let fv = fv {                              // marker on the ring, same look as the range bar
                    let ang = Double.pi * (1 + fv)
                    let mp = CGPoint(x: cx + rad * CGFloat(cos(ang)), y: cy + rad * CGFloat(sin(ang)))
                    Circle().fill(Color.white).frame(width: 12.4, height: 12.4).position(mp)
                    Circle().fill(spec == nil ? accent : levelColor(level)).frame(width: 7.2, height: 7.2).position(mp)
                }
                Text(text).font(.system(size: 21, weight: .bold)).foregroundColor(valueColor).lineLimit(1).minimumScaleFactor(0.45)
                    .frame(width: r * 1.45).position(x: cx, y: cy - 12)
                Text(unit).font(.system(size: 11)).foregroundColor(Theme.dim).lineLimit(1).position(x: cx, y: cy + 8)
            }
        }.frame(height: 86)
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

    @State private var cat = "All"
    @State private var pid1 = "p12"
    @State private var pid2: String?
    @State private var hist: [String: [Double]] = [:]
    @State private var info: LiveEntry?
    @State private var share: PDFItem?
    @State private var msg: String?
    @State private var tick = 0
    @State private var lastSpeed: (Double, Date)?
    @State private var accG = 0.0
    @AppStorage("livePins") private var pinsRaw = ""
    @AppStorage("liveSortIssues") private var sortIssues = true   // default must match the Android app
    /// How the readings are drawn: cards, dials, list, tiles or words (same names and default as the Android app).
    @AppStorage("liveStyle") private var style = "cards"
    private static let styles = [("cards", "Cards"), ("dials", "Dials"), ("list", "List"), ("tiles", "Tiles"), ("words", "Words")]

    private var dieselCar: Bool { store.vehicle.diesel }
    private var cats: [String] { ["Issues", "Pinned", "All"] + (dieselCar ? ["Diesel"] : []) + ["Engine", "Fuel", "Air", "Temp", "Electrical", "Emission", "Custom"] }
    private var groups: [String] { (dieselCar ? ["Diesel"] : []) + ["Engine", "Fuel", "Air", "Temp", "Electrical", "Emission", "Custom"] }
    @State private var sootEst: Double?
    @State private var open: Set<String> = []

    /// A collapsed section: one tappable row, content only when opened.
    @ViewBuilder private func fold<C: View>(_ k: String, _ title: String, _ icon: String, @ViewBuilder _ content: () -> C) -> some View {
        let on = open.contains(k)
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.easeInOut(duration: 0.2)) { if on { open.remove(k) } else { open.insert(k) } } } label: {
                HStack(spacing: 10) {
                    Image(systemName: icon).foregroundColor(Theme.acc).frame(width: 22)
                    Text(title.loc).font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                    Spacer()
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold)).foregroundColor(Theme.dim).rotationEffect(.degrees(on ? 180 : 0))
                }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }.buttonStyle(.plain)
            if on { content() }
        }
    }
    /// Cards and dials sit two to a row, tiles three, list and words one per row.
    private var gridCols: [GridItem] {
        let n = style == "tiles" ? 3 : (style == "list" || style == "words") ? 1 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 10), count: n)
    }

    private var pins: Set<String> { Set(pinsRaw.split(separator: ",").map(String.init)) }
    private func setPin(_ k: String, _ on: Bool) {
        var s = pins
        if on { s.insert(k) } else { s.remove(k) }
        pinsRaw = s.sorted().joined(separator: ",")
    }

    private func category(_ p: Int) -> String {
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
    private func catColor(_ c: String) -> Color {
        switch c {
        case "Fuel": return Theme.orange; case "Air": return Theme.cyan; case "Temp": return Theme.bad; case "Electrical": return Theme.warn
        case "Emission": return Theme.good; case "Diesel": return Theme.warn; case "Custom": return Theme.pink; default: return Theme.acc
        }
    }
    private func catIcon(_ c: String) -> String {
        switch c {
        case "Fuel": return "fuelpump.fill"; case "Air": return "wind"; case "Temp": return "thermometer.medium"; case "Electrical": return "battery.100"
        case "Emission": return "leaf.fill"; case "Diesel": return "smoke.fill"; case "Custom": return "chevron.left.forwardslash.chevron.right"; case "Pinned": return "pin.fill"; default: return "engine.combustion.fill"
        }
    }

    // MARK: entries and values

    private func allEntries() -> [LiveEntry] {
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

    private func entry(_ k: String) -> LiveEntry? { allEntries().first { $0.key == k } }

    private func fuelRate() -> Double? { obd.values[0x5E] ?? FuelMath.rateLph(obd.values, store.vehicle) }
    private func econNow() -> Double? {
        guard let r = fuelRate(), r > 0.05, let s = obd.speed, s > 3 else { return nil }
        return s / r
    }

    private func raw(_ e: LiveEntry) -> Double? {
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
    private func regenActive() -> Bool? {
        if let t = obd.values[0x7C] { return t > 500 }
        if let t = obd.values[0x78] { return t > 600 }
        return nil
    }

    /// Soot estimate from the pressure drop across the filter per unit of air flow (clean about 0.02, full about 0.20 kPa per g/s).
    /// Only updated while the engine breathes enough air for the figure to mean something; smoothed.
    private func updateSoot() {
        guard dieselCar, let dp = obd.values[0x7A], let maf = obd.values[0x10], maf >= 8, (obd.values[0x0C] ?? 0) > 1200 else { return }
        let x = min(max((dp / maf - 0.02) / 0.18, 0), 1) * 100
        sootEst = sootEst.map { $0 * 0.9 + x * 0.1 } ?? x
    }

    private func text(_ e: LiveEntry) -> String {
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

    private func unitLabel(_ e: LiveEntry) -> String { SpecEngine.conv(e.unit, 0).1 }

    private func st(_ e: LiveEntry, _ c: SpecCtx) -> LStatus? {
        guard let sp = e.specPid, let v = raw(e) else { return nil }
        return SpecEngine.status(sp, v, c)
    }

    private func series(_ e: LiveEntry) -> [Double] { (hist[e.key] ?? []).map { SpecEngine.conv(e.unit, $0).0 } }

    private func shown(_ c: SpecCtx) -> [LiveEntry] {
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

    private func addHistory() {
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

    var body: some View {
        let c = SpecEngine.ctx(obd)
        let list = shown(c)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                summary(c)
                catBar(c)
                styleBar
                readings(list, c)
                fold("suggest", "AI suggestions", "shield.fill") { suggestionsView(c) }
                fold("graph", "Graph", "chart.xyaxis.line") { graphs }
                fold("more", "More analysis", "waveform.path.ecg") { insightsView }
                fold("log", "Out-of-spec log", "flag.fill") { eventLog }
                fold("rec", "Record & share", "square.and.arrow.down") { recordButtons }
                Text(Lf("%@ signals · %@ ms cycle · ranges are typical values, not factory data", "\(obd.supported.filter { !Pids.isBitmap($0) }.count)", "\(obd.cycleMs)")).font(.system(size: 11)).foregroundColor(Theme.dim).padding(.top, 4)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Live data").navigationBarTitleDisplayMode(.inline)
        .onReceive(obd.$values) { _ in addHistory() }
        .sheet(item: $info) { e in infoSheet(e) }
        .sheet(item: $share) { ShareSheet(items: [$0.url]) }
        .alert(msg ?? "", isPresented: Binding(get: { msg != nil }, set: { if !$0 { msg = nil } })) { Button("OK", role: .cancel) {} }
    }

    // MARK: summary

    private func contextLabel(_ c: SpecCtx) -> String {
        if !c.running { return "Engine off" }
        if c.idle { return c.warm ? "Idling, warm" : "Idling, warming up" }
        return c.warm ? "Driving, warm" : "Driving, warming up"
    }

    private func healthTitle(_ h: SpecEngine.Health) -> String {
        if h.out > 0 { return "\(h.out) reading" + (h.out == 1 ? "" : "s") + " out of spec" }
        if h.watch > 0 { return "\(h.watch) reading" + (h.watch == 1 ? "" : "s") + " to watch" }
        return "All readings in range"
    }


    @ViewBuilder private func summary(_ c: SpecCtx) -> some View {
        if !obd.connected || c.v.isEmpty {
            HStack(spacing: 12) {
                IconBadge(icon: "powerplug.fill", color: Theme.dim, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Waiting for live data").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                    Text("Connect to the car to see readings checked against their normal range").font(.system(size: 12)).foregroundColor(Theme.dim)
                }
                Spacer()
            }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        } else {
            let h = SpecEngine.health(c)
            let lvl = h.out > 0 ? 2 : (h.watch > 0 ? 1 : 0)
            let col = levelColor(lvl)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    IconBadge(icon: lvl == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill", color: col, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(healthTitle(h)).font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                        Text(contextLabel(c).loc + " · " + Lf("%@ readings checked", "\(h.total)")).font(.system(size: 12)).foregroundColor(Theme.dim)
                    }
                    Spacer()
                }
                if h.total > 0 {
                    GeometryReader { g in
                        HStack(spacing: 0) {
                            Rectangle().fill(Theme.good).frame(width: g.size.width * CGFloat(h.ok) / CGFloat(h.total))
                            Rectangle().fill(Theme.warn).frame(width: g.size.width * CGFloat(h.watch) / CGFloat(h.total))
                            Rectangle().fill(Theme.bad).frame(width: g.size.width * CGFloat(h.out) / CGFloat(h.total))
                        }
                    }.frame(height: 5).clipShape(Capsule())
                }
            }
            .padding(14).background(Theme.card)
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(col.opacity(0.6), lineWidth: 2))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onTapGesture { if h.out + h.watch > 0 { cat = "Issues" } }
        }
    }

    @ViewBuilder private func suggestionsView(_ c: SpecCtx) -> some View {
        if obd.connected && !c.v.isEmpty {
            let sg = SpecEngine.suggestions(c, obd)
            if sg.isEmpty {
                sugCard("checkmark.circle.fill", Theme.good, "Nothing to fix", "Every reading is inside its normal range for what the car is doing.", nil)
            } else {
                ForEach(Array(sg.prefix(5))) { s in
                    let ent = s.pids.compactMap { p in allEntries().first { $0.specPid == p } }.first
                    sugCard(s.sev >= 2 ? "exclamationmark.triangle.fill" : "info.circle.fill", levelColor(s.sev >= 2 ? 2 : 1), s.title, s.why + "\nWhat to do: " + s.fix, ent)
                }
            }
        } else {
            Text("Suggestions appear once the engine is running.").font(.system(size: 12)).foregroundColor(Theme.dim)
        }
    }

    private func sugCard(_ icon: String, _ col: Color, _ title: String, _ body: String, _ e: LiveEntry?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            IconBadge(icon: icon, color: col, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(title.loc).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                Text(body.loc).font(.system(size: 12)).foregroundColor(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture { if let e = e { info = e } }
    }

    // MARK: readings

    private func catBar(_ c: SpecCtx) -> some View {
        let n = c.v.isEmpty ? 0 : SpecEngine.findings(c).count
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(cats, id: \.self) { cn in
                    let on = cn == cat
                    let col: Color = cn == "Issues" && n > 0 ? Theme.bad : Theme.acc
                    Text(cn == "Issues" && n > 0 ? Lf("Issues %@", "\(n)") : cn.loc).font(.system(size: 13, weight: on ? .bold : .regular))
                        .foregroundColor(on ? .white : Theme.dim).padding(.horizontal, 14).padding(.vertical, 8)
                        .background(on ? col : Theme.card).clipShape(Capsule())
                        .onTapGesture { cat = cn }
                }
                Text(sortIssues ? "Sort: issues first" : "Sort: default").font(.system(size: 12)).foregroundColor(Theme.dim)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .overlay(Capsule().stroke(Color.white.opacity(0.15), lineWidth: 1))
                    .onTapGesture { sortIssues.toggle() }
            }
        }
    }

    private func emptyText() -> String {
        if cat == "Issues" { return "No readings outside the typical range. 👍" }
        if cat == "Pinned" { return "Nothing pinned yet. Open a reading's ⓘ sheet and tap Pin." }
        return "No readings in this group yet."
    }

    @ViewBuilder private func readings(_ list: [LiveEntry], _ c: SpecCtx) -> some View {
        if list.isEmpty {
            Text(emptyText()).font(.system(size: 13)).foregroundColor(Theme.dim).padding(.vertical, 8)
        } else if cat == "All" {
            let pn = pins
            let pinned = list.filter { pn.contains($0.key) }
            if !pinned.isEmpty { group("Pinned", pinned, c) }
            ForEach(groups, id: \.self) { g in
                let l = list.filter { $0.cat == g && !pn.contains($0.key) }
                if !l.isEmpty { group(g, l, c) }
            }
        } else {
            LazyVGrid(columns: gridCols, spacing: style == "list" || style == "words" ? 6 : 10) { ForEach(list) { e in anyCell(e, c) } }
        }
    }

    private func groupLevel(_ l: [LiveEntry], _ c: SpecCtx) -> Int {
        l.map { e -> Int in
            guard let s = st(e, c), s.label != "Warming up" else { return 0 }
            return s.level
        }.max() ?? 0
    }

    private func group(_ name: String, _ l: [LiveEntry], _ c: SpecCtx) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: catIcon(name)).font(.system(size: 14)).foregroundColor(catColor(name))
                Text(name + "  ·  \(l.count)").font(.system(size: 13, weight: .bold)).foregroundColor(Theme.dim)
                Spacer()
                Circle().fill(levelColor(groupLevel(l, c))).frame(width: 10, height: 10)
            }.padding(.top, 8)
            LazyVGrid(columns: gridCols, spacing: style == "list" || style == "words" ? 6 : 10) { ForEach(l) { e in anyCell(e, c) } }
        }
    }

    private func trend(_ d: [Double]) -> (String, Color) {
        guard d.count >= 12 else { return ("", Theme.dim) }
        let recent = d.suffix(6).reduce(0, +) / 6
        let prev = d.dropLast(6).suffix(6).reduce(0, +) / 6
        let rng = max((d.max() ?? 0) - (d.min() ?? 0), 1e-6)
        let dl = (recent - prev) / rng
        if dl > 0.08 { return ("▲", Theme.warn) }
        if dl < -0.08 { return ("▼", Theme.cyan) }
        return ("▬", Theme.dim)
    }

    private func border(_ e: LiveEntry, _ s: LStatus?) -> Color {
        if e.key == pid1 { return Theme.cyan }
        if e.key == pid2 { return Theme.pink }
        if let s = s, s.level >= 1, s.label != "Warming up" { return levelColor(s.level).opacity(0.8) }
        return .clear
    }

    private func cell(_ e: LiveEntry, _ c: SpecCtx) -> some View {
        let s = st(e, c)
        let data = series(e)
        let tr = trend(data)
        let spec: LSpec? = e.specPid.flatMap { SpecEngine.specFor($0, c) }
        let bad = s != nil && s!.level >= 1 && s!.label != "Warming up"
        let selected = e.key == pid1 || e.key == pid2
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(e.name.loc).font(.system(size: 11.5)).foregroundColor(Theme.dim).lineLimit(1)
                Spacer(minLength: 2)
                if pins.contains(e.key) { Text("★").font(.system(size: 12, weight: .bold)).foregroundColor(Theme.warn) }
                Image(systemName: "info.circle").font(.system(size: 14)).foregroundColor(Theme.dim).onTapGesture { info = e }
            }
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(text(e)).font(.system(size: 21, weight: .bold)).foregroundColor(bad ? levelColor(s!.level) : .white).lineLimit(1).minimumScaleFactor(0.5)
                Text(unitLabel(e)).font(.system(size: 11.5)).foregroundColor(Theme.dim)
                Spacer(minLength: 0)
                Text(tr.0.loc).font(.system(size: 14, weight: .bold)).foregroundColor(tr.1)
            }
            if let sp = spec { LSpecBar(spec: sp, value: raw(e), level: s?.level ?? 0).padding(.top, 2) }
            if let s = s { Text(s.label.loc).font(.system(size: 10.5, weight: .bold)).foregroundColor(s.label == "Warming up" ? Theme.cyan : levelColor(s.level)) }
            SparkLine(data: data, color: catColor(e.cat)).padding(.top, 2)
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
        .background(selected ? Color.white.opacity(0.07) : Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(border(e, s), lineWidth: 2))
        .onTapGesture { pid1 = e.key; if pid2 == e.key { pid2 = nil } }
        .onLongPressGesture { info = e }
    }

    // MARK: other ways to show a reading (dials, list, tiles, words)

    /// "View: Cards · Dials · List · Tiles · Words": the same readings drawn in a different way.
    private var styleBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("View".loc).font(.system(size: 12)).foregroundColor(Theme.dim).padding(.trailing, 4)
                ForEach(Self.styles, id: \.0) { k, label in
                    let on = style == k
                    Text(label.loc).font(.system(size: 12.5, weight: on ? .bold : .regular)).foregroundColor(on ? .white : Theme.dim)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(on ? Theme.violet : Theme.card).clipShape(Capsule())
                        .onTapGesture { style = k }
                }
            }
        }
    }

    /// Picks the drawing for the chosen style; tap = graph it, long-press = info sheet in every style.
    @ViewBuilder private func anyCell(_ e: LiveEntry, _ c: SpecCtx) -> some View {
        switch style {
        case "dials": dialCell(e, c)
        case "list": listRow(e, c)
        case "tiles": tileCell(e, c)
        case "words": wordsRow(e, c)
        default: cell(e, c)
        }
    }

    /// The frame every style shares: background (optionally tinted), selection or out-of-range border, tap and long-press.
    private func chrome<V: View>(_ v: V, _ e: LiveEntry, _ s: LStatus?, radius: CGFloat = 16, tint: Color? = nil) -> some View {
        let selected = e.key == pid1 || e.key == pid2
        return v
            .background(tint ?? Color.clear)
            .background(selected ? Color.white.opacity(0.07) : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(border(e, s), lineWidth: 2))
            .onTapGesture { pid1 = e.key; if pid2 == e.key { pid2 = nil } }
            .onLongPressGesture { info = e }
    }

    /// Name, pin star, optional trend arrow and the info button.
    private func headRow(_ e: LiveEntry, _ tr: (String, Color)? = nil, size: CGFloat = 11.5) -> some View {
        HStack(spacing: 4) {
            Text(e.name.loc).font(.system(size: size)).foregroundColor(Theme.dim).lineLimit(1)
            Spacer(minLength: 2)
            if pins.contains(e.key) { Text("★").font(.system(size: 12, weight: .bold)).foregroundColor(Theme.warn) }
            if let t = tr { Text(t.0.loc).font(.system(size: 13, weight: .bold)).foregroundColor(t.1) }
            Image(systemName: "info.circle").font(.system(size: 14)).foregroundColor(Theme.dim).onTapGesture { info = e }
        }
    }

    private func isBad(_ s: LStatus?) -> Bool { s != nil && s!.level >= 1 && s!.label != "Warming up" }
    private func statusColor(_ s: LStatus?) -> Color {
        guard let s = s else { return Theme.dim }
        return s.label == "Warming up" ? Theme.cyan : levelColor(s.level)
    }

    /// Plain-language version of the status label.
    private func verdict(_ s: LStatus?) -> String {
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

    /// Dials: a half-circle gauge in the reading's own zones, value inside the ring.
    private func dialCell(_ e: LiveEntry, _ c: SpecCtx) -> some View {
        let s = st(e, c)
        let data = series(e)
        let spec: LSpec? = e.specPid.flatMap { SpecEngine.specFor($0, c) }
        return chrome(VStack(spacing: 2) {
            headRow(e, trend(data))
            DialGauge(spec: spec, value: raw(e), level: s?.level ?? 0, data: data, accent: catColor(e.cat),
                      text: text(e), unit: unitLabel(e), valueColor: isBad(s) ? levelColor(s!.level) : .white)
            if let s = s { Text(s.label.loc).font(.system(size: 10.5, weight: .bold)).foregroundColor(statusColor(s)) }
        }.padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 8), e, s)
    }

    /// List: one compact line per reading (status dot, name, range bar, value).
    private func listRow(_ e: LiveEntry, _ c: SpecCtx) -> some View {
        let s = st(e, c)
        let tr = trend(series(e))
        let spec: LSpec? = e.specPid.flatMap { SpecEngine.specFor($0, c) }
        return chrome(HStack(spacing: 8) {
            Circle().fill(s == nil ? Theme.dim.opacity(0.5) : statusColor(s)).frame(width: 9, height: 9)
            Text(e.name.loc).font(.system(size: 13)).foregroundColor(.white).lineLimit(1)
            if pins.contains(e.key) { Text("★").font(.system(size: 12, weight: .bold)).foregroundColor(Theme.warn) }
            Spacer(minLength: 4)
            if let sp = spec { LSpecBar(spec: sp, value: raw(e), level: s?.level ?? 0).frame(width: 66) }
            HStack(alignment: .lastTextBaseline, spacing: 3) {
                Text(text(e)).font(.system(size: 15, weight: .bold)).foregroundColor(isBad(s) ? levelColor(s!.level) : .white).lineLimit(1).minimumScaleFactor(0.5)
                Text(unitLabel(e)).font(.system(size: 10.5)).foregroundColor(Theme.dim).lineLimit(1)
            }.frame(minWidth: 76, alignment: .trailing).layoutPriority(1)       // one box of a minimum width, so the range bars of all rows line up
            Text(tr.0 == "▬" ? "" : tr.0.loc).font(.system(size: 13, weight: .bold)).foregroundColor(tr.1).frame(width: 14)   // a short row only shows rising or falling
            Image(systemName: "info.circle").font(.system(size: 14)).foregroundColor(Theme.dim).onTapGesture { info = e }
        }.padding(.horizontal, 12).padding(.vertical, 9), e, s, radius: 12)
    }

    /// Tiles: a colour-coded board (green fine, amber watch, red out of range) for a quick look at many readings.
    private func tileCell(_ e: LiveEntry, _ c: SpecCtx) -> some View {
        let s = st(e, c)
        let tint: Color? = {
            guard let s = s else { return nil }
            if s.label == "Warming up" { return Theme.cyan.opacity(0.20) }
            return levelColor(s.level).opacity(s.level == 0 ? 0.17 : (s.level == 1 ? 0.32 : 0.42))
        }()
        return chrome(VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 3) {
                Text(e.name.loc).font(.system(size: 10.5)).foregroundColor(Theme.dim).lineLimit(1)
                Spacer(minLength: 2)
                if pins.contains(e.key) { Text("★").font(.system(size: 11, weight: .bold)).foregroundColor(Theme.warn) }
            }
            HStack(alignment: .lastTextBaseline, spacing: 3) {
                Text(text(e)).font(.system(size: 17, weight: .bold)).foregroundColor(isBad(s) ? levelColor(s!.level) : .white).lineLimit(1).minimumScaleFactor(0.45)
                Text(unitLabel(e)).font(.system(size: 10)).foregroundColor(Theme.dim).lineLimit(1)
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 66, alignment: .topLeading), e, s, radius: 14, tint: tint)
    }

    /// Words: the value, a plain-language verdict and the usual range, e.g. "92 °C · normal".
    private func wordsRow(_ e: LiveEntry, _ c: SpecCtx) -> some View {
        let s = st(e, c)
        let spec: LSpec? = e.specPid.flatMap { SpecEngine.specFor($0, c) }
        let v = verdict(s)
        return chrome(VStack(alignment: .leading, spacing: 3) {
            headRow(e)
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text((text(e) + " " + unitLabel(e)).trimmingCharacters(in: .whitespaces)).font(.system(size: 17, weight: .bold))
                    .foregroundColor(isBad(s) ? levelColor(s!.level) : .white).lineLimit(1).minimumScaleFactor(0.6)
                if !v.isEmpty { Text("· " + v.loc).font(.system(size: 13, weight: .bold)).foregroundColor(statusColor(s)).lineLimit(1) }
            }
            if let sp = spec, let p = e.specPid { Text(Lf("Usual: %@", SpecEngine.rangeText(p, sp))).font(.system(size: 11.5)).foregroundColor(Theme.dim) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 10), e, s)
    }

    // MARK: graphs

    private func chart(_ d: [Double], _ c: Color, _ h: CGFloat) -> some View {
        Chart(Array(d.enumerated()), id: \.offset) { i, v in
            LineMark(x: .value("t", i), y: .value("v", v)).foregroundStyle(c).interpolationMethod(.monotone)
            AreaMark(x: .value("t", i), y: .value("v", v)).foregroundStyle(c.opacity(0.15)).interpolationMethod(.monotone)
        }.chartXAxis(.hidden).frame(height: h)
    }

    private func sd(_ d: [Double]) -> Double {
        let m = d.reduce(0, +) / Double(max(d.count, 1))
        return (d.reduce(0.0) { $0 + ($1 - m) * ($1 - m) } / Double(max(d.count, 1))).squareRoot()
    }

    @ViewBuilder private var graphs: some View {
        if let e1 = entry(pid1) {
            let d1 = series(e1)
            if !d1.isEmpty {
                HStack(spacing: 8) {
                    StatTile(icon: "arrow.down", label: "Min", value: String(format: "%.1f", d1.min() ?? 0), color: Theme.cyan)
                    StatTile(icon: "gauge.medium", label: "Avg", value: String(format: "%.1f", d1.reduce(0, +) / Double(d1.count)), color: Theme.acc)
                    StatTile(icon: "bolt.fill", label: "Max", value: String(format: "%.1f", d1.max() ?? 0), color: Theme.orange)
                    StatTile(icon: "waveform.path.ecg", label: "σ", value: String(format: "%.1f", sd(d1)), color: Theme.violet)
                }
            }
            graphCard(e1, d1, Color(red: 0.31, green: 0.76, blue: 0.97), 150)
        }
        if let k = pid2, let e2 = entry(k) {
            graphCard(e2, series(e2), Color(red: 1, green: 0.5, blue: 0.67), 120)
        }
    }

    private func graphCard(_ e: LiveEntry, _ d: [Double], _ c: Color, _ h: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(e.name.loc).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                Spacer()
                if let l = d.last { Text(String(format: "%.2f ", l) + unitLabel(e)).font(.system(size: 12)).foregroundColor(Theme.dim) }
            }
            if d.count > 1 { chart(d, c, h) } else { Text("Waiting for data…").font(.system(size: 13)).foregroundColor(Theme.dim).frame(height: 60) }
        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: more analysis

    private struct Insight: Identifiable { let id = UUID(); let icon: String; let status: Int; let title: String; let body: String }

    private func insights() -> [Insight] {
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

    @ViewBuilder private var insightsView: some View {
        let ins = insights()
        if ins.isEmpty { Text("No extra analysis yet.").font(.system(size: 12)).foregroundColor(Theme.dim) }
        ForEach(ins) { i in sugCard(i.icon, levelColor(i.status), i.title, i.body, nil) }
    }

    @ViewBuilder private var eventLog: some View {
        let evs = Array(SpecEngine.events.suffix(15).reversed())
        if evs.isEmpty { Text("Nothing outside the range this drive.").font(.system(size: 12)).foregroundColor(Theme.dim) }
        ForEach(evs) { ev in
            Text(ev.t.text("HH:mm:ss") + "  " + ev.name + ": " + ev.text).font(.system(size: 12)).foregroundColor(ev.level >= 2 ? Theme.bad : Theme.warn).padding(.vertical, 2)
        }
    }

    // MARK: record & share

    private func wideBtn(_ t: String, _ c: Color) -> some View {
        Text(t.loc).font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12).background(c).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var recordButtons: some View {
        VStack(spacing: 8) {
            Button { toggleRecord() } label: { wideBtn(SpecEngine.recording ? Lf("Stop & save (%@ s)", "\(SpecEngine.recordingSeconds())") : "Record session".loc, Theme.bad) }
            HStack(spacing: 8) {
                Button { snapshot() } label: { wideBtn("Snapshot CSV", Theme.card) }
                Button { report() } label: { wideBtn("Report PDF", Theme.card) }
            }
            Button { SpecEngine.resetBaseline(); msg = "Your car's norms will be learned again" } label: { wideBtn("Reset learned norms", Theme.card) }
        }
    }

    private func save(_ name: String, _ d: Data) -> URL? {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        return (try? d.write(to: u)) != nil ? u : nil
    }

    private func toggleRecord() {
        if !SpecEngine.recording {
            guard obd.connected else { msg = "Connect to the car first"; return }
            SpecEngine.startRecording(obd)
            msg = "Recording one row per second. Tap again to stop and save."
        } else {
            guard let csv = SpecEngine.stopRecording() else { msg = "Nothing was recorded"; return }
            if let u = save("carobd_live_" + Date().text("yyyyMMdd_HHmmss") + ".csv", Data(csv.utf8)) { share = PDFItem(url: u) }
        }
    }

    private func rows() -> [(String, String, String, String)] {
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

    private func snapshot() {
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

    private func report() {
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

    private func infoSheet(_ e: LiveEntry) -> some View {
        let c = SpecEngine.ctx(obd)
        let s = st(e, c)
        let sp = e.specPid
        let spec: LSpec? = sp.flatMap { SpecEngine.specFor($0, c) }
        let inf: LInfo? = sp.flatMap { SpecEngine.infoFor($0) }
        let data = series(e)
        let pinned = pins.contains(e.key)
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(e.name.loc).font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                    Spacer()
                    if let s = s { Pill(text: s.label, color: levelColor(s.level)) }
                }
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    Text(text(e)).font(.system(size: 32, weight: .bold)).foregroundColor(.white)
                    Text(unitLabel(e)).font(.system(size: 14)).foregroundColor(Theme.dim)
                }
                if let spec = spec, let p = sp {
                    LSpecBar(spec: spec, value: raw(e), level: s?.level ?? 0, tall: true)
                    Text("Normal range: " + SpecEngine.rangeText(p, spec)).font(.system(size: 12.5)).foregroundColor(Color(white: 0.85))
                } else if sp != nil {
                    Text("No fixed range applies in the current situation (for example the engine is off or not warm).").font(.system(size: 12)).foregroundColor(Theme.dim)
                } else {
                    Text("No specification for this signal.").font(.system(size: 12)).foregroundColor(Theme.dim)
                }
                driveStats(e, data)
                if data.count >= 3 { chart(data, catColor(e.cat), 110) }
                if let p = e.pid, SpecEngine.learnable(p) {
                    Text("YOUR CAR").font(.system(size: 11)).foregroundColor(Theme.dim).padding(.top, 8)
                    Text(baseText(p, c)).font(.system(size: 12.5)).foregroundColor(Color(white: 0.85))
                }
                Text("WHAT IS THIS?").font(.system(size: 11)).foregroundColor(Theme.dim).padding(.top, 8)
                if let i = inf {
                    Text(i.what.loc).font(.system(size: 12.5)).foregroundColor(Color(white: 0.85))
                    if !i.low.isEmpty { Text("Low: " + i.low).font(.system(size: 12.5)).foregroundColor(Color(white: 0.85)) }
                    if !i.high.isEmpty { Text("High: " + i.high).font(.system(size: 12.5)).foregroundColor(Color(white: 0.85)) }
                    if !i.check.isEmpty { Text("What to check: " + i.check).font(.system(size: 12.5)).foregroundColor(Theme.violet) }
                } else {
                    Text(e.pid != nil ? "Standard OBD-II reading reported by the engine computer." : "Value calculated by the app from other readings.").font(.system(size: 12.5)).foregroundColor(Color(white: 0.85))
                }
                Text(sourceLine(e)).font(.system(size: 11)).foregroundColor(Theme.dim).padding(.top, 6)
                HStack(spacing: 8) {
                    Button { setPin(e.key, !pinned); info = nil } label: { wideBtn(pinned ? "Unpin" : "Pin", Theme.card) }
                    Button { pid1 = e.key; if pid2 == e.key { pid2 = nil }; info = nil } label: { wideBtn("Graph", Theme.card) }
                    Button { pid2 = e.key; info = nil } label: { wideBtn("Compare", Theme.card) }
                }.padding(.top, 8)
            }.padding(18)
        }
        .background(Theme.bg.ignoresSafeArea())
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private func driveStats(_ e: LiveEntry, _ data: [Double]) -> some View {
        let dec = e.pid.flatMap { Pids.byId[UInt8($0)]?.decimals } ?? 1
        let tri: (Double, Double, Double)? = statTriple(e, data)
        if let t = tri {
            Text("THIS DRIVE").font(.system(size: 11)).foregroundColor(Theme.dim).padding(.top, 8)
            HStack(spacing: 8) {
                StatTile(icon: "arrow.down", label: "Min", value: String(format: "%.\(dec)f", t.0), color: Theme.cyan)
                StatTile(icon: "gauge.medium", label: "Average", value: String(format: "%.\(dec)f", t.1), color: Theme.acc)
                StatTile(icon: "bolt.fill", label: "Max", value: String(format: "%.\(dec)f", t.2), color: Theme.orange)
            }
        }
    }

    private func statTriple(_ e: LiveEntry, _ data: [Double]) -> (Double, Double, Double)? {
        if let p = e.pid, let s = SpecEngine.statOf(p) {
            return (SpecEngine.conv(e.unit, s.0).0, SpecEngine.conv(e.unit, s.1).0, SpecEngine.conv(e.unit, s.2).0)
        }
        guard !data.isEmpty else { return nil }
        return (data.min() ?? 0, data.reduce(0, +) / Double(data.count), data.max() ?? 0)
    }

    private func baseText(_ p: Int, _ c: SpecCtx) -> String {
        if let b = SpecEngine.baseline(p, c) {
            return "Your car's usual: " + SpecEngine.fmt(p, b.mean) + " (±" + SpecEngine.fmt(p, b.sd) + ") from \(b.n) samples"
        }
        return "Learning your car's normal for this reading. It needs about \(SpecEngine.BASE_READY) samples in the right conditions (warm engine, idle or steady driving)."
    }

    private func sourceLine(_ e: LiveEntry) -> String {
        let a: String = e.pid.map { String(format: "PID 0x%02X · Mode 01 · direct ECU value", $0) } ?? "Calculated by the app"
        let b: String = obd.cycleMs > 0 ? String(format: " · refreshed about every %.1f s", Double(obd.cycleMs) / 1000) : ""
        return a + b
    }
}
