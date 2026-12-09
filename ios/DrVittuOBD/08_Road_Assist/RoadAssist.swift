// ═══════════════════════════════════════════════════════════
// FILE: RoadAssist.swift
// WHAT: Road assistant: speed limit lookup from map data, hazards ahead, tile cache.
// DEBUG: RoadNet downloads map tiles; RoadGeo does geometry; RoadAssist combines them. Wrong
//        limit: see DriveLog in Extras.swift. Spoken alerts silent: SpeechOut (bottom of this file) sets up the
//        audio session and speaks; "Test voice alert" in More > Alerts & voice shows where the sound goes.
// ═══════════════════════════════════════════════════════════

import Foundation
import CoreLocation
import AVFoundation
import SwiftUI
import UIKit

struct RWay: Codable {
    var id: Int64
    var name: String
    var ref: String
    var hw: String
    var limit: Int          // marked limit, 0 = none
    var oneway: Bool
    var pts: [Double]       // lat, lon, lat, lon …
    var hgv: Int? = nil     // marked limit for heavy goods vehicles
    var bus: Int? = nil     // marked limit for buses
}

struct RHaz: Codable, Identifiable, Hashable {
    var id: String
    var kind: String
    var lat: Double
    var lon: Double
    var label: String
    var mine: Bool = false
    var photo: String? = nil
}

struct RTile: Codable {
    var la: Double
    var lo: Double
    var r: Double
    var t: Double
    var ways: [RWay]
    var hz: [RHaz]
}

struct RoadInfo {
    var wayId: Int64
    var road: String
    var ref: String
    var hw: String
    var limit: Int?
    var estimated: Bool
    var basis: String
}

struct AheadHaz: Identifiable {
    var id: String { haz.id }
    let haz: RHaz
    let dist: Double
}

enum RoadGeo {
    static func meters(_ la1: Double, _ lo1: Double, _ la2: Double, _ lo2: Double) -> Double {
        let dy = (la2 - la1) * 110_540, dx = (lo2 - lo1) * 111_320 * cos(la1 * .pi / 180)
        return (dx * dx + dy * dy).squareRoot()
    }
    static func bearing(_ la1: Double, _ lo1: Double, _ la2: Double, _ lo2: Double) -> Double {
        let dy = (la2 - la1) * 110_540, dx = (lo2 - lo1) * 111_320 * cos(la1 * .pi / 180)
        var b = atan2(dx, dy) * 180 / .pi
        if b < 0 { b += 360 }
        return b
    }
    static func angDiff(_ a: Double, _ b: Double) -> Double { abs((a - b + 540).truncatingRemainder(dividingBy: 360) - 180) }

    /// Sharp bend on the road ahead: (lat, lon, distance m, advised km/h).
    static func curve(_ w: RWay, _ la: Double, _ lo: Double, _ hd: Double) -> (Double, Double, Double, Int)? {
        let n = w.pts.count / 2
        guard n >= 3 else { return nil }
        let k = cos(la * .pi / 180)
        var bk = -1, bd = 1e9, bb = 0.0
        for i in 0..<(n - 1) {
            let ax = (w.pts[2 * i + 1] - lo) * 111_320 * k, ay = (w.pts[2 * i] - la) * 110_540
            let bx = (w.pts[2 * i + 3] - lo) * 111_320 * k, by = (w.pts[2 * i + 2] - la) * 110_540
            let dx = bx - ax, dy = by - ay, l2 = dx * dx + dy * dy
            let t = l2 > 0 ? max(0, min(1, -(ax * dx + ay * dy) / l2)) : 0
            let d = ((ax + t * dx) * (ax + t * dx) + (ay + t * dy) * (ay + t * dy)).squareRoot()
            if d < bd { bd = d; bk = i; bb = bearing(w.pts[2 * i], w.pts[2 * i + 1], w.pts[2 * i + 2], w.pts[2 * i + 3]) }
        }
        guard bk >= 0, bd <= 40 else { return nil }
        let fwd = angDiff(bb, hd) < 90
        if !fwd && w.oneway { return nil }
        let idx: [Int] = fwd ? Array((bk + 1)..<n) : Array((0...bk).reversed())
        var pLa = la, pLo = lo, cum = 0.0
        var cums: [Double] = [], brs: [Double] = [], vLa: [Double] = [], vLo: [Double] = []
        for i in idx {
            let la2 = w.pts[2 * i], lo2 = w.pts[2 * i + 1]
            let seg = meters(pLa, pLo, la2, lo2)
            if seg < 4 { continue }
            cums.append(cum); brs.append(bearing(pLa, pLo, la2, lo2)); vLa.append(pLa); vLo.append(pLo)
            cum += seg; pLa = la2; pLo = lo2
            if cum > 240 { break }
        }
        guard brs.count >= 2 else { return nil }
        var vPos: [Double] = [], vTurn: [Double] = []
        for i in 0..<(brs.count - 1) {
            vPos.append(cums[i + 1])
            vTurn.append((brs[i + 1] - brs[i] + 540).truncatingRemainder(dividingBy: 360) - 180)
        }
        var maxChg = 0.0, bi = -1
        for i in vPos.indices {
            var sum = 0.0
            for j in i..<vPos.count {
                if vPos[j] - vPos[i] > 60 { break }
                sum += vTurn[j]
                if abs(sum) > maxChg { maxChg = abs(sum); bi = i }
            }
        }
        guard maxChg >= 55, bi >= 0, vPos[bi] >= 25, bi + 1 < vLa.count else { return nil }
        let adv = maxChg < 70 ? 40 : maxChg < 100 ? 30 : 20
        return (vLa[bi + 1], vLo[bi + 1], vPos[bi] - 10, adv)
    }

    /// Distance (m) from the point to the road and the bearing of the nearest piece of it.
    static func nearest(_ w: RWay, _ la: Double, _ lo: Double) -> (d: Double, brg: Double) {
        var best = Double.greatestFiniteMagnitude, brg = 0.0
        let k = cos(la * .pi / 180)
        var i = 0
        while i + 3 < w.pts.count {
            let ax = (w.pts[i + 1] - lo) * 111_320 * k, ay = (w.pts[i] - la) * 110_540
            let bx = (w.pts[i + 3] - lo) * 111_320 * k, by = (w.pts[i + 2] - la) * 110_540
            let dx = bx - ax, dy = by - ay
            let len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, -(ax * dx + ay * dy) / len2)) : 0
            let px = ax + t * dx, py = ay + t * dy
            let d = (px * px + py * py).squareRoot()
            if d < best { best = d; var b = atan2(dx, dy) * 180 / .pi; if b < 0 { b += 360 }; brg = b }
            i += 2
        }
        return (best, brg)
    }

    static func match(_ tiles: [RTile], _ la: Double, _ lo: Double, _ hd: Double?) -> RWay? {
        var best: RWay?, bestCost = 55.0
        for t in tiles where meters(t.la, t.lo, la, lo) < t.r {
            for w in t.ways {
                let n = nearest(w, la, lo)
                if n.d > 45 { continue }
                var cost = n.d
                if let h = hd {
                    let a = angDiff(h, n.brg)
                    if w.oneway && a > 100 { continue }
                    if min(a, 180 - a) > 45 { cost += 30 }
                }
                if cost < bestCost { bestCost = cost; best = w }
            }
        }
        return best
    }

    static func estimate(_ hw: String, _ la: Double, _ lo: Double) -> Int {
        let india = la > 6 && la < 36 && lo > 68 && lo < 98
        let h = hw.replacingOccurrences(of: "_link", with: "")
        if india {
            switch h { case "motorway": return 100; case "trunk": return 80; case "primary": return 70; case "secondary": return 60
            case "tertiary": return 50; case "unclassified": return 40; case "residential": return 30; case "living_street": return 10; default: return 30 }
        }
        switch h { case "motorway": return 110; case "trunk": return 90; case "primary": return 80; case "secondary": return 70
        case "tertiary": return 60; case "unclassified": return 50; case "residential": return 30; case "living_street": return 7; default: return 30 }
    }

    /// "Car", "Truck" or "Bus" (from Settings).
    static var vclass: String { UserDefaults.standard.string(forKey: "vclass") ?? "Car" }

    /// Cap for heavy vehicles by road type (India: trucks 60/80, buses 80; elsewhere 80/100).
    static func heavyCap(_ hw: String, _ la: Double, _ lo: Double) -> Int? {
        let cls = vclass; if cls == "Car" { return nil }
        let india = la > 6 && la < 36 && lo > 68 && lo < 98
        let dual = hw.hasPrefix("motorway") || hw.hasPrefix("trunk")
        if cls == "Truck" { return india ? (dual ? 80 : 60) : 80 }
        return india ? 80 : (dual ? 100 : 80)
    }

    static func limit(_ w: RWay, _ la: Double, _ lo: Double, fixes: [Int64: Int]) -> (Int, Bool, String) {
        if let f = fixes[w.id] { return (f, false, "Set by you") }
        let cls = vclass
        if cls == "Truck", let h = w.hgv { return (h, false, "Marked on the map for trucks (OpenStreetMap)") }
        if cls == "Bus", let b = w.bus ?? w.hgv { return (b, false, w.bus != nil ? "Marked on the map for buses (OpenStreetMap)" : "Marked on the map for heavy vehicles (OpenStreetMap)") }
        let cap = heavyCap(w.hw, la, lo)
        if w.limit > 0 {
            if let c = cap, w.limit > c { return (c, false, "Marked \(w.limit) km/h for cars; capped for \(cls.lowercased())s") }
            return (w.limit, false, "Marked on the map (OpenStreetMap)")
        }
        let e = estimate(w.hw, la, lo)
        return (cap.map { min($0, e) } ?? e, true, "Estimated from the road type – no limit is marked on the map")
    }
}

enum RoadNet {
    static let hosts = ["https://overpass-api.de/api/interpreter", "https://overpass.kumi.systems/api/interpreter", "https://overpass.private.coffee/api/interpreter"]

    static func query(_ la: Double, _ lo: Double, _ r: Int) -> String {
        "[out:json][timeout:50];(way(around:\(r),\(la),\(lo))[\"highway\"~\"^(motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street|motorway_link|trunk_link|primary_link|secondary_link|tertiary_link)$\"];" +
        "node(around:\(r),\(la),\(lo))[\"highway\"=\"speed_camera\"];node(around:\(r),\(la),\(lo))[\"traffic_calming\"];" +
        "node(around:\(r),\(la),\(lo))[\"railway\"=\"level_crossing\"];node(around:\(r),\(la),\(lo))[\"barrier\"=\"toll_booth\"];" +
        "node(around:\(r),\(la),\(lo))[\"amenity\"~\"^(school|hospital)$\"];node(around:\(r),\(la),\(lo))[\"highway\"=\"crossing\"][\"crossing\"!=\"unmarked\"];" +
        "node(around:\(r),\(la),\(lo))[\"hazard\"];way(around:\(r),\(la),\(lo))[\"highway\"=\"construction\"];" +
        "node(around:\(r),\(la),\(lo))[\"noexit\"=\"yes\"];node(around:\(r),\(la),\(lo))[\"highway\"~\"^(mini_roundabout|stop|give_way)$\"];node(around:\(r),\(la),\(lo))[\"ford\"=\"yes\"];);out tags geom;"
    }

    static func fetch(_ la: Double, _ lo: Double, _ r: Double) async -> (RTile?, String) {
        let q = query(la, lo, Int(r))
        var err = ""
        for h in hosts {
            guard let url = URL(string: h) else { continue }
            var req = URLRequest(url: url, timeoutInterval: 55)
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.setValue("DrVittuOBD-iOS (personal OBD app)", forHTTPHeaderField: "User-Agent")
            req.httpBody = ("data=" + (q.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics) ?? "")).data(using: .utf8)
            do {
                let (d, resp) = try await URLSession.shared.data(for: req)
                if (resp as? HTTPURLResponse)?.statusCode == 200, let t = parse(d, la, lo, r) { return (t, "") }
                err = "server \(url.host ?? "") answered \((resp as? HTTPURLResponse)?.statusCode ?? 0)"
            } catch { err = error.localizedDescription }
        }
        return (nil, err)
    }

    static func parse(_ data: Data, _ la: Double, _ lo: Double, _ r: Double) -> RTile? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let els = j["elements"] as? [[String: Any]] else { return nil }
        var ways: [RWay] = [], hz: [RHaz] = []
        func lim(_ s: String?) -> Int {
            guard var s = s?.lowercased(), !s.isEmpty else { return 0 }
            let mph = s.contains("mph"); s = s.filter { $0.isNumber }
            guard let v = Int(s) else { return 0 }
            return mph ? Int(Double(v) * 1.609) : v
        }
        for e in els {
            let tags = e["tags"] as? [String: String] ?? [:]
            let id = (e["id"] as? Int64) ?? Int64(e["id"] as? Int ?? 0)
            if e["type"] as? String == "way" {
                guard let g = e["geometry"] as? [[String: Double]], g.count >= 2 else { continue }
                if tags["highway"] == "construction" {
                    let m = g[g.count / 2]
                    hz.append(RHaz(id: "w\(id)", kind: "work", lat: m["lat"] ?? 0, lon: m["lon"] ?? 0, label: "Road work"))
                    continue
                }
                var pts: [Double] = []
                for p in g { pts.append(p["lat"] ?? 0); pts.append(p["lon"] ?? 0) }
                let ow = ["yes", "1", "true"].contains(tags["oneway"] ?? "") || tags["junction"] == "roundabout"
                var l = lim(tags["maxspeed"]); if l == 0 { l = lim(tags["maxspeed:forward"]) }
                let lh = lim(tags["maxspeed:hgv"] ?? tags["maxspeed:hgv:forward"]), lb = lim(tags["maxspeed:bus"] ?? tags["maxspeed:bus:forward"])
                ways.append(RWay(id: id, name: tags["name"] ?? "", ref: tags["ref"] ?? "", hw: tags["highway"] ?? "", limit: l, oneway: ow, pts: pts, hgv: lh > 0 ? lh : nil, bus: lb > 0 ? lb : nil))
                // warnings that come from the road itself (Android does the same)
                let n2 = g.count                                                                   // number of points on this road
                if tags["junction"] == "roundabout" {                                              // a roundabout: warn at its middle
                    let ma = g.reduce(0.0) { $0 + ($1["lat"] ?? 0) } / Double(n2), mo = g.reduce(0.0) { $0 + ($1["lon"] ?? 0) } / Double(n2)
                    hz.append(RHaz(id: "r\(id)", kind: "round", lat: ma, lon: mo, label: "Roundabout"))
                }
                if tags["tunnel"] == "yes" || tags["tunnel"] == "building_passage" {              // tunnel: warn at the start and the end
                    hz.append(RHaz(id: "t\(id)a", kind: "tunnel", lat: g[0]["lat"] ?? 0, lon: g[0]["lon"] ?? 0, label: "Tunnel"))
                    hz.append(RHaz(id: "t\(id)b", kind: "tunnel", lat: g[n2 - 1]["lat"] ?? 0, lon: g[n2 - 1]["lon"] ?? 0, label: "Tunnel"))
                }
                if let inc = tags["incline"], inc.contains("%"), let iv = Double(inc.filter { "-0123456789.".contains($0) }), abs(iv) >= 8 {   // steep slope
                    hz.append(RHaz(id: "h\(id)", kind: "hill", lat: g[0]["lat"] ?? 0, lon: g[0]["lon"] ?? 0, label: "Steep hill"))
                }
            } else if let la2 = e["lat"] as? Double, let lo2 = e["lon"] as? Double {
                var kind = "", label = ""
                let tc = tags["traffic_calming"] ?? ""
                if tags["highway"] == "speed_camera" || tags["enforcement"] != nil { kind = "camera"; label = "Speed camera" }
                else if !tc.isEmpty { kind = "bump"; label = tc == "rumble_strip" ? "Rumble strip" : "Speed breaker" }
                else if tags["highway"] == "crossing" { kind = "cross"; label = "Pedestrian crossing" }
                else if tags["railway"] == "level_crossing" { kind = "rail"; label = "Level crossing" }
                else if tags["barrier"] == "toll_booth" { kind = "toll"; label = "Toll plaza" }
                else if tags["amenity"] == "school" { kind = "school"; label = "School zone" }
                else if tags["amenity"] == "hospital" { kind = "hospital"; label = "Hospital zone" }
                else if tags["highway"] == "mini_roundabout" { kind = "round"; label = "Mini roundabout" }
                else if tags["highway"] == "stop" { kind = "stop"; label = "Stop sign" }
                else if tags["highway"] == "give_way" { kind = "giveway"; label = "Give way" }
                else if tags["ford"] == "yes" { kind = "ford"; label = "Water crossing" }
                else if tags["noexit"] == "yes" { kind = "deadend"; label = "Dead end" }
                else if tags["hazard"] != nil { kind = "hazard"; label = "Hazard" }
                if !kind.isEmpty { hz.append(RHaz(id: "n\(id)", kind: kind, lat: la2, lon: lo2, label: label)) }
            }
        }
        return RTile(la: la, lo: lo, r: r, t: Date().timeIntervalSince1970, ways: ways, hz: hz)
    }
}

@MainActor
final class RoadAssist: ObservableObject {
    static let shared = RoadAssist()
    static let tileR = 2500.0

    @Published var info: RoadInfo?
    @Published var heading = 0.0
    @Published var speed = 0.0
    @Published var ahead: [AheadHaz] = []
    @Published var status = "Waiting for GPS…"
    @Published var tileCount = 0
    @Published var fetching = false
    @Published var overSec = 0.0
    @Published var driveSec = 0.0
    @Published var alerts = 0
    @Published var mine: [RHaz] = []

    var enabled: Bool { get { UserDefaults.standard.object(forKey: "roadOn") as? Bool ?? true } set { UserDefaults.standard.set(newValue, forKey: "roadOn"); objectWillChange.send() } }
    private var curveAhead: (Double, Double, Double, Int)?
    var curvesOn: Bool { get { UserDefaults.standard.object(forKey: "roadCurves") as? Bool ?? true } set { UserDefaults.standard.set(newValue, forKey: "roadCurves"); objectWillChange.send() } }
    var voice: Bool { get { UserDefaults.standard.object(forKey: "roadVoice") as? Bool ?? true } set { UserDefaults.standard.set(newValue, forKey: "roadVoice"); objectWillChange.send() } }

    private(set) var tiles: [RTile] = []
    private(set) var fixes: [Int64: Int] = [:]
    /// Corrections drawn along a stretch of road (one point every few metres), for roads the map does not know (Android RoadData.setSpan).
    struct SpanPt: Codable { let la: Double; let lo: Double; let lim: Int }
    private(set) var spans: [SpanPt] = Store.loadRoot("roadspan") ?? []

    /// User limit within about 30 m of this point, if any.
    func spanLimit(_ la: Double, _ lo: Double) -> Int? {
        var bestD: Double = 30
        var bestL: Int? = nil
        for p in spans {
            if abs(p.la - la) > 0.0005 || abs(p.lo - lo) > 0.0006 { continue }
            let d: Double = RoadGeo.meters(la, lo, p.la, p.lo)
            if d < bestD { bestD = d; bestL = p.lim }
        }
        return bestL
    }

    /// Saves (or with nil removes) the user limit for every point of this stretch.
    func setSpan(_ pts: [(Double, Double)], _ limit: Int?) {
        spans.removeAll { (s: SpanPt) -> Bool in
            for p in pts { if RoadGeo.meters(p.0, p.1, s.la, s.lo) < 30 { return true } }
            return false
        }
        if let l = limit {
            var last: (Double, Double)? = nil
            for p in pts {
                if let q = last, RoadGeo.meters(q.0, q.1, p.0, p.1) <= 12 { continue }
                spans.append(SpanPt(la: p.0, lo: p.1, lim: l))
                last = p
            }
        }
        Store.saveRoot("roadspan", spans)
        objectWillChange.send()
        lastMatch = .distantPast
        objectWillChange.send()
    }

    /// Map road near a point (for corrections from the replay).
    func wayNear(_ la: Double, _ lo: Double) -> Int64? { RoadGeo.match(tiles, la, lo, nil)?.id }

    /// Limit in force at a point: your stretch correction, else your road correction, else the stored / map value.
    func limitAt(_ la: Double, _ lo: Double, stored: Int?) -> Int? {
        if let s = spanLimit(la, lo) { return s }
        if let w = RoadGeo.match(tiles, la, lo, nil), let f = fixes[w.id] { return f }
        return stored
    }

    /// True when you corrected the limit at this point.
    func hasCorrection(_ la: Double, _ lo: Double) -> Bool {
        if spanLimit(la, lo) != nil { return true }
        if let w = wayNear(la, lo), fixes[w] != nil { return true }
        return false
    }
    private(set) var lat = 0.0
    private(set) var lon = 0.0
    var hasFix: Bool { lat != 0 }
    private var lastMatch = Date.distantPast, lastFetch = Date.distantPast, lastTick = Date()
    private var announced = Set<String>()
    private var lastOver = Date.distantPast

    init() {
        tiles = Store.loadRoot("roadtiles") ?? []
        mine = Store.loadRoot("roadhaz") ?? []
        let f: [String: Int] = Store.loadRoot("roadfix") ?? [:]
        fixes = Dictionary(uniqueKeysWithValues: f.compactMap { k, v in Int64(k).map { ($0, v) } })
        tileCount = tiles.count
    }

    var allTiles: [RTile] { tiles }

    func setFix(_ wayId: Int64, _ limit: Int?) {
        if let l = limit { fixes[wayId] = l } else { fixes.removeValue(forKey: wayId) }
        Store.saveRoot("roadfix", Dictionary(uniqueKeysWithValues: fixes.map { (String($0.key), $0.value) }))
        lastMatch = .distantPast
    }

    /// Hazard dropped on the map at a chosen spot (Map review long-press).
    func report(_ kind: String, _ label: String, at la: Double, _ lo: Double) {
        mine.append(RHaz(id: "m\(Int(Date().timeIntervalSince1970 * 1000))", kind: kind, lat: la, lon: lo, label: label, mine: true, photo: nil))
        Store.saveRoot("roadhaz", mine)
        objectWillChange.send()
    }

    func report(_ kind: String, _ label: String, photo: String? = nil) {
        guard lat != 0 else { return }
        mine.append(RHaz(id: "m\(Int(Date().timeIntervalSince1970))", kind: kind, lat: lat, lon: lon, label: label, mine: true, photo: photo))
        Store.saveRoot("roadhaz", mine)
    }

    /// Limit read from a sign by the camera (kept for about 2 km / 5 minutes, like Android).
    @Published var signLimit: Int?
    private var signAt = Date.distantPast
    private var signLa = 0.0, signLo = 0.0
    func setSignLimit(_ v: Int) {
        if signLimit != v { say(Lf("Speed limit %@", "\(v)")) }
        signLimit = v; signAt = Date(); signLa = lat; signLo = lon
    }
    /// Limit in force now: a recent camera sign wins over the map.
    var effectiveLimit: Int? {
        if let s = signLimit, Date().timeIntervalSince(signAt) < 300, lat == 0 || RoadGeo.meters(signLa, signLo, lat, lon) < 2000 { return s }
        return info?.limit
    }

    var myHazards: [RHaz] { mine }
    func importUserData(hazards: [RHaz], fixes fx: [Int64: Int]) {
        mine += hazards; Store.saveRoot("roadhaz", mine)
        for (k, v) in fx { fixes[k] = v }
        Store.saveRoot("roadfix", Dictionary(uniqueKeysWithValues: fixes.map { (String($0.key), $0.value) }))
    }
    var fixCount: Int { fixes.count }
    func clearFixes() { fixes = [:]; Store.saveRoot("roadfix", [String: Int]()); objectWillChange.send() }

    func deleteMine(_ id: String) { mine.removeAll { $0.id == id }; Store.saveRoot("roadhaz", mine); objectWillChange.send() }

    /// Offline maps: export the downloaded road tiles to a file, or import them on another phone.
    func exportMaps() -> URL? {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("DrVittu_roads_\(Date().text("yyyyMMdd")).json")
        guard let d = try? JSONEncoder().encode(tiles), (try? d.write(to: u)) != nil else { return nil }
        return u
    }
    func importMaps(_ d: Data) -> Int {
        guard let t = try? JSONDecoder().decode([RTile].self, from: d) else { return -1 }
        for x in t { add(x) }
        return t.count
    }

    func clearMaps() { tiles = []; tileCount = 0; Store.saveRoot("roadtiles", tiles); info = nil }

    private func covered(_ la: Double, _ lo: Double, margin: Double) -> Bool {
        tiles.contains { RoadGeo.meters($0.la, $0.lo, la, lo) < $0.r - margin }
    }

    func downloadHere() { if lat != 0 { Task { await fetchTile(lat, lon, force: true) } } }

    private func fetchTile(_ la: Double, _ lo: Double, force: Bool = false) async {
        if fetching { return }
        if !force && Date().timeIntervalSince(lastFetch) < 60 { return }
        fetching = true; lastFetch = Date(); status = "Downloading road data…"
        let (t, err) = await RoadNet.fetch(la, lo, RoadAssist.tileR)
        fetching = false
        if let t { add(t); status = "Road data ready" } else { status = "Could not download road data (\(err))" }
    }

    func add(_ t: RTile) {
        tiles.removeAll { RoadGeo.meters($0.la, $0.lo, t.la, t.lo) < 400 }
        tiles.append(t)
        if tiles.count > 30 { tiles.removeFirst(tiles.count - 30) }
        tileCount = tiles.count
        Store.saveRoot("roadtiles", tiles)
        lastMatch = .distantPast
    }

    func onLocation(_ l: CLLocation, speedKmh: Double) {
        guard enabled else { return }
        lat = l.coordinate.latitude; lon = l.coordinate.longitude; speed = speedKmh
        if l.course >= 0 && speedKmh > 4 { heading = l.course }
        let now = Date()
        let dt = min(5, now.timeIntervalSince(lastTick)); lastTick = now
        if speedKmh > 3 { driveSec += dt }
        if !covered(lat, lon, margin: 300) { Task { await fetchTile(lat, lon) } }
        guard now.timeIntervalSince(lastMatch) >= 1 else { return }
        lastMatch = now
        curveAhead = nil
        if let w = RoadGeo.match(tiles, lat, lon, speedKmh > 4 ? heading : nil) {
            if curvesOn, speedKmh >= 15, !w.hw.contains("link"), let c = RoadGeo.curve(w, lat, lon, heading) { curveAhead = (c.0, c.1, c.2, c.3) }
            var (lim, est, basis) = RoadGeo.limit(w, lat, lon, fixes: fixes)
            if let sl = spanLimit(lat, lon) { lim = sl; est = false; basis = "Set by you" }
            info = RoadInfo(wayId: w.id, road: w.name, ref: w.ref, hw: w.hw, limit: lim, estimated: est, basis: basis)
            status = "Road matched"
            let useLim = effectiveLimit ?? lim
            if speedKmh > Double(useLim) * 1.05 + 2 {
                overSec += dt
                if now.timeIntervalSince(lastOver) > 25 { lastOver = now; alerts += 1; say(Lf("Speed limit %@", "\(useLim)")) }
            }
        } else if let sl = spanLimit(lat, lon) {
            info = RoadInfo(wayId: 0, road: "", ref: "", hw: "", limit: sl, estimated: false, basis: "Set by you")
        } else { info = nil; if !fetching { status = covered(lat, lon, margin: 0) ? "No road found here" : status } }
        updateAhead()
        DriveLog.add(lat: lat, lon: lon, speed: speedKmh, info: info, limit: effectiveLimit)
        Traffic.shared.onLocation(lat: lat, lon: lon, heading: heading, speed: speedKmh)
    }

    private func updateAhead() {
        var out: [AheadHaz] = []
        let all = tiles.filter { RoadGeo.meters($0.la, $0.lo, lat, lon) < $0.r }.flatMap { $0.hz } + mine
        var seen = Set<String>()
        if let c = curveAhead {
            let id = String(format: "curve_%.4f_%.4f", c.0, c.1)
            out.append(AheadHaz(haz: RHaz(id: id, kind: "curve", lat: c.0, lon: c.1, label: "Sharp curve · ease to \(c.3)"), dist: c.2))
            if c.2 < 200, speed > Double(c.3) + 5, announced.insert(id).inserted { alerts += 1; say(Lf("Sharp curve ahead, ease to %@", "\(c.3)")) }
            seen.insert(id)
        }
        for h in all where seen.insert(h.id).inserted {
            let d = RoadGeo.meters(lat, lon, h.lat, h.lon)
            if d > 700 { continue }
            if speed > 5 && RoadGeo.angDiff(heading, RoadGeo.bearing(lat, lon, h.lat, h.lon)) > 40 { continue }
            out.append(AheadHaz(haz: h, dist: d))
        }
        out.sort { $0.dist < $1.dist }
        ahead = Array(out.prefix(5))
        if let n = out.first, n.dist < 250, speed > 5, !["signal", "cross"].contains(n.haz.kind), announced.insert(n.haz.id).inserted {
            alerts += 1; say(Lf("%@ ahead", n.haz.label.loc))
        }
        if announced.count > 400 { announced.removeAll() }
    }

    /// Speaks `s` and gives a short buzz. `force` is for car alerts and replies to your voice: they have their own switches,
    /// so the road "Spoken alerts" switch must not mute them.
    func say(_ s: String, force: Bool = false) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()    // short buzz with every alert
        guard voice || force else { return }                          // the road "Spoken alerts" switch is off and this is a road message
        // while hands-free listening really runs, its microphone session is left as it is (switching to playback would stop the listener)
        SpeechOut.shared.speak(s, micBusy: VoiceCmd.shared.micInUse)  // set up the audio and speak
    }

    /// "Test voice alert" button: speaks a short phrase the way real alerts are spoken and tells in words where the sound goes (or what is wrong).
    func testVoice() -> String {
        guard Prefs.voiceAlerts else { return "Voice alerts are switched off. Turn them on above and try again." }   // the switch above the button
        let problem = SpeechOut.shared.speak("Voice alerts are working", micBusy: VoiceCmd.shared.micInUse)           // same path as a real alert
        if !problem.isEmpty { return problem }                        // iOS refused the audio or the volume is down: say why
        let r = SpeechOut.shared.route                                // where the sound goes
        let car = r.hasPrefix("Bluetooth") || r.hasPrefix("the car")  // a car stereo is only heard on its Bluetooth source
        return "Playing through \(r). Heard nothing? Check the iPhone volume" + (car ? " and that the car stereo is on its Bluetooth source." : ".")
    }

    /// "NH48 · Main Road", or a plain fallback.
    var roadName: String {
        if !enabled { return "Road assistant is off" }
        let parts: [String] = [info?.ref ?? "", info?.road ?? ""].filter { !$0.isEmpty }
        return parts.isEmpty ? "Current road" : parts.joined(separator: " · ")
    }

    func compass() -> String { ["N", "NE", "E", "SE", "S", "SW", "W", "NW"][Int((heading + 22.5) / 45) % 8] }

    /// Limit for every point of a recorded drive (used to colour the route). Downloads road data for the area if needed.
    func limits(for pts: [TrackPoint]) async -> [Int?] {
        guard pts.count > 1 else { return [] }
        let stride = 3
        var idx = Array(Swift.stride(from: 0, to: pts.count, by: stride)); if idx.last != pts.count - 1 { idx.append(pts.count - 1) }
        for k in [idx[0], idx[idx.count / 2], idx[idx.count - 1]] where !covered(pts[k].lat, pts[k].lon, margin: 300) {
            let (t, _) = await RoadNet.fetch(pts[k].lat, pts[k].lon, RoadAssist.tileR)
            if let t { add(t) }
        }
        let snap = tiles, fx = fixes, sp = spans
        let res = await Task.detached(priority: .utility) { () -> [Int?] in
            var out = [Int?](repeating: nil, count: pts.count)
            var last: Int? = nil
            for (n, i) in idx.enumerated() {
                let p = pts[i]
                let q = pts[min(i + stride, pts.count - 1)]
                let hd: Double? = (q.lat != p.lat || q.lon != p.lon) ? RoadGeo.bearing(p.lat, p.lon, q.lat, q.lon) : nil
                if let w = RoadGeo.match(snap, p.lat, p.lon, hd) { last = RoadGeo.limit(w, p.lat, p.lon, fixes: fx).0 }
                else if n > 0 && p.speed < 1 { /* keep */ } else { last = nil }
                let to = n + 1 < idx.count ? idx[n + 1] : pts.count
                for j in i..<to { out[j] = last }
            }
            for j in 0..<pts.count {
                if out[j] == nil, let l = pts[j].lim, l > 0 { out[j] = l }
                let p = pts[j]
                var bestD: Double = 30
                var bestL: Int? = nil
                for q in sp {
                    if abs(q.la - p.lat) > 0.0005 || abs(q.lo - p.lon) > 0.0006 { continue }
                    let d: Double = RoadGeo.meters(p.lat, p.lon, q.la, q.lo)
                    if d < bestD { bestD = d; bestL = q.lim }
                }
                if let b = bestL { out[j] = b }
            }
            return out
        }.value
        return res
    }
}

/// Speaks the app's alerts. Sets up the iPhone's audio before each phrase (so it is heard with the screen off, over music and with the
/// silent switch on) and hands the audio back to other apps afterwards, so their volume returns to normal.
final class SpeechOut: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {   // used on the main thread only; "unchecked" silences the Sendable warning
    static let shared = SpeechOut()                                   // one speaker for the whole app
    private let synth = AVSpeechSynthesizer()                         // kept for the life of the app, so a phrase is never cut off by it being freed
    private var micBusy = false                                       // true while a microphone session (hands-free) must be left alone

    override init() {
        super.init()                                                  // NSObject set-up first
        synth.delegate = self                                         // to hear when a phrase has ended
        // a call, Siri or another app can take the sound away for a while: note when it is given back
        NotificationCenter.default.addObserver(self, selector: #selector(interruptionChanged(_:)), name: AVAudioSession.interruptionNotification, object: nil)
    }

    /// Speaks `text` after any phrase that is already playing. Returns "" when it was handed to the speaker, otherwise the problem in words.
    @discardableResult
    func speak(_ text: String, micBusy busy: Bool) -> String {
        micBusy = busy                                                // remember whether the microphone session is in use
        var problem = ""                                              // what went wrong, if anything
        let session = AVAudioSession.sharedInstance()                 // the app's audio session
        if !busy {                                                    // no microphone running: set the session up for speech
            do {
                // .playback sounds with the silent switch on and while the app is in the background; duckOthers lowers music meanwhile
                try session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers])
                try session.setActive(true)                           // take the speaker
            } catch {
                problem = "iOS would not start the audio (code \((error as NSError).code)). Another app or a call may be using it."
            }
        }
        // a volume turned right down is the commonest "silent alert": say so (only checked once the audio started, as the value is not reliable before)
        if problem.isEmpty && session.outputVolume < 0.05 { problem = "The iPhone volume looks turned right down. Raise it with the side buttons." }
        let u = AVSpeechUtterance(string: NSLocalizedString(text, comment: ""))   // the phrase, in the app's language (English when no translation)
        if let v = SpeechOut.voice() { u.voice = v }                  // a voice for that language, so the words are pronounced properly
        u.rate = 0.5                                                  // normal speaking speed
        u.volume = 1                                                  // full volume (relative to the iPhone volume)
        if synth.isPaused { synth.continueSpeaking() }                // an earlier interruption left the speech paused: carry on
        synth.speak(u)                                                // queue the phrase
        return problem                                                // "" = all well
    }

    /// A voice for the language the app is showing, shaped by the "Voice style" choices in More (gender and, for English, the accent).
    static func voice() -> AVSpeechSynthesisVoice? {
        let gender = UserDefaults.standard.string(forKey: "voiceGender") ?? "any"                          // "any", "female" or "male"
        let accent = UserDefaults.standard.string(forKey: "voiceAccent") ?? "auto"                         // "auto", "en-GB", "en-US" or "en-IN"
        let lang = Bundle.main.preferredLocalizations.first ?? "en"                                        // language the app is showing
        var want = lang == "zh-Hans" ? "zh-CN" : lang == "zh-Hant" ? "zh-TW" : lang                       // the voice list uses region codes for Chinese
        if lang == "en" && accent != "auto" { want = accent }                                              // English: the chosen accent
        let base = want.split(separator: "-").first.map(String.init) ?? want                               // "hi" from "hi-IN"
        let all = AVSpeechSynthesisVoice.speechVoices()                                                    // every voice installed on the iPhone
        if lang == "en" && accent == "auto" && gender == "any" { return nil }                              // nothing chosen: the phone's default voice
        var pool = all.filter { $0.language == want }                                                      // voices that match the exact language and region
        if pool.isEmpty { pool = all.filter { $0.language.hasPrefix(base) } }                              // else the same language in any region
        if gender != "any" {                                                                               // a gender was chosen
            let g: AVSpeechSynthesisVoiceGender = gender == "male" ? .male : .female                       // the matching setting value
            let same = pool.filter { $0.gender == g }                                                      // voices of that gender
            if !same.isEmpty { pool = same }                                                               // use them when there are any
        }
        return pool.max { $0.quality.rawValue < $1.quality.rawValue }                                      // the best quality one (nil = default voice)
    }

    /// Where the sound goes right now, in words (shown by the test button).
    var route: String {
        guard let out = AVAudioSession.sharedInstance().currentRoute.outputs.first else { return "no speaker" }   // nothing connected
        switch out.portType {                                         // what kind of output it is
        case .builtInSpeaker: return "the iPhone speaker"
        case .builtInReceiver: return "the iPhone earpiece (quiet)"
        case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE: return "Bluetooth (\(out.portName))"
        case .carAudio: return "the car (\(out.portName))"
        case .headphones: return "the headphones"
        default: return out.portName                                  // anything else: its own name
        }
    }

    /// A phrase finished or was cut off.
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { phraseEnded() }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { phraseEnded() }

    /// After a phrase: a moment later, if nothing more is being spoken and no microphone session needs the audio, give it back
    /// so music and navigation return to full volume.
    private func phraseEnded() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in                 // wait: a queued phrase starts at once and keeps the audio
            guard let self = self, !self.synth.isSpeaking, !self.micBusy else { return }       // still speaking, or hands-free needs the session
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)   // release it; others may resume
        }
    }

    /// A call, Siri or another app took the audio away and gave it back: make sure a phrase that was waiting carries on.
    @objc private func interruptionChanged(_ n: Notification) {
        guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,                // what happened
              AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }          // only when the interruption is over
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.synth.isPaused || self.synth.isSpeaking else { return } // nothing waiting to be spoken
            if !self.micBusy { try? AVAudioSession.sharedInstance().setActive(true) }           // take the speaker back (hands-free keeps its own session)
            if self.synth.isPaused { self.synth.continueSpeaking() }                            // carry on with the paused phrase
        }
    }
}
