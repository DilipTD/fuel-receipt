// FILE: StatsMore.swift
// WHAT: Statistics hub extras – speed charts, ranked trip lists (avg speed, distance, elevation, G-force), sprint records,
//       top driving days, cities explored, compare trips, GPX imports, trip videos, period insights and the Stats Card share editor.
// DEBUG: StatCalc.* derive elevation / G-force / speed buckets from the saved track; Cities geocodes trip starts once and caches them.

import SwiftUI
import CoreLocation
import UniformTypeIdentifiers

// MARK: - Calculations from the saved GPS track

enum StatCalc {
    static var elev: [UUID: Double] = [:]
    static var gf: [UUID: (Double, Double)] = [:]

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
    let geo = CLGeocoder()
    var busy = false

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
    func save() { UserDefaults.standard.set(byTrip, forKey: "tripCities") }
}

// MARK: - Shared pieces

struct SxHeaderCard: View {
    let icon: String, color: Color, title: String, text: String
}

struct SxRankRow: View {
    let rank: Int, date: Date, sub: String, meta: String, value: String
    var color: Color = Theme.cyan
}

struct SxDonut: View {
    let parts: [Double]
    let colors: [Color] = [Color(red: 1, green: 0.82, blue: 0.2), Color(red: 1, green: 0.68, blue: 0.2), Color(red: 1, green: 0.55, blue: 0.2), Color(red: 1, green: 0.42, blue: 0.25), Color(red: 0.9, green: 0.25, blue: 0.25)]
    let center: String, sub: String
}

/// Speed distribution (trips by top speed) + time / distance at speed.
struct SxSpeedCards: View {
    @EnvironmentObject var store: Store
    let trips: [Trip]
    @State var showDist = false
}

// MARK: - Ranked pages (average speed, distance, elevation gain, max G-force, max speed)

struct SxRankedView: View {
    @EnvironmentObject var store: Store
    @ObservedObject var cities = Cities.shared
    let kind: String
    @State var braking = false

    var title: String { ["max": "Max Speed", "avg": "Average Speed", "dist": "Distance", "elev": "Elevation Gain", "g": "Max G-Force"][kind] ?? "" }
    var info: (String, String, Color) {
        switch kind {
        case "avg": return ("gauge.medium", "The average speed maintained throughout each trip, excluding time spent stationary.", Theme.cyan)
        case "dist": return ("road.lanes", "Total distance covered per trip. Ranked from longest to shortest journey.", Theme.acc)
        case "elev": return ("mountain.2.fill", "Total elevation gained during each trip - the sum of all uphill sections climbed.", Theme.good)
        case "g": return ("waveform.path.ecg", "The hardest acceleration and braking in each trip. Measured via GPS, so cornering is not included.", Theme.pink)
        default: return ("speedometer", "The highest speed reached in each trip, ranked from fastest to slowest.", Theme.orange)
        }
    }
    func val(_ t: Trip) -> Double {
        switch kind {
        case "avg": return t.avgSpeed
        case "dist": return t.distanceKm
        case "elev": return StatCalc.elevation(t, store)
        case "g": let g = StatCalc.gforce(t, store); return braking ? g.1 : g.0
        default: return t.maxSpeed
        }
    }
    func text(_ v: Double) -> String {
        switch kind {
        case "avg", "max": return SxFmt.spd(v)
        case "dist": return SxFmt.dist(v)
        case "elev": return String(format: "%.0f m", v)
        default: return String(format: "%.2f G", v)
        }
    }

}

// MARK: - Sprint records

struct SxSprintView: View {
    @EnvironmentObject var store: Store
    @State var test = 100
    func best(_ t: Trip) -> Double? { test == 100 ? (t.best0100 ?? 0) > 0 ? t.best0100 : nil : nil }
    static func count(_ trips: [Trip]) -> Int { trips.filter { ($0.best0100 ?? 0) > 0 }.count }
}

// MARK: - Top driving days

struct SxTopDaysView: View {
    @EnvironmentObject var store: Store
    static func days(_ trips: [Trip]) -> [(Date, [Trip])] {
        let c = Calendar.current
        return Dictionary(grouping: trips) { c.startOfDay(for: $0.start) }.map { ($0.key, $0.value) }
            .sorted { $0.1.reduce(0) { $0 + $1.distanceKm } > $1.1.reduce(0) { $0 + $1.distanceKm } }
    }
}

// MARK: - Cities explored

struct SxCitiesView: View {
    @EnvironmentObject var store: Store
    @ObservedObject var cities = Cities.shared
    @State var scope = 0
    @State var recent = false
    static let goals = [3, 5, 10, 25, 50, 100]

    static func count(_ store: Store) -> Int { Set(store.statTrips.compactMap { Cities.shared.city($0) }.filter { !$0.isEmpty }).count }
}

// MARK: - Trip library: compare, GPX imports, videos

struct SxCompareView: View {
    @EnvironmentObject var store: Store
    @State var a: Trip?
    @State var b: Trip?
    @State var picking: Int?

    struct PickBox: Identifiable { let id: Int }
}

struct SxGpxImportsView: View {
    @EnvironmentObject var store: Store
    @State var importing = false
    @State var note = ""
}

struct SxVideosView: View {
}

// MARK: - Period page extras: time insights, day-of-week, peak hours, activity calendar

struct SxPeriodExtras: View {
    @EnvironmentObject var store: Store
    let trips: [Trip]
    let range: (Date, Date)
}

struct SxActivity: View {
    let trips: [Trip]
    let range: (Date, Date)
    @State var distance = false
}

struct SxTimeInsightsView: View {
    let trips: [Trip]
}

/// Month calendar for the Daily page: tap a day to see its trips.
struct SxDayCalendar: View {
    @Binding var anchor: Date
    let trips: [Trip]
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
    var design: Font.Design { [Font.Design.rounded, .serif, .monospaced, .default][o.font] }
    var bgColors: [Color] { [[Color(white: 0.12), Color(white: 0.05)], [Color(red: 0.0, green: 0.55, blue: 0.65), Color(red: 0.02, green: 0.12, blue: 0.2)], [Color(red: 0.2, green: 0.15, blue: 0.5), Color(red: 0.04, green: 0.03, blue: 0.15)], [Color(red: 0.75, green: 0.35, blue: 0.05), Color(red: 0.15, green: 0.05, blue: 0.02)]][o.bg] }
}

struct SxCardEditor: View {
    let period: String, range: String, agg: SxAgg
    @Environment(\.dismiss) var dismiss
    @State var o = SxCardOptions()
    @State var share: PDFItem?
    @State var saved = false
    let swatches: [Color] = [.white, .black, Theme.cyan, Theme.orange, Color(red: 0.5, green: 0.9, blue: 0.2), Theme.pink]

    @MainActor func image() -> UIImage? {
        let r = ImageRenderer(content: SxCardView(o: o, period: period, range: range, a: agg)); r.scale = 3; return r.uiImage
    }
}
