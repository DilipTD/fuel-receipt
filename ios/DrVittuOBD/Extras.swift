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
