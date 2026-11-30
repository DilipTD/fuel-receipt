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
    internal fun splitLine(s: String): List<String> {
        val out = ArrayList<String>(); val sb = StringBuilder(); var q = false; var i = 0
        while (i < s.length) {
            val c = s[i]
            when {
                q && c == '"' && i + 1 < s.length && s[i + 1] == '"' -> { sb.append('"'); i++ }
                c == '"' -> q = !q
                c == ',' && !q -> { out += sb.toString(); sb.setLength(0) }
                else -> sb.append(c)
            }
            i++
        }
        out += sb.toString(); return out
    }

    private val formats = listOf("yyyy-MM-dd HH:mm", "yyyy-MM-dd", "dd/MM/yyyy", "dd-MM-yyyy", "MM/dd/yyyy", "dd.MM.yyyy", "yyyy/MM/dd")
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

    fun parse(textIn: String): Parsed {
        val text = textIn.removePrefix("﻿")
        val lines = text.split("\r\n", "\n", "\r")
        var distUnit = 0; var fuelUnit = 0; var dateFmt: String? = null
        // vehicle section: units and the date format
        val vi = lines.indexOfFirst { it.trim().trim('"').equals("## Vehicle", true) }
        if (vi >= 0 && vi + 2 < lines.size) {
            val h = splitLine(lines[vi + 1]); val v = splitLine(lines[vi + 2])
            fun g(n: String) = h.indexOf(n).let { if (it in v.indices) v[it] else null }
            distUnit = g("DistUnit")?.toIntOrNull() ?: 0; fuelUnit = g("FuelUnit")?.toIntOrNull() ?: 0; dateFmt = g("ImportCSVDateFormat")?.takeIf { it.isNotBlank() }
        }
        val li = lines.indexOfFirst { it.trim().trim('"').equals("## Log", true) }
        val start = if (li >= 0) li + 1 else 0   // a plain CSV without sections: first line is the header
        if (start >= lines.size) return Parsed(emptyList(), 0, "No fuel log found in this file")
        val head = splitLine(lines[start]).map { it.trim() }
        fun col(vararg n: String) = n.firstNotNullOfOrNull { k -> head.indexOfFirst { it.equals(k, true) }.takeIf { it >= 0 } } ?: -1
        val cD = col("Date"); val cO = col("Odo (km)", "Odo", "Odometer"); val cQ = col("Fuel (l)", "Fuel", "Quantity", "Litres"); val cF = col("Full")
        val cP = col("Price", "Cost", "Total"); val cN = col("Notes", "Note"); val cC = col("City", "Station"); val cLa = col("latitude"); val cLo = col("longitude"); val cM = col("Missed")
        if (cD < 0 || cO < 0 || cQ < 0 || cP < 0) return Parsed(emptyList(), 0, "This is not a fuel log CSV (Date, Odo, Fuel and Price columns are needed)")
        val km = if (distUnit == 1) 1.609344 else 1.0
        val litre = when (fuelUnit) { 1 -> 3.785411784; 2 -> 4.54609; else -> 1.0 }
        val rows = ArrayList<Row>(); var skipped = 0
        for (k in start + 1 until lines.size) {
            val ln = lines[k]
            if (ln.isBlank()) continue
            if (ln.trim().startsWith("\"##") || ln.trim().startsWith("##")) break   // next section
            val f = splitLine(ln)
            fun s(i: Int) = if (i in f.indices) f[i].trim() else ""
            val t = date(s(cD), dateFmt); val odo = s(cO).toDoubleOrNull(); val q = s(cQ).toDoubleOrNull(); val cost = s(cP).toDoubleOrNull()
            if (t == null || odo == null || q == null || cost == null || q <= 0) { skipped++; continue }
            rows += Row(t, odo * km, q * litre, cost, if (cF >= 0) s(cF) != "0" else true, cM >= 0 && s(cM) == "1", s(cN), s(cC),
                s(cLa).toDoubleOrNull(), s(cLo).toDoubleOrNull())
        }
        val note = if (distUnit == 1 || fuelUnit != 0) "Converted from ${if (distUnit == 1) "miles" else "km"} and ${when (fuelUnit) { 1 -> "US gallons"; 2 -> "UK gallons"; else -> "litres" }}" else ""
        return Parsed(rows, skipped, note)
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
        return Result(added, dup)
    }
}
