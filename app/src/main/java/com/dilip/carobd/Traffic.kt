package com.dilip.carobd

import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import kotlin.math.cos
import kotlin.math.sin

/**
 * Traffic jams on the road ahead.
 *  1. Without any key: your own driving – a long stretch at crawling speed after faster driving means you are in a jam.
 *  2. With your own free TomTom key (Road page): live traffic speed is read for points 0.4, 1 and 2 km ahead along your heading.
 * Warnings only. Live data is as good as the provider's coverage in your area.
 */
object Traffic {
    class Jam(val distM: Int, val cur: Int, val free: Int, val closed: Boolean)

    @Volatile var jamAhead: Jam? = null
    @Volatile var inJam = false
    @Volatile var live = false
    private var slowSince = 0L; private var fastAt = 0L; private var lastPoll = 0L; private var busy = false
    private val samples = intArrayOf(400, 1000, 2000)

    fun reset() { jamAhead = null; inJam = false; slowSince = 0; fastAt = 0; lastPoll = 0 }

    /** Reads one TomTom flowSegmentData answer. Returns (current, freeFlow, closed) or null. */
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
        val key = Prefs.trafficKey
        if (key.isEmpty() || spd < 8 || RoadAssist.lastFix == 0L) { if (key.isEmpty()) jamAhead = null; return }
        if (busy || now - lastPoll < 60_000) return
        val h = RoadAssist.heading ?: return
        lastPoll = now; busy = true
        val la = RoadAssist.lat; val lo = RoadAssist.lon; val hd = h.toDouble()
        Thread {
            try {
                var found: Jam? = null; var okAny = false
                for (d in samples) {
                    val r = Math.toRadians(hd); val dLat = d * cos(r) / 111_320.0; val dLon = d * sin(r) / (111_320.0 * cos(Math.toRadians(la)))
                    val url = "https://api.tomtom.com/traffic/services/4/flowSegmentData/absolute/10/json?unit=KMPH&point=%.5f,%.5f&key=%s".format(java.util.Locale.US, la + dLat, lo + dLon, key)
                    val c = URL(url).openConnection() as HttpURLConnection
                    c.connectTimeout = 6000; c.readTimeout = 6000
                    if (c.responseCode == 200) {
                        val f = parseFlow(c.inputStream.bufferedReader().use { it.readText() })
                        if (f != null) { okAny = true; if (found == null && isJam(f.first, f.second, f.third)) found = Jam(d, f.first, f.second, f.third) }
                    }
                    c.disconnect()
                }
                live = okAny; jamAhead = found
            } catch (_: Throwable) { live = false } finally { busy = false }
        }.start()
    }
}
