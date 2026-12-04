import SwiftUI
import Charts

/// Typical healthy range for a reading (a guide, not factory data).
struct Spec {
    let lo: Double, hi: Double       // normal range
    let barMin: Double, barMax: Double

    func level(_ v: Double) -> Int {
        if v >= lo && v <= hi { return 0 }
        let span = max(hi - lo, 1)
        let off = v < lo ? lo - v : v - hi
        return off > span * 0.5 ? 2 : 1
    }

    @MainActor static func of(_ id: UInt8, engineOn: Bool) -> Spec? {
        switch id {
        case 0x05: return Spec(lo: 75, hi: 105, barMin: 40, barMax: 120)
        case 0x04: return Spec(lo: 0, hi: 85, barMin: 0, barMax: 100)
        case 0x11: return Spec(lo: 0, hi: 100, barMin: 0, barMax: 100)
        case 0x2F: return Spec(lo: 10, hi: 100, barMin: 0, barMax: 100)
        case 0x42: return engineOn ? Spec(lo: 13.2, hi: 14.8, barMin: 10, barMax: 16) : Spec(lo: 12.2, hi: 13.2, barMin: 10, barMax: 16)
        case 0x0B: return Spec(lo: 18, hi: 105, barMin: 0, barMax: 255)
        case 0x0F: return Spec(lo: -10, hi: 65, barMin: -20, barMax: 100)
        case 0x06, 0x07: return Spec(lo: -10, hi: 10, barMin: -25, barMax: 25)
        case 0x0E: return Spec(lo: -10, hi: 45, barMin: -20, barMax: 60)
        case 0x5C: return Spec(lo: 70, hi: 120, barMin: 40, barMax: 150)
        case 0x33: return Spec(lo: 85, hi: 105, barMin: 60, barMax: 120)
        default: return nil
        }
    }
}

func levelColor(_ l: Int) -> Color { l == 0 ? Theme.good : l == 1 ? Theme.warn : Theme.bad }

struct SparkLine: View {
    let data: [Double]
    let color: Color
    var body: some View {
        GeometryReader { g in
            let lo = data.min() ?? 0
            let hi = data.max() ?? 1
            let span = max(hi - lo, 0.0001)
            Path { p in
                for (i, v) in data.enumerated() {
                    let x = g.size.width * CGFloat(i) / CGFloat(max(data.count - 1, 1))
                    let y = g.size.height * (1 - CGFloat((v - lo) / span))
                    if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                }
            }.stroke(color, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }.frame(height: 22)
    }
}

struct SpecBarView: View {
    let spec: Spec
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule().fill(Theme.good.opacity(0.35)).frame(width: max(x(spec.hi, g.size.width) - x(spec.lo, g.size.width), 2)).offset(x: x(spec.lo, g.size.width))
                Circle().fill(levelColor(spec.level(value))).frame(width: 9, height: 9).offset(x: x(value, g.size.width) - 4.5)
            }
        }.frame(height: 9)
    }

    private func x(_ v: Double, _ w: CGFloat) -> CGFloat {
        let span = max(spec.barMax - spec.barMin, 1)
        return CGFloat(min(max((v - spec.barMin) / span, 0), 1)) * w
    }
}

struct LiveView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var rec: Recorder
    @EnvironmentObject var store: Store

    @State private var cat = "All"
    @State private var sel: UInt8 = 0x0C
    @State private var hist: [UInt8: [Double]] = [:]
    @State private var info: PidInfo?
    @AppStorage("pinnedPids") private var pinnedRaw = ""
    private var pinned: [UInt8] { pinnedRaw.split(separator: ",").compactMap { UInt8($0, radix: 16) } }
    private func togglePin(_ id: UInt8) {
        var p = pinned
        if let i = p.firstIndex(of: id) { p.remove(at: i) } else { p.append(id) }
        pinnedRaw = p.map { String(format: "%02X", $0) }.joined(separator: ",")
    }

    private let cats = ["Issues", "Pinned", "All", "Engine", "Fuel", "Air", "Temp", "Electrical"]

    private func category(_ p: UInt8) -> String {
        switch p {
        case 0x05, 0x5C, 0x3C: return "Temp"
        case 0x0F, 0x10, 0x0B, 0x33, 0x46: return "Air"
        case 0x42: return "Electrical"
        case 0x06, 0x07, 0x2F: return "Fuel"
        default: return "Engine"
        }
    }
    private func catColor(_ c: String) -> Color {
        switch c { case "Fuel": return Theme.orange; case "Air": return Theme.cyan; case "Temp": return Theme.bad; case "Electrical": return Theme.warn; default: return Theme.acc }
    }
    private func conv(_ p: PidInfo, _ v: Double) -> Double { p.unit == "km/h" ? Units.speed(v) : p.unit == "°C" ? Units.temp(v) : v }
    private func unit(_ p: PidInfo) -> String { p.unit == "km/h" ? Units.speedLabel : p.unit == "°C" ? Units.tempLabel : p.unit }

    private var pidList: [PidInfo] { Pids.all.filter { obd.supported.isEmpty || obd.supported.contains($0.id) } }

    private func issues() -> [(PidInfo, Int)] {
        pidList.compactMap { p in
            guard let v = obd.values[p.id], let s = Spec.of(p.id, engineOn: obd.engineOn) else { return nil }
            let l = s.level(v); return l > 0 ? (p, l) : nil
        }
    }

    private var shown: [PidInfo] {
        let pins = pinned
        func pinFirst(_ l: [PidInfo]) -> [PidInfo] { l.filter { pins.contains($0.id) }.sorted { (pins.firstIndex(of: $0.id) ?? 0) < (pins.firstIndex(of: $1.id) ?? 0) } + l.filter { !pins.contains($0.id) } }
        switch cat {
        case "Pinned": return pidList.filter { pins.contains($0.id) }
        case "All": return pinFirst(pidList)
        case "Issues": return issues().map { $0.0 }
        default: return pidList.filter { category($0.id) == cat }
        }
    }

    private var snapshot: String {
        var s = "name,value,unit\n"
        for p in pidList { if let v = obd.values[p.id] { s += "\(p.name),\(String(format: "%.\(p.decimals)f", conv(p, v))),\(unit(p))\n" } }
        return s
    }

    private let gridCols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    private func fuelNow(_ r: Double) -> String {
        let sp = obd.speed ?? 0
        return String(format: "%.1f L/h", r) + (sp > 5 ? String(format: "  ·  %.1f km/L", sp / max(r, 0.01)) : "")
    }

    private func catChip(_ c: String, _ issueCount: Int) -> some View {
        let on = c == cat
        let col: Color = c == "Issues" && issueCount > 0 ? Theme.bad : Theme.acc
        return Text(c == "Issues" && issueCount > 0 ? "Issues \(issueCount)" : c).font(.system(size: 13, weight: on ? .bold : .regular))
            .foregroundColor(on ? .white : Theme.dim).padding(.horizontal, 14).padding(.vertical, 8)
            .background(on ? col : Theme.card).clipShape(Capsule())
            .onTapGesture { cat = c }
    }

    var body: some View {
        let iss = issues()
        ScrollView {
            VStack(spacing: 10) {
                Text(obd.connected ? "\(obd.values.count) readings live · \(obd.adapterName)" : "Not connected – values appear when the adapter is linked")
                    .font(.system(size: 12)).foregroundColor(obd.connected ? Theme.dim : Theme.warn).frame(maxWidth: .infinity, alignment: .leading)

                if obd.connected {
                    HStack(spacing: 10) {
                        IconBadge(icon: iss.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill", color: iss.isEmpty ? Theme.good : Theme.warn, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(iss.isEmpty ? "All readings in range" : "\(iss.count) reading(s) out of range").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                            Text(iss.isEmpty ? "Everything the car reports looks normal." : iss.prefix(3).map { $0.0.name }.joined(separator: ", ")).font(.system(size: 12)).foregroundColor(Theme.dim).lineLimit(2)
                        }
                        Spacer()
                    }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }

                SectionTitle(text: "Readings", icon: "square.grid.2x2.fill")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(cats, id: \.self) { c in catChip(c, iss.count) }
                    }
                }
                Text("Tap a card to graph it · ⓘ for range and explanation").font(.system(size: 11)).foregroundColor(Theme.dim).frame(maxWidth: .infinity, alignment: .leading)

                LazyVGrid(columns: gridCols, spacing: 10) {
                    ForEach(shown, id: \.id) { p in cell(p) }
                }
                if shown.isEmpty {
                    CardBox { Text(cat == "Issues" ? "No readings out of range." : "No readings in this group yet.").font(.system(size: 13)).foregroundColor(Theme.dim) }
                }

                SectionTitle(text: "Graph", icon: "chart.xyaxis.line")
                graph

                if let r = FuelMath.rateLph(obd.values, store.vehicle) {
                    SectionTitle(text: "More analysis", icon: "waveform.path.ecg")
                    HStack(spacing: 12) {
                        IconBadge(icon: "leaf.fill", color: Theme.good, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Fuel use now").font(.system(size: 12)).foregroundColor(Theme.dim)
                            Text(fuelNow(r)).font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                        }
                        Spacer()
                    }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }

                SectionTitle(text: "Record & share", icon: "square.and.arrow.down")
                Button { rec.active ? rec.stopManual() : rec.startManual() } label: {
                    Text(rec.active ? "Stop recording drive" : "Record drive").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Theme.bad).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                }
                ShareLink(item: snapshot) {
                    Label("Snapshot CSV", systemImage: "tablecells").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Theme.card).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                }
                Text("Ranges are typical values for a healthy car, not factory data for one model. Treat them as a guide.")
                    .font(.system(size: 11)).foregroundColor(Theme.dim).padding(.top, 4)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Live data")
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(obd.$values) { vals in addHistory(vals) }
        .sheet(item: Binding(get: { info.map { InfoBox(p: $0) } }, set: { if $0 == nil { info = nil } })) { b in infoSheet(b.p) }
    }

    private func addHistory(_ vals: [UInt8: Double]) {
        var h = hist
        for (k, v) in vals { var a = h[k] ?? []; a.append(v); if a.count > 120 { a.removeFirst(a.count - 120) }; h[k] = a }
        hist = h
    }

    private struct InfoBox: Identifiable { let p: PidInfo; var id: UInt8 { p.id } }

    private func cell(_ p: PidInfo) -> some View {
        let v = obd.values[p.id]
        let sp = Spec.of(p.id, engineOn: obd.engineOn)
        let lvl = (v != nil && sp != nil) ? sp!.level(v!) : 0
        let col = catColor(category(p.id))
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(p.name).font(.system(size: 11.5)).foregroundColor(Theme.dim).lineLimit(1)
                Spacer(minLength: 2)
                Image(systemName: pinned.contains(p.id) ? "pin.fill" : "pin").font(.system(size: 12)).foregroundColor(pinned.contains(p.id) ? Theme.warn : Theme.dim).onTapGesture { togglePin(p.id) }
                Image(systemName: "info.circle").font(.system(size: 13)).foregroundColor(Theme.dim).onTapGesture { info = p }
            }
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(v.map { String(format: "%.\(p.decimals)f", conv(p, $0)) } ?? "…").font(.system(size: 21, weight: .bold)).foregroundColor(v == nil ? Theme.dim : lvl == 0 ? .white : levelColor(lvl))
                Text(unit(p)).font(.system(size: 11.5)).foregroundColor(Theme.dim)
            }
            if let v, let sp { SpecBarView(spec: sp, value: v).padding(.top, 2) }
            if v != nil, let sp, lvl > 0 { Text(lvl == 2 ? "Out of range" : "Check").font(.system(size: 10.5, weight: .bold)).foregroundColor(levelColor(lvl)) }
            SparkLine(data: (hist[p.id] ?? []).map { conv(p, $0) }, color: col).padding(.top, 2)
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
        .background(sel == p.id ? col.opacity(0.14) : Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(sel == p.id ? col : (lvl > 0 ? levelColor(lvl).opacity(0.6) : .clear), lineWidth: 1))
        .onTapGesture { sel = p.id }
    }

    @ViewBuilder private var graph: some View {
        if let p = Pids.byId[sel] {
            let data = (hist[sel] ?? []).map { conv(p, $0) }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(p.name).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                    Spacer()
                    if let mn = data.min(), let mx = data.max(), let last = data.last {
                        Text(String(format: "min %.\(p.decimals)f · max %.\(p.decimals)f · now %.\(p.decimals)f", mn, mx, last)).font(.system(size: 11)).foregroundColor(Theme.dim)
                    }
                }
                if data.count > 1 {
                    Chart(Array(data.enumerated()), id: \.offset) { i, v in
                        LineMark(x: .value("t", i), y: .value("v", v)).foregroundStyle(catColor(category(sel))).interpolationMethod(.monotone)
                        AreaMark(x: .value("t", i), y: .value("v", v)).foregroundStyle(catColor(category(sel)).opacity(0.15)).interpolationMethod(.monotone)
                    }
                    .chartXAxis(.hidden).frame(height: 150)
                } else {
                    Text("Waiting for data…").font(.system(size: 13)).foregroundColor(Theme.dim).frame(height: 60)
                }
            }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func infoSheet(_ p: PidInfo) -> some View {
        let v = obd.values[p.id]
        let sp = Spec.of(p.id, engineOn: obd.engineOn)
        return VStack(alignment: .leading, spacing: 12) {
            Text(p.name).font(.system(size: 20, weight: .bold)).foregroundColor(.white)
            Text(v.map { String(format: "Now: %.\(p.decimals)f ", conv(p, $0)) + unit(p) } ?? "No reading yet").font(.system(size: 16)).foregroundColor(Theme.acc)
            if let sp { Text(String(format: "Typical healthy range: %.\(p.decimals)f to %.\(p.decimals)f ", conv(p, sp.lo), conv(p, sp.hi)) + unit(p)).font(.system(size: 14)).foregroundColor(.white) }
            Text(explain(p.id)).font(.system(size: 14)).foregroundColor(Theme.dim)
            if let a = hist[p.id], let mn = a.min(), let mx = a.max() {
                Text(String(format: "This session: min %.\(p.decimals)f · max %.\(p.decimals)f", conv(p, mn), conv(p, mx))).font(.system(size: 13)).foregroundColor(Theme.dim)
            }
            Spacer()
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(Theme.bg.ignoresSafeArea()).presentationDetents([.medium])
    }

    private func explain(_ id: UInt8) -> String {
        switch id {
        case 0x05: return "Engine coolant temperature. Normal running is about 85–100 °C; above 106 °C the engine is running hot."
        case 0x0C: return "Crankshaft speed. Idle is usually 700–900 rpm once the engine is warm."
        case 0x0D: return "Road speed reported by the engine computer."
        case 0x04: return "How hard the engine is working compared with its maximum at the current rpm."
        case 0x11: return "How far the throttle plate is open."
        case 0x2F: return "Fuel tank level. Refuel when it falls below about 10 %."
        case 0x42: return "Battery / charging voltage. About 12.4–12.8 V with the engine off and 13.5–14.5 V while running."
        case 0x10: return "Mass of air entering the engine, used to work out fuel use."
        case 0x0B: return "Pressure in the intake manifold. Low at idle (about 25–40 kPa), higher under load."
        case 0x0F: return "Temperature of the air entering the engine. High values mean heat soak and lower power."
        case 0x06, 0x07: return "Fuel trim is how much the computer adds or removes fuel. Beyond ±10 % can mean an air leak, a dirty sensor or a fuel problem."
        case 0x0E: return "Ignition timing in degrees before top dead centre."
        case 0x5C: return "Engine oil temperature."
        case 0x46: return "Outside air temperature."
        case 0x33: return "Air pressure outside the car; drops with altitude."
        default: return "Value reported by the engine computer."
        }
    }
}
