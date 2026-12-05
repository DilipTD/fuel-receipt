package com.dilip.carobd

import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/**
 * Nearby petrol stations for the Home card: stations come from OpenStreetMap (Overpass);
 * the price shown is what you last paid at that station (from your own fill-up log), because no free live price feed exists.
 */
object Stations {
    class St(val name: String, val lat: Double, val lon: Double, val dist: Double, var price: Double?, var exact: Boolean = false)

    private var cache: List<St> = emptyList()
    private var cacheAt = 0L
    private var cacheLat = 0.0
    private var cacheLon = 0.0

    fun find(lat: Double, lon: Double, cb: (List<St>) -> Unit) {
        val main = Handler(Looper.getMainLooper())
        if (cache.isNotEmpty() && System.currentTimeMillis() - cacheAt < 10 * 60_000L && Loc.dist(lat, lon, cacheLat, cacheLon) < 1000) { cb(cache); return }
        Thread {
            var out: List<St> = emptyList()
            val q = "[out:json][timeout:12];(node(around:10000,$lat,$lon)[amenity=fuel];way(around:10000,$lat,$lon)[amenity=fuel];);out tags center 60;"
            for (host in listOf("https://overpass-api.de/api/interpreter", "https://overpass.kumi.systems/api/interpreter")) {
                try {
                    val c = URL("$host?data=" + URLEncoder.encode(q, "UTF-8")).openConnection() as HttpURLConnection
                    c.connectTimeout = 7000; c.readTimeout = 14000
                    c.setRequestProperty("User-Agent", "CarOBDPro/${AppInfo.VERSION} (Android)")
                    val body = c.inputStream.bufferedReader().use { it.readText() }; c.disconnect()
                    val els = JSONObject(body).optJSONArray("elements") ?: continue
                    val list = ArrayList<St>()
                    for (i in 0 until els.length()) {
                        val e = els.getJSONObject(i); val t = e.optJSONObject("tags")
                        val la = e.optDouble("lat", e.optJSONObject("center")?.optDouble("lat") ?: Double.NaN)
                        val lo = e.optDouble("lon", e.optJSONObject("center")?.optDouble("lon") ?: Double.NaN)
                        if (la.isNaN() || lo.isNaN()) continue
                        val nm = listOfNotNull(t?.optString("name"), t?.optString("brand"), t?.optString("operator")).firstOrNull { it.isNotEmpty() } ?: "Petrol station"
                        list += St(nm, la, lo, Loc.dist(lat, lon, la, lo), null)
                    }
                    out = list.sortedBy { it.dist }.take(12)
                    break
                } catch (_: Exception) {}
            }
            try {
                val vid = ObdManager.vehicle.id
                val latest = Db.fuelLogs(vid).firstOrNull { it.qty > 0 && it.cost > 0 }?.let { it.cost / it.qty }
                out.forEach { s -> val p = lastPrice(vid, s); s.price = p ?: latest; s.exact = p != null }
            } catch (_: Exception) {}
            if (out.isNotEmpty()) { cache = out; cacheAt = System.currentTimeMillis(); cacheLat = lat; cacheLon = lon }
            main.post { cb(out) }
        }.start()
    }

    /** Price per unit you last paid at this station (matched by place or by name), or null. */
    private fun lastPrice(vid: Long, s: St): Double? {
        val key = s.name.trim().lowercase()
        val hit = Db.fuelLogs(vid).firstOrNull { l ->
            l.qty > 0 && l.cost > 0 && ((l.lat != null && l.lon != null && Loc.dist(l.lat!!, l.lon!!, s.lat, s.lon) < 250) ||
                (l.station.isNotBlank() && l.station.trim().lowercase() == key))
        }
        return hit?.let { it.cost / it.qty }
    }
}
