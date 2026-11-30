package com.dilip.carobd

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * Extra driver-assist vision in plain Kotlin: traffic-light colour (red / amber / green, with "get set – go" prompts),
 * possible pedestrians (movement based) and "vehicle ahead is moving" at a stop. WARNINGS ONLY – estimates from one phone camera.
 */
object Perception {
    class Box(val x: Int, val y: Int, val w: Int, val h: Int)
    /** 0 none, 1 red, 2 amber, 3 green */
    @Volatile var light = 0
    @Volatile var lightBox: Box? = null
    @Volatile var peds: List<Box> = emptyList()
    @Volatile var pedNear = false
    @Volatile var started = false

    private val votes = ArrayList<Int>()
    private var stableLight = 0
    private var prev: IntArray? = null
    private var pw = 0; private var ph = 0
    private var pedHits = 0
    private var stopDist = -1.0
    private var stopSince = 0L
    private val stopD = ArrayList<Double>()
    private var awayRun = 0
    private var lostAt = 0L
    // background picture (built while the scene is still), used to cut out the shape of a moving object
    private var bg: FloatArray? = null
    private var bgW = 0; private var bgH = 0
    private var pedTrack: Box? = null

    fun reset() { light = 0; lightBox = null; peds = emptyList(); pedNear = false; started = false; votes.clear(); stableLight = 0; prev = null; pedHits = 0; stopDist = -1.0
        stopD.clear(); awayRun = 0; bg = null; pedTrack = null }

    private fun say(key: String, text: String, ms: Long) { if (Prefs.signSpeak) Alerts.announce(key, text, ms) }

    private fun colourOf(c: Int): Int {
        val r = c shr 16 and 0xFF; val g = c shr 8 and 0xFF; val b = c and 0xFF
        val mx = max(r, max(g, b)); val mn = min(r, min(g, b))
        if (mx < 150 || mx - mn < 90) return 0
        return when {
            r >= 200 && g < r * 0.45 && b < r * 0.55 -> 1                      // red
            r >= 210 && g >= r * 0.55 && g <= r * 0.92 && b < g * 0.5 -> 2      // amber
            g >= 150 && r < g * 0.6 && b >= g * 0.35 -> 3                       // green (often a little blue-ish)
            else -> 0
        }
    }

    /** Bright, round, coloured spot with a dark surround in the upper part of the picture. */
    fun detectLight(px: IntArray, w: Int, h: Int): Pair<Int, Box>? {
        val y1 = (h * 0.55f).toInt()
        val lab = ByteArray(w * y1)
        for (y in 0 until y1) for (x in 0 until w) lab[y * w + x] = colourOf(px[y * w + x]).toByte()
        val seen = BooleanArray(w * y1)
        var best: Pair<Int, Box>? = null; var bestScore = 0.0
        val stack = IntArray(w * y1)
        for (s in 0 until w * y1) {
            val k = lab[s].toInt()
            if (k == 0 || seen[s]) continue
            var sp = 0; stack[sp++] = s; seen[s] = true
            var minX = w; var maxX = 0; var minY = h; var maxY = 0; var n = 0
            while (sp > 0) {
                val p = stack[--sp]; val x = p % w; val y = p / w; n++
                if (x < minX) minX = x; if (x > maxX) maxX = x; if (y < minY) minY = y; if (y > maxY) maxY = y
                for (d in intArrayOf(-1, 1, -w, w)) {
                    val q = p + d
                    if (q < 0 || q >= w * y1 || seen[q] || lab[q].toInt() != k) continue
                    if ((d == -1 && x == 0) || (d == 1 && x == w - 1)) continue
                    seen[q] = true; stack[sp++] = q
                }
            }
            val bw = maxX - minX + 1; val bh = maxY - minY + 1
            if (n < 6 || bw < 3 || bh < 3 || bw > w * 0.08 || bh > w * 0.08) continue
            val asp = bw.toDouble() / bh
            if (asp < 0.6 || asp > 1.6 || n < bw * bh * 0.55) continue
            // dark housing around the lamp
            var sum = 0; var cnt = 0
            val mx = max(2, bw); val my = max(2, bh)
            for (y in max(0, minY - my) until min(y1, maxY + my + 1)) for (x in max(0, minX - mx) until min(w, maxX + mx + 1)) {
                if (x in minX..maxX && y in minY..maxY) continue
                val c = px[y * w + x]; sum += ((c shr 16 and 0xFF) + (c shr 8 and 0xFF) + (c and 0xFF)) / 3; cnt++
            }
            if (cnt == 0 || sum / cnt > 95) continue
            // a lit lamp is clearly brighter than the housing
            val cx = (minX + maxX) / 2
            val score = n * (1.0 - abs(cx - w / 2.0) / w) * (if (k == 1) 1.15 else 1.0)
            if (score > bestScore) { bestScore = score; best = k to Box(minX, minY, bw, bh) }
        }
        return best
    }

    private var cur: IntArray = IntArray(0)

    /** Slowly updated background at half resolution (moving objects fade in only very slowly). */
    private fun updateBg(px: IntArray, w: Int, h: Int) {
        val gw = w / 2; val gh = h / 2
        val b = bg
        if (b == null || bgW != gw || bgH != gh) { bg = FloatArray(gw * gh) { i -> lumaAt(px, w, (i % gw) * 2, (i / gw) * 2).toFloat() }; bgW = gw; bgH = gh; bgFrames = 0; return }
        bgFrames++
        val rate = if (RoadAssist.speedKmh > 5) 0.5f else 0.04f      // while driving the background is useless: follow the picture
        for (i in b.indices) { val v = lumaAt(px, w, (i % gw) * 2, (i / gw) * 2); b[i] += (v - b[i]) * rate }
    }
    private var bgFrames = 0
    private fun lumaAt(px: IntArray, w: Int, x: Int, y: Int): Int { val c = px[y * w + x]; return ((c shr 16 and 0xFF) * 3 + (c shr 8 and 0xFF) * 6 + (c and 0xFF)) / 10 }

    /**
     * Is the moving thing shaped like a person? Cut it out against the background and check: upright (taller than wide),
     * a head narrower than the shoulders, and not a solid block (a box, a door or a pole fills its frame; a person does not).
     * Returns the person's box, or null.
     */
    @Suppress("UNUSED_PARAMETER") fun personShape(px: IntArray, w: Int, h: Int, around: Box): Box? {
        val b = bg ?: return null
        if (bgFrames < 3) return null
        val gw = bgW
        val x0 = ((around.x - around.w) / 2).coerceIn(0, gw - 1); val x1 = ((around.x + around.w * 2) / 2).coerceIn(x0 + 1, gw)
        val y0 = ((around.y - around.h / 4) / 2).coerceIn(0, bgH - 1); val y1 = ((around.y + around.h + around.h / 4) / 2).coerceIn(y0 + 1, bgH)
        val widths = ArrayList<Int>(); val lefts = ArrayList<Int>(); val rights = ArrayList<Int>()
        var top = -1; var area = 0
        for (y in y0 until y1) {
            var l = -1; var r = -1; var cnt = 0
            for (x in x0 until x1) if (abs(lumaAt(px, w, x * 2, y * 2) - b[y * gw + x]) > 30) { if (l < 0) l = x; r = x; cnt++ }
            if (cnt >= 1) { if (top < 0) top = y; widths += r - l + 1; lefts += l; rights += r; area += cnt }
            else if (top >= 0 && widths.size > 3) break
        }
        val hh = widths.size
        if (hh < 8) return null
        if (widths.isEmpty()) return null
        val lMin = lefts.minOrNull()!!; val rMax = rights.maxOrNull()!!
        val bw = rMax - lMin + 1
        val aspect = hh.toDouble() / bw
        if (aspect < 1.5 || aspect > 5.5) return null
        val fill = area.toDouble() / (hh * bw)
        if (fill > 0.82 || fill < 0.25) return null
        val head = widths.subList(0, maxOf(1, hh * 15 / 100)).average()
        val torso = widths.subList(hh * 20 / 100, maxOf(hh * 20 / 100 + 1, hh * 55 / 100)).maxOrNull() ?: return null
        if (head > torso * 0.8) return null
        return Box(lMin * 2, top * 2, bw * 2, hh * 2)
    }

    /** People-sized moving shapes in the corridor ahead, found by frame difference. */
    private fun detectPeds(px: IntArray, w: Int, h: Int, hood: Float): List<Box> {
        val gw = w / 4; val gh = h / 4
        if (gw < 16 || gh < 12) return emptyList()
        val g = IntArray(gw * gh)
        for (y in 0 until gh) for (x in 0 until gw) { val c = px[(y * 4) * w + x * 4]; g[y * gw + x] = ((c shr 16 and 0xFF) + (c shr 8 and 0xFF) + (c and 0xFF)) / 3 }
        val pv = prev; val same = pv != null && pw == gw && ph == gh
        prev = g; pw = gw; ph = gh
        cur = px; updateBg(px, w, h)
        if (!same) return emptyList()
        val x0 = (gw * 0.12f).toInt(); val x1 = (gw * 0.88f).toInt(); val y0 = (gh * 0.40f).toInt(); val y1 = (gh * hood).toInt() - 2
        if (y1 <= y0) return emptyList()
        val mot = BooleanArray(gw * gh); var total = 0
        for (y in y0 until y1) for (x in x0 until x1) if (abs(g[y * gw + x] - pv!![y * gw + x]) > 28) { mot[y * gw + x] = true; total++ }
        if (total > (x1 - x0) * (y1 - y0) * 0.22) return emptyList()      // the whole scene moved: it is us, not a person
        val out = ArrayList<Box>()
        var x = x0
        while (x < x1) {
            var colSum = 0; var top = gh; var bot = 0
            for (y in y0 until y1) if (mot[y * gw + x]) { colSum++; if (y < top) top = y; if (y > bot) bot = y }
            if (colSum >= 3) {
                var xe = x; var t = top; var b = bot; var gap = 0
                while (xe + 1 < x1 && gap < 4) {
                    val nx = xe + 1; var cs = 0
                    for (y in y0 until y1) if (mot[y * gw + nx]) { cs++; if (y < t) t = y; if (y > b) b = y }
                    if (cs >= 2) { xe = nx; gap = 0 } else { xe = nx; gap++ }
                }
                val bw = xe - gap - x + 1; val bh = b - t + 1
                if (bw in 2..(gw / 6) && bh >= gh * 0.10 && bh.toDouble() / bw in 1.0..6.0) {
                    val cand = Box(x * 4, t * 4, bw * 4, bh * 4)
                    personShape(cur, w, h, cand)?.let { out += it }
                }
                x = xe + 1
            } else x++
        }
        return out.take(3)
    }

    fun process(px: IntArray, w: Int, h: Int, now: Long = System.currentTimeMillis()) {
        val spd = RoadAssist.speedKmh
        // ---- traffic light ----
        if (Prefs.adasLight) {
            val d = detectLight(px, w, h)
            votes += d?.first ?: 0; while (votes.size > 6) votes.removeAt(0)
            val top = (1..3).maxByOrNull { k -> votes.count { it == k } } ?: 0
            val st = if (top != 0 && votes.count { it == top } >= 3) top else if (votes.count { it == 0 } >= 4) 0 else stableLight
            lightBox = if (st != 0) d?.second ?: lightBox else null
            if (st != stableLight) {
                val old = stableLight; stableLight = st
                when {
                    st == 1 && spd > 12 -> say("tl-red", "Red light ahead. Prepare to stop", 6000)
                    st == 2 && old == 1 -> say("tl-set", "Get ready", 4000)
                    st == 2 -> say("tl-amber", "Amber light", 5000)
                    st == 3 && (old == 1 || old == 2) && spd < 8 -> say("tl-go", "Green light. Go", 4000)
                }
            }
            light = stableLight
        } else { light = 0; lightBox = null; stableLight = 0; votes.clear() }
        // ---- pedestrians: moving, person-shaped, seen in at least 2 of the last frames near the same place ----
        if (Prefs.adasPed) {
            val p = detectPeds(px, w, h, Prefs.adasHood / 100f)
            val near = p.firstOrNull { q -> pedTrack.let { t -> t == null || abs((q.x + q.w / 2) - (t.x + t.w / 2)) < w / 5 } } ?: p.firstOrNull()
            if (near != null) pedTrack = near
            pedHits = if (p.isNotEmpty()) min(6, pedHits + 1) else max(0, pedHits - 1)
            if (pedHits >= 2) { peds = p.ifEmpty { peds }; pedNear = true } else { peds = emptyList(); pedNear = false; if (pedHits == 0) pedTrack = null }
            if (pedNear) {
                if (spd > 3) Alerts.warn("ped-warn", "Pedestrian ahead. Slow down", 6000)
                else Alerts.warn("ped-front", "Pedestrian in front", 12000)
            }
        } else { peds = emptyList(); pedNear = false; prev = null }
        // ---- the vehicle in front drives off while we are stopped ----
        // needs a confirmed vehicle shape, a steady distance while stopped, then the distance growing in 3 frames in a row
        val v = Adas.veh
        if (v == null) { if (lostAt == 0L) lostAt = now; if (now - lostAt > 1500) { stopD.clear(); awayRun = 0; started = false } }
        else lostAt = 0L
        if (spd < 2 && v != null && v.dist < 30) {
            if (stopD.size < 4) { stopD += v.dist; stopSince = now; started = false; awayRun = 0 }
            else {
                val base = stopD.sorted()[stopD.size / 2]
                if (v.dist > base + maxOf(2.5, base * 0.2)) awayRun++ else if (v.dist < base + 1.0) awayRun = 0
                if (awayRun >= 3 && !started && Prefs.adasLight) {
                    started = true
                    if (pedNear) Alerts.warn("veh-go", "Vehicle ahead moved. Pedestrian in front, wait", 8000)
                    else say("veh-go", "Vehicle ahead is moving", 8000)
                }
                if (now - stopSince > 60_000 && !started) { stopD.clear() }
            }
        } else if (spd >= 2) { stopD.clear(); awayRun = 0; started = false }
    }
}
