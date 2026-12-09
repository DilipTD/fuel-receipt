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
    @AppStorage("speedMargin") private var margin = 3
    @AppStorage("tripHidden") private var hiddenRaw = ""
    @State private var byDistance = false
    @State private var maxPlace = "…"
    @State private var showShort = false
    @EnvironmentObject var store: Store

    /// Drives saved before the GPS-speed fix have max speed / moving time 0: fill them once from the route.
    private func repairSpeeds(_ a: TripAn) {
        guard part == .top, let i = store.trips.firstIndex(where: { $0.id == trip.id }) else { return }
        if store.trips[i].maxSpeed < 1, a.maxSpeed > 1 { store.trips[i].maxSpeed = a.maxSpeed }
        if store.trips[i].movingS < 1, a.moveS > 1 { store.trips[i].movingS = a.moveS }
    }

    private func on(_ k: String) -> Bool { !TripSections.hiddenSet(hiddenRaw).contains(k) }
    private var an: TripAn { TripAn(points, limits: limits, margin: margin) }

    var body: some View {
        let a = an
        VStack(alignment: .leading, spacing: 8) {
            if part == .top { top(a) } else { more(a) }
        }
        .onAppear { repairSpeeds(a) }
    }

    // MARK: pieces

    @ViewBuilder private func top(_ a: TripAn) -> some View {
        let h = headline(a)
        if on("insights") { card {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundColor(Theme.acc)
                Text("Trip insights").font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                Text("AUTO").font(.system(size: 9, weight: .bold)).padding(.horizontal, 6).padding(.vertical, 2).background(Theme.acc.opacity(0.25)).foregroundColor(Theme.acc).clipShape(Capsule())
                Spacer()
            }
            Text(h.0.loc).font(.system(size: 22, weight: .bold)).foregroundColor(.white).padding(.top, 4)
            Text(h.1.loc).font(.system(size: 14)).foregroundColor(Theme.dim)
        } }
        let elapsed = trip.durationS
        let idle = max(trip.idleS, a.idleS)
        let moving = max(0, elapsed - idle)
        if on("grid") { card {
            let cols = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
            LazyVGrid(columns: cols, alignment: .leading, spacing: 14) {
                cell("DISTANCE", String(format: "%.1f", Units.dist(trip.distanceKm)), Units.distLabel, "road.lanes")
                cell("AVG SPEED", String(format: "%.0f", Units.speed(trip.avgSpeed)), Units.speedLabel, "speedometer")
                cell("MAX SPEED", String(format: "%.0f", Units.speed(trip.maxSpeed)), Units.speedLabel, "gauge.with.needle")
                cell("DURATION", mins(elapsed), "", "clock")
                cell("IDLE", mins(idle), "", "pause.circle")
                cell("MOVING", mins(moving), "", "play.circle")
                cell("STOPS", "\(a.stops.count)", "", "octagon")
                cell("AVG MOVING", String(format: "%.0f", Units.speed(a.avgMoving > 0 ? a.avgMoving : trip.avgSpeed)), Units.speedLabel, "arrow.right.circle")
                cell("FUEL", String(format: "%.2f", trip.fuelL), "L", "fuelpump")
            }
        } }
    }

    @ViewBuilder private func more(_ a: TripAn) -> some View {
        if on("speed") { title("Time at Speed", "How long and how far you drove in each speed range"); timeAtSpeed(a) }
        if a.series.count > 2 {
            if on("speedtime") { title("Speed Over Time", "Speed through the drive"); speedOverTime(a) }
            if on("gforce") { title("G-Force", "Forward push when speeding up and braking, from the speed change"); gForce(a) }
        }
        if on("stops"), !a.stops.isEmpty {
            title("Stops", "Where the car stood still during the drive")
            stopsCard(a)
        }
        if on("hours"), a.hours.count > 0 && a.distKm > 0.05 {
            title("Distance by Hour", "How the distance was spread over the clock")
            hoursCard(a)
        }
        if on("sprint") { title("Sprint Results", "Best acceleration runs found in the drive"); sprintCard(a) }
        if on("viol") { title("Speed Limit Violations", "Counted against the road limit when it is known"); violCard(a) }
        if on("accbrake") { title("Acceleration & Braking", "Hard moments counted from the speed change"); accBrakeCard(a) }
        if on("turns") { title("Turns", "Left and right turns from the change of direction"); turnsCard(a) }
        if on("maxloc"), a.maxSpeed > 1, points.indices.contains(a.maxIdx) {
            title("Max Speed Location", "Where the top speed was reached")
            maxLocation(a)
        }
    }

    // MARK: cards

    private func timeAtSpeed(_ a: TripAn) -> some View {
        let vals = byDistance ? a.kmB : a.secB
        let total = vals.reduce(0, +)
        let names = TripAn.bucketNames()
        return card {
            HStack {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Time at Speed").font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                    Text(Units.speedLabel).font(.system(size: 12)).foregroundColor(Theme.dim)
                }
                Spacer()
                Picker("", selection: $byDistance) { Text("Time").tag(false); Text("Distance").tag(true) }.pickerStyle(.segmented).frame(width: 170)
            }
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.08), lineWidth: 22)
                    ForEach(0..<6, id: \.self) { i in
                        let from: Double = total > 0 ? vals.prefix(i).reduce(0, +) / total : 0
                        let to: Double = total > 0 ? from + vals[i] / total : 0
                        Circle().trim(from: from, to: max(from, to - 0.004)).stroke(TripAn.bucketColors[i], lineWidth: 22).rotationEffect(.degrees(-90))
                    }
                    VStack(spacing: 0) {
                        Text(byDistance ? String(format: "%.1f", Units.dist(total)) : mins(total)).font(.system(size: 22, weight: .bold)).foregroundColor(.white)
                        Text(byDistance ? Units.distLabel : "Total").font(.system(size: 11)).foregroundColor(Theme.dim)
                    }
                }.frame(width: 140, height: 140).padding(8)
                VStack(spacing: 7) {
                    ForEach(0..<6, id: \.self) { i in
                        HStack(spacing: 6) {
                            Circle().fill(TripAn.bucketColors[i]).frame(width: 8, height: 8)
                            Text(names[i]).font(.system(size: 12)).foregroundColor(.white)
                            Spacer(minLength: 2)
                            Text(byDistance ? String(format: "%.1f", Units.dist(vals[i])) : mins(vals[i])).font(.system(size: 11)).foregroundColor(Theme.dim)
                            Text(String(format: "%.0f%%", total > 0 ? vals[i] * 100 / total : 0)).font(.system(size: 11)).foregroundColor(Theme.dim).frame(width: 34, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    private func speedOverTime(_ a: TripAn) -> some View {
        let pts = Array(a.series.enumerated())
        return card {
            HStack { Image(systemName: "chart.xyaxis.line").foregroundColor(Theme.acc); Text("Speed Over Time").font(.system(size: 16, weight: .semibold)).foregroundColor(.white); Spacer() }
            Chart {
                ForEach(pts, id: \.offset) { i, v in
                    AreaMark(x: .value("t", i), y: .value("v", Units.speed(v))).foregroundStyle(LinearGradient(colors: [Theme.acc.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("t", i), y: .value("v", Units.speed(v))).foregroundStyle(Theme.acc).interpolationMethod(.catmullRom)
                }
            }.chartXAxis(.hidden).frame(height: 120)
            HStack {
                Label(String(format: "Peak %.0f %@", Units.speed(a.maxSpeed), Units.speedLabel), systemImage: "arrow.up.right").font(.system(size: 12)).foregroundColor(Theme.dim)
                Spacer()
                Text(String(format: "Avg moving %.0f %@", Units.speed(a.avgMoving), Units.speedLabel)).font(.system(size: 12)).foregroundColor(Theme.dim)
            }
        }
    }

    private func gForce(_ a: TripAn) -> some View {
        card {
            HStack { Image(systemName: "waveform.path.ecg").foregroundColor(Theme.acc); Text("G-Force").font(.system(size: 16, weight: .semibold)).foregroundColor(.white); Spacer() }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label(String(format: "%.2f G", a.peakAcc), systemImage: "arrow.up.right").font(.system(size: 20, weight: .bold)).foregroundColor(Theme.good)
                    Text("Peak acceleration").font(.system(size: 12)).foregroundColor(Theme.dim)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Label(String(format: "%.2f G", a.peakBrake), systemImage: "arrow.down.right").font(.system(size: 20, weight: .bold)).foregroundColor(Theme.bad)
                    Text("Peak braking").font(.system(size: 12)).foregroundColor(Theme.dim)
                }
            }
        }
    }

    private func stopsCard(_ a: TripAn) -> some View {
        let total = a.stops.reduce(0) { $0 + $1.dur }
        return card {
            HStack { Image(systemName: "octagon.fill").foregroundColor(Theme.dim); Text("Stops").font(.system(size: 16, weight: .semibold)).foregroundColor(.white); Spacer() }
            ForEach(Array(a.stops.prefix(8).enumerated()), id: \.offset) { i, s in
                HStack(spacing: 10) {
                    Text("\(i + 1)").font(.system(size: 11, weight: .bold)).frame(width: 22, height: 22).background(Color.white.opacity(0.12)).clipShape(Circle()).foregroundColor(.white)
                    Text(Date(timeIntervalSince1970: s.start).text("HH:mm:ss")).font(.system(size: 15)).foregroundColor(.white)
                    Spacer()
                    Text(dur(s.dur)).font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                }.padding(.vertical, 4)
            }
            Text(Lf("%@ stops · %@ in total", "\(a.stops.count)", dur(total))).font(.system(size: 12)).foregroundColor(Theme.dim).padding(.top, 2)
        }
    }

    private func hoursCard(_ a: TripAn) -> some View {
        let peak = a.hours.max { $0.1 < $1.1 }
        return card {
            HStack {
                Text("Distance by Hour").font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                Spacer()
                if let p = peak { VStack(alignment: .trailing, spacing: 0) { Text("PEAK").font(.system(size: 9, weight: .bold)).foregroundColor(Theme.dim); Text(String(format: "%.1f", Units.dist(p.1))).font(.system(size: 14, weight: .bold)).foregroundColor(Theme.acc) } }
            }
            Chart {
                ForEach(a.hours, id: \.0) { h, km in
                    BarMark(x: .value("h", String(format: "%02d", h)), y: .value("d", Units.dist(km))).foregroundStyle(h == peak?.0 ? Theme.acc : Theme.acc.opacity(0.55)).cornerRadius(4)
                }
            }.frame(height: 130)
        }
    }

    private func sprintCard(_ a: TripAn) -> some View {
        card {
            HStack { Image(systemName: "bolt.fill").foregroundColor(Theme.acc); Text("Sprint Results").font(.system(size: 16, weight: .semibold)).foregroundColor(.white); Spacer() }
            ForEach(a.sprints.indices, id: \.self) { sprintRow(a.sprints[$0].label, a.sprints[$0].best, a.sprints[$0].n) }
            Text(Lf("%@ sprints", "\(a.sprints.reduce(0) { $0 + $1.n })")).font(.system(size: 12)).foregroundColor(Theme.dim)
        }
    }

    private func sprintRow(_ label: String, _ best: Double?, _ n: Int) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(label) km/h").font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                Text(Lf("%@ sprints", "\(n)")).font(.system(size: 11)).foregroundColor(Theme.dim)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Text(best.map { String(format: "%.2f s", $0) } ?? "–").font(.system(size: 20, weight: .bold)).foregroundColor(best == nil ? Theme.dim : Theme.good)
                Text("Best").font(.system(size: 11)).foregroundColor(Theme.dim)
            }
        }.padding(.vertical, 4)
    }

    private func violCard(_ a: TripAn) -> some View {
        let minor = a.viol.filter { $0.peakOver <= 10 }.count
        let moderate = a.viol.filter { $0.peakOver > 10 && $0.peakOver <= 20 }.count
        let severe = a.viol.filter { $0.peakOver > 20 }.count
        let peak = a.viol.map { $0.peakOver }.max() ?? 0
        let hasData = !((limits ?? []).allSatisfy { ($0 ?? 0) <= 0 })
        let body = card {
            HStack { Image(systemName: "exclamationmark.triangle.fill").foregroundColor(Theme.bad); Text("Speed Limit Violations").font(.system(size: 16, weight: .semibold)).foregroundColor(.white); Spacer()
                if hasData { Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.dim) } }
            if limits == nil {
                Text("Checking the road speed limits…").font(.system(size: 13)).foregroundColor(Theme.dim)
            } else if (limits ?? []).allSatisfy({ ($0 ?? 0) <= 0 }) {
                Text("No road speed-limit data was found for this drive. Turn on the Road assistant before driving to see violations.").font(.system(size: 13)).foregroundColor(Theme.dim)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 0) { Text("\(a.viol.count)").font(.system(size: 32, weight: .bold)).foregroundColor(a.viol.isEmpty ? Theme.good : Theme.bad); Text("violations").font(.system(size: 11)).foregroundColor(Theme.dim) }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 0) { Text(String(format: "+%.0f %@", Units.speed(peak), Units.speedLabel)).font(.system(size: 22, weight: .bold)).foregroundColor(.white); Text("peak over limit").font(.system(size: 11)).foregroundColor(Theme.dim) }
                }
                HStack(spacing: 14) {
                    Label("\(minor) minor", systemImage: "circle.fill").foregroundColor(Theme.warn)
                    Label("\(moderate) moderate", systemImage: "circle.fill").foregroundColor(.orange)
                    Label("\(severe) severe", systemImage: "circle.fill").foregroundColor(Theme.bad)
                }.font(.system(size: 11)).labelStyle(SmallDot())
            }
        }
        return Group {
            if hasData, let lim = limits {
                NavigationLink { ViolationReportView(trip: trip, points: points, limits: lim, margin: margin) } label: { body }.buttonStyle(.plain)
            } else { body }
        }
    }

    private func accBrakeCard(_ a: TripAn) -> some View {
        let acc = trip.hasCounters ? (trip.rapidAcc ?? 0) : a.hardAcc
        let brk = trip.hasCounters ? ((trip.hardBrake ?? 0) + (trip.suddenBrake ?? 0)) : a.hardBrake
        return card {
            HStack { Image(systemName: "arrow.up.arrow.down").foregroundColor(Theme.acc); Text("Acceleration & Braking").font(.system(size: 16, weight: .semibold)).foregroundColor(.white); Spacer() }
            HStack(spacing: 10) {
                mini("Acceleration", "\(acc)", String(format: "peak %.2f G", a.peakAcc), Theme.good)
                mini("Braking", "\(brk)", String(format: "peak %.2f G", a.peakBrake), Theme.bad)
            }
            Text(Lf("Hard events per 10 %@: %@", Units.distLabel, String(format: "%.1f", Double(acc + brk) / max(Units.dist(trip.distanceKm) / 10, 0.1)))).font(.system(size: 12)).foregroundColor(Theme.dim)
        }
    }

    private func turnsCard(_ a: TripAn) -> some View {
        let tot = a.left + a.right
        let bal: String = tot == 0 ? "No clear turns found" : abs(a.left - a.right) <= max(1, tot / 10) ? "Nicely balanced" : a.left > a.right ? "Mostly left turns" : "Mostly right turns"
        let frac: Double = tot == 0 ? 0.5 : Double(a.left) / Double(tot)
        return card {
            HStack { Image(systemName: "arrow.triangle.turn.up.right.diamond.fill").foregroundColor(Theme.acc); Text("Turns").font(.system(size: 16, weight: .semibold)).foregroundColor(.white); Spacer() }
            HStack {
                VStack(alignment: .leading, spacing: 0) { Text("\(a.left)").font(.system(size: 32, weight: .bold)).foregroundColor(Theme.acc); Text("Left").font(.system(size: 11)).foregroundColor(Theme.dim) }
                Spacer()
                VStack(alignment: .trailing, spacing: 0) { Text("\(a.right)").font(.system(size: 32, weight: .bold)).foregroundColor(.orange); Text("Right").font(.system(size: 11)).foregroundColor(Theme.dim) }
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.orange.opacity(0.8)).frame(height: 8)
                    Capsule().fill(Theme.acc).frame(width: max(8, g.size.width * frac), height: 8)
                }
            }.frame(height: 8)
            Text(bal.loc).font(.system(size: 14, weight: .semibold)).foregroundColor(.white).frame(maxWidth: .infinity)
        }
    }

    private func maxLocation(_ a: TripAn) -> some View {
        let p = points[a.maxIdx]
        let c = CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)
        return VStack(spacing: 0) {
            Map(initialPosition: .region(MKCoordinateRegion(center: c, span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012))), interactionModes: []) {
                Marker("", systemImage: "bolt.fill", coordinate: c).tint(.orange)
            }.frame(height: 150).allowsHitTesting(false)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MAX SPEED").font(.system(size: 10, weight: .bold)).foregroundColor(Theme.dim)
                    Text(String(format: "%.0f %@", Units.speed(a.maxSpeed), Units.speedLabel)).font(.system(size: 28, weight: .bold)).foregroundColor(.white)
                    Text(maxPlace.loc).font(.system(size: 12)).foregroundColor(Theme.dim).lineLimit(2)
                }
                Spacer()
                Text(Date(timeIntervalSince1970: p.t).text("HH:mm:ss")).font(.system(size: 12)).foregroundColor(Theme.dim)
                Image(systemName: "chevron.right").font(.system(size: 16, weight: .semibold)).foregroundColor(Theme.dim).padding(.leading, 6)
            }.padding(14)
        }.background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { showShort = true }
        .navigationDestination(isPresented: $showShort) {
            let mi = a.maxIdx
            let from = max(0, mi - 15), to = min(points.count - 1, mi + 15)
            TripReplayView(trip: trip, points: Array(points[from...to]), startFrac: Double(mi - from) / Double(max(1, to - from)))
        }
        .onAppear { Places.name(p.lat, p.lon) { maxPlace = $0 } }
    }

    // MARK: helpers

    private struct SmallDot: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 4) { configuration.icon.font(.system(size: 6)); configuration.title.foregroundColor(Theme.dim) }
        }
    }

    private func title(_ t: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(t.loc).font(.system(size: 17, weight: .bold)).foregroundColor(.white)
            Text(sub.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
        }.padding(.top, 14).padding(.leading, 2)
    }

    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) { c() }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func cell(_ cap: String, _ val: String, _ unit: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(cap.loc, systemImage: icon).font(.system(size: 9.5, weight: .semibold)).foregroundColor(Theme.acc).labelStyle(.titleAndIcon)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(val).font(.system(size: 22, weight: .bold)).foregroundColor(.white)
                Text(unit).font(.system(size: 10)).foregroundColor(Theme.dim)
            }
        }
    }

    private func mini(_ cap: String, _ val: String, _ sub: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(cap.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
            Text(val).font(.system(size: 28, weight: .bold)).foregroundColor(c)
            Text(sub).font(.system(size: 11)).foregroundColor(Theme.dim)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12).background(Color.white.opacity(0.05)).clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func mins(_ s: Double) -> String {
        let m = Int((s / 60).rounded())
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m) min"
    }

    private func dur(_ s: Double) -> String {
        let t = Int(s.rounded())
        if t < 60 { return "\(t)s" }
        return t % 60 == 0 ? "\(t / 60)m" : "\(t / 60)m \(t % 60)s"
    }

    /// Short plain-language summary of the drive.
    private func headline(_ a: TripAn) -> (String, String) {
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

    private func sev(_ o: Double) -> (String, Color) { o <= 10 ? ("Minor", Theme.warn) : (o <= 20 ? ("Moderate", .orange) : ("Severe", Theme.bad)) }
    private func spd(_ v: Double) -> String { String(format: "%.0f %@", Units.speed(v), Units.speedLabel) }
    private func mmss(_ s: Double) -> String { String(format: "%d min %02d s", Int(s) / 60, Int(s) % 60) }

    private func reportText(_ list: [Item]) -> String {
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

    var body: some View {
        let list = Self.compute(points, limits, margin)
        let minor = list.filter { $0.over <= 10 }.count, mod = list.filter { $0.over > 10 && $0.over <= 20 }.count, sv = list.filter { $0.over > 20 }.count
        let totalS = list.reduce(0.0) { $0 + $1.secs }, totalKm = list.reduce(0.0) { $0 + $1.km }
        let peak = list.map { $0.over }.max() ?? 0
        ScrollView {
            VStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(trip.start.text("EEE dd MMM yyyy HH:mm")) · \(Units.distText(trip.distanceKm, 1))").font(.system(size: 12)).foregroundColor(Theme.dim)
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 0) { Text("\(list.count)").font(.system(size: 34, weight: .bold)).foregroundColor(list.isEmpty ? Theme.good : Theme.bad); Text("violations").font(.system(size: 11)).foregroundColor(Theme.dim) }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 0) { Text(String(format: "+%.0f %@", Units.speed(peak), Units.speedLabel)).font(.system(size: 24, weight: .bold)).foregroundColor(.white); Text("peak over limit").font(.system(size: 11)).foregroundColor(Theme.dim) }
                    }
                    HStack(spacing: 14) {
                        Label("\(minor) minor", systemImage: "circle.fill").foregroundColor(Theme.warn)
                        Label("\(mod) moderate", systemImage: "circle.fill").foregroundColor(.orange)
                        Label("\(sv) severe", systemImage: "circle.fill").foregroundColor(Theme.bad)
                    }.font(.system(size: 11)).labelStyle(SmallDotStyle())
                    stat("Time over the limit", mmss(totalS))
                    stat("Distance over the limit", Units.distText(totalKm, 1))
                    stat("Share of the drive", trip.durationS > 0 ? String(format: "%.1f %%", totalS * 100 / trip.durationS) : "--")
                    stat("Margin allowed", "\(margin) \(Units.speedLabel)")
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                if list.isEmpty {
                    Label("No violations – you stayed within the road limit on this drive.", systemImage: "checkmark.seal.fill").foregroundColor(Theme.good).font(.system(size: 14)).padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                ForEach(list) { v in
                    ViolRow(n: v.id + 1, v: v, p: points, sev: sev(v.over), spd: spd(v.peak), lim: spd(Double(v.limit)), over: String(format: "+%.0f %@", Units.speed(v.over), Units.speedLabel), dist: Units.distText(v.km, 1), trip: trip)
                }
                ShareLink(item: reportText(list)) {
                    Label("Share report", systemImage: "square.and.arrow.up").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 13).background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Speed limit violations").navigationBarTitleDisplayMode(.inline)
    }

    private func stat(_ l: String, _ v: String) -> some View {
        HStack { Text(l.loc).font(.system(size: 14)).foregroundColor(Theme.dim); Spacer(); Text(v).font(.system(size: 14, weight: .semibold)).foregroundColor(.white) }
    }

    private struct SmallDotStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 4) { configuration.icon.font(.system(size: 6)); configuration.title.foregroundColor(Theme.dim) }
        }
    }
}

private struct ViolRow: View {
    let n: Int
    let v: ViolationReportView.Item
    let p: [TrackPoint]
    let sev: (String, Color)
    let spd: String, lim: String, over: String, dist: String
    let trip: Trip
    @State private var place = "…"

    var body: some View {
        let time = Date(timeIntervalSince1970: p[v.from].t).text("HH:mm:ss")
        let mi = v.peakIdx
        let from = max(0, v.from - 10), to = min(p.count - 1, v.to + 10)
        NavigationLink { TripReplayView(trip: trip, points: Array(p[from...to]), startFrac: Double(mi - from) / Double(max(1, to - from))) } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack { Text("#\(n)  \(sev.0)  \(over)").font(.system(size: 15, weight: .bold)).foregroundColor(sev.1); Spacer(); Text(time).font(.system(size: 12)).foregroundColor(Theme.dim) }
                Text("\(spd) in a \(lim) zone · \(String(format: "%.0f", v.secs)) s · \(dist)").font(.system(size: 12.5)).foregroundColor(.white)
                Text(place.loc).font(.system(size: 12)).foregroundColor(Theme.dim).lineLimit(2)
                HStack(spacing: 4) { Text("Short replay of this spot"); Image(systemName: "chevron.right") }.font(.system(size: 12.5, weight: .semibold)).foregroundColor(Theme.acc).padding(.top, 2)
            }.padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }.buttonStyle(.plain)
        .onAppear { Places.name(p[v.peakIdx].lat, p[v.peakIdx].lon) { place = $0 } }
    }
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
