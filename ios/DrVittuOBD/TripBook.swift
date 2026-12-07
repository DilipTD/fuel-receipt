import Foundation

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
    private static func esc(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        return String(t.unicodeScalars.filter { $0.value >= 32 || $0 == "\n" || $0 == "\t" })
    }
    private static func col(_ i: Int) -> String {
        var n = i, s = ""
        repeat { s = String(UnicodeScalar(UInt8(65 + n % 26))) + s; n = n / 26 - 1 } while n >= 0
        return s
    }
    private static func num(_ d: Double) -> String {
        var s = String(format: "%.7f", d)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s == "-0" ? "0" : s
    }

    private static func sheetXml(_ sh: XSheet) -> String {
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
    private static let whole: Set<Int> = [0x0D, 0x0C, 0x23, 0x63, 0x0B, 0x5C, 0x05, 0x46, 0x33, 0x0F, 0x78, 0x79, 0x7C]

    /// Java's Math.round (half up).
    private static func rnd(_ v: Double) -> Int { v.isFinite && abs(v) < 1e9 ? Int((v + 0.5).rounded(.down)) : 0 }
    private static func r1(_ v: Double) -> Double { Double(rnd(v * 10)) / 10 }
    private static func r2(_ v: Double) -> Double { Double(rnd(v * 100)) / 100 }

    /// Economic score 0-100 (same as the Android app and the trip details page); `ref` is this car's average km/L.
    static func ecoScore(_ t: Trip, ref: Double?) -> Int {
        var eff = 24.0
        if let k = t.kmpl, let r = ref, r > 0 { eff = 40 * max(0, min(1, (k / r - 0.6) / 0.8)) }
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
        ]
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
            XSheet(name: "Driving records", rows: s1, merges: ["A1:D1", "A6:D6"], widths: [31, 34, 24, 34]),
            XSheet(name: "Driving Details", rows: s2, merges: ["A1:AB1"], widths: [12] + Array(repeating: 14, count: 27))
        ]
    }
}
