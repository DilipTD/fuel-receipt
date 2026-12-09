// DrivingStyleUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in DrivingStyle.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in DrivingStyle.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import Charts
import UIKit

// MARK: - RadarChart: layout

extension RadarChart {

    // Layout part: body
    @ViewBuilder var body: some View {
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

    // Layout part: poly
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

// MARK: - BehaviourRow: layout

extension BehaviourRow {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - TripBehaviourCard: layout

extension TripBehaviourCard {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - DrivingStyleView: layout

extension DrivingStyleView {

    // Layout part: body
    @ViewBuilder var body: some View {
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

    // Layout part: head
    func head(_ t: String, _ icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 13)).foregroundColor(Theme.acc)
            Text(LocalizedStringKey(t)).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
            Spacer()
        }
    }

    // Layout part: box
    func box<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) { c() }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // Layout part: tile
    func tile(_ v: String, _ l: String, _ c: Color = .white) -> some View {
        VStack(spacing: 1) {
            Text(v.loc).font(.system(size: 14, weight: .bold)).foregroundColor(c).lineLimit(1).minimumScaleFactor(0.6)
            Text(LocalizedStringKey(l)).font(.system(size: 10)).foregroundColor(Theme.dim).lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity).padding(.vertical, 6).background(Color.white.opacity(0.04)).clipShape(RoundedRectangle(cornerRadius: 9))
    }

    // Layout part: scoreColor
    func scoreColor(_ s: Int) -> Color { s >= 85 ? Theme.good : (s >= 65 ? Theme.acc : Theme.bad) }

    // Layout part: summary
    func summary(_ ts: [Trip], _ s: StyleTotals) -> some View {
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

    // Layout part: charts
    func charts(_ ts: [Trip]) -> some View {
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

    // Layout part: profile
    func profile(_ s: StyleTotals) -> some View {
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

    // Layout part: bTile
    func bTile(_ icon: String, _ c: Color, _ name: String, _ n: Int, _ sub: String) -> some View {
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

    // Layout part: behaviour
    func behaviour(_ s: StyleTotals) -> some View {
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

    // Layout part: heatColor
    func heatColor(_ v: Double?, _ mx: Double) -> Color {
        guard let v = v else { return .clear }
        if v <= 0 { return Color.white.opacity(0.06) }
        return Theme.good.opacity(0.25 + 0.75 * min(1, v / mx))
    }

    // Layout part: activity
    func activity(_ ts: [Trip], _ s: StyleTotals) -> some View {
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

    // Layout part: tipsCard
    func tipsCard(_ ts: [Trip], _ s: StyleTotals) -> some View {
        box {
            head("Suggestions", "lightbulb.fill")
            ForEach(Array(tips(ts, s).enumerated()), id: \.offset) { _, t in
                Text("• " + t).font(.system(size: 12)).foregroundColor(.white)
            }
        }
    }

    // Layout part: fuelPurchases
    @ViewBuilder var fuelPurchases: some View {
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

}
