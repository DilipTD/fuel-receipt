// ═══════════════════════════════════════════════════════════
// FILE: DrivingStyle.swift
// WHAT: Driving style score, radar and donut charts, per-trip behaviour (harsh braking,
//        acceleration, speeding).
// DEBUG: DrivingStyleView aggregates trips; TripBehaviourCard shows one trip. Thresholds are in
//        this file.
// ═══════════════════════════════════════════════════════════

import SwiftUI
import Charts
import UIKit

/// Six-axis driving profile (Smooth, Braking, Cornering, Speed, Idle, Engine), 0–100 each, like the Android RadarView.
struct RadarChart: View {
    let labels: [String]
    let values: [Double]
    var color: Color = Theme.violet
    var height: CGFloat = 240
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
        }.frame(height: height)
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
                    Text(center.loc).font(.system(size: 22, weight: .bold)).foregroundColor(.white)
                    Text(caption.loc).font(.system(size: 11)).foregroundColor(Theme.dim)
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
                Text(count.loc).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                if let r = rate { Text(r.loc).font(.system(size: 11)).foregroundColor(Theme.dim) }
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

/// Driving style / analysis page (same content as the Android AnalysisPage, laid out compactly).
struct DrivingStyleView: View {
    @EnvironmentObject var store: Store
    @AppStorage("styleDays") private var days = 30
    @State private var share: PDFItem?
    @State private var chart = 0

    private var cur: String { store.vehicle.currency }
    private let grid3 = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]
    private let grid2 = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    private func trips() -> [Trip] {
        let since: Date = days == 0 ? .distantPast : Date().addingTimeInterval(-Double(days) * 86400)
        return store.statTrips.filter { $0.start >= since }.sorted { $0.start < $1.start }
    }

    var body: some View {
        let ts = trips()
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Picker("", selection: $days) {
                    Text("7 days").tag(7); Text("30 days").tag(30); Text("90 days").tag(90); Text("All").tag(0)
                }.pickerStyle(.segmented)
                if ts.isEmpty {
                    Text("No trips in this period yet.").font(.system(size: 13)).foregroundColor(Theme.dim).padding(.top, 8)
                } else {
                    let s = StyleTotals(ts)
                    summary(ts, s)
                    charts(ts)
                    profile(s)
                    behaviour(s)
                    activity(ts, s)
                    tipsCard(ts, s)
                    fuelPurchases
                    Button { report(ts, s) } label: {
                        Label("Save monthly PDF report", systemImage: "doc.richtext").font(.system(size: 14, weight: .bold)).frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
            }.padding(.horizontal, 12).padding(.vertical, 10)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Driving style").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $share) { ShareSheet(items: [$0.url]) }
    }

    // MARK: compact pieces

    private func head(_ t: String, _ icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 13)).foregroundColor(Theme.acc)
            Text(LocalizedStringKey(t)).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
            Spacer()
        }
    }

    private func box<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) { c() }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func tile(_ v: String, _ l: String, _ c: Color = .white) -> some View {
        VStack(spacing: 1) {
            Text(v.loc).font(.system(size: 14, weight: .bold)).foregroundColor(c).lineLimit(1).minimumScaleFactor(0.6)
            Text(LocalizedStringKey(l)).font(.system(size: 10)).foregroundColor(Theme.dim).lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity).padding(.vertical, 6).background(Color.white.opacity(0.04)).clipShape(RoundedRectangle(cornerRadius: 9))
    }

    private func scoreColor(_ s: Int) -> Color { s >= 85 ? Theme.good : (s >= 65 ? Theme.acc : Theme.bad) }

    private func summary(_ ts: [Trip], _ s: StyleTotals) -> some View {
        let km: Double = s.km
        let fuel: Double = ts.reduce(0.0) { $0 + $1.fuelL }
        let cost: Double = ts.reduce(0.0) { $0 + $1.cost(store.vehicle.fuelPrice) }
        let idleFuel: Double = ts.reduce(0.0) { $0 + ($1.idleFuel ?? 0) }
        let co2: Double = ts.reduce(0.0) { $0 + $1.co2Kg }
        let wsum: Double = ts.reduce(0.0) { $0 + Double($1.driveScore) * $1.distanceKm }
        let score = Int(wsum / max(km, 0.1))
        let b100: Double? = ts.compactMap { $0.best0100 }.filter { $0 > 0 }.min()
        let idlePct: Double = s.idleH / max(s.hours, 0.01) * 100
        return box {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.08), lineWidth: 6)
                    Circle().trim(from: 0, to: CGFloat(score) / 100).stroke(scoreColor(score), style: StrokeStyle(lineWidth: 6, lineCap: .round)).rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text("\(score)").font(.system(size: 20, weight: .bold)).foregroundColor(.white)
                        Text("score").font(.system(size: 9)).foregroundColor(Theme.dim)
                    }
                }.frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.vehicle.name.loc).font(.system(size: 15, weight: .bold)).foregroundColor(.white).lineLimit(1)
                    Text((days == 0 ? "All time".loc : Lf("Last %@ days", "\(days)")) + " · " + Lf("%@ trips · distance-weighted", "\(ts.count)")).font(.system(size: 11)).foregroundColor(Theme.dim)
                }
                Spacer(minLength: 0)
            }
            LazyVGrid(columns: grid3, spacing: 6) {
                tile(Units.distText(km, 0), "Distance")
                tile(String(format: "%.1f h", s.hours), "Driving time")
                tile(String(format: "%.0f%%", idlePct), "Idle share", idlePct > 15 ? Theme.warn : .white)
                tile(String(format: "%.1f L", fuel), "Fuel used")
                tile(fuel > 0 ? Units.econText(km / fuel) : "--", "Economy", Theme.good)
                tile(cur + String(format: "%.0f", cost), "Fuel cost")
                tile(String(format: "%@%.2f", cur, km > 0 ? cost / km : 0), "Cost / km")
                tile(String(format: "%.2f L", idleFuel), "Idle fuel")
                tile(String(format: "%.1f kg", co2), "CO2")
                tile(String(format: "%.0f %@", Units.speed(km / max(s.hours, 0.01)), Units.speedLabel), "Avg speed")
                tile(String(format: "%.0f %@", Units.speed(ts.map { $0.maxSpeed }.max() ?? 0), Units.speedLabel), "Max speed")
                tile(b100.map { String(format: "%.1f s", $0) } ?? "--", "Best 0-100")
            }
        }
    }

    private func dayRows() -> [(String, Double)] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return (0..<14).reversed().map { i in
            let st = cal.date(byAdding: .day, value: -i, to: today) ?? today
            let e = st.addingTimeInterval(86400)
            let km: Double = store.statTrips.filter { $0.start >= st && $0.start < e }.reduce(0.0) { $0 + $1.distanceKm }
            return (st.text("d"), km)
        }
    }

    private func charts(_ ts: [Trip]) -> some View {
        box {
            Picker("", selection: $chart) { Text("km / day").tag(0); Text("Economy").tag(1); Text("Score").tag(2) }.pickerStyle(.segmented)
            if chart == 0 {
                let rows = dayRows()
                Chart(Array(rows.enumerated()), id: \.offset) { i, r in
                    BarMark(x: .value("d", "\(i)·" + r.0), y: .value("km", r.1)).foregroundStyle(Theme.acc).cornerRadius(2)
                }
                .chartXAxis { AxisMarks { v in AxisValueLabel { if let x = v.as(String.self) { Text(x.components(separatedBy: "·").last ?? x).font(.system(size: 8)) } } } }
                .frame(height: 110)
            } else {
                let d: [Double] = chart == 1 ? ts.compactMap { $0.kmpl } : ts.map { Double($0.driveScore) }
                let c: Color = chart == 1 ? Theme.good : Theme.warn
                if d.count >= 2 {
                    Chart(Array(d.enumerated()), id: \.offset) { i, v in
                        LineMark(x: .value("n", i), y: .value("v", v)).foregroundStyle(c).interpolationMethod(.monotone)
                        PointMark(x: .value("n", i), y: .value("v", v)).foregroundStyle(c).symbolSize(14)
                    }.chartXAxis(.hidden).frame(height: 110)
                } else { Text("Needs two or more drives.").font(.system(size: 12)).foregroundColor(Theme.dim).frame(height: 40) }
            }
        }
    }

    private func profile(_ s: StyleTotals) -> some View {
        box {
            head("Driving profile", "waveform.path.ecg")
            HStack(alignment: .center, spacing: 6) {
                RadarChart(labels: StyleTotals.axes, values: s.radar, height: 190).frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 3) {
                    ZStack {
                        let total: Double = s.donut.reduce(0.0) { $0 + $1.1 }
                        Circle().stroke(Color.white.opacity(0.08), lineWidth: 10)
                        ForEach(Array(s.donut.enumerated()), id: \.offset) { i, p in
                            let a: Double = total > 0 ? s.donut.prefix(i).reduce(0.0) { $0 + $1.1 } / total : 0
                            Circle().trim(from: a, to: total > 0 ? a + p.1 / total : 0).stroke(p.2, lineWidth: 10).rotationEffect(.degrees(-90))
                        }
                        VStack(spacing: 0) {
                            Text("\(s.events)").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                            Text("events").font(.system(size: 8)).foregroundColor(Theme.dim)
                        }
                    }.frame(width: 70, height: 70).frame(maxWidth: .infinity)
                    ForEach(Array(s.donut.enumerated()), id: \.offset) { _, p in
                        HStack(spacing: 4) {
                            Circle().fill(p.2).frame(width: 6, height: 6)
                            Text(LocalizedStringKey(p.0)).font(.system(size: 9.5)).foregroundColor(Theme.dim).lineLimit(1)
                            Spacer(minLength: 2)
                            Text(String(format: "%.0f", p.1)).font(.system(size: 9.5, weight: .bold)).foregroundColor(.white)
                        }
                    }
                }.frame(width: 120)
            }
        }
    }

    private func bTile(_ icon: String, _ c: Color, _ name: String, _ n: Int, _ sub: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 12)).foregroundColor(c).frame(width: 22, height: 22).background(c.opacity(0.15)).clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 0) {
                Text(LocalizedStringKey(name)).font(.system(size: 11)).foregroundColor(Theme.dim).lineLimit(1).minimumScaleFactor(0.7)
                HStack(spacing: 4) {
                    Text("\(n)").font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                    Text(sub.loc).font(.system(size: 10)).foregroundColor(Theme.dim).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            Spacer(minLength: 0)
        }.padding(6).background(Color.white.opacity(0.04)).clipShape(RoundedRectangle(cornerRadius: 9))
    }

    private func per(_ n: Int, _ p: Double) -> String { String(format: "%.1f/100km", Double(n) * p) }

    private func behaviour(_ s: StyleTotals) -> some View {
        let p = s.p100
        return box {
            head("Driving behaviour", "list.bullet")
            LazyVGrid(columns: grid2, spacing: 6) {
                bTile("bolt.fill", Theme.orange, "Rapid acceleration", s.ra, per(s.ra, p))
                bTile("exclamationmark.triangle.fill", Theme.warn, "Hard braking", s.hb, per(s.hb, p))
                bTile("exclamationmark.octagon.fill", Theme.bad, "Sudden braking", s.sb, per(s.sb, p))
                bTile("arrow.triangle.turn.up.right.diamond.fill", Theme.violet, "Harsh cornering", s.co, per(s.co, p))
                bTile("gauge.with.needle", Theme.pink, "Overspeed", s.os, hms(s.osS))
                bTile("gauge.with.dots.needle.100percent", Theme.cyan, "Over-rev", s.orv, "")
                bTile("snowflake", Theme.acc, "Cold high-RPM", s.cr, "")
                bTile("timer", Theme.dim, "Long idle", s.li, "")
            }
        }
    }

    private func heatCells() -> ([Double], Int) {
        let cal = Calendar.current
        let start = cal.date(byAdding: .day, value: -83, to: cal.startOfDay(for: Date())) ?? Date()
        var arr = [Double](repeating: 0, count: 84)
        for t in store.statTrips where t.start >= start {
            let i = Int(t.start.timeIntervalSince(start) / 86400)
            if i >= 0 && i < 84 { arr[i] += t.distanceKm }
        }
        let wd = (cal.component(.weekday, from: start) + 5) % 7
        return (arr, wd)
    }

    private func heatColor(_ v: Double?, _ mx: Double) -> Color {
        guard let v = v else { return .clear }
        if v <= 0 { return Color.white.opacity(0.06) }
        return Theme.good.opacity(0.25 + 0.75 * min(1, v / mx))
    }

    private func chips(_ ts: [Trip], _ s: StyleTotals, _ arr: [Double]) -> [(String, String, Color)] {
        var streak = 0
        var i = arr[83] > 0 ? 83 : 82
        while i >= 0 && arr[i] > 0 { streak += 1; i -= 1 }
        let active = arr.filter { $0 > 0 }.count
        let wsum: Double = ts.reduce(0.0) { $0 + Double($1.driveScore) * $1.distanceKm }
        let score = wsum / max(s.km, 0.1)
        var out: [(String, String, Color)] = [("\(streak)-day streak", "flag.fill", streak >= 3 ? Theme.orange : Theme.dim), ("\(active) active days", "calendar", Theme.acc)]
        if score >= 85 && s.km > 50 { out.append(("Smooth operator", "shield.fill", Theme.good)) }
        if s.idleH / max(s.hours, 0.01) < 0.10 && s.km > 50 { out.append(("Idle-free", "leaf.fill", Theme.cyan)) }
        if Double(s.hb + s.sb) * s.p100 < 1 && s.km > 50 { out.append(("Calm braker", "checkmark.circle.fill", Theme.violet)) }
        if s.km >= 1000 { out.append(("1000 km club", "road.lanes", Theme.pink)) }
        return out
    }

    private func activity(_ ts: [Trip], _ s: StyleTotals) -> some View {
        let (arr, offset) = heatCells()
        let mx = max(arr.max() ?? 1, 1)
        let cells: [Double?] = Array(repeating: nil, count: offset) + arr.map { Optional($0) }
        let cols = Int((Double(cells.count) / 7).rounded(.up))
        let ch = chips(ts, s, arr)
        return box {
            head("Activity – last 12 weeks", "calendar")
            HStack(alignment: .top, spacing: 2) {
                ForEach(0..<cols, id: \.self) { c in
                    VStack(spacing: 2) {
                        ForEach(0..<7, id: \.self) { r in
                            let k = c * 7 + r
                            RoundedRectangle(cornerRadius: 2).fill(heatColor(k < cells.count ? cells[k] : nil, mx)).frame(height: 13).frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            LazyVGrid(columns: grid2, spacing: 5) {
                ForEach(Array(ch.enumerated()), id: \.offset) { _, c in
                    Label(c.0.loc, systemImage: c.1).font(.system(size: 11, weight: .semibold)).foregroundColor(c.2).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity).padding(.vertical, 5).background(c.2.opacity(0.15)).clipShape(Capsule())
                }
            }
        }
    }

    private func tipsCard(_ ts: [Trip], _ s: StyleTotals) -> some View {
        box {
            head("Suggestions", "lightbulb.fill")
            ForEach(Array(tips(ts, s).enumerated()), id: \.offset) { _, t in
                Text("• " + t).font(.system(size: 12)).foregroundColor(.white)
            }
        }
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
            box {
                head("Fuel purchases", "fuelpump.fill")
                LazyVGrid(columns: grid3, spacing: 6) {
                    tile("\(logs.count)", "Refuels")
                    tile(String(format: "%.1f L", q), "Fuel")
                    tile(String(format: "%@%.2f/L", cur, c / max(q, 0.01)), "Avg price")
                }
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
        lines.append(String(format: "Fuel used: %.1f L · economy %@", fuel, fuel > 0 ? Units.econText(km / fuel) : "--"))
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
