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
    private static var lastAt = Date.distantPast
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
    static func clear() { entries = []; Store.saveRoot("drivelog", entries) }
    static func csv() -> URL? {
        var s = "time,lat,lon,speed_kmh,road,limit,source\n"
        for e in entries { s += "\(e.t.text("yyyy-MM-dd HH:mm:ss")),\(e.lat),\(e.lon),\(Int(e.speed)),\"\(e.road)\",\(e.limit.map(String.init) ?? ""),\"\(e.basis)\"\n" }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("drive_log_\(Date().text("yyyyMMdd_HHmm")).csv")
        return (try? s.write(to: u, atomically: true, encoding: .utf8)) != nil ? u : nil
    }
}

struct DriveLogView: View {
    @State private var list = Array(DriveLog.entries.suffix(400).reversed())
    @State private var share: PDFItem?
    var body: some View {
        List {
            Section {
                HStack {
                    Button("Export CSV") { Store.saveRoot("drivelog", DriveLog.entries); if let u = DriveLog.csv() { share = PDFItem(url: u) } }
                    Spacer()
                    Button("Clear", role: .destructive) { DriveLog.clear(); list = [] }
                }
            } footer: { Text("Every 5 s while driving: position, matched road, the limit used and where it came from (map, estimate, your correction or a camera sign). Use it to report or fix wrong limits.") }
            ForEach(list) { e in
                VStack(alignment: .leading, spacing: 2) {
                    HStack { Text(e.t.text("dd MMM HH:mm:ss")).font(.caption).foregroundColor(.secondary); Spacer(); Text("\(Int(Units.speed(e.speed))) \(Units.speedLabel)").font(.caption).bold() }
                    Text(e.road.isEmpty ? "Unknown road" : e.road).font(.system(size: 14, weight: .semibold))
                    Text(Lf("Limit %@ · %@", "\(e.limit.map { String($0) } ?? "–")", "\(e.basis)")).font(.system(size: 12)).foregroundColor(.secondary)
                }
            }
        }
        .navigationTitle("Drive log").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $share) { ShareSheet(items: [$0.url]) }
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
    private static var lastSaid: [String: Date] = [:]

    /// Called with every piece of text the camera read; acts on taught words at most once a minute each.
    @MainActor static func onWords(_ words: [String]) {
        let all = words.joined(separator: " ").uppercased()
        for s in list where !s.word.isEmpty && all.contains(s.word.uppercased()) {
            if let l = lastSaid[s.word], Date().timeIntervalSince(l) < 60 { continue }
            lastSaid[s.word] = Date()
            switch s.action {
            case "limit": if let v = Int(s.arg) { RoadAssist.shared.setSignLimit(v) }
            case "hazard": RoadAssist.shared.report(s.arg, s.arg.capitalized); RoadAssist.shared.say("\(s.arg) saved")
            case "ignore": break
            default: RoadAssist.shared.say(s.arg.isEmpty ? s.word : s.arg)
            }
        }
    }
}

struct SignLibView: View {
    @State private var list = SignLib.list
    @State private var visual = SignClassifier.list()
    @State private var word = ""
    @State private var action = "say"
    @State private var arg = ""
    var body: some View {
        Form {
            Section {
                ForEach(list) { s in
                    VStack(alignment: .leading) {
                        Text(s.word.loc).bold()
                        Text(s.action == "say" ? "Say: \(s.arg)" : s.action == "limit" ? "Speed limit \(s.arg)" : s.action == "hazard" ? "Save hazard: \(s.arg)" : "Ignore").font(.caption).foregroundColor(.secondary)
                    }
                }.onDelete { list.remove(atOffsets: $0); SignLib.list = list }
            } header: { Text("Taught signs") } footer: { Text("Drive vision reads the text on signs. When it sees one of these words it does the action – for example a local sign, a toll plaza or a school.") }
            Section {
                ForEach(visual) { v in Text(v.name.loc).bold() + Text(v.speak ? "  · says it" : "").font(.caption).foregroundColor(.secondary) }
                    .onDelete { visual.remove(atOffsets: $0); SignClassifier.save(visual) }
                if visual.isEmpty { Text("None yet. In ADAS, tap a box marked “? tap to teach” to teach that sign by its look.").font(.footnote).foregroundColor(.secondary) }
            } header: { Text("Signs taught by look") }
            Section("Teach a sign") {
                TextField("Word on the sign (e.g. SCHOOL)", text: $word).textInputAutocapitalization(.characters)
                Picker("Action", selection: $action) { Text("Say").tag("say"); Text("Speed limit").tag("limit"); Text("Save hazard").tag("hazard"); Text("Ignore").tag("ignore") }
                TextField(action == "limit" ? "Limit (km/h)" : action == "hazard" ? "Hazard (pothole, bump, work…)" : "What to say", text: $arg)
                Button("Add") { list.append(TaughtSign(word: word.uppercased(), action: action, arg: arg)); SignLib.list = list; word = ""; arg = "" }.disabled(word.isEmpty)
            }
        }
        .navigationTitle("Taught signs").navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Traffic: jams from your own driving, plus live traffic with your own TomTom key

@MainActor
final class Traffic: ObservableObject {
    static let shared = Traffic()
    @Published var inJam = false
    @Published var ahead: String?
    @Published var status = "No check yet"
    var key: String { get { UserDefaults.standard.string(forKey: "tomtomKey") ?? "" } set { UserDefaults.standard.set(newValue, forKey: "tomtomKey"); objectWillChange.send() } }
    private var slowSince: Date?, fastSeen = Date.distantPast, lastQuery = Date.distantPast, announced = Date.distantPast

    func onLocation(lat: Double, lon: Double, heading: Double, speed: Double) {
        let now = Date()
        if speed > 40 { fastSeen = now }
        if speed < 15 { if slowSince == nil { slowSince = now } } else { slowSince = nil; if inJam { inJam = false } }
        if let s = slowSince, now.timeIntervalSince(s) > 120, now.timeIntervalSince(fastSeen) < 900, !inJam { inJam = true }
        guard !key.isEmpty, speed > 20, now.timeIntervalSince(lastQuery) > 90 else { return }
        lastQuery = now
        Task { await query(lat, lon, heading) }
    }

    private func query(_ la: Double, _ lo: Double, _ hd: Double) async {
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
    @ObservedObject private var t = Traffic.shared
    @State private var key = Traffic.shared.key
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "car.2.fill").foregroundColor(t.inJam || t.ahead != nil ? Theme.bad : Theme.good)
                Text(t.ahead ?? (t.inJam ? "You are in slow traffic" : "Traffic flowing")).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                Spacer()
            }
            Text(t.key.isEmpty ? "Jams are detected from your own driving. Add a free TomTom key for live traffic ahead." : t.status).font(.system(size: 11)).foregroundColor(Theme.dim)
            HStack {
                SecureField("TomTom API key (optional)", text: $key).font(.system(size: 13)).padding(8).background(Theme.bg).clipShape(RoundedRectangle(cornerRadius: 8))
                Button("Save") { t.key = key.trimmingCharacters(in: .whitespaces) }.font(.system(size: 13, weight: .semibold))
            }
        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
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
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundColor(color)
                Text(LocalizedStringKey(label)).font(.system(size: 10, weight: .semibold)).foregroundColor(Theme.dim).lineLimit(1).minimumScaleFactor(0.7)
            }
            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text(value).font(.system(size: 18, weight: .bold)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.6)
                if !unit.isEmpty { Text(unit).font(.system(size: 10)).foregroundColor(Theme.dim) }
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct SxBars: View {
    let values: [Double]
    let labels: [String]
    var color: Color = Theme.cyan
    var body: some View {
        let top = max(values.max() ?? 0, 0.0001)
        VStack(spacing: 4) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(values.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(values[i] > 0 ? color : Color.white.opacity(0.08))
                        .frame(height: max(3, CGFloat(values[i] / top) * 80))
                }
            }.frame(height: 84, alignment: .bottom)
            if labels.count == values.count && values.count <= 14 {
                HStack(spacing: 3) {
                    ForEach(labels.indices, id: \.self) { i in
                        Text(labels[i]).font(.system(size: 9)).foregroundColor(Theme.dim).frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }
}

struct SxGroup<Content: View>: View {
    let title: String
    let icon: String
    let content: Content
    init(_ title: String, _ icon: String, @ViewBuilder _ c: () -> Content) { self.title = title; self.icon = icon; content = c() }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: title, icon: icon)
            VStack(spacing: 0) { content }
                .background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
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
    var body: some View {
        NavigationLink { dest } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundColor(color).frame(width: 24)
                Text(LocalizedStringKey(title)).foregroundColor(.white).font(.system(size: 15))
                Spacer()
                if !trailing.isEmpty { Text(trailing).font(.system(size: 13)).foregroundColor(Theme.dim) }
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.dim)
            }
            .padding(.horizontal, 14).padding(.vertical, 13)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1).padding(.leading, 14) }
        }
    }
}

struct StatsHubView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let all = store.statTrips
        let a = SxAgg(all)
        let ach = SxCalc.achievements(all)
        let cols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
        ScrollView {
            VStack(spacing: 12) {
                if let top = all.max(by: { $0.maxSpeed < $1.maxSpeed }), top.maxSpeed > 0 {
                    VStack(spacing: 4) {
                        Text(String(format: "%.0f", Units.speed(top.maxSpeed))).font(.system(size: 54, weight: .bold)).foregroundColor(.white) + Text(" " + Units.speedLabel).font(.system(size: 18)).foregroundColor(Theme.dim)
                        Text(top.start.formatted(date: .abbreviated, time: .omitted)).font(.system(size: 12)).foregroundColor(Theme.dim)
                    }.frame(maxWidth: .infinity).padding(.vertical, 16).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                LazyVGrid(columns: cols, spacing: 8) {
                    SxBox(icon: "road.lanes", label: "TOTAL DIST", value: String(format: "%.1f", Units.dist(a.dist)), unit: Units.distLabel, color: Theme.cyan)
                    SxBox(icon: "flag.checkered", label: "TOTAL TRIPS", value: "\(a.n)", color: Theme.good)
                    SxBox(icon: "arrow.left.and.right", label: "AVG DIST", value: String(format: "%.1f", Units.dist(a.avgDist)), unit: Units.distLabel, color: Theme.acc)
                    SxBox(icon: "clock", label: "AVG DURATION", value: SxFmt.dur(a.avgDur), color: Theme.cyan)
                    SxBox(icon: "hourglass", label: "TOTAL TIME", value: SxFmt.dur(a.dur), color: Theme.violet)
                    SxBox(icon: "speedometer", label: "AVG SPEED", value: String(format: "%.0f", Units.speed(a.avgSpeed)), unit: Units.speedLabel, color: Theme.orange)
                    SxBox(icon: "play.fill", label: "MOVING", value: SxFmt.dur(a.moving), color: Theme.good)
                    SxBox(icon: "pause.fill", label: "IDLE", value: SxFmt.dur(a.idle), color: Theme.warn)
                    SxBox(icon: "flag.fill", label: "MAX SPEED", value: String(format: "%.0f", Units.speed(a.maxSpd)), unit: Units.speedLabel, color: Theme.pink)
                }
                SxGroup("By time period", "calendar") {
                    SxLink("sun.max.fill", "Daily Stats", Theme.warn) { SxPeriodView(initial: .day) }
                    SxLink("calendar.badge.clock", "Weekly Stats", Theme.acc) { SxPeriodView(initial: .week) }
                    SxLink("calendar", "Monthly Stats", Theme.violet) { SxPeriodView(initial: .month) }
                    SxLink("calendar.circle.fill", "Yearly Stats", Theme.orange) { SxPeriodView(initial: .year) }
                    SxLink("calendar.badge.plus", "Custom Date Range", Theme.cyan) { SxPeriodView(initial: .custom) }
                }
                SxSpeedCards(trips: all)
                SxGroup("Records & highlights", "trophy.fill") {
                    SxLink("bolt.fill", "Speed Records", Theme.acc) { SxRecordsView(initial: "max") }
                    SxLink("timer", "Sprint Records", Theme.cyan, trailing: SxSprintView.count(all) > 0 ? "\(SxSprintView.count(all))" : "") { SxSprintView() }
                    SxLink("road.lanes", "Top Driving Days", Theme.acc, trailing: "\(SxTopDaysView.days(all).count)") { SxTopDaysView() }
                }
                SxGroup("Achievements & goals", "medal.fill") {
                    SxLink("trophy.fill", "Achievements", Theme.warn, trailing: "\(ach.filter { $0.done }.count)/\(ach.count)") { SxAchievementsView() }
                    SxLink("flame.fill", "Streaks", Theme.orange) { SxStreaksView() }
                    SxLink("flag.checkered", "Milestones", Theme.good) { SxMilestonesView() }
                }
                SxGroup("Trends over time", "chart.line.uptrend.xyaxis") {
                    SxLink("gauge.high", "Max Speed", Theme.orange) { SxRankedView(kind: "max") }
                    SxLink("speedometer", "Average Speed", Theme.cyan) { SxRankedView(kind: "avg") }
                    SxLink("road.lanes", "Distance", Theme.acc) { SxRankedView(kind: "dist") }
                    SxLink("mountain.2.fill", "Elevation Gain", Theme.good) { SxRankedView(kind: "elev") }
                    SxLink("waveform.path.ecg", "Max G-Force", Theme.bad) { SxRankedView(kind: "g") }
                }
                SxGroup("Places", "mappin.and.ellipse") {
                    SxLink("mappin.circle.fill", "Cities Explored", Theme.cyan, trailing: "\(SxCitiesView.count(store))") { SxCitiesView() }
                }
                SxGroup("Trip library", "film.stack.fill") {
                    SxLink("arrow.left.arrow.right", "Compare Trips", Theme.cyan) { SxCompareView() }
                    SxLink("square.and.arrow.down", "GPX Imports", Theme.acc, trailing: "\(store.trips.filter { $0.imported == true }.count)") { SxGpxImportsView() }
                    SxLink("video.fill", "Trip Videos", Theme.cyan) { SxVideosView() }
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Statistics").navigationBarTitleDisplayMode(.inline)
    }
}

enum SxPeriod: String, CaseIterable, Identifiable {
    case day = "Day", week = "Week", month = "Month", year = "Year", custom = "Custom"
    var id: String { rawValue }
}

struct SxPeriodView: View {
    @EnvironmentObject var store: Store
    @State var period: SxPeriod
    @State private var anchor = Date()
    @State private var from = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
    @State private var to = Date()
    @State private var showCard = false

    init(initial: SxPeriod) { _period = State(initialValue: initial) }

    private var unit: Calendar.Component {
        switch period { case .day: return .day; case .week: return .weekOfYear; case .month: return .month; case .year: return .year; case .custom: return .day }
    }
    private var range: (Date, Date) {
        if period == .custom {
            let s = SxCalc.cal.startOfDay(for: min(from, to))
            let e = SxCalc.cal.date(byAdding: .day, value: 1, to: SxCalc.cal.startOfDay(for: max(from, to))) ?? Date()
            return (s, e)
        }
        return SxCalc.interval(unit, anchor)
    }
    private var title: String {
        let r = range
        switch period {
        case .day: return anchor.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
        case .week: return SxFmt.day(r.0) + " – " + SxFmt.day(r.1.addingTimeInterval(-1))
        case .month: return anchor.formatted(.dateTime.month(.wide).year())
        case .year: return anchor.formatted(.dateTime.year())
        case .custom: return SxFmt.day(r.0) + " – " + SxFmt.day(r.1.addingTimeInterval(-1))
        }
    }
    private func step(_ v: Int) { anchor = SxCalc.cal.date(byAdding: unit, value: v, to: anchor) ?? anchor }

    private func buckets(_ list: [Trip]) -> ([Double], [String]) {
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

    var body: some View {
        let list = SxCalc.within(store.statTrips, range)
        let a = SxAgg(list)
        let b = buckets(list)
        let cols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
        ScrollView {
            VStack(spacing: 12) {
                Picker("", selection: $period) {
                    ForEach(SxPeriod.allCases) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
                }.pickerStyle(.segmented)
                if period == .custom {
                    CardBox {
                        VStack(spacing: 8) {
                            DatePicker("From", selection: $from, in: ...Date(), displayedComponents: .date)
                            DatePicker("To", selection: $to, in: ...Date(), displayedComponents: .date)
                        }
                    }
                } else {
                    HStack {
                        Button { step(-1) } label: { Image(systemName: "chevron.left").padding(10) }
                        Spacer()
                        Text(title).font(.system(size: 15, weight: .semibold)).foregroundColor(.white).multilineTextAlignment(.center)
                        Spacer()
                        Button { step(1) } label: { Image(systemName: "chevron.right").padding(10) }
                            .disabled(range.1 > Date().addingTimeInterval(86_400 * 365))
                    }.padding(.horizontal, 6)
                    if period == .day { SxDayCalendar(anchor: $anchor, trips: store.statTrips) }
                    else { Button("Jump to " + ["week": "Week", "month": "Month", "year": "Year"][period == .week ? "week" : period == .month ? "month" : "year"]!) { anchor = Date() }.font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.cyan) }
                }
                if list.isEmpty {
                    CardBox {
                        VStack(spacing: 8) {
                            Image(systemName: "chart.bar").font(.system(size: 34)).foregroundColor(Theme.dim)
                            Text("No trips this period").font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                            Text("Complete trips to see statistics here.").font(.system(size: 12)).foregroundColor(Theme.dim)
                        }.frame(maxWidth: .infinity).padding(.vertical, 24)
                    }
                } else {
                    LazyVGrid(columns: cols, spacing: 8) {
                        SxBox(icon: "flag.checkered", label: "TRIPS", value: "\(a.n)", color: Theme.good)
                        SxBox(icon: "road.lanes", label: "DISTANCE", value: String(format: "%.1f", Units.dist(a.dist)), unit: Units.distLabel, color: Theme.cyan)
                        SxBox(icon: "flag.fill", label: "MAX SPEED", value: String(format: "%.0f", Units.speed(a.maxSpd)), unit: Units.speedLabel, color: Theme.pink)
                        SxBox(icon: "hourglass", label: "DURATION", value: SxFmt.dur(a.dur), color: Theme.violet)
                        SxBox(icon: "speedometer", label: "AVG SPEED", value: String(format: "%.0f", Units.speed(a.avgSpeed)), unit: Units.speedLabel, color: Theme.orange)
                        SxBox(icon: "arrow.left.and.right", label: "AVG DIST", value: String(format: "%.1f", Units.dist(a.avgDist)), unit: Units.distLabel, color: Theme.acc)
                        SxBox(icon: "play.fill", label: "MOVING", value: SxFmt.dur(a.moving), color: Theme.good)
                        SxBox(icon: "pause.fill", label: "IDLE", value: SxFmt.dur(a.idle), color: Theme.warn)
                        SxBox(icon: "mountain.2.fill", label: "ELEVATION", value: String(format: "%.0f", list.reduce(0.0) { $0 + StatCalc.elevation($1, store) }), unit: "m gain", color: Theme.good)
                    }
                    if period != .day { SxPeriodExtras(trips: list, range: range) }
                    if !b.0.isEmpty {
                        CardBox {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Distance (\(Units.distLabel))").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.dim)
                                SxBars(values: b.0, labels: b.1)
                            }
                        }
                    }
                    VStack(spacing: 0) {
                        ForEach(list) { t in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.start.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                                    Text(SxFmt.dur(t.durationS) + " · max " + SxFmt.spd(t.maxSpeed)).font(.system(size: 11)).foregroundColor(Theme.dim)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(SxFmt.dist(t.distanceKm)).font(.system(size: 14, weight: .bold)).foregroundColor(Theme.cyan)
                                    Text("Score \(t.driveScore)").font(.system(size: 11)).foregroundColor(t.tag.1)
                                }
                            }.padding(12)
                        }
                    }.background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(LocalizedStringKey(period.rawValue + " stats")).navigationBarTitleDisplayMode(.inline)
        .toolbar { Button { showCard = true } label: { Image(systemName: "square.and.arrow.up") } }
        .sheet(isPresented: $showCard) { SxCardEditor(period: period.rawValue, range: title, agg: SxAgg(SxCalc.within(store.statTrips, range))) }
    }
}

struct SxRecordsView: View {
    @EnvironmentObject var store: Store
    @State var kind: String

    init(initial: String) { _kind = State(initialValue: initial) }

    private static let kinds: [(String, String)] = [("max", "Max speed"), ("avg", "Avg speed"), ("dist", "Distance"), ("dur", "Duration"), ("econ", "Economy"), ("score", "Drive score")]

    private func value(_ t: Trip) -> Double? {
        switch kind {
        case "max": return t.maxSpeed > 0 ? t.maxSpeed : nil
        case "avg": return t.avgSpeed > 0 ? t.avgSpeed : nil
        case "dist": return t.distanceKm > 0 ? t.distanceKm : nil
        case "dur": return t.durationS
        case "econ": return t.distanceKm >= 3 ? t.kmpl : nil
        default: return t.distanceKm >= 2 ? Double(t.driveScore) : nil
        }
    }
    private func text(_ v: Double) -> String {
        switch kind {
        case "max", "avg": return SxFmt.spd(v)
        case "dist": return SxFmt.dist(v)
        case "dur": return SxFmt.dur(v)
        case "econ": return Units.econText(v)
        default: return String(format: "%.0f / 100", v)
        }
    }

    var body: some View {
        let ranked: [(Trip, Double)] = store.statTrips.compactMap { t in value(t).map { (t, $0) } }
            .sorted { $0.1 > $1.1 }.prefix(10).map { $0 }
        ScrollView {
            VStack(spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Self.kinds, id: \.0) { k in
                            Button { kind = k.0 } label: {
                                Text(LocalizedStringKey(k.1)).font(.system(size: 13, weight: .semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(kind == k.0 ? Theme.acc : Theme.card).foregroundColor(.white).clipShape(Capsule())
                            }
                        }
                    }
                }
                CardBox {
                    VStack(spacing: 6) {
                        Image(systemName: "trophy.fill").font(.system(size: 28)).foregroundColor(Theme.orange)
                        Text("Your Best Drives").font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                        Text("Your top ten drives for the chosen measure, best first.").font(.system(size: 12)).foregroundColor(Theme.dim).multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity)
                }
                if ranked.isEmpty {
                    Text("Complete trips to see records here.").font(.system(size: 13)).foregroundColor(Theme.dim).padding(.top, 20)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(ranked.enumerated()), id: \.offset) { i, r in
                            HStack(spacing: 12) {
                                Text("#\(i + 1)").font(.system(size: 14, weight: .bold)).foregroundColor(i == 0 ? Theme.warn : Theme.orange).frame(width: 34, alignment: .leading)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(SxFmt.day(r.0.start)).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                                    Text(SxFmt.dist(r.0.distanceKm) + " · " + SxFmt.dur(r.0.durationS)).font(.system(size: 11)).foregroundColor(Theme.dim)
                                }
                                Spacer()
                                Text(text(r.1)).font(.system(size: 15, weight: .bold)).foregroundColor(Theme.cyan)
                            }.padding(12)
                        }
                    }.background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Records").navigationBarTitleDisplayMode(.inline)
    }
}

struct SxTrendView: View {
    @EnvironmentObject var store: Store
    let metric: String

    private var title: String {
        switch metric { case "max": return "Max Speed"; case "avg": return "Average Speed"; case "dist": return "Distance"; case "econ": return "Fuel Economy"; default: return "Drive Score" }
    }
    private func value(_ list: [Trip]) -> Double {
        guard !list.isEmpty else { return 0 }
        let a = SxAgg(list)
        switch metric {
        case "max": return Units.speed(a.maxSpd)
        case "avg": return Units.speed(a.avgSpeed)
        case "dist": return Units.dist(a.dist)
        case "econ": return a.fuel > 0.05 ? Units.econVal(a.dist / a.fuel) : 0
        default: return Double(list.map { $0.driveScore }.reduce(0, +)) / Double(list.count)
        }
    }
    private func text(_ v: Double) -> String {
        if v <= 0 { return "--" }
        switch metric {
        case "max", "avg": return String(format: "%.0f %@", v, Units.speedLabel)
        case "dist": return String(format: "%.0f %@", v, Units.distLabel)
        case "econ": return String(format: "%.1f %@", v, Units.econLabel)
        default: return String(format: "%.0f", v)
        }
    }

    var body: some View {
        let c = SxCalc.cal
        let thisMonth = SxCalc.interval(.month, Date()).0
        let rows: [(String, Double)] = (0..<12).reversed().map { i in
            let s = c.date(byAdding: .month, value: -i, to: thisMonth) ?? thisMonth
            let e = c.date(byAdding: .month, value: 1, to: s) ?? s
            let list = store.statTrips.filter { $0.start >= s && $0.start < e }
            return (s.formatted(.dateTime.month(.abbreviated).year(.twoDigits)), value(list))
        }
        ScrollView {
            VStack(spacing: 12) {
                CardBox {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Last 12 months").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.dim)
                        SxBars(values: rows.map { $0.1 }, labels: rows.map { String($0.0.prefix(1)) }, color: Theme.acc)
                    }
                }
                VStack(spacing: 0) {
                    ForEach(Array(rows.reversed().enumerated()), id: \.offset) { _, r in
                        HStack {
                            Text(r.0).font(.system(size: 14)).foregroundColor(.white)
                            Spacer()
                            Text(text(r.1)).font(.system(size: 14, weight: .bold)).foregroundColor(r.1 > 0 ? Theme.cyan : Theme.dim)
                        }.padding(12)
                    }
                }.background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(LocalizedStringKey(title)).navigationBarTitleDisplayMode(.inline)
    }
}

struct SxAchievementsView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let list = SxCalc.achievements(store.statTrips)
        let groups = list.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
        let cols = Array(repeating: GridItem(.flexible(), spacing: 10), count: 2)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(groups, id: \.self) { g in
                    let items = list.filter { $0.group == g }
                    HStack {
                        Text(LocalizedStringKey(g)).font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                        Spacer()
                        Text("\(items.filter { $0.done }.count)/\(items.count)").font(.system(size: 12)).foregroundColor(Theme.dim)
                    }
                    LazyVGrid(columns: cols, spacing: 10) {
                        ForEach(items) { it in
                            VStack(spacing: 6) {
                                Image(systemName: it.icon).font(.system(size: 26)).foregroundColor(it.done ? Theme.warn : Theme.dim.opacity(0.5))
                                Text(it.title).font(.system(size: 13, weight: .bold)).foregroundColor(it.done ? .white : Theme.dim)
                                Text(it.detail).font(.system(size: 10)).foregroundColor(Theme.dim).multilineTextAlignment(.center).lineLimit(2)
                                ProgressView(value: it.progress).tint(it.done ? Theme.good : Theme.acc)
                            }
                            .padding(10).frame(maxWidth: .infinity, minHeight: 130)
                            .background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Achievements").navigationBarTitleDisplayMode(.inline)
    }
}

struct SxStreaksView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let s = SxCalc.streaks(store.statTrips)
        let days = Set(store.statTrips.map { SxCalc.cal.startOfDay(for: $0.start) }).count
        ScrollView {
            VStack(spacing: 12) {
                CardBox {
                    VStack(spacing: 6) {
                        Image(systemName: "flame.fill").font(.system(size: 34)).foregroundColor(Theme.orange)
                        Text("Daily Driver").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                        Text("Keep driving every day to build your streak.").font(.system(size: 12)).foregroundColor(Theme.dim)
                    }.frame(maxWidth: .infinity)
                }
                CardBox {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Consecutive Days").font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                        Text("Days in a row with at least one trip").font(.system(size: 11)).foregroundColor(Theme.dim)
                        HStack {
                            VStack { Text("\(s.current)").font(.system(size: 30, weight: .bold)).foregroundColor(.white); Text("Current").font(.system(size: 11)).foregroundColor(Theme.dim) }.frame(maxWidth: .infinity)
                            VStack { Text("\(s.best)").font(.system(size: 30, weight: .bold)).foregroundColor(.white); Text("Best").font(.system(size: 11)).foregroundColor(Theme.dim) }.frame(maxWidth: .infinity)
                            VStack { Text("\(days)").font(.system(size: 30, weight: .bold)).foregroundColor(.white); Text("Days driven").font(.system(size: 11)).foregroundColor(Theme.dim) }.frame(maxWidth: .infinity)
                        }
                    }
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Streaks").navigationBarTitleDisplayMode(.inline)
    }
}

struct SxMilestonesView: View {
    @EnvironmentObject var store: Store
    private let marks: [(String, Double)] = [("100 km", 100), ("500 km", 500), ("1,000 km", 1000), ("5,000 km", 5000), ("10,000 km", 10000), ("Earth's circumference", 40075), ("To the Moon", 384400)]
    var body: some View {
        let a = SxAgg(store.statTrips)
        let dayCount = Set(store.statTrips.map { SxCalc.cal.startOfDay(for: $0.start) }).count
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 0) {
                    ForEach(marks, id: \.0) { m in
                        let p = min(1, a.dist / m.1)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Image(systemName: p >= 1 ? "checkmark.circle.fill" : "circle").foregroundColor(p >= 1 ? Theme.good : Theme.dim)
                                Text(m.0).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                                Spacer()
                                Text(String(format: "%.0f%%", p * 100)).font(.system(size: 12)).foregroundColor(Theme.dim)
                            }
                            ProgressView(value: p).tint(p >= 1 ? Theme.good : Theme.acc)
                            Text(String(format: "%.1f / %.0f km", a.dist, m.1)).font(.system(size: 10)).foregroundColor(Theme.dim)
                        }.padding(12)
                    }
                }.background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                Text("Fun facts").font(.system(size: 17, weight: .bold)).foregroundColor(.white).padding(.top, 6)
                SxFact(icon: "moon.fill", title: "Distance to the Moon", value: String(format: "%.3f%%", a.dist / 384400 * 100), note: String(format: "%.1f km of 384,400 km", a.dist), color: Theme.cyan)
                SxFact(icon: "figure.walk", title: "If you walked instead", value: SxFmt.dur(a.dist / 5 * 3600), note: "At 5 km/h walking speed", color: Theme.good)
                SxFact(icon: "car.fill", title: "Time in traffic", value: SxFmt.dur(a.idle), note: "Total time spent stationary", color: Theme.warn)
                SxFact(icon: "calendar", title: "Days on the road", value: "\(dayCount)", note: "Different days with at least one trip", color: Theme.violet)
                SxFact(icon: "fuelpump.fill", title: "Fuel used", value: String(format: "%.1f L", a.fuel), note: "Across all recorded trips", color: Theme.orange)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Milestones").navigationBarTitleDisplayMode(.inline)
    }
}

struct SxFact: View {
    let icon: String, title: String, value: String, note: String
    let color: Color
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 20)).foregroundColor(color).frame(width: 40, height: 40).background(color.opacity(0.15)).clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12)).foregroundColor(Theme.dim)
                Text(value).font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                Text(note).font(.system(size: 10)).foregroundColor(Theme.dim)
            }
            Spacer()
        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
