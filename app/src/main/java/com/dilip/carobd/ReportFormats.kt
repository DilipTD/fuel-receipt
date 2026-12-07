package com.dilip.carobd

import android.content.Context
import java.io.ByteArrayOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/** One line of a report, kept so the same report can be written as PDF and as an Excel sheet. kind: 0 heading, 1 key/value, 2 text, 3 table. */
class Op(val kind: Int, val a: String = "", val b: String = "", val headers: List<String> = emptyList(), val rows: List<List<String>> = emptyList())

/** Report output format chosen by the user: PDF, Excel (.xlsx) or both. */
object ReportFmt {
    const val PDF = "pdf"; const val XLSX = "xlsx"; const val BOTH = "both"
    fun pdf() = Prefs.reportFormat != XLSX
    fun xlsx() = Prefs.reportFormat != PDF
    val label get() = when (Prefs.reportFormat) { XLSX -> "Excel"; BOTH -> "PDF + Excel"; else -> "PDF" }

    fun writeXlsx(ctx: Context, name: String, title: String, sub: String, ops: List<Op>): String? {
        val os = Exporter.open(ctx, name, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet") ?: return null
        return try { os.use { it.write(XlsxWriter.build(title, sub, ops)) }; "Downloads/CarOBD/$name" } catch (_: Exception) { null }
    }

    /** Splits CSV text (with quoted fields) into rows. Lines starting with # are dropped. */
    fun parseCsv(text: String): List<List<String>> {
        val out = ArrayList<List<String>>()
        for (line in text.lines()) {
            if (line.isBlank() || line.startsWith("#")) continue
            val cells = ArrayList<String>(); val sb = StringBuilder(); var q = false; var i = 0
            while (i < line.length) {
                val ch = line[i]
                when {
                    ch == '"' && q && i + 1 < line.length && line[i + 1] == '"' -> { sb.append('"'); i++ }
                    ch == '"' -> q = !q
                    ch == ',' && !q -> { cells += sb.toString(); sb.setLength(0) }
                    else -> sb.append(ch)
                }
                i++
            }
            cells += sb.toString(); out += cells
        }
        return out
    }

    /** Saves a table (first row = headers) in the chosen format(s). Wide tables are split over several PDF tables. */
    fun exportTable(ctx: Context, base: String, title: String, sub: String, headers: List<String>, rows: List<List<String>>, only: String? = null): String? {
        val b = PdfBuilder(title, sub)
        b.text("${rows.size} row${if (rows.size == 1) "" else "s"}")
        if (headers.size <= 7) b.table(headers, rows)
        else {
            var from = 1
            while (from < headers.size) {
                val to = minOf(from + 5, headers.size)
                val cols = listOf(0) + (from until to)
                b.heading("Columns ${from + 1}–$to")
                b.table(cols.map { headers[it] }, rows.map { r -> cols.map { r.getOrElse(it) { "" } } })
                from = to
            }
        }
        return b.save(ctx, "$base.pdf", headers, rows, only)
    }

    fun exportCsvText(ctx: Context, base: String, title: String, sub: String, csv: String): String? {
        val all = parseCsv(csv)
        if (all.isEmpty()) return null
        return exportTable(ctx, base, title, sub, all.first(), all.drop(1))
    }
}

/** Minimal .xlsx writer (no library): one sheet, bold headings, numbers stored as numbers. */
object XlsxWriter {
    private fun esc(s: String) = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")
        .filter { it.code >= 32 || it == '\n' || it == '\t' }
    private fun col(i: Int): String { var n = i; var s = ""; do { s = ('A' + n % 26) + s; n = n / 26 - 1 } while (n >= 0); return s }
    private val num = Regex("-?(0|[1-9][0-9]*)(\\.[0-9]+)?")

    private fun cell(r: Int, c: Int, v: String, style: Int): String {
        val ref = col(c) + r
        val clean = v.replace(",", "")
        return if ((style == 0 || style == 1) && clean.length <= 15 && num.matches(clean) && v.count { it == ',' } in 0..4 && !v.startsWith(",")) "<c r=\"$ref\"${if (style != 0) " s=\"$style\"" else ""}><v>$clean</v></c>"
        else "<c r=\"$ref\" t=\"inlineStr\"${if (style != 0) " s=\"$style\"" else ""}><is><t xml:space=\"preserve\">${esc(v)}</t></is></c>"
    }

    fun build(title: String, sub: String, ops: List<Op>): ByteArray {
        val rows = StringBuilder(); var r = 0
        fun row(vararg cells: Pair<String, Int>) { r++; rows.append("<row r=\"$r\">"); cells.forEachIndexed { i, (v, s) -> rows.append(cell(r, i, v, s)) }; rows.append("</row>") }
        row(title to 3); if (sub.isNotBlank()) row(sub to 0); row("${AppInfo.NAME} v${AppInfo.VERSION} · ${AppInfo.DEVELOPER}" to 0); r++
        for (op in ops) when (op.kind) {
            0 -> { r++; row(op.a to 1) }
            1 -> row(op.a to 0, op.b to 1)
            2 -> row(op.a to 2)
            else -> {
                row(*op.headers.map { it to 1 }.toTypedArray())
                for (rw in op.rows) row(*rw.map { it to 0 }.toTypedArray())
                r++
            }
        }
        val sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
            "<cols><col min=\"1\" max=\"1\" width=\"34\" customWidth=\"1\"/><col min=\"2\" max=\"12\" width=\"18\" customWidth=\"1\"/></cols><sheetData>$rows</sheetData></worksheet>"
        val styles = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
            "<fonts count=\"3\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font><font><b/><sz val=\"11\"/><name val=\"Calibri\"/></font><font><b/><sz val=\"16\"/><name val=\"Calibri\"/></font></fonts>" +
            "<fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills>" +
            "<borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders>" +
            "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>" +
            "<cellXfs count=\"4\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/><xf numFmtId=\"0\" fontId=\"1\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\"/>" +
            "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyAlignment=\"1\"><alignment wrapText=\"1\" vertical=\"top\"/></xf>" +
            "<xf numFmtId=\"0\" fontId=\"2\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\"/></cellXfs></styleSheet>"
        val bo = ByteArrayOutputStream()
        ZipOutputStream(bo).use { z ->
            fun put(n: String, s: String) { z.putNextEntry(ZipEntry(n)); z.write(s.toByteArray(Charsets.UTF_8)); z.closeEntry() }
            put("[Content_Types].xml", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
                "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
                "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>" +
                "<Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" +
                "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/></Types>")
            put("_rels/.rels", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
                "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>")
            put("xl/workbook.xml", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">" +
                "<sheets><sheet name=\"Report\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>")
            put("xl/_rels/workbook.xml.rels", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
                "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/>" +
                "<Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>")
            put("xl/styles.xml", styles)
            put("xl/worksheets/sheet1.xml", sheet)
        }
        return bo.toByteArray()
    }
}

/** A styled cell: [s] 0 plain, 1 centred, 2 grey bold header, 3 bold 14 pt title, 4 bold centred, 5 date (dd-mm-yyyy). */
class XC(val v: Any?, val s: Int = 1)

/** One sheet of a multi-sheet workbook. Plain values are centred; use [XC] for headers and titles. */
class XSheet(val name: String, val rows: List<List<Any?>>, val merges: List<String> = emptyList(), val widths: List<Int> = emptyList(), val defaultStyle: Int = 1)

/** Multi-sheet .xlsx writer (no library). Numbers stay numbers so Excel can sort and chart them. */
object XlsxBook {
    private fun esc(s: String) = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")
        .filter { it.code >= 32 || it == '\n' || it == '\t' || it.code > 127 }
    private fun col(i: Int): String { var n = i; var s = ""; do { s = ('A' + n % 26) + s; n = n / 26 - 1 } while (n >= 0); return s }

    private fun sheetXml(sh: XSheet): String {
        val sb = StringBuilder("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">")
        if (sh.widths.isNotEmpty()) {
            sb.append("<cols>")
            sh.widths.forEachIndexed { i, w -> sb.append("<col min=\"${i + 1}\" max=\"${i + 1}\" width=\"$w\" customWidth=\"1\"/>") }
            sb.append("</cols>")
        }
        sb.append("<sheetData>")
        sh.rows.forEachIndexed { ri, row ->
            sb.append("<row r=\"${ri + 1}\">")
            row.forEachIndexed { ci, cell ->
                val v = if (cell is XC) cell.v else cell
                val st = if (cell is XC) cell.s else sh.defaultStyle
                if (v == null) return@forEachIndexed
                val ref = col(ci) + (ri + 1)
                when (v) {
                    is Int, is Long -> sb.append("<c r=\"$ref\" s=\"$st\"><v>$v</v></c>")
                    is Double -> if (v.isNaN() || v.isInfinite()) sb.append("<c r=\"$ref\" s=\"$st\"/>") else sb.append("<c r=\"$ref\" s=\"$st\"><v>${java.math.BigDecimal(v).setScale(7, java.math.RoundingMode.HALF_UP).stripTrailingZeros().toPlainString()}</v></c>")
                    else -> sb.append("<c r=\"$ref\" t=\"inlineStr\" s=\"$st\"><is><t xml:space=\"preserve\">${esc(v.toString())}</t></is></c>")
                }
            }
            sb.append("</row>")
        }
        sb.append("</sheetData>")
        if (sh.merges.isNotEmpty()) sb.append("<mergeCells count=\"${sh.merges.size}\">" + sh.merges.joinToString("") { "<mergeCell ref=\"$it\"/>" } + "</mergeCells>")
        sb.append("</worksheet>")
        return sb.toString()
    }

    fun build(sheets: List<XSheet>): ByteArray {
        val styles = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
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
        val bo = ByteArrayOutputStream()
        ZipOutputStream(bo).use { z ->
            fun put(n: String, s: String) { z.putNextEntry(ZipEntry(n)); z.write(s.toByteArray(Charsets.UTF_8)); z.closeEntry() }
            val ct = StringBuilder("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
                "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
                "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>" +
                "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>")
            sheets.indices.forEach { ct.append("<Override PartName=\"/xl/worksheets/sheet${it + 1}.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>") }
            put("[Content_Types].xml", ct.append("</Types>").toString())
            put("_rels/.rels", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
                "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>")
            put("xl/workbook.xml", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets>" +
                sheets.mapIndexed { i, s -> "<sheet name=\"${esc(s.name.take(31))}\" sheetId=\"${i + 1}\" r:id=\"rId${i + 1}\"/>" }.joinToString("") + "</sheets></workbook>")
            put("xl/_rels/workbook.xml.rels", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
                sheets.indices.joinToString("") { "<Relationship Id=\"rId${it + 1}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet${it + 1}.xml\"/>" } +
                "<Relationship Id=\"rId${sheets.size + 1}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>")
            put("xl/styles.xml", styles)
            sheets.forEachIndexed { i, s -> put("xl/worksheets/sheet${i + 1}.xml", sheetXml(s)) }
        }
        return bo.toByteArray()
    }

    /** Column order of the "Driving Details" sheet, exactly as in a "Driving records" file: header and the OBD PID behind it (0 = not a PID). */
    val DETAIL_COLS: List<Pair<String, Int>> = listOf(
        "Vehicle Speed Sensor" to 0x0D, "Engine RPM" to 0x0C, "Accelerator Pedal Position D" to 0x49, "Absolute Throttle Position" to 0x11,
        "Fuel Rail Pressure" to 0x23, "Air Flow Rate from Mass Air Flow Sensor" to 0x10, "Fuel Level Input" to 0x2F, "Engine Reference Torque" to 0x63,
        "Calculated Engine Load Value" to 0x04, "Intake Manifold Absolute Pressure" to 0x0B, "Engine Oil Temperature" to 0x5C, "Engine Coolant Temperature" to 0x05,
        "Short Term Fuel Trim - Bank1" to 0x06, "Short Term Fuel Trim - Bank2" to 0x08, "Long Term Fuel Trim - Bank1" to 0x07, "Long Term Fuel Trim - Bank2" to 0x09,
        "Ambient Air Temperature" to 0x46, "Barometric Pressure" to 0x33, "Hybrid/EV Battery Pack Remaining Charge" to 0x5B,
        "Particulate Filter (PF) Bank1 Delta Pressure" to 0x7A, "Particulate Filter (PF) Bank1 Inlet Temperature" to 0x7C, "Intake Air Temperature" to 0x0F,
        "Exhaust Gas Temperature - Bank1 Sensor1" to 0x78, "Exhaust Gas Temperature - Bank2 Sensor1" to 0x79, "Control Module Voltage" to 0x42
    )
    private val WHOLE = setOf(0x0D, 0x0C, 0x23, 0x63, 0x0B, 0x5C, 0x05, 0x46, 0x33, 0x0F, 0x78, 0x79, 0x7C)

    private fun r1(v: Double) = Math.round(v * 10.0) / 10.0
    private fun r2(v: Double) = Math.round(v * 100.0) / 100.0

    /**
     * Economic score 0-100, built from what saves fuel in this car (same as the iPhone app):
     *  40 fuel economy of the drive against the rated mileage (or this car's own average when none is set) (equal = 20, 40 % better = 40; no fuel data = 24)
     *  20 idling (none = 20, a quarter of the drive or more = 0)
     *  15 engine revs (each over-rev or cold-rev takes 2)
     *  25 smoothness: rapid acceleration and hard braking per 10 km
     */
    fun ecoScore(t: Trip): Int {
        var eff = 24.0
        val k = t.kmpl; val ref = Rated.km().takeIf { it > 0 } ?: try { ObdManager.longTermKmpl() } catch (_: Exception) { null }
        if (k != null && ref != null && ref > 0) eff = 40.0 * ((k / ref - 0.6) / 0.8).coerceIn(0.0, 1.0)
        val idleShare = if (t.durationS > 0) (t.idleS / t.durationS).coerceIn(0.0, 1.0) else 0.0
        val idle = 20.0 * (1.0 - (idleShare / 0.25).coerceIn(0.0, 1.0))
        val revs = (15.0 - (t.overRev + t.coldRev) * 2.0).coerceAtLeast(0.0)
        val per10 = (t.rapidAcc + t.hardBrake + t.suddenBrake) * 10.0 / maxOf(t.distanceKm, 5.0)
        val smooth = (25.0 - per10 * 5.0).coerceAtLeast(0.0)
        return (eff + idle + revs + smooth).coerceIn(0.0, 100.0).toInt()
    }

    /**
     * Whole-trip workbook laid out like a "Driving records" file: a summary sheet and a second-by-second "Driving Details" sheet
     * with 28 columns. Readings the car did not report are written as 0, as in the original files.
     */
    fun tripBook(t: Trip, track: List<TrackPoint>, dep: String, arr: String): List<XSheet> {
        val loc = java.util.Locale.US
        val fmt = java.text.SimpleDateFormat("MMM d, yyyy 'at' h:mm\u202fa", loc)
        val tm = java.text.SimpleDateFormat("HH:mm:ss", loc)
        val end = if (t.end > 0) t.end else t.start
        val mins = Math.round(t.durationS / 60.0).toInt()
        val speeds = track.map { it.speed }
        val rpms = track.map { it.rpm }
        fun h(s: String) = XC(s, 2)
        val s1 = listOf(
            listOf(XC("Driving records", 3)),
            listOf(h("Dep."), " $dep", h("Arr."), " $arr"),
            listOf(h("Departure time"), fmt.format(java.util.Date(t.start)), h("Arrival time"), fmt.format(java.util.Date(end))),
            listOf(h("Time"), if (mins == 1) "1 minute" else "$mins minutes", h("Dist."), r2(t.distanceKm)),
            listOf(),
            listOf(XC("General data", 4)),
            listOf(h("Safety score"), h("Economic score"), h("Fuel efficiency"), h("Fuel Consumed")),
            listOf(t.score, ecoScore(t), t.kmpl?.let { r2(it) } ?: 0.0, r2(t.fuel)),
            listOf(),
            listOf(h("Rapid Decel."), h("Rapid Acc."), h("Speeding"), h("Max Coolant Temp")),
            listOf(t.hardBrake + t.suddenBrake, t.rapidAcc, t.overspeed, Math.round(t.maxCoolant).toInt()),
            listOf(),
            listOf(h("Avg. speed"), h("Max Speed"), h("Avg. RPM"), h("Max RPM")),
            listOf(r2(if (speeds.isNotEmpty()) speeds.average() else t.avgSpeed), Math.round(maxOf(t.maxSpeed, speeds.maxOrNull() ?: 0.0)).toInt(),
                r2(if (rpms.isNotEmpty()) rpms.average() else 0.0), Math.round(maxOf(t.maxRpm, rpms.maxOrNull() ?: 0.0)).toInt())
        ) + (if (Rated.km() > 0) listOf(
            listOf(),
            listOf(XC("Rated mileage", 4)),
            listOf(h("Rated km/L"), h("Achieved km/L"), h("Vs rated %"), h("Extra fuel (L)")),
            listOf(r2(Rated.km()), t.kmpl?.let { r2(it) } ?: 0.0, Rated.pct(t)?.let { r1(it) } ?: 0.0, Rated.extraFuel(t)?.let { r2(it) } ?: 0.0),
            listOf(h("Main causes"), Rated.causes(t).joinToString("; ").ifEmpty { "-" })
        ) else emptyList())
        val s2 = ArrayList<List<Any?>>()
        s2.add(listOf(XC("Driving Details", 3)))
        s2.add(listOf(h("Time"), h("Lat."), h("Lon.")) + DETAIL_COLS.map { h(it.first) })
        for (p in track) {
            val row = ArrayList<Any?>()
            row.add(tm.format(java.util.Date(p.t))); row.add(p.lat ?: 0); row.add(p.lon ?: 0)
            for ((_, pid) in DETAIL_COLS) {
                val v = when (pid) { 0x0D -> p.speed; 0x0C -> p.rpm; else -> p.pids?.get(pid) ?: 0.0 }
                row.add(if (pid in WHOLE) Math.round(v).toInt() else r1(v))
            }
            s2.add(row)
        }
        return listOf(
            XSheet("Driving records", s1, listOf("A1:D1", "A6:D6") + (if (Rated.km() > 0) listOf("A16:D16") else emptyList()), listOf(31, 34, 24, 34)),
            XSheet("Driving Details", s2, listOf("A1:AB1"), listOf(12) + List(27) { 14 })
        )
    }
}

/** Place names for the start and end of a drive, e.g. "Moti Khavdi GJ Reliance Greens"; falls back to coordinates when offline. */
object TripPlaces {
    /** Replaceable in tests. Returns a short name or null. */
    @Volatile var lookup: (Context, Double, Double) -> String? = { ctx, lat, lon -> geocode(ctx, lat, lon) }

    private val states = mapOf(
        "andhra pradesh" to "AP", "arunachal pradesh" to "AR", "assam" to "AS", "bihar" to "BR", "chhattisgarh" to "CG", "goa" to "GA", "gujarat" to "GJ",
        "haryana" to "HR", "himachal pradesh" to "HP", "jharkhand" to "JH", "karnataka" to "KA", "kerala" to "KL", "madhya pradesh" to "MP", "maharashtra" to "MH",
        "manipur" to "MN", "meghalaya" to "ML", "mizoram" to "MZ", "nagaland" to "NL", "odisha" to "OD", "punjab" to "PB", "rajasthan" to "RJ", "sikkim" to "SK",
        "tamil nadu" to "TN", "telangana" to "TS", "tripura" to "TR", "uttar pradesh" to "UP", "uttarakhand" to "UK", "west bengal" to "WB", "delhi" to "DL",
        "jammu and kashmir" to "JK", "ladakh" to "LA", "chandigarh" to "CH", "puducherry" to "PY"
    )

    private fun geocode(ctx: Context, lat: Double, lon: Double): String? = try {
        if (!android.location.Geocoder.isPresent()) null else {
            @Suppress("DEPRECATION")
            val a = android.location.Geocoder(ctx, java.util.Locale.ENGLISH).getFromLocation(lat, lon, 1)?.firstOrNull()
            if (a == null) null else {
                val town = a.subLocality ?: a.locality ?: a.subAdminArea
                val city = if (a.subLocality != null) a.locality else null
                val st = a.adminArea?.let { states[it.lowercase()] ?: it }
                val spot = a.featureName?.takeIf { it.isNotBlank() && it.toDoubleOrNull() == null && it != town }
                listOfNotNull(city ?: town, st, spot ?: a.thoroughfare).joinToString(" ").ifBlank { null }
            }
        }
    } catch (_: Exception) { null }

    fun name(ctx: Context, lat: Double?, lon: Double?): String {
        if (lat == null || lon == null || (lat == 0.0 && lon == 0.0)) return ""
        return try { lookup(ctx, lat, lon) } catch (_: Exception) { null } ?: "%.5f, %.5f".format(java.util.Locale.US, lat, lon)
    }
}


/** The car's rated mileage (km per fuel unit) and how a trip compares with it. Same wording as the iPhone app. */
object Rated {
    fun km(): Double = try { ObdManager.vehicle.ratedKmpl.takeIf { it > 0 && !ObdManager.vehicle.isEv } ?: 0.0 } catch (_: Exception) { 0.0 }
    /** The drive's economy as a percentage of the rated figure (100 = on the rating). */
    fun pct(t: Trip): Double? { val r = km(); val k = t.kmpl ?: return null; return if (r > 0) k / r * 100.0 else null }
    /** Fuel burnt over what the rated mileage would have used for the same distance (negative = saved). */
    fun extraFuel(t: Trip): Double? { val r = km(); if (r <= 0 || t.distanceKm < 0.5 || t.fuel <= 0) return null; return t.fuel - t.distanceKm / r }
    /** Habits that cost fuel on this drive, from the counters the trip already stores. */
    fun causes(t: Trip): List<String> {
        val c = ArrayList<String>()
        val idleShare = if (t.durationS > 0) t.idleS / t.durationS else 0.0
        if (idleShare >= 0.08) c.add("idling %.0f %% of the drive%s".format(java.util.Locale.US, idleShare * 100, if (t.idleFuel > 0.005) " (%.2f L)".format(java.util.Locale.US, t.idleFuel) else ""))
        if (t.rapidAcc > 0) c.add("${t.rapidAcc} rapid acceleration${if (t.rapidAcc == 1) "" else "s"}")
        val br = t.hardBrake + t.suddenBrake
        if (br > 0) c.add("$br hard brake${if (br == 1) "" else "s"}")
        if (t.overspeed > 0) c.add("${t.overspeed} speeding event${if (t.overspeed == 1) "" else "s"}")
        if (t.overRev + t.coldRev > 0) c.add("${t.overRev + t.coldRev} high-rev moments")
        return c
    }
    /** "90 % of rated 17 km/L" */
    fun line(t: Trip): String? { val p = pct(t) ?: return null; return "%.0f %% of rated %s km/L".format(java.util.Locale.US, p, "%.1f".format(java.util.Locale.US, km()).replace(".0", "")) }
}
