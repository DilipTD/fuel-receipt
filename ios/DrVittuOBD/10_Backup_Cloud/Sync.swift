// ═══════════════════════════════════════════════════════════
// FILE: Sync.swift
// WHAT: Phone-to-phone sync (iPhone ⇄ Android) through an MQTT broker. Every record (drive with its route, fill-up,
//        service record, service item, car profile, odometer) is one retained, AES-GCM encrypted message under a topic
//        derived from a shared sync key. The Android app (Sync.kt) uses exactly the same topics and message format.
// DEBUG: SyncEngine.shared runs the loop; SyncKeys builds the record keys (must stay identical to Android); SyncCrypto
//        does the encryption; SyncSettingsSection (SyncUI.swift) is the settings page. Nothing arrives? check that both
//        phones show the same key and broker, and look at SyncEngine.status.
// ═══════════════════════════════════════════════════════════

import Foundation
import CryptoKit
import CommonCrypto
import SwiftUI

// MARK: - Settings stored on the phone

/// Sync settings (UserDefaults).
enum SyncPrefs {
    static let d = UserDefaults.standard                                                   // shared defaults store
    static var on: Bool { get { d.bool(forKey: "syncOn") } set { d.set(newValue, forKey: "syncOn") } }   // sync switched on
    static var key: String { get { d.string(forKey: "syncKey") ?? "" } set { d.set(newValue, forKey: "syncKey") } }   // shared secret key
    static var host: String { get { d.string(forKey: "syncHost") ?? "broker.emqx.io" } set { d.set(newValue, forKey: "syncHost") } }   // broker address
    static var port: Int { get { d.object(forKey: "syncPort") as? Int ?? 8883 } set { d.set(newValue, forKey: "syncPort") } }   // broker port
    static var tls: Bool { get { d.object(forKey: "syncTls") as? Bool ?? true } set { d.set(newValue, forKey: "syncTls") } }   // encrypted connection
    static var user: String { get { d.string(forKey: "syncUser") ?? "" } set { d.set(newValue, forKey: "syncUser") } }   // broker user
    static var pass: String { get { d.string(forKey: "syncPass") ?? "" } set { d.set(newValue, forKey: "syncPass") } }   // broker password
    static var vehU: Double { get { d.double(forKey: "syncVehU") } set { d.set(newValue, forKey: "syncVehU") } }   // time of the last car-profile change
    static var lastT: Double { get { d.double(forKey: "syncLastT") } set { d.set(newValue, forKey: "syncLastT") } }   // last successful sync round
    /// Random id of this phone so it ignores its own messages.
    static var dev: String {
        if let s = d.string(forKey: "syncDev"), s.count >= 8 { return s }
        let s = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12))
        d.set(s, forKey: "syncDev"); return s
    }
    /// Map "kind/key" → signature for everything already sent or received.
    static var pushed: [String: String] {
        get { (d.string(forKey: "syncPushed")?.data(using: .utf8)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:] }
        set { if let x = try? JSONEncoder().encode(newValue) { d.set(String(decoding: x, as: UTF8.self), forKey: "syncPushed") } }
    }
    /// Map "kind/key" → 0 (deleted here, still to announce) or 1 (known everywhere).
    static var tombs: [String: Int] {
        get { (d.string(forKey: "syncTombs")?.data(using: .utf8)).flatMap { try? JSONDecoder().decode([String: Int].self, from: $0) } ?? [:] }
        set { if let x = try? JSONEncoder().encode(newValue) { d.set(String(decoding: x, as: UTF8.self), forKey: "syncTombs") } }
    }
}

// MARK: - Keys and encryption

/// Key text helpers and AES-GCM encryption (same maths as the Android app).
enum SyncCrypto {
    /// Letters and numbers only, upper case.
    static func norm(_ k: String) -> String { String(k.filter { $0.isLetter || $0.isNumber }).uppercased() }
    /// XXXX-XXXX-XXXX-XXXX style.
    static func pretty(_ k: String) -> String {
        let n = Array(norm(k)); return stride(from: 0, to: n.count, by: 4).map { String(n[$0..<min($0 + 4, n.count)]) }.joined(separator: "-")
    }
    /// New random key (16 characters, no look-alike letters).
    static func newKey() -> String {
        let a = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
        return pretty(String((0..<16).map { _ in a.randomElement()! }))
    }
    /// Topic root derived from the key (the key itself never leaves the phone).
    static func root(_ key: String) -> String {
        let h = SHA256.hash(data: Data(norm(key).utf8)).map { String(format: "%02x", $0) }.joined()
        return "carobd-sync/" + h.prefix(16)
    }
    private static var cacheFor = ""                 // key the cached AES key belongs to
    private static var cacheKey: SymmetricKey?       // derived AES key
    /// PBKDF2-HMAC-SHA256, 10000 rounds, like the Android app.
    private static func aes() -> SymmetricKey {
        let n = norm(SyncPrefs.key)
        if n == cacheFor, let k = cacheKey { return k }
        let salt = Array("carobd-sync-v1".utf8)
        var out = [UInt8](repeating: 0, count: 32)
        _ = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), n, n.utf8.count, salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 10000, &out, 32)
        let k = SymmetricKey(data: Data(out)); cacheFor = n; cacheKey = k; return k
    }
    /// Encrypts text → base64 of nonce + ciphertext + tag.
    static func enc(_ s: String) -> String? {
        guard let box = try? AES.GCM.seal(Data(s.utf8), using: aes()), let c = box.combined else { return nil }
        return c.base64EncodedString()
    }
    /// Decrypts; nil when the key is wrong or the data is damaged.
    static func dec(_ b64: String) -> String? {
        guard let d = Data(base64Encoded: b64.trimmingCharacters(in: .whitespacesAndNewlines)), let box = try? AES.GCM.SealedBox(combined: d),
              let p = try? AES.GCM.open(box, using: aes()) else { return nil }
        return String(data: p, encoding: .utf8)
    }
}

// MARK: - Record keys (must match Sync.kt)

/// Identity of each record, the same on both phones.
enum SyncKeys {
    static func slug(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }.prefix(16)) }   // name without spaces/symbols
    static func trip(_ t: Trip) -> String { String(Int(t.start.timeIntervalSince1970)) }                                    // start time in seconds
    static func fuel(_ f: FuelLog) -> String { "\(Int(f.date.timeIntervalSince1970))-\(Int((f.litres * 100).rounded()))-\(f.gas == true ? 1 : 0)" }   // time-litres-gas
    static func rec(_ r: MaintRecord) -> String { "\(Int(r.date.timeIntervalSince1970))-\(slug(r.name))" }                   // time-name
}

// MARK: - Engine

/// Runs the sync: connects, reads what the other phone sent, sends what is new here.
@MainActor
final class SyncEngine: ObservableObject {
    static let shared = SyncEngine()                       // the one engine
    @Published var status = "Off"                          // text shown on the settings page
    @Published var sent = 0                                // messages sent this session
    @Published var got = 0                                 // messages received this session
    private var task: Task<Void, Never>?                   // the running loop
    private var reconnect = false                          // settings changed: reconnect
    private var dirty = true                               // something new here: send soon
    /// While true, changes made to the stores are not announced as deletions (restore, import, vehicle switch, applying remote data).
    static var mute = false

    /// Starts the loop once (it stays idle while sync is off).
    func start() { if task == nil { task = Task { await self.loop() } } }
    /// Settings changed.
    func apply() { reconnect = true; dirty = true; start() }
    /// Forget what was sent so every record goes out again (the other phone is asked to do the same).
    func resendAll() { SyncPrefs.pushed = [:]; reconnect = true; dirty = true; start() }
    /// New data here (drive saved, fill-up added): send it soon.
    func kick() { dirty = true }

    /// Called by the stores after every change; finds records that disappeared and announces them to the other phone.
    static func noteChange(_ kind: String, old: [String], new: [String]) {
        shared.kick()
        if mute { return }
        let gone = Set(old).subtracting(new); if gone.isEmpty { return }
        var p = SyncPrefs.pushed, t = SyncPrefs.tombs
        for k in gone where p["\(kind)/\(k)"] != nil { p.removeValue(forKey: "\(kind)/\(k)"); t["\(kind)/\(k)"] = 0 }
        SyncPrefs.pushed = p; SyncPrefs.tombs = t
    }

    // MARK: building messages

    /// Wire envelope, encrypted.
    private func env(_ del: Bool, _ d: [String: Any]?) -> String? {
        var o: [String: Any] = ["u": Int64(Date().timeIntervalSince1970 * 1000), "from": SyncPrefs.dev, "del": del]
        if let d { o["d"] = d }
        guard JSONSerialization.isValidJSONObject(o), let js = try? JSONSerialization.data(withJSONObject: o), let s = String(data: js, encoding: .utf8) else { return nil }
        return SyncCrypto.enc(s)
    }
    private func ms(_ d: Date) -> Int64 { Int64((d.timeIntervalSince1970 * 1000).rounded()) }          // Date → milliseconds
    private func r5(_ v: Double) -> Double { (v * 100000).rounded() / 100000 }                           // 5 decimals
    private func num(_ a: Any?) -> Double { (a as? NSNumber)?.doubleValue ?? 0 }                         // any JSON number → Double
    private func nn(_ v: Double?) -> Any { if let v { return v }; return NSNull() }                       // optional number → JSON number or null
    private func has(_ d: [String: Any], _ k: String) -> Bool { d[k] != nil && !(d[k] is NSNull) }       // key present and not null
    private func vehSig(_ v: Vehicle) -> String { String(format: "%.2f|%.2f|%.3f|%.2f|%ld", v.tankL, v.fuelPrice, v.fuelCorr, v.ratedKmpl, v.speedAlert) + "|" + v.name + "|" + String(v.dispL) }   // car profile signature

    /// One drive as a message (route thinned to about 300 points, only for the last 120 days).
    private func tripPayload(_ t: Trip, _ store: Store) -> [String: Any] {
        var d: [String: Any] = [
            "start": ms(t.start), "end": ms(t.end), "dist": t.distanceKm, "fuel": t.fuelL, "idle": t.idleS, "idleFuel": t.idleFuel ?? 0, "moving": t.movingS,
            "maxSpd": t.maxSpeed, "maxRpm": t.maxRpm ?? 0, "maxCool": t.maxCoolant ?? 0, "fs": t.fuelStartPct ?? -1, "fe": t.fuelEndPct ?? -1, "odo": t.odoStart,
            "ra": t.rapidAcc ?? 0, "hb": t.hardBrake ?? 0, "sb": t.suddenBrake ?? 0, "co": t.corner ?? 0, "os": t.overspeed ?? 0, "osS": t.overspeedS ?? 0,
            "or": t.overRev ?? 0, "cr": t.coldRev ?? 0, "li": t.longIdle ?? 0, "b100": t.best0100 ?? 0, "price": t.fuelPrice ?? 0, "co2": t.co2PerUnit ?? 2.31,
            "name": t.name ?? "", "fav": t.fav ?? false, "note": t.note ?? "", "tags": (t.tags ?? []).joined(separator: ","), "excl": t.excluded ?? false]
        if Date().timeIntervalSince(t.start) < 120 * 86400 {
            let pts = store.track(t.id).filter { $0.lat != 0 || $0.lon != 0 }
            let step = max(1, Int((Double(pts.count) / 300).rounded(.up))); var a: [[Any]] = []
            func add(_ p: TrackPoint) {
                a.append([Int64(p.t * 1000), r5(p.lat), r5(p.lon), (p.speed * 10).rounded() / 10, Int(p.rpm.rounded()), nn(p.pids?["FFA1"]), nn(p.gps)])
            }
            var i = 0; while i < pts.count { add(pts[i]); i += step }
            if let l = pts.last, (pts.count - 1) % step != 0 { add(l) }
            d["trk"] = a
        }
        return d
    }

    /// Sends everything that is new on this phone, and the deletions.
    private func pushAll(_ cl: MqttConn, _ topic: String) async throws {
        let store = Store.shared; let v = store.vehicle
        var pushed = SyncPrefs.pushed; let tombs = SyncPrefs.tombs
        func send(_ kind: String, _ key: String, _ d: [String: Any], _ sig: String = "") async throws {
            guard let m = env(false, d) else { return }
            try await cl.publish("\(topic)/\(kind)/\(key)", m, retain: true); pushed["\(kind)/\(key)"] = sig; SyncPrefs.pushed = pushed; sent += 1
        }
        for t in store.trips.prefix(300) {
            let k = "trip/\(SyncKeys.trip(t))"; if pushed[k] != nil || tombs[k] != nil { continue }
            try await send("trip", SyncKeys.trip(t), tripPayload(t, store))
        }
        for f in store.fuel {
            let k = "fuel/\(SyncKeys.fuel(f))"; if pushed[k] != nil || tombs[k] != nil { continue }
            var note = f.note ?? ""; if f.missed == true { note = (note + " [missed]").trimmingCharacters(in: .whitespaces) }
            var d: [String: Any] = ["t": ms(f.date), "odo": f.odo, "qty": f.litres, "cost": f.cost, "full": f.full, "note": note, "station": f.station, "gas": f.gas == true]
            if let la = f.lat, let lo = f.lon { d["lat"] = la; d["lon"] = lo }
            try await send("fuel", SyncKeys.fuel(f), d)
        }
        for r in store.records {
            let k = "rec/\(SyncKeys.rec(r))"; if pushed[k] != nil || tombs[k] != nil { continue }
            try await send("rec", SyncKeys.rec(r), ["name": r.name, "t": ms(r.date), "odo": r.odo, "cost": r.cost, "note": r.note])
        }
        for m in store.maint {
            let key = SyncKeys.slug(m.name); let sig = "\(m.intervalKm)|\(m.intervalDays)|\(m.lastKm)|\(ms(m.lastDate))"
            if key.isEmpty || pushed["maint/\(key)"] == sig { continue }
            try await send("maint", key, ["name": m.name, "ikm": m.intervalKm, "idays": m.intervalDays, "lkm": m.lastKm, "lt": ms(m.lastDate)], sig)
        }
        let vs = vehSig(v)
        if pushed["veh/p"] != vs {
            try await send("veh", "p", ["tank": v.tankL, "price": v.fuelPrice, "corr": v.fuelCorr, "rated": v.ratedKmpl, "spd": v.speedAlert, "name": v.name, "disp": v.dispL, "fuel": v.fuelType], vs)
            SyncPrefs.vehU = Date().timeIntervalSince1970 * 1000
        }
        let os = String(Int(v.odoKm.rounded()))
        if pushed["odo/o"] != os && v.odoKm > 0 { try await send("odo", "o", ["odo": v.odoKm], os) }
        // deletions
        var tb = SyncPrefs.tombs
        for (k, st) in tb where st == 0 {
            guard let m = env(true, nil) else { continue }
            try await cl.publish("\(topic)/\(k)", m, retain: true); tb[k] = 1; SyncPrefs.tombs = tb; sent += 1
        }
    }

    // MARK: receiving

    /// One message from the broker.
    private func handle(_ topic: String, _ payload: String, _ root: String) {
        guard topic.hasPrefix(root + "/") else { return }
        let rel = String(topic.dropFirst(root.count + 1)); let parts = rel.split(separator: "/", maxSplits: 1).map(String.init)
        if parts.count == 2, parts[0] == "_hello" {                // a fresh phone asks for everything again
            if parts[1] != SyncPrefs.dev { SyncPrefs.pushed = [:]; dirty = true }
            return
        }
        guard parts.count == 2, !parts[0].hasPrefix("_") else { return }
        guard let plain = SyncCrypto.dec(payload), let j = (try? JSONSerialization.jsonObject(with: Data(plain.utf8))) as? [String: Any] else { return }
        if (j["from"] as? String) == SyncPrefs.dev { return }
        got += 1
        SyncEngine.mute = true; defer { SyncEngine.mute = false }
        if (j["del"] as? Bool) == true { applyDelete(parts[0], parts[1]) }
        else if let d = j["d"] as? [String: Any] { applyRecord(parts[0], parts[1], d, num(j["u"])) }
    }

    private func applyDelete(_ kind: String, _ key: String) {
        let store = Store.shared; let k = "\(kind)/\(key)"
        switch kind {
        case "trip": if let t = store.trips.first(where: { SyncKeys.trip($0) == key }) { store.delete(trip: t) }
        case "fuel": store.fuel.removeAll { SyncKeys.fuel($0) == key }
        case "rec": store.records.removeAll { SyncKeys.rec($0) == key }
        default: return
        }
        var p = SyncPrefs.pushed; p.removeValue(forKey: k); SyncPrefs.pushed = p
        var t = SyncPrefs.tombs; t[k] = 1; SyncPrefs.tombs = t
    }

    private func markPushed(_ k: String, _ sig: String = "") { var p = SyncPrefs.pushed; p[k] = sig; SyncPrefs.pushed = p }

    private func applyRecord(_ kind: String, _ key: String, _ d: [String: Any], _ u: Double) {
        let store = Store.shared; let k = "\(kind)/\(key)"
        let tombed = SyncPrefs.tombs[k] != nil
        switch kind {
        case "trip":
            if tombed { return }
            let start = d["start"] != nil ? num(d["start"]) : (Double(key) ?? 0) * 1000
            if !store.trips.contains(where: { abs($0.start.timeIntervalSince1970 * 1000 - start) < 1500 }) {
                let endMs = num(d["end"]); if endMs <= 0 { return }
                var t = Trip(start: Date(timeIntervalSince1970: start / 1000), end: Date(timeIntervalSince1970: endMs / 1000), distanceKm: num(d["dist"]), fuelL: num(d["fuel"]),
                             maxSpeed: num(d["maxSpd"]), idleS: num(d["idle"]), movingS: num(d["moving"]), odoStart: num(d["odo"]), score: nil)
                t.rapidAcc = Int(num(d["ra"])); t.hardBrake = Int(num(d["hb"])); t.suddenBrake = Int(num(d["sb"])); t.corner = Int(num(d["co"]))
                t.overspeed = Int(num(d["os"])); t.overspeedS = num(d["osS"]); t.overRev = Int(num(d["or"])); t.coldRev = Int(num(d["cr"])); t.longIdle = Int(num(d["li"]))
                t.maxRpm = num(d["maxRpm"]); t.maxCoolant = num(d["maxCool"]); t.idleFuel = num(d["idleFuel"]); t.best0100 = num(d["b100"])
                if has(d, "fs"), num(d["fs"]) >= 0 { t.fuelStartPct = num(d["fs"]) }
                if has(d, "fe"), num(d["fe"]) >= 0 { t.fuelEndPct = num(d["fe"]) }
                if num(d["price"]) > 0 { t.fuelPrice = num(d["price"]) }
                if num(d["co2"]) > 0 { t.co2PerUnit = num(d["co2"]) }
                if let n = d["name"] as? String, !n.isEmpty { t.name = n }
                if (d["fav"] as? Bool) == true { t.fav = true }
                if let n = d["note"] as? String, !n.isEmpty { t.note = n }
                if let tg = d["tags"] as? String, !tg.isEmpty { t.tags = tg.split(separator: ",").map(String.init) }
                if (d["excl"] as? Bool) == true { t.excluded = true }
                var pts: [TrackPoint] = []
                for case let p as [Any] in (d["trk"] as? [Any]) ?? [] where p.count >= 5 {
                    var tp = TrackPoint(t: num(p[0]) / 1000, lat: num(p[1]), lon: num(p[2]), speed: num(p[3]), rpm: num(p[4]))
                    if p.count > 5, !(p[5] is NSNull) { tp.pids = ["FFA1": num(p[5])] }
                    if p.count > 6, !(p[6] is NSNull) { tp.gps = num(p[6]) }
                    pts.append(tp)
                }
                let rp = pts.map { $0.rpm }.filter { $0 > 300 }
                if !rp.isEmpty { t.avgRpm = rp.reduce(0, +) / Double(rp.count) }
                t.score = t.countersScore; t.imported = nil
                if pts.count > 1 { Store.save("track_" + t.id.uuidString, pts) }
                store.trips = (store.trips + [t]).sorted { $0.start > $1.start }      // no odometer change: the odometer syncs on its own
            }
            markPushed(k)
        case "fuel":
            if tombed { return }
            if !store.fuel.contains(where: { SyncKeys.fuel($0) == key }) {
                var f = FuelLog(date: Date(timeIntervalSince1970: num(d["t"]) / 1000), odo: num(d["odo"]), litres: num(d["qty"]), cost: num(d["cost"]),
                                full: (d["full"] as? Bool) ?? true, station: (d["station"] as? String) ?? "")
                let raw = (d["note"] as? String) ?? ""
                f.missed = raw.contains("[missed]") ? true : nil
                let n = raw.replacingOccurrences(of: "[missed]", with: "").trimmingCharacters(in: .whitespaces); f.note = n.isEmpty ? nil : n
                if has(d, "lat"), has(d, "lon") { f.lat = num(d["lat"]); f.lon = num(d["lon"]) }
                if (d["gas"] as? Bool) == true { f.gas = true }
                store.fuel = (store.fuel + [f]).sorted { $0.date < $1.date }
            }
            markPushed(k)
        case "rec":
            if tombed { return }
            if !store.records.contains(where: { SyncKeys.rec($0) == key }) {
                let r = MaintRecord(name: (d["name"] as? String) ?? "", date: Date(timeIntervalSince1970: num(d["t"]) / 1000), odo: num(d["odo"]), cost: num(d["cost"]), note: (d["note"] as? String) ?? "")
                store.records = (store.records + [r]).sorted { $0.date > $1.date }
            }
            markPushed(k)
        case "maint":
            let lt = Date(timeIntervalSince1970: num(d["lt"]) / 1000)
            if let i = store.maint.firstIndex(where: { SyncKeys.slug($0.name) == key }) {
                if lt > store.maint[i].lastDate {
                    store.maint[i].intervalKm = num(d["ikm"]); store.maint[i].intervalDays = Int(num(d["idays"])); store.maint[i].lastKm = num(d["lkm"]); store.maint[i].lastDate = lt
                }
                let m = store.maint[i]; markPushed(k, "\(m.intervalKm)|\(m.intervalDays)|\(m.lastKm)|\(ms(m.lastDate))")
            } else {
                let m = MaintItem(name: (d["name"] as? String) ?? key, intervalKm: num(d["ikm"]), intervalDays: Int(num(d["idays"])), lastKm: num(d["lkm"]), lastDate: lt)
                store.maint.append(m); markPushed(k, "\(m.intervalKm)|\(m.intervalDays)|\(m.lastKm)|\(ms(m.lastDate))")
            }
        case "veh":
            if u > SyncPrefs.vehU {
                var v = store.vehicle
                if has(d, "tank") { v.tankL = num(d["tank"]) }; if has(d, "price") { v.fuelPrice = num(d["price"]) }; if has(d, "corr") { v.fuelCorr = num(d["corr"]) }
                if has(d, "rated") { v.ratedKmpl = num(d["rated"]) }; if has(d, "spd") { v.speedAlert = Int(num(d["spd"])) }
                if let n = d["name"] as? String, !n.isEmpty { v.name = n }; if has(d, "disp") { v.dispL = num(d["disp"]) }   // car name and engine size
                if let f = d["fuel"] as? String, FuelType.all.contains(where: { $0.id == f.lowercased() }) { v.fuelType = f.lowercased() }   // fuel type (same ids on both phones for plain petrol/diesel)
                store.vehicle = v; SyncPrefs.vehU = u
            }
            markPushed(k, vehSig(store.vehicle))
        case "odo":
            let o = num(d["odo"]); if o > store.vehicle.odoKm { store.vehicle.odoKm = o }
            markPushed(k, String(Int(store.vehicle.odoKm.rounded())))
        default: break
        }
    }

    // MARK: the loop

    private func loop() async {
        var conn: MqttConn? = nil; var topic = ""; var opened = Date(); var lastScan = Date.distantPast; var backoff = 3.0
        while !Task.isCancelled {
            let on = SyncPrefs.on && SyncCrypto.norm(SyncPrefs.key).count >= 8 && !SyncPrefs.host.trimmingCharacters(in: .whitespaces).isEmpty
            if reconnect || !on {
                reconnect = false; conn?.close(); conn = nil
                if !on { status = SyncPrefs.on ? "Enter the sync key" : "Off"; try? await Task.sleep(nanoseconds: 2_500_000_000); continue }
            }
            if conn == nil {
                status = "Connecting to \(SyncPrefs.host)…"; topic = SyncCrypto.root(SyncPrefs.key)
                let n = MqttConn(host: SyncPrefs.host.trimmingCharacters(in: .whitespaces), port: SyncPrefs.port, tls: SyncPrefs.tls)
                do { try await n.open() } catch { status = "Error: \(error.localizedDescription) – retrying"; try? await Task.sleep(nanoseconds: UInt64(backoff * 1e9)); backoff = min(backoff * 2, 60); continue }
                if let e = await n.connect(clientId: "carobd-sync-" + SyncPrefs.dev, user: SyncPrefs.user, pass: SyncPrefs.pass, will: "\(topic)/_will/" + SyncPrefs.dev) {
                    n.close(); status = "Error: \(e) – retrying"; try? await Task.sleep(nanoseconds: UInt64(backoff * 1e9)); backoff = min(backoff * 2, 60); continue
                }
                do { try await n.subscribe("\(topic)/#") } catch { n.close(); continue }
                if SyncPrefs.pushed.isEmpty { try? await n.publish("\(topic)/_hello/" + SyncPrefs.dev, "1", retain: false) }   // fresh install: ask the other phone to resend
                conn = n; backoff = 3; opened = Date(); dirty = true; status = "Connected – reading what the other phone sent…"
            }
            guard let cl = conn else { continue }
            if cl.closed { status = "Disconnected – reconnecting"; cl.close(); conn = nil; try? await Task.sleep(nanoseconds: 3_000_000_000); continue }
            for (t, p) in cl.poll() { handle(t, p, topic) }
            let now = Date()
            // wait a moment after connecting so the other phone's data is read first (no double sends)
            if now.timeIntervalSince(opened) > 3.5, dirty || now.timeIntervalSince(lastScan) > 20 {
                dirty = false; lastScan = now
                if got == 0, SyncPrefs.pushed.isEmpty { try? await cl.publish("\(topic)/_hello/" + SyncPrefs.dev, "1", retain: false) }   // still nothing received: ask again
                do { try await pushAll(cl, topic); SyncPrefs.lastT = now.timeIntervalSince1970 }
                catch { status = "Disconnected: \(error.localizedDescription) – reconnecting"; cl.close(); conn = nil; continue }
            }
            if now.timeIntervalSince(cl.lastWrite) > 30 { try? await cl.ping() }
            status = "Connected to \(SyncPrefs.host) · sent \(sent) · received \(got)"
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
    }
}

// MARK: - Settings page (logic)

/// Settings section "Phone sync" (the layout is in SyncUI.swift).
struct SyncSettingsSection: View {
    @ObservedObject var e = SyncEngine.shared                 // engine status
    @State var on = SyncPrefs.on                              // sync switch
    @State var key = SyncPrefs.key                            // shared key
    @State var join = ""                                      // key typed to join the other phone
    @State var host = SyncPrefs.host                          // broker address
    @State var port = String(SyncPrefs.port)                  // broker port
    @State var user = SyncPrefs.user                          // broker user
    @State var pass = SyncPrefs.pass                          // broker password
    @State var copied = false                                 // "copied" feedback

    /// First phone: make a new key and start.
    func create() { key = SyncCrypto.newKey(); SyncPrefs.key = key; on = true; SyncPrefs.on = true; SyncEngine.shared.apply() }
    /// Second phone: use the key from the first phone.
    func joinNow() {
        guard SyncCrypto.norm(join).count >= 12 else { return }
        key = SyncCrypto.pretty(join); SyncPrefs.key = key; on = true; SyncPrefs.on = true; join = ""; SyncEngine.shared.apply()
    }
    /// Save the broker fields and reconnect.
    func saveBroker() {
        SyncPrefs.host = host.trimmingCharacters(in: .whitespaces).isEmpty ? "broker.emqx.io" : host.trimmingCharacters(in: .whitespaces)
        SyncPrefs.port = Int(port) ?? 8883; SyncPrefs.tls = SyncPrefs.port != 1883; SyncPrefs.user = user; SyncPrefs.pass = pass
        SyncEngine.shared.apply()
    }
    /// Forget the key (and what was already sent).
    func forget() {
        SyncPrefs.key = ""; key = ""; SyncPrefs.on = false; on = false; SyncPrefs.pushed = [:]; SyncPrefs.tombs = [:]; SyncEngine.shared.apply()
    }
}
