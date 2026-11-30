package com.dilip.carobd

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.tan

/**
 * Driver-assist vision in plain Kotlin (no ML library): lane lines, the vehicle ahead and its distance.
 * WARNINGS ONLY. It never controls the car. Everything is an estimate from one phone camera.
 */
object Adas {
    class Lane(val xl: Float, val xr: Float, val yBottom: Float, val xlTop: Float, val xrTop: Float, val yTop: Float, val partial: Boolean = false)
    class Veh(val x: Int, val y: Int, val w: Int, val h: Int, val dist: Double, val night: Boolean, val score: Double = 1.0)

    @Volatile var lane: Lane? = null
    @Volatile var veh: Veh? = null
    const val SHAPE_MIN = 0.45
    private val shapeHits = ArrayList<Boolean>()
    @Volatile var offset = 0.0           // lane position, 0 = centred, ± = towards a line (after calibration)
    @Volatile var departing = 0          // -1 left, 1 right, 0 none
    @Volatile var closing = 0.0          // m/s, positive = getting closer
    @Volatile var ttc = 99.0
    @Volatile var headway = 99.0
    @Volatile var level = 0              // 0 ok, 1 keep distance, 2 collision warning
    @Volatile var fw = 0
    @Volatile var fh = 0
    @Volatile var hfovDeg = 60.0
    @Volatile var frames = 0

    private var base = 0.0
    private var baseReady = false
    private var leftHits = 0; private var rightHits = 0
    private val hist = ArrayList<Pair<Long, Double>>()
    private var vMiss = 0
    private var lastVeh: Veh? = null
    private var depCount = 0
    private var lastDep = 0

    /** Teach: treat the present lane position as the centre (drive straight in the middle of the lane, then call). */
    fun recalibrate() { baseReady = false; depCount = 0 }

    /** Teach: you tell the real distance to the car ahead; the assumed car width is adjusted so the estimate matches. Returns the new width in cm, or null. */
    fun teachDistance(realM: Double): Int? {
        val v = veh ?: return null
        if (fw <= 0 || realM < 2.0 || realM > 100.0) return null
        val f = (fw / 2.0) / tan(Math.toRadians(hfovDeg / 2.0))
        val cm = (realM * v.w / f * 100).toInt().coerceIn(140, 300)
        Prefs.adasCarW = cm
        return cm
    }

    fun reset() {
        shapeHits.clear(); ptHist.clear(); lane = null; pL = null; pR = null; laneMiss = 0; oneSide = 0; cand = FloatArray(0); veh = null; offset = 0.0; departing = 0; closing = 0.0; ttc = 99.0; headway = 99.0; level = 0
        Perception.reset(); base = 0.0; baseReady = false; hist.clear(); vMiss = 0; lastVeh = null; depCount = 0; lastDep = 0; frames = 0
    }

    private fun luma(c: Int) = ((c shr 16 and 0xFF) * 299 + (c shr 8 and 0xFF) * 587 + (c and 0xFF) * 114) / 1000
    /** Robust line x = a + b*y through points; drops far points once. Returns (a, b) or null. */
    private fun fit(pts: List<Pair<Float, Float>>, tol: Float): Pair<Float, Float>? {
        if (pts.size < 5) return null
        var p = pts
        var res: Pair<Float, Float>? = null
        for (pass in 0..1) {
            val n = p.size.toFloat()
            val sy = p.sumOf { it.first.toDouble() }.toFloat(); val sx = p.sumOf { it.second.toDouble() }.toFloat()
            val syy = p.sumOf { (it.first * it.first).toDouble() }.toFloat(); val sxy = p.sumOf { (it.first * it.second).toDouble() }.toFloat()
            val den = n * syy - sy * sy
            if (abs(den) < 1e-3f) return null
            val b = (n * sxy - sy * sx) / den; val a = (sx - b * sy) / n
            res = a to b
            if (pass == 0) { p = p.filter { abs(a + b * it.first - it.second) < tol }; if (p.size < 5) return null }
        }
        return res
    }

    private val rnd = java.util.Random(7)

    private class LineCand(val line: Pair<Float, Float>, val score: Float)
    private val ptHist = ArrayList<List<Pair<Float, Float>>>()

    /** Up to 3 separate lines x = a + b*y with slope sign [sgn] whose bottom position lies in [lo, hi] (RANSAC). Lines near the car and near the previous line score higher. */
    private fun lineCands(src: List<Pair<Float, Float>>, sgn: Int, tol: Float, lo: Float, hi: Float, cx: Float, w: Int, yb: Float, prev: Pair<Float, Float>?): List<LineCand> {
        val out = ArrayList<LineCand>()
        var rest = src
        for (round in 0 until 3) {
            if (rest.size < 5) break
            var best: List<Pair<Float, Float>>? = null; var bestS = 0f
            for (k in 0 until 140) {
                val p1 = rest[rnd.nextInt(rest.size)]; val p2 = rest[rnd.nextInt(rest.size)]
                val dy = p2.first - p1.first
                if (abs(dy) < 8f) continue
                val b = (p2.second - p1.second) / dy
                if (b * sgn < 0.02f || abs(b) > 3f) continue
                val a = p1.second - b * p1.first
                val xb = a + b * yb
                if (xb < lo || xb > hi) continue
                val inl = rest.filter { abs(a + b * it.first - it.second) < tol }
                var sc = inl.size * (1.6f - 3f * abs(xb - cx) / w).coerceAtLeast(0.15f)
                if (prev != null && abs(xb - (prev.first + prev.second * yb)) < 0.05f * w) sc *= 1.3f
                if (sc > bestS) { bestS = sc; best = inl }
            }
            val bi = best ?: break
            if (bi.size < 5 || bi.map { it.first }.distinct().size < 4) break
            val ln = fit(bi, tol * 1.5f)
            if (ln != null) {
                val xb = ln.first + ln.second * yb
                if (xb in lo..hi) out += LineCand(ln, bestS)
                rest = rest.filter { abs(ln.first + ln.second * it.first - it.second) > tol * 2 }
            } else rest = rest.filter { it !in bi }
        }
        return out
    }

    // smoothed lane lines (x = a + b*y) kept between frames
    private var pL: Pair<Float, Float>? = null
    private var pR: Pair<Float, Float>? = null
    private var laneMiss = 0
    private var oneSide = 0
    /** Stripe points found in the last picture (x, y pairs) – drawn on screen so you can see what the camera picks up. */
    @Volatile var cand = FloatArray(0)

    /** Luma with yellow paint lifted, so yellow and white lines are found the same way. */
    private fun lumY(c: Int): Int {
        val r = c shr 16 and 0xFF; val g = c shr 8 and 0xFF; val b = c and 0xFF
        val l = (r * 299 + g * 587 + b * 114) / 1000
        return if (r > 130 && g > 100 && b < 110 && r > b * 1.7) l + 70 else l
    }

    /**
     * Lane lines. Each scan line is searched for thin bright stripes (a "ridge" brighter than the road on both sides, width scaled with
     * distance), so faint, worn, yellow or dusk-time markings work without a fixed brightness. Lines are then fitted with RANSAC,
     * preferring points near the previous lines, smoothed over frames, and held for a few frames when a line is hidden.
     */
    fun detectLane(px: IntArray, w: Int, h: Int, hood: Float): Lane? {
        val y0 = (h * (Prefs.adasHorizon - 8).coerceAtLeast(33) / 100f).toInt(); val y1 = (h * (hood - 0.04f)).toInt().coerceAtLeast(y0 + 20)
        val cx = w / 2
        val pts = ArrayList<Pair<Float, Float>>()
        val rows = 20
        val step = max(2, (y1 - y0) / rows)
        val xa = (w * 0.02f).toInt(); val xb = (w * 0.98f).toInt()
        val lum = IntArray(w); val raw = IntArray(w)
        var y = y1
        while (y >= y0) {
            val fr = ((y - y0).toFloat() / max(1, y1 - y0)).coerceIn(0f, 1f)
            val mw = Math.round(w * (0.002f + 0.0065f * fr)).coerceAtLeast(1)
            val d = 2 * mw + 2
            for (x in 0 until w) raw[x] = lumY(px[y * w + x])
            // picture noise: average step between neighbouring pixels on the road; the stripe must stand clearly above it
            var nz = 0; var nn = 0
            for (x in cx - w / 10 until cx + w / 10) { nz += abs(raw[x.coerceIn(0, w - 2)] - raw[(x + 1).coerceIn(1, w - 1)]); nn++ }
            val noise = nz / max(1, nn)
            // light horizontal smoothing (wider for near rows) takes the grain out
            val k = max(1, mw / 2)
            for (x in 0 until w) { var q = 0; var m = 0; for (j in -k..k) { q += raw[(x + j).coerceIn(0, w - 1)]; m++ }; lum[x] = q / m }
            var sum = 0; var n = 0
            for (x in cx - w / 10..cx + w / 10 step 3) { sum += lum[x.coerceIn(0, w - 1)]; n++ }
            val roadL = sum / max(1, n)
            val thr = max(max(20, (roadL * 0.16f).toInt()), (noise * 2.2f).toInt())
            val maxRun = max(4, w / 14)
            var run = 0; var start = 0
            val d2 = d * 2
            for (x in xa until xb) {
                val c = lum[x]
                val r = max(min(c - lum[(x - d).coerceAtLeast(0)], c - lum[(x + d).coerceAtMost(w - 1)]),
                    min(c - lum[(x - d2).coerceAtLeast(0)], c - lum[(x + d2).coerceAtMost(w - 1)]) - 2)   // second, wider scale for close-up or high-resolution pictures
                if (r > thr) { if (run == 0) start = x; run++ }
                else if (run > 0) { if (run in 1..maxRun) pts += y.toFloat() to ((start + x - 1) / 2f); run = 0 }
            }
            y -= step
        }
        cand = FloatArray(pts.size * 2) { i -> if (i % 2 == 0) pts[i / 2].second else pts[i / 2].first }
        // dashed lines show only a few stripes per picture: use the last 4 pictures together (the lines hardly move in 1 s)
        ptHist.add(pts); while (ptHist.size > 4) ptHist.removeAt(0)
        val all = ArrayList<Pair<Float, Float>>(); for (hp in ptHist) all += hp
        val tol = w * 0.03f
        val yb = y1.toFloat(); val yt = y0.toFloat()
        val oL = pL; val oR = pR
        val cxf = w / 2f
        // candidate lines on each side. The lines next to the car win over far ones (road edge, kerb stripes, guard rail)
        val cl = lineCands(all, -1, tol, w * 0.03f, cxf + w * 0.2f, cxf, w, yb, oL)
        val cr = lineCands(all, 1, tol, cxf - w * 0.2f, w * 0.97f, cxf, w, yb, oR)
        var fl: Pair<Float, Float>? = null; var fr: Pair<Float, Float>? = null
        var bestPair = 0f
        for (l in cl) for (r in cr) {
            val xl0 = l.line.first + l.line.second * yb; val xr0 = r.line.first + r.line.second * yb
            val wd = xr0 - xl0
            if (wd < w * 0.2f || wd > w * 0.8f) continue
            val dn = l.line.second - r.line.second
            val yv = if (abs(dn) < 1e-4f) Float.NaN else (r.line.first - l.line.first) / dn   // the lines must meet above the road
            if (yv.isNaN() || yv > yb - 0.1f * (yb - yt) || yv < -0.25f * h) continue
            val widthPrior = if (wd <= w * 0.55f) 1f else (1f - (wd - w * 0.55f) / (w * 0.25f) * 0.6f)   // a lane is usually 25–55% of the picture wide
            val sc = (l.score + r.score) * (1.2f - abs((xl0 + xr0) / 2 - cxf) / w) * widthPrior
            if (sc > bestPair) { bestPair = sc; fl = l.line; fr = r.line }
        }
        if (fl == null && fr == null) {   // no pair: keep the strongest single line
            val l = cl.maxByOrNull { it.score }; val r = cr.maxByOrNull { it.score }
            if (l != null && (r == null || l.score >= r.score)) fl = l.line else if (r != null) fr = r.line
        }
        var partial = false
        if (fl == null || fr == null) {
            val oneLine = (fl == null) != (fr == null)
            if (oL != null && oR != null && (if (oneLine) oneSide < 60 else laneMiss < 6)) {
                // one line seen: the other follows it at the old lane width; none seen: keep the old lane for a few frames
                if (oneLine) oneSide++ else laneMiss++
                partial = true
                if (fl != null) { val dx = (fl.first + fl.second * yb) - (oL.first + oL.second * yb); fr = oR.first + dx to oR.second }
                else if (fr != null) { val dx = (fr.first + fr.second * yb) - (oR.first + oR.second * yb); fl = oL.first + dx to oL.second }
                else { fl = oL; fr = oR }
            } else if (oneLine && oL == null) {
                // first sight of only one line: assume a typical lane width (about 38% of the picture width at the bottom)
                partial = true; oneSide = 0
                val f = fl ?: fr!!
                val xbF = f.first + f.second * yb; val xtF = f.first + f.second * yt
                if (fl != null && xbF in w * 0.03f..w * 0.55f) { val xo = xbF + w * 0.38f; val bb = (xo - xtF) / (yb - yt); fr = (xtF - bb * yt) to bb }
                else if (fr != null && xbF in w * 0.45f..w * 0.97f) { val xo = xbF - w * 0.38f; val bb = (xo - xtF) / (yb - yt); fl = (xtF - bb * yt) to bb }
                else { pL = null; pR = null; return null }
            } else { pL = null; pR = null; laneMiss = 0; oneSide = 0; return null }
        } else { laneMiss = 0; oneSide = 0 }
        val l1: Pair<Float, Float> = fl; val r1: Pair<Float, Float> = fr
        // smooth against the previous lines (a big jump is a lane change: take it as is)
        var a1 = l1; var a2 = r1
        if (oL != null && oR != null) {
            val jl = abs((a1.first + a1.second * yb) - (oL.first + oL.second * yb)); val jr = abs((a2.first + a2.second * yb) - (oR.first + oR.second * yb))
            if (jl < w * 0.12f && jr < w * 0.12f) {
                a1 = (0.55f * a1.first + 0.45f * oL.first) to (0.55f * a1.second + 0.45f * oL.second)
                a2 = (0.55f * a2.first + 0.45f * oR.first) to (0.55f * a2.second + 0.45f * oR.second)
            }
        }
        pL = a1; pR = a2
        val xl = a1.first + a1.second * yb; val xr = a2.first + a2.second * yb
        if (xr - xl < w * 0.22f || xr - xl > w * 0.95f) { pL = null; pR = null; return null }
        return Lane(xl, xr, yb, a1.first + a1.second * yt, a2.first + a2.second * yt, yt, partial)
    }

    /** The vehicle in front: dark shadow under the rear (day) or a pair of red lights (night). */
    fun detectVehicle(px: IntArray, w: Int, h: Int, hood: Float, ln: Lane?): Veh? {
        val yMax = (h * (hood - 0.01f)).toInt(); val yMin = (h * 0.40f).toInt()
        fun cor(y: Int): Pair<Int, Int> {
            if (ln != null) {
                val t = ((y - ln.yTop) / (ln.yBottom - ln.yTop)).coerceIn(-0.5f, 1.2f)
                val l = ln.xlTop + (ln.xl - ln.xlTop) * t; val r = ln.xrTop + (ln.xr - ln.xrTop) * t
                val m = (r - l) * 0.12f
                return (l + m).toInt().coerceIn(0, w - 2) to (r - m).toInt().coerceIn(1, w - 1)
            }
            val half = (w * (0.04f + 0.14f * ((y - h * 0.45f) / (h * 0.45f)).coerceIn(0f, 1f))).toInt()
            return (w / 2 - half).coerceAtLeast(0) to (w / 2 + half).coerceAtMost(w - 1)
        }
        // road brightness from a stripe near the bonnet line
        val ref = yMax - 6
        val (rl, rr) = cor(ref)
        val vals = ArrayList<Int>()
        for (x in rl..rr step 2) vals += luma(px[ref * w + x])
        if (vals.size < 6) return null
        vals.sort(); val road = vals[vals.size / 2]
        if (road < 45) return nightVehicle(px, w, h, yMin, yMax)
        fun run(y: Int, l: Int, r: Int, thr: Double): IntArray? {
            var best: IntArray? = null; var st = -1; var gap = 0; var last = -1
            for (x in l..r) {
                if (luma(px[y * w + x]) < thr) { if (st < 0) st = x; last = x; gap = 0 }
                else if (st >= 0) { gap++; if (gap > 2) { if (best == null || last - st > best[1] - best[0]) best = intArrayOf(st, last); st = -1 } }
            }
            if (st >= 0 && (best == null || last - st > best[1] - best[0])) best = intArrayOf(st, last)
            return best
        }
        var y = yMax - 14
        var found = -1
        while (y > yMin) {
            val (l, r) = cor(y)
            val a = run(y, l, r, road * 0.58)
            if (a != null && a[1] - a[0] >= max(w * 0.04, (r - l) * 0.2)) {
                val (l2, r2) = cor(y - 4)
                val b2 = run(y - 4, l2, r2, road * 0.75)
                if (b2 != null && minOf(a[1], b2[1]) - maxOf(a[0], b2[0]) >= (a[1] - a[0]) * 0.5) { found = y; break }
            }
            y -= 2
        }
        if (found < 0) return nightVehicle(px, w, h, yMin, yMax)
        // width of the dark run at this row, extended outwards from the corridor centre
        val (l, r) = cor(found)
        val rr0 = run(found, l, r, road * 0.58)!!
        var xl = (rr0[0] + rr0[1]) / 2; var xr = xl
        var gap = 0
        while (xl > 1 && gap < 4) { if (luma(px[found * w + xl - 1]) < road * 0.72) gap = 0 else gap++; xl-- }
        gap = 0
        while (xr < w - 2 && gap < 4) { if (luma(px[found * w + xr + 1]) < road * 0.72) gap = 0 else gap++; xr++ }
        val wd = xr - xl
        if (wd < w * 0.03f || wd > w * 0.6f) return null
        val hh = (wd * 0.75f).toInt()
        return Veh(xl, found - hh, wd, hh + 3, distFor(wd), false)
    }

    @Suppress("UNUSED_PARAMETER") private fun nightVehicle(px: IntArray, w: Int, h: Int, yMin: Int, yMax: Int): Veh? {
        // bright red blobs: columns of red pixels, then pair them
        val pts = ArrayList<IntArray>()
        var y = yMin
        while (y < yMax) {
            var x = w / 5
            while (x < w * 4 / 5) {
                val c = px[y * w + x]; val r = c shr 16 and 0xFF; val g = c shr 8 and 0xFF; val b = c and 0xFF
                if (r > 170 && r > g * 2.2 && r > b * 2.0) pts += intArrayOf(x, y)
                x += 2
            }
            y += 2
        }
        if (pts.size < 8) return null
        val cx = pts.sumOf { it[0] } / pts.size
        val l = pts.filter { it[0] < cx }; val r = pts.filter { it[0] >= cx }
        if (l.size < 3 || r.size < 3) return null
        val lx = l.sumOf { it[0] } / l.size; val rx = r.sumOf { it[0] } / r.size
        val ly = l.sumOf { it[1] } / l.size; val ry = r.sumOf { it[1] } / r.size
        val wd = rx - lx
        if (wd < w * 0.03f || wd > w * 0.5f || abs(ly - ry) > wd * 0.25f) return null
        val by = max(ly, ry) + 4
        return Veh(lx - wd / 8, by - (wd * 0.7).toInt(), (wd * 1.25).toInt(), (wd * 0.7).toInt(), distFor((wd * 1.15).toInt()), true)
    }

    /**
     * Does the box look like the back of a vehicle? A dark patch on the road (shadow, wet tar, our own bonnet shadow) is not enough:
     * the back of a car is left-right symmetric, has several horizontal edges (roof, rear window, boot, bumper), more texture than
     * the road, and usually two tail lights at the same height. Returns 0..1.
     */
    fun vehicleScore(px: IntArray, w: Int, h: Int, v: Veh): Double {
        // look inside the box only: skip the outer columns (lane lines, kerbs) and the shadow strip at the bottom
        val mx = v.w / 10
        val x0 = (v.x + mx).coerceIn(0, w - 2); val x1 = (v.x + v.w - mx).coerceIn(x0 + 1, w - 1)
        val y0 = v.y.coerceIn(1, h - 2); val y1 = (v.y + v.h - maxOf(4, v.h / 6)).coerceIn(y0 + 1, h - 2)
        val bw = x1 - x0; val bh = y1 - y0
        if (bw < 8 || bh < 6) return 0.0
        // 1. symmetry: correlation of each pixel with its mirror image
        var n = 0; var sa = 0.0; var sb = 0.0; var saa = 0.0; var sbb = 0.0; var sab = 0.0
        val stepY = maxOf(1, bh / 24); val stepX = maxOf(1, bw / 32)
        var y = y0
        while (y < y1) {
            var dx = 0
            while (dx < bw / 2) {
                val a = luma(px[y * w + x0 + dx]).toDouble(); val b = luma(px[y * w + x1 - dx]).toDouble()
                n++; sa += a; sb += b; saa += a * a; sbb += b * b; sab += a * b
                dx += stepX
            }
            y += stepY
        }
        val va = saa / n - (sa / n) * (sa / n); val vb = sbb / n - (sb / n) * (sb / n)
        val sym = if (va < 60 || vb < 60) 0.0 else ((sab / n - (sa / n) * (sb / n)) / Math.sqrt(va * vb)).coerceIn(0.0, 1.0)
        val contrast = ((Math.sqrt((va + vb) / 2) - 10) / 25).coerceIn(0.0, 1.0)
        // 2. horizontal edge bands across the middle of the box
        val cx0 = x0 + bw / 5; val cx1 = x1 - bw / 5
        var bands = 0; var lastBand = -10
        for (yy in y0 + 1 until y1 - 1) {
            var s = 0; var k = 0
            var xx = cx0
            while (xx < cx1) { s += abs(luma(px[(yy + 1) * w + xx]) - luma(px[(yy - 1) * w + xx])); k++; xx += stepX }
            if (k > 0 && s / k > 22) { if (yy - lastBand > 2) bands++; lastBand = yy }
        }
        if (bands < 2) return 0.0          // no window / boot / bumper lines: road surface, not a vehicle
        val edges = (bands / 3.0).coerceIn(0.0, 1.0)
        // 3. a red light on each side at the same height
        fun redRow(xa: Int, xb: Int): Int {
            var best = -1; var cnt = 0
            for (yy in y0 until y1) for (xx in xa until xb) {
                val c = px[yy * w + xx]; val r = c shr 16 and 0xFF; val g = c shr 8 and 0xFF; val b = c and 0xFF
                if (r > 110 && r > g * 1.6 && r > b * 1.5) { cnt++; best = yy }
            }
            return if (cnt >= 3) best else -1
        }
        val lr = redRow(x0, x0 + bw * 3 / 10); val rr = redRow(x1 - bw * 3 / 10, x1)
        val lights = if (lr >= 0 && rr >= 0 && abs(lr - rr) <= maxOf(3, bh / 5)) 1.0 else 0.0
        return 0.35 * sym + 0.3 * edges + 0.2 * lights + 0.15 * contrast
    }

    /** Pinhole estimate: a car is about 1.8 m wide. Trucks are wider, so their distance reads too far. */
    private fun distFor(widthPx: Int): Double {
        val f = (fw / 2.0) / tan(Math.toRadians(hfovDeg / 2.0))
        return (f * (Prefs.adasCarW / 100.0) / widthPx.coerceAtLeast(1)).coerceIn(2.0, 150.0)
    }

    private fun say(key: String, text: String, ms: Long) { if (Prefs.signSpeak) Alerts.announce(key, text, ms) }

    fun process(px: IntArray, w: Int, h: Int, now: Long = System.currentTimeMillis()) {
        if (w < 64 || h < 48 || px.size < w * h) return
        fw = w; fh = h; frames++
        val hood = Prefs.adasHood / 100f
        val spd = RoadAssist.speedKmh
        val ln = detectLane(px, w, h, hood)
        lane = ln
        // ---- lane position and departure ----
        if (ln != null) {
            val centre = (ln.xl + ln.xr) / 2f; val wd = ln.xr - ln.xl
            val off = ((centre - w / 2f) / wd).toDouble()
            if (!baseReady) { base = off; baseReady = true } else if (abs(off - base) < 0.08 && !ln.partial) base += (off - base) * 0.006
            offset = off - base
            val thr = Prefs.adasDep / 100.0
            val dep = if (offset > thr) -1 else if (offset < -thr) 1 else 0   // camera centre drifts right of lane centre => car moves left
            if (dep == 0) depCount = 0 else if (dep == lastDep) depCount++ else depCount = 1
            lastDep = dep
            departing = if (dep != 0 && depCount >= (if (ln.partial) 5 else 3)) dep else 0
            val moving = spd > 20 || System.currentTimeMillis() - RoadAssist.lastFix > 15_000   // no GPS: cannot tell, so warn anyway
            if (departing != 0 && Prefs.adasLane && moving && Prefs.signSpeak) Alerts.warn("adas-lane", if (departing < 0) "Drifting left. Keep in lane" else "Drifting right. Keep in lane", 6000)
        } else { departing = 0; depCount = 0 }
        // ---- vehicle ahead ----
        // a candidate counts only if it has the shape of a vehicle, and only after it is seen in 3 of the last 5 frames
        val cand = detectVehicle(px, w, h, hood, ln)?.let { c -> if (c.night) c else vehicleScore(px, w, h, c).let { sc -> if (sc >= SHAPE_MIN) Veh(c.x, c.y, c.w, c.h, c.dist, false, sc) else null } }
        shapeHits.add(cand != null); while (shapeHits.size > 5) shapeHits.removeAt(0)
        val v = if (cand != null && shapeHits.count { it } >= 3) cand else null
        if (v != null) {
            val lv = lastVeh
            if (lv == null || abs(lv.x - v.x) < w * 0.15 && abs(lv.dist - v.dist) < lv.dist * 0.5 + 3) { vMiss = 0; veh = v } else { vMiss++; if (vMiss >= 2) veh = v }
            lastVeh = v
            hist += now to v.dist; while (hist.size > 8) hist.removeAt(0)
            if (hist.size >= 4) {
                val dt = (hist.last().first - hist.first().first) / 1000.0
                if (dt > 0.6) closing = ((hist.first().second - hist.last().second) / dt).coerceIn(-30.0, 40.0)
            }
            val sMs = spd / 3.6
            ttc = if (closing > 1.0) v.dist / closing else 99.0
            headway = if (sMs > 3.0) v.dist / sMs else 99.0
            level = when {
                spd > 25 && (ttc < 2.0 || v.dist < sMs * 0.5) -> 2
                spd > 25 && (ttc < 3.5 || headway < 1.0) -> 1
                else -> 0
            }
            if (Prefs.adasFcw) {
                if (level == 2) Alerts.warn("adas-fcw", "Collision warning. Brake", 4000)
                else if (level == 1) say("adas-gap", "Keep your distance", 9000)
            }
        } else {
            vMiss++
            if (vMiss >= 3) { veh = null; lastVeh = null; level = 0; ttc = 99.0; headway = 99.0; closing = 0.0; hist.clear() }
        }
        try { Perception.process(px, w, h, now) } catch (_: Throwable) {}
    }
}
