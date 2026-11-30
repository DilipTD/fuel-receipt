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

    /** Fuelio-style CSV ("## Vehicle" + "## Log"), oldest fill-up first, so it can be re-imported here or into Fuelio. */
    fun export(vehicleName: String, logs: List<FuelLog>): String {
        val f = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US)
        val sb = StringBuilder("\"## Vehicle\"\n\"Name\",\"DistUnit\",\"FuelUnit\",\"ConsumptionUnit\",\"ImportCSVDateFormat\"\n")
        sb.append(q(vehicleName)).append(",\"0\",\"0\",\"0\",\"yyyy-MM-dd HH:mm\"\n\"## Log\"\n")
        sb.append("\"Date\",\"Odo (km)\",\"Fuel (l)\",\"Full\",\"Price\",\"latitude\",\"longitude\",\"City\",\"Notes\",\"Missed\"\n")
        for (l in logs.sortedBy { it.t }) {
            val missed = l.note.contains("[missed]")
            val note = l.note.replace("[missed]", "").trim()
            sb.append(q(f.format(java.util.Date(l.t)))).append(',').append(q("%.1f".format(Locale.US, l.odo))).append(',').append(q("%.2f".format(Locale.US, l.qty)))
                .append(',').append(q(if (l.full) "1" else "0")).append(',').append(q("%.2f".format(Locale.US, l.cost)))
                .append(',').append(q(l.lat?.toString() ?: "")).append(',').append(q(l.lon?.toString() ?: "")).append(',').append(q(l.station))
                .append(',').append(q(note)).append(',').append(q(if (missed) "1" else "0")).append('\n')
        }
        return sb.toString()
    }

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
