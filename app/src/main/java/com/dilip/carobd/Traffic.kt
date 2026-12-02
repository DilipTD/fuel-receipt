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

    class Incident(val distM: Int, val kind: String, val text: String, val severe: Boolean)

    @Volatile var jamAhead: Jam? = null
    @Volatile var incidentAhead: Incident? = null
    @Volatile var inJam = false
    @Volatile var live = false
    /** Last answer from TomTom, shown on the Road page (so a wrong key or missing permission is visible). */
    @Volatile var status = "No check yet"

    /** TomTom iconCategory -> words, and whether it needs a stronger warning. */
    internal fun incidentKind(cat: Int): Pair<String, Boolean>? = when (cat) {
        1 -> "Accident" to true; 8 -> "Road closed" to true; 9 -> "Road works" to false; 7 -> "Lane closed" to false
        11 -> "Flooding" to true; 14 -> "Broken-down vehicle" to false; 3 -> "Dangerous conditions" to true
        5 -> "Ice" to true; 2 -> "Fog" to false; else -> null
    }

    /** Nearest incident ahead (within 2.5 km, inside +-70 degrees of the heading) from an Incident Details answer. */
    internal fun parseIncidents(body: String, la: Double, lo: Double, hd: Double): Incident? = try {
        val arr = JSONObject(body).optJSONArray("incidents")
        if (arr == null) null else {
        var best: Incident? = null
        for (i in 0 until arr.length()) {
            val o = arr.getJSONObject(i)
            val kind = incidentKind(o.getJSONObject("properties").optInt("iconCategory", 0)) ?: continue
            val g = o.optJSONObject("geometry") ?: continue
            val co = g.optJSONArray("coordinates") ?: continue
            // a Point is [lon,lat]; a LineString is [[lon,lat],...] (the first point is used)
            val pt = co.optJSONArray(0) ?: co
            val plo = pt.getDouble(0); val pla = pt.getDouble(1)
            val dy = (pla - la) * 111_320.0; val dx = (plo - lo) * 111_320.0 * cos(Math.toRadians(la))
            val dist = Math.hypot(dx, dy).toInt()
            val brg = (Math.toDegrees(Math.atan2(dx, dy)) + 360) % 360
            val diff = Math.abs(((brg - hd + 540) % 360) - 180)
            if (dist in 30..2500 && diff <= 70 && (best == null || dist < best.distM)) {
                val ev = o.getJSONObject("properties").optJSONArray("events")?.optJSONObject(0)?.optString("description").orEmpty()
                best = Incident(dist, kind.first, if (ev.isNotBlank()) ev else kind.first, kind.second)
            }
        }
        best
        }
    } catch (_: Throwable) { null }

    /** Plain-words meaning of a TomTom HTTP answer. */
    internal fun explain(code: Int) = when (code) {
        200 -> "OK"
        400 -> "HTTP 400 – bad request (point not on a road)"
        401, 403 -> "HTTP $code – key refused. In your TomTom dashboard open the key and tick the \"Traffic API\" product (Traffic Flow), then save"
        404 -> "HTTP 404 – no traffic road here"
        429 -> "HTTP 429 – daily free limit used up"
        else -> "HTTP $code"
    }

    /** One live check with the given key at a point; returns a sentence for the person. Run off the main thread. */
    fun test(key: String, la: Double, lo: Double): String = try {
        val k = key.trim()
        if (k.isEmpty()) "No key entered" else {
            val url = "https://api.tomtom.com/traffic/services/4/flowSegmentData/absolute/10/json?unit=KMPH&point=%.5f,%.5f&key=%s".format(java.util.Locale.US, la, lo, k)
            val c = URL(url).openConnection() as HttpURLConnection
            c.connectTimeout = 8000; c.readTimeout = 8000
            val code = c.responseCode
            val r = if (code == 200) parseFlow(c.inputStream.bufferedReader().use { it.readText() })?.let { "Working: traffic here moves at ${it.first} km/h (free flow ${it.second} km/h)" } ?: "Answered, but the data could not be read" else explain(code)
            c.disconnect(); r
        }
    } catch (e: Throwable) { "No internet or TomTom not reachable (${e.javaClass.simpleName})" }
    private var slowSince = 0L; private var fastAt = 0L; private var lastPoll = 0L; private var busy = false
    private val samples = intArrayOf(400, 1000, 2000)

    fun reset() { jamAhead = null; incidentAhead = null; inJam = false; slowSince = 0; fastAt = 0; lastPoll = 0 }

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
        val key = Prefs.trafficKey.trim()
        if (key.isEmpty() || spd < 8 || RoadAssist.lastFix == 0L) { if (key.isEmpty()) { jamAhead = null; incidentAhead = null }; return }
        if (busy || now - lastPoll < 90_000) return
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
                    val code = c.responseCode
                    if (code != 200) status = explain(code)
                    if (code == 200) {
                        val f = parseFlow(c.inputStream.bufferedReader().use { it.readText() })
                        if (f != null) { okAny = true; if (found == null && isJam(f.first, f.second, f.third)) found = Jam(d, f.first, f.second, f.third) }
                    }
                    c.disconnect()
                }
                var inc: Incident? = null
                try {
                    val cLa = la + 1200 * cos(Math.toRadians(hd)) / 111_320.0; val cLo = lo + 1200 * sin(Math.toRadians(hd)) / (111_320.0 * cos(Math.toRadians(la)))
                    val hLa = 1500 / 111_320.0; val hLo = 1500 / (111_320.0 * cos(Math.toRadians(la)))
                    val iu = "https://api.tomtom.com/traffic/services/5/incidentDetails?key=%s&bbox=%.5f,%.5f,%.5f,%.5f&fields=%s&language=en-GB&timeValidityFilter=present"
                        .format(java.util.Locale.US, key, cLo - hLo, cLa - hLa, cLo + hLo, cLa + hLa,
                            java.net.URLEncoder.encode("{incidents{geometry{type,coordinates},properties{iconCategory,events{description}}}}", "UTF-8"))
                    val ic = URL(iu).openConnection() as HttpURLConnection
                    ic.connectTimeout = 6000; ic.readTimeout = 6000
                    val icode = ic.responseCode
                    if (icode == 200) { inc = parseIncidents(ic.inputStream.bufferedReader().use { it.readText() }, la, lo, hd); okAny = true } else if (!okAny) status = explain(icode)
                    ic.disconnect()
                } catch (_: Throwable) {}
                incidentAhead = inc
                live = okAny; jamAhead = found
                if (okAny) status = "Live traffic working (checked ${java.text.SimpleDateFormat("HH:mm:ss", java.util.Locale.US).format(java.util.Date())})"
            } catch (e: Throwable) { live = false; status = "No internet or TomTom not reachable" } finally { busy = false }
        }.start()
    }
}
