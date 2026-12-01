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
    fun exportTable(ctx: Context, base: String, title: String, sub: String, headers: List<String>, rows: List<List<String>>): String? {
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
        return b.save(ctx, "$base.pdf", headers, rows)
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

/** One sheet of a multi-sheet workbook. [style] maps a 0-based row to 1 (bold) or 3 (large title); cells are numbers or text. */
class XSheet(val name: String, val rows: List<List<Any?>>, val style: Map<Int, Int> = emptyMap(), val widths: List<Int> = emptyList())

/** Multi-sheet .xlsx writer (no library). Numbers stay numbers so Excel can sort and chart them. */
object XlsxBook {
    private fun esc(s: String) = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")
        .filter { it.code >= 32 || it == '\n' || it == '\t' }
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
            val st = sh.style[ri] ?: 0
            sb.append("<row r=\"${ri + 1}\">")
            row.forEachIndexed { ci, v ->
                if (v == null) return@forEachIndexed
                val ref = col(ci) + (ri + 1)
                val s = if (st != 0) " s=\"$st\"" else ""
                when (v) {
                    is Int, is Long -> sb.append("<c r=\"$ref\"$s><v>$v</v></c>")
                    is Double -> if (v.isNaN() || v.isInfinite()) sb.append("<c r=\"$ref\"$s/>") else sb.append("<c r=\"$ref\"$s><v>${java.math.BigDecimal(v).setScale(6, java.math.RoundingMode.HALF_UP).stripTrailingZeros().toPlainString()}</v></c>")
                    else -> sb.append("<c r=\"$ref\" t=\"inlineStr\"$s><is><t xml:space=\"preserve\">${esc(v.toString())}</t></is></c>")
                }
            }
            sb.append("</row>")
        }
        sb.append("</sheetData></worksheet>")
        return sb.toString()
    }

    fun build(sheets: List<XSheet>): ByteArray {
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

    /** Whole-trip workbook in the layout of a "Driving records" file: summary sheet plus a second-by-second details sheet. */
    fun tripBook(t: Trip, track: List<TrackPoint>, vehicleTitle: String): List<XSheet> {
        val loc = java.util.Locale.US
        val fmt = java.text.SimpleDateFormat("MMM d, yyyy 'at' h:mm a", loc)
        val tm = java.text.SimpleDateFormat("HH:mm:ss", loc)
        val gps = track.filter { it.lat != null && it.lon != null }
        fun place(p: TrackPoint?) = if (p == null) "" else " %.5f, %.5f".format(loc, p.lat, p.lon)
        val end = if (t.end > 0) t.end else t.start
        val mins = Math.round(t.durationS / 60.0).toInt()
        val rpms = track.map { it.rpm }.filter { it > 0 }
        fun r2(v: Double) = Math.round(v * 100.0) / 100.0
        val s1 = listOf(
            listOf("Driving records"),
            listOf("Dep.", place(gps.firstOrNull()), "Arr.", place(gps.lastOrNull())),
            listOf("Departure time", fmt.format(java.util.Date(t.start)), "Arrival time", fmt.format(java.util.Date(end))),
            listOf("Time", "$mins minutes", "Dist. (km)", r2(t.distanceKm)),
            listOf(),
            listOf("General data"),
            listOf("Safety score", "Idle time (min)", "Fuel efficiency (km/l)", "Fuel consumed"),
            listOf(t.score, r2(t.idleS / 60.0), t.kmpl?.let { r2(it) } ?: "", r2(t.fuel)),
            listOf(),
            listOf("Rapid Decel.", "Rapid Acc.", "Speeding", "Max Coolant Temp (°C)"),
            listOf(t.hardBrake + t.suddenBrake, t.rapidAcc, t.overspeed, Math.round(t.maxCoolant).toInt()),
            listOf(),
            listOf("Avg. speed (km/h)", "Max Speed (km/h)", "Avg. RPM", "Max RPM"),
            listOf(r2(t.avgSpeed), Math.round(t.maxSpeed).toInt(), if (rpms.isEmpty()) "" else r2(rpms.average()), Math.round(t.maxRpm).toInt()),
            listOf(),
            listOf("Vehicle", vehicleTitle, "Exported by", "${AppInfo.NAME} v${AppInfo.VERSION}")
        )
        val st1 = mapOf(0 to 3, 1 to 1, 2 to 1, 3 to 1, 5 to 1, 6 to 1, 9 to 1, 12 to 1, 15 to 1)
        val s2 = ArrayList<List<Any?>>()
        s2.add(listOf("Driving Details"))
        s2.add(listOf("Time", "Lat.", "Lon.", "Vehicle Speed (km/h)", "Engine RPM", "GPS Speed (km/h)"))
        for (p in track) s2.add(listOf(tm.format(java.util.Date(p.t)), p.lat, p.lon, Math.round(p.speed).toInt(), Math.round(p.rpm).toInt(), p.gpsSpeed?.let { r2(it) }))
        return listOf(
            XSheet("Driving records", s1, st1, listOf(24, 34, 24, 34)),
            XSheet("Driving Details", s2, mapOf(0 to 3, 1 to 1), listOf(12, 12, 12, 22, 14, 18))
        )
    }
}
