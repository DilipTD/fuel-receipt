// ═══════════════════════════════════════════════════════════════════
// FILE: TripTools.swift
// WHAT: Trip Details header menu (rename, favourite, location, vehicle, note, tags, photo,
//       live map, segment, trim, split, exclude from stats, configure sections, delete),
//       Replay Route / View Route Map cards and the Heart Rate and Noise Level cards
//       (Apple Health) with their detail pages.
// ═══════════════════════════════════════════════════════════════════

import SwiftUI
import PhotosUI
import Charts
import MapKit
import HealthKit

struct TripSeg: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var from: Double   // 0...1 of the trip's time
    var to: Double
}

// MARK: - Store helpers

extension Store {
    /// Drives that count in the statistics (not excluded by the user).
    var statTrips: [Trip] { trips.filter { $0.excluded != true } }

    func edit(_ id: UUID, _ f: (inout Trip) -> Void) {
        if let i = trips.firstIndex(where: { $0.id == id }) { var t = trips[i]; f(&t); trips[i] = t }
    }
}

// MARK: - Re-cutting a drive (trim / split / segment statistics)

enum TripCut {
    struct Stats { var km = 0.0, moveS = 0.0, idleS = 0.0, maxSpeed = 0.0, durS = 0.0 }

    static func stats(_ p: [TrackPoint]) -> Stats {
        var s = Stats()
        guard p.count > 1 else { return s }
        for i in 1..<p.count {
            let dt = min(5, max(0, p[i].t - p[i - 1].t)), v = p[i].speed
            s.km += v * dt / 3600
            if v >= 1 { s.moveS += dt } else { s.idleS += dt }
            s.maxSpeed = max(s.maxSpeed, v)
        }
        s.durS = p[p.count - 1].t - p[0].t
        return s
    }

    static func slice(_ p: [TrackPoint], _ a: Double, _ b: Double) -> [TrackPoint] {
        guard let f = p.first, let l = p.last, l.t > f.t else { return p }
        let t0 = f.t + (l.t - f.t) * a, t1 = f.t + (l.t - f.t) * b
        return p.filter { $0.t >= t0 && $0.t <= t1 }
    }

    /// The trip with the new part of the track: times, distance, speed and fuel follow the kept points.
    static func rebuilt(_ t: Trip, _ pts: [TrackPoint], share: Double) -> Trip {
        var n = t
        let s = stats(pts)
        if let f = pts.first, let l = pts.last { n.start = Date(timeIntervalSince1970: f.t); n.end = Date(timeIntervalSince1970: l.t) }
        let ratio = t.distanceKm > 0 ? min(1, s.km / t.distanceKm) : share
        n.distanceKm = s.km; n.maxSpeed = s.maxSpeed; n.movingS = s.moveS; n.idleS = s.idleS
        n.fuelL = t.fuelL * ratio
        func sc(_ v: Int?) -> Int? { v.map { Int((Double($0) * ratio).rounded()) } }
        n.rapidAcc = sc(t.rapidAcc); n.hardBrake = sc(t.hardBrake); n.suddenBrake = sc(t.suddenBrake); n.corner = sc(t.corner); n.overspeed = sc(t.overspeed)
        return n
    }
}

// MARK: - Header menu

struct TripMenuButton: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let trip: Trip
    let points: [TrackPoint]
    var onReplay: () -> Void
    @AppStorage("tripHidden") private var hidden = ""

    @State private var renaming = false
    @State private var noting = false
    @State private var tagging = false
    @State private var configuring = false
    @State private var text = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhoto = false
    @State private var showCamera = false
    @State private var vehicleSheet = false
    @State private var cutKind: CutKind?
    @State private var delRoute = false
    @State private var delTrip = false

    enum CutKind: String, Identifiable { case segment, trim, split; var id: String { rawValue } }

    var body: some View {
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

    private func openMaps(_ p: TrackPoint?, _ label: String) {
        guard let p else { return }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)))
        item.name = label
        item.openInMaps()
    }
}

// MARK: - Photo storage

enum TripPhoto {
    static var dir: URL {
        let d = Garage.root.appendingPathComponent("trip_photos", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    @MainActor static func save(_ data: Data, _ t: Trip, _ store: Store) {
        guard let img = UIImage(data: data), let jpg = img.jpegData(compressionQuality: 0.8) else { return }
        let name = t.id.uuidString + ".jpg"
        try? jpg.write(to: dir.appendingPathComponent(name), options: .atomic)
        store.edit(t.id) { $0.photo = name }
    }
    @MainActor static func remove(_ t: Trip, _ store: Store) {
        if let n = t.photo { try? FileManager.default.removeItem(at: dir.appendingPathComponent(n)) }
        store.edit(t.id) { $0.photo = nil }
    }
    static func image(_ t: Trip) -> UIImage? {
        guard let n = t.photo, let d = try? Data(contentsOf: dir.appendingPathComponent(n)) else { return nil }
        return UIImage(data: d)
    }
}

// MARK: - Change vehicle

struct ChangeVehicleView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let trip: Trip
    var done: () -> Void
    var body: some View {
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

    private func move(to id: String) {
        let src = Store.dir, dst = Garage.dir(id)
        var list: [Trip] = []
        if let d = try? Data(contentsOf: dst.appendingPathComponent("trips.json")), let l = try? JSONDecoder().decode([Trip].self, from: d) { list = l }
        list.insert(trip, at: 0)
        if let d = try? JSONEncoder().encode(list) { try? d.write(to: dst.appendingPathComponent("trips.json"), options: .atomic) }
        let tf = "track_" + trip.id.uuidString + ".json"
        try? FileManager.default.removeItem(at: dst.appendingPathComponent(tf))
        try? FileManager.default.copyItem(at: src.appendingPathComponent(tf), to: dst.appendingPathComponent(tf))
        store.delete(trip: trip)
        dismiss(); done()
    }
}

// MARK: - Segment / trim / split

struct TripCutView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let kind: TripMenuButton.CutKind
    let trip: Trip
    let points: [TrackPoint]
    var done: () -> Void
    @State private var a = 0.0
    @State private var b = 1.0
    @State private var at = 0.5
    @State private var name = ""

    var body: some View {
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

    private func slider(_ l: String, _ v: Binding<Double>) -> some View {
        VStack(alignment: .leading) {
            HStack { Text(l); Spacer(); if let f = points.first, let la = points.last { Text(Date(timeIntervalSince1970: f.t + (la.t - f.t) * v.wrappedValue).text("HH:mm:ss")).foregroundColor(.secondary) } }
            Slider(value: v, in: 0...1)
        }
    }
    private func row(_ k: String, _ v: String) -> some View { HStack { Text(k); Spacer(); Text(v).foregroundColor(.secondary) } }

    private func apply() {
        switch kind {
        case .segment:
            let n = name.trimmingCharacters(in: .whitespaces)
            store.edit(trip.id) { var l = $0.segs ?? []; l.append(TripSeg(name: n.isEmpty ? "Segment \(l.count + 1)" : n, from: min(a, b), to: max(a, b))); $0.segs = l }
        case .trim:
            let kept = TripCut.slice(points, min(a, b), max(a, b))
            guard kept.count > 1 else { return }
            let nt = TripCut.rebuilt(trip, kept, share: max(a, b) - min(a, b))
            Store.save("track_" + trip.id.uuidString, kept)
            store.edit(trip.id) { $0 = nt }
        case .split:
            let p1 = TripCut.slice(points, 0, at).filter { $0.t < (points.first!.t + (points.last!.t - points.first!.t) * at) }
            let p2 = TripCut.slice(points, at, 1)
            guard p1.count > 1, p2.count > 1 else { return }
            var t1 = TripCut.rebuilt(trip, p1, share: at)
            var t2 = TripCut.rebuilt(trip, p2, share: 1 - at)
            t2.id = UUID(); t2.name = nil; t2.segs = nil; t2.photo = nil; t1.segs = nil
            Store.save("track_" + trip.id.uuidString, p1)
            Store.save("track_" + t2.id.uuidString, p2)
            store.edit(trip.id) { $0 = t1 }
            store.trips.insert(t2, at: 0)
        }
    }
}

// MARK: - Configure sections

enum TripSections {
    static let all: [(String, String)] = [
        ("insights", "Trip Insights"), ("grid", "Statistics grid"), ("speed", "Time at Speed"), ("speedtime", "Speed Over Time"), ("gforce", "G-Force"),
        ("stops", "Stops"), ("hours", "Distance by Hour"), ("sprint", "Sprint Results"), ("viol", "Speed Limit Violations"),
        ("accbrake", "Acceleration & Braking"), ("turns", "Turns"), ("maxloc", "Max Speed Location"), ("routes", "Replay & Route Map"), ("health", "Heart Rate & Noise"), ("limit", "Speed profile & limits")]
    static func hiddenSet(_ s: String) -> Set<String> { Set(s.split(separator: ",").map(String.init)) }
}

struct ConfigureSectionsView: View {
    @Environment(\.dismiss) var dismiss
    @AppStorage("tripHidden") private var hidden = ""
    var body: some View {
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

// MARK: - Replay / route map cards

struct TripRouteCards: View {
    let trip: Trip
    let points: [TrackPoint]
    let limits: [Int?]?
    @State private var showMap = false
    var body: some View {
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
    private func row(_ icon: String, _ c: Color, _ t: String, _ s: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundColor(.white).frame(width: 36, height: 36).background(c).clipShape(Circle())
            VStack(alignment: .leading, spacing: 1) { Text(t.loc).font(.system(size: 15, weight: .semibold)).foregroundColor(.white); Text(s.loc).font(.system(size: 12)).foregroundColor(Theme.dim) }
            Spacer()
            Image(systemName: "chevron.right").foregroundColor(Theme.dim).font(.system(size: 12))
        }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// MARK: - Apple Health

@MainActor
final class TripHealth: ObservableObject {
    struct S { var t: Double; var v: Double }
    enum Kind { case heart, noise }
    @Published var hr: [S] = []
    @Published var noise: [S] = []
    @Published var source = "Apple Health"
    @Published var loaded = false
    private let store = HKHealthStore()

    static var available: Bool { HKHealthStore.isHealthDataAvailable() }
    private var hrType: HKQuantityType { HKQuantityType(.heartRate) }
    private var noiseType: HKQuantityType { HKQuantityType(.environmentalAudioExposure) }

    func connect(_ from: Date, _ to: Date) async {
        guard Self.available else { loaded = true; return }
        try? await store.requestAuthorization(toShare: [], read: [hrType, noiseType])
        await load(from, to)
    }

    func load(_ from: Date, _ to: Date) async {
        guard Self.available else { loaded = true; return }
        hr = await samples(hrType, HKUnit.count().unitDivided(by: .minute()), from, to)
        noise = await samples(noiseType, HKUnit.decibelAWeightedSoundPressureLevel(), from, to)
        loaded = true
    }

    private func samples(_ t: HKQuantityType, _ unit: HKUnit, _ from: Date, _ to: Date) async -> [S] {
        await withCheckedContinuation { cont in
            let p = HKQuery.predicateForSamples(withStart: from, end: to, options: [.strictStartDate])
            let q = HKSampleQuery(sampleType: t, predicate: p, limit: HKObjectQueryNoLimit, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]) { [weak self] _, res, _ in
                let l = (res as? [HKQuantitySample]) ?? []
                if let n = l.first?.sourceRevision.source.name { Task { @MainActor in self?.source = n } }
                cont.resume(returning: l.map { S(t: $0.startDate.timeIntervalSince1970, v: $0.quantity.doubleValue(for: unit)) })
            }
            store.execute(q)
        }
    }
}

struct HealthStats {
    var avg = 0.0, peak = 0.0, low = 0.0
    init(_ s: [TripHealth.S]) {
        guard !s.isEmpty else { return }
        avg = s.reduce(0) { $0 + $1.v } / Double(s.count); peak = s.map { $0.v }.max() ?? 0; low = s.map { $0.v }.min() ?? 0
    }
}

struct TripHealthCards: View {
    let trip: Trip
    let points: [TrackPoint]
    @StateObject private var health = TripHealth()
    var body: some View {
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

    private func summary(_ k: TripHealth.Kind) -> some View {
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
    private func stat(_ v: String, _ u: String, _ c: String, _ col: Color) -> some View {
        VStack(spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 2) { Text(v).font(.system(size: 24, weight: .bold)).foregroundColor(col); Text(u).font(.system(size: 10)).foregroundColor(Theme.dim) }
            Text(c.loc).font(.system(size: 11)).foregroundColor(Theme.dim)
        }
    }
}

struct HealthDetailView: View {
    let kind: TripHealth.Kind
    let trip: Trip
    let points: [TrackPoint]
    let samples: [TripHealth.S]
    let source: String

    private var heart: Bool { kind == .heart }
    private var unit: String { heart ? "BPM" : "dB" }
    private var tint: Color { heart ? Theme.bad : .orange }

    private func speedAt(_ t: Double) -> Double {
        guard !points.isEmpty else { return 0 }
        var best = points[0], d = abs(points[0].t - t)
        for p in points { let x = abs(p.t - t); if x < d { d = x; best = p } }
        return best.speed
    }
    private var gap: Double {
        guard samples.count > 1 else { return 0 }
        let g = zip(samples.dropFirst(), samples).map { $0.t - $1.t }.sorted()
        return g[g.count / 2]
    }

    var body: some View {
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

    private func big(_ v: String, _ c: String, _ col: Color) -> some View {
        VStack(spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 2) { Text(v).font(.system(size: 26, weight: .bold)).foregroundColor(col); Text(unit).font(.system(size: 11)).foregroundColor(Theme.dim) }
            Text(c.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
        }.frame(maxWidth: .infinity)
    }
    private func title(_ t: String, _ s: String) -> some View {
        VStack(alignment: .leading, spacing: 1) { Text(t.loc).font(.system(size: 17, weight: .bold)).foregroundColor(.white); Text(s.loc).font(.system(size: 12)).foregroundColor(Theme.dim) }.padding(.top, 14)
    }
    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) { c() }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func chart(_ t0: Double) -> some View {
        let sp = Array(points.enumerated()).filter { $0.offset % max(1, points.count / 80) == 0 }
        return card {
            Text(heart ? "Heart Rate & Speed" : "Noise & Speed").font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
            Chart { ForEach(Array(samples.enumerated()), id: \.offset) { _, s in LineMark(x: .value("min", (s.t - t0) / 60), y: .value(unit, s.v)).foregroundStyle(tint) } }.frame(height: 110)
            Chart { ForEach(sp, id: \.offset) { _, p in AreaMark(x: .value("min", (p.t - t0) / 60), y: .value("speed", Units.speed(p.speed))).foregroundStyle(Theme.acc.opacity(0.5)) } }.frame(height: 80)
            HStack(spacing: 14) { Label("\(heart ? "Heart rate" : "Noise") (\(unit))", systemImage: "circle.fill").foregroundColor(tint); Label("Speed (\(Units.speedLabel))", systemImage: "circle.fill").foregroundColor(Theme.acc) }.font(.system(size: 10)).labelStyle(.titleAndIcon)
        }
    }

    private var bySpeed: some View {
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

    private var bySpeedNoise: some View {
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

    private var levels: some View {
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

    private func moments(_ t0: Double) -> some View {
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

    private var about: some View {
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
    private func row(_ k: String, _ v: String) -> some View { HStack { Text(k.loc).foregroundColor(Theme.dim); Spacer(); Text(v.loc).foregroundColor(.white).bold() }.font(.system(size: 14)) }
}


/// Elevation & Climb card from the altitude saved with every second of the drive (GPS altitude, key FFA1).
struct ElevationCard: View {
    let points: [TrackPoint]
    var body: some View {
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
    private func smooth(_ r: [Double]) -> [Double] {
        r.indices.map { i in let lo = max(0, i - 2), hi = min(r.count - 1, i + 2); return r[lo...hi].reduce(0, +) / Double(hi - lo + 1) }
    }
    private func climb(_ s: [Double]) -> (Double, Double) {
        var u = 0.0, d = 0.0
        for i in 1..<s.count { let x = s[i] - s[i - 1]; if x > 0.5 { u += x } else if x < -0.5 { d -= x } }
        return (u, d)
    }
    private func stat(_ v: String, _ u: String, _ c: String, _ col: Color) -> some View {
        VStack(spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 2) { Text(v).font(.system(size: 22, weight: .bold)).foregroundColor(col); Text(u).font(.system(size: 10)).foregroundColor(Theme.dim) }
            Text(c.loc).font(.system(size: 11)).foregroundColor(Theme.dim)
        }
    }
}
