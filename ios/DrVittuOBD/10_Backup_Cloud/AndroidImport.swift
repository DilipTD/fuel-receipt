// ═══════════════════════════════════════════════════════════
// FILE: AndroidImport.swift
// WHAT: Imports a backup file made by the Android app (.carobd or its JSON).
// DEBUG: Import fails? Breakpoint in AndroidImport and check the JSON keys against the Android
//        export.
// ═══════════════════════════════════════════════════════════

import Foundation
import SQLite3
import Compression

/// Imports a backup made by the Android app (Settings → Backup, a ".carobd" zip with the SQLite database, receipts and documents).
enum AndroidImport {
    struct Result { var vehicles = 0, trips = 0, fuel = 0, service = 0, codes = 0, docs = 0, hazards = 0 }

    // MARK: minimal zip reader (stored and deflated entries, via the central directory)
    static func unzip(_ d: Data) -> [String: Data] {
        let b = [UInt8](d)
        func u16(_ i: Int) -> Int { i + 1 < b.count ? Int(b[i]) | Int(b[i + 1]) << 8 : 0 }
        func u32(_ i: Int) -> Int { i + 3 < b.count ? u16(i) | u16(i + 2) << 16 : 0 }
        var eocd = -1
        var i = b.count - 22
        while i >= max(0, b.count - 70000) { if u32(i) == 0x06054b50 { eocd = i; break }; i -= 1 }
        guard eocd >= 0 else { return [:] }
        let n = u16(eocd + 10)
        var p = u32(eocd + 16)
        var out: [String: Data] = [:]
        for _ in 0..<n {
            guard u32(p) == 0x02014b50 else { break }
            let method = u16(p + 10), csize = u32(p + 20), usize = u32(p + 24), nl = u16(p + 28), xl = u16(p + 30), cl = u16(p + 32), lho = u32(p + 42)
            let name = String(decoding: b[(p + 46)..<min(b.count, p + 46 + nl)], as: UTF8.self)
            p += 46 + nl + xl + cl
            guard u32(lho) == 0x04034b50 else { continue }
            let start = lho + 30 + u16(lho + 26) + u16(lho + 28)
            guard start + csize <= b.count else { continue }
            let comp = Data(b[start..<(start + csize)])
            if method == 0 { out[name] = comp }
            else if method == 8, let x = inflate(comp, usize) { out[name] = x }
        }
        return out
    }

    static func inflate(_ src: Data, _ size: Int) -> Data? {
        let cap = max(size, 1)
        var dst = [UInt8](repeating: 0, count: cap)
        let n = src.withUnsafeBytes { s in
            compression_decode_buffer(&dst, cap, s.bindMemory(to: UInt8.self).baseAddress!, src.count, nil, COMPRESSION_ZLIB)
        }
        return n > 0 ? Data(dst[0..<n]) : nil
    }

    // MARK: SQLite helpers
    static func rows(_ db: OpaquePointer?, _ sql: String) -> [[String: Any]] {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(st) }
        var out: [[String: Any]] = []
        while sqlite3_step(st) == SQLITE_ROW {
            var r: [String: Any] = [:]
            for c in 0..<sqlite3_column_count(st) {
                let name = String(cString: sqlite3_column_name(st, c))
                switch sqlite3_column_type(st, c) {
                case SQLITE_INTEGER: r[name] = Int64(sqlite3_column_int64(st, c))
                case SQLITE_FLOAT: r[name] = sqlite3_column_double(st, c)
                case SQLITE_TEXT: r[name] = String(cString: sqlite3_column_text(st, c))
                default: break
                }
            }
            out.append(r)
        }
        return out
    }
    static func dbl(_ v: Any?) -> Double { (v as? Double) ?? (v as? Int64).map(Double.init) ?? 0 }
    static func int(_ v: Any?) -> Int64 { (v as? Int64) ?? (v as? Double).map { Int64($0) } ?? 0 }
    static func str(_ v: Any?) -> String { v as? String ?? "" }
    static func date(_ ms: Any?) -> Date { Date(timeIntervalSince1970: Double(int(ms)) / 1000) }
    static func json(_ s: Any?) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(str(s).utf8))) as? [String: Any] ?? [:] }

    static func write<T: Encodable>(_ dir: URL, _ name: String, _ v: T) {
        if let d = try? JSONEncoder().encode(v) { try? d.write(to: dir.appendingPathComponent(name + ".json"), options: .atomic) }
    }

    struct Failure: Error { let message: String }

    @MainActor static func run(_ fileData: Data) -> Swift.Result<Result, Failure> {
        SyncEngine.mute = true; defer { SyncEngine.mute = false }   // an import must not delete records on the other phone
        let legacy = fileData.prefix(15) == Data("SQLite format 3".utf8)
        let files = legacy ? ["carobd.db": fileData] : unzip(fileData)
        if files.isEmpty { return .failure(Failure(message: "The file is not a readable zip. Make the backup again in the Android app (Settings → Backup) and send the .carobd file without changing it.")) }
        guard let dbData = files["carobd.db"], dbData.count >= 100 else {
            return .failure(Failure(message: "The backup has no database inside (found: \(files.keys.sorted().prefix(6).joined(separator: ", "))). Make a new backup in the Android app."))
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("android_import.db")
        for ext in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(at: URL(fileURLWithPath: tmp.path + ext)) }
        guard (try? dbData.write(to: tmp)) != nil else { return .failure(Failure(message: "Could not write a temporary file on the iPhone.")) }
        var db: OpaquePointer?
        guard sqlite3_open_v2(tmp.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { return .failure(Failure(message: "The database inside the backup could not be opened.")) }
        defer { sqlite3_close(db) }
        if rows(db, "SELECT name FROM sqlite_master WHERE type='table' AND name='vehicles'").isEmpty {
            return .failure(Failure(message: "The database inside the backup has no vehicles table."))
        }

        // receipts and document files keep their names
        for (name, data) in files where name.hasPrefix("receipts/") || name.hasPrefix("docs/") {
            let fn = (name as NSString).lastPathComponent
            if !fn.isEmpty { try? data.write(to: Receipts.dir.appendingPathComponent(fn)) }
        }

        var res = Result()
        let store = Store.shared
        var cars = Garage.list()
        // earlier imports of the same backup created extra garage vehicles: remove them, they are imported again below
        for c in cars where c.detail == "Imported from Android" && c.id != Garage.activeId { try? FileManager.default.removeItem(at: Garage.dir(c.id)) }
        cars.removeAll { $0.detail == "Imported from Android" && $0.id != Garage.activeId }
        for (vi, vr) in rows(db, "SELECT id, data FROM vehicles ORDER BY id").enumerated() {
            let vid = int(vr["id"]), o = json(vr["data"])
            var v = Vehicle()
            v.name = [str(o["name"]), [str(o["make"]), str(o["model"])].filter { !$0.isEmpty }.joined(separator: " ")].first { !$0.isEmpty } ?? "Car"
            v.dispL = dbl(o["disp"]) > 0 ? dbl(o["disp"]) : v.dispL
            v.tankL = dbl(o["tank"]) > 0 ? dbl(o["tank"]) : v.tankL
            if dbl(o["price"]) > 0 { v.fuelPrice = dbl(o["price"]) }
            if dbl(o["corr"]) > 0.3 { v.fuelCorr = dbl(o["corr"]) }
            if o["rated"] != nil { v.ratedKmpl = dbl(o["rated"]) }   // keep the rated mileage from the Android backup (0 = off)
            if dbl(o["rpm"]) > 1000 { UserDefaults.standard.set(dbl(o["rpm"]), forKey: "rpmLimit") }
            v.odoKm = dbl(o["odo"])
            if int(o["spd"]) > 0 { v.speedAlert = Int(int(o["spd"])) }
            let af = str(o["fuel"]).lowercased()
            v.fuelType = af.contains("diesel") ? "diesel" : af.contains("cng") ? "petrol_cng" : af.contains("lpg") ? "petrol_lpg" : "petrol"
            v.currency = store.vehicle.currency; v.miles = store.vehicle.miles

            var trips: [Trip] = []
            var tracks: [(UUID, [TrackPoint])] = []
            for tr in rows(db, "SELECT id, start, data FROM trips WHERE vid=\(vid) ORDER BY start DESC") {
                let d = json(tr["data"])
                let start = date(tr["start"]), endMs = int(d["end"])
                let t = Trip(start: start, end: endMs > 0 ? Date(timeIntervalSince1970: Double(endMs) / 1000) : start, distanceKm: dbl(d["dist"]), fuelL: dbl(d["fuel"]),
                             maxSpeed: dbl(d["maxSpd"]), idleS: dbl(d["idle"]), movingS: dbl(d["moving"]), odoStart: dbl(d["odo"]), score: nil)
                var pts: [TrackPoint] = []
                for p in rows(db, "SELECT * FROM track WHERE trip=\(int(tr["id"])) ORDER BY t") where dbl(p["lat"]) != 0 {
                    var tp = TrackPoint(t: Double(int(p["t"])) / 1000, lat: dbl(p["lat"]), lon: dbl(p["lon"]), speed: dbl(p["speed"]), rpm: dbl(p["rpm"]))
                    var m: [String: Double] = [:]
                    for kv in str(p["pids"]).split(separator: ";") {
                        let a = kv.split(separator: "=")
                        if a.count == 2, let v = Double(a[1]) { m[String(a[0]).uppercased()] = v }
                    }
                    if !m.isEmpty { tp.pids = m }
                    if p["gps"] != nil, !(p["gps"] is NSNull) { tp.gps = dbl(p["gps"]) }
                    if int(p["lim"]) > 0 { tp.lim = Int(int(p["lim"])) }
                    pts.append(tp)
                }
                var t2 = t
                func n(_ k: String) -> Int? { d[k] == nil ? nil : Int(int(d[k])) }
                func x(_ k: String) -> Double? { d[k] == nil ? nil : dbl(d[k]) }
                t2.rapidAcc = n("ra") ?? 0; t2.hardBrake = n("hb") ?? 0; t2.suddenBrake = n("sb") ?? 0; t2.corner = n("co") ?? 0
                t2.overspeed = n("os") ?? 0; t2.overspeedS = x("osS") ?? 0; t2.overRev = n("or") ?? 0; t2.coldRev = n("cr") ?? 0; t2.longIdle = n("li") ?? 0
                t2.maxRpm = x("maxRpm"); t2.maxCoolant = x("maxCool"); t2.fuelStartPct = x("fs"); t2.fuelEndPct = x("fe"); t2.idleFuel = x("idleFuel")
                t2.best0100 = x("b100"); t2.fuelPrice = (x("price") ?? 0) > 0 ? x("price") : nil; t2.co2PerUnit = (x("co2") ?? 0) > 0 ? x("co2") : nil
                let rp = pts.map { $0.rpm }.filter { $0 > 300 }
                if !rp.isEmpty { t2.avgRpm = rp.reduce(0, +) / Double(rp.count) }
                t2.score = t2.countersScore
                trips.append(t2); tracks.append((t2.id, pts))
            }
            let fuel = rows(db, "SELECT * FROM fuel WHERE vid=\(vid) ORDER BY t").map { r -> FuelLog in
                let rawNote = str(r["note"])
                var f = FuelLog(date: date(r["t"]), odo: dbl(r["odo"]), litres: dbl(r["qty"]), cost: dbl(r["cost"]), full: int(r["full"]) != 0, station: str(r["station"]))
                f.missed = rawNote.contains("[missed]") ? true : nil
                let n = rawNote.replacingOccurrences(of: "[missed]", with: "").trimmingCharacters(in: .whitespaces)
                f.note = n.isEmpty ? nil : n
                if dbl(r["slat"]) != 0 { f.lat = dbl(r["slat"]); f.lon = dbl(r["slon"]) }
                let rc = (str(r["receipt"]) as NSString).lastPathComponent
                f.receipt = rc.isEmpty ? nil : rc
                return f
            }
            let maint = rows(db, "SELECT name, ikm, idays, lkm, lt FROM maint WHERE vid=\(vid) AND (enabled IS NULL OR enabled=1)").map {
                MaintItem(name: str($0["name"]), intervalKm: dbl($0["ikm"]), intervalDays: Int(int($0["idays"])), lastKm: dbl($0["lkm"]), lastDate: int($0["lt"]) > 0 ? date($0["lt"]) : Date())
            }
            let recs = rows(db, "SELECT name, t, odo, cost, note FROM maint_rec WHERE vid=\(vid) ORDER BY t DESC").map {
                MaintRecord(name: str($0["name"]), date: date($0["t"]), odo: dbl($0["odo"]), cost: dbl($0["cost"]), note: str($0["note"]))
            }
            let codes = rows(db, "SELECT code, t FROM dtc WHERE vid=\(vid) ORDER BY t DESC").map { DtcSeen(code: str($0["code"]), date: date($0["t"])) }
            let docs = rows(db, "SELECT type, title, number, expiry, note, file FROM docs WHERE vid=\(vid)").map {
                VDoc(kind: str($0["type"]).isEmpty ? "Other" : str($0["type"]), title: str($0["title"]), number: str($0["number"]),
                     expiry: int($0["expiry"]) > 0 ? date($0["expiry"]) : nil, photo: str($0["file"]).isEmpty ? nil : (str($0["file"]) as NSString).lastPathComponent, note: str($0["note"]))
            }

            if vi == 0 {   // the first Android vehicle always goes into the vehicle open on the iPhone (merged, no duplicates)
                store.vehicle = v
                for (id, pts) in tracks where pts.count > 1 { Store.save("track_" + id.uuidString, pts) }
                func merge<T>(_ old: [T], _ new: [T], _ key: (T) -> String) -> [T] { let k = Set(old.map(key)); return old + new.filter { !k.contains(key($0)) } }
                // drives from the backup replace the same drives imported before (they now carry all the Android counters)
                let starts = Set(trips.map { Int($0.start.timeIntervalSince1970) })
                for old in store.trips where starts.contains(Int(old.start.timeIntervalSince1970)) { try? FileManager.default.removeItem(at: Store.dir.appendingPathComponent("track_" + old.id.uuidString + ".json")) }
                store.trips = (store.trips.filter { !starts.contains(Int($0.start.timeIntervalSince1970)) } + trips).sorted { $0.start > $1.start }
                let fkeys = Set(fuel.map { "\(Int($0.date.timeIntervalSince1970))-\($0.litres)" })
                store.fuel = store.fuel.filter { !fkeys.contains("\(Int($0.date.timeIntervalSince1970))-\($0.litres)") } + fuel
                store.records = merge(store.records, recs) { "\($0.name)-\($0.date.timeIntervalSince1970)" }
                store.dtcLog = merge(store.dtcLog, codes) { "\($0.code)-\($0.date.timeIntervalSince1970)" }
                if !maint.isEmpty { store.maint = maint }
                var allDocs = Docs.load(); let dk = Set(allDocs.map { $0.kind + $0.number })
                allDocs += docs.filter { !dk.contains($0.kind + $0.number) }; Docs.save(allDocs)
                if let i = cars.firstIndex(where: { $0.id == Garage.activeId }) { cars[i].name = v.name }
            } else {
                let id = String(UUID().uuidString.prefix(8)), dir = Garage.dir(id)
                write(dir, "vehicle", v)
                for (tid, pts) in tracks where pts.count > 1 { write(dir, "track_" + tid.uuidString, pts) }
                write(dir, "trips", trips); write(dir, "fuel", fuel); write(dir, "records", recs); write(dir, "dtclog", codes); write(dir, "docs", docs)
                write(dir, "maint", maint.isEmpty ? Maint.defaults.map { MaintItem(name: $0.0, intervalKm: $0.1, intervalDays: $0.2, lastKm: v.odoKm, lastDate: Date()) } : maint)
                cars.append(GarageCar(id: id, name: v.name, detail: "Imported from Android"))
            }
            res.vehicles += 1; res.trips += trips.count; res.fuel += fuel.count; res.service += recs.count; res.codes += codes.count; res.docs += docs.count
        }
        Garage.save(cars)
        // hazards you reported and your speed-limit corrections
        let hz = rows(db, "SELECT kind, lat, lon, label, t FROM hz_user").map {
            RHaz(id: "m\(int($0["t"]) / 1000)\(Int.random(in: 0...999))", kind: str($0["kind"]), lat: dbl($0["lat"]), lon: dbl($0["lon"]), label: str($0["label"]).isEmpty ? str($0["kind"]).capitalized : str($0["label"]), mine: true)
        }
        var fx: [Int64: Int] = [:]
        for f in rows(db, "SELECT way, lim FROM limit_fix") { fx[int(f["way"])] = Int(int(f["lim"])) }
        RoadAssist.shared.importUserData(hazards: hz, fixes: fx)
        res.hazards = hz.count
        return .success(res)
    }
}
