package com.dilip.carobd

import org.json.JSONObject

/**
 * Traffic jams on the road ahead.
 * Detected from your own driving: a long stretch at crawling speed after faster driving means you are in a jam. Warnings only.
 */
object Traffic {
    class Jam(val distM: Int, val cur: Int, val free: Int, val closed: Boolean)

    @Volatile var jamAhead: Jam? = null
    @Volatile var inJam = false
    @Volatile var live = false
    private var slowSince = 0L; private var fastAt = 0L

    fun reset() { jamAhead = null; inJam = false; slowSince = 0; fastAt = 0 }

    /** Reads one flow-segment answer. Returns (current, freeFlow, closed) or null. */
    internal fun parseFlow(body: String): Triple<Int, Int, Boolean>? = try {
        val f = JSONObject(body).getJSONObject("flowSegmentData")
        Triple(f.getInt("currentSpeed"), f.getInt("freeFlowSpeed"), f.optBoolean("roadClosure", false))
    } catch (_: Throwable) { null }

    /** Jam if traffic moves at under 45 % of free flow (and free flow is at least 25 km/h), or the road is closed. */
    internal fun isJam(cur: Int, free: Int, closed: Boolean) = closed || (free >= 25 && cur < free * 0.45)

    /** Own-speed jam: crawling (under 12 km/h) for 45 s after driving over 30 km/h in the last 3 minutes. */
    internal fun ownJam(now: Long, spd: Double): Boolean {
        if (spd > 30) { fastAt = now; slowSince = 0; return false }
        if (spd < 12 && spd > 0.5 && now - fastAt < 180_000) { if (slowSince == 0L) slowSince = now; return now - slowSince > 45_000 }
        if (spd >= 12) slowSince = 0
        return slowSince != 0L && now - slowSince > 45_000
    }

    fun update(now: Long, spd: Double) {
        inJam = ownJam(now, spd)
    }
}
