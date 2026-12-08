// FILE: TripList.swift
// WHAT: Trips list tools — search, Filter & Sort sheet, select mode, Merge Trips, Import GPX and the per-trip numbers they need.
// DEBUG: TripQuery decides which drives show; TripMetrics reads elevation/load/throttle/stops from the saved track (cached).

import SwiftUI
import CoreLocation
import UniformTypeIdentifiers

// MARK: - Sorting and filtering

enum TripSort: String, CaseIterable, Identifiable, Codable {
    case newest, oldest, distance, speed, duration, avgSpeed, elevation, moving, stops
    var id: String { rawValue }
    var title: String {
        switch self {
        case .newest: return "Newest First"; case .oldest: return "Oldest First"; case .distance: return "Longest Distance"
        case .speed: return "Highest Speed"; case .duration: return "Longest Duration"; case .avgSpeed: return "Highest Avg Speed"
        case .elevation: return "Most Elevation Gain"; case .moving: return "Most Moving Time"; case .stops: return "Most Stops"
        }
    }
    var icon: String {
        switch self {
        case .newest, .oldest: return "calendar"; case .distance: return "road.lanes"; case .speed: return "speedometer"
        case .duration: return "clock"; case .avgSpeed: return "gauge.with.dots.needle.50percent"; case .elevation: return "mountain.2"
        case .moving: return "figure.walk"; case .stops: return "stop.circle"
        }
    }
}

struct RangeF: Codable, Equatable {
    var on = false
    var lo = 0.0
    var hi = 0.0   // 0 = no upper limit
    func ok(_ v: Double) -> Bool { !on || (v >= lo && (hi <= 0 || v <= hi)) }
}

struct TripQuery: Codable, Equatable {
    var sort = TripSort.newest
    var favOnly = false
    var tags: [String] = []
    var dist = RangeF(), maxSpd = RangeF(), dur = RangeF(), elev = RangeF()
    var rpm = RangeF(), load = RangeF(), absLoad = RangeF(), thr = RangeF()

    var needsTrack: Bool { elev.on || load.on || absLoad.on || thr.on || sort == .elevation || sort == .stops }
    var activeCount: Int {
        [favOnly, !tags.isEmpty, dist.on, maxSpd.on, dur.on, elev.on, rpm.on, load.on, absLoad.on, thr.on].filter { $0 }.count
    }

    static func load(_ raw: String) -> TripQuery { (try? JSONDecoder().decode(TripQuery.self, from: Data(raw.utf8))) ?? TripQuery() }
    var raw: String { (try? String(data: JSONEncoder().encode(self), encoding: .utf8)) ?? "" }

    /// Search text matches the name, note, tags, date and the departure/arrival place names.
    @MainActor static func matches(_ t: Trip, _ q: String, _ store: Store) -> Bool {
        let s = q.trimmingCharacters(in: .whitespaces).lowercased()
        if s.isEmpty { return true }
        var hay = [t.name ?? "", t.note ?? "", (t.tags ?? []).joined(separator: " "), t.start.text("dd MMM yyyy EEEE MMMM HH:mm")]
        let p = store.track(t.id)
        if let a = p.first, let b = p.last { hay.append(Places.cached(a.lat, a.lon) ?? ""); hay.append(Places.cached(b.lat, b.lon) ?? "") }
        return hay.joined(separator: " ").lowercased().contains(s)
    }

    @MainActor func apply(_ list: [Trip], search: String, store: Store) -> [Trip] {
        var out = list.filter { t in
            if favOnly && t.fav != true { return false }
            if !tags.isEmpty && Set(t.tags ?? []).isDisjoint(with: tags) { return false }
            if !dist.ok(Units.dist(t.distanceKm)) || !maxSpd.ok(Units.speed(t.maxSpeed)) || !dur.ok(t.durationS / 60) || !rpm.ok(t.maxRpm ?? 0) { return false }
            if elev.on || load.on || absLoad.on || thr.on {
                let m = TripMetrics.of(t, store)
                if !elev.ok(m.elevGain) || !load.ok(m.maxLoad) || !absLoad.ok(m.maxAbs) || !thr.ok(m.maxThr) { return false }
            }
            return TripQuery.matches(t, search, store)
        }
        switch sort {
        case .newest: out.sort { $0.start > $1.start }
        case .oldest: out.sort { $0.start < $1.start }
        case .distance: out.sort { $0.distanceKm > $1.distanceKm }
        case .speed: out.sort { $0.maxSpeed > $1.maxSpeed }
        case .duration: out.sort { $0.durationS > $1.durationS }
        case .avgSpeed: out.sort { $0.avgSpeed > $1.avgSpeed }
        case .elevation: out.sort { TripMetrics.of($0, store).elevGain > TripMetrics.of($1, store).elevGain }
        case .moving: out.sort { $0.movingS > $1.movingS }
        case .stops: out.sort { TripMetrics.of($0, store).stops > TripMetrics.of($1, store).stops }
        }
        return out
    }
}

/// Numbers that need the saved track. Cached by drive so scrolling stays smooth.
enum TripMetrics {
    struct M { var elevGain = 0.0, maxLoad = 0.0, maxAbs = 0.0, maxThr = 0.0, stops = 0 }
    @MainActor private static var cache: [UUID: M] = [:]

    @MainActor static func of(_ t: Trip, _ store: Store) -> M {
        if let c = cache[t.id] { return c }
        let p = store.track(t.id)
        var m = M()
        let alt = p.compactMap { $0.pids?["FFA1"] }
        if alt.count > 2 {
            let s = alt.indices.map { i -> Double in let lo = max(0, i - 2), hi = min(alt.count - 1, i + 2); return alt[lo...hi].reduce(0, +) / Double(hi - lo + 1) }
            for i in 1..<s.count { let d = s[i] - s[i - 1]; if d > 0.5 { m.elevGain += d } }
        }
        var still = false
        for x in p {
            m.maxLoad = max(m.maxLoad, x.pids?["4"] ?? 0); m.maxAbs = max(m.maxAbs, x.pids?["43"] ?? 0); m.maxThr = max(m.maxThr, x.pids?["11"] ?? 0)
            let st = x.speed < 1
            if st && !still { m.stops += 1 }
            still = st
        }
        cache[t.id] = m
        return m
    }
    @MainActor static func clear() { cache.removeAll() }
}

// MARK: - Merge and GPX import

extension Store {
    /// Joins the selected drives into one drive (route, distance, time and counters are added up) and removes the originals.
    func merge(_ ids: Set<UUID>) {
        let sel = trips.filter { ids.contains($0.id) }.sorted { $0.start < $1.start }
        guard sel.count > 1, let first = sel.first, let last = sel.last else { return }
        let pts = sel.flatMap { track($0.id) }.sorted { $0.t < $1.t }
        var m = first
        m.id = UUID(); m.end = max(last.end, sel.map { $0.end }.max() ?? last.end)
        m.distanceKm = sel.reduce(0) { $0 + $1.distanceKm }
        m.fuelL = sel.reduce(0) { $0 + $1.fuelL }
        m.maxSpeed = sel.map { $0.maxSpeed }.max() ?? 0
        m.idleS = sel.reduce(0) { $0 + $1.idleS }
        m.movingS = sel.reduce(0) { $0 + $1.movingS }
        func si(_ f: (Trip) -> Int?) -> Int? { sel.contains { f($0) != nil } ? sel.reduce(0) { $0 + (f($1) ?? 0) } : nil }
        m.rapidAcc = si { $0.rapidAcc }; m.hardBrake = si { $0.hardBrake }; m.suddenBrake = si { $0.suddenBrake }; m.corner = si { $0.corner }
        m.overspeed = si { $0.overspeed }; m.overRev = si { $0.overRev }; m.coldRev = si { $0.coldRev }; m.longIdle = si { $0.longIdle }
        m.overspeedS = sel.reduce(0) { $0 + ($1.overspeedS ?? 0) }
        m.maxRpm = sel.compactMap { $0.maxRpm }.max(); m.maxCoolant = sel.compactMap { $0.maxCoolant }.max()
        m.name = nil; m.photo = nil; m.segs = nil
        m.tags = Array(Set(sel.flatMap { $0.tags ?? [] })); if m.tags?.isEmpty == true { m.tags = nil }
        m.fav = sel.contains { $0.fav == true } ? true : nil
        Store.save("track_" + m.id.uuidString, pts)
        for t in sel { delete(trip: t) }
        trips.insert(m, at: 0)
        TripMetrics.clear()
    }

    /// Reads a GPX file (track points with time and optional elevation) and saves it as a drive.
    func importGPX(_ url: URL) -> Bool {
        let ok = url.startAccessingSecurityScopedResource(); defer { if ok { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return false }
        let parser = GPXReader()
        let xml = XMLParser(data: data); xml.delegate = parser; xml.parse()
        var raw = parser.pts
        guard raw.count > 1 else { return false }
        if raw.contains(where: { $0.t == 0 }) { var t = Date().timeIntervalSince1970 - Double(raw.count); for i in raw.indices { raw[i].t = t; t += 1 } }
        raw.sort { $0.t < $1.t }
        var pts: [TrackPoint] = []
        for (i, r) in raw.enumerated() {
            var kmh = 0.0
            if i > 0 {
                let a = raw[i - 1]; let dt = max(0.5, r.t - a.t)
                let d = CLLocation(latitude: a.lat, longitude: a.lon).distance(from: CLLocation(latitude: r.lat, longitude: r.lon))
                kmh = d / dt * 3.6
            }
            var tp = TrackPoint(t: r.t, lat: r.lat, lon: r.lon, speed: min(kmh, 300), rpm: 0)
            if let e = r.ele { tp.pids = ["FFA1": e] }
            pts.append(tp)
        }
        if pts.count > 1 { pts[0].speed = pts[1].speed }
        let s = TripCut.stats(pts)
        var t = Trip(start: Date(timeIntervalSince1970: pts[0].t), end: Date(timeIntervalSince1970: pts[pts.count - 1].t), distanceKm: s.km, fuelL: 0, maxSpeed: s.maxSpeed, idleS: s.idleS, movingS: s.moveS, odoStart: 0)
        t.name = url.deletingPathExtension().lastPathComponent
        t.imported = true
        Store.save("track_" + t.id.uuidString, pts)
        trips.insert(t, at: 0)
        return true
    }
}

private final class GPXReader: NSObject, XMLParserDelegate {
    struct P { var lat: Double; var lon: Double; var t: Double; var ele: Double? }
    var pts: [P] = []
    private var cur: P?
    private var text = ""
    private static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private static let iso2: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
    func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
        text = ""
        if e == "trkpt", let la = Double(a["lat"] ?? ""), let lo = Double(a["lon"] ?? "") { cur = P(lat: la, lon: lo, t: 0, ele: nil) }
    }
    func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
    func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        let v = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if e == "ele" { cur?.ele = Double(v) }
        else if e == "time" { if let d = GPXReader.iso.date(from: v) ?? GPXReader.iso2.date(from: v) { cur?.t = d.timeIntervalSince1970 } }
        else if e == "trkpt", let c = cur { pts.append(c); cur = nil }
    }
}

// MARK: - Filter & Sort sheet

struct TripFilterSheet: View {
    @Binding var q: TripQuery
    @Binding var period: Int
    let tags: [String]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    head("Sort By", "arrow.up.arrow.down")
                    VStack(spacing: 0) {
                        ForEach(TripSort.allCases) { s in
                            Button { q.sort = s } label: {
                                HStack { Image(systemName: s.icon).foregroundColor(Theme.acc).frame(width: 26); Text(s.title.loc).foregroundColor(Theme.acc); Spacer(); if q.sort == s { Image(systemName: "checkmark").foregroundColor(Theme.acc) } }.padding(.vertical, 12).padding(.horizontal, 14)
                            }
                            if s != TripSort.allCases.last { Divider().background(Color.white.opacity(0.08)) }
                        }
                    }.background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    toggleRow("Favorites Only", "star.fill", Theme.acc, $q.favOnly)
                    Text("Show only the trips you starred.".loc).font(.system(size: 11.5)).foregroundColor(Theme.dim).padding(.leading, 6)

                    head("Date Range", "calendar.badge.clock")
                    HStack {
                        Image(systemName: "calendar").foregroundColor(Theme.acc)
                        Text("Period".loc).foregroundColor(.white); Spacer()
                        Menu {
                            ForEach(Array(TripFilter.names.enumerated()), id: \.offset) { i, n in Button { period = i } label: { if i == period { Label(n.loc, systemImage: "checkmark") } else { Text(n.loc) } } }
                        } label: { Text(TripFilter.names[min(period, TripFilter.names.count - 1)].loc + " ⇅").foregroundColor(Theme.acc) }
                    }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    if !tags.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack { Image(systemName: "tag.fill").foregroundColor(Theme.acc); Text("Tags".loc).foregroundColor(.white); Spacer() }
                            FlowTags(all: tags, sel: $q.tags)
                        }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }

                    rangeRow("Distance", "road.lanes", Units.distLabel, $q.dist, 100)
                    rangeRow("Max Speed", "speedometer", Units.speedLabel, $q.maxSpd, 200)
                    rangeRow("Duration", "clock", "min", $q.dur, 180)
                    rangeRow("Elevation Gain", "mountain.2", "m", $q.elev, 500)
                    rangeRow("Max Engine RPM", "gauge.with.dots.needle.67percent", "rpm", $q.rpm, 7000)
                    rangeRow("Max Engine Load", "bolt.fill", "%", $q.load, 100)
                    rangeRow("Max Absolute Load", "bolt.circle.fill", "%", $q.absLoad, 100)
                    rangeRow("Max Throttle", "pedal.accelerator", "%", $q.thr, 100)
                }.padding(16)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("Filter & Sort".loc).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("Reset".loc) { q = TripQuery(); period = 0 }.foregroundColor(Theme.acc) }
                ToolbarItem(placement: .navigationBarTrailing) { Button("Done".loc) { dismiss() }.fontWeight(.bold).foregroundColor(Theme.acc) }
            }
        }
        .presentationDetents([.large])
    }

    private func head(_ t: String, _ icon: String) -> some View {
        HStack(spacing: 6) { Image(systemName: icon).foregroundColor(Theme.dim); Text(t.loc).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.dim) }.padding(.top, 6)
    }
    private func toggleRow(_ t: String, _ icon: String, _ c: Color, _ b: Binding<Bool>) -> some View {
        HStack { Image(systemName: icon).foregroundColor(c).frame(width: 26); Text(t.loc).foregroundColor(.white); Spacer(); Toggle("", isOn: b).labelsHidden().tint(Theme.acc) }
            .padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
    private func rangeRow(_ t: String, _ icon: String, _ unit: String, _ r: Binding<RangeF>, _ top: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Image(systemName: icon).foregroundColor(Theme.acc).frame(width: 26); Text(t.loc).foregroundColor(.white); Spacer(); Toggle("", isOn: r.on).labelsHidden().tint(Theme.acc) }
            if r.wrappedValue.on {
                HStack(spacing: 10) {
                    num("Min", r.lo); num("Max (0 = any)", r.hi)
                    Text(unit.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
                }
            }
        }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
    private func num(_ ph: String, _ v: Binding<Double>) -> some View {
        TextField(ph.loc, value: v, format: .number).keyboardType(.decimalPad).padding(8).background(Color.white.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius: 10)).foregroundColor(.white)
    }
}

private struct FlowTags: View {
    let all: [String]
    @Binding var sel: [String]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(all, id: \.self) { t in
                    let on = sel.contains(t)
                    Button { if on { sel.removeAll { $0 == t } } else { sel.append(t) } } label: {
                        Text("#" + t).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 6)
                            .background(on ? Theme.acc : Color.white.opacity(0.1)).foregroundColor(on ? .black : .white).clipShape(Capsule())
                    }
                }
            }
        }
    }
}

// MARK: - Small chip

struct FilterChip: View {
    let icon: String
    let text: String
    var body: some View {
        HStack(spacing: 5) { Image(systemName: icon).font(.system(size: 10)); Text(text.loc).font(.system(size: 11.5, weight: .semibold)) }
            .foregroundColor(Theme.acc).padding(.horizontal, 9).padding(.vertical, 5).background(Theme.acc.opacity(0.15)).clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
