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
    @AppStorage("tripHidden") var hidden = ""

    @State var renaming = false
    @State var noting = false
    @State var tagging = false
    @State var configuring = false
    @State var text = ""
    @State var photoItem: PhotosPickerItem?
    @State var showPhoto = false
    @State var showCamera = false
    @State var vehicleSheet = false
    @State var cutKind: CutKind?
    @State var delRoute = false
    @State var delTrip = false

    enum CutKind: String, Identifiable { case segment, trim, split; var id: String { rawValue } }

    func openMaps(_ p: TrackPoint?, _ label: String) {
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

    func move(to id: String) {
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
    @State var a = 0.0
    @State var b = 1.0
    @State var at = 0.5
    @State var name = ""

    func apply() {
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
    @AppStorage("tripHidden") var hidden = ""
}

// MARK: - Replay / route map cards

struct TripRouteCards: View {
    let trip: Trip
    let points: [TrackPoint]
    let limits: [Int?]?
    @State var showMap = false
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
    let store = HKHealthStore()

    static var available: Bool { HKHealthStore.isHealthDataAvailable() }
    var hrType: HKQuantityType { HKQuantityType(.heartRate) }
    var noiseType: HKQuantityType { HKQuantityType(.environmentalAudioExposure) }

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

    func samples(_ t: HKQuantityType, _ unit: HKUnit, _ from: Date, _ to: Date) async -> [S] {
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
    @StateObject var health = TripHealth()

}

struct HealthDetailView: View {
    let kind: TripHealth.Kind
    let trip: Trip
    let points: [TrackPoint]
    let samples: [TripHealth.S]
    let source: String

    var heart: Bool { kind == .heart }
    var unit: String { heart ? "BPM" : "dB" }

    func speedAt(_ t: Double) -> Double {
        guard !points.isEmpty else { return 0 }
        var best = points[0], d = abs(points[0].t - t)
        for p in points { let x = abs(p.t - t); if x < d { d = x; best = p } }
        return best.speed
    }
    var gap: Double {
        guard samples.count > 1 else { return 0 }
        let g = zip(samples.dropFirst(), samples).map { $0.t - $1.t }.sorted()
        return g[g.count / 2]
    }

}

/// One shared rule for climb and descent, so the trip card, the trip list and the statistics always agree.
/// GPS altitude is noisy (±2–3 m), so small ups and downs must not be added up: a climb or a descent only counts once the
/// altitude has really moved by `threshold` metres from the last turning point (zig-zag filter).
enum Elev {
    /// Smooths the raw altitude with a 5-point moving average.
    static func smooth(_ r: [Double]) -> [Double] {
        r.indices.map { i in                                          // for every reading
            let lo = max(0, i - 2), hi = min(r.count - 1, i + 2)      // window of up to 5 readings around it
            return r[lo...hi].reduce(0, +) / Double(hi - lo + 1)      // their average
        }
    }
    /// Total climb and total descent in metres from smoothed altitudes.
    static func climbDescent(_ s: [Double], threshold: Double = 3) -> (up: Double, down: Double) {
        guard let first = s.first else { return (0, 0) }              // nothing recorded
        var up = 0.0, down = 0.0                                      // totals
        var pivot = first, ext = first, dir = 0                       // last turning point, furthest point since it, direction (0 unknown, 1 up, -1 down)
        for v in s.dropFirst() {                                      // walk along the drive
            switch dir {
            case 0:                                                   // direction not known yet
                if v - pivot >= threshold { dir = 1; ext = v }        // rose enough: going up
                else if pivot - v >= threshold { dir = -1; ext = v }  // fell enough: going down
            case 1:                                                   // going up
                if v > ext { ext = v }                                // new high point
                else if ext - v >= threshold { up += ext - pivot; pivot = ext; dir = -1; ext = v }   // turned down: bank the climb
            default:                                                  // going down
                if v < ext { ext = v }                                // new low point
                else if v - ext >= threshold { down += pivot - ext; pivot = ext; dir = 1; ext = v }  // turned up: bank the descent
            }
        }
        if dir == 1 { up += ext - pivot } else if dir == -1 { down += pivot - ext }   // the last leg
        return (up, down)
    }
}

/// Elevation & Climb card from the altitude saved with every second of the drive (GPS altitude, key FFA1).
struct ElevationCard: View {
    let points: [TrackPoint]
    func smooth(_ r: [Double]) -> [Double] {
        r.indices.map { i in let lo = max(0, i - 2), hi = min(r.count - 1, i + 2); return r[lo...hi].reduce(0, +) / Double(hi - lo + 1) }
    }
    func climb(_ s: [Double]) -> (Double, Double) {
        let r = Elev.climbDescent(s)                                  // one shared rule for the card, the trip list and the statistics
        return (r.up, r.down)
    }
}
