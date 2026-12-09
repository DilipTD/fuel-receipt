// ExtrasUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in Extras.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in Extras.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import CoreLocation

// MARK: - SignLibView: layout

extension SignLibView {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - TrafficCard: layout

extension TrafficCard {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxBox: layout

extension SxBox {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxBars: layout

extension SxBars {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxGroup: layout

extension SxGroup {

    // Layout part: body
    @ViewBuilder var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: title, icon: icon)
            VStack(spacing: 0) { content }
                .background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

}

// MARK: - SxLink: layout

extension SxLink {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - StatsHubView: layout

extension StatsHubView {

    // Layout part: body
    @ViewBuilder var body: some View {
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
                SxSpeedCards(trips: all)
                SxGroup("By time period", "calendar") {
                    SxLink("sun.max.fill", "Daily Stats", Theme.warn) { SxPeriodView(initial: .day) }
                    SxLink("calendar.badge.clock", "Weekly Stats", Theme.acc) { SxPeriodView(initial: .week) }
                    SxLink("calendar", "Monthly Stats", Theme.violet) { SxPeriodView(initial: .month) }
                    SxLink("calendar.circle.fill", "Yearly Stats", Theme.orange) { SxPeriodView(initial: .year) }
                    SxLink("calendar.badge.plus", "Custom Date Range", Theme.cyan) { SxPeriodView(initial: .custom) }
                }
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

// MARK: - SxPeriodView: layout

extension SxPeriodView {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxRecordsView: layout

extension SxRecordsView {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxAchievementsView: layout

extension SxAchievementsView {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxStreaksView: layout

extension SxStreaksView {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxMilestonesView: layout

extension SxMilestonesView {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - SxFact: layout

extension SxFact {

    // Layout part: body
    @ViewBuilder var body: some View {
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
