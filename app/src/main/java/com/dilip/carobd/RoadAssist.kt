package com.dilip.carobd

import android.content.Context
import android.location.Location
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.Locale
import java.util.concurrent.Executors
import kotlin.math.*

/**
 * Road assistant. Downloads the OpenStreetMap roads and hazards around you into saved map areas (works offline afterwards),
 * matches your GPS position to the right road using your driving direction, and announces limits and hazards – also in the
 * background while the foreground service is running. You can correct a wrong limit and report your own hazards.
 */
object RoadAssist {
    class Info(val road: String, val ref: String, val highway: String, val limit: Int?, val estimated: Boolean, val fetched: Long,
               val source: String = "osm", val wayId: Long = 0L, val conf: Int = 100, val basis: String = "", val lanes: Int = 0,
               val oneway: Boolean = false, val lit: Boolean = false, val urban: Boolean = false)
    class Hazard(val kind: String, val lat: Double, val lon: Double, val label: String, val mine: Boolean = false, val adv: Int = 0)
    class Next(val limit: Int, val dist: Int, val estimated: Boolean, val road: String)
    /** [fl] bits: 1 lit, 2 sidewalk, 4 unpaved, 8 roundabout, bits 8-11 lane count, 12 built-up tag, 13 open-road tag, 14 no limit, 16 motorroad. */
    class Way(val id: Long, val name: String, val ref: String, val hw: String, val limit: Int, val oneway: Boolean, val pts: DoubleArray, val fl: Int = 0, val hgv: Int = -1, val bus: Int = -1, val limB: Int = limit) {
        val lit: Boolean get() = fl and 1 != 0
        val sidewalk: Boolean get() = fl and 2 != 0
        val unpaved: Boolean get() = fl and 4 != 0
        val roundabout: Boolean get() = fl and 8 != 0
        val lanes: Int get() = (fl shr 8) and 15
        val urbanTag: Boolean get() = fl and (1 shl 12) != 0     // map says built-up (maxspeed=DE:urban)
        val ruralTag: Boolean get() = fl and (1 shl 13) != 0     // map says open road (maxspeed=DE:rural)
        val noLimit: Boolean get() = fl and (1 shl 14) != 0      // maxspeed=none / DE:motorway
        val motorroad: Boolean get() = fl and (1 shl 16) != 0    // Kraftfahrstrasse (motorroad=yes)
        val minLa: Double; val maxLa: Double; val minLo: Double; val maxLo: Double
        init {
            var a = 1e9; var b = -1e9; var c = 1e9; var d = -1e9
            var i = 0
            while (i < pts.size) { a = min(a, pts[i]); b = max(b, pts[i]); c = min(c, pts[i + 1]); d = max(d, pts[i + 1]); i += 2 }
            minLa = a; maxLa = b; minLo = c; maxLo = d
        }
    }
    class Tile(val la: Double, val lo: Double, val r: Double, val t: Long, val ways: List<Way>, val hz: List<Hazard>, val lite: Boolean = false)

    @Volatile var info: Info? = null
    @Volatile var hazards: List<Hazard> = emptyList()
    @Volatile var heading: Float? = null
    @Volatile var speedKmh = 0.0
    @Volatile var lat = 0.0
    @Volatile var lon = 0.0
    @Volatile var lastFix = 0L
    @Volatile var status = "Waiting for GPS"
    @Volatile var next: Next? = null
    @Volatile var curve: Pair<Hazard, Int>? = null
    @Volatile var statSec = 0.0
    @Volatile var limSec = 0.0
    @Volatile var overSec = 0.0
    @Volatile var maxOver = 0.0
    @Volatile var topSpd = 0.0
    @Volatile var alertsN = 0
    private val announced = HashSet<String>()
    private val estCache = HashMap<Long, Lim>()
    private var aheadT = 0L
    private var prevFix = 0L

    fun resetStats() { statSec = 0.0; limSec = 0.0; overSec = 0.0; maxOver = 0.0; topSpd = 0.0; alertsN = 0; announced.clear() }
    val log = ArrayDeque<Pair<Long, String>>()

    private val ex = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val tiles = ArrayList<Tile>()
    private var loaded = false
    @Volatile private var busy = false
    @Volatile var lastErr = ""
    private var failUntil = 0L
    private var lastFetchT = 0L
    private var curWay = 0L
    private var lastMatchT = 0L
    private var hazT = 0L
    private var lastLimitSeen: Int? = null; private var limitStable = 0; private var lastAnnounced: Int? = null
    private var lastNotifLimit: Int? = -1

    private const val FILE = "road_areas.json"
    private const val TILE_R = 1500.0
    private const val MAX_TILES = 40
    private const val MAX_WIDE = 900
    private const val WIDE_R = 12000.0
    private val MAJOR_ROADS = "motorway|trunk|primary|secondary|motorway_link|trunk_link|primary_link|secondary_link"
    private const val FRESH_MS = 45L * 86_400_000L
    private val OK_ROADS = "motorway|trunk|primary|secondary|tertiary|unclassified|residential|motorway_link|trunk_link|primary_link|secondary_link|tertiary_link"

    fun compass(deg: Float?): String {
        if (deg == null) return "—"
        val n = listOf("N", "NE", "E", "SE", "S", "SW", "W", "NW")
        return n[((deg + 22.5f) / 45f).toInt() % 8]
    }

    /** Position of the car now, moved [meters] ahead along the heading (where a sign it sees really stands). */
    fun hereAhead(meters: Double): Pair<Double, Double>? {
        if (lastFix == 0L || System.currentTimeMillis() - lastFix > 15_000 || (lat == 0.0 && lon == 0.0)) return null
        val h = heading
        if (h == null || speedKmh < 5) return lat to lon
        return (lat + meters * cos(Math.toRadians(h.toDouble())) / 110540.0) to (lon + meters * sin(Math.toRadians(h.toDouble())) / (111320.0 * cos(Math.toRadians(lat))))
    }

    /** Which saved map covers the current position: town, wide (highways only) or none. */
    fun coverage(): String = if (covered(lat, lon, 0.0, false)) "town" else if (coveredWide(lat, lon)) "wide" else "none"

    fun addLog(s: String) { try { DriveLog.event(s) } catch (_: Throwable) {}; synchronized(log) { log.addFirst(System.currentTimeMillis() to s); while (log.size > 30) log.removeLast() } }

    /* ---------------- user data: limit corrections and own hazards ---------------- */

    private fun fixes(): JSONObject = try { JSONObject(Prefs.roadFix) } catch (_: Exception) { JSONObject() }

    fun setLimitFix(wayId: Long, limit: Int?) {
        if (wayId == 0L) return
        val o = fixes()
        if (limit == null) o.remove(wayId.toString()) else o.put(wayId.toString(), limit)
        Prefs.roadFix = o.toString()
        lastMatchT = 0L
    }

    private var camMap: HashMap<String, Int>? = null

    /** After a restore: forget cached corrections so the restored ones are used. */
    fun reloadUserData() { camMap = null; hazT = 0L; lastMatchT = 0L; synchronized(estCache) { estCache.clear() }; info = null; curWay = 0L }

    /** Car, Truck or Bus – from the active vehicle in the Garage. */
    private fun vclass(): String = try { Prefs.vehicleClass(ObdManager.vehicle.id) } catch (_: Throwable) { "Car" }
    private const val TRUCK_CAP = 80

    /** The marked limit of a way for the current vehicle class (0 or less = none). */
    private fun markedFor(w: Way, cls: String, dir: Int = 0): Int {
        // dir 0 = along the drawing direction of the road, 1 = against it, -1 = unknown (the lower of both)
        val cars = when (dir) { 1 -> w.limB; -1 -> if (w.limit > 0 && w.limB > 0) min(w.limit, w.limB) else max(w.limit, w.limB); else -> w.limit }
        return when (cls) {
            "Truck" -> if (w.hgv > 0) w.hgv else if (cars > 0) min(cars, TRUCK_CAP) else -1
            "Bus" -> if (w.bus > 0) w.bus else if (w.hgv > 0) w.hgv else cars
            else -> cars
        }
    }

    /** Which way the car travels along a road: 0 = with its drawing direction, 1 = against it, -1 = unknown (no heading). */
    private fun travelDir(w: Way, la: Double, lo: Double, hd: Float?): Int {
        if (w.oneway) return 0
        if (w.limit == w.limB) return 0
        if (hd == null) return -1
        var bd = 1e9; var bb = 0.0; var k = 0
        while (k < w.pts.size - 2) {
            val d = segDist(la, lo, w.pts[k], w.pts[k + 1], w.pts[k + 2], w.pts[k + 3])
            if (d < bd) { bd = d; bb = bearingTo(w.pts[k], w.pts[k + 1], w.pts[k + 2], w.pts[k + 3]) }
            k += 2
        }
        return if (angDiff(bb, hd.toDouble()) < 90) 0 else 1
    }

    /** Limits read from signs by the camera, kept per road and direction of travel ("wayId:direction"). */
    private fun cams(): HashMap<String, Int> = camMap ?: HashMap<String, Int>().also { m ->
        try { val o = JSONObject(Prefs.roadCam2); for (k in o.keys()) m[k] = o.getInt(k) } catch (_: Exception) {}
        camMap = m
    }
    @Volatile private var curDir = 0
    private fun saveCams(m: HashMap<String, Int>) { val o = JSONObject(); for ((k, v) in m) o.put(k, v); Prefs.roadCam2 = o.toString(); lastMatchT = 0L }

    // last speed-limit sign read by the camera: stays in force until another sign, an end sign, a turn onto another road, 20 km or 30 minutes
    @Volatile private var sgLimit = 0; @Volatile private var sgAt = 0L; @Volatile private var sgLa = 0.0; @Volatile private var sgLo = 0.0; @Volatile private var sgRoad = ""

    /** Signs only: the speed-limit sign the camera read last, if it still applies. */
    private fun signCarry(w: Way?): Int {
        if (sgLimit <= 0) return 0
        val now = System.currentTimeMillis()
        if (now - sgAt > 30 * 60_000L || Loc.dist(lat, lon, sgLa, sgLo) > 20.0) { sgLimit = 0; return 0 }
        val r = if (w == null) "" else (w.ref.ifBlank { w.name })
        if (sgRoad.isNotEmpty() && r.isNotEmpty() && r != sgRoad) return 0   // turned onto another road
        return sgLimit
    }

    /** Called for every speed-limit sign the camera reads (before any road matching). */
    fun signSeen(limit: Int) {
        sgLimit = limit; sgAt = System.currentTimeMillis(); sgLa = lat; sgLo = lon
        sgRoad = info?.let { it.ref.ifBlank { it.road } } ?: ""
        lastMatchT = 0L
        addLog("Sign: speed limit $limit")
    }

    /** "End of 80 limit" (id 6) and "End of all limits" (id 32) cancel the sign limit. */
    fun signEnd(id: Int) {
        if (id == 32 || (id == 6 && sgLimit == 80)) { sgLimit = 0; lastMatchT = 0L; addLog("Sign: end of the speed limit") }
    }

    /** A speed-limit sign read by the camera applies to the road you are on (kept until you correct it). Returns false when no road is matched. */
    fun cameraLimit(limit: Int): Boolean {
        val id = curWay
        if (id == 0L || info == null) return false
        val m = cams()
        val key = "$id:$curDir"
        if (m[key] != limit) {
            m[key] = limit
            saveCams(m)
            addLog("Camera read a $limit sign" + (info?.road?.takeIf { it.isNotEmpty() }?.let { " · $it" } ?: ""))
            info = info?.let { Info(it.road, it.ref, it.highway, limit, false, it.fetched, "cam", it.wayId, 90, "Read from a road sign by the camera", it.lanes, it.oneway, it.lit, it.urban) }
        }
        return true
    }

    fun forgetCamera(wayId: Long) {
        val m = cams(); m.remove("$wayId:0"); m.remove("$wayId:1"); m.remove("$wayId:-1")
        saveCams(m)
    }

    fun hazardNear(kind: String, meters: Double): Boolean =
        (userHazards() + hazards).any { it.kind == kind && Loc.dist(lat, lon, it.lat, it.lon) * 1000 < meters }

    private fun userHazards(): List<Hazard> = try {
        val a = JSONArray(Prefs.roadUserHaz)
        (0 until a.length()).map { val o = a.getJSONObject(it); Hazard(o.getString("k"), o.getDouble("a"), o.getDouble("o"), o.optString("b", labelFor(o.getString("k"))), true) }
    } catch (_: Exception) { emptyList() }

    /** Road assistant runs always (works alone on GPS + offline map) or only while the ELM327 adapter is connected. */
    fun active(): Boolean = Prefs.roadAssist && Pro.isPro() && (Prefs.roadMode == "always" || ObdManager.state == ObdManager.State.CONNECTED)

    fun modeText(): String = when {
        !Prefs.roadAssist -> "Off"
        !Pro.isPro() -> "Pro feature – unlock in More → Pro"
        Prefs.roadMode == "always" -> "Always on – works without the adapter"
        ObdManager.state == ObdManager.State.CONNECTED -> "On – ELM327 connected"
        else -> "Waiting – starts when the ELM327 connects"
    }

    fun labelFor(kind: String) = when (kind) {
        "bump" -> "Speed breaker"; "camera" -> "Speed camera"; "pothole" -> "Pothole"; "curve" -> "Sharp curve"
        "school" -> "School zone"; "hospital" -> "Hospital zone"; "rail" -> "Level crossing"; "toll" -> "Toll plaza"; "accident" -> "Accident"; "flood" -> "Waterlogging"
        "work" -> "Road work"; "animal" -> "Animals"; "police" -> "Police check"; "fog" -> "Fog"; "narrow" -> "Narrow road"
        "cross" -> "Pedestrian crossing"; "rumble" -> "Rumble strip"; "hill" -> "Steep hill"; "round" -> "Roundabout"; "tunnel" -> "Tunnel"
        "junction" -> "Dangerous junction"; "slip" -> "Slippery road"; "rocks" -> "Falling rocks"; else -> "Hazard"
    }

    fun reportHazard(kind: String): Boolean {
        if (lastFix == 0L || (lat == 0.0 && lon == 0.0)) return false
        val a = try { JSONArray(Prefs.roadUserHaz) } catch (_: Exception) { JSONArray() }
        val out = JSONArray()
        val start = max(0, a.length() - 399)
        for (i in start until a.length()) out.put(a.get(i))
        out.put(JSONObject().put("k", kind).put("a", lat).put("o", lon).put("b", labelFor(kind)))
        Prefs.roadUserHaz = out.toString(); hazT = 0L
        addLog("You reported: ${labelFor(kind)}")
        return true
    }

    /** Removes your own hazards within 80 m; returns how many. */
    fun removeMyHazardsHere(): Int {
        val keep = JSONArray(); var n = 0
        val a = try { JSONArray(Prefs.roadUserHaz) } catch (_: Exception) { JSONArray() }
        for (i in 0 until a.length()) {
            val o = a.getJSONObject(i)
            if (Loc.dist(lat, lon, o.getDouble("a"), o.getDouble("o")) * 1000 < 80) n++ else keep.put(o)
        }
        Prefs.roadUserHaz = keep.toString(); hazT = 0L
        return n
    }

    /* ---------------- saved map areas ---------------- */

    private fun file(): File? = try { File(ObdManager.app.filesDir, FILE) } catch (_: Exception) { null }

    private fun loadTiles() {
        if (loaded) return
        loaded = true
        val f = file() ?: return
        if (!f.exists()) return
        try {
            val root = JSONObject(f.readText())
            val old = root.optInt("v", 1) < 4   // saved before the extra warning types: still used, but refreshed when online
            val ta = root.getJSONArray("tiles")
            for (i in 0 until ta.length()) {
                val o = ta.getJSONObject(i)
                val ways = ArrayList<Way>()
                val wa = o.getJSONArray("ways")
                for (k in 0 until wa.length()) {
                    val w = wa.getJSONObject(k); val p = w.getJSONArray("p")
                    ways += Way(w.getLong("i"), w.optString("n"), w.optString("f"), w.optString("h"), w.optInt("l", -1), w.optInt("o") == 1,
                        DoubleArray(p.length()) { p.getDouble(it) }, w.optInt("x", 0), w.optInt("lh", -1), w.optInt("lb", -1), w.optInt("lr", w.optInt("l", -1)))
                }
                val hz = ArrayList<Hazard>(); val ha = o.getJSONArray("hz")
                for (k in 0 until ha.length()) { val h = ha.getJSONObject(k); hz += Hazard(h.getString("k"), h.getDouble("a"), h.getDouble("o"), h.optString("b", labelFor(h.getString("k")))) }
                tiles += Tile(o.getDouble("la"), o.getDouble("lo"), o.getDouble("r"), if (old) 0L else o.getLong("t"), ways, hz, o.optInt("lt") == 1)
            }
        } catch (_: Exception) {
            tiles.clear()
        }
    }

    private fun saveTiles() {
        val f = file() ?: return
        try {
            val ta = JSONArray()
            for (t in tiles) {
                val wa = JSONArray()
                for (w in t.ways) {
                    val p = JSONArray(); w.pts.forEach { p.put(Math.round(it * 1e5) / 1e5) }
                    wa.put(JSONObject().put("i", w.id).put("n", w.name).put("f", w.ref).put("h", w.hw).put("l", w.limit).put("o", if (w.oneway) 1 else 0).put("x", w.fl).put("lh", w.hgv).put("lb", w.bus).put("lr", w.limB).put("p", p))
                }
                val ha = JSONArray()
                t.hz.forEach { ha.put(JSONObject().put("k", it.kind).put("a", it.lat).put("o", it.lon).put("b", it.label)) }
                ta.put(JSONObject().put("la", t.la).put("lo", t.lo).put("r", t.r).put("t", t.t).put("lt", if (t.lite) 1 else 0).put("ways", wa).put("hz", ha))
            }
            f.writeText(JSONObject().put("v", 4).put("tiles", ta).toString())
        } catch (_: Exception) {
        }
    }

    /** The saved offline map file (for backup), or null. */
    fun mapFile(): File? = file()?.takeIf { it.exists() && it.length() > 20 }

    /** After a restore: drop the in-memory copy so the restored file is read. */
    /** Installs a restored map file at the place the app reads it from. */
    fun installMapFile(src: File): Boolean = try {
        val dst = file()
        if (dst != null && src.length() > 20) { src.copyTo(dst, true); true } else false
    } catch (_: Exception) { false }

    fun reloadMaps() { synchronized(tiles) { tiles.clear(); estCache.clear(); loaded = false }; info = null; next = null; curve = null; curWay = 0L; lastMatchT = 0L }

    fun savedInfo(): String {
        synchronized(tiles) { loadTiles() }
        val kb = (file()?.length() ?: 0L) / 1024
        val n = synchronized(tiles) { tiles.size }
        val nl = synchronized(tiles) { tiles.count { it.lite } }
        return if (n == 0) "No saved map yet – drive with internet, or download this area" else "$n saved area(s)${if (nl > 0) " ($nl wide highway)" else ""} · ${if (kb > 1024) "%.1f MB".format(kb / 1024.0) else "$kb KB"} · works offline" + hazardSummary().let { if (it.isEmpty()) "" else "\nMap warnings: $it" }
    }

    internal fun addTileForTest(t: Tile) { addTile(t, false) }

    /** Country rules for estimated limits: auto, IN, DE or XX. */
    fun setRules(v: String) { Prefs.roadRules = v; synchronized(estCache) { estCache.clear() }; lastMatchT = 0L }

    fun clearSaved() { synchronized(tiles) { tiles.clear(); estCache.clear(); file()?.delete() }; info = null; next = null; curve = null }

    /** [lite]: also count wide highway-only areas (they do not replace detailed town maps). */
    private fun covered(la: Double, lo: Double, margin: Double, fresh: Boolean, lite: Boolean = false): Boolean = synchronized(tiles) {
        val now = System.currentTimeMillis()
        tiles.any { (lite || !it.lite) && (!fresh || now - it.t < FRESH_MS) && Loc.dist(la, lo, it.la, it.lo) * 1000 <= it.r - margin }
    }

    private fun coveredWide(la: Double, lo: Double): Boolean = synchronized(tiles) {
        val now = System.currentTimeMillis()
        tiles.any { it.lite && now - it.t < FRESH_MS && Loc.dist(la, lo, it.la, it.lo) * 1000 <= it.r - 1500 }
    }

    private fun addTile(t: Tile, save: Boolean = true) = synchronized(tiles) {
        tiles.removeAll { it.lite == t.lite && Loc.dist(it.la, it.lo, t.la, t.lo) * 1000 < (if (t.lite) 2500 else 300) }
        tiles += t
        estCache.clear()
        while (tiles.count { !it.lite } > MAX_TILES) tiles.remove(tiles.filter { !it.lite }.minByOrNull { it.t })
        while (tiles.count { it.lite } > MAX_WIDE) tiles.remove(tiles.filter { it.lite }.minByOrNull { it.t })
        if (save) saveTiles()
    }

    /** Used by tests and offline import. */
    fun installTile(t: Tile) = addTile(t)

    /** Download a wide area (about 6 km square) around the current position for offline use, in the background. */
    fun downloadArea(radius: Double = TILE_R, cb: (String) -> Unit) {
        if (busy) { cb("A map download is already running"); return }
        val la = if (lastFix != 0L) lat else Loc.here(ObdManager.app, true)?.first
        val lo = if (lastFix != 0L) lon else Loc.here(ObdManager.app, true)?.second
        if (la == null || lo == null) { cb("No position yet – wait for GPS"); return }
        busy = true; status = "Downloading map 0/9…"
        try { ObdService.start(ObdManager.app) } catch (_: Throwable) {}
        ex.execute {
            var ok = 0; var ways = 0; var hz = 0
            try {
                val order = listOf(0 to 0, 1 to 0, -1 to 0, 0 to 1, 0 to -1, 1 to 1, -1 to -1, 1 to -1, -1 to 1)
                for ((i, o) in order.withIndex()) {
                    status = "Downloading map ${i + 1}/9…"
                    val tla = la + o.first * 2000.0 / 110540.0
                    val tlo = lo + o.second * 2000.0 / (111320.0 * cos(Math.toRadians(la)))
                    val t = fetchTile(tla, tlo, radius)
                    if (t != null) { addTile(t); ok++; ways += t.ways.size; hz += t.hz.size; lastMatchT = 0L }
                    else if (i == 0) break   // no internet / servers busy: stop early
                }
            } catch (_: Exception) {
            } finally { busy = false; status = "Tracking" }
            val msg = if (ok == 0) "Download failed (${lastErr.ifEmpty { "no internet" }}). Try again in a minute." else "Saved $ok of 9 map areas: $ways roads, $hz hazards. Works offline now."
            main.post { cb(msg) }
        }
    }

    /* ---------------- wide area download (highways, up to 200 km) and automatic prefetch ---------------- */

    private val dlEx = Executors.newSingleThreadExecutor()
    @Volatile var dlBusy = false
    @Volatile var dlPct = 0
    @Volatile var dlText = ""
    @Volatile private var dlCancel = false
    private var autoWideT = 0L

    fun cancelDownload() { dlCancel = true }

    fun isOnline(): Boolean = try {
        val cm = ObdManager.app.getSystemService(android.net.ConnectivityManager::class.java)
        val n = cm?.activeNetwork
        n != null && cm.getNetworkCapabilities(n)?.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
    } catch (_: Throwable) { false }

    /** Number of 16 km areas needed for a radius. */
    fun areasFor(radiusKm: Int): Int = wideGrid(0.0, 0.0, radiusKm).size

    private fun wideGrid(la: Double, lo: Double, radiusKm: Int): List<Pair<Double, Double>> {
        val step = 16000.0
        val n = (radiusKm * 1000.0 / step).toInt() + 1
        val out = ArrayList<Pair<Double, Double>>()
        for (i in -n..n) for (j in -n..n) {
            val dn = i * step; val de = j * step
            if (sqrt(dn * dn + de * de) > radiusKm * 1000.0 + 4000.0) continue
            out += (la + dn / 110540.0) to (lo + de / (111320.0 * cos(Math.toRadians(la))))
        }
        return out.sortedBy { Loc.dist(la, lo, it.first, it.second) }
    }

    /** Downloads all highways and highway hazards within [radiusKm] of here, in the background, with a percentage. Safe to repeat: finished areas are skipped. */
    fun downloadWide(radiusKm: Int, cb: (String) -> Unit) {
        if (dlBusy) { cb("A map download is already running"); return }
        val la = if (lastFix != 0L) lat else Loc.here(ObdManager.app, true)?.first
        val lo = if (lastFix != 0L) lon else Loc.here(ObdManager.app, true)?.second
        if (la == null || lo == null) { cb("No position yet – wait for GPS"); return }
        if (!isOnline()) { cb("No internet connection"); return }
        dlBusy = true; dlCancel = false; dlPct = 0; dlText = "Starting…"
        try { ObdService.start(ObdManager.app) } catch (_: Throwable) {}
        dlEx.execute {
            var ok = 0; var fail = 0; var skipped = 0; var streak = 0
            val grid = wideGrid(la, lo, radiusKm)
            try {
                // town detail around you first, so the screen works at once
                try { fetchTile(la, lo, TILE_R)?.let { addTile(it); lastMatchT = 0L } } catch (_: Exception) {}
                for ((i, p) in grid.withIndex()) {
                    if (dlCancel) break
                    dlPct = (i * 100 / grid.size)
                    dlText = "Downloading $dlPct% · area ${i + 1} of ${grid.size}"
                    if (coveredWide(p.first, p.second)) { skipped++; continue }
                    val t = try { fetchTile(p.first, p.second, WIDE_R, true) } catch (_: Exception) { null }
                    if (t != null) { addTile(t, save = ok % 6 == 5); ok++; streak = 0; lastMatchT = 0L }
                    else { fail++; streak++; if (streak >= 6) break }
                    try { Thread.sleep(900) } catch (_: Exception) {}
                }
            } finally {
                synchronized(tiles) { saveTiles() }
                dlBusy = false; dlPct = if (fail == 0 && !dlCancel) 100 else dlPct; dlText = ""
            }
            val msg = when {
                dlCancel -> "Stopped. $ok new areas saved; tap Download again to continue."
                streak >= 6 -> "Stopped – the map servers are not answering (${lastErr.ifEmpty { "busy" }}). $ok saved; try again later, it continues where it stopped."
                fail > 0 -> "Done with $fail areas missing (servers busy). Tap Download again to finish them."
                else -> "Map ready: ${ok + skipped} areas, radius $radiusKm km. Works offline."
            }
            main.post { cb(msg) }
        }
    }

    /** Keeps highway maps ahead of you so the road is known before you reach it. */
    private fun autoWide() {
        if (!Prefs.mapAuto || dlBusy) return
        val now = System.currentTimeMillis()
        if (now < autoWideT) return
        var cLa = lat; var cLo = lon
        if (coveredWide(lat, lon)) {
            val h = heading ?: return
            if (speedKmh < 25) return
            val d = 14000.0
            cLa = lat + d * cos(Math.toRadians(h.toDouble())) / 110540.0
            cLo = lon + d * sin(Math.toRadians(h.toDouble())) / (111320.0 * cos(Math.toRadians(lat)))
            if (coveredWide(cLa, cLo)) return
        }
        if (!isOnline()) return
        autoWideT = now + 45_000
        dlBusy = true; dlText = "Updating highway map ahead…"; dlPct = 0
        dlEx.execute {
            try {
                val t = fetchTile(cLa, cLo, WIDE_R, true)
                if (t != null) { addTile(t); lastMatchT = 0L; autoWideT = 0L } else autoWideT = System.currentTimeMillis() + 120_000
            } catch (_: Exception) { autoWideT = System.currentTimeMillis() + 120_000 }
            finally { dlBusy = false; dlText = "" }
        }
    }

    private fun fetchTile(la: Double, lo: Double, r: Double, lite: Boolean = false): Tile? {
        val ri = r.toInt()
        val q = if (lite) "[out:json][timeout:90];(way(around:$ri,$la,$lo)[\"highway\"~\"^($MAJOR_ROADS)\$\"];" +
                "node(around:$ri,$la,$lo)[\"highway\"=\"speed_camera\"];node(around:$ri,$la,$lo)[\"traffic_calming\"~\"bump|hump|table|cushion\"];" +
                "node(around:$ri,$la,$lo)[\"railway\"=\"level_crossing\"];node(around:$ri,$la,$lo)[\"barrier\"=\"toll_booth\"];" +
                "node(around:$ri,$la,$lo)[\"hazard\"];node(around:$ri,$la,$lo)[\"enforcement\"];node(around:$ri,$la,$lo)[\"highway\"=\"traffic_signals\"];way(around:$ri,$la,$lo)[\"highway\"=\"construction\"];);out tags geom;" else "[out:json][timeout:50];(way(around:$ri,$la,$lo)[\"highway\"~\"^($OK_ROADS)\$\"];" +
                "node(around:$ri,$la,$lo)[\"highway\"=\"speed_camera\"];node(around:$ri,$la,$lo)[\"traffic_calming\"];" +
                "node(around:$ri,$la,$lo)[\"amenity\"~\"^(school|hospital)\$\"];node(around:$ri,$la,$lo)[\"railway\"=\"level_crossing\"];" +
                "node(around:$ri,$la,$lo)[\"barrier\"=\"toll_booth\"];node(around:$ri,$la,$lo)[\"hazard\"];node(around:$ri,$la,$lo)[\"enforcement\"];node(around:$ri,$la,$lo)[\"highway\"=\"traffic_signals\"];" +
                "node(around:$ri,$la,$lo)[\"highway\"=\"crossing\"][\"crossing\"!=\"unmarked\"];node(around:$ri,$la,$lo)[\"barrier\"=\"cattle_grid\"];" +
                "way(around:$ri,$la,$lo)[\"highway\"=\"construction\"];);out tags geom;"
        var body: String? = null
        val errs = ArrayList<String>()
        val hosts = listOf("https://overpass-api.de/api/interpreter", "https://overpass.kumi.systems/api/interpreter",
            "https://overpass.private.coffee/api/interpreter", "https://maps.mail.ru/osm/tools/overpass/api/interpreter")
        for (round in 0..1) {
            for (host in hosts) {
                try {
                    val c = URL(host).openConnection() as HttpURLConnection
                    c.requestMethod = "POST"; c.doOutput = true
                    c.connectTimeout = 10000; c.readTimeout = if (lite) 100000 else 50000
                    c.setRequestProperty("User-Agent", "CarOBDPro/${AppInfo.VERSION} (Android; personal OBD app)")
                    c.setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
                    c.outputStream.use { it.write(("data=" + URLEncoder.encode(q, "UTF-8")).toByteArray()) }
                    val code = c.responseCode
                    if (code == 200) body = c.inputStream.bufferedReader().use { it.readText() }
                    else errs += "${URL(host).host} HTTP $code"
                    c.disconnect()
                    if (body != null && body.trimStart().startsWith("{")) break else body = null
                } catch (e: Exception) { errs += "${URL(host).host}: ${e.javaClass.simpleName}" }
            }
            if (body != null) break
            try { Thread.sleep(2500) } catch (_: Exception) {}
        }
        if (body == null) { lastErr = errs.takeLast(2).joinToString("; "); return null }
        lastErr = ""
        return parseTile(body ?: return null, la, lo, r, lite)
    }

    /** Turns the Overpass answer into roads and warnings. */
    internal fun parseTile(body: String, la: Double, lo: Double, r: Double, lite: Boolean): Tile? {
        val els = JSONObject(body).optJSONArray("elements") ?: return null
        val ways = ArrayList<Way>(); val hz = ArrayList<Hazard>()
        for (i in 0 until els.length()) {
            val e = els.getJSONObject(i); val tags = e.optJSONObject("tags") ?: JSONObject()
            if (e.getString("type") == "way") {
                val g = e.optJSONArray("geometry") ?: continue
                if (g.length() < 2) continue
                if (tags.optString("highway") == "construction") {   // a road under construction: warn about road work
                    val mid = g.getJSONObject(g.length() / 2)
                    hz += Hazard("work", mid.getDouble("lat"), mid.getDouble("lon"), "Road work")
                    continue
                }
                var pts = DoubleArray(g.length() * 2)
                for (k in 0 until g.length()) { val p = g.getJSONObject(k); pts[k * 2] = p.getDouble("lat"); pts[k * 2 + 1] = p.getDouble("lon") }
                if (lite && g.length() > 3) pts = thin(pts)
                val rev = tags.optString("oneway").let { it == "-1" || it == "reverse" }   // traffic runs against the drawing direction: turn the road round
                if (rev) { val r = DoubleArray(pts.size); val np = pts.size / 2; for (q in 0 until np) { r[q * 2] = pts[(np - 1 - q) * 2]; r[q * 2 + 1] = pts[(np - 1 - q) * 2 + 1] }; pts = r }
                val ow = rev || tags.optString("oneway").let { it == "yes" || it == "1" || it == "true" } || tags.optString("junction") == "roundabout"
                val msRaw = tags.optString("maxspeed").ifBlank { tags.optString("maxspeed:forward") }
                val msSym = (msRaw + ";" + tags.optString("maxspeed:type") + ";" + tags.optString("source:maxspeed")).lowercase()
                val symLim = if (msSym.contains("walk") || msSym.contains("living_street")) 7 else if (msSym.contains("zone30") || msSym.contains("zone:30")) 30 else -1
                // limits can differ by direction: maxspeed:forward / maxspeed:backward follow the drawing direction of the road
                val limF = parseLimit(tags.optString("maxspeed")) ?: parseLimit(tags.optString("maxspeed:forward")) ?: symLim
                val limR = parseLimit(tags.optString("maxspeed")) ?: parseLimit(tags.optString("maxspeed:backward")) ?: symLim
                val lim = if (rev) limR else limF
                val hgv = parseLimit(tags.optString("maxspeed:hgv").ifBlank { tags.optString("maxspeed:hgv:forward") }) ?: -1
                val bus = parseLimit(tags.optString("maxspeed:bus").ifBlank { tags.optString("maxspeed:bus:forward") }) ?: -1
                var fl = 0
                if (tags.optString("lit") == "yes") fl = fl or 1
                if (listOf("sidewalk", "sidewalk:both", "sidewalk:left", "sidewalk:right").any { k -> tags.optString(k).let { it.isNotEmpty() && it != "no" && it != "none" } }) fl = fl or 2
                if (tags.optString("surface") in setOf("unpaved", "gravel", "dirt", "ground", "sand", "earth", "mud", "grass", "compacted", "fine_gravel")) fl = fl or 4
                if (tags.optString("junction") == "roundabout") fl = fl or 8
                fl = fl or ((tags.optString("lanes").toIntOrNull() ?: 0).coerceIn(0, 15) shl 8)
                if (msSym.contains("urban")) fl = fl or (1 shl 12)
                if (msSym.contains("rural")) fl = fl or (1 shl 13)
                if (msRaw.trim().lowercase() == "none" || msSym.contains("motorway")) fl = fl or (1 shl 14)
                if (tags.optString("motorroad") == "yes") fl = fl or (1 shl 16)
                ways += Way(e.getLong("id"), tags.optString("name"), tags.optString("ref"), tags.optString("highway"), lim, ow, pts, fl, hgv, bus, if (rev) limF else limR)
                // warnings that come from the road itself
                val n2 = pts.size
                val inc = Regex("-?\\d+(\\.\\d+)?").find(tags.optString("incline"))?.value?.toDoubleOrNull()
                if (inc != null && abs(inc) >= 8 && tags.optString("incline").contains("%")) { hz += Hazard("hill", pts[0], pts[1], "Steep hill"); hz += Hazard("hill", pts[n2 - 2], pts[n2 - 1], "Steep hill") }
                if (tags.optString("tunnel") == "yes") { hz += Hazard("tunnel", pts[0], pts[1], "Tunnel"); hz += Hazard("tunnel", pts[n2 - 2], pts[n2 - 1], "Tunnel") }
                if (tags.optString("junction") == "roundabout") { var sa = 0.0; var so = 0.0; for (q in 0 until n2 / 2) { sa += pts[q * 2]; so += pts[q * 2 + 1] }; hz += Hazard("round", sa / (n2 / 2), so / (n2 / 2), "Roundabout") }
            } else {
                val nl = e.optDouble("lat", Double.NaN); val no = e.optDouble("lon", Double.NaN)
                if (nl.isNaN()) continue
                val tc = tags.optString("traffic_calming")
                val enf = tags.optString("enforcement")
                when {
                    tags.optString("highway") == "speed_camera" -> hz += Hazard("camera", nl, no, "Speed camera")
                    enf.isNotEmpty() -> hz += Hazard("camera", nl, no, if (enf == "traffic_signals" || enf == "red_light") "Red-light camera" else "Speed camera")
                    tags.optString("hazard").isNotEmpty() -> hz += hazardFromTag(tags.optString("hazard"), nl, no)
                    tc == "rumble_strip" -> hz += Hazard("rumble", nl, no, "Rumble strip")
                    tc.isNotEmpty() -> hz += Hazard("bump", nl, no, if (tc.contains("bump") || tc.contains("hump") || tc == "table" || tc == "cushion") "Speed breaker" else "Traffic calming")
                    tags.optString("highway") == "traffic_signals" -> hz += Hazard("signal", nl, no, "Traffic signal")
                    tags.optString("highway") == "crossing" -> hz += Hazard("cross", nl, no, "Pedestrian crossing")
                    tags.optString("barrier") == "cattle_grid" -> hz += Hazard("animal", nl, no, "Cattle grid")
                    tags.optString("amenity") == "school" -> hz += Hazard("school", nl, no, "School zone")
                    tags.optString("amenity") == "hospital" -> hz += Hazard("hospital", nl, no, "Hospital zone")
                    tags.optString("railway") == "level_crossing" -> hz += Hazard("rail", nl, no, "Level crossing")
                    tags.optString("barrier") == "toll_booth" -> hz += Hazard("toll", nl, no, "Toll plaza")
                }
            }
        }
        return Tile(la, lo, r, System.currentTimeMillis(), ways, hz, lite)
    }

    /** OpenStreetMap hazard=* values mapped to the app's warning kinds. */
    private fun hazardFromTag(v: String, la: Double, lo: Double): Hazard {
        val t = v.substringBefore(';').trim().lowercase()
        return when {
            t == "bump" || t == "speed_bump" -> Hazard("bump", la, lo, "Speed breaker")
            t == "damaged_road" || t == "pothole" -> Hazard("pothole", la, lo, "Damaged road")
            t == "dangerous_junction" || t == "junction" -> Hazard("junction", la, lo, "Dangerous junction")
            t == "slippery_road" || t == "ice" || t == "snow" || t == "slippery" -> Hazard("slip", la, lo, "Slippery road")
            t.contains("rock") -> Hazard("rocks", la, lo, "Falling rocks")
            t == "animal_crossing" || t == "cattle" || t == "deer" || t == "animals" -> Hazard("animal", la, lo, "Animals on the road")
            t == "roadworks" || t == "road_works" || t == "construction" -> Hazard("work", la, lo, "Road work")
            t == "turn" || t == "curve" || t == "bend" || t == "sharp_curve" || t == "winding_road" -> Hazard("curve", la, lo, "Sharp curve")
            t == "road_narrows" || t == "narrow" -> Hazard("narrow", la, lo, "Road narrows")
            t == "steep_slope" || t == "downhill" || t == "steep_hill" -> Hazard("hill", la, lo, "Steep hill")
            t == "children" || t == "school" -> Hazard("school", la, lo, "Children crossing")
            t == "pedestrians" || t == "pedestrian_crossing" -> Hazard("cross", la, lo, "Pedestrian crossing")
            t == "flooding" || t == "flood" || t == "water" -> Hazard("flood", la, lo, "Waterlogging")
            t == "fog" -> Hazard("fog", la, lo, "Fog")
            else -> Hazard("warn", la, lo, "Road warning")
        }
    }

    /** How many warnings of each kind are in the saved maps, e.g. "3 speed cameras · 12 speed breakers". */
    fun hazardSummary(): String {
        val cnt = LinkedHashMap<String, Int>()
        synchronized(tiles) { for (t in tiles) for (h in t.hz) cnt[h.kind] = (cnt[h.kind] ?: 0) + 1 }
        if (cnt.isEmpty()) return ""
        return cnt.entries.sortedByDescending { it.value }.joinToString(" · ") { "${it.value} ${labelFor(it.key).lowercase()}" }
    }

    /** Drop points closer than 12 m to the previous kept one (keeps bends, shrinks the wide highway maps). */
    private fun thin(p: DoubleArray): DoubleArray {
        val o = ArrayList<Double>(); o += p[0]; o += p[1]
        var la = p[0]; var lo = p[1]
        var i = 2
        while (i < p.size - 2) {
            if (Loc.dist(la, lo, p[i], p[i + 1]) * 1000 >= 12) { o += p[i]; o += p[i + 1]; la = p[i]; lo = p[i + 1] }
            i += 2
        }
        o += p[p.size - 2]; o += p[p.size - 1]
        return o.toDoubleArray()
    }

    /* ---------------- live tracking ---------------- */

    fun onLocation(l: Location) {
        if (!active()) return
        // a poor fix (cell/Wi-Fi guess, tunnel, urban canyon) must not move us onto another road
        if (l.hasAccuracy() && l.accuracy > 60f && info != null && lastFix != 0L && System.currentTimeMillis() - lastFix < 8000) return
        prevFix = lastFix
        lat = l.latitude; lon = l.longitude; lastFix = System.currentTimeMillis()
        speedKmh = if (l.hasSpeed()) l.speed * 3.6 else 0.0
        if (l.hasBearing() && speedKmh > 4) heading = l.bearing
        synchronized(tiles) { loadTiles() }
        maybeFetch()
        autoWide()
        matchRoad(l)
        refreshHazards()
        updateStats()
        evaluate()
        try { DriveLog.fix(l) } catch (_: Throwable) {}
    }

    private fun updateStats() {
        val dt = if (prevFix > 0) ((lastFix - prevFix) / 1000.0).coerceIn(0.0, 5.0) else 0.0
        if (speedKmh <= 3) return
        statSec += dt; topSpd = max(topSpd, speedKmh)
        val i = info ?: return
        val lim = i.limit ?: return
        if (i.estimated && !Prefs.roadEstWarn) return
        limSec += dt
        if (speedKmh > lim + Prefs.speedMargin) { overSec += dt; maxOver = max(maxOver, speedKmh - lim) }
    }

    private fun maybeFetch() {
        val now = System.currentTimeMillis()
        if (busy || now < failUntil || now - lastFetchT < 20_000) return
        var cLa = lat; var cLo = lon
        if (covered(lat, lon, 250.0, true)) {
            // already covered here: prefetch the area ahead while driving
            val h = heading ?: return
            if (speedKmh < 20) return
            val d = 1100.0
            val aLa = lat + d * cos(Math.toRadians(h.toDouble())) / 110540.0
            val aLo = lon + d * sin(Math.toRadians(h.toDouble())) / (111320.0 * cos(Math.toRadians(lat)))
            if (covered(aLa, aLo, 200.0, true)) return
            cLa = aLa; cLo = aLo
        }
        busy = true; lastFetchT = now
        if (info == null) status = "Loading map…"
        ex.execute {
            try {
                val t = fetchTile(cLa, cLo, TILE_R)
                if (t != null) { addTile(t); status = "Tracking"; lastMatchT = 0L }
                else { failUntil = System.currentTimeMillis() + 25_000; status = (if (covered(lat, lon, 0.0, false, true)) "Offline – using saved map" else "Offline – no saved map here") + (if (lastErr.isNotEmpty()) " ($lastErr)" else "") }
            } catch (_: Exception) {
                failUntil = System.currentTimeMillis() + 45_000
            } finally { busy = false }
        }
    }

    private class Cand(val w: Way, val d: Double, val near: Int)
    internal class Lim(val limit: Int?, val conf: Int, val basis: String, val src: String)

    /** Best matching road at a position, preferring the direction of travel and the road we were on. */
    private fun scan(snap: List<Tile>, la: Double, lo: Double, hd: Float?, tol: Double, prefer: Long): Cand? {
        val dLat = tol / 110540.0; val dLon = tol / (111320.0 * cos(Math.toRadians(la)))
        var best: Way? = null; var bestCost = 1e9; var bestDist = 0.0
        var near = 0
        for (t in snap) {
            if (Loc.dist(la, lo, t.la, t.lo) * 1000 > t.r + 500) continue
            for (w in t.ways) {
                if (la > w.minLa - 0.0025 && la < w.maxLa + 0.0025 && lo > w.minLo - 0.0025 && lo < w.maxLo + 0.0025) near++
                if (la < w.minLa - dLat || la > w.maxLa + dLat || lo < w.minLo - dLon || lo > w.maxLo + dLon) continue
                var dMin = 1e9; var bear = 0.0
                var k = 0
                while (k < w.pts.size - 2) {
                    val d = segDist(la, lo, w.pts[k], w.pts[k + 1], w.pts[k + 2], w.pts[k + 3])
                    if (d < dMin) { dMin = d; bear = bearingTo(w.pts[k], w.pts[k + 1], w.pts[k + 2], w.pts[k + 3]) }
                    k += 2
                }
                if (dMin > tol) continue
                var cost = dMin
                if (hd != null) {
                    val diff = abs(((bear - hd + 540) % 360) - 180)
                    cost += (if (w.oneway) diff else min(diff, 180 - diff)) * 0.4
                }
                if (speedKmh > 45) cost += when (w.hw) { "residential" -> 18.0; "unclassified" -> 12.0; "tertiary" -> 6.0; "motorway_link", "trunk_link", "primary_link", "secondary_link", "tertiary_link" -> 6.0; else -> 0.0 }
                if (w.id == prefer) cost -= 22
                if (cost < bestCost) { bestCost = cost; best = w; bestDist = dMin }
            }
        }
        return best?.let { Cand(it, bestDist, near) }
    }

    private fun matchRoad(l: Location) {
        val snap = synchronized(tiles) { tiles.toList() }
        val now = System.currentTimeMillis()
        val tol = max(35.0, (if (l.hasAccuracy()) l.accuracy else 10f) * 1.5 + 15)
        val hd = if (speedKmh > 6) heading else null
        val cand = scan(snap, lat, lon, hd, tol, curWay)
        if (cand == null) {
            if (Prefs.limitSource == "signs") {   // no road on the map here: the last sign still tells the limit
                val c = signCarry(null)
                if (c > 0) { info = Info("", "", "", c, false, now, "cam", 0L, 85, "Last speed-limit sign read by the camera", 0, false, false, false); lastMatchT = now; return }
                info = null; next = null; curve = null; return   // no sign in force (end sign, too far, too long ago): no limit
            }
            val ci = info
            if (ci != null && speedKmh > 8 && now - lastMatchT < 45_000) {
                // off the mapped road (diversion, new road, GPS gap): keep the last limit for a while, flagged as a carry-over
                if (!ci.basis.startsWith("Last road")) info = Info(ci.road, ci.ref, ci.highway, ci.limit, true, ci.fetched, "est", ci.wayId, 30, "Last road limit – current road not on the map", ci.lanes, ci.oneway, ci.lit, ci.urban)
                next = null; curve = null
                return
            }
            if (snap.isNotEmpty() && now - lastMatchT > 10_000) { info = null; curWay = 0L; next = null; curve = null; status = if (snap.any { Loc.dist(lat, lon, it.la, it.lo) * 1000 <= it.r }) "No road data here" else status }
            return
        }
        // do not hop to another road (service road, ramp) for a single fix: need two in a row unless we have clearly left the current one
        if (curWay != 0L && cand.w.id != curWay && info?.basis?.startsWith("Last road") != true) {
            val cw = snap.firstNotNullOfOrNull { t -> t.ways.firstOrNull { it.id == curWay } }
            if (cw != null && wayDist(cw, lat, lon) <= tol * 0.8 && !(cw.oneway && hd != null && wayWrongWay(cw, hd))) {
                if (pendWay == cand.w.id) pendN++ else { pendWay = cand.w.id; pendN = 1 }
                if (pendN < 3) return
            }
        }
        pendWay = 0L; pendN = 0
        val best = cand.w
        val changed = best.id != curWay
        curWay = best.id; lastMatchT = now
        curDir = travelDir(best, lat, lon, hd)
        val lim = limitOf(best, cand.near, snap, curDir)
        info = Info(best.name, best.ref, best.hw, lim.limit, lim.src == "est" || lim.src == "adv", now, lim.src, best.id, lim.conf, lim.basis, best.lanes, best.oneway, best.lit, cand.near >= 14)
        lastAcc = if (l.hasAccuracy()) l.accuracy else 10f
        updateWrongWay(best, cand.d, hd, changed, snap)
        if (!busy) status = if (covered(lat, lon, 0.0, true)) "Tracking" else "Tracking (saved map)"
        if (changed || now - aheadT > 1200) { aheadT = now; lookAhead(snap, best, hd) }
    }

    /** Next speed-limit change and sharp curves on the road ahead. */
    private fun lookAhead(snap: List<Tile>, w: Way, hd: Float?) {
        if (hd == null || speedKmh < 15) { next = null; curve = null; return }
        val dist = (speedKmh / 3.6 * 8.0).coerceIn(90.0, 280.0)
        val aLa = lat + dist * cos(Math.toRadians(hd.toDouble())) / 110540.0
        val aLo = lon + dist * sin(Math.toRadians(hd.toDouble())) / (111320.0 * cos(Math.toRadians(lat)))
        val c = scan(snap, aLa, aLo, hd, 22.0, 0L)
        var nx: Next? = null
        if (c != null && c.w.id != w.id) {
            val l = limitOf(c.w, c.near, snap, travelDir(c.w, aLa, aLo, hd))
            if (l.limit != null && l.limit != info?.limit) nx = Next(l.limit, dist.toInt(), l.src == "est" || l.src == "adv", c.w.name.ifBlank { c.w.ref })
        }
        next = nx
        // a one-way road ahead that we would enter against the traffic: only where our own road ends at it and nothing legal continues
        val wasAhead = wrongAhead
        wrongAhead = false
        if (Prefs.roadWrongWay && c != null && c.w.id != w.id && c.w.oneway && c.w.hw !in skipOneWay && !c.w.roundabout && speedKmh > 15 && lastAcc <= 20f &&
            againstAngle(c.w, aLa, aLo, hd.toDouble()) > 150 && joinedTo(w, c.w)) {
            val endLa = if (Loc.dist(aLa, aLo, w.pts[0], w.pts[1]) < Loc.dist(aLa, aLo, w.pts[w.pts.size - 2], w.pts[w.pts.size - 1])) w.pts[0] else w.pts[w.pts.size - 2]
            val endLo = if (endLa == w.pts[0]) w.pts[1] else w.pts[w.pts.size - 1]
            val endsThere = Loc.dist(aLa, aLo, endLa, endLo) * 1000 < 60 && Loc.dist(lat, lon, endLa, endLo) * 1000 > 20
            if (endsThere && !legalNear(snap, aLa, aLo, hd.toDouble(), c.w.id, 45.0)) {
                aheadN++
                if (aheadN >= 2) {
                    wrongAhead = true
                    Alerts.warn("oneway-ahead-${c.w.id}", "Do not enter. One-way road ahead against you", 20_000)
                    if (!wasAhead) addLog("⚠ One-way road ahead against your direction" + (c.w.name.ifBlank { c.w.ref }.takeIf { it.isNotEmpty() }?.let { " · $it" } ?: ""))
                }
            } else aheadN = 0
        } else aheadN = 0
        curve = detectCurve(w, hd)
    }

    private var pendWay = 0L
    private var pendN = 0

    /** True while the car is driving against a one-way road (needs 3 fixes in a row, above 10 km/h, with a good heading). */
    @Volatile var wrongWay = false
    @Volatile var wrongAhead = false
    private var wrongN = 0
    private var wrongSince = 0L
    private val skipOneWay = setOf("service", "track", "living_street", "pedestrian", "path")

    /** Angle between the car's heading and the direction the one-way road is drawn in, at the nearest point (0 = with the traffic, 180 = head-on). */
    private fun againstAngle(w: Way, la: Double, lo: Double, hd: Double): Double {
        var bd = 1e9; var bb = 0.0; var k = 0
        while (k < w.pts.size - 2) {
            val d = segDist(la, lo, w.pts[k], w.pts[k + 1], w.pts[k + 2], w.pts[k + 3])
            if (d < bd) { bd = d; bb = bearingTo(w.pts[k], w.pts[k + 1], w.pts[k + 2], w.pts[k + 3]) }
            k += 2
        }
        return angDiff(bb, hd)
    }

    private var lastAcc = 10f
    private var aheadN = 0
    private var wrongLa = 0.0; private var wrongLo = 0.0

    /** Another road beside us on which the present heading is allowed (parallel carriageway, two-way road): then "wrong way" is only a GPS mix-up. */
    private fun legalNear(snap: List<Tile>, la: Double, lo: Double, hd: Double, exclude: Long, radius: Double): Boolean {
        for (t in snap) for (w in t.ways) {
            if (w.id == exclude) continue
            if (la < w.minLa - 0.0006 || la > w.maxLa + 0.0006 || lo < w.minLo - 0.0009 || lo > w.maxLo + 0.0009) continue
            var dMin = 1e9; var bear = 0.0; var k = 0
            while (k < w.pts.size - 2) {
                val d = segDist(la, lo, w.pts[k], w.pts[k + 1], w.pts[k + 2], w.pts[k + 3])
                if (d < dMin) { dMin = d; bear = bearingTo(w.pts[k], w.pts[k + 1], w.pts[k + 2], w.pts[k + 3]) }
                k += 2
            }
            if (dMin > radius) continue
            val diff = angDiff(bear, hd)
            if (if (w.oneway) diff < 55 else min(diff, 180 - diff) < 35) return true
        }
        return false
    }

    /** Wrong way: only when the fix is accurate, the road is clearly the one we are on, no legal road runs beside us, and it holds for 5 fixes and 40 m. */
    private fun updateWrongWay(best: Way, dist: Double, hd: Float?, changed: Boolean, snap: List<Tile>) {
        var bad = Prefs.roadWrongWay && best.oneway && hd != null && speedKmh > 12 && best.hw !in skipOneWay && !best.roundabout &&
            dist < 12 && lastAcc <= 20f && againstAngle(best, lat, lon, hd.toDouble()) > 150
        if (bad && legalNear(snap, lat, lon, hd!!.toDouble(), best.id, 35.0)) bad = false
        if (bad) { if (wrongN == 0) { wrongLa = lat; wrongLo = lon }; wrongN++ } else wrongN = 0
        val was = wrongWay
        wrongWay = wrongN >= 5 && Loc.dist(wrongLa, wrongLo, lat, lon) * 1000 >= 40
        if (wrongWay && !was) { wrongSince = System.currentTimeMillis(); addLog("⚠ Wrong way on a one-way road" + (best.name.ifBlank { best.ref }.takeIf { it.isNotEmpty() }?.let { " · $it" } ?: "")) }
        if (!wrongWay) wrongSince = 0L
        // entering a one-way road the right way round: a short notice
        if (changed && Prefs.roadWrongWay && best.oneway && !wrongWay && !best.roundabout && best.hw !in skipOneWay && !best.hw.endsWith("_link") && speedKmh > 15 && hd != null && againstAngle(best, lat, lon, hd.toDouble()) < 40)
            Alerts.announce("oneway-${best.id}", "One-way road", 600_000)
    }

    private fun joinedTo(a: Way, b: Way): Boolean {
        if (a.pts.size < 4 || b.pts.size < 4) return false
        val ae = listOf(a.pts[0] to a.pts[1], a.pts[a.pts.size - 2] to a.pts[a.pts.size - 1]); val be = listOf(b.pts[0] to b.pts[1], b.pts[b.pts.size - 2] to b.pts[b.pts.size - 1])
        return ae.any { x -> be.any { y -> Loc.dist(x.first, x.second, y.first, y.second) * 1000 < 40 } }
    }

    /** True when we are travelling against a one-way road. */
    private fun wayWrongWay(w: Way, hd: Float): Boolean {
        var bd = 1e9; var bb = 0.0; var k = 0
        while (k < w.pts.size - 2) {
            val d = segDist(lat, lon, w.pts[k], w.pts[k + 1], w.pts[k + 2], w.pts[k + 3])
            if (d < bd) { bd = d; bb = bearingTo(w.pts[k], w.pts[k + 1], w.pts[k + 2], w.pts[k + 3]) }
            k += 2
        }
        return angDiff(bb, hd.toDouble()) > 110
    }

    private fun wayDist(w: Way, la: Double, lo: Double): Double {
        var d = 1e9; var k = 0
        while (k < w.pts.size - 2) { d = min(d, segDist(la, lo, w.pts[k], w.pts[k + 1], w.pts[k + 2], w.pts[k + 3])); k += 2 }
        return d
    }

    private fun angDiff(a: Double, b: Double) = abs(((a - b + 540) % 360) - 180)

    private fun detectCurve(w: Way, hd: Float): Pair<Hazard, Int>? {
        if (w.roundabout) return null
        val n = w.pts.size / 2
        if (n < 3) return null
        var bk = -1; var bd = 1e9; var bb = 0.0
        for (k in 0 until n - 1) {
            val d = segDist(lat, lon, w.pts[2 * k], w.pts[2 * k + 1], w.pts[2 * k + 2], w.pts[2 * k + 3])
            if (d < bd) { bd = d; bk = k; bb = bearingTo(w.pts[2 * k], w.pts[2 * k + 1], w.pts[2 * k + 2], w.pts[2 * k + 3]) }
        }
        if (bk < 0 || bd > 40) return null
        val fwd = angDiff(bb, hd.toDouble()) < 90
        if (!fwd && w.oneway) return null
        val idx = if (fwd) ((bk + 1) until n).toList() else (bk downTo 0).toList()
        var pLa = lat; var pLo = lon; var cum = 0.0
        val cums = ArrayList<Double>(); val brs = ArrayList<Double>(); val vLa = ArrayList<Double>(); val vLo = ArrayList<Double>()
        for (i in idx) {
            val la2 = w.pts[2 * i]; val lo2 = w.pts[2 * i + 1]
            val seg = Loc.dist(pLa, pLo, la2, lo2) * 1000
            if (seg < 4.0) continue
            cums += cum; brs += bearingTo(pLa, pLo, la2, lo2); vLa += pLa; vLo += pLo
            cum += seg; pLa = la2; pLo = lo2
            if (cum > 240) break
        }
        // turning at each vertex; sum the signed turns inside a 60 m window so both a hairpin and a gradual bend count
        val vPos = ArrayList<Double>(); val vTurn = ArrayList<Double>()
        for (i in 0 until brs.size - 1) { vPos += cums[i + 1]; vTurn += ((brs[i + 1] - brs[i] + 540) % 360) - 180 }
        var maxChg = 0.0; var bi = -1
        for (i in vPos.indices) {
            var sum = 0.0
            for (j in i until vPos.size) {
                if (vPos[j] - vPos[i] > 60) break
                sum += vTurn[j]
                if (abs(sum) > maxChg) { maxChg = abs(sum); bi = i }
            }
        }
        if (maxChg < 55 || bi < 0) return null
        if (vPos[bi] < 25) return null
        val d = vPos[bi] - 10
        val adv = if (maxChg < 70) 40 else if (maxChg < 100) 30 else 20
        return Hazard("curve", vLa[bi + 1], vLo[bi + 1], "Sharp curve", false, adv) to d.toInt()
    }

    private fun limitOf(w: Way, near: Int, snap: List<Tile>, dir: Int = 0): Lim {
        val fix = fixes().optInt(w.id.toString(), -1).takeIf { it > 0 }
        if (fix != null) return Lim(fix, 100, "Set by you", "you")
        cams()["${w.id}:$dir"]?.let { return Lim(it, 90, "Read from a road sign by the camera", "cam") }
        val mode = Prefs.limitSource
        if (mode == "signs") {
            val c = signCarry(w)
            if (c > 0) return Lim(c, 85, "Last speed-limit sign read by the camera (${(System.currentTimeMillis() - sgAt) / 60_000} min ago)", "cam")
            return Lim(null, 0, "No speed-limit sign read yet. Limits are taken only from road signs seen by the camera, not from map data", "none")
        }
        val cls = vclass()
        val m = markedFor(w, cls, dir)
        if (m > 0) {
            val both = w.limit > 0 && w.limB > 0 && w.limit != w.limB
            val way = if (both) when (dir) { 1 -> " for your direction of travel"; -1 -> " (lower of the two directions, heading unknown)"; else -> " for your direction of travel" } else ""
            val why = when {
                cls == "Truck" && w.hgv > 0 -> "Marked on the map for trucks (OpenStreetMap)"
                cls == "Truck" && w.limit > m -> "Marked ${w.limit} km/h for cars; capped for trucks"
                cls == "Bus" && w.bus > 0 -> "Marked on the map for buses (OpenStreetMap)"
                cls == "Bus" && w.hgv > 0 -> "Marked on the map for heavy vehicles (OpenStreetMap)"
                else -> "Marked on the map (OpenStreetMap)$way"
            }
            return Lim(m, if (cls != "Car" && w.limit > 0 && m == w.limit && w.hgv <= 0 && w.bus <= 0) 90 else 95, why, "osm")
        }
        if (mode == "map") {   // the real limit only: no limit marked for this road means no limit shown, never a guess
            val c = signCarry(w)
            if (c > 0) return Lim(c, 80, "No limit on the map; last speed-limit sign read by the camera", "cam")
            return Lim(null, 0, "No limit is marked on the map for this road – waiting for a speed-limit sign", "none")
        }
        val key = w.id * 4 + (if (cls == "Truck") 1 else if (cls == "Bus") 2 else 0)
        return synchronized(estCache) { estCache.getOrPut(key) { estimateFor(w, near, snap, cls) } }
    }


    /** Country rules for estimated limits: your choice in the Road page, else by position (India, Germany, or general). */
    private fun region(la: Double, lo: Double): String {
        val r = Prefs.roadRules
        if (r != "auto") return r
        if (la in 6.0..36.0 && lo in 68.0..98.0) return "IN"
        return if (inGermany(la, lo)) "DE" else "XX"
    }

    // rough outline of Germany (lon, lat); Austria, Switzerland and France have almost the same defaults, so the edge hardly matters
    private val DE_POLY = doubleArrayOf(8.3, 55.1, 10.0, 55.0, 11.3, 54.6, 13.0, 54.5, 14.3, 54.0, 14.2, 53.9, 14.55, 53.2, 14.65, 52.6, 14.75, 52.05, 15.0, 51.5, 15.04, 50.95,
        14.3, 50.85, 13.0, 50.5, 12.2, 50.3, 12.4, 49.95, 13.4, 48.95, 13.85, 48.6, 13.4, 48.35, 13.0, 47.95, 13.1, 47.65, 12.4, 47.65, 11.0, 47.4, 10.5, 47.55, 9.55, 47.55, 7.6, 47.6,
        7.6, 48.1, 8.2, 49.0, 7.0, 49.1, 6.4, 49.4, 6.5, 49.8, 6.0, 50.2, 5.95, 50.75, 6.2, 51.2, 6.0, 51.8, 6.8, 51.95, 7.05, 52.4, 7.2, 53.0, 7.0, 53.5, 8.0, 53.9)
    internal fun inGermany(la: Double, lo: Double): Boolean {
        var inside = false; var j = DE_POLY.size / 2 - 1
        for (i in 0 until DE_POLY.size / 2) {
            val xi = DE_POLY[i * 2]; val yi = DE_POLY[i * 2 + 1]; val xj = DE_POLY[j * 2]; val yj = DE_POLY[j * 2 + 1]
            if ((yi > la) != (yj > la) && lo < (xj - xi) * (la - yi) / (yj - yi) + xi) inside = !inside
            j = i
        }
        return inside
    }

    /** Estimated limit by the German road-traffic rules (StVO): 50 in built-up areas, 100 outside, Autobahn 130 advised, living street walking speed. */
    internal fun estimateDE(w: Way, cls: String, urban0: Boolean, vc: String): Lim {
        val urban = if (w.urbanTag) true else if (w.ruralTag || w.hw.startsWith("motorway")) false else urban0
        val link = w.hw.endsWith("_link")
        val truck = vc == "Truck"; val bus = vc == "Bus"
        fun lim(v: Int, conf: Int, why: String, src: String = "est") = Lim(v, conf, "Germany (StVO): $why${if (vc != "Car") ", for a ${vc.lowercase()}" else ""}", src)
        if (cls == "living_street") return lim(7, 75, "living street / traffic-calmed area, walking speed (Z 325)")
        val dual = w.oneway && w.lanes >= 2 && (cls == "trunk" || cls == "primary") && !urban
        if ((cls == "motorway" || w.noLimit || (dual && w.motorroad)) && !link) {
            return when {
                truck -> lim(80, 80, "heavy goods vehicles on the Autobahn: 80")
                bus -> lim(100, 75, "buses on the Autobahn: 100")
                else -> lim(130, 60, "Autobahn has no general limit, advised speed 130 (Richtgeschwindigkeit)", "adv")
            }
        }
        if (cls == "motorway" && link) return lim(80, 50, "Autobahn slip road, usually 80")
        var v: Int
        val why: String
        if (urban) {
            v = when (cls) { "residential" -> 30; "service" -> 30; else -> 50 }
            why = if (cls == "residential") "residential street in a built-up area (Tempo-30 zone is common; legal default 50)" else "built-up area (Z 310): 50"
        } else {
            v = when {
                truck -> if (dual) 80 else 60
                bus -> 80
                cls == "residential" -> 50
                cls == "service" -> 30
                else -> 100
            }
            why = if (truck) "heavy goods vehicles outside built-up areas: $v" else if (dual) "divided road outside built-up areas, 100 unless signed" else "outside built-up areas: $v"
        }
        if (link && cls != "motorway") v = min(v, if (urban) 50 else 70)
        if (w.unpaved) v = min(v, 30)
        return lim(v, if (urban) 55 else 50, why + if (link) " (slip road)" else "")
    }

    /** Estimated limit: same road nearby, else a regional default for the road type in built-up or open areas. */
    internal fun estimateFor(w: Way, near: Int, snap: List<Tile>, vc: String = "Car"): Lim {
        val cls = w.hw.removeSuffix("_link")
        val rg = region(lat, lon)
        // 1. a nearby section of the same road, or a connected road of the same class, that has a marked limit
        var bestLim = -1; var bestD = 1200.0; var how = ""
        for (t in snap) for (o in t.ways) {
            if (o.id == w.id || markedFor(o, vc) <= 0 || o.hw.removeSuffix("_link") != cls) continue
            val same = (w.ref.isNotEmpty() && o.ref == w.ref) || (w.name.isNotEmpty() && o.name == w.name)
            val joined = o.pts.size >= 4 && w.pts.size >= 4 && (
                Loc.dist(o.pts[0], o.pts[1], w.pts[0], w.pts[1]) < 0.004 || Loc.dist(o.pts[0], o.pts[1], w.pts[w.pts.size - 2], w.pts[w.pts.size - 1]) < 0.004 ||
                Loc.dist(o.pts[o.pts.size - 2], o.pts[o.pts.size - 1], w.pts[0], w.pts[1]) < 0.004 || Loc.dist(o.pts[o.pts.size - 2], o.pts[o.pts.size - 1], w.pts[w.pts.size - 2], w.pts[w.pts.size - 1]) < 0.004)
            if (!same && !joined) continue
            var dm = 1e9; var k = 0
            while (k < o.pts.size) { dm = min(dm, Loc.dist(lat, lon, o.pts[k], o.pts[k + 1]) * 1000); k += 2 }
            if (dm < bestD) { bestD = dm; bestLim = markedFor(o, vc); how = if (same) "road" else "connected road" }
        }
        if (bestLim > 0) return Lim(bestLim, 70, "Same $how is marked $bestLim km/h about ${bestD.toInt()} m away", "est")

        // 2. regional default
        val urban = near >= 14 || w.hw == "residential" || (w.lit && w.sidewalk)
        if (rg == "DE") return estimateDE(w, cls, urban, vc)
        val inIn = rg == "IN"
        var v: Int? = if (inIn) when (cls) {
            "motorway" -> 100; "trunk" -> if (urban) 60 else 80; "primary" -> if (urban) 50 else 70; "secondary" -> if (urban) 40 else 60
            "tertiary" -> if (urban) 40 else 50; "unclassified" -> if (urban) 30 else 40; "residential" -> 30; "living_street" -> 20; "service" -> 20; else -> null
        } else when (cls) {
            "motorway" -> 100; "trunk" -> if (urban) 60 else 80; "primary" -> if (urban) 50 else 60; "secondary" -> if (urban) 40 else 50
            "tertiary" -> if (urban) 30 else 40; "unclassified" -> if (urban) 30 else 40; "residential" -> 30; "living_street" -> 20; "service" -> 20; else -> null
        }
        if (v == null) return Lim(null, 0, "No limit data for this road type", "est")
        val notes = ArrayList<String>()
        if (w.hw.endsWith("_link")) { v = min(v, if (cls == "motorway") 60 else 40); notes += "slip road" }
        if (w.oneway && w.lanes >= 2 && (cls == "trunk" || cls == "primary") && !urban) { v = min(v + 10, 100); notes += "divided carriageway" }
        if (w.unpaved) { v = min(v, 30); notes += "unpaved" }
        if (w.roundabout) { v = 25; notes += "roundabout" }
        if (vc == "Truck" && v > TRUCK_CAP) { v = TRUCK_CAP; notes += "truck" }
        if (vc == "Truck" && inIn && !urban && (cls == "trunk" || cls == "primary") && v > 65) { v = 65; notes += "truck" }
        if (vc == "Bus" && inIn && !urban && cls != "motorway" && v > 70) { v = 70; notes += "bus" }
        val area = if (urban) "built-up area" else "open road"
        return Lim(v, if (urban || inIn) 45 else 40, "${if (inIn) "India" else "General"} default for ${w.hw.replace('_', ' ')} roads, $area${if (vc != "Car") ", for a ${vc.lowercase()}" else ""}" + if (notes.isNotEmpty()) " (${notes.joinToString(", ")})" else "", "est")
    }

    private fun refreshHazards() {
        val now = System.currentTimeMillis()
        if (now - hazT < 3000) return
        hazT = now
        val out = ArrayList<Hazard>(); val seen = HashSet<String>()
        val snap = synchronized(tiles) { tiles.toList() }
        for (z in snap.flatMap { it.hz } + userHazards() + SignMap.hazards(lat, lon)) {
            if (abs(z.lat - lat) > 0.008 || abs(z.lon - lon) > 0.01) continue
            if (Loc.dist(lat, lon, z.lat, z.lon) * 1000 > 700) continue
            if (seen.add("${z.kind}${"%.4f".format(Locale.US, z.lat)}${"%.4f".format(Locale.US, z.lon)}")) out += z
        }
        hazards = out
    }

    private fun parseLimit(s: String): Int? {
        if (s.isBlank()) return null
        val n = Regex("\\d+").find(s)?.value?.toIntOrNull() ?: return null
        return if (s.contains("mph", true)) (n * 1.609).roundToInt() else n
    }

    private fun segDist(pLa: Double, pLo: Double, aLa: Double, aLo: Double, bLa: Double, bLo: Double): Double {
        val k = cos(Math.toRadians(pLa)) * 111320.0; val m = 110540.0
        val ax = (aLo - pLo) * k; val ay = (aLa - pLa) * m; val bx = (bLo - pLo) * k; val by = (bLa - pLa) * m
        val dx = bx - ax; val dy = by - ay
        val t = if (dx == 0.0 && dy == 0.0) 0.0 else ((-ax * dx - ay * dy) / (dx * dx + dy * dy)).coerceIn(0.0, 1.0)
        return hypot(ax + t * dx, ay + t * dy)
    }

    private fun bearingTo(la1: Double, lo1: Double, la2: Double, lo2: Double): Double {
        val y = sin(Math.toRadians(lo2 - lo1)) * cos(Math.toRadians(la2))
        val x = cos(Math.toRadians(la1)) * sin(Math.toRadians(la2)) - sin(Math.toRadians(la1)) * cos(Math.toRadians(la2)) * cos(Math.toRadians(lo2 - lo1))
        return (Math.toDegrees(atan2(y, x)) + 360) % 360
    }

    /** Hazards ahead of the car (within ±65° of the heading); the reach grows with speed (about 8 s). */
    fun ahead(): List<Pair<Hazard, Int>> {
        val h = heading ?: return emptyList()
        val reach = (speedKmh / 3.6 * 8.0).coerceIn(0.0, 420.0)
        val out = hazards.mapNotNull { z ->
            val d = Loc.dist(lat, lon, z.lat, z.lon) * 1000
            val br = bearingTo(lat, lon, z.lat, z.lon)
            val diff = abs(((br - h + 540) % 360) - 180)
            val base = if (z.kind == "camera") 350.0 else if (z.kind == "toll" || z.kind == "rail") 300.0 else 260.0
            if (diff <= 65 && d <= max(base, reach)) z to d.toInt() else null
        }.toMutableList()
        curve?.let { out += it }
        return out.sortedBy { it.second }
    }

    private fun evaluate() {
        val i = info ?: return
        val spd = speedKmh
        val lim = i.limit
        val app = try { ObdManager.app } catch (_: Exception) { return }
        // limit change announcement
        if (lim != null && lim == lastLimitSeen) limitStable++ else { lastLimitSeen = lim; limitStable = 1 }
        if (lim != null && limitStable >= 2 && lim != lastAnnounced && spd > 6) {
            lastAnnounced = lim
            val txt = (if (i.source == "adv") "Advised speed $lim" else "Speed limit $lim") + (if (i.source == "adv") ", no general limit" else if (i.estimated) ", estimated" else if (i.source == "you") ", as you set" else "")
            Alerts.announce("road-limit", txt, 15_000); addLog(txt + if (i.road.isNotEmpty()) " · ${i.road}" else "")
        }
        // over-speed
        if (lim != null && i.source != "adv" && (!i.estimated || Prefs.roadEstWarn) && spd > lim + Prefs.speedMargin && spd > 10) {
            val txt = "Over speed limit. Limit is $lim."
            Alerts.announce("road-over", txt, 25_000); addLog("⚠ ${"%.0f".format(spd)} km/h in a $lim zone")
        }
        // driving against a one-way road: a safety warning, spoken even when road announcements are off
        if (wrongWay) Alerts.warn("wrong-way", "Wrong way. This is a one-way road. Stop and turn back", 10_000)
        // hazards
        if (Prefs.roadHazards && spd > 8) for ((z, d) in ahead()) {
            val key = "hz-${z.kind}-${"%.4f".format(Locale.US, z.lat)}-${"%.4f".format(Locale.US, z.lon)}"
            val slow = z.kind == "school" || z.kind == "hospital"
            if (z.kind == "signal" && (spd < 25 || d > 220)) continue
            if (slow && spd < 30) continue
            if ((z.kind == "cross" || z.kind == "round") && spd < 20) continue
            val txt = when (z.kind) {
                "work" -> "Road work ahead, slow down"; "cross" -> "Pedestrian crossing ahead"; "rumble" -> "Rumble strips ahead, slow down"
                "hill" -> "Steep hill ahead"; "round" -> "Roundabout ahead, give way"; "tunnel" -> "Tunnel ahead, headlights on"
                "junction" -> "Dangerous junction ahead"; "slip" -> "Slippery road ahead"; "rocks" -> "Falling rocks area ahead"
                "narrow" -> "Road narrows ahead"; "animal" -> "Animals on the road ahead"; "flood" -> "Waterlogging ahead"
                "signal" -> "Traffic signal ahead, be ready to stop"; "camera" -> "Speed camera ahead"; "bump", "pothole" -> "${z.label} ahead, slow down"
                "curve" -> "Sharp curve ahead" + (if (z.adv > 0) ", ease to ${z.adv}" else ", slow down"); "rail" -> "Level crossing ahead, be ready to stop"; "toll" -> "Toll plaza ahead"
                "school" -> "School zone ahead, drive carefully"; "hospital" -> "Hospital zone ahead, keep quiet and slow"
                "sign" -> z.label
                else -> "${z.label} ahead"
            }
            if (z.kind == "sign") Alerts.announce("signtxt-${z.label}", txt, 60_000) else Alerts.announce(key, txt, 300_000)
            if (announced.add(key)) { alertsN++; addLog("$txt · ${d} m") }
            // second, closer warning for a speed breaker when still going fast
            if ((z.kind == "bump" || z.kind == "pothole") && d < 100 && spd > 30) Alerts.announce("$key-near", "Slow down now, ${z.label.lowercase()}", 120_000)
        }
        // limit change ahead
        next?.let { n ->
            if (!n.estimated && spd > 8) {
                val key = "next-${n.limit}-$curWay"
                Alerts.announce(key, "Speed limit ahead ${n.limit}", 120_000)
                if (announced.add(key)) addLog("Limit ahead: ${n.limit} in ${n.dist} m")
            }
        }
        // notification text with the live limit
        if (lim != lastNotifLimit && ObdService.running) {
            lastNotifLimit = lim
            ObdService.update(app, AppInfo.NAME, if (lim != null) "Road assistant · limit $lim km/h" + (if (i.road.isNotEmpty()) " · ${i.road}" else "") else "Road assistant active")
        }
    }
}
