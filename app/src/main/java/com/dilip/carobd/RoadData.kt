package com.dilip.carobd

import org.json.JSONArray
import org.json.JSONObject

/**
 * Your own road data, kept in the database: speed limits you corrected (by road segment) and hazards you reported.
 * They are also mirrored into the settings so older backups and the road assistant keep working.
 */
object RoadData {
    class FixRow(val way: Long, val limit: Int, val road: String, val lat: Double, val lon: Double, val t: Long)
    class HazRow(val id: Long, val kind: String, val lat: Double, val lon: Double, val label: String, val t: Long)

    private val fixes = HashMap<Long, Int>()
    private val segPts = HashMap<Long, DoubleArray>()
    private var hazards: List<HazRow> = emptyList()
    @Volatile private var loaded = false

    @Synchronized private fun ensure() {
        if (loaded) return
        // bring over anything that only exists in the settings (older versions, restored backups)
        try {
            val o = JSONObject(Prefs.roadFix)
            val have = Db.limitFixes().map { it.way }.toSet()
            for (k in o.keys()) { val w = k.toLongOrNull() ?: continue; val v = o.optInt(k, 0); if (v > 0 && w !in have) Db.saveLimitFix(w, v, "", 0.0, 0.0) }
        } catch (_: Exception) {}
        try {
            if (Db.hazardRows().isEmpty()) {
                val a = JSONArray(Prefs.roadUserHaz)
                for (i in 0 until a.length()) { val o = a.getJSONObject(i); Db.addHazardRow(o.getString("k"), o.getDouble("a"), o.getDouble("o"), o.optString("b", ""), 0L) }
            }
        } catch (_: Exception) {}
        fixes.clear(); segPts.clear(); Db.limitFixes().forEach { fixes[it.way] = it.limit; if (isSeg(it.way)) segPts[it.way] = doubleArrayOf(it.lat, it.lon) }
        hazards = Db.hazardRows()
        loaded = true
    }

    @Synchronized fun reload() { loaded = false; ensure() }

    fun fix(way: Long): Int? { if (way == 0L) return null; ensure(); return synchronized(this) { fixes[way] } }

    @Synchronized fun allFixes(): List<FixRow> { ensure(); return Db.limitFixes() }

    /** Saves (or with null removes) your real speed limit for one road segment. */
    @Synchronized fun setFix(way: Long, limit: Int?, road: String, lat: Double, lon: Double) {
        if (way == 0L) return
        ensure()
        if (limit == null) { Db.deleteLimitFix(way); fixes.remove(way); segPts.remove(way) } else { Db.saveLimitFix(way, limit, road, lat, lon); fixes[way] = limit; if (isSeg(way)) segPts[way] = doubleArrayOf(lat, lon) }
        val o = JSONObject(); for ((k, v) in fixes) o.put(k.toString(), v)
        Prefs.roadFix = o.toString()
    }

    @Synchronized fun hazardList(): List<HazRow> { ensure(); return hazards }

    private fun mirrorHazards() {
        val a = JSONArray()
        for (h in hazards.takeLast(400)) a.put(JSONObject().put("k", h.kind).put("a", h.lat).put("o", h.lon).put("b", h.label))
        Prefs.roadUserHaz = a.toString()
    }

    @Synchronized fun addHazard(kind: String, lat: Double, lon: Double, label: String) {
        ensure(); Db.addHazardRow(kind, lat, lon, label, System.currentTimeMillis()); hazards = Db.hazardRows(); mirrorHazards()
    }

    @Synchronized fun deleteHazard(id: Long) { ensure(); Db.deleteHazardRow(id); hazards = Db.hazardRows(); mirrorHazards() }

    @Synchronized fun removeNear(lat: Double, lon: Double, meters: Double): Int {
        ensure()
        val gone = hazards.filter { Loc.dist(lat, lon, it.lat, it.lon) * 1000 < meters }
        gone.forEach { Db.deleteHazardRow(it.id) }
        if (gone.isNotEmpty()) { hazards = Db.hazardRows(); mirrorHazards() }
        return gone.size
    }

    /** The limit that applies on a recorded point: your correction first, then what was known when it was driven. */
    fun effective(wid: Long, recorded: Int?): Int? = fix(wid) ?: recorded

    /** Like [effective], and for points recorded without a road id also looks for a limit you set at that spot. */
    fun effectiveAt(wid: Long, recorded: Int?, lat: Double?, lon: Double?): Int? =
        (if (lat != null && lon != null) segFix(lat, lon) else null) ?: fix(wid) ?: recorded ?: if (wid == 0L && lat != null && lon != null) pointFix(lat, lon) else null

    private const val SEG_BASE = 10_000_000_000_000L
    private const val STEP = 0.0009   // about 100 m
    fun isSeg(id: Long) = id <= -SEG_BASE
    private fun segId(la: Long, lo: Long) = -(SEG_BASE + la * 1_000_000L + lo)
    private fun cells(lat: Double): Pair<Long, Double> = Math.round(lat / STEP) to STEP / Math.max(0.2, Math.cos(Math.toRadians(lat)))

    /** Id for a limit you set for one 100 m stretch of road at this spot. */
    fun cellId(lat: Double, lon: Double): Long { val (la, ds) = cells(lat); return segId(la, Math.round(lon / ds)) }

    /** The limit you set for the 100 m stretch the position is on (within about 55 m of the spot you set), else null. */
    fun segFix(lat: Double, lon: Double): Int? {
        ensure()
        val (la, ds) = cells(lat); val lo = Math.round(lon / ds)
        val cosL = Math.cos(Math.toRadians(lat))
        return synchronized(this) {
            var best: Int? = null; var bd = 55.0
            for (dy in -1L..1L) for (dx in -1L..1L) {
                val id = segId(la + dy, lo + dx)
                val v = fixes[id] ?: continue; val p = segPts[id] ?: continue
                val dyM = (p[0] - lat) * 110540.0; val dxM = (p[1] - lon) * 111320.0 * cosL
                val d = Math.sqrt(dyM * dyM + dxM * dxM)
                if (d < bd) { bd = d; best = v }
            }
            best
        }
    }

    /** Limit you set at (or right next to) this spot, for places the saved map does not know. */
    fun pointFix(lat: Double, lon: Double): Int? {
        segFix(lat, lon)?.let { return it }
        val la = Math.round(lat * 3600); val lo = Math.round(lon * 3600)
        return synchronized(this) {
            for (dy in -1..1) for (dx in -1..1) fixes[-((la + dy) * 1_000_000L + (lo + dx)) - 1]?.let { return@synchronized it }
            null
        }
    }
}
