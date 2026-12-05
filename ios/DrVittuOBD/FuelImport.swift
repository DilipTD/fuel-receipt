// ═══════════════════════════════════════════════════════════
// FILE: FuelImport.swift
// WHAT: Fuel log import/export: Fuelio CSV, any CSV with named columns, and Excel (.xlsx) both
//        ways.
// DEBUG: Xlsx is a small reader/writer built in. Import shows wrong dates? see isDateFmt.
// ═══════════════════════════════════════════════════════════

import Foundation

/// Fuel log import and export, the same as the Android app: Fuelio CSV or any CSV with named columns, and Excel (.xlsx) both ways.
enum FuelImport {
    struct Row { var t: Date; var odo: Double; var qty: Double; var cost: Double; var full: Bool; var missed: Bool; var note: String; var place: String; var lat: Double?; var lon: Double? }
    struct Parsed { var rows: [Row]; var skipped: Int; var note: String }

    static func splitLine(_ s: String, _ delim: Character = ",") -> [String] {
        var out: [String] = []
        var cur = ""
        var q = false
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if q && c == "\"" && i + 1 < chars.count && chars[i + 1] == "\"" { cur.append("\""); i += 1 }
            else if c == "\"" { q.toggle() }
            else if c == delim && !q { out.append(cur); cur = "" }
            else { cur.append(c) }
            i += 1
        }
        out.append(cur)
        return out
    }

    private static let formats: [String] = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm", "dd/MM/yyyy HH:mm:ss", "dd/MM/yyyy HH:mm", "dd-MM-yyyy HH:mm",
        "dd.MM.yyyy HH:mm", "MM/dd/yyyy HH:mm", "yyyy-MM-dd", "dd MMM yyyy", "d MMM yyyy", "MMM d, yyyy", "dd/MM/yyyy", "dd-MM-yyyy", "dd.MM.yyyy", "MM/dd/yyyy", "yyyy/MM/dd"]

    private static func date(_ sIn: String, _ fileFormat: String?) -> Date? {
        let s = sIn.trimmingCharacters(in: .whitespaces)
        var tries: [String] = []
        if let f = fileFormat { tries.append(f) }
        tries.append(contentsOf: formats)
        for f in tries {
            let d = DateFormatter()
            d.locale = Locale(identifier: "en_US_POSIX")
            d.isLenient = false
            d.dateFormat = f
            if let t = d.date(from: s) {
                if !f.contains("HH") { return Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: t) ?? t }
                return t
            }
        }
        return nil
    }

    static func decode(_ b: Data) -> String {
        if b.count >= 2 && b[0] == 0xFF && b[1] == 0xFE { return String(data: b.dropFirst(2), encoding: .utf16LittleEndian) ?? "" }
        if b.count >= 2 && b[0] == 0xFE && b[1] == 0xFF { return String(data: b.dropFirst(2), encoding: .utf16BigEndian) ?? "" }
        return String(data: b, encoding: .utf8) ?? String(decoding: b, as: UTF8.self)
    }

    static func norm(_ h: String) -> String {
        var s = h.lowercased()
        while let r = s.range(of: "\\(.*?\\)", options: .regularExpression) { s.removeSubrange(r) }
        return String(s.filter { ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9") })
    }

    static func num(_ sIn: String) -> Double? {
        var s = String(sIn.trimmingCharacters(in: .whitespaces).filter { "0123456789,.-".contains($0) })
        if s.isEmpty || s == "-" { return nil }
        let c = s.lastIndex(of: ",")
        let d = s.lastIndex(of: ".")
        if let c = c, let d = d {
            if c > d { s = s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") } else { s = s.replacingOccurrences(of: ",", with: "") }
        } else if c != nil {
            if s.range(of: "^-?\\d{1,3}(,\\d{3})+$", options: .regularExpression) != nil { s = s.replacingOccurrences(of: ",", with: "") }
            else { s = s.replacingOccurrences(of: ",", with: ".") }
        }
        return Double(s)
    }

    private static func delimiterOf(_ line: String) -> Character {
        var best: Character = ","
        var n = -1
        for c in [",", ";", "\t", "|"] as [Character] {
            var q = false
            var k = 0
            for ch in line { if ch == "\"" { q.toggle() } else if ch == c && !q { k += 1 } }
            if k > n { n = k; best = c }
        }
        return best
    }

    private static let dateNames: Set<String> = ["date", "data", "datum", "fecha", "datetime", "day", "filldate", "refueldate"]
    private static let odoNames: Set<String> = ["odo", "odometer", "mileage", "odometerkm", "odokm", "km", "distance", "odom"]
    private static let fuelNames: Set<String> = ["fuel", "litres", "liters", "litre", "liter", "quantity", "volume", "qty", "fuelqty", "fuelquantity", "fuelvolume", "fuell"]
    private static let priceNames: Set<String> = ["price", "cost", "total", "totalcost", "totalprice", "amount", "totalamount", "pricetotal", "fuelcost"]
    private static let unitPriceNames: Set<String> = ["volumeprice", "priceperlitre", "priceperliter", "unitprice", "rate", "priceperunit", "ppl"]

    private static func colOf(_ head: [String], _ names: Set<String>) -> Int {
        head.map { norm($0) }.firstIndex { names.contains($0) } ?? -1
    }

    private static func isSection(_ line: String, _ name: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"")).lowercased() == name.lowercased()
    }

    static func parse(_ textIn: String) -> Parsed {
        var text = textIn
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let lines: [String] = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        var distUnit = 0
        var fuelUnit = 0
        var dateFmt: String? = nil
        if let vi = lines.firstIndex(where: { isSection($0, "## Vehicle") }), vi + 2 < lines.count {
            let h = splitLine(lines[vi + 1])
            let v = splitLine(lines[vi + 2])
            func g(_ n: String) -> String? { guard let i = h.firstIndex(of: n), i < v.count else { return nil }; return v[i] }
            distUnit = Int(g("DistUnit") ?? "") ?? 0
            fuelUnit = Int(g("FuelUnit") ?? "") ?? 0
            if let f = g("ImportCSVDateFormat"), !f.trimmingCharacters(in: .whitespaces).isEmpty { dateFmt = f }
        }
        var start = -1
        if let li = lines.firstIndex(where: { isSection($0, "## Log") }) { start = li + 1 }
        else {
            for k in 0..<min(lines.count, 40) where !lines[k].trimmingCharacters(in: .whitespaces).isEmpty {
                let h = splitLine(lines[k], delimiterOf(lines[k]))
                if colOf(h, dateNames) >= 0 && colOf(h, odoNames) >= 0 && colOf(h, fuelNames) >= 0 { start = k; break }
            }
        }
        if start < 0 {
            guard let first = lines.first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return Parsed(rows: [], skipped: 0, note: "The file is empty") }
            let cols = splitLine(first, delimiterOf(first)).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(12).joined(separator: ", ")
            return Parsed(rows: [], skipped: 0, note: "This is not a fuel log. Columns found: " + cols)
        }
        if start >= lines.count { return Parsed(rows: [], skipped: 0, note: "No fuel log found in this file") }
        let delim = delimiterOf(lines[start])
        let head = splitLine(lines[start], delim).map { $0.trimmingCharacters(in: .whitespaces) }
        let cD = colOf(head, dateNames), cO = colOf(head, odoNames), cQ = colOf(head, fuelNames)
        let cP = colOf(head, priceNames), cU = colOf(head, unitPriceNames)
        let cF = colOf(head, ["full", "fulltank", "tankfull", "isfull"])
        let cN = colOf(head, ["notes", "note", "comment", "comments", "remarks"])
        let cC = colOf(head, ["city", "station", "place", "location", "stationname"])
        let cLa = colOf(head, ["latitude", "lat"])
        let cLo = colOf(head, ["longitude", "lon", "lng", "long"])
        let cM = colOf(head, ["missed", "missedfill", "missing"])
        if cD < 0 || cO < 0 || cQ < 0 {
            var miss: [String] = []
            if cD < 0 { miss.append("Date") }
            if cO < 0 { miss.append("Odometer") }
            if cQ < 0 { miss.append("Fuel quantity") }
            return Parsed(rows: [], skipped: 0, note: "Missing column: " + miss.joined(separator: ", ") + ". Columns found: " + head.filter { !$0.isEmpty }.prefix(12).joined(separator: ", "))
        }
        let oh = head[cO].lowercased(), fh = head[cQ].lowercased()
        if oh.range(of: "\\b(mi|miles?)\\b", options: .regularExpression) != nil { distUnit = 1 }
        if fh.contains("gal") { fuelUnit = (fh.contains("uk") || fh.contains("imp")) ? 2 : 1 }
        let km: Double = distUnit == 1 ? 1.609344 : 1
        let litre: Double = fuelUnit == 1 ? 3.785411784 : (fuelUnit == 2 ? 4.54609 : 1)
        var rows: [Row] = []
        var skipped = 0
        for k in (start + 1)..<lines.count {
            let ln = lines[k]
            let tr = ln.trimmingCharacters(in: .whitespaces)
            if tr.isEmpty { continue }
            if tr.hasPrefix("\"##") || tr.hasPrefix("##") { break }
            let f = splitLine(ln, delim)
            func s(_ i: Int) -> String { i >= 0 && i < f.count ? f[i].trimmingCharacters(in: .whitespaces) : "" }
            let ds = s(cD)
            var t = date(ds, dateFmt)
            if t == nil, let n = Int64(ds) {
                if n > 100_000_000_000 { t = Date(timeIntervalSince1970: Double(n) / 1000) } else if n > 1_000_000_000 { t = Date(timeIntervalSince1970: Double(n)) }
            }
            let odo = num(s(cO)), q = num(s(cQ))
            var cost: Double? = cP >= 0 ? num(s(cP)) : nil
            if cost == nil, cU >= 0, let q = q, let u = num(s(cU)) { cost = u * q }
            guard let tt = t, let o = odo, let qq = q, qq > 0 else { skipped += 1; continue }
            let fullS = s(cF).lowercased()
            let full = cF >= 0 ? !["0", "false", "no", "n", "partial"].contains(fullS) : true
            let missed = cM >= 0 && ["1", "true", "yes", "y"].contains(s(cM).lowercased())
            rows.append(Row(t: tt, odo: o * km, qty: qq * litre, cost: cost ?? 0, full: full, missed: missed, note: s(cN), place: s(cC), lat: num(s(cLa)), lon: num(s(cLo))))
        }
        var note = ""
        if distUnit == 1 || fuelUnit != 0 {
            let fu = fuelUnit == 1 ? "US gallons" : (fuelUnit == 2 ? "UK gallons" : "litres")
            note = "Converted from " + (distUnit == 1 ? "miles" : "km") + " and " + fu
        }
        return Parsed(rows: rows, skipped: skipped, note: note)
    }

    // MARK: duplicates and import

    private static func isDup(_ r: Row, _ ex: [FuelLog]) -> Bool {
        ex.contains { abs($0.date.timeIntervalSince(r.t)) < 36 * 3600 && abs($0.odo - r.odo) < 1 && abs($0.litres - r.qty) < 0.05 }
    }
    static func duplicates(_ rows: [Row], _ ex: [FuelLog]) -> Int { rows.filter { isDup($0, ex) }.count }

    @MainActor static func importRows(_ rows: [Row], into store: Store) -> (added: Int, dup: Int) {
        var ex = store.fuel
        var added = 0, dup = 0
        for r in rows {
            if isDup(r, ex) { dup += 1; continue }
            var l = FuelLog(date: r.t, odo: r.odo, litres: r.qty, cost: r.cost, full: r.full, station: r.place)
            l.lat = r.lat; l.lon = r.lon
            l.note = r.note.isEmpty ? nil : r.note
            l.missed = r.missed ? true : nil
            ex.append(l); added += 1
        }
        if added > 0 { store.fuel = ex; store.repriceTrips(); store.autoCalibrate() }
        return (added, dup)
    }

    // MARK: export (Fuelio layout)

    static let columns: [String] = ["Date", "Odo (km)", "Fuel (l)", "Full", "Price", "km/l", "latitude", "longitude", "City", "Notes", "Missed", "TankNumber", "FuelType",
        "VolumePrice", "StationID", "ExcludeDistance", "UniqueId", "TankCalc", "Weather", "guid", "lastupdated"]

    private static func r2(_ v: Double) -> Double { (v * 100).rounded() / 100 }

    /// One line per fill-up, oldest first; km/l like Fuelio (distance since previous full tank / fuel since then).
    static func logRows(_ logs: [FuelLog]) -> [[Any]] {
        var out: [[Any]] = []
        var prevFullOdo: Double? = nil
        var carry = 0.0
        let sorted = logs.sorted { $0.date < $1.date }
        for (i, l) in sorted.enumerated() {
            let missed = l.missed ?? false
            var kml = 0.0
            if l.full && !missed {
                if let p = prevFullOdo, l.odo > p, l.litres + carry > 0 { kml = (l.odo - p) / (l.litres + carry) }
                prevFullOdo = l.odo
                carry = 0
            } else { carry += l.litres }
            let ppu: Double = l.litres > 0 ? r2(l.cost / l.litres) : 0
            var row: [Any] = [l.date.text("yyyy-MM-dd HH:mm"), r2(l.odo), r2(l.litres), l.full ? 1 : 0, r2(l.cost), kml]
            row.append(l.lat.map { $0 as Any } ?? "")
            row.append(l.lon.map { $0 as Any } ?? "")
            row.append(l.station)
            row.append(l.note ?? "")
            row.append(missed ? 1 : 0)
            row.append(contentsOf: [1, 0, ppu, 0, 0, i + 1, 0, "", "", 0] as [Any])
            out.append(row)
        }
        return out
    }

    private static func q(_ x: String) -> String { "\"" + x.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }

    static func csv(_ vehicle: String, _ logs: [FuelLog]) -> String {
        var s = "\"## Vehicle\"\n\"Name\",\"DistUnit\",\"FuelUnit\",\"ConsumptionUnit\",\"ImportCSVDateFormat\"\n"
        s += q(vehicle) + ",\"0\",\"0\",\"0\",\"yyyy-MM-dd HH:mm\"\n\"## Log\"\n"
        s += columns.map { q($0) }.joined(separator: ",") + "\n"
        for r in logRows(logs) {
            var cells: [String] = []
            for (i, v) in r.enumerated() {
                if let d = v as? Double { cells.append(q(i == 5 ? String(format: "%.6f", d) : (i == 6 || i == 7 ? "\(d)" : String(format: "%.2f", d)))) }
                else { cells.append(q("\(v)")) }
            }
            s += cells.joined(separator: ",") + "\n"
        }
        return s
    }

    static func xlsx(_ vehicle: String, _ logs: [FuelLog], _ label: String) -> URL? {
        var rows: [[Any]] = [["## Vehicle"], ["Name", "DistUnit", "FuelUnit", "ConsumptionUnit", "ImportCSVDateFormat"], [vehicle, 0, 0, 0, "yyyy-MM-dd HH:mm"], ["## Log"], columns]
        rows.append(contentsOf: logRows(logs))
        let data = Xlsx.book([(String(label.prefix(31)), rows)])
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(label + ".xlsx")
        return (try? data.write(to: u)) != nil ? u : nil
    }

    // MARK: xlsx reading

    private static func unxml(_ s: String) -> String {
        s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'").replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func matches(_ pattern: String, _ s: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { i -> String in let r = m.range(at: i); return r.location == NSNotFound ? "" : ns.substring(with: r) }
        }
    }

    private static func first(_ pattern: String, _ s: String) -> String? { matches(pattern, s).first.map { $0.count > 1 ? $0[1] : "" } }

    private static func colIndex(_ ref: String) -> Int {
        var n = 0
        for c in ref.unicodeScalars { if c.value >= 65 && c.value <= 90 { n = n * 26 + Int(c.value - 64) } else { break } }
        return n - 1
    }

    private static func isDateFmt(_ id: Int, _ custom: [Int: String]) -> Bool {
        if (14...22).contains(id) || (45...47).contains(id) { return true }
        guard var c = custom[id] else { return false }
        for p in ["\"[^\"]*\"", "\\\\.", "\\[[^\\]]*\\]"] { c = c.replacingOccurrences(of: p, with: "", options: .regularExpression) }
        c = c.lowercased()
        return c.range(of: "[dmyhs]", options: .regularExpression) != nil && !c.contains("general")
    }

    /// First sheet of an .xlsx rebuilt as CSV text the parser understands; date cells become "yyyy-MM-dd HH:mm".
    static func fromXlsx(_ data: Data) -> String {
        let parts = AndroidImport.unzip(data)
        func part(_ n: String) -> String? { parts[n].map { String(decoding: $0, as: UTF8.self) } }
        var shared: [String] = []
        if let x = part("xl/sharedStrings.xml") {
            for m in matches("<si\\b[^>]*?(?:/>|>(.*?)</si>)", x) {
                shared.append(matches("<t\\b[^>]*?(?:/>|>(.*?)</t>)", m[1]).map { unxml($0[1]) }.joined())
            }
        }
        var custom: [Int: String] = [:]
        var xfDate: [Bool] = []
        if let x = part("xl/styles.xml") {
            for m in matches("<numFmt\\b([^>]*?)/?>", x) {
                guard let id = Int(first("numFmtId=\"(\\d+)\"", m[1]) ?? "") else { continue }
                if let code = first("formatCode=\"([^\"]*)\"", m[1]) { custom[id] = unxml(code) }
            }
            let xfs = first("<cellXfs\\b[^>]*>(.*?)</cellXfs>", x) ?? ""
            for m in matches("<xf\\b([^>]*?)(?:/>|>.*?</xf>)", xfs) {
                let id = Int(first("numFmtId=\"(\\d+)\"", m[1]) ?? "") ?? 0
                xfDate.append(isDateFmt(id, custom))
            }
        }
        guard let sheetName = parts.keys.filter({ $0.hasPrefix("xl/worksheets/sheet") }).sorted().first, let sx = part(sheetName) else { return "" }
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm"
        fmt.timeZone = TimeZone(identifier: "UTC")
        var out = ""
        for rm in matches("<row\\b[^>]*?(?:/>|>(.*?)</row>)", sx) {
            var cells: [String] = []
            for cm in matches("<c\\b([^>]*?)(?:/>|>(.*?)</c>)", rm[1]) {
                let at = cm[1], body = cm[2]
                guard let ref = first("\\br=\"([A-Z]+)\\d+\"", at) else { continue }
                let type = first("\\bt=\"([a-zA-Z]+)\"", at)
                let style = Int(first("\\bs=\"(\\d+)\"", at) ?? "") ?? 0
                let v = first("<v>(.*?)</v>", body)
                var text: String
                if type == "s" { text = Int(v ?? "").flatMap { $0 < shared.count ? shared[$0] : nil } ?? "" }
                else if type == "inlineStr" { text = matches("<t\\b[^>]*?(?:/>|>(.*?)</t>)", body).map { unxml($0[1]) }.joined() }
                else if type == "b" { text = v == "1" ? "1" : "0" }
                else { text = unxml(v ?? "") }
                if type == nil || type == "n", let d = Double(text), style < xfDate.count, xfDate[style] {
                    let secs: Double = ((d - 25569) * 86400 / 60).rounded() * 60
                    text = fmt.string(from: Date(timeIntervalSince1970: secs))
                }
                let ci = colIndex(ref)
                while cells.count <= ci { cells.append("") }
                if ci >= 0 { cells[ci] = text }
            }
            out += cells.map { q($0) }.joined(separator: ",") + "\n"
        }
        return out
    }

    /// CSV (any encoding) or Excel .xlsx.
    static func decodeAny(_ b: Data) -> String {
        if b.count > 4 && b[0] == 0x50 && b[1] == 0x4B { return fromXlsx(b) }
        return decode(b)
    }
}

/// Minimal Excel writer (inline strings, stored zip).
enum Xlsx {
    private static func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
    private static func col(_ i: Int) -> String { var n = i; var s = ""; repeat { s = String(UnicodeScalar(65 + n % 26)!) + s; n = n / 26 - 1 } while n >= 0; return s }

    static func sheet(_ rows: [[Any]]) -> String {
        var x = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>"
        for (r, row) in rows.enumerated() {
            x += "<row r=\"\(r + 1)\">"
            for (c, v) in row.enumerated() {
                let ref = col(c) + "\(r + 1)"
                if let d = v as? Double { x += "<c r=\"\(ref)\"><v>\(d)</v></c>" }
                else if let i = v as? Int { x += "<c r=\"\(ref)\"><v>\(i)</v></c>" }
                else {
                    let s = "\(v)"
                    if s.isEmpty { continue }
                    x += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t>" + esc(s) + "</t></is></c>"
                }
            }
            x += "</row>"
        }
        return x + "</sheetData></worksheet>"
    }

    static func book(_ sheets: [(String, [[Any]])]) -> Data {
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        var types = head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>"
        var wb = head + "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets>"
        var rels = head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        var files: [(String, Data)] = []
        for (i, s) in sheets.enumerated() {
            let n = i + 1
            types += "<Override PartName=\"/xl/worksheets/sheet\(n).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
            wb += "<sheet name=\"" + esc(s.0) + "\" sheetId=\"\(n)\" r:id=\"rId\(n)\"/>"
            rels += "<Relationship Id=\"rId\(n)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\(n).xml\"/>"
            files.append(("xl/worksheets/sheet\(n).xml", Data(sheet(s.1).utf8)))
        }
        types += "</Types>"
        wb += "</sheets></workbook>"
        rels += "</Relationships>"
        let root = head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
        var all: [(String, Data)] = [("[Content_Types].xml", Data(types.utf8)), ("_rels/.rels", Data(root.utf8)), ("xl/workbook.xml", Data(wb.utf8)), ("xl/_rels/workbook.xml.rels", Data(rels.utf8))]
        all.append(contentsOf: files)
        return Zip.stored(all)
    }
}
