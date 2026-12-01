package com.dilip.carobd

import java.text.SimpleDateFormat
import java.util.Locale

/**
 * Imports fill-ups from a CSV file – made for the Fuelio backup (the "## Log" section), but any CSV with the same column names works.
 * Columns used: Date, Odo (km), Fuel (l), Full, Price (total cost), Notes, City, latitude, longitude, Missed. Units follow the file's vehicle section.
 */
object FuelImport {
    class Row(val t: Long, val odo: Double, val qty: Double, val cost: Double, val full: Boolean, val missed: Boolean, val note: String, val place: String, val lat: Double?, val lon: Double?)
    class Parsed(val rows: List<Row>, val skipped: Int, val note: String)
    class Result(val added: Int, val duplicates: Int)

    /** Splits one CSV line with "quoted, fields" and doubled quotes. */
    internal fun splitLine(s: String, delim: Char = ','): List<String> {
        val out = ArrayList<String>(); val sb = StringBuilder(); var q = false; var i = 0
        while (i < s.length) {
            val c = s[i]
            when {
                q && c == '"' && i + 1 < s.length && s[i + 1] == '"' -> { sb.append('"'); i++ }
                c == '"' -> q = !q
                c == delim && !q -> { out += sb.toString(); sb.setLength(0) }
                else -> sb.append(c)
            }
            i++
        }
        out += sb.toString(); return out
    }

    private val formats = listOf("yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm", "dd/MM/yyyy HH:mm:ss", "dd/MM/yyyy HH:mm", "dd-MM-yyyy HH:mm", "dd.MM.yyyy HH:mm", "MM/dd/yyyy HH:mm", "yyyy-MM-dd", "dd MMM yyyy", "d MMM yyyy", "MMM d, yyyy", "dd-MMM-yyyy", "dd/MM/yy", "dd/MM/yyyy", "dd-MM-yyyy", "MM/dd/yyyy", "dd.MM.yyyy", "yyyy/MM/dd")
    private fun date(s: String, fileFormat: String?): Long? {
        val tries = (listOfNotNull(fileFormat) + formats).distinct()
        for (f in tries) try {
            val d = SimpleDateFormat(f, Locale.US).apply { isLenient = false }
            val t = d.parse(s.trim()) ?: continue
            val c = java.util.Calendar.getInstance(); c.time = t
            if (!f.contains("HH")) { c.set(java.util.Calendar.HOUR_OF_DAY, 12); c.set(java.util.Calendar.MINUTE, 0); c.set(java.util.Calendar.SECOND, 0); c.set(java.util.Calendar.MILLISECOND, 0) }
            return c.timeInMillis
        } catch (_: Exception) {}
        return null
    }

    /** Reads the file bytes: UTF-8, UTF-8 with BOM, or UTF-16 (BOM). */
    fun decode(b: ByteArray): String = when {
        b.size >= 2 && b[0] == 0xFF.toByte() && b[1] == 0xFE.toByte() -> String(b, 2, b.size - 2, Charsets.UTF_16LE)
        b.size >= 2 && b[0] == 0xFE.toByte() && b[1] == 0xFF.toByte() -> String(b, 2, b.size - 2, Charsets.UTF_16BE)
        else -> String(b, Charsets.UTF_8)
    }

    /** Header text reduced to letters and digits, without "(optional)" / "(km)" notes. */
    internal fun norm(h: String): String = h.lowercase().replace(Regex("\\(.*?\\)"), "").replace(Regex("[^a-z0-9]"), "")

    /** Number with a dot or a comma as the decimal sign, spaces and currency signs ignored. */
    internal fun num(sIn: String): Double? {
        var s = sIn.trim().replace(Regex("[^0-9,.\\-]"), "")
        if (s.isEmpty() || s == "-") return null
        val c = s.lastIndexOf(','); val d = s.lastIndexOf('.')
        s = when {
            c >= 0 && d >= 0 -> if (c > d) s.replace(".", "").replace(',', '.') else s.replace(",", "")
            c >= 0 -> if (Regex("^-?\\d{1,3}(,\\d{3})+$").matches(s)) s.replace(",", "") else s.replace(',', '.')
            else -> s
        }
        return s.toDoubleOrNull()
    }

    private fun delimiterOf(line: String): Char {
        var best = ','; var n = -1
        for (c in listOf(',', ';', '\t', '|')) { var q = false; var k = 0; for (ch in line) { if (ch == '"') q = !q else if (ch == c && !q) k++ }; if (k > n) { n = k; best = c } }
        return best
    }

    private val dateNames = setOf("date", "data", "datum", "fecha", "datetime", "day", "filldate", "refueldate")
    private val odoNames = setOf("odo", "odometer", "mileage", "odometerkm", "odokm", "km", "distance", "odom")
    private val fuelNames = setOf("fuel", "litres", "liters", "litre", "liter", "quantity", "volume", "qty", "fuelqty", "fuelquantity", "fuelvolume", "fuell")
    private val priceNames = setOf("price", "cost", "total", "totalcost", "totalprice", "amount", "totalamount", "pricetotal", "fuelcost")
    private val unitPriceNames = setOf("volumeprice", "priceperlitre", "priceperliter", "unitprice", "rate", "priceperunit", "ppl")

    private fun colOf(head: List<String>, names: Set<String>): Int {
        val n = head.map { norm(it) }
        return n.indexOfFirst { it in names }
    }

    fun parse(textIn: String): Parsed {
        val text = textIn.removePrefix("\uFEFF")
        val lines = text.split("\r\n", "\n", "\r")
        var distUnit = 0; var fuelUnit = 0; var dateFmt: String? = null
        // vehicle section: units and the date format
        val vi = lines.indexOfFirst { it.trim().trim('"').equals("## Vehicle", true) }
        if (vi >= 0 && vi + 2 < lines.size) {
            val h = splitLine(lines[vi + 1]); val v = splitLine(lines[vi + 2])
            fun g(n: String) = h.indexOf(n).let { if (it in v.indices) v[it] else null }
            distUnit = g("DistUnit")?.toIntOrNull() ?: 0; fuelUnit = g("FuelUnit")?.toIntOrNull() ?: 0; dateFmt = g("ImportCSVDateFormat")?.takeIf { it.isNotBlank() }
        }
        // find the header line: after "## Log", else the first line (within the first 40) that has date + odometer + fuel columns
        val li = lines.indexOfFirst { it.trim().trim('"').equals("## Log", true) }
        var start = -1
        if (li >= 0) start = li + 1
        else for (k in 0 until minOf(lines.size, 40)) {
            if (lines[k].isBlank()) continue
            val h = splitLine(lines[k], delimiterOf(lines[k]))
            if (colOf(h, dateNames) >= 0 && colOf(h, odoNames) >= 0 && colOf(h, fuelNames) >= 0) { start = k; break }
        }
        if (start < 0) {
            val first = lines.firstOrNull { it.isNotBlank() } ?: return Parsed(emptyList(), 0, "The file is empty")
            val cols = splitLine(first, delimiterOf(first)).map { it.trim() }.filter { it.isNotEmpty() }.take(12).joinToString(", ")
            return Parsed(emptyList(), 0, "This is not a fuel log CSV. Columns found: $cols")
        }
        if (start >= lines.size) return Parsed(emptyList(), 0, "No fuel log found in this file")
        val delim = delimiterOf(lines[start])
        val headRaw = splitLine(lines[start], delim).map { it.trim() }
        val cD = colOf(headRaw, dateNames); val cO = colOf(headRaw, odoNames); val cQ = colOf(headRaw, fuelNames)
        val cP = colOf(headRaw, priceNames); val cU = colOf(headRaw, unitPriceNames)
        val cF = colOf(headRaw, setOf("full", "fulltank", "tankfull", "isfull")); val cN = colOf(headRaw, setOf("notes", "note", "comment", "comments", "remarks"))
        val cC = colOf(headRaw, setOf("city", "station", "place", "location", "stationname")); val cLa = colOf(headRaw, setOf("latitude", "lat")); val cLo = colOf(headRaw, setOf("longitude", "lon", "lng", "long"))
        val cM = colOf(headRaw, setOf("missed", "missedfill", "missing"))
        if (cD < 0 || cO < 0 || cQ < 0) {
            val missing = listOfNotNull(if (cD < 0) "Date" else null, if (cO < 0) "Odometer" else null, if (cQ < 0) "Fuel quantity" else null).joinToString(", ")
            return Parsed(emptyList(), 0, "Missing column: $missing. Columns found: " + headRaw.filter { it.isNotEmpty() }.take(12).joinToString(", "))
        }
        // units written in the column titles win over the vehicle section
        val oh = headRaw[cO].lowercase(); val fh = headRaw[cQ].lowercase()
        if (Regex("\\b(mi|miles?)\\b").containsMatchIn(oh)) distUnit = 1
        if (Regex("gal").containsMatchIn(fh)) fuelUnit = if (Regex("uk|imp").containsMatchIn(fh)) 2 else 1
        val km = if (distUnit == 1) 1.609344 else 1.0
        val litre = when (fuelUnit) { 1 -> 3.785411784; 2 -> 4.54609; else -> 1.0 }
        val rows = ArrayList<Row>(); var skipped = 0
        for (k in start + 1 until lines.size) {
            val ln = lines[k]
            if (ln.isBlank()) continue
            if (ln.trim().startsWith("\"##") || ln.trim().startsWith("##")) break   // next section
            val f = splitLine(ln, delim)
            fun s(i: Int) = if (i in f.indices) f[i].trim() else ""
            val ds = s(cD)
            val t = date(ds, dateFmt) ?: ds.toLongOrNull()?.let { if (it > 100_000_000_000L) it else if (it > 1_000_000_000L) it * 1000 else null }
            val odo = num(s(cO)); val q = num(s(cQ))
            var cost = if (cP >= 0) num(s(cP)) else null
            if (cost == null && cU >= 0 && q != null) num(s(cU))?.let { cost = it * q }
            if (t == null || odo == null || q == null || q <= 0) { skipped++; continue }
            val fullS = s(cF).lowercase()
            rows += Row(t, odo * km, q * litre, cost ?: 0.0, if (cF >= 0) fullS !in setOf("0", "false", "no", "n", "partial") else true,
                cM >= 0 && s(cM).lowercase() in setOf("1", "true", "yes", "y"), s(cN), s(cC), num(s(cLa)), num(s(cLo)))
        }
        val note = if (distUnit == 1 || fuelUnit != 0) "Converted from ${if (distUnit == 1) "miles" else "km"} and ${when (fuelUnit) { 1 -> "US gallons"; 2 -> "UK gallons"; else -> "litres" }}" else ""
        return Parsed(rows, skipped, note)
    }

    private fun q(x: String) = "\"" + x.replace("\"", "\"\"") + "\""

    /** Column titles of a Fuelio log, in order. */
    val COLUMNS = listOf("Date", "Odo (km)", "Fuel (l)", "Full", "Price", "km/l", "latitude", "longitude", "City", "Notes", "Missed", "TankNumber", "FuelType",
        "VolumePrice", "StationID", "ExcludeDistance", "UniqueId", "TankCalc", "Weather", "guid", "lastupdated")

    /** One log line per fill-up, oldest first. km/l is worked out like Fuelio does: distance since the previous full tank divided by the fuel since then. */
    internal fun logRows(logs: List<FuelLog>): List<List<Any?>> {
        val out = ArrayList<List<Any?>>()
        var prevFullOdo: Double? = null; var carry = 0.0
        val sorted = logs.sortedBy { it.t }
        sorted.forEachIndexed { i, l ->
            val missed = l.note.contains("[missed]")
            val note = l.note.replace("[missed]", "").trim()
            var kml = 0.0
            if (l.full && !missed) {
                val p = prevFullOdo
                if (p != null && l.odo > p && l.qty + carry > 0) kml = (l.odo - p) / (l.qty + carry)
                prevFullOdo = l.odo; carry = 0.0
            } else carry += l.qty
            fun r2(v: Double) = Math.round(v * 100.0) / 100.0
            out += listOf(l.t, r2(l.odo), r2(l.qty), if (l.full) 1 else 0, r2(l.cost), kml, l.lat, l.lon, l.station.ifBlank { null }, note.ifBlank { null },
                if (missed) 1 else 0, 1, 0, if (l.qty > 0) r2(l.cost / l.qty) else 0.0, 0, 0, i + 1, 0, null, null, 0)
        }
        return out
    }

    /** Fuelio-style CSV ("## Vehicle" + "## Log", all 21 columns), oldest fill-up first, so it can be re-imported here or into Fuelio. */
    fun export(vehicleName: String, logs: List<FuelLog>): String {
        val f = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US)
        val sb = StringBuilder("\"## Vehicle\"\n\"Name\",\"DistUnit\",\"FuelUnit\",\"ConsumptionUnit\",\"ImportCSVDateFormat\"\n")
        sb.append(q(vehicleName)).append(",\"0\",\"0\",\"0\",\"yyyy-MM-dd HH:mm\"\n\"## Log\"\n")
        sb.append(COLUMNS.joinToString(",") { q(it) }).append('\n')
        for (r in logRows(logs)) {
            sb.append(r.mapIndexed { i, v ->
                when {
                    v == null -> q("")
                    i == 0 -> q(f.format(java.util.Date(v as Long)))
                    v is Double -> q(if (i == 5) "%.6f".format(Locale.US, v) else if (i == 6 || i == 7) v.toString() else "%.2f".format(Locale.US, v))
                    else -> q(v.toString())
                }
            }.joinToString(",")).append('\n')
        }
        return sb.toString()
    }

    private fun serial(t: Long): Double {
        val off = java.util.TimeZone.getDefault().getOffset(t)
        return (t + off) / 86_400_000.0 + 25569.0
    }

    /** The same log as an Excel file with the Fuelio layout: "## Vehicle" block, then "## Log" with the 21 columns and real dates (dd-mm-yyyy). */
    fun exportXlsx(vehicleName: String, logs: List<FuelLog>, label: String): ByteArray {
        val rows = ArrayList<List<Any?>>()
        rows += listOf("## Vehicle")
        rows += listOf("Name", "DistUnit", "FuelUnit", "ConsumptionUnit", "ImportCSVDateFormat")
        rows += listOf(vehicleName, 0, 0, 0, "yyyy-MM-dd HH:mm")
        rows += listOf("## Log")
        rows += COLUMNS
        for (r in logRows(logs)) rows += r.mapIndexed { i, v -> if (i == 0) XC(serial(v as Long), 5) else v }
        return XlsxBook.build(listOf(XSheet(label.take(31), rows, emptyList(), listOf(17, 10, 10, 6, 10, 20, 19), 0)))
    }

    private fun unxml(s: String) = s.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"").replace("&apos;", "'").replace("&amp;", "&")

    private fun colIndex(ref: String): Int { var n = 0; for (c in ref) { if (c in 'A'..'Z') n = n * 26 + (c - 'A' + 1) else break }; return n - 1 }

    /** True when the number format of a cell shows a date or time. */
    private fun isDateFmt(id: Int, custom: Map<Int, String>): Boolean {
        if (id in 14..22 || id in 45..47) return true
        val code = custom[id] ?: return false
        val c = code.replace(Regex("\"[^\"]*\""), "").replace(Regex("\\\\."), "").replace(Regex("\\[[^\\]]*\\]"), "").lowercase()
        return Regex("[dmyhs]").containsMatchIn(c) && !c.contains("general")
    }

    /**
     * Reads the first sheet of an .xlsx and rebuilds it as the CSV text the importer already understands. Date cells become
     * "yyyy-MM-dd HH:mm"; numbers stored as text are fine too.
     */
    fun fromXlsx(bytes: ByteArray): String {
        val parts = HashMap<String, String>()
        java.util.zip.ZipInputStream(java.io.ByteArrayInputStream(bytes)).use { z ->
            while (true) {
                val e = z.nextEntry ?: break
                if (e.name.endsWith(".xml") || e.name.endsWith(".rels")) parts[e.name] = z.readBytes().toString(Charsets.UTF_8)
            }
        }
        val dot = RegexOption.DOT_MATCHES_ALL
        val shared = ArrayList<String>()
        parts["xl/sharedStrings.xml"]?.let { x ->
            for (m in Regex("<si\\b[^>]*?(?:/>|>(.*?)</si>)", dot).findAll(x))
                shared += Regex("<t\\b[^>]*?(?:/>|>(.*?)</t>)", dot).findAll(m.groupValues[1]).joinToString("") { unxml(it.groupValues[1]) }
        }
        val custom = HashMap<Int, String>()
        val xfDate = ArrayList<Boolean>()
        parts["xl/styles.xml"]?.let { x ->
            for (m in Regex("<numFmt\\b([^>]*?)/?>").findAll(x)) {
                val id = Regex("numFmtId=\"(\\d+)\"").find(m.groupValues[1])?.groupValues?.get(1)?.toIntOrNull() ?: continue
                Regex("formatCode=\"([^\"]*)\"").find(m.groupValues[1])?.groupValues?.get(1)?.let { custom[id] = unxml(it) }
            }
            val xfs = Regex("<cellXfs\\b[^>]*>(.*?)</cellXfs>", dot).find(x)?.groupValues?.get(1) ?: ""
            for (m in Regex("<xf\\b([^>]*?)(?:/>|>.*?</xf>)", dot).findAll(xfs)) {
                val id = Regex("numFmtId=\"(\\d+)\"").find(m.groupValues[1])?.groupValues?.get(1)?.toIntOrNull() ?: 0
                xfDate += isDateFmt(id, custom)
            }
        }
        val sheetName = parts.keys.filter { it.startsWith("xl/worksheets/sheet") }.sorted().firstOrNull() ?: return ""
        val sx = parts[sheetName] ?: return ""
        val out = StringBuilder()
        val fmt = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US).apply { timeZone = java.util.TimeZone.getTimeZone("UTC") }
        for (rm in Regex("<row\\b[^>]*?(?:/>|>(.*?)</row>)", dot).findAll(sx)) {
            val cells = ArrayList<String>()
            for (cm in Regex("<c\\b([^>]*?)(?:/>|>(.*?)</c>)", dot).findAll(rm.groupValues[1])) {
                val at = cm.groupValues[1]; val body = cm.groupValues[2]
                val ref = Regex("\\br=\"([A-Z]+)\\d+\"").find(at)?.groupValues?.get(1) ?: continue
                val type = Regex("\\bt=\"([a-zA-Z]+)\"").find(at)?.groupValues?.get(1)
                val style = Regex("\\bs=\"(\\d+)\"").find(at)?.groupValues?.get(1)?.toIntOrNull() ?: 0
                val v = Regex("<v>(.*?)</v>", dot).find(body)?.groupValues?.get(1)
                var text = when (type) {
                    "s" -> v?.toIntOrNull()?.let { shared.getOrNull(it) } ?: ""
                    "inlineStr" -> Regex("<t\\b[^>]*?(?:/>|>(.*?)</t>)", dot).findAll(body).joinToString("") { unxml(it.groupValues[1]) }
                    "b" -> if (v == "1") "1" else "0"
                    else -> unxml(v ?: "")
                }
                if (type == null || type == "n") {
                    val d = text.toDoubleOrNull()
                    if (d != null && xfDate.getOrNull(style) == true) text = fmt.format(java.util.Date(Math.round((d - 25569.0) * 86_400_000.0 / 60_000.0) * 60_000L))
                }
                val ci = colIndex(ref)
                while (cells.size <= ci) cells.add("")
                cells[ci] = text
            }
            out.append(cells.joinToString(",") { q(it) }).append('\n')
        }
        return out.toString()
    }

    /** Reads a chosen file whether it is a CSV (any text encoding) or an Excel .xlsx. */
    fun decodeAny(b: ByteArray): String =
        if (b.size > 4 && b[0] == 0x50.toByte() && b[1] == 0x4B.toByte()) try { fromXlsx(b) } catch (_: Exception) { "" } else decode(b)

    private fun isDup(r: Row, existing: List<FuelLog>): Boolean = existing.any {
        kotlin.math.abs(it.t - r.t) < 36 * 3_600_000L && kotlin.math.abs(it.odo - r.odo) < 1.0 && kotlin.math.abs(it.qty - r.qty) < 0.05
    }

    /** How many of the rows are already in the vehicle's log. */
    fun duplicates(vid: Long, rows: List<Row>): Int { val ex = Db.fuelLogs(vid); return rows.count { isDup(it, ex) } }

    fun import(vid: Long, rows: List<Row>): Result {
        val ex = ArrayList(Db.fuelLogs(vid)); var added = 0; var dup = 0
        for (r in rows) {
            if (isDup(r, ex)) { dup++; continue }
            val l = FuelLog(0, vid, r.t, r.odo, r.qty, r.cost, r.full, (r.note + if (r.missed) " [missed]" else "").trim(), r.place, r.lat, r.lon, "")
            Db.saveFuel(l); ex += l; added++
        }
        if (added > 0) try { FuelMath.repriceTrips(vid) } catch (_: Throwable) {}
        if (added > 0) try { AutoLearn.onFill(vid) } catch (_: Throwable) {}
        return Result(added, dup)
    }
}
