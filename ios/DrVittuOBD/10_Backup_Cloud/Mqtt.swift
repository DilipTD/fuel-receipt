// ═══════════════════════════════════════════════════════════
// FILE: Mqtt.swift
// WHAT: MQTT bridge to Home Assistant: sends live values and discovery messages.
// DEBUG: MqttBridge publishes; MqttSettingsSection is the settings UI. Not connecting? check
//        host/port and MqttConn state.
// ═══════════════════════════════════════════════════════════

import Foundation
import Network
import SwiftUI
import CoreLocation
import UIKit

/// Minimal MQTT 3.1.1 client over NWConnection (plain or TLS). QoS 0 only.
final class MqttConn: @unchecked Sendable {
    private let c: NWConnection
    private let lock = NSLock()
    private var buf = Data()
    private(set) var closed = false
    var lastWrite = Date()

    init(host: String, port: Int, tls: Bool) {
        let params: NWParameters = tls ? .tls : .tcp
        c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: UInt16(clamping: port)) ?? 1883, using: params)
    }

    func open() async throws {
        let once = Once()
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            c.stateUpdateHandler = { [weak self] st in
                switch st {
                case .ready: if once.fire() { k.resume() }; self?.receiveLoop()
                case .failed(let e): if once.fire() { k.resume(throwing: e) }; self?.markClosed()
                case .cancelled: if once.fire() { k.resume(throwing: URLError(.cancelled)) }; self?.markClosed()
                case .waiting(let e): if once.fire() { k.resume(throwing: e); self?.c.cancel() }
                default: break
                }
            }
            c.start(queue: .global(qos: .utility))
        }
    }

    private func markClosed() { lock.lock(); closed = true; lock.unlock() }

    private func receiveLoop() {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, fin, err in
            guard let self else { return }
            if let d = data, !d.isEmpty { self.lock.lock(); self.buf.append(d); self.lock.unlock() }
            if err != nil || fin { self.markClosed() } else { self.receiveLoop() }
        }
    }

    func send(_ d: Data) async throws {
        if closed { throw URLError(.networkConnectionLost) }
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            c.send(content: d, completion: .contentProcessed { e in if let e { k.resume(throwing: e) } else { k.resume() } })
        }
        lastWrite = Date()
    }

    func close() { c.cancel(); markClosed() }

    /// Next complete packet from the buffer, if any.
    func take() -> (type: UInt8, flags: UInt8, body: Data)? {
        lock.lock(); defer { lock.unlock() }
        guard buf.count >= 2 else { return nil }
        let b = [UInt8](buf)
        var mult = 1, len = 0, i = 1
        while true {
            if i >= b.count { return nil }
            let x = Int(b[i]); len += (x & 127) * mult; i += 1
            if x & 128 == 0 { break }
            mult *= 128; if mult > 128 * 128 * 128 { buf.removeAll(); return nil }
        }
        guard b.count >= i + len else { return nil }
        let body = Data(b[i..<(i + len)])
        buf.removeSubrange(0..<(i + len))
        return (b[0] >> 4, b[0] & 0x0F, body)
    }

    // MARK: packets
    static func str(_ s: String) -> Data { let u = Array(s.utf8); return Data([UInt8(u.count >> 8), UInt8(u.count & 255)] + u) }
    static func packet(_ head: UInt8, _ body: Data) -> Data {
        var out = Data([head]); var n = body.count
        repeat { var x = UInt8(n % 128); n /= 128; if n > 0 { x |= 128 }; out.append(x) } while n > 0
        out.append(body); return out
    }

    func connect(clientId: String, user: String, pass: String, will: String) async -> String? {
        var flags: UInt8 = 0x02 | 0x04 | 0x20
        if !user.isEmpty { flags |= 0x80 }
        if !user.isEmpty && !pass.isEmpty { flags |= 0x40 }
        var body = Data([0, 4, 0x4D, 0x51, 0x54, 0x54, 4, flags, 0, 60])
        body += Self.str(clientId) + Self.str(will) + Self.str("offline")
        if !user.isEmpty { body += Self.str(user) }
        if !user.isEmpty && !pass.isEmpty { body += Self.str(pass) }
        do { try await send(Self.packet(0x10, body)) } catch { return error.localizedDescription }
        for _ in 0..<80 {
            if let p = take() {
                if p.type == 2, p.body.count >= 2 { return p.body[p.body.startIndex + 1] == 0 ? nil : "Broker refused (code \(p.body[p.body.startIndex + 1]))" }
            }
            if closed { return "Connection closed" }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return "No answer from broker"
    }

    func publish(_ topic: String, _ text: String, retain: Bool = false) async throws {
        try await send(Self.packet(0x30 | (retain ? 1 : 0), Self.str(topic) + Data(text.utf8)))
    }
    func subscribe(_ topic: String) async throws {
        try await send(Self.packet(0x82, Data([0, 1]) + Self.str(topic) + Data([0])))
    }
    func ping() async throws { try await send(Data([0xC0, 0])) }

    /// Drain incoming PUBLISH packets.
    func poll() -> [(String, String)] {
        var out: [(String, String)] = []
        while let p = take() {
            guard p.type == 3, p.body.count >= 2 else { continue }
            let b = [UInt8](p.body); let tl = Int(b[0]) << 8 | Int(b[1])
            guard b.count >= 2 + tl else { continue }
            var off = 2 + tl; if (p.flags >> 1) & 3 > 0 { off += 2 }
            guard off <= b.count else { continue }
            out.append((String(decoding: b[2..<(2 + tl)], as: UTF8.self), String(decoding: b[off...], as: UTF8.self)))
        }
        return out
    }
}

enum MqttPrefs {
    private static let d = UserDefaults.standard
    static var on: Bool { get { d.bool(forKey: "mqttOn") } set { d.set(newValue, forKey: "mqttOn") } }
    static var host: String { get { d.string(forKey: "mqttHost") ?? "" } set { d.set(newValue, forKey: "mqttHost") } }
    static var port: Int { get { d.object(forKey: "mqttPort") as? Int ?? 1883 } set { d.set(newValue, forKey: "mqttPort") } }
    static var tls: Bool { get { d.bool(forKey: "mqttTls") } set { d.set(newValue, forKey: "mqttTls") } }
    static var user: String { get { d.string(forKey: "mqttUser") ?? "" } set { d.set(newValue, forKey: "mqttUser") } }
    static var pass: String { get { d.string(forKey: "mqttPass") ?? "" } set { d.set(newValue, forKey: "mqttPass") } }
    static var base: String { get { d.string(forKey: "mqttBase") ?? "carobd" } set { d.set(newValue, forKey: "mqttBase") } }
    static var sec: Int { get { d.object(forKey: "mqttSec") as? Int ?? 5 } set { d.set(newValue, forKey: "mqttSec") } }
    static var haDisc: Bool { get { d.object(forKey: "mqttHaDisc") as? Bool ?? true } set { d.set(newValue, forKey: "mqttHaDisc") } }
    static var remoteV: Int64 { get { Int64(d.string(forKey: "mqttRemoteV") ?? "0") ?? 0 } set { d.set(String(newValue), forKey: "mqttRemoteV") } }
}

/// Publishes the car's live data and history to an MQTT broker and applies settings sent from the web dashboard.
@MainActor
final class MqttBridge: ObservableObject {
    static let shared = MqttBridge()
    @Published var status = "Off"
    @Published var sent = 0

    private weak var obd: OBDManager?
    private weak var store: Store?
    private weak var rec: Recorder?
    private var task: Task<Void, Never>?
    private var reconnect = false
    private var sigs: [String: String] = [:]

    func attach(obd: OBDManager, store: Store, rec: Recorder) {
        self.obd = obd; self.store = store; self.rec = rec
        if MqttPrefs.on { start() }
    }

    func apply() { reconnect = true; if MqttPrefs.on { start() } else { status = "Off" } }

    private func start() { if task == nil { task = Task { [weak self] in await self?.loop() } } }

    var deviceId: String { "carobd_" + (UIDevice.current.identifierForVendor?.uuidString.prefix(8).lowercased() ?? "ios") }
    var root: String { (MqttPrefs.base.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")).isEmpty ? "carobd" : MqttPrefs.base.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))) + "/" + deviceId }

    private func newConn() -> MqttConn { MqttConn(host: MqttPrefs.host.trimmingCharacters(in: .whitespaces), port: MqttPrefs.port, tls: MqttPrefs.tls) }
    private func clientId() -> String { "carobd-ios-" + deviceId + "-" + String(Int.random(in: 100...999)) }

    func test(_ done: @escaping (String) -> Void) {
        guard !MqttPrefs.host.isEmpty else { done("Enter the broker address first"); return }
        Task {
            let c = newConn()
            do { try await c.open() } catch { done("Failed: \(error.localizedDescription)"); return }
            let e = await c.connect(clientId: clientId(), user: MqttPrefs.user, pass: MqttPrefs.pass, will: root + "/availability")
            if e == nil { try? await c.publish(root + "/test", "ok"); c.close(); done("Connected to \(MqttPrefs.host):\(MqttPrefs.port) ✓") } else { c.close(); done("Failed: \(e!)") }
        }
    }

    private func js(_ o: Any) -> String { (try? String(data: JSONSerialization.data(withJSONObject: o), encoding: .utf8)) ?? "{}" }
    private func f(_ v: Double?, _ d: Int = 0) -> String? { v.map { String(format: "%.\(d)f", $0) } }
    private func ms(_ d: Date) -> Int64 { Int64(d.timeIntervalSince1970 * 1000) }

    private func snapshot() -> [String: String] {
        guard let obd, let store else { return [:] }
        let v = obd.values; let veh = store.vehicle; let on = obd.connected
        var o: [String: String?] = [:]
        o["connected"] = on ? "ON" : "OFF"
        o["engine"] = on && obd.engineOn ? "ON" : "OFF"
        if on {
            o["speed"] = f(v[0x0D]); o["rpm"] = f(v[0x0C]); o["coolant"] = f(v[0x05]); o["intake_temp"] = f(v[0x0F]); o["ambient_temp"] = f(v[0x46])
            o["throttle"] = f(v[0x11] ?? v[0x45]); o["load"] = f(v[0x04]); o["fuel_level"] = f(v[0x2F])
            o["battery_voltage"] = f(obd.batteryV, 2); o["range"] = f(obd.rangeKm(store: store))
            if let r = FuelMath.rateLph(v, veh) {
                o["fuel_rate"] = f(r, 2)
                if let s = v[0x0D], r > 0.05 { o["economy"] = f(min(99, s / r), 1) }
            }
            o["mil"] = obd.milOn ? "ON" : "OFF"; o["dtc_count"] = String(obd.dtcs.count)
            o["overspeed"] = (v[0x0D] ?? 0) > Double(veh.speedAlert) ? "ON" : "OFF"
            let sc = CarHealth.score(CarHealth.items(obd, store)); if sc >= 0 { o["health_score"] = String(sc) }
        }
        if let r = rec, r.active { o["trip_distance"] = f(r.liveKm, 2) }
        if let t = store.trips.first { o["trip_economy"] = f(t.kmpl, 1); o["trip_score"] = String(t.driveScore) }
        if veh.odoKm > 0 { o["odometer"] = f(veh.odoKm, 1) }
        if let l = RoadAssist.shared.info?.limit { o["road_limit"] = String(l) }
        return o.compactMapValues { $0 }
    }

    private func putIfChanged(_ c: MqttConn, _ topic: String, _ s: String, retain: Bool) async throws {
        if sigs[topic] == s { return }
        sigs[topic] = s; try await c.publish(topic, s, retain: retain); sent += 1
    }

    private func settingsJson() -> String {
        guard let store else { return "{}" }
        let v = store.vehicle
        return js(["speedLimit": v.speedAlert, "fuelPrice": v.fuelPrice, "currency": v.currency, "name": v.name, "odo": Int(v.odoKm.rounded()),
                   "tank": v.tankL, "miles": v.miles, "coolantMax": v.coolantMax, "lowFuelPct": v.lowFuelPct, "fuelCorr": v.fuelCorr,
                   "autoStartKmh": v.autoStartKmh, "autoEndMin": v.autoEndMin, "mqttSec": MqttPrefs.sec, "v": MqttPrefs.remoteV] as [String: Any])
    }

    private func maintJson() -> String {
        guard let store else { return "{}" }
        let items: [[String: Any]] = store.dueList().map { d in
            var m: [String: Any] = ["id": d.item.id.uuidString, "n": d.item.name, "ikm": Int(d.item.intervalKm), "idays": d.item.intervalDays,
                                    "lkm": Int(d.item.lastKm.rounded()), "lt": ms(d.item.lastDate), "over": d.overdue, "soon": d.soon]
            if let k = d.kmLeft { m["km"] = Int(k.rounded()) }; if let k = d.daysLeft { m["days"] = k }
            return m
        }
        let rec: [[String: Any]] = store.records.prefix(40).map { ["n": $0.name, "t": ms($0.date), "odo": Int($0.odo.rounded()), "cost": $0.cost, "note": $0.note] }
        return js(["items": items, "records": rec])
    }

    private func tripsJson() -> String {
        guard let store else { return "[]" }
        func r2(_ x: Double) -> Double { (x * 100).rounded() / 100 }
        var arr: [[String: Any]] = []
        for t in store.trips.prefix(150) {
            var m: [String: Any] = [:]
            m["id"] = t.id.uuidString; m["start"] = ms(t.start); m["end"] = ms(t.end); m["km"] = r2(t.distanceKm); m["fuel"] = r2(t.fuelL)
            m["max"] = Int(t.maxSpeed.rounded()); m["idle"] = Int(t.idleS.rounded()); m["moving"] = Int(t.movingS.rounded()); m["score"] = t.driveScore
            let brakes: Int = (t.hardBrake ?? 0) + (t.suddenBrake ?? 0)
            m["brake"] = brakes; m["acc"] = t.rapidAcc ?? 0; m["over"] = t.overspeed ?? 0; m["corner"] = t.corner ?? 0
            m["rpm"] = Int(t.maxRpm ?? 0); m["cool"] = Int(t.maxCoolant ?? 0); m["overS"] = Int(t.overspeedS ?? 0)
            arr.append(m)
        }
        return js(arr)
    }

    private func fuelJson() -> String {
        guard let store else { return "[]" }
        return js(store.fuel.sorted { $0.date > $1.date }.prefix(120).map { ["t": ms($0.date), "odo": $0.odo, "qty": $0.litres, "cost": $0.cost, "full": $0.full, "station": $0.station] as [String: Any] })
    }

    private func healthJson() -> String {
        guard let obd, let store else { return "{}" }
        let it = CarHealth.items(obd, store)
        return js(["score": CarHealth.score(it), "items": it.map { ["n": $0.name, "s": $0.status, "d": $0.detail] as [String: Any] }] as [String: Any])
    }

    private static let ents: [HAEnt] = [
        HAEnt("sensor", "speed", "Speed", "km/h", "speed", "mdi:speedometer", "measurement", false, true),
        HAEnt("sensor", "rpm", "Engine speed", "rpm", nil, "mdi:engine", "measurement", false, true),
        HAEnt("sensor", "coolant", "Coolant temperature", "°C", "temperature", nil, "measurement", false, true),
        HAEnt("sensor", "intake_temp", "Intake air temperature", "°C", "temperature", nil, "measurement", false, true),
        HAEnt("sensor", "ambient_temp", "Ambient temperature", "°C", "temperature", nil, "measurement", false, true),
        HAEnt("sensor", "throttle", "Throttle", "%", nil, "mdi:car-cruise-control", "measurement", false, true),
        HAEnt("sensor", "load", "Engine load", "%", nil, "mdi:engine-outline", "measurement", false, true),
        HAEnt("sensor", "fuel_level", "Fuel level", "%", nil, "mdi:gas-station", "measurement", false, true),
        HAEnt("sensor", "battery_voltage", "Battery voltage", "V", "voltage", nil, "measurement", false, true),
        HAEnt("sensor", "range", "Range", "km", "distance", "mdi:map-marker-distance", "measurement", false, true),
        HAEnt("sensor", "trip_distance", "Trip distance", "km", "distance", "mdi:road-variant", "measurement", false, false),
        HAEnt("sensor", "economy", "Instant economy", "km/L", nil, "mdi:leaf", "measurement", false, true),
        HAEnt("sensor", "trip_economy", "Trip economy", "km/L", nil, "mdi:leaf", "measurement", false, false),
        HAEnt("sensor", "fuel_rate", "Fuel rate", "L/h", nil, "mdi:gas-station-outline", "measurement", false, true),
        HAEnt("sensor", "odometer", "Odometer", "km", "distance", "mdi:counter", "total_increasing", false, false),
        HAEnt("sensor", "trip_score", "Driving score", nil, nil, "mdi:steering", "measurement", false, false),
        HAEnt("sensor", "health_score", "Car health score", nil, nil, "mdi:car-wrench", "measurement", true, false),
        HAEnt("sensor", "dtc_count", "Fault codes", nil, nil, "mdi:alert-circle-outline", "measurement", true, false),
        HAEnt("sensor", "road_limit", "Road speed limit", "km/h", nil, "mdi:speed-limit", "measurement", false, true),
        HAEnt("binary_sensor", "engine", "Engine running", nil, "running", nil, nil, false, true),
        HAEnt("binary_sensor", "connected", "OBD adapter connected", nil, "connectivity", nil, nil, true, true),
        HAEnt("binary_sensor", "mil", "Check-engine lamp", nil, "problem", nil, nil, true, true),
        HAEnt("binary_sensor", "overspeed", "Over speed", nil, "problem", nil, nil, false, true),
    ]

    /// Free public brokers are shared by everyone: no Home Assistant discovery there.
    static var isPublicBroker: Bool { ["broker.emqx.io", "broker.hivemq.com", "test.mosquitto.org", "mqtt.eclipseprojects.io"].contains(MqttPrefs.host.trimmingCharacters(in: .whitespaces).lowercased()) }

    /// Home Assistant MQTT discovery, so the car shows up as a device with sensors.
    private func discovery(_ c: MqttConn) async throws {
        if MqttBridge.isPublicBroker || !MqttPrefs.haDisc { return }
        let id = deviceId, b = root, disc = "homeassistant"
        let dev: [String: Any] = ["identifiers": [id], "name": store?.vehicle.name ?? "Car", "manufacturer": "Dr. Vittu OBDII Pro", "model": "OBD-II vehicle", "sw_version": "iOS 1.0"]
        for e in MqttBridge.ents {
            var o: [String: Any] = ["name": e.name, "unique_id": "\(id)_\(e.key)", "object_id": "\(id)_\(e.key)", "has_entity_name": true,
                                    "state_topic": "\(b)/\(e.key)", "availability_topic": "\(b)/availability", "device": dev]
            if e.kind == "binary_sensor" { o["payload_on"] = "ON"; o["payload_off"] = "OFF" }
            if let u = e.unit { o["unit_of_measurement"] = u }; if let x = e.dc { o["device_class"] = x }; if let x = e.icon { o["icon"] = x }; if let x = e.sc { o["state_class"] = x }
            if e.diag { o["entity_category"] = "diagnostic" }
            if e.kind == "sensor" && e.expire { o["expire_after"] = 180 }
            try await c.publish("\(disc)/\(e.kind)/\(id)/\(e.key)/config", js(o), retain: true)
        }
        try await c.publish("\(disc)/device_tracker/\(id)/location/config", js(["name": "Location", "unique_id": "\(id)_location", "object_id": "\(id)_location", "has_entity_name": true,
            "json_attributes_topic": "\(b)/location", "availability_topic": "\(b)/availability", "source_type": "gps", "icon": "mdi:car", "device": dev] as [String: Any]), retain: true)
    }

    /// One summary per day for the last year (dashboard database tab).
    private func dailyJson() -> String {
        guard let store else { return "[]" }
        var days: [String: [Double]] = [:]
        let from = Date().addingTimeInterval(-365 * 86400)
        for t in store.trips where t.start > from {
            let k = t.start.text("yyyy-MM-dd")
            var a = days[k] ?? Array(repeating: 0, count: 6)
            a[0] += 1; a[1] += t.distanceKm; a[2] += t.fuelL; a[3] += t.fuelL * store.vehicle.fuelPrice; a[4] = max(a[4], t.maxSpeed); a[5] += t.idleS / 60
            days[k] = a
        }
        func r2(_ x: Double) -> Double { (x * 100).rounded() / 100 }
        return js(days.keys.sorted().map { k -> [String: Any] in let a = days[k]!; return ["d": k, "n": Int(a[0]), "km": r2(a[1]), "fuel": r2(a[2]), "cost": r2(a[3]), "max": Int(a[4].rounded()), "idle": Int(a[5].rounded())] })
    }

    /// Every OBD reading (name, value, unit) for the dashboard's OBD data table.
    private func pidsJson() -> String {
        guard let obd, obd.connected else { return "[]" }
        return js(Pids.all.compactMap { p -> [String: Any]? in
            guard let v = obd.values[p.id] else { return nil }
            return ["a": String(format: "01 %02X", p.id), "n": p.name, "v": String(format: "%.\(p.decimals)f", v), "u": p.unit]
        })
    }

    /// Fault codes seen recently, as the dashboard's alert list.
    private func alertsJson() -> String {
        guard let store else { return "[]" }
        return js(store.dtcLog.prefix(120).map { ["t": ms($0.date), "l": 2, "title": "Fault code \($0.code)", "text": DtcDb.describe($0.code)] as [String: Any] })
    }

    private func extras(_ c: MqttConn) async throws {
        let b = root
        try await putIfChanged(c, b + "/daily", dailyJson(), retain: true)
        try await putIfChanged(c, b + "/alerts", alertsJson(), retain: true)
        try await putIfChanged(c, b + "/trips", tripsJson(), retain: true)
        try await putIfChanged(c, b + "/settings", settingsJson(), retain: true)
        try await putIfChanged(c, b + "/maint", maintJson(), retain: true)
        try await putIfChanged(c, b + "/fuel", fuelJson(), retain: true)
        try await putIfChanged(c, b + "/health", healthJson(), retain: true)
        try await putIfChanged(c, b + "/config", js(["mqttSec": MqttPrefs.sec, "v": MqttPrefs.remoteV]), retain: true)
        try await c.publish(b + "/info", js(["name": store?.vehicle.name ?? "Car", "app": "iOS 1.0", "t": ms(Date())]), retain: true)
    }

    /// Settings the web dashboard may change; anything else is ignored.
    private func applyRemote(_ c: MqttConn, _ payload: String) async {
        guard let store, let o = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any] else { return }
        let v = (o["v"] as? NSNumber)?.int64Value ?? 0
        if v <= MqttPrefs.remoteV { return }
        MqttPrefs.remoteV = v
        var done: [String] = []
        func num(_ k: String) -> Double? { (o[k] as? NSNumber)?.doubleValue }
        if let x = num("speedLimit") { store.vehicle.speedAlert = Int(min(300, max(40, x))); done.append("speedLimit") }
        if let x = num("fuelPrice") { store.vehicle.fuelPrice = min(10000, max(0, x)); done.append("fuelPrice") }
        if let x = num("coolantMax") { store.vehicle.coolantMax = min(125, max(90, x)); done.append("coolantMax") }
        if let x = num("lowFuelPct") { store.vehicle.lowFuelPct = min(30, max(5, x)); done.append("lowFuelPct") }
        if let x = num("mqttSec") { MqttPrefs.sec = Int(min(60, max(1, x))); done.append("mqttSec") }
        if let s = o["currency"] as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty { store.vehicle.currency = String(s.prefix(4)); done.append("currency") }
        if let f = o["fuelAdd"] as? [String: Any], let q = (f["qty"] as? NSNumber)?.doubleValue, q > 0 {
            let t = (f["t"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) } ?? Date()
            store.fuel.insert(FuelLog(date: t, odo: (f["odo"] as? NSNumber)?.doubleValue ?? store.vehicle.odoKm, litres: q,
                                      cost: (f["cost"] as? NSNumber)?.doubleValue ?? 0, full: (f["full"] as? Bool) ?? true,
                                      station: String(((f["station"] as? String) ?? "").prefix(60))), at: 0)
            done.append("fuelAdd")
        }
        if let arr = o["maintDone"] as? [[String: Any]] {
            for m in arr {
                guard let id = m["id"] as? String, let i = store.maint.firstIndex(where: { $0.id.uuidString == id }) else { continue }
                var odo = (m["odo"] as? NSNumber)?.doubleValue ?? store.vehicle.odoKm; if odo <= 0 { odo = store.vehicle.odoKm }
                store.maint[i].lastKm = odo; store.maint[i].lastDate = Date()
                store.records.insert(MaintRecord(name: store.maint[i].name, date: Date(), odo: odo, cost: (m["cost"] as? NSNumber)?.doubleValue ?? 0,
                                                 note: String(((m["note"] as? String) ?? "").prefix(120))), at: 0)
                if odo > store.vehicle.odoKm { store.vehicle.odoKm = odo }
                done.append("maint:" + store.maint[i].name)
            }
        }
        for suffix in ["/settings", "/maint", "/fuel", "/config", "/trips"] { sigs[root + suffix] = nil }
        try? await c.publish(root + "/ack", js(["v": v, "ok": true, "n": done.count, "applied": done, "t": ms(Date())] as [String: Any]), retain: true)
    }

    private func loop() async {
        var conn: MqttConn?; var backoff: UInt64 = 3
        var last: [String: String] = [:]; var lastT: [String: Date] = [:]
        var lastLoc = ""; var lastLocT = Date.distantPast; var extraAt = Date.distantPast; var pidsAt = Date.distantPast
        while !Task.isCancelled {
            // zero power: nothing to send while no OBD adapter is connected – close the link and just wait
            if MqttPrefs.on, let o = obd, !o.connected {
                if let c = conn { try? await c.publish(root + "/availability", "offline", retain: true); c.close(); conn = nil }
                status = "Paused – no OBD adapter"
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                continue
            }
            let on = MqttPrefs.on && !MqttPrefs.host.trimmingCharacters(in: .whitespaces).isEmpty
            if reconnect || !on {
                reconnect = false
                if let c = conn { try? await c.publish(root + "/availability", "offline", retain: true); c.close(); conn = nil }
                if !on { status = MqttPrefs.on ? "Enter the broker address" : "Off"; if !MqttPrefs.on { task = nil; return }; try? await Task.sleep(nanoseconds: 2_000_000_000); continue }
            }
            do {
                if conn == nil {
                    status = "Connecting to \(MqttPrefs.host)…"
                    let c = newConn()
                    do { try await c.open() } catch { throw MqttErr.msg(error.localizedDescription) }
                    if let e = await c.connect(clientId: clientId(), user: MqttPrefs.user, pass: MqttPrefs.pass, will: root + "/availability") { c.close(); throw MqttErr.msg(e) }
                    try await c.subscribe(root + "/set")
                    try await discovery(c)
                    try await c.publish(root + "/availability", "online", retain: true)
                    conn = c; backoff = 3; last = [:]; lastT = [:]; sigs = [:]; lastLoc = ""; extraAt = .distantPast
                }
                guard let c = conn else { continue }
                if c.closed { throw MqttErr.msg("Connection lost") }
                let now = Date()
                if now.timeIntervalSince(extraAt) > 30 { extraAt = now; try await extras(c) }
                if now.timeIntervalSince(pidsAt) >= 3 { pidsAt = now; try await putIfChanged(c, root + "/pids", pidsJson(), retain: false) }
                for (k, v) in snapshot() where last[k] != v || now.timeIntervalSince(lastT[k] ?? .distantPast) > 60 {
                    try await c.publish(root + "/" + k, v); last[k] = v; lastT[k] = now; sent += 1
                }
                if let l = rec?.lastLocation, now.timeIntervalSince(l.timestamp) < 120 {
                    let key = String(format: "%.4f,%.4f", l.coordinate.latitude, l.coordinate.longitude)
                    if key != lastLoc || now.timeIntervalSince(lastLocT) > 60 {
                        try await c.publish(root + "/location", js(["latitude": l.coordinate.latitude, "longitude": l.coordinate.longitude, "gps_accuracy": l.horizontalAccuracy,
                                                                   "speed": Int(max(0, l.speed) * 3.6), "t": ms(now), "parked": !(obd?.connected ?? false)] as [String: Any]), retain: true)
                        lastLoc = key; lastLocT = now; sent += 1
                    }
                }
                if now.timeIntervalSince(c.lastWrite) > 30 { try await c.ping() }
                for (_, p) in c.poll() { await applyRemote(c, p) }
                status = "Connected to \(MqttPrefs.host):\(MqttPrefs.port)"
                try? await Task.sleep(nanoseconds: UInt64(max(1, min(60, MqttPrefs.sec))) * 1_000_000_000)
            } catch {
                let m: String = { if case MqttErr.msg(let s) = error { return s }; return error.localizedDescription }()
                status = "Error: \(m) – retrying"
                conn?.close(); conn = nil
                try? await Task.sleep(nanoseconds: backoff * 1_000_000_000); backoff = min(backoff * 2, 60)
            }
        }
        task = nil
    }
}

enum MqttErr: Error { case msg(String) }

struct MqttSettingsSection: View {
    @ObservedObject private var m = MqttBridge.shared
    @State private var on = MqttPrefs.on
    @State private var host = MqttPrefs.host
    @State private var port = String(MqttPrefs.port)
    @State private var tls = MqttPrefs.tls
    @State private var user = MqttPrefs.user
    @State private var pass = MqttPrefs.pass
    @State private var base = MqttPrefs.base
    @State private var sec = MqttPrefs.sec
    @State private var ha = MqttPrefs.haDisc
    @State private var result = ""

    var body: some View {
        Section {
            Toggle("Send data to web dashboard", isOn: $on).onChange(of: on) { _, _ in save() }
            TextField("Broker address", text: $host).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit { save() }
            HStack { Text("Port"); Spacer(); TextField("1883", text: $port).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(maxWidth: 90).onSubmit { save() } }
            Toggle("Use TLS", isOn: $tls).onChange(of: tls) { _, _ in save() }
            TextField("Username", text: $user).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit { save() }
            SecureField("Password", text: $pass).onSubmit { save() }
            TextField("Topic prefix", text: $base).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit { save() }
            Stepper("Update every \(sec) s", value: $sec, in: 1...60).onChange(of: sec) { _, _ in save() }
            Toggle("Home Assistant discovery", isOn: $ha).onChange(of: ha) { _, _ in save() }
            HStack { Text("Topic"); Spacer(); Text(m.root.loc).font(.system(size: 12)).foregroundColor(.secondary).textSelection(.enabled) }
            HStack { Text("Status"); Spacer(); Text(m.status.loc).font(.system(size: 13)).foregroundColor(.secondary).multilineTextAlignment(.trailing) }
            Button("Save & test connection") { save(); m.test { r in Task { @MainActor in result = r } } }
            if !result.isEmpty { Text(result.loc).font(.footnote).foregroundColor(.secondary) }
        } header: { Text("Web dashboard (MQTT)") } footer: { Text("Publishes live readings, drives, fill-ups, service and location to your MQTT broker, and applies settings changed from the dashboard. Free public brokers are shared by everyone, so keep the topic prefix secret.") }
    }

    private func save() {
        MqttPrefs.on = on; MqttPrefs.host = host; MqttPrefs.port = Int(port) ?? 1883; MqttPrefs.tls = tls
        MqttPrefs.user = user; MqttPrefs.pass = pass; MqttPrefs.base = base; MqttPrefs.sec = sec; MqttPrefs.haDisc = ha
        m.apply()
    }
}

struct HAEnt {
    let kind: String, key: String, name: String, unit: String?, dc: String?, icon: String?, sc: String?, diag: Bool, expire: Bool
    init(_ kind: String, _ key: String, _ name: String, _ unit: String?, _ dc: String?, _ icon: String?, _ sc: String?, _ diag: Bool, _ expire: Bool) {
        self.kind = kind; self.key = key; self.name = name; self.unit = unit; self.dc = dc; self.icon = icon; self.sc = sc; self.diag = diag; self.expire = expire
    }
}

/// Thread-safe "only the first call wins" flag.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func fire() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
}
