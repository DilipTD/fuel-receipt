import Foundation
import SwiftUI

struct Vehicle: Codable {
    var name = "My car"
    var tankL = 40.0
    var fuelPrice = 100.0
    var dispL = 1.2
    var diesel = false
    var speedAlert = 100
    var odoKm = 0.0
    var currency = "₹"
    var miles = false
    var wifiHost = "192.168.0.10"
    var wifiPort = 35000
}

struct TrackPoint: Codable {
    var t: Double
    var lat: Double
    var lon: Double
    var speed: Double
    var rpm: Double
}

struct Trip: Codable, Identifiable {
    var id = UUID()
    var start: Date
    var end: Date
    var distanceKm: Double
    var fuelL: Double
    var maxSpeed: Double
    var idleS: Double
    var movingS: Double
    var odoStart: Double
    var score: Int? = nil

    var durationS: Double { max(1, end.timeIntervalSince(start)) }
    var avgSpeed: Double { movingS > 0 ? distanceKm / (movingS / 3600) : 0 }
    var kmpl: Double? { fuelL > 0.05 ? distanceKm / fuelL : nil }
}

struct DtcSeen: Codable, Identifiable {
    var id = UUID()
    var code: String
    var date: Date
}

struct FuelLog: Codable, Identifiable {
    var id = UUID()
    var date: Date
    var odo: Double
    var litres: Double
    var cost: Double
    var full: Bool
    var station: String
}

/// Local database: JSON files in the app's Documents folder.
@MainActor
final class Store: ObservableObject {
    static let shared = Store()

    @Published var vehicle: Vehicle { didSet { Store.save("vehicle", vehicle); Units.miles = vehicle.miles } }
    @Published var trips: [Trip] { didSet { Store.save("trips", trips) } }
    @Published var fuel: [FuelLog] { didSet { Store.save("fuel", fuel) } }
    @Published var dtcLog: [DtcSeen] { didSet { Store.save("dtclog", dtcLog) } }

    private init() {
        let v: Vehicle = Store.load("vehicle") ?? Vehicle()
        vehicle = v
        trips = Store.load("trips") ?? []
        fuel = Store.load("fuel") ?? []
        dtcLog = Store.load("dtclog") ?? []
        Units.miles = v.miles
    }

    private static var dir: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    static func save<T: Encodable>(_ name: String, _ v: T) {
        if let d = try? JSONEncoder().encode(v) { try? d.write(to: dir.appendingPathComponent(name + ".json"), options: .atomic) }
    }

    static func load<T: Decodable>(_ name: String) -> T? {
        guard let d = try? Data(contentsOf: dir.appendingPathComponent(name + ".json")) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    /// Remember when each fault code was seen (one entry per code per day).
    func logCodes(_ codes: [String]) {
        let day = Date().text("yyyy-MM-dd")
        for c in codes where !dtcLog.contains(where: { $0.code == c && $0.date.text("yyyy-MM-dd") == day }) { dtcLog.insert(DtcSeen(code: c, date: Date()), at: 0) }
        if dtcLog.count > 300 { dtcLog = Array(dtcLog.prefix(300)) }
    }

    func track(_ id: UUID) -> [TrackPoint] { Store.load("track_" + id.uuidString) ?? [] }

    func add(trip: Trip, track: [TrackPoint]) {
        Store.save("track_" + trip.id.uuidString, track)
        trips.insert(trip, at: 0)
        vehicle.odoKm += trip.distanceKm
    }

    func delete(trip: Trip) {
        try? FileManager.default.removeItem(at: Store.dir.appendingPathComponent("track_" + trip.id.uuidString + ".json"))
        trips.removeAll { $0.id == trip.id }
    }

    /// Distance and litres between consecutive full tanks give the real economy.
    func fuelEconomy() -> Double? {
        let full = fuel.filter { $0.full }.sorted { $0.odo < $1.odo }
        guard full.count >= 2 else { return nil }
        let km = full.last!.odo - full.first!.odo
        let l = full.dropFirst().reduce(0) { $0 + $1.litres }
        return l > 0 && km > 0 ? km / l : nil
    }

    func avgEconomy() -> Double? {
        if let f = fuelEconomy() { return f }
        let t = trips.filter { $0.kmpl != nil }
        let km = t.reduce(0) { $0 + $1.distanceKm }, l = t.reduce(0) { $0 + $1.fuelL }
        return l > 0 ? km / l : nil
    }

    func csv(for trip: Trip) -> URL? {
        var s = "time,lat,lon,speed_kmh,rpm\n"
        for p in track(trip.id) { s += "\(Date(timeIntervalSince1970: p.t).text("yyyy-MM-dd HH:mm:ss")),\(p.lat),\(p.lon),\(String(format: "%.1f", p.speed)),\(Int(p.rpm))\n" }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("trip_\(trip.start.text("yyyyMMdd_HHmm")).csv")
        return (try? s.write(to: u, atomically: true, encoding: .utf8)) != nil ? u : nil
    }
}
