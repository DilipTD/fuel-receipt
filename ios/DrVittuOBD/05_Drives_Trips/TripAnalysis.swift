// ═══════════════════════════════════════════════════════════════════
// FILE: TripAnalysis.swift
// WHAT: Trip Details analysis cards (insights, stat grid, time at speed, speed over time,
//       G-force, stops, distance by hour, sprints, limit violations, accel/braking, turns,
//       max-speed location). Same maths as the Android TripAnalysis.kt.
// ═══════════════════════════════════════════════════════════════════

import SwiftUI
import Charts
import MapKit
import CoreLocation

/// Everything the analysis cards show, computed once from a trip's track.
struct TripAn {
    struct Stop { var start: Double; var dur: Double }
    struct Viol { var peakOver: Double }

    var moveS = 0.0, idleS = 0.0, distKm = 0.0
    var secB = [Double](repeating: 0, count: 6)
    var kmB = [Double](repeating: 0, count: 6)
    var maxSpeed = 0.0, maxIdx = 0
    var avgMoving = 0.0
    var stops: [Stop] = []
    var peakAcc = 0.0, peakBrake = 0.0
    var hardAcc = 0, hardBrake = 0
    var hours: [(Int, Double)] = []
    var sprints: [(label: String, best: Double?, n: Int)] = []   // timed acceleration runs: 0→40, 0→60, 20→60, 40→80, 0→100
    var left = 0, right = 0
    var series: [Double] = []
    var viol: [Viol] = []

    /// Upper edges of the speed buckets, in km/h (labels are shown in the user's unit).
    static var edgesKmh: [Double] { let f = max(0.0001, Units.speed(1)); return [20, 40, 60, 80, 100].map { $0 / f } }
    static let bucketColors: [Color] = [Color(red: 1, green: 0.78, blue: 0.2), Color(red: 1, green: 0.6, blue: 0.2), Color(red: 1, green: 0.45, blue: 0.2),
                                        Color(red: 0.95, green: 0.3, blue: 0.3), Color(red: 0.85, green: 0.2, blue: 0.4), Color(red: 0.6, green: 0.2, blue: 0.5)]
    static func bucketNames() -> [String] {
        ["0–20", "20–40", "40–60", "60–80", "80–100", "100+"]
    }

    init(_ p: [TrackPoint], limits: [Int?]?, margin: Int) {
        guard p.count > 1 else { return }
        let edges = TripAn.edgesKmh
        func bucket(_ v: Double) -> Int { var b = 0; while b < 5 && v >= edges[b] { b += 1 }; return b }
        var stopStart: Double? = nil
        var firstMove: Double? = nil
        var accFlag = false, brkFlag = false
        var runs = [SprintTrack(0, 40), SprintTrack(0, 60), SprintTrack(20, 60), SprintTrack(40, 80), SprintTrack(0, 100)]   // the sprint classes looked for
        var hourKm: [Int: Double] = [:]
        var bearingPrev: Double? = nil, lastBP: TrackPoint? = nil
        var acc = 0.0
        var inViol = false, violPeak = 0.0
        let cal = Calendar.current

        for i in 1..<p.count {
            let a = p[i - 1], b = p[i]
            let dtRaw = b.t - a.t
            let dt = min(5, max(0, dtRaw)), v = b.speed
            if v > maxSpeed { maxSpeed = v; maxIdx = i }
            if v >= 1 { moveS += dt; if firstMove == nil { firstMove = b.t }; } else { idleS += dt }
            let km = v * dt / 3600
            distKm += km
            let bk = bucket(v)
            secB[bk] += dt; kmB[bk] += km
            let hr = cal.component(.hour, from: Date(timeIntervalSince1970: b.t))
            hourKm[hr, default: 0] += km

            // stops (only between the first and last movement)
            if v < 1 { if stopStart == nil { stopStart = a.t } }
            else if let s = stopStart {
                if firstMove != nil && b.t - s >= 8 && s > (firstMove ?? 0) { stops.append(Stop(start: s, dur: b.t - s)) }
                stopStart = nil
            }

            // g-force from speed change
            if dtRaw >= 0.5 && dtRaw <= 3 {
                let g = (v - a.speed) / 3.6 / dtRaw / 9.81
                if abs(g) < 1.2 {
                    if g > peakAcc { peakAcc = g }
                    if -g > peakBrake { peakBrake = -g }
                    if g > 0.25 { if !accFlag { hardAcc += 1; accFlag = true } } else if g < 0.12 { accFlag = false }
                    if g < -0.30 { if !brkFlag { hardBrake += 1; brkFlag = true } } else if g > -0.15 { brkFlag = false }
                }
            }

            // sprints: every class watches the speed and times its own run
            for k in runs.indices { runs[k].feed(prev: a.speed, v: v, t: b.t) }

            // turns from the change of heading
            if v > 5 {
                if let lp = lastBP {
                    let dLat = (b.lat - lp.lat) * 111_320, dLon = (b.lon - lp.lon) * 111_320 * cos(b.lat * .pi / 180)
                    if dLat * dLat + dLon * dLon > 64 {
                        let brg = atan2(dLon, dLat) * 180 / .pi
                        if let bp = bearingPrev {
                            var d = brg - bp
                            while d > 180 { d -= 360 }; while d < -180 { d += 360 }
                            if abs(d) >= 2 {
                                if (d > 0) != (acc > 0) && acc != 0 { acc = 0 }
                                acc += d
                                if abs(acc) >= 60 { if acc > 0 { right += 1 } else { left += 1 }; acc = 0 }
                            } else { acc *= 0.8 }
                        }
                        bearingPrev = brg; lastBP = b
                    }
                } else { lastBP = b }
            }

            // limit violations
            if let lim = limits, lim.count == p.count, v >= 3, let l = lim[i], l > 0 {
                let over = v - Double(l)
                if over > Double(margin) { inViol = true; violPeak = max(violPeak, over) }
                else if inViol { viol.append(Viol(peakOver: violPeak)); inViol = false; violPeak = 0 }
            } else if inViol { viol.append(Viol(peakOver: violPeak)); inViol = false; violPeak = 0 }
        }
        if inViol { viol.append(Viol(peakOver: violPeak)) }
        avgMoving = moveS > 0 ? distKm / (moveS / 3600) : 0
        sprints = runs.map { ("\(Int($0.from)) → \(Int($0.to))", $0.times.min(), $0.times.count) }   // label, best time, number of runs
        if let lo = hourKm.keys.min(), let hi = hourKm.keys.max() { hours = (lo...hi).map { ($0, hourKm[$0] ?? 0) } }
        // speed series, ~70 points
        let step = max(1, p.count / 70)
        series = stride(from: 0, to: p.count, by: step).map { p[$0].speed }
    }
}

struct TripAnalysisView: View {
    enum Part { case top, more }
    let part: Part
    let trip: Trip
    let points: [TrackPoint]
    let limits: [Int?]?
    @AppStorage("speedMargin") var margin = 3
    @AppStorage("tripHidden") var hiddenRaw = ""
    @State var byDistance = false
    @State var maxPlace = "…"
    @State var showShort = false
    @EnvironmentObject var store: Store

    /// Drives saved before the GPS-speed fix have max speed / moving time 0: fill them once from the route.
    func repairSpeeds(_ a: TripAn) {
        guard part == .top, let i = store.trips.firstIndex(where: { $0.id == trip.id }) else { return }
        if store.trips[i].maxSpeed < 1, a.maxSpeed > 1 { store.trips[i].maxSpeed = a.maxSpeed }
        if store.trips[i].movingS < 1, a.moveS > 1 { store.trips[i].movingS = a.moveS }
    }

    func on(_ k: String) -> Bool { !TripSections.hiddenSet(hiddenRaw).contains(k) }
    var an: TripAn { TripAn(points, limits: limits, margin: margin) }

    // MARK: pieces

    // MARK: cards

    // MARK: helpers

    struct SmallDot: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 4) { configuration.icon.font(.system(size: 6)); configuration.title.foregroundColor(Theme.dim) }
        }
    }

    func mins(_ s: Double) -> String {
        let m = Int((s / 60).rounded())
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m) min"
    }

    func dur(_ s: Double) -> String {
        let t = Int(s.rounded())
        if t < 60 { return "\(t)s" }
        return t % 60 == 0 ? "\(t / 60)m" : "\(t / 60)m \(t % 60)s"
    }

    /// Short plain-language summary of the drive.
    func headline(_ a: TripAn) -> (String, String) {
        let dur = trip.durationS, idleShare = dur > 0 ? max(trip.idleS, a.idleS) / dur : 0
        let hiShare = a.secB.reduce(0, +) > 0 ? (a.secB[3] + a.secB[4] + a.secB[5]) / a.secB.reduce(0, +) : 0
        let hard = a.hardAcc + a.hardBrake
        if dur < 300 || trip.distanceKm < 1.5 { return ("Quick hop", "A short drive of \(Int(dur / 60)) min over \(Units.distText(trip.distanceKm, 1)).") }
        if hard >= 4 || a.peakBrake > 0.45 { return ("Spirited drive", "Several hard accelerations or brakings. Smoother pedal work saves fuel and brake wear.") }
        if a.stops.count >= 4 || idleShare > 0.25 { return ("Stop-and-go traffic", "You stopped \(a.stops.count) times and idled for \(Int(max(trip.idleS, a.idleS) / 60)) min.") }
        if hiShare > 0.4 { return ("Highway cruise", "Most of the drive was at higher speed with few stops.") }
        if a.stops.isEmpty { return ("Steady drive", "You drove without stopping for the whole trip.") }
        return ("Everyday run", "You drove steady for a while and then rested for a short pause.")
    }
}

// MARK: - Speed limit violation report (sub page of the trip details; same content as the Android page)

struct ViolationReportView: View {
    let trip: Trip
    let points: [TrackPoint]
    let limits: [Int?]
    let margin: Int

    struct Item: Identifiable {
        let id: Int
        let from: Int, to: Int, peakIdx: Int
        let peak: Double, over: Double, secs: Double, km: Double
        let limit: Int
    }

    static func compute(_ p: [TrackPoint], _ limits: [Int?], _ margin: Int) -> [Item] {
        var out: [Item] = []
        guard p.count > 1, limits.count == p.count else { return out }
        var start = -1, peakIdx = -1, lim = 0
        var peakOver = 0.0
        func close(_ end: Int) {
            guard start >= 0 else { return }
            var secs = 0.0, km = 0.0
            if end >= start + 1 {
                for i in (start + 1)...end { let dt = min(5, max(0, p[i].t - p[i - 1].t)); secs += dt; km += p[i].speed * dt / 3600 }
            }
            out.append(Item(id: out.count, from: start, to: end, peakIdx: peakIdx, peak: p[peakIdx].speed, over: peakOver, secs: secs, km: km, limit: lim))
            start = -1; peakIdx = -1; peakOver = 0
        }
        for i in 1..<p.count {
            let v = p[i].speed
            if v >= 3, let l = limits[i], l > 0, v - Double(l) > Double(margin) {
                if start < 0 { start = i; lim = l }
                if v - Double(l) > peakOver { peakOver = v - Double(l); peakIdx = i; lim = l }
            } else { close(i - 1) }
        }
        close(p.count - 1)
        return out
    }

    func sev(_ o: Double) -> (String, Color) { o <= 10 ? ("Minor", Theme.warn) : (o <= 20 ? ("Moderate", .orange) : ("Severe", Theme.bad)) }
    func spd(_ v: Double) -> String { String(format: "%.0f %@", Units.speed(v), Units.speedLabel) }
    func mmss(_ s: Double) -> String { String(format: "%d min %02d s", Int(s) / 60, Int(s) % 60) }

    func reportText(_ list: [Item]) -> String {
        let fmt = DateFormatter(); fmt.dateFormat = "HH:mm:ss"
        var t = "Speed limit violation report\n\(trip.start.text("EEE dd MMM yyyy HH:mm")) · \(Units.distText(trip.distanceKm, 1))\n"
        let minor = list.filter { $0.over <= 10 }.count, mod = list.filter { $0.over > 10 && $0.over <= 20 }.count, sv = list.filter { $0.over > 20 }.count
        t += "\(list.count) violations (\(minor) minor, \(mod) moderate, \(sv) severe) · time over the limit \(mmss(list.reduce(0) { $0 + $1.secs })) · \(Units.distText(list.reduce(0) { $0 + $1.km }, 1))\n\n"
        // mileage line against the rated figure, when one is set and the trip has fuel data
        if let l = Rated.line(trip) { t += "Mileage: " + (trip.kmpl.map { String(format: "%.1f", $0) } ?? "-") + " km/L, " + l + (Rated.extraFuel(trip).map { String(format: ", %+.2f L vs rated", $0) } ?? "") + "\n" }
        for (n, v) in list.enumerated() {
            t += "#\(n + 1) \(fmt.string(from: Date(timeIntervalSince1970: points[v.from].t))) \(sev(v.over).0): \(spd(v.peak)) in \(spd(Double(v.limit))) zone (+\(String(format: "%.0f", Units.speed(v.over)))), \(String(format: "%.0f", v.secs)) s, \(Units.distText(v.km, 1))\n"
        }
        return t + "\n— Dr. Vittu OBDII Pro"
    }

    struct SmallDotStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 4) { configuration.icon.font(.system(size: 6)); configuration.title.foregroundColor(Theme.dim) }
        }
    }
}

struct ViolRow: View {
    let n: Int
    let v: ViolationReportView.Item
    let p: [TrackPoint]
    let sev: (String, Color)
    let spd: String, lim: String, over: String, dist: String
    let trip: Trip
    @State var place = "…"

}

/// Timed acceleration run between two speeds (km/h), found while walking through a drive's GPS points.
struct SprintTrack {
    let from: Double, to: Double                                   // start and finish speed
    var armed = false, t0 = 0.0, top = 0.0                         // a run is under way, when it began, the highest speed so far
    var times: [Double] = []                                       // seconds taken by every clean run
    init(_ from: Double, _ to: Double) { self.from = from; self.to = to }   // set the two speeds
    /// Feed the next point: previous speed, this speed and the time in seconds.
    mutating func feed(prev: Double, v: Double, t: Double) {
        if from <= 0 {                                             // run from standstill
            if v <= 2 { armed = true; t0 = t; top = v; return }    // still stopped: the clock starts at the last stopped point
        } else if !armed, prev < from, v >= from, v < to {         // rolling start: speed just crossed the start speed
            armed = true; t0 = t; top = v; return
        }
        guard armed else { return }                                // no run under way
        top = max(top, v)                                          // remember the best speed so far
        if v < top - 8 { armed = false }                           // lifted off or braked: not a clean run
        else if v >= to { let d = t - t0; if d > 0 && d <= 60 { times.append(d) }; armed = false }   // reached the target: keep the time
    }
}
