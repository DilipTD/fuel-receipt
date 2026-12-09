// ═══════════════════════════════════════════════════════════
// FILE: TripsView.swift
// WHAT: Drives page: trip list with filters, manual trip, trip detail and edit, speed bands.
// DEBUG: Manual trip fuel is estimated from Store.avgEconomy; cost shows 0 until a fill-up
//        exists.
// ═══════════════════════════════════════════════════════════

import SwiftUI
import UniformTypeIdentifiers
import MapKit
import Charts
import CoreLocation

// MARK: - Place names for the start and end of a drive (reverse geocoded once, then cached)

@MainActor
enum Places {
    static var cache: [String: String] = UserDefaults.standard.dictionary(forKey: "placeNames") as? [String: String] ?? [:]
    static let geo = CLGeocoder()
    static var queue: [(String, CLLocation, (String) -> Void)] = []
    static var busy = false

    static func cached(_ lat: Double, _ lon: Double) -> String? { cache[String(format: "%.4f,%.4f", lat, lon)] }

    static func name(_ lat: Double, _ lon: Double, _ done: @escaping (String) -> Void) {
        let key = String(format: "%.4f,%.4f", lat, lon)
        if let c = cache[key] { done(c); return }
        queue.append((key, CLLocation(latitude: lat, longitude: lon), done)); next()
    }
    static func next() {
        guard !busy, !queue.isEmpty else { return }
        busy = true
        let (key, loc, done) = queue.removeFirst()
        geo.reverseGeocodeLocation(loc) { pl, _ in
            Task { @MainActor in
                let p = pl?.first
                let parts = [p?.name, p?.subLocality ?? p?.locality].compactMap { $0 }.filter { !$0.isEmpty }
                var seen = Set<String>()
                let s = parts.filter { seen.insert($0).inserted }.joined(separator: ", ")
                let txt = s.isEmpty ? String(format: "%.4f, %.4f", loc.coordinate.latitude, loc.coordinate.longitude) : s
                cache[key] = txt; UserDefaults.standard.set(cache, forKey: "placeNames")
                done(txt); busy = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { next() }
            }
        }
    }
}

// MARK: - Period filter (same choices as the Android app)

enum TripFilter {
    static let names = ["All time", "Year-To-Date", "Previous year", "This month", "Previous month", "Last 30 days", "Last 3 months",
                        "Last 6 months", "Last 12 months", "Today", "Yesterday", "Since last fill-up"]
    @MainActor static func range(_ i: Int, _ store: Store) -> (Date, Date) {
        let c = Calendar.current, now = Date(), day = c.startOfDay(for: now), inf = Date.distantFuture
        let yearStart = c.date(from: c.dateComponents([.year], from: now)) ?? day
        let monthStart = c.date(from: c.dateComponents([.year, .month], from: now)) ?? day
        switch i {
        case 1: return (yearStart, inf)
        case 2: return (c.date(byAdding: .year, value: -1, to: yearStart) ?? yearStart, yearStart)
        case 3: return (monthStart, inf)
        case 4: return (c.date(byAdding: .month, value: -1, to: monthStart) ?? monthStart, monthStart)
        case 5: return (now.addingTimeInterval(-30 * 86400), inf)
        case 6: return (c.date(byAdding: .month, value: -3, to: day) ?? day, inf)
        case 7: return (c.date(byAdding: .month, value: -6, to: day) ?? day, inf)
        case 8: return (c.date(byAdding: .month, value: -12, to: day) ?? day, inf)
        case 9: return (day, inf)
        case 10: return (c.date(byAdding: .day, value: -1, to: day) ?? day, day)
        case 11: return (store.fuel.map { $0.date }.max() ?? .distantPast, inf)
        default: return (.distantPast, inf)
        }
    }
    static func describe(_ i: Int, _ r: (Date, Date), _ n: Int) -> String {
        let span: String
        if i == 0 { span = "All drives" }
        else if i == 11 && r.0 == .distantPast { span = "No fill-up logged yet – showing all drives" }
        else if r.1 == .distantFuture { span = r.0.text("dd MMM yyyy") + " – now" }
        else { span = r.0.text("dd MMM yyyy") + " – " + r.1.addingTimeInterval(-1).text("dd MMM yyyy") }
        return "\(span) · \(n) drive\(n == 1 ? "" : "s")"
    }
}

// MARK: - Drive card in the list

struct TripRow: View {
    @EnvironmentObject var store: Store
    let t: Trip
    var onShare: () -> Void = {}
    var onPlay: () -> Void = {}
    @State var pts: [TrackPoint] = []
    @State var lim: [Int?]? = nil
    @State var dep = "…"
    @State var arr = "…"

    var title: String { t.name ?? ("Trip " + t.start.text("dd MMM yy HH:mm")) }
    var timeRange: String { t.start.text("h:mm a") + " - " + t.end.text("h:mm a") }
}

// MARK: - Drives page

/// Start/Stop buttons and the live recording line. Lives in its own view so the 1-2 updates per second
/// while driving redraw only this bar, not the whole (long) list of drives.
struct RecordingBar: View {
    @EnvironmentObject var rec: Recorder
    var line: String {
        let a: String = "● Recording   " + Units.distText(rec.liveKm, 2)
        let b: String = " · " + hms(Date().timeIntervalSince(rec.start))
        let c: String = " · max " + String(format: "%.0f %@", Units.speed(rec.maxSpeed), Units.speedLabel)
        let d: String = rec.liveScore.map { " · score \($0)" } ?? ""
        return a + b + c + d
    }
}

struct TripsView: View {
    @EnvironmentObject var store: Store
    @AppStorage("tripFilter") var filter = 0
    @AppStorage("tripQuery") var qRaw = ""
    @State var share: PDFItem?
    @State var adding = false
    @State var confirmDelete: Trip?
    @State var scroll = ScrollTracker()
    @State var search = ""
    @State var showFilter = false
    @State var selecting = false
    @State var selected: Set<UUID> = []
    @State var importing = false
    @State var playing: Trip?
    @State var note: String?
    @State var confirmBulk = false

    var q: Binding<TripQuery> { Binding(get: { TripQuery.load(qRaw) }, set: { qRaw = $0.raw }) }

    var allTags: [String] { Array(Set(store.trips.flatMap { $0.tags ?? [] })).sorted() }

    func econText(_ km: Double, _ l: Double) -> String { l > 0 ? Units.econText(km / l) : "--" }

    func filtered(_ r: (Date, Date), _ q: TripQuery) -> [Trip] { q.apply(store.trips.filter { $0.start >= r.0 && $0.start < r.1 }, search: search, store: store) }

    func deleteMessage() -> String {
        guard let t = confirmDelete else { return "" }
        let when: String = t.start.text("EEE dd MMM, HH:mm")
        return when + " · " + String(format: "%.1f", t.distanceKm) + " km will be removed with its route."
    }

    func groups(_ list: [Trip]) -> [(String, [Trip])] {
        var out: [(String, [Trip])] = []
        for t in list { let d = t.start.text("EEE/MMM/dd"); if out.last?.0 == d { out[out.count - 1].1.append(t) } else { out.append((d, [t])) } }
        return out
    }

    func exportAll(_ list: [Trip]) -> URL? {
        var s = "start,end,duration_min,distance_km,fuel,economy_km_per_unit,cost,avg_kmh,max_kmh,max_rpm,idle_min,co2_kg,score,rapid_acc,hard_brake,sudden_brake,cornering,overspeed,overspeed_s,over_rev,best_0_100_s\n"
        let p = store.vehicle.fuelPrice
        for t in list {
            var c: [String] = []
            c.append(t.start.text("yyyy-MM-dd HH:mm")); c.append(t.end.text("yyyy-MM-dd HH:mm")); c.append(String(format: "%.1f", t.durationS / 60))
            c.append(String(format: "%.2f", t.distanceKm)); c.append(String(format: "%.3f", t.fuelL)); c.append(t.kmpl.map { String(format: "%.2f", $0) } ?? "")
            c.append(String(format: "%.2f", t.cost(p))); c.append(String(format: "%.1f", t.avgSpeed)); c.append(String(format: "%.0f", t.maxSpeed))
            c.append(String(format: "%.0f", t.maxRpm ?? 0)); c.append(String(format: "%.1f", t.idleS / 60)); c.append(String(format: "%.2f", t.co2Kg))
            c.append("\(t.driveScore)"); c.append("\(t.rapidAcc ?? 0)"); c.append("\(t.hardBrake ?? 0)"); c.append("\(t.suddenBrake ?? 0)")
            c.append("\(t.corner ?? 0)"); c.append("\(t.overspeed ?? 0)"); c.append(String(format: "%.0f", t.overspeedS ?? 0))
            c.append("\(t.overRev ?? 0)"); c.append(String(format: "%.1f", t.best0100 ?? 0))
            s += c.joined(separator: ",") + "\n"
        }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("carobd_trips_\(Date().text("yyyyMMdd_HHmm")).csv")
        return (try? s.write(to: u, atomically: true, encoding: .utf8)) != nil ? u : nil
    }
}

func hms(_ s: Double) -> String {
    let t = Int(max(0, s)); let h = t / 3600, m = t / 60 % 60, sec = t % 60
    return h > 0 ? String(format: "%dh %02dm", h, m) : String(format: "%dm %02ds", m, sec)
}

extension DateFormatter {
    static let monthKey: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM"; return f }()
}

struct ManualTripView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State var date = Date()
    @State var dist = ""
    @State var mins = ""
}

// MARK: - Trip details (same sections as the Android app)

struct TripDetailView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let trip: Trip
    @State var points: [TrackPoint] = []
    @State var limits: [Int?]? = nil
    @State var dep = "…"
    @State var arr = "…"
    @State var share: PDFItem?
    @State var editing = false
    @State var confirm = false
    @State var limitsSheet = false
    @State var showReplay = false
    @State var showShort = false
    @AppStorage("tripHidden") var hiddenRaw = ""
    @AppStorage("cityMax") var cityMax = 50
    @AppStorage("roadMax") var roadMax = 80
    @AppStorage("speedMargin") var margin = 3

    var t: Trip { store.trips.first { $0.id == trip.id } ?? trip }

    func facts(_ t: Trip) -> (maxIdx: Int?, maxSp: Double, avgSp: Double, idleSec: Double, maxCool: Double?) {
        let maxIdx: Int? = points.indices.max { points[$0].speed < points[$1].speed }
        let maxSp: Double = t.maxSpeed >= 1 ? t.maxSpeed : (maxIdx.map { points[$0].speed } ?? 0)
        var moving = 0.0, idle = 0.0
        for i in 1..<max(1, points.count) {
            let dt = min(10, max(0, points[i].t - points[i - 1].t))
            if points[i].speed > 2 { moving += dt } else if points[i].speed < 1 && points[i].rpm > 300 { idle += dt }
        }
        let movingSec: Double = t.movingS > 1 ? t.movingS : moving
        let avgSp: Double = movingSec > 1 ? t.distanceKm / (movingSec / 3600) : t.distanceKm / (t.durationS / 3600)
        let idleSec: Double = t.idleS > 1 ? t.idleS : idle
        let maxCool: Double? = t.maxCoolant ?? points.compactMap { $0.pids?["5"] ?? $0.pids?["67"] }.max()
        return (maxIdx, maxSp, avgSp, idleSec, maxCool)
    }

    func bandValue(_ i: Int, _ sec: [Double], _ km: [Double]) -> String {
        if i == 0 { return hms(sec[0]) }
        if sec[i] < 1 { return "–" }
        let d: String = Units.distText(km[i], 1)
        return hms(sec[i]) + " · " + d
    }

    func spanText(_ s: Double, _ k: Double) -> String {
        let d: String = Units.distText(k, 1)
        return hms(s) + " · " + d
    }

    func segWidth(_ w: CGFloat, _ part: Double, _ total: Double) -> CGFloat {
        let f = CGFloat(part / max(1, total))
        return max(2, (w - 6) * f)
    }

    static let bandColors: [Color] = [Color(red: 0.6, green: 0.63, blue: 0.67), Color(red: 0.28, green: 0.63, blue: 0.54), Color(red: 0.25, green: 0.47, blue: 0.94), Color(red: 0.38, green: 0.25, blue: 0.86)]

    func brakeCount(_ t: Trip, _ ev: [DriveEvent]) -> Int {
        if !t.hasCounters { return ev.filter { $0.kind == 1 }.count }
        let a: Int = t.hardBrake ?? 0
        let b: Int = t.suddenBrake ?? 0
        return a + b
    }

    /// Economic score 0-100 (same function as the Excel export and the Android app).
    func ecoScore(_ t: Trip, _ accs: Int, _ brakes: Int) -> Double { Double(XlsxBook.ecoScore(t, ref: store.avgEconomy())) }

    func maxRpmText(_ t: Trip) -> String {
        let m: Double? = t.maxRpm ?? points.map { $0.rpm }.max()
        guard let v = m else { return "-" }
        return String(format: "%.0f RPM", v)
    }

    func shareText() {
        guard let s = points.first, let e = points.last else { return }
        let txt = "Drive \(t.start.text("EEE dd MMM yyyy"))\n\(t.start.text("HH:mm")) → \(t.end.text("HH:mm")) · \(Units.distText(t.distanceKm, 2)) · \(Int(t.durationS / 60)) min\nhttps://www.google.com/maps/dir/?api=1&origin=\(s.lat),\(s.lon)&destination=\(e.lat),\(e.lon)\n— Dr. Vittu OBDII Pro"
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("drive.txt")
        if (try? txt.write(to: u, atomically: true, encoding: .utf8)) != nil { share = PDFItem(url: u) }
    }
}

struct EditTripView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let trip: Trip
    @State var dist = ""
    @State var odo = ""
}

struct SpeedBandsView: View {
    @Environment(\.dismiss) var dismiss
    @AppStorage("cityMax") var cityMax = 50
    @AppStorage("roadMax") var roadMax = 80
    @AppStorage("speedMargin") var margin = 3
}

// MARK: - GPX, KML and Excel exports

enum TripExport {
    static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
    static func save(_ name: String, _ data: Data) -> URL? {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        return (try? data.write(to: u)) != nil ? u : nil
    }
    static func gpx(_ t: Trip, _ p: [TrackPoint]) -> URL? {
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"CarOBD\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n<trk><name>Trip \(t.start.text("yyyy-MM-dd HH:mm"))</name><trkseg>\n"
        for x in p { s += "<trkpt lat=\"\(x.lat)\" lon=\"\(x.lon)\"><time>\(iso.string(from: Date(timeIntervalSince1970: x.t)))</time><desc>\(Int(x.speed)) km/h \(Int(x.rpm)) rpm</desc></trkpt>\n" }
        s += "</trkseg></trk>\n</gpx>\n"
        return save("carobd_trip_\(t.start.text("yyyyMMdd_HHmm")).gpx", Data(s.utf8))
    }
    static func kml(_ t: Trip, _ p: [TrackPoint]) -> URL? {
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<kml xmlns=\"http://www.opengis.net/kml/2.2\"><Document><name>Trip \(t.start.text("yyyy-MM-dd HH:mm"))</name>\n<Style id=\"r\"><LineStyle><color>ffff8800</color><width>4</width></LineStyle></Style>\n<Placemark><name>Route</name><styleUrl>#r</styleUrl><LineString><tessellate>1</tessellate><coordinates>\n"
        for x in p { s += "\(x.lon),\(x.lat),0\n" }
        s += "</coordinates></LineString></Placemark>\n</Document></kml>\n"
        return save("carobd_trip_\(t.start.text("yyyyMMdd_HHmm")).kml", Data(s.utf8))
    }

    /// Excel workbook, identical to the Android app's trip Excel (see TripBook.swift).
    static func xlsx(_ t: Trip, _ p: [TrackPoint], dep: String, arr: String, ecoRef: Double?) -> URL? {
        let data = XlsxBook.build(XlsxBook.tripBook(t, p, dep: dep, arr: arr, ecoRef: ecoRef))
        return save("carobd_trip_\(t.start.text("yyyyMMdd_HHmm")).xlsx", data)
    }
}

/// Writes a zip archive with stored (uncompressed) entries.
enum Zip {
    static let table: [UInt32] = (0..<256).map { i -> UInt32 in var c = UInt32(i); for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }; return c }
    static func crc32(_ d: Data) -> UInt32 { var c: UInt32 = 0xFFFFFFFF; for b in d { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }; return c ^ 0xFFFFFFFF }
    static func stored(_ files: [(String, Data)]) -> Data {
        var out = Data(), cd = Data()
        func w16(_ d: inout Data, _ v: Int) { d.append(UInt8(v & 255)); d.append(UInt8((v >> 8) & 255)) }
        func w32(_ d: inout Data, _ v: UInt32) { for k in 0..<4 { d.append(UInt8((v >> (8 * UInt32(k))) & 255)) } }
        for (name, data) in files {
            let n = Data(name.utf8)
            let crc: UInt32 = crc32(data)
            let off = UInt32(out.count)
            let sz = UInt32(data.count)
            w32(&out, 0x04034b50); w16(&out, 20); w16(&out, 0); w16(&out, 0); w16(&out, 0); w16(&out, 0x21)
            w32(&out, crc); w32(&out, sz); w32(&out, sz); w16(&out, n.count); w16(&out, 0)
            out.append(n); out.append(data)
            w32(&cd, 0x02014b50); w16(&cd, 20); w16(&cd, 20); w16(&cd, 0); w16(&cd, 0); w16(&cd, 0); w16(&cd, 0x21)
            w32(&cd, crc); w32(&cd, sz); w32(&cd, sz); w16(&cd, n.count); w16(&cd, 0); w16(&cd, 0); w16(&cd, 0); w16(&cd, 0)
            w32(&cd, 0); w32(&cd, off); cd.append(n)
        }
        let cdOff = UInt32(out.count)
        out.append(cd)
        w32(&out, 0x06054b50); w16(&out, 0); w16(&out, 0); w16(&out, files.count); w16(&out, files.count)
        w32(&out, UInt32(cd.count)); w32(&out, cdOff); w16(&out, 0)
        return out
    }
}

/// Trip Excel workbook. Same layout as the Android app ("Driving records" summary + second-by-second "Driving Details", 28 columns),
/// which is the master: change this file only to follow ReportFormats.kt (XlsxBook).

/// A styled cell: s 0 plain, 1 centred, 2 grey bold header, 3 bold 14 pt title, 4 bold centred, 5 date (dd-mm-yyyy).
struct XC {
    let v: Any?
    let s: Int
    init(_ v: Any?, _ s: Int = 1) { self.v = v; self.s = s }
}

struct XSheet {
    let name: String
    let rows: [[Any?]]
    var merges: [String] = []
    var widths: [Int] = []
    var defaultStyle = 1
}

enum XlsxBook {
    static func esc(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        return String(t.unicodeScalars.filter { $0.value >= 32 || $0 == "\n" || $0 == "\t" })
    }
    static func col(_ i: Int) -> String {
        var n = i, s = ""
        repeat { s = String(UnicodeScalar(UInt8(65 + n % 26))) + s; n = n / 26 - 1 } while n >= 0
        return s
    }
    static func num(_ d: Double) -> String {
        var s = String(format: "%.7f", d)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s == "-0" ? "0" : s
    }

    static func sheetXml(_ sh: XSheet) -> String {
        var x = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">"
        if !sh.widths.isEmpty {
            x += "<cols>"
            for (i, w) in sh.widths.enumerated() { x += "<col min=\"\(i + 1)\" max=\"\(i + 1)\" width=\"\(w)\" customWidth=\"1\"/>" }
            x += "</cols>"
        }
        x += "<sheetData>"
        for (ri, row) in sh.rows.enumerated() {
            x += "<row r=\"\(ri + 1)\">"
            for (ci, cell) in row.enumerated() {
                var v: Any? = cell
                var st = sh.defaultStyle
                if let c = cell as? XC { v = c.v; st = c.s }
                guard let val = v else { continue }
                let ref = col(ci) + String(ri + 1)
                if let i = val as? Int { x += "<c r=\"\(ref)\" s=\"\(st)\"><v>\(i)</v></c>" }
                else if let d = val as? Double {
                    if d.isNaN || d.isInfinite { x += "<c r=\"\(ref)\" s=\"\(st)\"/>" } else { x += "<c r=\"\(ref)\" s=\"\(st)\"><v>\(num(d))</v></c>" }
                } else { x += "<c r=\"\(ref)\" t=\"inlineStr\" s=\"\(st)\"><is><t xml:space=\"preserve\">\(esc("\(val)"))</t></is></c>" }
            }
            x += "</row>"
        }
        x += "</sheetData>"
        if !sh.merges.isEmpty { x += "<mergeCells count=\"\(sh.merges.count)\">" + sh.merges.map { "<mergeCell ref=\"\($0)\"/>" }.joined() + "</mergeCells>" }
        return x + "</worksheet>"
    }

    static func build(_ sheets: [XSheet]) -> Data {
        let styles = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
            "<numFmts count=\"1\"><numFmt numFmtId=\"164\" formatCode=\"dd\\-mm\\-yyyy\"/></numFmts><fonts count=\"3\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font><font><b/><sz val=\"11\"/><name val=\"Calibri\"/></font><font><b/><sz val=\"14\"/><name val=\"Calibri\"/></font></fonts>" +
            "<fills count=\"3\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill>" +
            "<fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFD7D7D7\"/><bgColor indexed=\"64\"/></patternFill></fill></fills>" +
            "<borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders>" +
            "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>" +
            "<cellXfs count=\"6\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>" +
            "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyAlignment=\"1\"><alignment horizontal=\"center\"/></xf>" +
            "<xf numFmtId=\"0\" fontId=\"1\" fillId=\"2\" borderId=\"0\" xfId=\"0\" applyFont=\"1\" applyFill=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\"/></xf>" +
            "<xf numFmtId=\"0\" fontId=\"2\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\"/></xf>" +
            "<xf numFmtId=\"0\" fontId=\"1\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\"/></xf><xf numFmtId=\"164\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyNumberFormat=\"1\"/></cellXfs></styleSheet>"
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        var ct = head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
            "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
            "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>" +
            "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>"
        for i in sheets.indices { ct += "<Override PartName=\"/xl/worksheets/sheet\(i + 1).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" }
        ct += "</Types>"
        let rels = head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
            "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
        var wb = head + "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets>"
        for (i, s) in sheets.enumerated() { wb += "<sheet name=\"\(esc(String(s.name.prefix(31))))\" sheetId=\"\(i + 1)\" r:id=\"rId\(i + 1)\"/>" }
        wb += "</sheets></workbook>"
        var wbRels = head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        for i in sheets.indices { wbRels += "<Relationship Id=\"rId\(i + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\(i + 1).xml\"/>" }
        wbRels += "<Relationship Id=\"rId\(sheets.count + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>"
        var files: [(String, Data)] = [
            ("[Content_Types].xml", Data(ct.utf8)), ("_rels/.rels", Data(rels.utf8)), ("xl/workbook.xml", Data(wb.utf8)),
            ("xl/_rels/workbook.xml.rels", Data(wbRels.utf8)), ("xl/styles.xml", Data(styles.utf8))]
        for (i, s) in sheets.enumerated() { files.append(("xl/worksheets/sheet\(i + 1).xml", Data(sheetXml(s).utf8))) }
        return Zip.stored(files)
    }

    /// Column order of the "Driving Details" sheet: header and the OBD PID behind it (0x0D speed and 0x0C rpm come from the track point itself).
    static let detailCols: [(String, Int)] = [
        ("Vehicle Speed Sensor", 0x0D), ("Engine RPM", 0x0C), ("Accelerator Pedal Position D", 0x49), ("Absolute Throttle Position", 0x11),
        ("Fuel Rail Pressure", 0x23), ("Air Flow Rate from Mass Air Flow Sensor", 0x10), ("Fuel Level Input", 0x2F), ("Engine Reference Torque", 0x63),
        ("Calculated Engine Load Value", 0x04), ("Intake Manifold Absolute Pressure", 0x0B), ("Engine Oil Temperature", 0x5C), ("Engine Coolant Temperature", 0x05),
        ("Short Term Fuel Trim - Bank1", 0x06), ("Short Term Fuel Trim - Bank2", 0x08), ("Long Term Fuel Trim - Bank1", 0x07), ("Long Term Fuel Trim - Bank2", 0x09),
        ("Ambient Air Temperature", 0x46), ("Barometric Pressure", 0x33), ("Hybrid/EV Battery Pack Remaining Charge", 0x5B),
        ("Particulate Filter (PF) Bank1 Delta Pressure", 0x7A), ("Particulate Filter (PF) Bank1 Inlet Temperature", 0x7C), ("Intake Air Temperature", 0x0F),
        ("Exhaust Gas Temperature - Bank1 Sensor1", 0x78), ("Exhaust Gas Temperature - Bank2 Sensor1", 0x79), ("Control Module Voltage", 0x42)
    ]
    static let whole: Set<Int> = [0x0D, 0x0C, 0x23, 0x63, 0x0B, 0x5C, 0x05, 0x46, 0x33, 0x0F, 0x78, 0x79, 0x7C]

    /// Java's Math.round (half up).
    static func rnd(_ v: Double) -> Int { v.isFinite && abs(v) < 1e9 ? Int((v + 0.5).rounded(.down)) : 0 }
    static func r1(_ v: Double) -> Double { Double(rnd(v * 10)) / 10 }
    static func r2(_ v: Double) -> Double { Double(rnd(v * 100)) / 100 }

    /// Economic score 0-100 (same as the Android app and the trip details page); `ref` is this car's average km/L.
    static func ecoScore(_ t: Trip, ref: Double?) -> Int {
        var eff = 24.0   // score when the drive has no fuel data
        // reference economy: the rated mileage when one is set, otherwise the average passed in
        let anchor: Double? = Rated.km > 0 ? Rated.km : ref
        if let k = t.kmpl, let r = anchor, r > 0 { eff = 40 * max(0, min(1, (k / r - 0.6) / 0.8)) }
        let idleShare = t.durationS > 0 ? max(0, min(1, t.idleS / t.durationS)) : 0
        let idle = 20 * (1 - max(0, min(1, idleShare / 0.25)))
        let revs = max(0, 15 - Double((t.overRev ?? 0) + (t.coldRev ?? 0)) * 2)
        let per10 = Double((t.rapidAcc ?? 0) + (t.hardBrake ?? 0) + (t.suddenBrake ?? 0)) * 10 / max(t.distanceKm, 5)
        let smooth = max(0, 25 - per10 * 5)
        return Int(max(0, min(100, eff + idle + revs + smooth)))
    }

    /// Whole-trip workbook laid out like a "Driving records" file: a summary sheet and a second-by-second "Driving Details" sheet
    /// with 28 columns. Readings the car did not report are written as 0.
    static func tripBook(_ t: Trip, _ track: [TrackPoint], dep: String, arr: String, ecoRef: Double?) -> [XSheet] {
        let us = Locale(identifier: "en_US")
        let fmt = DateFormatter(); fmt.locale = us; fmt.dateFormat = "MMM d, yyyy 'at' h:mm\u{202F}a"
        let tm = DateFormatter(); tm.locale = us; tm.dateFormat = "HH:mm:ss"
        let end = t.end.timeIntervalSince1970 > 0 ? t.end : t.start
        let mins = rnd(t.durationS / 60)
        let speeds = track.map { $0.speed }
        let rpms = track.map { $0.rpm }
        func h(_ s: String) -> XC { XC(s, 2) }
        let avgSp: Double = speeds.isEmpty ? t.avgSpeed : speeds.reduce(0, +) / Double(speeds.count)
        let avgRpm: Double = rpms.isEmpty ? 0 : rpms.reduce(0, +) / Double(rpms.count)
        let s1: [[Any?]] = [
            [XC("Driving records", 3)],
            [h("Dep."), " " + dep, h("Arr."), " " + arr],
            [h("Departure time"), fmt.string(from: t.start), h("Arrival time"), fmt.string(from: end)],
            [h("Time"), mins == 1 ? "1 minute" : "\(mins) minutes", h("Dist."), r2(t.distanceKm)],
            [],
            [XC("General data", 4)],
            [h("Safety score"), h("Economic score"), h("Fuel efficiency"), h("Fuel Consumed")],
            [t.driveScore, ecoScore(t, ref: ecoRef), t.kmpl.map { r2($0) } ?? 0.0, r2(t.fuelL)],
            [],
            [h("Rapid Decel."), h("Rapid Acc."), h("Speeding"), h("Max Coolant Temp")],
            [(t.hardBrake ?? 0) + (t.suddenBrake ?? 0), t.rapidAcc ?? 0, t.overspeed ?? 0, rnd(t.maxCoolant ?? 0)],
            [],
            [h("Avg. speed"), h("Max Speed"), h("Avg. RPM"), h("Max RPM")],
            [r2(avgSp), rnd(max(t.maxSpeed, speeds.max() ?? 0)), r2(avgRpm), rnd(max(t.maxRpm ?? 0, rpms.max() ?? 0))]
        ] + (Rated.km > 0 ? [   // extra block only when a rated mileage is set
            [],
            [XC("Rated mileage", 4)],
            [h("Rated km/L"), h("Achieved km/L"), h("Vs rated %"), h("Extra fuel (L)")],
            [r2(Rated.km), t.kmpl.map { r2($0) } ?? 0.0, Rated.pct(t).map { r1($0) } ?? 0.0, Rated.extraFuel(t).map { r2($0) } ?? 0.0],
            [h("Main causes"), Rated.causes(t).isEmpty ? "-" : Rated.causes(t).joined(separator: "; ")]
        ] as [[Any?]] : [])
        var hdr: [Any?] = [h("Time"), h("Lat."), h("Lon.")]
        for c in detailCols { hdr.append(h(c.0)) }
        var s2: [[Any?]] = [[XC("Driving Details", 3)], hdr]
        for p in track {
            var row: [Any?] = [tm.string(from: Date(timeIntervalSince1970: p.t)), p.lat, p.lon]
            for (_, pid) in detailCols {
                let v: Double = pid == 0x0D ? p.speed : pid == 0x0C ? p.rpm : (p.pids?[String(format: "%X", pid)] ?? 0)
                row.append(whole.contains(pid) ? rnd(v) as Any : r1(v) as Any)
            }
            s2.append(row)
        }
        return [
            XSheet(name: "Driving records", rows: s1, merges: ["A1:D1", "A6:D6"] + (Rated.km > 0 ? ["A16:D16"] : []), widths: [31, 34, 24, 34]),
            XSheet(name: "Driving Details", rows: s2, merges: ["A1:AB1"], widths: [12] + Array(repeating: 14, count: 27))
        ]
    }
}

/// The car's rated mileage (km per litre) and how one trip compares with it. Same wording and maths as the Android app.
enum Rated {
    /// The rated km/L saved in the vehicle; 0 means the feature is off.
    /// Store is main-actor isolated; every caller (trip page, Excel export, share) runs on the main thread, so read it with assumeIsolated.
    static var km: Double { MainActor.assumeIsolated { Store.shared.vehicle.ratedKmpl } }
    /// This drive's economy as a percentage of the rating (100 = exactly on the rating); nil without a rating or fuel data.
    static func pct(_ t: Trip) -> Double? {
        guard km > 0, let k = t.kmpl else { return nil }   // need both a rating and a measured economy
        return k / km * 100                                 // achieved ÷ rated, as a percentage
    }
    /// Litres burnt above what the rating would have used for the same distance (negative = fuel saved).
    static func extraFuel(_ t: Trip) -> Double? {
        guard km > 0, t.distanceKm >= 0.5, t.fuelL > 0 else { return nil }   // too short or no fuel data: no figure
        return t.fuelL - t.distanceKm / km                                  // used minus what 17 km/L would have used
    }
    /// Habits that cost fuel on this drive, taken from the counters the trip already stores.
    static func causes(_ t: Trip) -> [String] {
        var c: [String] = []
        let idleShare = t.durationS > 0 ? t.idleS / t.durationS : 0   // fraction of the drive spent idling
        if idleShare >= 0.08 {                                        // 8 % or more counts as a cause
            let f = (t.idleFuel ?? 0) > 0.005 ? String(format: " (%.2f L)", t.idleFuel ?? 0) : ""   // litres burnt idling, when known
            c.append(String(format: "idling %.0f %% of the drive", idleShare * 100) + f)
        }
        let acc = t.rapidAcc ?? 0                                      // rapid accelerations
        if acc > 0 { c.append("\(acc) rapid acceleration" + (acc == 1 ? "" : "s")) }
        let br = (t.hardBrake ?? 0) + (t.suddenBrake ?? 0)             // hard + sudden brakes together
        if br > 0 { c.append("\(br) hard brake" + (br == 1 ? "" : "s")) }
        let sp = t.overspeed ?? 0                                      // speeding events
        if sp > 0 { c.append("\(sp) speeding event" + (sp == 1 ? "" : "s")) }
        let rv = (t.overRev ?? 0) + (t.coldRev ?? 0)                   // over-rev and cold-rev moments
        if rv > 0 { c.append("\(rv) high-rev moments") }
        return c
    }
    /// "90 % of rated 17 km/L"
    static func line(_ t: Trip) -> String? {
        guard let p = pct(t) else { return nil }
        return String(format: "%.0f %% of rated %@ km/L", p, String(format: "%g", (km * 10).rounded() / 10))
    }
}
