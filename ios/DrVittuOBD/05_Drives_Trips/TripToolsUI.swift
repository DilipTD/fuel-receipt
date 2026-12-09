// TripToolsUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in TripTools.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in TripTools.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import PhotosUI
import Charts
import MapKit
import HealthKit

// MARK: - TripMenuButton: layout

extension TripMenuButton {

    // Layout part: body
    @ViewBuilder var body: some View {
        Menu {
            Button { text = trip.name ?? ""; renaming = true } label: { Label("Rename Trip", systemImage: "pencil") }
            Button { store.edit(trip.id) { $0.fav = !($0.fav ?? false) } } label: { Label(trip.fav == true ? "Remove from Favorites" : "Add to Favorites", systemImage: trip.fav == true ? "star.fill" : "star") }
            Divider()
            Menu {
                Button { openMaps(points.first, "Departure") } label: { Label("Departure in Maps", systemImage: "mappin") }
                Button { openMaps(points.last, "Arrival") } label: { Label("Arrival in Maps", systemImage: "flag") }
            } label: { Label("Location", systemImage: "mappin.and.ellipse") }
            Button { vehicleSheet = true } label: { Label("Change Vehicle", systemImage: "car.fill") }
            Button { text = trip.note ?? ""; noting = true } label: { Label("Add Note", systemImage: "note.text") }
            Button { text = (trip.tags ?? []).joined(separator: ", "); tagging = true } label: { Label("Tags", systemImage: "tag.fill") }
            Menu {
                Button { showCamera = true } label: { Label("Take a photo", systemImage: "camera") }
                Button { showPhoto = true } label: { Label("Choose from library", systemImage: "photo") }
                if trip.photo != nil { Button(role: .destructive) { TripPhoto.remove(trip, store) } label: { Label("Remove photo", systemImage: "trash") } }
            } label: { Label("Add Photo", systemImage: "photo.badge.plus") }
            Button { onReplay() } label: { Label("Show on Live Map", systemImage: "map") }
            Button { cutKind = .segment } label: { Label("Create Segment", systemImage: "scissors") }
            Button { cutKind = .trim } label: { Label("Trim Trip", systemImage: "arrow.left.and.right.square") }
            Button { cutKind = .split } label: { Label("Split Trip", systemImage: "arrow.triangle.branch") }
            Divider()
            Button { store.edit(trip.id) { $0.excluded = !($0.excluded ?? false) } } label: { Label(trip.excluded == true ? "Include in Stats" : "Exclude from Stats", systemImage: "chart.bar.fill") }
            Button { configuring = true } label: { Label("Configure Sections", systemImage: "rectangle.3.group") }
            Divider()
            Menu {
                Button(role: .destructive) { delRoute = true } label: { Label("Delete Route Data", systemImage: "point.topleft.down.curvedto.point.bottomright.up") }
                Button(role: .destructive) { delTrip = true } label: { Label("Delete Trip", systemImage: "trash") }
            } label: { Label("Delete", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 18, weight: .semibold)).foregroundColor(.white)
        }
        .alert("Rename Trip", isPresented: $renaming) {
            TextField("Trip name", text: $text)
            Button("Save") { let n = text.trimmingCharacters(in: .whitespaces); store.edit(trip.id) { $0.name = n.isEmpty ? nil : n } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Add Note", isPresented: $noting) {
            TextField("Note", text: $text)
            Button("Save") { let n = text.trimmingCharacters(in: .whitespacesAndNewlines); store.edit(trip.id) { $0.note = n.isEmpty ? nil : n } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Tags", isPresented: $tagging) {
            TextField("work, family, holiday", text: $text)
            Button("Save") {
                let l = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                store.edit(trip.id) { $0.tags = l.isEmpty ? nil : l }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Separate tags with commas.") }
        .fullScreenCover(isPresented: $showCamera) { CameraPicker { img in if let d = img.jpegData(compressionQuality: 0.85) { TripPhoto.save(d, trip, store) } }.ignoresSafeArea() }
        .photosPicker(isPresented: $showPhoto, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { if let d = try? await item.loadTransferable(type: Data.self) { TripPhoto.save(d, trip, store) }; photoItem = nil }
        }
        .sheet(isPresented: $vehicleSheet) { NavigationStack { ChangeVehicleView(trip: trip) { dismiss() } } }
        .sheet(item: $cutKind) { k in NavigationStack { TripCutView(kind: k, trip: trip, points: points) { if k != .segment { dismiss() } } } }
        .sheet(isPresented: $configuring) { NavigationStack { ConfigureSectionsView() } }
        .confirmationDialog("Delete route data?", isPresented: $delRoute, titleVisibility: .visible) {
            Button("Delete Route Data", role: .destructive) {
                try? FileManager.default.removeItem(at: Store.dir.appendingPathComponent("track_" + trip.id.uuidString + ".json")); dismiss()
            }
        } message: { Text("The map, speed charts and analysis of this drive are removed. The drive itself stays in the list.") }
        .confirmationDialog("Delete this drive?", isPresented: $delTrip, titleVisibility: .visible) {
            Button("Delete Trip", role: .destructive) { store.delete(trip: trip); dismiss() }
        }
    }

}

// MARK: - ChangeVehicleView: layout

extension ChangeVehicleView {

    // Layout part: body
    @ViewBuilder var body: some View {
        let cars = Garage.list().filter { $0.id != Garage.activeId }
        List {
            if cars.isEmpty { Text("Add another vehicle in the Garage first.").foregroundColor(.secondary) }
            ForEach(cars) { c in
                Button { move(to: c.id) } label: { Label(c.name, systemImage: "car.fill") }
            }
        }
        .navigationTitle("Change Vehicle").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }

}

// MARK: - TripCutView: layout

extension TripCutView {

    // Layout part: body
    @ViewBuilder var body: some View {
        let lo = kind == .split ? at : a, hi = kind == .split ? at : b
        let part = TripCut.slice(points, lo, hi)
        let s = TripCut.stats(part)
        Form {
            if kind == .segment { Section("Name") { TextField("Segment name", text: $name) } }
            Section(kind == .split ? "Split at" : "Keep from / to") {
                if kind == .split {
                    slider("Split point", $at)
                } else {
                    slider("From", $a); slider("To", $b)
                }
            }
            if kind != .split {
                Section("Selected part") {
                    row("Distance", Units.distText(s.km, 2)); row("Time", "\(Int(s.durS / 60)) min \(Int(s.durS) % 60) s")
                    row("Max speed", String(format: "%.0f %@", Units.speed(s.maxSpeed), Units.speedLabel))
                }
            } else {
                let p1 = TripCut.stats(TripCut.slice(points, 0, at)), p2 = TripCut.stats(TripCut.slice(points, at, 1))
                Section("Two drives") {
                    row("First", Units.distText(p1.km, 2) + " · \(Int(p1.durS / 60)) min"); row("Second", Units.distText(p2.km, 2) + " · \(Int(p2.durS / 60)) min")
                }
            }
            if kind == .trim { Text("Everything outside the selected part is deleted from this drive. This cannot be undone.").font(.footnote).foregroundColor(.secondary) }
            if kind == .split { Text("The drive becomes two drives. Fuel and counters are shared out by distance.").font(.footnote).foregroundColor(.secondary) }
        }
        .navigationTitle(kind == .segment ? "Create Segment" : kind == .trim ? "Trim Trip" : "Split Trip").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button(kind == .segment ? "Save" : kind == .trim ? "Trim" : "Split") { apply(); dismiss(); done() }.disabled(points.count < 4 || (kind != .split && b - a < 0.05)) }
        }
    }

    // Layout part: slider
    func slider(_ l: String, _ v: Binding<Double>) -> some View {
        VStack(alignment: .leading) {
            HStack { Text(l); Spacer(); if let f = points.first, let la = points.last { Text(Date(timeIntervalSince1970: f.t + (la.t - f.t) * v.wrappedValue).text("HH:mm:ss")).foregroundColor(.secondary) } }
            Slider(value: v, in: 0...1)
        }
    }

    // Layout part: row
    func row(_ k: String, _ v: String) -> some View { HStack { Text(k); Spacer(); Text(v).foregroundColor(.secondary) } }

}

// MARK: - ConfigureSectionsView: layout

extension ConfigureSectionsView {

    // Layout part: body
    @ViewBuilder var body: some View {
        let h = TripSections.hiddenSet(hidden)
        List {
            Section { ForEach(TripSections.all, id: \.0) { k, n in
                Toggle(LocalizedStringKey(n), isOn: Binding(get: { !h.contains(k) }, set: { on in
                    var s = h; if on { s.remove(k) } else { s.insert(k) }; hidden = s.sorted().joined(separator: ",")
                }))
            } } footer: { Text("Choose which cards appear on every trip's details page.") }
            Button("Show all") { hidden = "" }
        }
        .navigationTitle("Configure Sections").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }

}

// MARK: - TripRouteCards: layout

extension TripRouteCards {

    // Layout part: body
    @ViewBuilder var body: some View {
        VStack(spacing: 8) {
            NavigationLink { TripReplayView(trip: trip, points: points) } label: {
                row("play.fill", Theme.acc, "Replay Route", "Animate your journey with live speed")
            }.buttonStyle(.plain)
            Button { showMap = true } label: { row("map.fill", Theme.good, "View Route Map", "Route with key speed locations") }.buttonStyle(.plain)
        }
        .sheet(isPresented: $showMap) {
            NavigationStack {
                RouteMap(points: points, interactive: true, limits: limits, events: [])
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle("Route Map").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showMap = false } } }
            }
        }
    }

    // Layout part: row
    func row(_ icon: String, _ c: Color, _ t: String, _ s: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundColor(.white).frame(width: 36, height: 36).background(c).clipShape(Circle())
            VStack(alignment: .leading, spacing: 1) { Text(t.loc).font(.system(size: 15, weight: .semibold)).foregroundColor(.white); Text(s.loc).font(.system(size: 12)).foregroundColor(Theme.dim) }
            Spacer()
            Image(systemName: "chevron.right").foregroundColor(Theme.dim).font(.system(size: 12))
        }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

}

// MARK: - TripHealthCards: layout

extension TripHealthCards {

    // Layout part: body
    @ViewBuilder var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !health.hr.isEmpty {
                NavigationLink { HealthDetailView(kind: .heart, trip: trip, points: points, samples: health.hr, source: health.source) } label: { summary(.heart) }.buttonStyle(.plain)
            }
            if !health.noise.isEmpty {
                NavigationLink { HealthDetailView(kind: .noise, trip: trip, points: points, samples: health.noise, source: health.source) } label: { summary(.noise) }.buttonStyle(.plain)
            }
            ElevationCard(points: points)
            if health.loaded && health.hr.isEmpty && health.noise.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack { Image(systemName: "heart.fill").foregroundColor(Theme.bad); Text("Heart Rate & Noise").font(.system(size: 15, weight: .semibold)).foregroundColor(.white) }
                    Text("No Apple Health readings were found for this drive. Wear your Apple Watch while driving and allow access to Heart Rate and Environmental Sound Levels.").font(.system(size: 12.5)).foregroundColor(Theme.dim)
                    if TripHealth.available { Button("Connect Apple Health") { Task { await health.connect(trip.start, trip.end) } }.font(.system(size: 14, weight: .semibold)).foregroundColor(Theme.acc) }
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
        .task { await health.load(trip.start, trip.end) }
    }

    // Layout part: summary
    func summary(_ k: TripHealth.Kind) -> some View {
        let s = HealthStats(k == .heart ? health.hr : health.noise)
        let unit = k == .heart ? "BPM" : "dB"
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: k == .heart ? "heart.fill" : "ear.fill").foregroundColor(k == .heart ? Theme.bad : .orange)
                Text(k == .heart ? "Heart Rate" : "Noise Level").font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                Spacer(); Image(systemName: "chevron.right").foregroundColor(Theme.dim).font(.system(size: 12))
            }
            HStack {
                stat(String(format: "%.0f", s.avg), unit, "Average", .white)
                Spacer(); stat(String(format: "%.0f", s.peak), unit, "Peak", k == .heart ? Theme.bad : .orange)
                Spacer(); stat(String(format: "%.0f", s.low), unit, "Lowest", .white)
            }
            Label("From your Apple Health data at the time of this trip.", systemImage: "heart.text.square").font(.system(size: 11)).foregroundColor(Theme.dim)
        }.padding(16).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // Layout part: stat
    func stat(_ v: String, _ u: String, _ c: String, _ col: Color) -> some View {
        VStack(spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 2) { Text(v).font(.system(size: 24, weight: .bold)).foregroundColor(col); Text(u).font(.system(size: 10)).foregroundColor(Theme.dim) }
            Text(c.loc).font(.system(size: 11)).foregroundColor(Theme.dim)
        }
    }

}

// MARK: - HealthDetailView: layout

extension HealthDetailView {

    // Layout part: tint
    var tint: Color { heart ? Theme.bad : .orange }

    // Layout part: body
    @ViewBuilder var body: some View {
        let st = HealthStats(samples)
        let t0 = points.first?.t ?? samples[0].t
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    Image(systemName: heart ? "heart.fill" : "ear.fill").font(.system(size: 22)).foregroundColor(tint).frame(width: 52, height: 52).background(tint.opacity(0.2)).clipShape(RoundedRectangle(cornerRadius: 14))
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) { Text(String(format: "%.0f", st.avg)).font(.system(size: 34, weight: .bold)).foregroundColor(.white); Text(unit).font(.system(size: 13)).foregroundColor(Theme.dim) }
                        Text(heart ? "Average Heart Rate" : "Average Noise Level").font(.system(size: 13)).foregroundColor(Theme.dim)
                    }
                    Spacer()
                }.padding(16).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                HStack {
                    big(String(format: "%.0f", st.peak), "Peak", tint); Divider().frame(height: 36); big(String(format: "%.0f", st.low), "Lowest", .white)
                }.padding(16).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                if !heart { levels }
                title(heart ? "Heart Rate & Speed" : "Noise & Speed", "Your \(heart ? "heart rate" : "noise level") next to the speed of the drive")
                chart(t0)
                if heart { bySpeed } else { bySpeedNoise }
                title(heart ? "Key Moments" : "Loudest Moments", heart ? "When your heart rate was highest" : "The loudest moments of the drive")
                moments(t0)
                title("About This Data", "Where these readings come from")
                about
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(heart ? "Heart Rate" : "Noise Level").navigationBarTitleDisplayMode(.inline)
    }

    // Layout part: big
    func big(_ v: String, _ c: String, _ col: Color) -> some View {
        VStack(spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 2) { Text(v).font(.system(size: 26, weight: .bold)).foregroundColor(col); Text(unit).font(.system(size: 11)).foregroundColor(Theme.dim) }
            Text(c.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
        }.frame(maxWidth: .infinity)
    }

    // Layout part: title
    func title(_ t: String, _ s: String) -> some View {
        VStack(alignment: .leading, spacing: 1) { Text(t.loc).font(.system(size: 17, weight: .bold)).foregroundColor(.white); Text(s.loc).font(.system(size: 12)).foregroundColor(Theme.dim) }.padding(.top, 14)
    }

    // Layout part: card
    func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) { c() }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // Layout part: chart
    func chart(_ t0: Double) -> some View {
        let sp = Array(points.enumerated()).filter { $0.offset % max(1, points.count / 80) == 0 }
        return card {
            Text(heart ? "Heart Rate & Speed" : "Noise & Speed").font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
            Chart { ForEach(Array(samples.enumerated()), id: \.offset) { _, s in LineMark(x: .value("min", (s.t - t0) / 60), y: .value(unit, s.v)).foregroundStyle(tint) } }.frame(height: 110)
            Chart { ForEach(sp, id: \.offset) { _, p in AreaMark(x: .value("min", (p.t - t0) / 60), y: .value("speed", Units.speed(p.speed))).foregroundStyle(Theme.acc.opacity(0.5)) } }.frame(height: 80)
            HStack(spacing: 14) { Label("\(heart ? "Heart rate" : "Noise") (\(unit))", systemImage: "circle.fill").foregroundColor(tint); Label("Speed (\(Units.speedLabel))", systemImage: "circle.fill").foregroundColor(Theme.acc) }.font(.system(size: 10)).labelStyle(.titleAndIcon)
        }
    }

    // Layout part: bySpeed
    var bySpeed: some View {
        let lim = [50.0, 90.0]
        var sums = [0.0, 0, 0], n = [0.0, 0, 0]
        for s in samples { let v = speedAt(s.t); let b = v < lim[0] ? 0 : v < lim[1] ? 1 : 2; sums[b] += s.v; n[b] += 1 }
        let names = ["Under 50 km/h", "50–90 km/h", "90+ km/h"]
        let total = max(1, n.reduce(0, +))
        return card {
            HStack { Image(systemName: "speedometer").foregroundColor(tint); Text("Heart Rate by Speed").font(.system(size: 16, weight: .semibold)).foregroundColor(.white) }
            ForEach(0..<3, id: \.self) { i in
                if n[i] > 0 {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack { Text(names[i]).foregroundColor(.white); Spacer(); Text(String(format: "%.0f BPM", sums[i] / n[i])).foregroundColor(.white).bold() }.font(.system(size: 14))
                        GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Color.white.opacity(0.1)); Capsule().fill(tint).frame(width: g.size.width * n[i] / total) } }.frame(height: 4)
                        Text("\(Int((n[i] * max(gap, 1) / 60).rounded())) min").font(.system(size: 11)).foregroundColor(Theme.dim)
                    }
                }
            }
            Text("Average heart rate while you were in each speed range, and how long you spent there.").font(.system(size: 11)).foregroundColor(Theme.dim)
        }
    }

    // Layout part: bySpeedNoise
    var bySpeedNoise: some View {
        let lim = [50.0, 90.0]
        var sums = [0.0, 0, 0], n = [0.0, 0, 0]
        for s in samples { let v = speedAt(s.t); let b = v < lim[0] ? 0 : v < lim[1] ? 1 : 2; sums[b] += s.v; n[b] += 1 }
        let names = ["Under 50 km/h", "50–90 km/h", "90+ km/h"]
        return card {
            HStack { Image(systemName: "speedometer").foregroundColor(tint); Text("Noise by Speed").font(.system(size: 16, weight: .semibold)).foregroundColor(.white) }
            ForEach(0..<3, id: \.self) { i in
                if n[i] > 0 {
                    HStack { Text(names[i]).foregroundColor(.white); Spacer(); Text(String(format: "%.0f dB", sums[i] / n[i])).foregroundColor(.white).bold() }.font(.system(size: 14))
                    Text("\(Int((n[i] * max(gap, 1) / 60).rounded())) min").font(.system(size: 11)).foregroundColor(Theme.dim)
                }
            }
            Text("Average noise level while you were in each speed range, and how long you spent there.").font(.system(size: 11)).foregroundColor(Theme.dim)
        }
    }

    // Layout part: levels
    var levels: some View {
        let cols: [Color] = [.green, .yellow, .red]
        let names = ["Under 70 dB", "70–80 dB", "80+ dB"]
        var n = [0.0, 0, 0]
        for s in samples { n[s.v < 70 ? 0 : s.v < 80 ? 1 : 2] += 1 }
        let total = max(1, n.reduce(0, +))
        return VStack(alignment: .leading, spacing: 8) {
            title("Time by Level", "How long it was quiet or loud")
            card {
                GeometryReader { g in HStack(spacing: 2) { ForEach(0..<3, id: \.self) { i in if n[i] > 0 { RoundedRectangle(cornerRadius: 3).fill(cols[i]).frame(width: max(3, g.size.width * n[i] / total)) } } } }.frame(height: 10)
                ForEach(0..<3, id: \.self) { i in
                    if n[i] > 0 { HStack { Circle().fill(cols[i]).frame(width: 9, height: 9); Text(names[i]).foregroundColor(.white); Spacer(); Text("\(Int((n[i] * max(gap, 1) / 60).rounded())) min").foregroundColor(.white); Text(String(format: "%.0f%%", n[i] * 100 / total)).foregroundColor(Theme.dim).frame(width: 40, alignment: .trailing) }.font(.system(size: 14)) }
                }
            }
        }
    }

    // Layout part: moments
    func moments(_ t0: Double) -> some View {
        var list: [(String, String, TripHealth.S)] = []
        if heart {
            if let hi = samples.max(by: { $0.v < $1.v }) { list.append(("Highest", "\(Date(timeIntervalSince1970: hi.t).text("HH:mm")) · \(Int(Units.speed(speedAt(hi.t)))) \(Units.speedLabel)", hi)) }
            if let tp = points.max(by: { $0.speed < $1.speed }), let near = samples.min(by: { abs($0.t - tp.t) < abs($1.t - tp.t) }) {
                list.append(("At Top Speed", "\(Date(timeIntervalSince1970: tp.t).text("HH:mm")) · \(Int(Units.speed(tp.speed))) \(Units.speedLabel)", near))
            }
        } else {
            var picked: [TripHealth.S] = []
            for s in samples.sorted(by: { $0.v > $1.v }) where picked.allSatisfy({ abs($0.t - s.t) > 60 }) { picked.append(s); if picked.count == 3 { break } }
            for (i, s) in picked.enumerated() { list.append(("Loud Moment \(i + 1)", "\(Date(timeIntervalSince1970: s.t).text("HH:mm")) · \(Int(Units.speed(speedAt(s.t)))) \(Units.speedLabel)", s)) }
        }
        return card {
            ForEach(Array(list.enumerated()), id: \.offset) { _, m in
                HStack { VStack(alignment: .leading, spacing: 1) { Text(m.0.loc).font(.system(size: 15, weight: .semibold)).foregroundColor(.white); Text(m.1).font(.system(size: 11)).foregroundColor(Theme.dim) }
                    Spacer(); Text(String(format: "%.0f", m.2.v)).font(.system(size: 18, weight: .bold)).foregroundColor(tint); Text(unit).font(.system(size: 10)).foregroundColor(Theme.dim) }.padding(.vertical, 3)
            }
        }
    }

    // Layout part: about
    var about: some View {
        let g = Int(gap.rounded())
        let span = (samples.last?.t ?? 0) - (samples.first?.t ?? 0)
        return card {
            row("Readings", "\(samples.count)")
            row("Each reading", g >= 120 ? "about every \(g / 60) min" : "about every \(g) s")
            row("Time measured", "\(Int(span / 60)) min")
            row("Source", source)
            if !heart { Text("Apple's Noise app marks 80 dB and above as loud.").font(.system(size: 11)).foregroundColor(Theme.dim) }
            Label("From your Apple Health data at the time of this trip.", systemImage: "heart.text.square").font(.system(size: 11)).foregroundColor(Theme.dim)
        }
    }

    // Layout part: row
    func row(_ k: String, _ v: String) -> some View { HStack { Text(k.loc).foregroundColor(Theme.dim); Spacer(); Text(v.loc).foregroundColor(.white).bold() }.font(.system(size: 14)) }

}

// MARK: - ElevationCard: layout

extension ElevationCard {

    // Layout part: body
    @ViewBuilder var body: some View {
        let raw = points.compactMap { $0.pids?["FFA1"] }
        VStack(alignment: .leading, spacing: 10) {
            HStack { Image(systemName: "mountain.2.fill").foregroundColor(Theme.good); Text("Elevation & Climb").font(.system(size: 15, weight: .semibold)).foregroundColor(.white) }
            if raw.count < 3 {
                Text("No altitude was recorded for this drive. Drives recorded from now on include it.").font(.system(size: 12.5)).foregroundColor(Theme.dim)
            } else {
                let s = smooth(raw)
                let (up, down) = climb(s)
                HStack {
                    stat(String(format: "%.0f", up), "m", "Climb", Theme.good); Spacer()
                    stat(String(format: "%.0f", down), "m", "Descent", Theme.bad); Spacer()
                    stat(String(format: "%.0f", s.max() ?? 0), "m", "Highest", .white); Spacer()
                    stat(String(format: "%.0f", s.min() ?? 0), "m", "Lowest", .white)
                }
                let step = max(1, s.count / 80)
                let pts = Array(stride(from: 0, to: s.count, by: step).map { s[$0] }.enumerated())
                Chart { ForEach(Array(pts), id: \.offset) { i, v in LineMark(x: .value("n", i), y: .value("m", v)).foregroundStyle(Theme.good) } }.frame(height: 110)
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // Layout part: stat
    func stat(_ v: String, _ u: String, _ c: String, _ col: Color) -> some View {
        VStack(spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 2) { Text(v).font(.system(size: 22, weight: .bold)).foregroundColor(col); Text(u).font(.system(size: 10)).foregroundColor(Theme.dim) }
            Text(c.loc).font(.system(size: 11)).foregroundColor(Theme.dim)
        }
    }

}
