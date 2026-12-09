// StatsMoreUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in StatsMore.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in StatsMore.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import CoreLocation
import UniformTypeIdentifiers

// MARK: - SxHeaderCard: layout

extension SxHeaderCard {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxRankRow: layout

extension SxRankRow {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxDonut: layout

extension SxDonut {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxSpeedCards: layout

extension SxSpeedCards {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxRankedView: layout

extension SxRankedView {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxSprintView: layout

extension SxSprintView {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxTopDaysView: layout

extension SxTopDaysView {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxCitiesView: layout

extension SxCitiesView {

    // Layout part: body
    @ViewBuilder var body: some View {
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

}

// MARK: - SxCompareView: layout

extension SxCompareView {

    // Layout part: row
    func row(_ label: String, _ x: String, _ y: String) -> some View {
        HStack { Text(LocalizedStringKey(label)).font(.system(size: 13)).foregroundColor(Theme.dim).frame(width: 90, alignment: .leading); Spacer(); Text(x).font(.system(size: 14, weight: .semibold)).foregroundColor(.white); Spacer(); Text(y).font(.system(size: 14, weight: .semibold)).foregroundColor(Theme.orange) }
    }

    // Layout part: slot
    func slot(_ n: String, _ t: Trip?, _ color: Color, _ which: Int) -> some View {
        Button { picking = which } label: {
            HStack(spacing: 12) {
                Text(n).font(.system(size: 14, weight: .bold)).foregroundColor(color).frame(width: 32, height: 32).background(color.opacity(0.18)).clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) { Text(t.map { "Trip " + $0.start.text("dd MMM yy HH:mm") } ?? "Trip \(n)").foregroundColor(.white).font(.system(size: 15, weight: .semibold)); Text(t == nil ? "Tap to choose a trip" : SxFmt.dist(t!.distanceKm) + " · " + SxFmt.dur(t!.durationS)).font(.system(size: 11)).foregroundColor(Theme.dim) }
                Spacer(); Image(systemName: "chevron.right").foregroundColor(Theme.dim)
            }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    // Layout part: body
    @ViewBuilder var body: some View {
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

}

// MARK: - SxGpxImportsView: layout

extension SxGpxImportsView {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxVideosView: layout

extension SxVideosView {

    // Layout part: body
    @ViewBuilder var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "video.fill").font(.system(size: 40)).foregroundColor(Theme.dim)
            Text("No trip videos yet").font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
            Text("Trips you record with Drive Vision will appear here.").font(.system(size: 12)).foregroundColor(Theme.dim).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Trip Videos").navigationBarTitleDisplayMode(.inline)
    }

}

// MARK: - SxPeriodExtras: layout

extension SxPeriodExtras {

    // Layout part: body
    @ViewBuilder var body: some View {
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

    // Layout part: section
    func section<C: View>(_ t: String, _ sub: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(LocalizedStringKey(t)).font(.system(size: 16, weight: .bold)).foregroundColor(.white)
            CardBox { VStack(alignment: .leading, spacing: 8) { Text(LocalizedStringKey(sub)).font(.system(size: 11)).foregroundColor(Theme.dim); c() } }
        }
    }

}

// MARK: - SxActivity: layout

extension SxActivity {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxTimeInsightsView: layout

extension SxTimeInsightsView {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxDayCalendar: layout

extension SxDayCalendar {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxCardView: layout

extension SxCardView {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxCardEditor: layout

extension SxCardEditor {

    // Layout part: body
    @ViewBuilder var body: some View {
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

    // Layout part: label
    func label(_ t: String) -> some View { Text(t.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundColor(Theme.dim).padding(.top, 4) }

}
