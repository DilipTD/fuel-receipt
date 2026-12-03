package com.dilip.carobd

import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * Speed limits from the owner's own TomTom key (Snap to Roads API). Asked only for roads that have no real limit on the
 * saved map, once per road, and the answer is stored in the database (as a corrected limit named "TomTom") so it also works offline.
 * Runs only while the ELM327 adapter is connected, with a daily cap so a free key is never used up by this.
 */
object TomLimit {
    const val DAILY_CAP = 1200
    @Volatile var status = "Not asked yet"
    @Volatile var stored = 0
    private var pLa = 0.0; private var pLo = 0.0; private var havePrev = false
    private var lastReq = 0L
    private val asked = HashSet<Long>()

    /** Speed limit in km/h from a Snap to Roads answer, or null. Recommended limits are ignored. */
    internal fun parseLimit(body: String): Int? = try {
        val route = JSONObject(body).optJSONArray("route")
        var out: Int? = null
        if (route != null) for (i in 0 until route.length()) {
            val sl = route.getJSONObject(i).optJSONObject("properties")?.optJSONObject("speedLimits") ?: continue
            if (sl.optString("type", "Maximum") != "Maximum") continue
            val v = sl.optInt("value", 0); if (v <= 0) continue
            out = if (sl.optString("unit").lowercase().startsWith("mph")) Math.round(v * 1.609).toInt() else v
            break
        }
        out
    } catch (_: Throwable) { null }

    internal fun url(key: String, la1: Double, lo1: Double, la2: Double, lo2: Double) =
        "https://api.tomtom.com/snapToRoads/1?key=%s&points=%.6f,%.6f;%.6f,%.6f&fields=%s".format(java.util.Locale.US, key, lo1, la1, lo2, la2,
            java.net.URLEncoder.encode("{route{properties{id,speedLimits{value,unit,type}}}}", "UTF-8"))

    /** Called for every matched GPS fix; does nothing unless every condition holds. */
    fun maybe(la: Double, lo: Double, wid: Long, limit: Int?, estimated: Boolean, now: Long = System.currentTimeMillis()) {
        val key = Prefs.trafficKey.trim()
        if (key.isEmpty() || wid == 0L) return
        if (!havePrev) { pLa = la; pLo = lo; havePrev = true; return }
        val d = Loc.dist(pLa, pLo, la, lo) * 1000
        if (d > 200) { pLa = la; pLo = lo; return }
        if (d < 25) return
        if (ObdManager.state != ObdManager.State.CONNECTED) return
        if (limit != null && !estimated) return
        if (RoadData.fix(wid) != null || wid in asked || now - lastReq < 15_000) return
        val day = java.text.SimpleDateFormat("yyyyMMdd", java.util.Locale.US).format(java.util.Date(now))
        if (Prefs.tomDay != day) { Prefs.tomDay = day; Prefs.tomCount = 0 }
        if (Prefs.tomCount >= DAILY_CAP) { status = "Daily cap reached ($DAILY_CAP requests)"; return }
        asked.add(wid); lastReq = now; Prefs.tomCount += 1
        val la1 = pLa; val lo1 = pLo
        Thread {
            try {
                val c = URL(url(key, la1, lo1, la, lo)).openConnection() as HttpURLConnection
                c.connectTimeout = 8000; c.readTimeout = 8000
                val code = c.responseCode
                if (code == 200) {
                    val v = parseLimit(c.inputStream.bufferedReader().use { it.readText() })
                    if (v != null) { RoadData.setFix(wid, v, "TomTom", la, lo); stored++; status = "Stored $v km/h for a road (total $stored)"; RoadAssist.reloadUserData() }
                    else status = "TomTom has no limit for this road"
                } else status = Traffic.explain(code).replace("Traffic API", "Snap to Roads API")
                c.disconnect()
            } catch (e: Throwable) { status = "No internet or TomTom not reachable"; asked.remove(wid) }
        }.start()
        pLa = la; pLo = lo
    }

    fun reset() { havePrev = false; asked.clear(); lastReq = 0L }
}
