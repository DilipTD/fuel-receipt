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
        fixes.clear(); Db.limitFixes().forEach { fixes[it.way] = it.limit }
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
        if (limit == null) { Db.deleteLimitFix(way); fixes.remove(way) } else { Db.saveLimitFix(way, limit, road, lat, lon); fixes[way] = limit }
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
        fix(wid) ?: recorded ?: if (wid == 0L && lat != null && lon != null) pointFix(lat, lon) else null

    /** Id for a limit set on the map where no road id is known: a negative number for the ~30 m grid cell. */
    fun cellId(lat: Double, lon: Double): Long = -(Math.round(lat * 3600) * 1_000_000L + Math.round(lon * 3600)) - 1

    /** Limit you set at (or right next to) this spot, for places the saved map does not know. */
    fun pointFix(lat: Double, lon: Double): Int? {
        ensure()
        val la = Math.round(lat * 3600); val lo = Math.round(lon * 3600)
        return synchronized(this) {
            for (dy in -1..1) for (dx in -1..1) fixes[-((la + dy) * 1_000_000L + (lo + dx)) - 1]?.let { return@synchronized it }
            null
        }
    }
}
