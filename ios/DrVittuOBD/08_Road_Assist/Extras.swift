// ═══════════════════════════════════════════════════════════
// FILE: Extras.swift
// WHAT: Drive log (where each speed limit came from), taught road signs, traffic feed card.
// DEBUG: DriveLog explains wrong speed limits; SignLib stores signs you taught the app.
// ═══════════════════════════════════════════════════════════

import SwiftUI
import CoreLocation

// MARK: - Drive log: where each speed limit came from, to diagnose wrong limits

struct DriveLogEntry: Codable, Identifiable {
    var id = UUID()
    let t: Date
    let lat: Double, lon: Double, speed: Double
    let road: String
    let limit: Int?
    let basis: String
}

@MainActor
enum DriveLog {
    static var entries: [DriveLogEntry] = Store.loadRoot("drivelog") ?? []
    static var lastAt = Date.distantPast
    static func add(lat: Double, lon: Double, speed: Double, info: RoadInfo?, limit: Int?) {
        let now = Date()
        guard speed > 5, now.timeIntervalSince(lastAt) >= 5 else { return }
        lastAt = now
        let road = [info?.ref ?? "", info?.road ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        entries.append(DriveLogEntry(t: now, lat: lat, lon: lon, speed: speed, road: road.isEmpty ? (info?.hw ?? "") : road, limit: limit,
                                     basis: limit != nil && limit != info?.limit ? "Camera sign" : (info?.basis ?? "No road matched")))
        if entries.count > 3000 { entries.removeFirst(entries.count - 3000) }
        if entries.count % 12 == 0 { Store.saveRoot("drivelog", entries) }
    }
}

// MARK: - Taught signs: words the camera reads on a sign, and what to do when it sees them

struct TaughtSign: Codable, Identifiable {
    var id = UUID()
    var word: String
    var action: String     // "say", "limit", "hazard", "ignore"
    var arg: String
}

enum SignLib {
    static var list: [TaughtSign] {
        get { Store.loadRoot("signlib") ?? [TaughtSign(word: "SCHOOL", action: "say", arg: "School zone, slow down"), TaughtSign(word: "STOP", action: "say", arg: "Stop sign ahead"),
                                            TaughtSign(word: "HUMP", action: "say", arg: "Speed breaker ahead"), TaughtSign(word: "NO ENTRY", action: "say", arg: "No entry")] }
        set { Store.saveRoot("signlib", newValue) }
    }
    static var lastSaid: [String: Date] = [:]

    /// Called with every piece of text the camera read; acts on taught words at most once a minute each.
    @MainActor static func onWords(_ words: [String]) {
        let all = words.joined(separator: " ").uppercased()
        for s in list where !s.word.isEmpty && all.contains(s.word.uppercased()) {
            if let l = lastSaid[s.word], Date().timeIntervalSince(l) < 60 { continue }
            lastSaid[s.word] = Date()
            switch s.action {
            case "limit": if let v = Int(s.arg) { RoadAssist.shared.setSignLimit(v) }
            case "hazard": RoadAssist.shared.report(s.arg, s.arg.capitalized); RoadAssist.shared.say(Lf("%@ saved", s.arg.loc))
            case "ignore": break
            default: RoadAssist.shared.say(s.arg.isEmpty ? s.word : s.arg)
            }
        }
    }
}

struct SignLibView: View {
    @State var list = SignLib.list
    @State var visual = SignClassifier.list()
    @State var word = ""
    @State var action = "say"
    @State var arg = ""
}

// MARK: - Traffic: jams from your own driving, plus live traffic with your own TomTom key

@MainActor
final class Traffic: ObservableObject {
    static let shared = Traffic()
    @Published var inJam = false
    @Published var ahead: String?
    @Published var status = "No check yet"
    var key: String { get { UserDefaults.standard.string(forKey: "tomtomKey") ?? "" } set { UserDefaults.standard.set(newValue, forKey: "tomtomKey"); objectWillChange.send() } }
    var slowSince: Date?, fastSeen = Date.distantPast, lastQuery = Date.distantPast, announced = Date.distantPast

    func onLocation(lat: Double, lon: Double, heading: Double, speed: Double) {
        let now = Date()
        if speed > 40 { fastSeen = now }
        if speed < 15 { if slowSince == nil { slowSince = now } } else { slowSince = nil; if inJam { inJam = false } }
        if let s = slowSince, now.timeIntervalSince(s) > 120, now.timeIntervalSince(fastSeen) < 900, !inJam { inJam = true }
        guard !key.isEmpty, speed > 20, now.timeIntervalSince(lastQuery) > 90 else { return }
        lastQuery = now
        Task { await query(lat, lon, heading) }
    }

    func query(_ la: Double, _ lo: Double, _ hd: Double) async {
        var worst: (Int, Int, Int)? = nil   // dist m, current, free
        for d in [400.0, 1000.0, 2000.0] {
            let r = hd * .pi / 180
            let pla = la + d * cos(r) / 110_540, plo = lo + d * sin(r) / (111_320 * cos(la * .pi / 180))
            guard let u = URL(string: String(format: "https://api.tomtom.com/traffic/services/4/flowSegmentData/absolute/10/json?unit=KMPH&point=%.5f,%.5f&key=%@", pla, plo, key)) else { continue }
            guard let (data, resp) = try? await URLSession.shared.data(from: u) else { status = "No internet"; return }
            if (resp as? HTTPURLResponse)?.statusCode == 403 { status = "TomTom key refused"; return }
            guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let f = j["flowSegmentData"] as? [String: Any],
                  let cur = (f["currentSpeed"] as? NSNumber)?.intValue, let free = (f["freeFlowSpeed"] as? NSNumber)?.intValue else { continue }
            if free > 0, Double(cur) < Double(free) * 0.45, worst == nil { worst = (Int(d), cur, free) }
        }
        status = "Live traffic checked " + Date().text("HH:mm")
        if let w = worst {
            ahead = "Traffic jam in about \(w.0 >= 1000 ? String(format: "%.0f km", Double(w.0) / 1000) : "\(w.0) m") – \(w.1) km/h (normally \(w.2))"
            if Date().timeIntervalSince(announced) > 600 { announced = Date(); RoadAssist.shared.say("Traffic jam ahead") }
        } else { ahead = nil }
    }
}

struct TrafficCard: View {
    @ObservedObject var t = Traffic.shared
    @State var key = Traffic.shared.key
}

// MARK: - Statistics hub: overview, by period, records, trends, achievements, streaks, milestones

struct SxAgg {
    var n = 0, dist = 0.0, dur = 0.0, moving = 0.0, idle = 0.0, fuel = 0.0, maxSpd = 0.0
    init(_ t: [Trip]) {
        for x in t {
            n += 1; dist += x.distanceKm; dur += x.durationS; moving += x.movingS
            idle += x.idleS; fuel += x.fuelL; maxSpd = max(maxSpd, x.maxSpeed)
        }
    }
    var avgDist: Double { n > 0 ? dist / Double(n) : 0 }
    var avgDur: Double { n > 0 ? dur / Double(n) : 0 }
    var avgSpeed: Double { moving > 0 ? dist / (moving / 3600) : 0 }
}

enum SxFmt {
    static func dur(_ s: Double) -> String {
        let t = Int(max(0, s)); let h = t / 3600; let m = (t % 3600) / 60
        if h >= 24 { return "\(h / 24)d \(h % 24)h" }
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return "\(m)m" }
        return "\(t)s"
    }
    static func dist(_ km: Double) -> String { String(format: "%.1f %@", Units.dist(km), Units.distLabel) }
    static func spd(_ kmh: Double) -> String { String(format: "%.0f %@", Units.speed(kmh), Units.speedLabel) }
    static func day(_ d: Date) -> String { d.formatted(date: .abbreviated, time: .omitted) }
}

struct SxAch: Identifiable {
    let id: String
    let group: String
    let title: String
    let detail: String
    let icon: String
    let cur: Double
    let goal: Double
    var done: Bool { cur >= goal }
    var progress: Double { min(1, cur / max(goal, 0.0001)) }
}

enum SxCalc {
    static var cal: Calendar { Calendar.current }

    /// Current and best run of consecutive days with at least one drive.
    static func streaks(_ trips: [Trip]) -> (current: Int, best: Int) {
        let days = Set(trips.map { cal.startOfDay(for: $0.start) }).sorted()
        guard !days.isEmpty else { return (0, 0) }
        var best = 1, run = 1
        for i in 1..<days.count {
            let gap = cal.dateComponents([.day], from: days[i - 1], to: days[i]).day ?? 0
            run = gap == 1 ? run + 1 : 1
            best = max(best, run)
        }
        let today = cal.startOfDay(for: Date())
        let last = days[days.count - 1]
        let ago = cal.dateComponents([.day], from: last, to: today).day ?? 99
        guard ago <= 1 else { return (0, best) }
        var cur = 1
        var i = days.count - 1
        while i > 0 {
            let gap = cal.dateComponents([.day], from: days[i - 1], to: days[i]).day ?? 0
            if gap == 1 { cur += 1; i -= 1 } else { break }
        }
        return (cur, best)
    }

    static func achievements(_ trips: [Trip]) -> [SxAch] {
        let a = SxAgg(trips)
        let st = streaks(trips)
        let hours = a.dur / 3600
        let longest = trips.map { $0.distanceKm }.max() ?? 0
        let smooth = Double(trips.filter { $0.driveScore >= 85 && $0.distanceKm >= 2 }.count)
        let early = Double(trips.filter { cal.component(.hour, from: $0.start) < 6 }.count)
        let night = Double(trips.filter { cal.component(.hour, from: $0.start) >= 22 }.count)
        let weekend = Double(trips.filter { cal.isDateInWeekend($0.start) }.count)
        let n = Double(a.n)
        var l: [SxAch] = []
        func add(_ g: String, _ t: String, _ d: String, _ i: String, _ c: Double, _ goal: Double) {
            l.append(SxAch(id: g + t, group: g, title: t, detail: d, icon: i, cur: c, goal: goal))
        }
        add("Distance", "Local", "Drive 100 km in total", "mappin.circle.fill", a.dist, 100)
        add("Distance", "Explorer", "Drive 500 km in total", "binoculars.fill", a.dist, 500)
        add("Distance", "Road Tripper", "Drive 1,000 km in total", "road.lanes", a.dist, 1000)
        add("Distance", "Cross Country", "Drive 5,000 km in total", "map.fill", a.dist, 5000)
        add("Distance", "Globetrotter", "Drive 10,000 km in total", "globe.europe.africa.fill", a.dist, 10000)
        add("Distance", "Around the World", "Drive 40,075 km, the Earth's circumference", "globe", a.dist, 40075)
        add("Drives", "First Drive", "Record your first drive", "flag.fill", n, 1)
        add("Drives", "Regular", "Record 10 drives", "repeat", n, 10)
        add("Drives", "Commuter", "Record 50 drives", "briefcase.fill", n, 50)
        add("Drives", "Centurion", "Record 100 drives", "100.circle.fill", n, 100)
        add("Drives", "Veteran", "Record 500 drives", "medal.fill", n, 500)
        add("Time", "Ten Hours", "Spend 10 hours driving", "clock.fill", hours, 10)
        add("Time", "Fifty Hours", "Spend 50 hours driving", "hourglass", hours, 50)
        add("Time", "Hundred Hours", "Spend 100 hours driving", "timer", hours, 100)
        add("Time", "Long Haul", "One drive of 100 km or more", "truck.box.fill", longest, 100)
        add("Time", "Marathon", "One drive of 300 km or more", "figure.run", longest, 300)
        add("Streak", "Consistent", "Drive 3 days in a row", "flame.fill", Double(st.best), 3)
        add("Streak", "Dedicated", "Drive 7 days in a row", "calendar", Double(st.best), 7)
        add("Streak", "Unstoppable", "Drive 30 days in a row", "bolt.fill", Double(st.best), 30)
        add("Driving", "Smooth Operator", "10 smooth drives (score 85+)", "leaf.fill", smooth, 10)
        add("Driving", "Calm Master", "50 smooth drives (score 85+)", "sparkles", smooth, 50)
        add("Habits", "Early Bird", "Start a drive before 6 am", "sunrise.fill", early, 1)
        add("Habits", "Night Owl", "Start a drive after 10 pm", "moon.stars.fill", night, 1)
        add("Habits", "Weekend Warrior", "Record 10 weekend drives", "sun.max.fill", weekend, 10)
        return l
    }

    /// Start (inclusive) and end (exclusive) of the calendar unit holding `d`.
    static func interval(_ unit: Calendar.Component, _ d: Date) -> (Date, Date) {
        let iv = cal.dateInterval(of: unit, for: d)
        let s = iv?.start ?? cal.startOfDay(for: d)
        let e = iv?.end ?? cal.date(byAdding: .day, value: 1, to: s) ?? s
        return (s, e)
    }

    static func within(_ trips: [Trip], _ r: (Date, Date)) -> [Trip] {
        trips.filter { $0.start >= r.0 && $0.start < r.1 }.sorted { $0.start > $1.start }
    }
}

/// Small stat box: icon + caption on top, value and unit below.
struct SxBox: View {
    let icon: String
    let label: String
    let value: String
    var unit: String = ""
    var color: Color = Theme.cyan
}

struct SxBars: View {
    let values: [Double]
    let labels: [String]
    var color: Color = Theme.cyan
}

struct SxGroup<Content: View>: View {
    let title: String
    let icon: String
    let content: Content
    init(_ title: String, _ icon: String, @ViewBuilder _ c: () -> Content) { self.title = title; self.icon = icon; content = c() }
}

struct SxLink<Dest: View>: View {
    let icon: String
    let title: String
    var color: Color = Theme.acc
    var trailing: String = ""
    let dest: Dest
    init(_ icon: String, _ title: String, _ color: Color = Theme.acc, trailing: String = "", @ViewBuilder dest: () -> Dest) {
        self.icon = icon; self.title = title; self.color = color; self.trailing = trailing; self.dest = dest()
    }
}

struct StatsHubView: View {
    @EnvironmentObject var store: Store

}

enum SxPeriod: String, CaseIterable, Identifiable {
    case day = "Day", week = "Week", month = "Month", year = "Year", custom = "Custom"
    var id: String { rawValue }
}

struct SxPeriodView: View {
    @EnvironmentObject var store: Store
    @State var period: SxPeriod
    @State var anchor = Date()
    @State var from = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
    @State var to = Date()
    @State var showCard = false

    init(initial: SxPeriod) { _period = State(initialValue: initial) }

    var unit: Calendar.Component {
        switch period { case .day: return .day; case .week: return .weekOfYear; case .month: return .month; case .year: return .year; case .custom: return .day }
    }
    var range: (Date, Date) {
        if period == .custom {
            let s = SxCalc.cal.startOfDay(for: min(from, to))
            let e = SxCalc.cal.date(byAdding: .day, value: 1, to: SxCalc.cal.startOfDay(for: max(from, to))) ?? Date()
            return (s, e)
        }
        return SxCalc.interval(unit, anchor)
    }
    var title: String {
        let r = range
        switch period {
        case .day: return anchor.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
        case .week: return SxFmt.day(r.0) + " – " + SxFmt.day(r.1.addingTimeInterval(-1))
        case .month: return anchor.formatted(.dateTime.month(.wide).year())
        case .year: return anchor.formatted(.dateTime.year())
        case .custom: return SxFmt.day(r.0) + " – " + SxFmt.day(r.1.addingTimeInterval(-1))
        }
    }
    func step(_ v: Int) { anchor = SxCalc.cal.date(byAdding: unit, value: v, to: anchor) ?? anchor }

    func buckets(_ list: [Trip]) -> ([Double], [String]) {
        let r = range
        let c = SxCalc.cal
        let days = c.dateComponents([.day], from: r.0, to: r.1).day ?? 1
        var vals: [Double] = [], labs: [String] = []
        if period == .day { return ([], []) }
        if period == .year || days > 62 {
            var s = r.0
            while s < r.1 {
                let e = c.date(byAdding: .month, value: 1, to: s) ?? r.1
                vals.append(Units.dist(list.filter { $0.start >= s && $0.start < e }.reduce(0) { $0 + $1.distanceKm }))
                labs.append(s.formatted(.dateTime.month(.narrow)))
                s = e
            }
        } else {
            var s = r.0
            while s < r.1 {
                let e = c.date(byAdding: .day, value: 1, to: s) ?? r.1
                vals.append(Units.dist(list.filter { $0.start >= s && $0.start < e }.reduce(0) { $0 + $1.distanceKm }))
                labs.append(s.formatted(.dateTime.day()))
                s = e
            }
        }
        return (vals, labs)
    }

}

struct SxRecordsView: View {
    @EnvironmentObject var store: Store
    @State var kind: String

    init(initial: String) { _kind = State(initialValue: initial) }

    static let kinds: [(String, String)] = [("max", "Max speed"), ("avg", "Avg speed"), ("dist", "Distance"), ("dur", "Duration"), ("econ", "Economy"), ("score", "Drive score")]

    func value(_ t: Trip) -> Double? {
        switch kind {
        case "max": return t.maxSpeed > 0 ? t.maxSpeed : nil
        case "avg": return t.avgSpeed > 0 ? t.avgSpeed : nil
        case "dist": return t.distanceKm > 0 ? t.distanceKm : nil
        case "dur": return t.durationS
        case "econ": return t.distanceKm >= 3 ? t.kmpl : nil
        default: return t.distanceKm >= 2 ? Double(t.driveScore) : nil
        }
    }
    func text(_ v: Double) -> String {
        switch kind {
        case "max", "avg": return SxFmt.spd(v)
        case "dist": return SxFmt.dist(v)
        case "dur": return SxFmt.dur(v)
        case "econ": return Units.econText(v)
        default: return String(format: "%.0f / 100", v)
        }
    }

}

struct SxAchievementsView: View {
    @EnvironmentObject var store: Store
}

struct SxStreaksView: View {
    @EnvironmentObject var store: Store
}

struct SxMilestonesView: View {
    @EnvironmentObject var store: Store
    let marks: [(String, Double)] = [("100 km", 100), ("500 km", 500), ("1,000 km", 1000), ("5,000 km", 5000), ("10,000 km", 10000), ("Earth's circumference", 40075), ("To the Moon", 384400)]
}

struct SxFact: View {
    let icon: String, title: String, value: String, note: String
    let color: Color
}
