import SwiftUI
import Charts
import UIKit

/// Six-axis driving profile (Smooth, Braking, Cornering, Speed, Idle, Engine), 0–100 each, like the Android RadarView.
struct RadarChart: View {
    let labels: [String]
    let values: [Double]
    var color: Color = Theme.violet
    var body: some View {
        GeometryReader { g in
            let c = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
            let r = min(g.size.width, g.size.height) / 2 - 30
            let n = max(labels.count, 3)
            ZStack {
                ForEach(1..<5, id: \.self) { k in
                    RadarChart.poly(c, r * CGFloat(k) / 4, Array(repeating: 1.0, count: n)).stroke(Color.white.opacity(0.12), lineWidth: 1)
                }
                ForEach(0..<n, id: \.self) { i in
                    Path { p in p.move(to: c); p.addLine(to: RadarChart.pt(c, r, i, n, 1)) }.stroke(Color.white.opacity(0.10), lineWidth: 1)
                }
                RadarChart.poly(c, r, values.map { max(0, min(100, $0)) / 100 }).fill(color.opacity(0.28))
                RadarChart.poly(c, r, values.map { max(0, min(100, $0)) / 100 }).stroke(color, lineWidth: 2)
                ForEach(0..<min(n, labels.count), id: \.self) { i in
                    VStack(spacing: 0) {
                        Text(LocalizedStringKey(labels[i])).font(.system(size: 11, weight: .semibold)).foregroundColor(.white)
                        Text(String(format: "%.0f", i < values.count ? values[i] : 0)).font(.system(size: 10)).foregroundColor(Theme.dim)
                    }.position(RadarChart.pt(c, r + 20, i, n, 1))
                }
            }
        }.frame(height: 240)
    }
    static func pt(_ c: CGPoint, _ r: CGFloat, _ i: Int, _ n: Int, _ f: Double) -> CGPoint {
        let a = -Double.pi / 2 + 2 * Double.pi * Double(i) / Double(n)
        return CGPoint(x: c.x + r * CGFloat(f * cos(a)), y: c.y + r * CGFloat(f * sin(a)))
    }
    static func poly(_ c: CGPoint, _ r: CGFloat, _ f: [Double]) -> Path {
        Path { p in
            for (i, v) in f.enumerated() {
                let q = pt(c, r, i, f.count, v)
                if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
            }
            p.closeSubpath()
        }
    }
}

/// Ring split into coloured parts with the total in the middle (Android DonutView).
struct DonutChart: View {
    let parts: [(String, Double, Color)]
    let center: String
    let caption: String
    var body: some View {
        let total: Double = parts.reduce(0.0) { $0 + $1.1 }
        HStack(spacing: 18) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.08), lineWidth: 20)
                ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                    let a: Double = total > 0 ? parts.prefix(i).reduce(0.0) { $0 + $1.1 } / total : 0
                    let b: Double = total > 0 ? a + p.1 / total : 0
                    Circle().trim(from: a, to: b).stroke(p.2, lineWidth: 20).rotationEffect(.degrees(-90))
                }
                VStack(spacing: 0) {
                    Text(center).font(.system(size: 22, weight: .bold)).foregroundColor(.white)
                    Text(caption).font(.system(size: 11)).foregroundColor(Theme.dim)
                }
            }.frame(width: 140, height: 140)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                    HStack(spacing: 6) {
                        Circle().fill(p.2).frame(width: 9, height: 9)
                        Text(LocalizedStringKey(p.0)).font(.system(size: 12)).foregroundColor(Theme.dim)
                        Spacer(minLength: 4)
                        Text(String(format: "%.0f", p.1)).font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                    }
                }
            }
        }
    }
}

/// Driving counters of a set of trips.
struct StyleTotals {
    var ra = 0, hb = 0, sb = 0, co = 0, os = 0, orv = 0, cr = 0, li = 0
    var osS = 0.0, km = 0.0, hours = 0.0, idleH = 0.0
    init(_ trips: [Trip]) {
        for t in trips {
            ra += t.rapidAcc ?? 0; hb += t.hardBrake ?? 0; sb += t.suddenBrake ?? 0; co += t.corner ?? 0
            os += t.overspeed ?? 0; orv += t.overRev ?? 0; cr += t.coldRev ?? 0; li += t.longIdle ?? 0
            osS += t.overspeedS ?? 0; km += t.distanceKm; hours += t.durationS / 3600; idleH += t.idleS / 3600
        }
    }
    var p100: Double { 100 / max(km, 1) }
    private func cl(_ x: Double) -> Double { max(0, min(100, x)) }
    /// Same formulas as the Android "Driving profile" radar.
    var radar: [Double] {
        [cl(100 - Double(ra) * p100 * 8), cl(100 - Double(hb + sb * 2) * p100 * 8), cl(100 - Double(co) * p100 * 10),
         cl(100 - osS / max(hours * 3600, 1) * 500), cl(100 - idleH / max(hours, 0.01) * 300), cl(100 - Double(orv + cr) * p100 * 10)]
    }
    static let axes = ["Smooth", "Braking", "Cornering", "Speed", "Idle", "Engine"]
    var donut: [(String, Double, Color)] {
        [("Rapid acc", Double(ra), Theme.orange), ("Hard brake", Double(hb), Theme.warn), ("Sudden brake", Double(sb), Theme.bad),
         ("Cornering", Double(co), Theme.violet), ("Overspeed", Double(os), Theme.pink), ("Over-rev", Double(orv + cr), Theme.cyan), ("Long idle", Double(li), Theme.dim)]
    }
    var events: Int { ra + hb + sb + co + os + orv + cr + li }
}

/// One row of the behaviour table: icon, name, count and the rate per 100 km.
struct BehaviourRow: View {
    let icon: String
    let color: Color
    let name: String
    let count: String
    let rate: String?
    var body: some View {
        HStack(spacing: 10) {
            IconBadge(icon: icon, color: color, size: 32)
            Text(LocalizedStringKey(name)).font(.system(size: 14)).foregroundColor(.white)
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(count).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                if let r = rate { Text(r).font(.system(size: 11)).foregroundColor(Theme.dim) }
            }
        }.padding(.vertical, 4)
    }
}

/// "Driving behaviour" for one drive on the Trip details page (counters, profile, tips, link to Driving style).
struct TripBehaviourCard: View {
    let trip: Trip
    var body: some View {
        let s = StyleTotals([trip])
        let p = s.p100
        VStack(alignment: .leading, spacing: 8) {
            if !trip.hasCounters {
                Text("This drive was recorded before driving counters were added; restore the Android backup or drive again to fill them in.").font(.system(size: 12)).foregroundColor(Theme.warn)
            }
            BehaviourRow(icon: "bolt.fill", color: Theme.orange, name: "Rapid acceleration", count: "\(s.ra) times", rate: String(format: "%.1f / 100 km", Double(s.ra) * p))
            BehaviourRow(icon: "exclamationmark.triangle.fill", color: Theme.warn, name: "Hard braking", count: "\(s.hb) times", rate: String(format: "%.1f / 100 km", Double(s.hb) * p))
            BehaviourRow(icon: "exclamationmark.octagon.fill", color: Theme.bad, name: "Sudden braking", count: "\(s.sb) times", rate: String(format: "%.1f / 100 km", Double(s.sb) * p))
            BehaviourRow(icon: "arrow.triangle.turn.up.right.diamond.fill", color: Theme.violet, name: "Harsh cornering", count: "\(s.co) times", rate: String(format: "%.1f / 100 km", Double(s.co) * p))
            BehaviourRow(icon: "gauge.with.needle", color: Theme.pink, name: "Speeding", count: "\(s.os) times", rate: hms(s.osS) + " total")
            BehaviourRow(icon: "gauge.with.dots.needle.100percent", color: Theme.cyan, name: "Over-rev", count: "\(s.orv) times", rate: nil)
            BehaviourRow(icon: "snowflake", color: Theme.acc, name: "Cold high-RPM", count: "\(s.cr) times", rate: nil)
            BehaviourRow(icon: "timer", color: Theme.dim, name: "Long idle", count: "\(s.li) times", rate: nil)
            Text("Driving profile").font(.system(size: 14, weight: .bold)).foregroundColor(.white).padding(.top, 6)
            RadarChart(labels: StyleTotals.axes, values: s.radar)
            NavigationLink { DrivingStyleView() } label: {
                HStack {
                    Image(systemName: "chart.pie.fill").foregroundColor(Theme.violet)
                    Text("Driving style – all drives").font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                    Spacer()
                    Image(systemName: "chevron.right").foregroundColor(Theme.dim)
                }.padding(12).background(Color.white.opacity(0.05)).clipShape(RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain)
        }
    }
}

/// Driving style / analysis page (same content as the Android AnalysisPage).
struct DrivingStyleView: View {
    @EnvironmentObject var store: Store
    @AppStorage("styleDays") private var days = 30
    @State private var share: PDFItem?

    private var cur: String { store.vehicle.currency }

    private func trips() -> [Trip] {
        let since: Date = days == 0 ? .distantPast : Date().addingTimeInterval(-Double(days) * 86400)
        return store.trips.filter { $0.start >= since }.sorted { $0.start < $1.start }
    }

    var body: some View {
        let ts = trips()
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    ForEach([(7, "7 days"), (30, "30 days"), (90, "90 days"), (0, "All")], id: \.0) { d, l in
                        Text(LocalizedStringKey(l)).font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background(days == d ? Theme.acc : Theme.card).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                            .onTapGesture { days = d }
                    }
                }
                SectionTitle(text: store.vehicle.name + " – " + (days == 0 ? "all time" : "last \(days) days"), icon: "car.fill")
                if ts.isEmpty {
                    Text("No trips in this period yet.").font(.system(size: 13)).foregroundColor(Theme.dim)
                } else {
                    summary(ts)
                    perDay
                    trend(ts)
                    let s = StyleTotals(ts)
                    SectionTitle(text: "Driving profile", icon: "waveform.path.ecg")
                    CardBox { RadarChart(labels: StyleTotals.axes, values: s.radar) }
                    CardBox { DonutChart(parts: s.donut, center: "\(s.events)", caption: "events") }
                    heatmap
                    achievements(ts, s)
                    Button { report(ts, s) } label: {
                        Text("Save monthly PDF report").font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity).padding(.vertical, 12).background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                    }.padding(.top, 4)
                    SectionTitle(text: "Driving behaviour (per 100 km)", icon: "list.bullet")
                    CardBox { behaviour(s) }
                    SectionTitle(text: "Suggestions", icon: "lightbulb.fill")
                    CardBox {
                        ForEach(Array(tips(ts, s).enumerated()), id: \.offset) { _, t in
                            Text("• " + t).font(.system(size: 13)).foregroundColor(.white).padding(.vertical, 3)
                        }
                    }
                    fuelPurchases
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Driving style").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $share) { ShareSheet(items: [$0.url]) }
    }

    // MARK: sections

    private func fact(_ k: String, _ v: String) -> some View {
        HStack { Text(LocalizedStringKey(k)).font(.system(size: 13)).foregroundColor(Theme.dim); Spacer(); Text(v).font(.system(size: 13, weight: .semibold)).foregroundColor(.white) }.padding(.vertical, 2)
    }

    private func summary(_ ts: [Trip]) -> some View {
        let km: Double = ts.reduce(0.0) { $0 + $1.distanceKm }
        let fuel: Double = ts.reduce(0.0) { $0 + $1.fuelL }
        let cost: Double = ts.reduce(0.0) { $0 + $1.cost(store.vehicle.fuelPrice) }
        let hours: Double = ts.reduce(0.0) { $0 + $1.durationS } / 3600
        let idle: Double = ts.reduce(0.0) { $0 + $1.idleS } / 3600
        let idleFuel: Double = ts.reduce(0.0) { $0 + ($1.idleFuel ?? 0) }
        let co2: Double = ts.reduce(0.0) { $0 + $1.co2Kg }
        let wsum: Double = ts.reduce(0.0) { $0 + Double($1.driveScore) * $1.distanceKm }
        let score: Double = wsum / max(km, 0.1)
        let b100: Double? = ts.compactMap { $0.best0100 }.filter { $0 > 0 }.min()
        return CardBox {
            fact("Trips", "\(ts.count)")
            fact("Distance", Units.distText(km, 1))
            fact("Driving time", String(format: "%.1f h (idle %.0f%%)", hours, idle / max(hours, 0.01) * 100))
            fact("Fuel used", String(format: "%.1f L (idle %.2f L)", fuel, idleFuel))
            fact("Economy", fuel > 0 ? String(format: "%.1f km/L", km / fuel) : "--")
            fact("Fuel cost", cur + String(format: "%.0f (%@%.2f/km)", cost, cur, km > 0 ? cost / km : 0))
            fact("CO2", String(format: "%.1f kg", co2))
            fact("Avg speed", String(format: "%.1f %@", Units.speed(km / max(hours, 0.01)), Units.speedLabel))
            fact("Max speed", String(format: "%.0f %@", Units.speed(ts.map { $0.maxSpeed }.max() ?? 0), Units.speedLabel))
            fact("Driver score", "\(Int(score))/100 (distance-weighted)")
            if let b = b100 { fact("Best 0-100", String(format: "%.1f s", b)) }
        }
    }

    private var perDay: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let rows: [(String, Double)] = (0..<14).reversed().map { i in
            let s = cal.date(byAdding: .day, value: -i, to: today) ?? today
            let e = s.addingTimeInterval(86400)
            let km: Double = store.trips.filter { $0.start >= s && $0.start < e }.reduce(0.0) { $0 + $1.distanceKm }
            return (s.text("d"), km)
        }
        return VStack(alignment: .leading, spacing: 6) {
            Text("Distance per day (last 14 days, km)").font(.system(size: 14, weight: .bold)).foregroundColor(.white)
            Chart(Array(rows.enumerated()), id: \.offset) { i, r in
                BarMark(x: .value("d", "\(i)·" + r.0), y: .value("km", r.1)).foregroundStyle(Theme.acc).cornerRadius(3)
            }
            .chartXAxis { AxisMarks { v in AxisValueLabel { if let s = v.as(String.self) { Text(s.components(separatedBy: "·").last ?? s).font(.system(size: 9)) } } } }
            .frame(height: 140)
        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func line(_ title: String, _ d: [Double], _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(LocalizedStringKey(title)).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
            if d.count >= 2 {
                Chart(Array(d.enumerated()), id: \.offset) { i, v in
                    LineMark(x: .value("n", i), y: .value("v", v)).foregroundStyle(c).interpolationMethod(.monotone)
                    PointMark(x: .value("n", i), y: .value("v", v)).foregroundStyle(c)
                }.chartXAxis(.hidden).frame(height: 130)
            } else { Text("Needs two or more drives.").font(.system(size: 12)).foregroundColor(Theme.dim) }
        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder private func trend(_ ts: [Trip]) -> some View {
        line("Economy per trip", ts.compactMap { $0.kmpl }, Theme.good)
        line("Driver score per trip", ts.map { Double($0.driveScore) }, Theme.warn)
    }

    private func heatCells() -> ([Double], Int) {
        let cal = Calendar.current
        let start = cal.date(byAdding: .day, value: -83, to: cal.startOfDay(for: Date())) ?? Date()
        var arr = [Double](repeating: 0, count: 84)
        for t in store.trips where t.start >= start {
            let i = Int(t.start.timeIntervalSince(start) / 86400)
            if i >= 0 && i < 84 { arr[i] += t.distanceKm }
        }
        let wd = (cal.component(.weekday, from: start) + 5) % 7
        return (arr, wd)
    }

    private var heatmap: some View {
        let (arr, offset) = heatCells()
        let mx = max(arr.max() ?? 1, 1)
        let cells: [Double?] = Array(repeating: nil, count: offset) + arr.map { Optional($0) }
        let cols = Int((Double(cells.count) / 7).rounded(.up))
        return VStack(alignment: .leading, spacing: 6) {
            SectionTitle(text: "Activity – last 12 weeks", icon: "calendar")
            HStack(alignment: .top, spacing: 3) {
                ForEach(0..<cols, id: \.self) { c in
                    VStack(spacing: 3) {
                        ForEach(0..<7, id: \.self) { r in
                            let k = c * 7 + r
                            RoundedRectangle(cornerRadius: 3).fill(heatColor(k < cells.count ? cells[k] : nil, mx)).frame(width: 18, height: 18)
                        }
                    }
                }
            }.padding(12).frame(maxWidth: .infinity).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func heatColor(_ v: Double?, _ mx: Double) -> Color {
        guard let v = v else { return .clear }
        if v <= 0 { return Color.white.opacity(0.06) }
        return Theme.good.opacity(0.25 + 0.75 * min(1, v / mx))
    }

    private func achievements(_ ts: [Trip], _ s: StyleTotals) -> some View {
        let (arr, _) = heatCells()
        var streak = 0
        var i = arr[83] > 0 ? 83 : 82
        while i >= 0 && arr[i] > 0 { streak += 1; i -= 1 }
        let active = arr.filter { $0 > 0 }.count
        let km = s.km
        let wsum: Double = ts.reduce(0.0) { $0 + Double($1.driveScore) * $1.distanceKm }
        let score = wsum / max(km, 0.1)
        var chips: [(String, String, Color)] = [("\(streak)-day streak", "flag.fill", streak >= 3 ? Theme.orange : Theme.dim), ("\(active) active days", "calendar", Theme.acc)]
        if score >= 85 && km > 50 { chips.append(("Smooth operator", "shield.fill", Theme.good)) }
        if s.idleH / max(s.hours, 0.01) < 0.10 && km > 50 { chips.append(("Idle-free", "leaf.fill", Theme.cyan)) }
        if Double(s.hb + s.sb) * s.p100 < 1 && km > 50 { chips.append(("Calm braker", "checkmark.circle.fill", Theme.violet)) }
        if km >= 1000 { chips.append(("1000 km club", "road.lanes", Theme.pink)) }
        return VStack(alignment: .leading, spacing: 6) {
            SectionTitle(text: "Achievements", icon: "rosette")
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(Array(chips.enumerated()), id: \.offset) { _, c in
                    Label(c.0, systemImage: c.1).font(.system(size: 13, weight: .semibold)).foregroundColor(c.2)
                        .frame(maxWidth: .infinity).padding(.vertical, 8).background(c.2.opacity(0.15)).clipShape(Capsule())
                }
            }
        }
    }

    @ViewBuilder private func behaviour(_ s: StyleTotals) -> some View {
        let p = s.p100
        BehaviourRow(icon: "bolt.fill", color: Theme.orange, name: "Rapid acceleration", count: "\(s.ra)", rate: String(format: "%.1f / 100 km", Double(s.ra) * p))
        BehaviourRow(icon: "exclamationmark.triangle.fill", color: Theme.warn, name: "Hard braking", count: "\(s.hb)", rate: String(format: "%.1f / 100 km", Double(s.hb) * p))
        BehaviourRow(icon: "exclamationmark.octagon.fill", color: Theme.bad, name: "Sudden braking", count: "\(s.sb)", rate: String(format: "%.1f / 100 km", Double(s.sb) * p))
        BehaviourRow(icon: "arrow.triangle.turn.up.right.diamond.fill", color: Theme.violet, name: "Harsh cornering", count: "\(s.co)", rate: String(format: "%.1f / 100 km", Double(s.co) * p))
        BehaviourRow(icon: "gauge.with.needle", color: Theme.pink, name: "Overspeed", count: "\(s.os)", rate: hms(s.osS) + " total")
        BehaviourRow(icon: "gauge.with.dots.needle.100percent", color: Theme.cyan, name: "Over-rev", count: "\(s.orv)", rate: nil)
        BehaviourRow(icon: "snowflake", color: Theme.acc, name: "Cold high-RPM", count: "\(s.cr)", rate: nil)
        BehaviourRow(icon: "timer", color: Theme.dim, name: "Long idle", count: "\(s.li)", rate: nil)
    }

    private func tips(_ ts: [Trip], _ s: StyleTotals) -> [String] {
        var out: [String] = []
        let idleFuel: Double = ts.reduce(0.0) { $0 + ($1.idleFuel ?? 0) }
        let idleShare = s.idleH / max(s.hours, 0.01)
        if idleShare > 0.15 { out.append(String(format: "Idle time is %.0f%% of driving – switch off during long waits (saved ≈ %.1f L).", idleShare * 100, idleFuel)) }
        if Double(s.hb + s.sb) * s.p100 > 3 { out.append("Frequent hard braking – keep a larger following distance and anticipate signals.") }
        if Double(s.ra) * s.p100 > 3 { out.append("Frequent rapid acceleration – smoother throttle can improve economy 10–20 %.") }
        if s.osS > 600 { out.append("Spent " + hms(s.osS) + " above \(store.vehicle.speedAlert) km/h – fuel use rises sharply above ~90 km/h.") }
        if s.cr > 0 { out.append("High RPM with a cold engine \(s.cr) time(s) – let the engine warm up gently.") }
        if Double(s.co) * s.p100 > 2 { out.append("Harsh cornering – slow down before bends.") }
        let due = store.dueList().filter { $0.overdue }
        if !due.isEmpty { out.append("Overdue service: " + due.map { $0.item.name }.joined(separator: ", ")) }
        if out.isEmpty { out.append("Great driving – no issues found in this period. 👍") }
        return out
    }

    @ViewBuilder private var fuelPurchases: some View {
        let since: Date = days == 0 ? .distantPast : Date().addingTimeInterval(-Double(days) * 86400)
        let logs = store.fuel.filter { $0.date >= since }
        if !logs.isEmpty {
            let q: Double = logs.reduce(0.0) { $0 + $1.litres }
            let c: Double = logs.reduce(0.0) { $0 + $1.cost }
            SectionTitle(text: "Fuel purchases", icon: "fuelpump.fill")
            CardBox {
                Text("\(logs.count) refuels · " + String(format: "%.1f L · %@%.0f", q, cur, c)).font(.system(size: 13)).foregroundColor(.white)
                Text("Avg price " + String(format: "%@%.2f/L", cur, c / max(q, 0.01))).font(.system(size: 13)).foregroundColor(Theme.dim)
            }
        }
    }

    // MARK: PDF

    private func report(_ ts: [Trip], _ s: StyleTotals) {
        let W: CGFloat = 595, H: CGFloat = 842, m: CGFloat = 40
        let km: Double = s.km
        let fuel: Double = ts.reduce(0.0) { $0 + $1.fuelL }
        let cost: Double = ts.reduce(0.0) { $0 + $1.cost(store.vehicle.fuelPrice) }
        var lines: [String] = []
        lines.append("Trips: \(ts.count)")
        lines.append("Distance: " + Units.distText(km, 1))
        lines.append(String(format: "Driving time: %.1f h", s.hours))
        lines.append(String(format: "Fuel used: %.1f L · economy %@", fuel, fuel > 0 ? String(format: "%.1f km/L", km / fuel) : "--"))
        lines.append("Fuel cost: " + cur + String(format: "%.0f", cost))
        lines.append("")
        lines.append("Driving behaviour (count · per 100 km)")
        lines.append(String(format: "Rapid acceleration %d · %.1f", s.ra, Double(s.ra) * s.p100))
        lines.append(String(format: "Hard braking %d · %.1f", s.hb, Double(s.hb) * s.p100))
        lines.append(String(format: "Sudden braking %d · %.1f", s.sb, Double(s.sb) * s.p100))
        lines.append(String(format: "Harsh cornering %d · %.1f", s.co, Double(s.co) * s.p100))
        lines.append("Overspeed \(s.os) · " + hms(s.osS) + " total")
        lines.append("Over-rev \(s.orv) · cold high-RPM \(s.cr) · long idle \(s.li)")
        lines.append("")
        let ax = StyleTotals.axes, rv = s.radar
        lines.append("Driving profile: " + ax.indices.map { ax[$0] + String(format: " %.0f", rv[$0]) }.joined(separator: " · "))
        lines.append("")
        lines.append("Suggestions")
        for t in tips(ts, s) { lines.append("• " + t) }
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: W, height: H)).pdfData { ctx in
            ctx.beginPage()
            var y: CGFloat = m
            let title = "Driving report – " + store.vehicle.name
            (title as NSString).draw(at: CGPoint(x: m, y: y), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 20)])
            y += 30
            let sub = (days == 0 ? "All time" : "Last \(days) days") + " · " + Date().text("dd MMM yyyy")
            (sub as NSString).draw(at: CGPoint(x: m, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.darkGray])
            y += 26
            for l in lines {
                let r = CGRect(x: m, y: y, width: W - 2 * m, height: 200)
                let h = (l as NSString).boundingRect(with: r.size, options: .usesLineFragmentOrigin, attributes: [.font: UIFont.systemFont(ofSize: 12)], context: nil).height
                if y + h > H - m { ctx.beginPage(); y = m }
                (l as NSString).draw(in: CGRect(x: m, y: y, width: W - 2 * m, height: h + 2), withAttributes: [.font: UIFont.systemFont(ofSize: 12)])
                y += max(h, 14) + 3
            }
            ("Dr. Vittu OBDII Pro – software developed by Dilip Kumar TD" as NSString).draw(at: CGPoint(x: m, y: H - m), withAttributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.gray])
        }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("Driving_report_" + Date().text("yyyyMMdd") + ".pdf")
        if (try? data.write(to: u)) != nil { share = PDFItem(url: u) }
    }
}
