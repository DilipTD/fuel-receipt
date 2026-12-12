// ═══════════════════════════════════════════════════════════
// FILE: Models.swift
// WHAT: Core data: Vehicle, service items, Trip, DTC history and the Store that saves
//        everything.
// DEBUG: Store.shared is the single source of truth; it saves on every change. FuelType
//        catalogue and Vehicle.isDual / co2PerUnit live here. Data missing after update? check
//        the Codable keys.
// ═══════════════════════════════════════════════════════════

import Foundation
import SwiftUI

struct Vehicle: Codable {
    var name = "My car"
    var tankL = 40.0
    var fuelPrice = 100.0
    var dispL = 1.2
    var diesel = false
    /// See FuelType. Keeps `diesel` in step for the older code that only knows petrol/diesel.
    var fuelType = "petrol" { didSet { diesel = FuelType.isDiesel(fuelType) } }
    /// Second (gas) tank for bi-fuel cars: size in kg (CNG) or litres (LPG) and its price per kg / litre.
    var gasTank = 0.0
    var gasPrice = 0.0
    var speedAlert = 100
    var odoKm = 0.0
    var currency = "₹"
    var miles = false
    var wifiHost = "192.168.0.10"
    var wifiPort = 35000
    var coolantMax = 106.0
    var lowFuelPct = 10.0
    var fuelCorr = 1.0
    /// Rated economy in km per litre (km/kg for CNG). Trips, eco score, range and the fuel log are compared with it. 0 = switched off.
    var ratedKmpl = 17.0
    var autoStartKmh = 8.0
    var autoEndMin = 3.0

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        func get<T: Decodable>(_ k: K, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? def }
        name = get(.name, name); tankL = get(.tankL, tankL); fuelPrice = get(.fuelPrice, fuelPrice); dispL = get(.dispL, dispL)
        diesel = get(.diesel, diesel)
        fuelType = get(.fuelType, diesel ? "diesel" : "petrol"); gasTank = get(.gasTank, gasTank); gasPrice = get(.gasPrice, gasPrice)
        speedAlert = get(.speedAlert, speedAlert); odoKm = get(.odoKm, odoKm); currency = get(.currency, currency)
        miles = get(.miles, miles); wifiHost = get(.wifiHost, wifiHost); wifiPort = get(.wifiPort, wifiPort)
        coolantMax = get(.coolantMax, coolantMax); lowFuelPct = get(.lowFuelPct, lowFuelPct); fuelCorr = get(.fuelCorr, fuelCorr)
        ratedKmpl = get(.ratedKmpl, ratedKmpl)   // older saved vehicles have no value, so they get the 17 default
        autoStartKmh = get(.autoStartKmh, autoStartKmh); autoEndMin = get(.autoEndMin, autoEndMin)
    }
    enum K: String, CodingKey { case name, tankL, fuelPrice, dispL, diesel, fuelType, gasTank, gasPrice, speedAlert, odoKm, currency, miles, wifiHost, wifiPort, coolantMax, lowFuelPct, fuelCorr, ratedKmpl, autoStartKmh, autoEndMin }
}

struct MaintItem: Codable, Identifiable {
    var id = UUID()
    var name: String
    var intervalKm: Double
    var intervalDays: Int
    var lastKm: Double
    var lastDate: Date
}

struct MaintRecord: Codable, Identifiable {
    var id = UUID()
    var name: String
    var date: Date
    var odo: Double
    var cost: Double
    var note: String
}

struct DueInfo: Identifiable {
    var id: UUID { item.id }
    let item: MaintItem
    let kmLeft: Double?
    let daysLeft: Int?
    var overdue: Bool { (kmLeft ?? 1) <= 0 || (daysLeft ?? 1) <= 0 }
    var soon: Bool { !overdue && ((kmLeft.map { $0 <= max(500, item.intervalKm * 0.1) } ?? false) || (daysLeft.map { $0 <= 30 } ?? false)) }
    var text: String {
        if overdue {
            if let k = kmLeft, k <= 0 { return "Overdue by " + Units.distText(-k, 0) }
            if let d = daysLeft, d <= 0 { return "Overdue by \(-d) days" }
        }
        var p: [String] = []
        if let k = kmLeft { p.append(Units.distText(k, 0) + " left") }
        if let d = daysLeft { p.append("\(d) days left") }
        return p.joined(separator: " · ")
    }
}

enum Maint {
    static let defaults: [(String, Double, Int)] = [
        ("Engine oil & oil filter", 10000, 365), ("Air filter", 20000, 730), ("Cabin / AC filter", 15000, 365),
        ("Spark plugs (petrol/CNG)", 30000, 1095), ("Fuel filter", 40000, 1460), ("Coolant replacement", 40000, 1095),
        ("Brake fluid", 40000, 730), ("Brake pads inspection", 10000, 365), ("Transmission / gearbox oil", 40000, 1460),
        ("Tyre rotation & balancing", 10000, 180), ("Wheel alignment", 10000, 365), ("Battery health check", 0, 180),
        ("Wiper blades", 0, 365), ("Drive belt inspection", 40000, 1095), ("Insurance renewal", 0, 365),
        ("Emission (PUC) certificate", 0, 180), ("General service", 10000, 365)
    ]

    static func icon(_ name: String) -> (String, Color) {
        let n = name.lowercased()
        if n.contains("oil") && !n.contains("gear") && !n.contains("transmission") { return ("drop.fill", Theme.orange) }
        if n.contains("air filter") || n.contains("cabin") { return ("wind", Theme.cyan) }
        if n.contains("spark") { return ("bolt.fill", Theme.warn) }
        if n.contains("fuel") { return ("fuelpump.fill", Theme.orange) }
        if n.contains("coolant") { return ("thermometer.medium", Theme.cyan) }
        if n.contains("brake") { return ("exclamationmark.octagon.fill", Theme.bad) }
        if n.contains("gear") || n.contains("transmission") { return ("gearshape.2.fill", Theme.violet) }
        if n.contains("tyre") || n.contains("wheel") { return ("circle.dashed", Theme.acc) }
        if n.contains("battery") { return ("battery.100", Theme.good) }
        if n.contains("insurance") { return ("doc.text.fill", Theme.violet) }
        if n.contains("emission") || n.contains("puc") { return ("leaf.fill", Theme.good) }
        if n.contains("belt") { return ("link", Theme.pink) }
        return ("wrench.and.screwdriver.fill", Theme.acc)
    }
}

struct TrackPoint: Codable {
    var t: Double
    var lat: Double
    var lon: Double
    var speed: Double
    var rpm: Double
    /// Extra live readings of that second, keyed by PID in hex (same as the Android track table).
    var pids: [String: Double]? = nil
    /// GPS speed (km/h) and the road speed limit known at that second.
    var gps: Double? = nil
    var lim: Int? = nil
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
    // same counters as the Android app (optional so older saved drives still load)
    var rapidAcc: Int? = nil
    var hardBrake: Int? = nil
    var suddenBrake: Int? = nil
    var corner: Int? = nil
    var overspeed: Int? = nil
    var overspeedS: Double? = nil
    var overRev: Int? = nil
    var coldRev: Int? = nil
    var longIdle: Int? = nil
    var maxRpm: Double? = nil
    var maxCoolant: Double? = nil
    var fuelStartPct: Double? = nil
    var fuelEndPct: Double? = nil
    var idleFuel: Double? = nil
    var best0100: Double? = nil
    var fuelPrice: Double? = nil
    var co2PerUnit: Double? = nil
    var avgRpm: Double? = nil
    // trip tools (header menu)
    var name: String? = nil
    var fav: Bool? = nil
    var note: String? = nil
    var tags: [String]? = nil
    var photo: String? = nil
    var excluded: Bool? = nil
    var segs: [TripSeg]? = nil
    var imported: Bool? = nil

    var durationS: Double { max(1, end.timeIntervalSince(start)) }
    var avgSpeed: Double { movingS > 0 ? distanceKm / (movingS / 3600) : 0 }
    var kmpl: Double? { fuelL > 0.05 ? distanceKm / fuelL : nil }
    func cost(_ price: Double) -> Double { fuelL * (fuelPrice ?? price) }
    var co2Kg: Double { fuelL * (co2PerUnit ?? 2.31) }
    var hasCounters: Bool { rapidAcc != nil }

    /// Android driver score 0–100: weighted penalties per 10 km (used when the counters exist).
    var countersScore: Int {
        var pen: Double = Double(rapidAcc ?? 0) * 2
        pen += Double(hardBrake ?? 0) * 3
        pen += Double(suddenBrake ?? 0) * 6
        pen += Double(corner ?? 0) * 2
        pen += (overspeedS ?? 0) / 10
        pen += Double(overRev ?? 0)
        pen += Double(coldRev ?? 0)
        pen += Double(longIdle ?? 0)
        let v: Double = 100 - pen * 10 / max(distanceKm, 5)
        return Int(max(0, min(100, v)))
    }
    /// The score shown everywhere (same rule as the Android app).
    var driveScore: Int { hasCounters ? countersScore : (score ?? 100) }
    var tag: (String, Color) { driveScore >= 85 ? ("Smooth", Theme.good) : driveScore >= 65 ? ("Normal", Theme.acc) : ("Aggressive", Theme.bad) }
}

struct DtcSeen: Codable, Identifiable {
    var id = UUID()
    var code: String
    var date: Date
}

/// Fuel / drivetrain choices sold on the market, including bi-fuel (petrol + gas) cars.
struct FuelType: Identifiable {
    let id: String
    let name: String
    let icon: String
    let gas: String?          // second fuel of a bi-fuel car ("CNG", "LPG") or nil
    let diesel: Bool
    static let all: [FuelType] = [
        FuelType(id: "petrol", name: "Petrol", icon: "fuelpump.fill", gas: nil, diesel: false),
        FuelType(id: "diesel", name: "Diesel", icon: "fuelpump.fill", gas: nil, diesel: true),
        FuelType(id: "petrol_cng", name: "Petrol + CNG (bi-fuel)", icon: "leaf.fill", gas: "CNG", diesel: false),
        FuelType(id: "petrol_lpg", name: "Petrol + LPG (bi-fuel)", icon: "flame.fill", gas: "LPG", diesel: false),
        FuelType(id: "diesel_cng", name: "Diesel + CNG (dual fuel)", icon: "leaf.fill", gas: "CNG", diesel: true),
        FuelType(id: "cng", name: "CNG only", icon: "leaf.fill", gas: nil, diesel: false),
        FuelType(id: "lpg", name: "LPG only (autogas)", icon: "flame.fill", gas: nil, diesel: false),
        FuelType(id: "flex", name: "Flex fuel (petrol / ethanol E85)", icon: "drop.fill", gas: nil, diesel: false),
        FuelType(id: "hybrid", name: "Hybrid (petrol)", icon: "bolt.car.fill", gas: nil, diesel: false),
        FuelType(id: "hybrid_diesel", name: "Hybrid (diesel)", icon: "bolt.car.fill", gas: nil, diesel: true),
        FuelType(id: "phev", name: "Plug-in hybrid (petrol)", icon: "powerplug.fill", gas: nil, diesel: false),
        FuelType(id: "cng_hybrid", name: "Hybrid + CNG", icon: "bolt.car.fill", gas: "CNG", diesel: false),
    ]
    static func get(_ id: String) -> FuelType { all.first { $0.id == id } ?? all[0] }
    static func isDiesel(_ id: String) -> Bool { get(id).diesel }
}

extension Vehicle {
    var fuelInfo: FuelType { FuelType.get(fuelType) }
    var isDual: Bool { fuelInfo.gas != nil }
    var gasName: String { fuelInfo.gas ?? "Gas" }
    /// kg CO2 per litre (per kg for CNG) of the main fuel.
    var co2PerUnit: Double {
        switch fuelType { case "diesel", "hybrid_diesel", "diesel_cng": return 2.68; case "cng": return 2.75; case "lpg": return 1.51; case "flex": return 1.9; default: return 2.31 }
    }
}

struct FuelLog: Codable, Identifiable {
    var id = UUID()
    var date: Date
    var odo: Double
    var litres: Double
    var cost: Double
    var full: Bool
    var station: String
    var receipt: String? = nil
    var lat: Double? = nil
    var lon: Double? = nil
    var note: String? = nil
    var missed: Bool? = nil
    /// true when this fill-up went into the gas tank (CNG / LPG) of a bi-fuel car
    var gas: Bool? = nil
}

/// Local database: JSON files in the app's Documents folder.
@MainActor
final class Store: ObservableObject {
    static let shared = Store()

    @Published var vehicle: Vehicle { didSet {
        Store.save("vehicle", vehicle); Units.miles = vehicle.miles
        // First time the odometer is known: service items still at "last done 0 km" start from here, not from 0.
        if oldValue.odoKm == 0, vehicle.odoKm > 0, maint.contains(where: { $0.lastKm == 0 }) {
            maint = maint.map { var m = $0; if m.lastKm == 0 { m.lastKm = vehicle.odoKm }; return m }
        }
    } }
    // trips, fuel and records also tell the phone-sync engine what changed (SyncEngine.noteChange finds deleted records)
    @Published var trips: [Trip] { didSet { Store.save("trips", trips); SyncEngine.noteChange("trip", old: oldValue.map { SyncKeys.trip($0) }, new: trips.map { SyncKeys.trip($0) }) } }
    @Published var fuel: [FuelLog] { didSet { Store.save("fuel", fuel); SyncEngine.noteChange("fuel", old: oldValue.map { SyncKeys.fuel($0) }, new: fuel.map { SyncKeys.fuel($0) }) } }
    @Published var maint: [MaintItem] { didSet { Store.save("maint", maint) } }
    @Published var records: [MaintRecord] { didSet { Store.save("records", records); SyncEngine.noteChange("rec", old: oldValue.map { SyncKeys.rec($0) }, new: records.map { SyncKeys.rec($0) }) } }
    @Published var dtcLog: [DtcSeen] { didSet { Store.save("dtclog", dtcLog) } }

    init() {
        let v: Vehicle = Store.load("vehicle") ?? Vehicle()
        vehicle = v
        trips = Store.load("trips") ?? []
        fuel = Store.load("fuel") ?? []
        dtcLog = Store.load("dtclog") ?? []
        maint = Store.load("maint") ?? []
        records = Store.load("records") ?? []
        Units.miles = v.miles
    }

    /// Folder of the active vehicle (the first vehicle uses the Documents root).
    nonisolated static var dir: URL { Garage.dir(Garage.activeId) }

    nonisolated static func saveRoot<T: Encodable>(_ name: String, _ v: T) {
        if let d = try? JSONEncoder().encode(v) { try? d.write(to: Garage.root.appendingPathComponent(name + ".json"), options: .atomic) }
    }
    nonisolated static func loadRoot<T: Decodable>(_ name: String) -> T? {
        guard let d = try? Data(contentsOf: Garage.root.appendingPathComponent(name + ".json")) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    /// Loads the drives, fill-ups and service data of the vehicle that is now active in the garage.
    func reloadForActiveVehicle() {
        SyncEngine.mute = true; defer { SyncEngine.mute = false }   // switching car is not a deletion for phone sync
        let v: Vehicle = Store.load("vehicle") ?? Vehicle()
        vehicle = v
        trips = Store.load("trips") ?? []
        fuel = Store.load("fuel") ?? []
        dtcLog = Store.load("dtclog") ?? []
        maint = Store.load("maint") ?? []
        records = Store.load("records") ?? []
        Units.miles = v.miles
    }

    nonisolated static func save<T: Encodable>(_ name: String, _ v: T) {
        if let d = try? JSONEncoder().encode(v) { try? d.write(to: dir.appendingPathComponent(name + ".json"), options: .atomic) }
    }

    nonisolated static func load<T: Decodable>(_ name: String) -> T? {
        guard let d = try? Data(contentsOf: dir.appendingPathComponent(name + ".json")) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    /// Remember when each fault code was seen (one entry per code per day).
    func logCodes(_ codes: [String]) {
        let day = Date().text("yyyy-MM-dd")
        for c in codes where !dtcLog.contains(where: { $0.code == c && $0.date.text("yyyy-MM-dd") == day }) { dtcLog.insert(DtcSeen(code: c, date: Date()), at: 0) }
        if dtcLog.count > 300 { dtcLog = Array(dtcLog.prefix(300)) }
    }

    func loadDefaultService() {
        maint = Maint.defaults.map { MaintItem(name: $0.0, intervalKm: $0.1, intervalDays: $0.2, lastKm: vehicle.odoKm, lastDate: Date()) }
    }

    func dueList() -> [DueInfo] {
        let odo = vehicle.odoKm
        return maint.map { it in
            let k: Double? = it.intervalKm > 0 ? it.lastKm + it.intervalKm - odo : nil
            let d: Int? = it.intervalDays > 0 ? Calendar.current.dateComponents([.day], from: Date(), to: Calendar.current.date(byAdding: .day, value: it.intervalDays, to: it.lastDate) ?? Date()).day : nil
            return DueInfo(item: it, kmLeft: k, daysLeft: d)
        }.sorted { a, b in
            func r(_ x: DueInfo) -> Double { min(x.kmLeft.map { $0 / max(x.item.intervalKm, 1) } ?? 9, x.daysLeft.map { Double($0) / Double(max(x.item.intervalDays, 1)) } ?? 9) }
            return r(a) < r(b)
        }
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

    /// After a new full-tank fill-up, compares the litres really put in with what the app measured on the drives since
    /// the previous full tank and updates the fuel correction factor (on by default, like the Android app).
    func autoCalibrate() {
        guard UserDefaults.standard.object(forKey: "autoCal") as? Bool ?? true else { return }
        let fulls = fuel.filter { $0.full && $0.gas != true }.sorted { $0.date < $1.date }
        guard fulls.count >= 2 else { return }
        let last = fulls[fulls.count - 1], prev = fulls[fulls.count - 2]
        let real = fuel.filter { $0.gas != true && $0.date > prev.date && $0.date <= last.date }.reduce(0) { $0 + $1.litres }
        let app = trips.filter { $0.start >= prev.date && $0.start < last.date }.reduce(0) { $0 + $1.fuelL }
        guard app > 2, real > 2 else { return }
        let f = min(3, max(0.3, real / app * vehicle.fuelCorr))
        // move gently towards the new value so one odd fill-up does not swing it
        let nv = vehicle.fuelCorr * 0.5 + f * 0.5
        vehicle.fuelCorr = (nv * 1000).rounded() / 1000
    }

    /// Distance and litres between consecutive full tanks give the real economy.
    func fuelEconomy() -> Double? {
        // petrol/diesel fill-ups only (gas fill-ups are in kg and tracked separately), full-to-full, honouring "missed fill-up"
        let e = FuelStats.infos(fuel.filter { $0.gas != true }, [], 0).compactMap { $0.econ }
        return e.isEmpty ? nil : e.reduce(0, +) / Double(e.count)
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
