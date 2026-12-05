// FILE: StatsMore.swift
// WHAT: Statistics hub extras – speed charts, ranked trip lists (avg speed, distance, elevation, G-force), sprint records,
//       top driving days, cities explored, compare trips, GPX imports, trip videos, period insights and the Stats Card share editor.
// DEBUG: StatCalc.* derive elevation / G-force / speed buckets from the saved track; Cities geocodes trip starts once and caches them.

import SwiftUI
import CoreLocation
import UniformTypeIdentifiers

// MARK: - Calculations from the saved GPS track

enum StatCalc {
    private static var elev: [UUID: Double] = [:]
    private static var gf: [UUID: (Double, Double)] = [:]

    @MainActor static func elevation(_ t: Trip, _ store: Store) -> Double {
        if let c = elev[t.id] { return c }
        let alts = store.track(t.id).compactMap { $0.pids?["FFA1"] }
        var gain = 0.0, ref = alts.first ?? 0
        for a in alts { if a - ref >= 2 { gain += a - ref; ref = a } else if a < ref { ref = a } }
        elev[t.id] = gain; return gain
    }

    /// (max acceleration g, max braking g) from the speed trace, GPS speed so cornering is not included.
    @MainActor static func gforce(_ t: Trip, _ store: Store) -> (Double, Double) {
        if let c = gf[t.id] { return c }
        let p = store.track(t.id)
        var a = 0.0, b = 0.0
        if p.count > 2 {
            for i in 1..<p.count {
                let dt = p[i].t - p[i - 1].t
                guard dt > 0.4, dt < 3 else { continue }
                let g = (p[i].speed - p[i - 1].speed) / 3.6 / dt / 9.81
                if g > 0 { a = max(a, min(g, 1.2)) } else { b = max(b, min(-g, 1.5)) }
            }
        }
        gf[t.id] = (a, b); return (a, b)
    }

    static let speedEdges: [Double] = [0, 20, 40, 60, 80]
    /// seconds and km in 0–20, 20–40, 40–60, 60–80, 80+ km/h
    @MainActor static func atSpeed(_ trips: [Trip], _ store: Store) -> (time: [Double], km: [Double]) {
        var tm = Array(repeating: 0.0, count: 5), km = Array(repeating: 0.0, count: 5)
        for t in trips {
            let p = store.track(t.id)
            guard p.count > 1 else { continue }
            for i in 1..<p.count {
                let dt = min(p[i].t - p[i - 1].t, 5)
                guard dt > 0 else { continue }
                let v = p[i].speed
                let k = v >= 80 ? 4 : v >= 60 ? 3 : v >= 40 ? 2 : v >= 20 ? 1 : 0
                tm[k] += dt; km[k] += v / 3600 * dt
            }
        }
        return (tm, km)
    }

    static let binLabels = ["0-30", "30-60", "60-90", "90-120", "120-150", "150+"]
    static func maxBins(_ trips: [Trip]) -> [Double] {
        var b = Array(repeating: 0.0, count: 6)
        for t in trips where t.maxSpeed > 0 { b[min(5, Int(t.maxSpeed / 30))] += 1 }
        return b
    }

    static func hours(_ trips: [Trip]) -> [Double] {
        var h = Array(repeating: 0.0, count: 24)
        for t in trips { h[Calendar.current.component(.hour, from: t.start)] += 1 }
        return h
    }
    static func weekdayDist(_ trips: [Trip]) -> ([Double], [Double]) {
        var d = Array(repeating: 0.0, count: 7), n = Array(repeating: 0.0, count: 7)
        for t in trips { let w = (Calendar.current.component(.weekday, from: t.start) + 5) % 7; d[w] += Units.dist(t.distanceKm); n[w] += 1 }
        return (d, n)
    }
}

// MARK: - Cities (reverse geocoded once, cached)

@MainActor
final class Cities: ObservableObject {
    static let shared = Cities()
    @Published private(set) var byTrip: [String: String] = UserDefaults.standard.dictionary(forKey: "tripCities") as? [String: String] ?? [:]
    private let geo = CLGeocoder()
    private var busy = false

    func city(_ t: Trip) -> String? { byTrip[t.id.uuidString] }

    func resolve(_ trips: [Trip], _ store: Store) {
        guard !busy else { return }
        guard let t = trips.first(where: { byTrip[$0.id.uuidString] == nil }) else { return }
        guard let p = store.track(t.id).first(where: { $0.lat != 0 || $0.lon != 0 }) else { byTrip[t.id.uuidString] = ""; save(); resolve(trips, store); return }
        busy = true
        geo.reverseGeocodeLocation(CLLocation(latitude: p.lat, longitude: p.lon)) { [weak self] pl, err in
            Task { @MainActor in
                guard let self else { return }
                self.busy = false
                if err != nil && pl == nil { return }     // try again later (offline / rate limit)
                let c = pl?.first
                self.byTrip[t.id.uuidString] = c?.locality ?? c?.subAdministrativeArea ?? c?.administrativeArea ?? ""
                self.save()
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                self.resolve(trips, store)
            }
        }
    }
    private func save() { UserDefaults.standard.set(byTrip, forKey: "tripCities") }
}

// MARK: - Shared pieces

struct SxHeaderCard: View {
    let icon: String, color: Color, title: String, text: String
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 18)).foregroundColor(color).frame(width: 40, height: 40).background(color.opacity(0.18)).clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(LocalizedStringKey(title)).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                Text(LocalizedStringKey(text)).font(.system(size: 12)).foregroundColor(Theme.dim)
            }
            Spacer(minLength: 0)
        }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct SxRankRow: View {
    let rank: Int, date: Date, sub: String, meta: String, value: String
    var color: Color = Theme.cyan
    var body: some View {
        HStack(spacing: 12) {
            Text("#\(rank)").font(.system(size: 13, weight: .bold)).foregroundColor(rank == 1 ? Theme.good : Theme.orange).frame(width: 34, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(SxFmt.day(date)).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                    if !sub.isEmpty { Text(sub).font(.system(size: 11)).foregroundColor(Theme.dim).lineLimit(1) }
                }
                Text(meta).font(.system(size: 11)).foregroundColor(Theme.dim)
            }
            Spacer()
            Text(value).font(.system(size: 17, weight: .bold)).foregroundColor(rank == 1 ? color : .white)
        }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct SxDonut: View {
    let parts: [Double]
    let colors: [Color] = [Color(red: 1, green: 0.82, blue: 0.2), Color(red: 1, green: 0.68, blue: 0.2), Color(red: 1, green: 0.55, blue: 0.2), Color(red: 1, green: 0.42, blue: 0.25), Color(red: 0.9, green: 0.25, blue: 0.25)]
    let center: String, sub: String
    var body: some View {
        let total = max(parts.reduce(0, +), 0.0001)
        ZStack {
            ForEach(parts.indices, id: \.self) { i in
                let from = parts[..<i].reduce(0, +) / total, to = parts[...i].reduce(0, +) / total
                Circle().trim(from: from, to: max(from, to - 0.004)).stroke(colors[i], style: StrokeStyle(lineWidth: 16, lineCap: .butt)).rotationEffect(.degrees(-90))
            }
            VStack(spacing: 0) { Text(center).font(.system(size: 20, weight: .bold)).foregroundColor(.white); Text(sub).font(.system(size: 10)).foregroundColor(Theme.dim) }
        }.frame(width: 110, height: 110).padding(8)
    }
}

/// Speed distribution (trips by top speed) + time / distance at speed.
struct SxSpeedCards: View {
    @EnvironmentObject var store: Store
    let trips: [Trip]
    @State private var showDist = false
    var body: some View {
        let bins = StatCalc.maxBins(trips)
        let at = StatCalc.atSpeed(trips, store)
        let vals = showDist ? at.km : at.time
        let total = vals.reduce(0, +)
        let labs = ["0–20", "20–40", "40–60", "60–80", "80+"]
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Speed Distribution").font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                Text("Number of trips by max speed reached (\(Units.speedLabel))").font(.system(size: 11)).foregroundColor(Theme.dim)
            }
            CardBox { SxBars(values: bins, labels: StatCalc.binLabels, color: Theme.orange) }
            CardBox {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) { Text(showDist ? "Distance at Speed" : "Time at Speed").font(.system(size: 15, weight: .semibold)).foregroundColor(.white); Text(Units.speedLabel).font(.system(size: 11)).foregroundColor(Theme.dim) }
                        Spacer()
                        Picker("", selection: $showDist) { Text("Time").tag(false); Text("Distance").tag(true) }.pickerStyle(.segmented).frame(width: 150)
                    }
                    HStack(spacing: 10) {
                        SxDonut(parts: vals, center: showDist ? String(format: "%.1f", Units.dist(total)) : SxFmt.dur(total), sub: showDist ? Units.distLabel : "Total")
                        VStack(spacing: 6) {
                            ForEach(0..<5, id: \.self) { i in
                                HStack(spacing: 6) {
                                    Circle().fill(SxDonut(parts: [], center: "", sub: "").colors[i]).frame(width: 7, height: 7)
                                    Text(labs[i]).font(.system(size: 12)).foregroundColor(.white)
                                    Spacer()
                                    Text(showDist ? String(format: "%.2f %@", Units.dist(vals[i]), Units.distLabel) : SxFmt.dur(vals[i])).font(.system(size: 11, design: .monospaced)).foregroundColor(Theme.dim)
                                    Text(String(format: "%.0f%%", total > 0 ? vals[i] / total * 100 : 0)).font(.system(size: 11, design: .monospaced)).foregroundColor(Theme.dim).frame(width: 34, alignment: .trailing)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Ranked pages (average speed, distance, elevation gain, max G-force, max speed)

struct SxRankedView: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var cities = Cities.shared
    let kind: String
    @State private var braking = false

    private var title: String { ["max": "Max Speed", "avg": "Average Speed", "dist": "Distance", "elev": "Elevation Gain", "g": "Max G-Force"][kind] ?? "" }
    private var info: (String, String, Color) {
        switch kind {
        case "avg": return ("gauge.medium", "The average speed maintained throughout each trip, excluding time spent stationary.", Theme.cyan)
        case "dist": return ("road.lanes", "Total distance covered per trip. Ranked from longest to shortest journey.", Theme.acc)
        case "elev": return ("mountain.2.fill", "Total elevation gained during each trip - the sum of all uphill sections climbed.", Theme.good)
        case "g": return ("waveform.path.ecg", "The hardest acceleration and braking in each trip. Measured via GPS, so cornering is not included.", Theme.pink)
        default: return ("speedometer", "The highest speed reached in each trip, ranked from fastest to slowest.", Theme.orange)
        }
    }
    private func val(_ t: Trip) -> Double {
        switch kind {
        case "avg": return t.avgSpeed
        case "dist": return t.distanceKm
        case "elev": return StatCalc.elevation(t, store)
        case "g": let g = StatCalc.gforce(t, store); return braking ? g.1 : g.0
        default: return t.maxSpeed
        }
    }
    private func text(_ v: Double) -> String {
        switch kind {
        case "avg", "max": return SxFmt.spd(v)
        case "dist": return SxFmt.dist(v)
        case "elev": return String(format: "%.0f m", v)
        default: return String(format: "%.2f G", v)
        }
    }

    var body: some View {
        let ranked = store.statTrips.map { ($0, val($0)) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.prefix(10).map { $0 }
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SxHeaderCard(icon: info.0, color: info.2, title: title, text: info.1)
                if kind == "g" { Picker("", selection: $braking) { Text("Acceleration").tag(false); Text("Braking").tag(true) }.pickerStyle(.segmented) }
                Text(LocalizedStringKey(title)).font(.system(size: 17, weight: .bold)).foregroundColor(.white).padding(.top, 4)
                if ranked.isEmpty { Text("Complete trips to see records here.").font(.system(size: 13)).foregroundColor(Theme.dim).padding(.top, 12) }
                ForEach(Array(ranked.enumerated()), id: \.offset) { i, r in
                    SxRankRow(rank: i + 1, date: r.0.start, sub: cities.city(r.0) ?? "", meta: SxFmt.dur(r.0.durationS) + " · " + SxFmt.dist(r.0.distanceKm), value: text(r.1), color: kind == "g" ? (braking ? Theme.bad : Theme.good) : info.2)
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(LocalizedStringKey(title)).navigationBarTitleDisplayMode(.inline)
        .onAppear { cities.resolve(store.statTrips, store) }
    }
}

// MARK: - Sprint records

struct SxSprintView: View {
    @EnvironmentObject var store: Store
    @State private var test = 100
    private func best(_ t: Trip) -> Double? { test == 100 ? (t.best0100 ?? 0) > 0 ? t.best0100 : nil : nil }
    static func count(_ trips: [Trip]) -> Int { trips.filter { ($0.best0100 ?? 0) > 0 }.count }
    var body: some View {
        let ranked = store.statTrips.compactMap { t in best(t).map { (t, $0) } }.sorted { $0.1 < $1.1 }.prefix(10).map { $0 }
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SxHeaderCard(icon: "bolt.fill", color: Theme.cyan, title: "How Sprint Records work", text: "Sprints are timed automatically whenever you accelerate from a standstill. The fastest times are listed first.")
                Text("0 → 100 \(Units.speedLabel)").font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                if ranked.isEmpty { Text("No sprints recorded yet. Accelerate from a standstill to 100 km/h on a quiet, legal road.").font(.system(size: 13)).foregroundColor(Theme.dim) }
                ForEach(Array(ranked.enumerated()), id: \.offset) { i, r in
                    SxRankRow(rank: i + 1, date: r.0.start, sub: "", meta: SxFmt.dist(r.0.distanceKm), value: String(format: "%.2f s", r.1), color: Theme.cyan)
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Sprint Records").navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Top driving days

struct SxTopDaysView: View {
    @EnvironmentObject var store: Store
    static func days(_ trips: [Trip]) -> [(Date, [Trip])] {
        let c = Calendar.current
        return Dictionary(grouping: trips) { c.startOfDay(for: $0.start) }.map { ($0.key, $0.value) }
            .sorted { $0.1.reduce(0) { $0 + $1.distanceKm } > $1.1.reduce(0) { $0 + $1.distanceKm } }
    }
    var body: some View {
        let d = Array(Self.days(store.statTrips).prefix(10))
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Top Driving Days").font(.system(size: 28, weight: .bold)).foregroundColor(.white)
                VStack(spacing: 6) {
                    Image(systemName: "road.lanes").font(.system(size: 26)).foregroundColor(Theme.cyan)
                    Text("Your Longest Days").font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                    Text("The 10 days you drove the most distance, ranked from highest to lowest.").font(.system(size: 12)).foregroundColor(Theme.dim).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity).padding(16).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                ForEach(Array(d.enumerated()), id: \.offset) { i, r in
                    let km = r.1.reduce(0) { $0 + $1.distanceKm }
                    HStack(spacing: 12) {
                        Text("#\(i + 1)").font(.system(size: 13, weight: .bold)).foregroundColor(Theme.orange).frame(width: 34, alignment: .leading)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(String(format: "%.1f %@", Units.dist(km), Units.distLabel)).font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                            Text(r.0.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()) + " · \(r.1.count) trip\(r.1.count == 1 ? "" : "s") · " + SxFmt.dur(r.1.reduce(0) { $0 + $1.durationS })).font(.system(size: 11)).foregroundColor(Theme.dim)
                        }
                        Spacer()
                    }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Cities explored

struct SxCitiesView: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var cities = Cities.shared
    @State private var scope = 0
    @State private var recent = false
    private static let goals = [3, 5, 10, 25, 50, 100]

    var body: some View {
        let now = Date()
        let c = Calendar.current
        let list = store.statTrips.filter { t in
            scope == 0 ? true : scope == 1 ? c.isDate(t.start, equalTo: now, toGranularity: .year) : c.isDate(t.start, equalTo: now, toGranularity: .month)
        }
        let named: [(Trip, String)] = list.compactMap { t in (cities.city(t) ?? "").isEmpty ? nil : (t, cities.city(t)!) }
        let grouped = Dictionary(grouping: named, by: { $0.1 })
        let count = grouped.count
        let goal = Self.goals.first { $0 > count } ?? (count + 50)
        let latest = named.max { $0.0.start < $1.0.start }
        let rows = grouped.map { (name: $0.key, n: $0.value.count, last: $0.value.map { $0.0.start }.max() ?? .distantPast) }
            .sorted { recent ? $0.last > $1.last : ($0.n, $0.last) > ($1.n, $1.last) }
        ScrollView {
            VStack(spacing: 12) {
                Picker("", selection: $scope) { Text("All Time").tag(0); Text("Year").tag(1); Text("Month").tag(2) }.pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(count)").font(.system(size: 54, weight: .bold)).foregroundColor(.white)
                    Text("cities explored").font(.system(size: 13)).foregroundColor(Theme.dim)
                    HStack(spacing: 8) {
                        Image(systemName: "flag.checkered").foregroundColor(Theme.cyan)
                        ProgressView(value: min(1, Double(count) / Double(goal))).tint(Theme.cyan)
                        Text("\(count)/\(goal)").font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
                    }
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                if let l = latest {
                    HStack { VStack(alignment: .leading, spacing: 3) { Text("LATEST").font(.system(size: 10, weight: .semibold)).foregroundColor(Theme.dim); Text(l.1).font(.system(size: 16, weight: .semibold)).foregroundColor(.white) }; Spacer(); Text(SxFmt.day(l.0.start)).font(.system(size: 12)).foregroundColor(Theme.dim) }
                        .padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                Picker("", selection: $recent) { Text("Most Visited").tag(false); Text("Most Recent").tag(true) }.pickerStyle(.segmented)
                ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                    HStack(spacing: 12) {
                        Text("\(i + 1)").font(.system(size: 13, weight: .bold)).foregroundColor(.black).frame(width: 26, height: 26).background(i == 0 ? Theme.warn : Theme.dim).clipShape(Circle())
                        VStack(alignment: .leading, spacing: 2) { Text(r.name).font(.system(size: 15, weight: .semibold)).foregroundColor(.white); Text(SxFmt.day(r.last)).font(.system(size: 11)).foregroundColor(Theme.dim) }
                        Spacer()
                        Text("\(r.n) trip\(r.n == 1 ? "" : "s")").font(.system(size: 12)).foregroundColor(Theme.dim)
                    }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                if cities.byTrip.count < store.statTrips.count { Text("Finding the cities of your trips…").font(.system(size: 12)).foregroundColor(Theme.dim) }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Cities Explored").navigationBarTitleDisplayMode(.inline)
        .onAppear { cities.resolve(store.statTrips, store) }
    }
    static func count(_ store: Store) -> Int { Set(store.statTrips.compactMap { Cities.shared.city($0) }.filter { !$0.isEmpty }).count }
}

// MARK: - Trip library: compare, GPX imports, videos

struct SxCompareView: View {
    @EnvironmentObject var store: Store
    @State private var a: Trip?
    @State private var b: Trip?
    @State private var picking: Int?

    private func row(_ label: String, _ x: String, _ y: String) -> some View {
        HStack { Text(LocalizedStringKey(label)).font(.system(size: 13)).foregroundColor(Theme.dim).frame(width: 90, alignment: .leading); Spacer(); Text(x).font(.system(size: 14, weight: .semibold)).foregroundColor(.white); Spacer(); Text(y).font(.system(size: 14, weight: .semibold)).foregroundColor(Theme.orange) }
    }
    private func slot(_ n: String, _ t: Trip?, _ color: Color, _ which: Int) -> some View {
        Button { picking = which } label: {
            HStack(spacing: 12) {
                Text(n).font(.system(size: 14, weight: .bold)).foregroundColor(color).frame(width: 32, height: 32).background(color.opacity(0.18)).clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) { Text(t.map { "Trip " + $0.start.text("dd MMM yy HH:mm") } ?? "Trip \(n)").foregroundColor(.white).font(.system(size: 15, weight: .semibold)); Text(t == nil ? "Tap to choose a trip" : SxFmt.dist(t!.distanceKm) + " · " + SxFmt.dur(t!.durationS)).font(.system(size: 11)).foregroundColor(Theme.dim) }
                Spacer(); Image(systemName: "chevron.right").foregroundColor(Theme.dim)
            }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                SxHeaderCard(icon: "arrow.left.arrow.right", color: Theme.cyan, title: "Compare two trips side-by-side", text: "Pick two trips to see every difference in distance, speed, time and fuel.")
                slot("A", a, Theme.cyan, 1)
                Text("VS").font(.system(size: 11, weight: .semibold)).foregroundColor(Theme.dim)
                slot("B", b, Theme.orange, 2)
                if let x = a, let y = b {
                    VStack(spacing: 12) {
                        row("Distance", SxFmt.dist(x.distanceKm), SxFmt.dist(y.distanceKm))
                        row("Duration", SxFmt.dur(x.durationS), SxFmt.dur(y.durationS))
                        row("Avg speed", SxFmt.spd(x.avgSpeed), SxFmt.spd(y.avgSpeed))
                        row("Max speed", SxFmt.spd(x.maxSpeed), SxFmt.spd(y.maxSpeed))
                        row("Idle", SxFmt.dur(x.idleS), SxFmt.dur(y.idleS))
                        row("Fuel", String(format: "%.2f L", x.fuelL), String(format: "%.2f L", y.fuelL))
                        row("Economy", x.kmpl.map { Units.econText($0) } ?? "--", y.kmpl.map { Units.econText($0) } ?? "--")
                        row("Score", "\(x.driveScore)", "\(y.driveScore)")
                        Divider().background(Color.white.opacity(0.1))
                        row("Difference", String(format: "%+.1f %@", Units.dist(y.distanceKm - x.distanceKm), Units.distLabel), SxFmt.dur(abs(y.durationS - x.durationS)) + (y.durationS < x.durationS ? " faster" : " slower"))
                    }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Compare Trips").navigationBarTitleDisplayMode(.inline)
        .sheet(item: Binding(get: { picking.map { PickBox(id: $0) } }, set: { picking = $0?.id })) { box in
            NavigationStack {
                List(store.trips.sorted { $0.start > $1.start }) { t in
                    Button { if box.id == 1 { a = t } else { b = t }; picking = nil } label: {
                        VStack(alignment: .leading) { Text(t.start.text("dd MMM yyyy HH:mm")).foregroundColor(.primary); Text(SxFmt.dist(t.distanceKm) + " · " + SxFmt.dur(t.durationS)).font(.caption).foregroundColor(.secondary) }
                    }
                }.navigationTitle("Choose a trip").navigationBarTitleDisplayMode(.inline)
            }
        }
    }
    struct PickBox: Identifiable { let id: Int }
}

struct SxGpxImportsView: View {
    @EnvironmentObject var store: Store
    @State private var importing = false
    @State private var note = ""
    var body: some View {
        let list = store.trips.filter { $0.imported == true }.sorted { $0.start > $1.start }
        ScrollView {
            VStack(spacing: 12) {
                ForEach(list) { t in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(t.name ?? "Trip " + t.start.text("dd MMM yy HH:mm")).font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                        Text(t.start.formatted(date: .long, time: .omitted)).font(.system(size: 12)).foregroundColor(Theme.dim)
                        HStack(spacing: 14) {
                            Label(t.start.text("h:mm a"), systemImage: "clock")
                            Label(SxFmt.dur(t.durationS), systemImage: "timer")
                        }.font(.system(size: 11)).foregroundColor(Theme.dim)
                        HStack(spacing: 14) {
                            Text(SxFmt.dist(t.distanceKm)).font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
                            Text("max " + SxFmt.spd(t.maxSpeed)).font(.system(size: 12)).foregroundColor(Theme.dim)
                            Spacer()
                            Text("Avg " + SxFmt.spd(t.avgSpeed)).font(.system(size: 11)).foregroundColor(Theme.dim)
                        }
                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                if list.isEmpty { Text("No imported GPX trips yet. Tap + to import one.").font(.system(size: 13)).foregroundColor(Theme.dim).padding(.top, 40) }
                if !note.isEmpty { Text(LocalizedStringKey(note)).font(.system(size: 12)).foregroundColor(Theme.cyan) }
                Label("Stats from imported GPX files are calculated from GPS data and may vary from actual values depending on signal quality and recording conditions.", systemImage: "info.circle")
                    .font(.system(size: 10)).foregroundColor(Theme.dim).padding(.top, 30).padding(.horizontal, 20)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("GPX Imports").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button { importing = true } label: { Image(systemName: "plus") } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "gpx") ?? .xml, .xml, .data]) { res in
            if case .success(let u) = res { note = store.importGPX(u) ? "GPX imported as a new trip." : "That file has no usable route." }
        }
    }
}

struct SxVideosView: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "video.fill").font(.system(size: 40)).foregroundColor(Theme.dim)
            Text("No trip videos yet").font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
            Text("Trips you record with Drive Vision will appear here.").font(.system(size: 12)).foregroundColor(Theme.dim).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Trip Videos").navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Period page extras: time insights, day-of-week, peak hours, activity calendar

struct SxPeriodExtras: View {
    @EnvironmentObject var store: Store
    let trips: [Trip]
    let range: (Date, Date)
    var body: some View {
        let hrs = StatCalc.hours(trips)
        let wd = StatCalc.weekdayDist(trips)
        let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"].map { String($0.prefix(1)) }
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink { SxTimeInsightsView(trips: trips) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "clock.badge.checkmark.fill").foregroundColor(Theme.cyan).font(.system(size: 20)).frame(width: 36)
                    VStack(alignment: .leading, spacing: 2) { Text("Time Insights").font(.system(size: 14, weight: .semibold)).foregroundColor(.white); Text("Activity clock, hourly bars & daypart breakdown").font(.system(size: 11)).foregroundColor(Theme.dim) }
                    Spacer()
                    SxBars(values: hrs, labels: [], color: Theme.cyan).frame(width: 70, height: 28)
                    Image(systemName: "chevron.right").font(.system(size: 12)).foregroundColor(Theme.dim)
                }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            section("Activity", "Daily driving activity") { SxActivity(trips: trips, range: range) }
            section("Distance by Day", "Total distance by day of week (\(Units.distLabel))") { SxBars(values: wd.0, labels: days, color: Theme.cyan) }
            section("Day of Week", "Trip count by day") { SxBars(values: wd.1, labels: days, color: Theme.cyan) }
            section("Peak Driving Hours", "Number of trips started by hour of day") { SxBars(values: hrs, labels: [], color: Theme.cyan) }
            Text("Trips (\(trips.count))").font(.system(size: 16, weight: .bold)).foregroundColor(.white)
        }
    }
    private func section<C: View>(_ t: String, _ sub: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(LocalizedStringKey(t)).font(.system(size: 16, weight: .bold)).foregroundColor(.white)
            CardBox { VStack(alignment: .leading, spacing: 8) { Text(LocalizedStringKey(sub)).font(.system(size: 11)).foregroundColor(Theme.dim); c() } }
        }
    }
}

struct SxActivity: View {
    let trips: [Trip]
    let range: (Date, Date)
    @State private var distance = false
    var body: some View {
        let c = Calendar.current
        let start = c.dateInterval(of: .weekOfYear, for: range.0)?.start ?? range.0
        let end = min(range.1, Date().addingTimeInterval(86_400 * 7))
        let n = max(1, min(c.dateComponents([.day], from: start, to: end).day ?? 7, 400))
        let byDay = Dictionary(grouping: trips) { c.startOfDay(for: $0.start) }
        let val: (Date) -> Double = { d in let l = byDay[d] ?? []; return distance ? Units.dist(l.reduce(0) { $0 + $1.distanceKm }) : Double(l.count) }
        let top = max(1, (0..<n).map { val(c.date(byAdding: .day, value: $0, to: start) ?? start) }.max() ?? 1)
        VStack(spacing: 8) {
            Picker("", selection: $distance) { Text("Trips").tag(false); Text("Distance").tag(true) }.pickerStyle(.segmented)
            let cols = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
            LazyVGrid(columns: cols, spacing: 4) {
                ForEach(0..<n, id: \.self) { i in
                    let d = c.date(byAdding: .day, value: i, to: start) ?? start
                    let v = val(d)
                    Text(n <= 62 ? "\(c.component(.day, from: d))" : "").font(.system(size: 9)).foregroundColor(.white.opacity(0.8))
                        .frame(maxWidth: .infinity).frame(height: n <= 62 ? 26 : 8)
                        .background(v > 0 ? Theme.cyan.opacity(0.35 + 0.65 * v / top) : Color.white.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .opacity(d >= range.0 && d < range.1 ? 1 : 0.3)
                }
            }
        }
    }
}

struct SxTimeInsightsView: View {
    let trips: [Trip]
    var body: some View {
        let hrs = StatCalc.hours(trips)
        let parts: [(String, Range<Int>)] = [("Night (0–6)", 0..<6), ("Morning (6–12)", 6..<12), ("Afternoon (12–18)", 12..<18), ("Evening (18–24)", 18..<24)]
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                CardBox { VStack(alignment: .leading, spacing: 8) { Text("Trips by hour").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.dim); SxBars(values: hrs, labels: [], color: Theme.cyan) } }
                ForEach(parts, id: \.0) { p in
                    let n = p.1.reduce(0.0) { $0 + hrs[$1] }
                    HStack { Text(LocalizedStringKey(p.0)).foregroundColor(.white); Spacer(); Text("\(Int(n)) trips").foregroundColor(Theme.dim) }
                        .padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Time Insights").navigationBarTitleDisplayMode(.inline)
    }
}

/// Month calendar for the Daily page: tap a day to see its trips.
struct SxDayCalendar: View {
    @Binding var anchor: Date
    let trips: [Trip]
    var body: some View {
        let c = Calendar.current
        let monthStart = c.dateInterval(of: .month, for: anchor)?.start ?? anchor
        let lead = (c.component(.weekday, from: monthStart) + 5) % 7
        let n = c.range(of: .day, in: .month, for: monthStart)?.count ?? 30
        let byDay = Dictionary(grouping: trips) { c.startOfDay(for: $0.start) }
        VStack(spacing: 10) {
            HStack {
                Button { anchor = c.date(byAdding: .month, value: -1, to: anchor) ?? anchor } label: { Image(systemName: "chevron.left") }
                Spacer(); Text(anchor.formatted(.dateTime.month(.wide).year())).font(.system(size: 15, weight: .semibold)).foregroundColor(.white); Spacer()
                Button { anchor = c.date(byAdding: .month, value: 1, to: anchor) ?? anchor } label: { Image(systemName: "chevron.right") }
            }
            let cols = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
            LazyVGrid(columns: cols, spacing: 6) {
                ForEach(["M", "T", "W", "T", "F", "S", "S"].indices, id: \.self) { i in Text(["M", "T", "W", "T", "F", "S", "S"][i]).font(.system(size: 10)).foregroundColor(Theme.dim) }
                ForEach(0..<lead, id: \.self) { _ in Color.clear.frame(height: 38) }
                ForEach(1...n, id: \.self) { d in
                    let date = c.date(byAdding: .day, value: d - 1, to: monthStart) ?? monthStart
                    let km = (byDay[date] ?? []).reduce(0) { $0 + $1.distanceKm }
                    let sel = c.isDate(date, inSameDayAs: anchor)
                    Button { anchor = date } label: {
                        VStack(spacing: 0) {
                            Text("\(d)").font(.system(size: 13, weight: .semibold))
                            if km > 0 { Text(String(format: "%.1f", Units.dist(km))).font(.system(size: 8)) }
                        }.foregroundColor(km > 0 ? .black : Theme.dim).frame(maxWidth: .infinity).frame(height: 38)
                        .background(km > 0 ? Theme.cyan : Color.white.opacity(0.05)).clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(sel ? Color.white : .clear, lineWidth: 2))
                    }.disabled(date > Date())
                }
            }
        }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Stats Card (shareable picture)

struct SxCardOptions {
    var bg = 1                       // 0 map-like dark, 1 cyan, 2 indigo, 3 amber
    var title = ""
    var overlay = 0                  // 0 none, 1 glass, 2 dark
    var font = 0                     // rounded, serif, mono, system
    var textColor = Color.white
    var fields: [String: Bool] = ["Date Range": true, "Period": true, "Trips": true, "Distance": true, "Max Speed": true, "Duration": true, "Avg Speed": true]
    static let order = ["Date Range", "Period", "Trips", "Distance", "Max Speed", "Duration", "Avg Speed"]
}

struct SxCardView: View {
    let o: SxCardOptions
    let period: String, range: String
    let a: SxAgg
    private var design: Font.Design { [Font.Design.rounded, .serif, .monospaced, .default][o.font] }
    private var bgColors: [Color] { [[Color(white: 0.12), Color(white: 0.05)], [Color(red: 0.0, green: 0.55, blue: 0.65), Color(red: 0.02, green: 0.12, blue: 0.2)], [Color(red: 0.2, green: 0.15, blue: 0.5), Color(red: 0.04, green: 0.03, blue: 0.15)], [Color(red: 0.75, green: 0.35, blue: 0.05), Color(red: 0.15, green: 0.05, blue: 0.02)]][o.bg] }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if o.fields["Date Range"] == true || !o.title.isEmpty { Text(o.title.isEmpty ? range : o.title).font(.system(size: 22, weight: .bold, design: design)) }
            if o.fields["Period"] == true && o.title.isEmpty == false { Text(period).font(.system(size: 13, design: design)).opacity(0.8) }
            let items: [(String, String)] = [("Trips", "\(a.n)"), ("Distance", String(format: "%.1f %@", Units.dist(a.dist), Units.distLabel)), ("Max Speed", SxFmt.spd(a.maxSpd)), ("Duration", SxFmt.dur(a.dur)), ("Avg Speed", SxFmt.spd(a.avgSpeed))].filter { o.fields[$0.0] == true }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
                ForEach(items, id: \.0) { i in VStack(alignment: .leading, spacing: 2) { Text(i.0.uppercased()).font(.system(size: 10, weight: .semibold, design: design)).opacity(0.7); Text(i.1).font(.system(size: 24, weight: .bold, design: design)) } }
            }
            Spacer(minLength: 0)
            Text("Dr. Vittu OBDII Pro").font(.system(size: 10, design: design)).opacity(0.6)
        }
        .foregroundColor(o.textColor).padding(22).frame(width: 340, height: 340, alignment: .topLeading)
        .background(LinearGradient(colors: bgColors, startPoint: .topLeading, endPoint: .bottomTrailing))
        .overlay(o.overlay == 1 ? Color.white.opacity(0.08) : o.overlay == 2 ? Color.black.opacity(0.35) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

struct SxCardEditor: View {
    let period: String, range: String, agg: SxAgg
    @Environment(\.dismiss) private var dismiss
    @State private var o = SxCardOptions()
    @State private var share: PDFItem?
    @State private var saved = false
    private let swatches: [Color] = [.white, .black, Theme.cyan, Theme.orange, Color(red: 0.5, green: 0.9, blue: 0.2), Theme.pink]

    @MainActor private func image() -> UIImage? {
        let r = ImageRenderer(content: SxCardView(o: o, period: period, range: range, a: agg)); r.scale = 3; return r.uiImage
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SxCardView(o: o, period: period, range: range, a: agg).frame(maxWidth: .infinity)
                    label("Background")
                    HStack(spacing: 14) { ForEach(0..<4, id: \.self) { i in
                        Circle().fill([Color(white: 0.2), Theme.cyan, Color(red: 0.25, green: 0.2, blue: 0.6), Color(red: 0.75, green: 0.35, blue: 0.05)][i]).frame(width: 44, height: 44)
                            .overlay(Circle().stroke(Color.white, lineWidth: o.bg == i ? 3 : 0)).onTapGesture { o.bg = i }
                    } }
                    label("Custom Title")
                    TextField("Optional title", text: $o.title).textFieldStyle(.roundedBorder)
                    label("Overlay")
                    Picker("", selection: $o.overlay) { Text("None").tag(0); Text("Glass").tag(1); Text("Dark").tag(2) }.pickerStyle(.segmented)
                    label("Font")
                    Picker("", selection: $o.font) { Text("Rounded").tag(0); Text("Serif").tag(1); Text("Mono").tag(2); Text("System").tag(3) }.pickerStyle(.segmented)
                    label("Text Color")
                    HStack(spacing: 12) { ForEach(swatches.indices, id: \.self) { i in Circle().fill(swatches[i]).frame(width: 36, height: 36).overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 1)).onTapGesture { o.textColor = swatches[i] } } }
                    ColorPicker("Custom Color", selection: $o.textColor)
                    label("Visible Fields")
                    VStack(spacing: 0) {
                        ForEach(SxCardOptions.order, id: \.self) { f in
                            Toggle(f, isOn: Binding(get: { o.fields[f] ?? true }, set: { o.fields[f] = $0 })).padding(.vertical, 8)
                        }
                    }.padding(.horizontal, 12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 12))
                }.padding(16)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("Stats Card").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .bottomBar) {
                    HStack(spacing: 12) {
                        Button { if let i = image() { UIImageWriteToSavedPhotosAlbum(i, nil, nil, nil); saved = true } } label: { Label("Save", systemImage: "arrow.down.to.line").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                        Button { if let i = image(), let d = i.pngData() { let u = FileManager.default.temporaryDirectory.appendingPathComponent("stats_card.png"); try? d.write(to: u); share = PDFItem(url: u) } } label: { Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .sheet(item: $share) { ShareSheet(items: [$0.url]) }
            .alert("Saved to Photos", isPresented: $saved) { Button("OK", role: .cancel) {} }
        }.preferredColorScheme(.dark)
    }
    private func label(_ t: String) -> some View { Text(t.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundColor(Theme.dim).padding(.top, 4) }
}
