// TripAnalysisUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in TripAnalysis.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in TripAnalysis.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import Charts
import MapKit
import CoreLocation

// MARK: - TripAnalysisView: layout

extension TripAnalysisView {

    // Layout part: body
    @ViewBuilder var body: some View {
        let a = an
        VStack(alignment: .leading, spacing: 8) {
            if part == .top { top(a) } else { more(a) }
        }
        .onAppear { repairSpeeds(a) }
    }

    // Layout part: top
    @ViewBuilder func top(_ a: TripAn) -> some View {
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

    // Layout part: more
    @ViewBuilder func more(_ a: TripAn) -> some View {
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

    // Layout part: timeAtSpeed
    func timeAtSpeed(_ a: TripAn) -> some View {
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

    // Layout part: speedOverTime
    func speedOverTime(_ a: TripAn) -> some View {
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

    // Layout part: gForce
    func gForce(_ a: TripAn) -> some View {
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

    // Layout part: stopsCard
    func stopsCard(_ a: TripAn) -> some View {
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

    // Layout part: hoursCard
    func hoursCard(_ a: TripAn) -> some View {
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

    // Layout part: sprintCard
    func sprintCard(_ a: TripAn) -> some View {
        card {
            HStack { Image(systemName: "bolt.fill").foregroundColor(Theme.acc); Text("Sprint Results").font(.system(size: 16, weight: .semibold)).foregroundColor(.white); Spacer() }
            ForEach(a.sprints.indices, id: \.self) { sprintRow(a.sprints[$0].label, a.sprints[$0].best, a.sprints[$0].n) }
            Text(Lf("%@ sprints", "\(a.sprints.reduce(0) { $0 + $1.n })")).font(.system(size: 12)).foregroundColor(Theme.dim)
        }
    }

    // Layout part: sprintRow
    func sprintRow(_ label: String, _ best: Double?, _ n: Int) -> some View {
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

    // Layout part: violCard
    func violCard(_ a: TripAn) -> some View {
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

    // Layout part: accBrakeCard
    func accBrakeCard(_ a: TripAn) -> some View {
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

    // Layout part: turnsCard
    func turnsCard(_ a: TripAn) -> some View {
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

    // Layout part: maxLocation
    func maxLocation(_ a: TripAn) -> some View {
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

    // Layout part: title
    func title(_ t: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(t.loc).font(.system(size: 17, weight: .bold)).foregroundColor(.white)
            Text(sub.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
        }.padding(.top, 14).padding(.leading, 2)
    }

    // Layout part: card
    func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) { c() }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // Layout part: cell
    func cell(_ cap: String, _ val: String, _ unit: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(cap.loc, systemImage: icon).font(.system(size: 9.5, weight: .semibold)).foregroundColor(Theme.acc).labelStyle(.titleAndIcon)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(val).font(.system(size: 22, weight: .bold)).foregroundColor(.white)
                Text(unit).font(.system(size: 10)).foregroundColor(Theme.dim)
            }
        }
    }

    // Layout part: mini
    func mini(_ cap: String, _ val: String, _ sub: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(cap.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
            Text(val).font(.system(size: 28, weight: .bold)).foregroundColor(c)
            Text(sub).font(.system(size: 11)).foregroundColor(Theme.dim)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12).background(Color.white.opacity(0.05)).clipShape(RoundedRectangle(cornerRadius: 14))
    }

}

// MARK: - ViolationReportView: layout

extension ViolationReportView {

    // Layout part: body
    @ViewBuilder var body: some View {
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

    // Layout part: stat
    func stat(_ l: String, _ v: String) -> some View {
        HStack { Text(l.loc).font(.system(size: 14)).foregroundColor(Theme.dim); Spacer(); Text(v).font(.system(size: 14, weight: .semibold)).foregroundColor(.white) }
    }

}

// MARK: - ViolRow: layout

extension ViolRow {

    // Layout part: body
    @ViewBuilder var body: some View {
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
