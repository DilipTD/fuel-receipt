package com.dilip.carobd

import android.content.Context
import android.graphics.*
import android.os.Handler
import android.os.Looper
import android.util.LruCache
import android.view.View
import android.view.ViewOutlineProvider
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import kotlin.math.*

/** Slippy-map tile source (OpenStreetMap) with memory + disk cache. */
object Tiles {
    private val mem = object : LruCache<String, Bitmap>(140) {}
    private val ex = Executors.newFixedThreadPool(4)
    private val main = Handler(Looper.getMainLooper())
    private val pending = java.util.Collections.newSetFromMap(java.util.concurrent.ConcurrentHashMap<String, Boolean>())
    private val failed = java.util.concurrent.ConcurrentHashMap<String, Long>()

    fun peek(z: Int, x: Int, y: Int): Bitmap? = mem.get("$z/$x/$y")

    fun request(ctx: Context, z: Int, x: Int, y: Int, done: () -> Unit) {
        val key = "$z/$x/$y"
        if (mem.get(key) != null) return
        failed[key]?.let { if (System.currentTimeMillis() - it < 30_000) return }
        if (!pending.add(key)) return
        val dir = File(ctx.cacheDir, "tiles").apply { mkdirs() }
        val f = File(dir, "${z}_${x}_$y.png")
        ex.execute {
            var bmp: Bitmap? = null
            try {
                val opt = BitmapFactory.Options().apply { inPreferredConfig = Bitmap.Config.RGB_565 }
                if (f.exists() && f.length() > 100) bmp = BitmapFactory.decodeFile(f.path, opt)
                if (bmp == null) {
                    val c = URL("https://tile.openstreetmap.org/$key.png").openConnection() as HttpURLConnection
                    c.connectTimeout = 6000; c.readTimeout = 8000
                    c.setRequestProperty("User-Agent", "CarOBDPro/${AppInfo.VERSION} (Android; dilip.carobd)")
                    if (c.responseCode == 200) {
                        val bytes = c.inputStream.use { it.readBytes() }
                        f.writeBytes(bytes)
                        bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opt)
                    }
                    c.disconnect()
                }
            } catch (_: Exception) {
            }
            if (bmp != null) mem.put(key, bmp) else failed[key] = System.currentTimeMillis()
            pending.remove(key)
            if (bmp != null) main.post { done() }
        }
    }
}

/** Static map with a route line, Dep./Arr. call-outs and an optional replay marker. */
class TileMapView(ctx: Context, private val compact: Boolean = false) : View(ctx) {
    private val d = ctx.resources.displayMetrics.density
    private var pts: List<Pair<Double, Double>> = emptyList()
    private var spd: List<Double>? = null
    private var lims: List<Int?>? = null
    private var marks: List<Triple<Double, Double, Int>> = emptyList()
    private var depLabel: String? = null
    private var arrLabel: String? = null
    private var me: Pair<Double, Double>? = null
    private var centerZoom = 15
    private var progress = -1f
    private var zoom = 15
    private var cx = 0.0   // centre in world pixels at current zoom
    private var cy = 0.0
    private var vs = 1.0f  // live pinch scale around the view centre (kept between 0.75 and 1.5, then the tile zoom steps)
    /** Pinch to zoom, drag to move, double-tap to zoom in. Off for the small preview maps. */
    var gestures = !compact
    var lazyLoader: ((TileMapView) -> Unit)? = null
    private var loaded = false

    private val bg = Paint().apply { color = Color.parseColor("#1B2430") }
    private val grid = Paint().apply { color = Color.parseColor("#26323F"); strokeWidth = d }
    private val tilePaint = Paint(Paint.FILTER_BITMAP_FLAG)
    private val casing = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND; color = Color.WHITE
    }
    private val seg = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND }
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val txt = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE; textSize = 12f * d; typeface = Typeface.DEFAULT_BOLD }
    private val attr = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.parseColor("#334155"); textSize = 9f * d }

    init {
        isClickable = !compact
        outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(v: View, o: android.graphics.Outline) { o.setRoundRect(0, 0, v.width, v.height, 18f * d) }
        }
        clipToOutline = true
    }

    fun setRoute(points: List<Pair<Double, Double>>, speeds: List<Double>?, markers: List<Triple<Double, Double, Int>> = emptyList(),
                 dep: String? = null, arr: String? = null) {
        pts = points; spd = speeds; marks = markers; depLabel = dep; arrLabel = arr
        loaded = true; fit(); invalidate()
    }

    /** Speed limit known at each route point (null = none set): the line is grey where there is none, green within the limit, orange or red above it. */
    fun setLimits(l: List<Int?>?) { lims = l; invalidate() }

    fun setPlace(lat: Double, lon: Double, zoom: Int = 15) {
        me = lat to lon; centerZoom = zoom; pts = emptyList(); loaded = true; fit(); invalidate()
    }

    /** 0..1 position of the replay car along the route, or -1 to hide. */
    fun setProgress(f: Float) {
        progress = f
        if (tilt) followMarker()
        else if (!compact && width > 0 && pts.size >= 2 && f >= 0f) {
            // 2D: keep the car inside the middle 60 % of the map (re-centre when it nears the edge, also after seeking)
            val k = markerIndex()
            val dx = (wx(pts[k].second, zoom) - cx) * vs; val dy = (wy(pts[k].first, zoom) - cy) * vs
            if (Math.abs(dx) > width * 0.3 || Math.abs(dy) > height * 0.3) followMarker()
        }
        invalidate()
    }

    /** Screen position of the replay car (for tests), or null. */
    fun markerScreen(): Pair<Float, Float>? {
        if (pts.size < 2 || progress < 0f || width == 0) return null
        val k = markerIndex()
        return (width / 2f + ((wx(pts[k].second, zoom) - cx) * vs).toFloat()) to (height / 2f + ((wy(pts[k].first, zoom) - cy) * vs).toFloat())
    }

    /** Event pins (warning triangles); the label shows when the replay car is next to one. */
    private var pins: List<Triple<Double, Double, String>> = emptyList()
    private var tilt = false
    private var saveZoom = 15; private var saveCx = 0.0; private var saveCy = 0.0
    fun setPins(p: List<Triple<Double, Double, String>>) { pins = p; invalidate() }
    private var pinsOnly = false
    /** Map with just these pins: no route, no position dot, zoomed to show them all. */
    fun showOnlyPins(p: List<Triple<Double, Double, String>>) {
        pins = p; pinsOnly = true; pts = emptyList(); marks = emptyList(); me = null; loaded = true; fit(); invalidate()
    }
    fun pinCount() = pins.size

    /** A pin drawn as the road sign it stands for: a speed-limit sign (kind "limit", [value] km/h) or a warning triangle for a hazard. */
    class SignPin(val lat: Double, val lon: Double, val kind: String, val value: Int, val label: String)
    private var signs: List<SignPin> = emptyList()
    var onLongPress: ((Double, Double) -> Unit)? = null
    /** A tap on the map away from any pin. */
    var onMapTap: ((Double, Double) -> Unit)? = null
    fun showSigns(list: List<SignPin>, fitAll: Boolean = true) {
        signs = list; pins = list.map { Triple(it.lat, it.lon, it.label) }; selPin = -1
        pinsOnly = true; pts = emptyList(); marks = emptyList(); me = null; loaded = true
        if (fitAll) fit(); invalidate()
    }
    /** Centres the map on pin [i], zooms in and selects it. */
    fun focusPin(i: Int, z: Int = 17) {
        val p = pins.getOrNull(i) ?: return
        zoom = z; vs = 1f; cx = wx(p.second, z); cy = wy(p.first, z); selPin = i; invalidate()
    }
    /** Where the map is looking, for placing a pin when nothing else gives a position. */
    fun lookAt(lat: Double, lon: Double, z: Int) { zoom = z; vs = 1f; cx = wx(lon, z); cy = wy(lat, z); loaded = true; invalidate() }
    private fun unLon(x: Double, z: Int) = x / (256.0 * (1 shl z)) * 360.0 - 180.0
    private fun unLat(y: Double, z: Int) = Math.toDegrees(Math.atan(Math.sinh(PI * (1.0 - 2.0 * y / (256.0 * (1 shl z))))))
    /** Map position under a screen point (test hook as well). */
    fun latLonAt(x: Float, y: Float): Pair<Double, Double> {
        val mx = cx + (x - width / 2f) / vs; val my = cy + (y - height / 2f) / vs
        return unLat(my, zoom) to unLon(mx, zoom)
    }
    fun longPressAt(x: Float, y: Float) { val p = latLonAt(x, y); onLongPress?.invoke(p.first, p.second) }
    private var pendingPin: Pair<Double, Double>? = null
    fun setPending(p: Pair<Double, Double>?) { pendingPin = p; invalidate() }

    /** Pin drawn as a road sign: speed-limit disc or warning triangle on a post. */
    private fun drawSign(c: Canvas, x: Float, y: Float, sg: SignPin, showLabel: Boolean) {
        c.save(); c.scale(1f / vs, 1f / vs, x, y)
        val r = 17 * d
        fill.color = Color.argb(70, 0, 0, 0); c.drawOval(RectF(x - r * 0.4f, y - 2.5f * d, x + r * 0.4f, y + 2.5f * d), fill)
        fill.color = Color.parseColor("#9AA0A6"); c.drawRect(x - 1.5f * d, y - r * 1.2f, x + 1.5f * d, y, fill)
        val cy0 = y - r * 2.1f
        val red = Color.parseColor("#E5383B")
        if (sg.kind == "limit") {
            fill.color = Color.WHITE; c.drawCircle(x, cy0, r, fill)
            fill.color = red; c.drawCircle(x, cy0, r, fill); fill.color = Color.WHITE; c.drawCircle(x, cy0, r - 3.6f * d, fill)
            val tp = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.BLACK; textSize = r * (if (sg.value >= 100) 0.82f else 1.05f); typeface = Typeface.DEFAULT_BOLD; textAlign = Paint.Align.CENTER }
            c.drawText(sg.value.toString(), x, cy0 + tp.textSize * 0.35f, tp)
        } else {
            val t = Path(); t.moveTo(x, cy0 - r * 1.1f); t.lineTo(x - r * 1.15f, cy0 + r * 0.85f); t.lineTo(x + r * 1.15f, cy0 + r * 0.85f); t.close()
            fill.color = red; c.drawPath(t, fill)
            val t2 = Path(); val k = 0.72f
            t2.moveTo(x, cy0 - r * 1.1f * k + 2.5f * d); t2.lineTo(x - r * 1.15f * k, cy0 + r * 0.85f * k + 2.2f * d); t2.lineTo(x + r * 1.15f * k, cy0 + r * 0.85f * k + 2.2f * d); t2.close()
            fill.color = Color.WHITE; c.drawPath(t2, fill)
            val bp = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.BLACK; textSize = r * 1.15f; typeface = Typeface.DEFAULT_BOLD; textAlign = Paint.Align.CENTER }
            c.drawText("!", x, cy0 + r * 0.62f, bp)
        }
        if (showLabel) {
            val lp = Paint(txt).apply { textSize = 13 * d; typeface = Typeface.DEFAULT_BOLD; color = Color.WHITE }
            val w2 = lp.measureText(sg.label) + 24 * d; val h2 = 30 * d
            val top = cy0 - r * 1.2f - 8 * d - h2
            fill.color = Color.parseColor("#E61B2430"); c.drawRoundRect(RectF(x - w2 / 2, top, x + w2 / 2, top + h2), 10 * d, 10 * d, fill)
            c.drawText(sg.label, x - lp.measureText(sg.label) / 2, top + h2 * 0.68f, lp)
        }
        c.restore()
    }
    fun hasRoute() = pts.size >= 2
    fun isTilt() = tilt

    /** "3D" view: close zoom that follows the replay car, map turned to its heading and tilted in perspective (no buildings). */
    fun setTilt(on: Boolean) {
        if (on == tilt) return
        tilt = on; gestures = !on && !compact
        if (on) { saveZoom = zoom; saveCx = cx; saveCy = cy; zoom = 17; vs = 1f; followMarker() }
        else { zoom = saveZoom; cx = saveCx; cy = saveCy; vs = 1f }
        invalidate()
    }
    private var selPin = -1
    fun selectedPin() = selPin

    /** A large map pin (constant on-screen size however far you zoom); the tip sits on the place. Label when selected or the car is near. */
    private fun drawPin(c: Canvas, x: Float, y: Float, label: String, showLabel: Boolean, upright: Boolean) {
        c.save()
        c.scale(1f / vs, 1f / vs, x, y)
        if (upright) c.rotate(heading(), x, y)
        val r = 15 * d
        fill.color = Color.argb(70, 0, 0, 0); c.drawOval(RectF(x - r * 0.6f, y - 2.5f * d, x + r * 0.6f, y + 2.5f * d), fill)
        val cy0 = y - r * 1.95f
        val tip = Path(); tip.moveTo(x, y); tip.lineTo(x - r * 0.7f, cy0 + r * 0.45f); tip.lineTo(x + r * 0.7f, cy0 + r * 0.45f); tip.close()
        fill.color = Color.WHITE; c.drawPath(tip, fill); c.drawCircle(x, cy0, r, fill)
        fill.color = Color.parseColor("#FF9F0A"); c.drawCircle(x, cy0, r - 2.6f * d, fill)
        val inner = Path(); inner.moveTo(x, y - 3.5f * d); inner.lineTo(x - r * 0.52f, cy0 + r * 0.5f); inner.lineTo(x + r * 0.52f, cy0 + r * 0.5f); inner.close(); c.drawPath(inner, fill)
        val bang = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE; textSize = r * 1.35f; typeface = Typeface.DEFAULT_BOLD; textAlign = Paint.Align.CENTER }
        c.drawText("!", x, cy0 + r * 0.48f, bang)
        if (showLabel) {
            val lp = Paint(txt).apply { textSize = 13 * d; typeface = Typeface.DEFAULT_BOLD; color = Color.WHITE }
            val w2 = lp.measureText(label) + 24 * d; val h2 = 30 * d
            val top = cy0 - r - 8 * d - h2
            fill.color = Color.parseColor("#E61B2430"); c.drawRoundRect(RectF(x - w2 / 2, top, x + w2 / 2, top + h2), 10 * d, 10 * d, fill)
            c.drawText(label, x - w2 / 2 + 12 * d, top + h2 / 2 + 4.6f * d, lp)
        }
        c.restore()
    }

    /** Top-speed spot of a trip: drawn as a purple "▶ Max" call-out; tapping it calls [onMaxTap] (short replay). */
    var maxPin: Triple<Double, Double, String>? = null
    var onMaxTap: (() -> Unit)? = null
    private fun hitMax(x: Float, y: Float): Boolean {
        val mp = maxPin ?: return false
        if (onMaxTap == null) return false
        val w2 = width / 2f; val h2 = height / 2f
        val (px0, py0) = px(mp.first, mp.second)
        val sx = w2 + (px0 - w2) * vs; val sy = h2 + (py0 - h2) * vs
        return Math.abs(x - sx) < 64 * d && y > sy - 50 * d && y < sy + 14 * d
    }

    /** Selects the pin under a tap (or clears the selection). Test hook as well as the real tap handler. */
    fun tapAt(x: Float, y: Float): Boolean {
        if (hitMax(x, y)) { onMaxTap?.invoke(); return true }
        val w2 = width / 2f; val h2 = height / 2f
        for ((i, pn) in pins.withIndex()) {
            val (px0, py0) = px(pn.first, pn.second)
            val sx = w2 + (px0 - w2) * vs; val sy = h2 + (py0 - h2) * vs - 29 * d
            if (Math.hypot((x - sx).toDouble(), (y - sy).toDouble()) < 34 * d) { selPin = if (selPin == i) -1 else i; invalidate(); return true }
        }
        if (selPin >= 0) { selPin = -1; invalidate() }
        onMapTap?.let { cb -> val (la, lo) = latLonAt(x, y); cb(la, lo); return true }
        return false
    }
    /** Where the body of a pin is on screen (test hook). */
    fun pinScreenPos(i: Int): Pair<Float, Float>? {
        val pn = pins.getOrNull(i) ?: return null
        val (px0, py0) = px(pn.first, pn.second); val w2 = width / 2f; val h2 = height / 2f
        return (w2 + (px0 - w2) * vs) to (h2 + (py0 - h2) * vs - 29 * d)
    }

    private fun markerIndex() = (progress * (pts.size - 1)).roundToInt().coerceIn(0, max(0, pts.size - 1))
    private fun followMarker() {
        if (pts.size < 2 || progress < 0) return
        val k = markerIndex(); cx = wx(pts[k].second, zoom); cy = wy(pts[k].first, zoom)
    }
    private fun heading(): Float {
        if (pts.size < 2) return 0f
        val k = markerIndex(); val a = (k - 3).coerceAtLeast(0); val b = (k + 4).coerceAtMost(pts.size - 1)
        if (a == b) return 0f
        val dy = (pts[b].first - pts[a].first); val dx = (pts[b].second - pts[a].second) * Math.cos(Math.toRadians(pts[k].first))
        return Math.toDegrees(Math.atan2(dx, dy)).toFloat()
    }

    override fun onSizeChanged(w: Int, h: Int, ow: Int, oh: Int) { super.onSizeChanged(w, h, ow, oh); fit() }

    /** Zoom by [g] keeping the map point under screen position (fx, fy) in place. */
    private fun zoomAt(g: Float, fx: Float, fy: Float) {
        if (width == 0) return
        val ctrX = width / 2.0; val ctrY = height / 2.0
        val newS = (vs * g).coerceIn(0.4f, 2.6f)
        val wX = cx + (fx - ctrX) / vs; val wY = cy + (fy - ctrY) / vs
        cx = wX - (fx - ctrX) / newS; cy = wY - (fy - ctrY) / newS
        vs = newS
        // step the tile level so tiles stay sharp
        while (vs > 1.5f && zoom < 19) { zoom++; cx *= 2; cy *= 2; vs /= 2f }
        while (vs < 0.75f && zoom > 3) { zoom--; cx /= 2; cy /= 2; vs *= 2f }
        if (zoom >= 19) vs = vs.coerceAtMost(1.5f)
        if (zoom <= 3) vs = vs.coerceAtLeast(0.75f)
        invalidate()
    }

    private val scaler = android.view.ScaleGestureDetector(ctx, object : android.view.ScaleGestureDetector.SimpleOnScaleGestureListener() {
        override fun onScale(det: android.view.ScaleGestureDetector): Boolean { zoomAt(det.scaleFactor, det.focusX, det.focusY); return true }
    })
    private val panner = android.view.GestureDetector(ctx, object : android.view.GestureDetector.SimpleOnGestureListener() {
        override fun onScroll(e1: android.view.MotionEvent?, e2: android.view.MotionEvent, dx: Float, dy: Float): Boolean {
            if (scaler.isInProgress) return false
            cx += dx / vs; cy += dy / vs; invalidate(); return true
        }
        override fun onSingleTapUp(e: android.view.MotionEvent): Boolean = tapAt(e.x, e.y)
        override fun onLongPress(e: android.view.MotionEvent) { if (onLongPress != null) longPressAt(e.x, e.y) }
        override fun onDoubleTap(e: android.view.MotionEvent): Boolean { zoomAt(2f, e.x, e.y); return true }
    })

    override fun onTouchEvent(e: android.view.MotionEvent): Boolean {
        if (!gestures) {
            if (e.actionMasked == android.view.MotionEvent.ACTION_UP && hitMax(e.x, e.y)) { onMaxTap?.invoke(); return true }
            if (e.actionMasked == android.view.MotionEvent.ACTION_DOWN && hitMax(e.x, e.y)) return true
            return super.onTouchEvent(e)
        }
        if (e.actionMasked == android.view.MotionEvent.ACTION_DOWN) parent?.requestDisallowInterceptTouchEvent(true)
        if (e.actionMasked == android.view.MotionEvent.ACTION_UP || e.actionMasked == android.view.MotionEvent.ACTION_CANCEL) parent?.requestDisallowInterceptTouchEvent(false)
        scaler.onTouchEvent(e); panner.onTouchEvent(e)
        return true
    }

    /** Test hook: current tile zoom level. */
    fun zoomLevel() = zoom
    fun zoomBy(g: Float) = zoomAt(g, width / 2f, height / 2f)
    fun panBy(dx: Float, dy: Float) { cx += dx / vs; cy += dy / vs; invalidate() }

    private fun wx(lon: Double, z: Int) = (lon + 180.0) / 360.0 * 256.0 * (1 shl z)
    private fun wy(lat: Double, z: Int): Double {
        val r = Math.toRadians(lat.coerceIn(-85.0, 85.0))
        return (1.0 - ln(tan(r) + 1.0 / cos(r)) / PI) / 2.0 * 256.0 * (1 shl z)
    }

    private fun fit() {
        if (width == 0 || height == 0) return
        vs = 1f
        if (pts.size >= 2) {
            val minLat = pts.minOf { it.first }; val maxLat = pts.maxOf { it.first }
            val minLon = pts.minOf { it.second }; val maxLon = pts.maxOf { it.second }
            val padX = (if (compact) 36 else 60) * d; val padY = (if (compact) 30 else 80) * d
            var z = 17
            while (z > 3) {
                val w = abs(wx(maxLon, z) - wx(minLon, z)); val h = abs(wy(minLat, z) - wy(maxLat, z))
                if (w <= width - padX && h <= height - padY) break
                z--
            }
            zoom = z
            cx = (wx(minLon, z) + wx(maxLon, z)) / 2; cy = (wy(minLat, z) + wy(maxLat, z)) / 2
        } else if (pinsOnly && pins.isNotEmpty()) {
            val minLat = pins.minOf { it.first }; val maxLat = pins.maxOf { it.first }
            val minLon = pins.minOf { it.second }; val maxLon = pins.maxOf { it.second }
            var z = 16
            while (z > 3) {
                val w = abs(wx(maxLon, z) - wx(minLon, z)); val h = abs(wy(minLat, z) - wy(maxLat, z))
                if (w <= width - 120 * d && h <= height - 140 * d) break
                z--
            }
            zoom = z; cx = (wx(minLon, z) + wx(maxLon, z)) / 2; cy = (wy(minLat, z) + wy(maxLat, z)) / 2
        } else if (me != null) {
            zoom = centerZoom; cx = wx(me!!.second, zoom); cy = wy(me!!.first, zoom)
        }
    }

    private fun px(lat: Double, lon: Double) = (wx(lon, zoom) - cx + width / 2.0).toFloat() to (wy(lat, zoom) - cy + height / 2.0).toFloat()

    private fun speedColor(v: Double) = Ui.speedColor3(v)

    override fun onDraw(c: Canvas) {
        if (!loaded) { lazyLoader?.let { l -> lazyLoader = null; l(this) } }
        c.drawRect(0f, 0f, width.toFloat(), height.toFloat(), bg)
        if (width == 0) return
        // tiles
        val n = 1 shl zoom
        val tiltOn = tilt && pts.size >= 2 && progress >= 0
        if (tiltOn) {
            c.save()
            val m = android.graphics.Matrix(); val w = width.toFloat(); val h = height.toFloat()
            m.setPolyToPoly(floatArrayOf(0f, 0f, w, 0f, w, h, 0f, h), 0, floatArrayOf(w * 0.2f, h * 0.1f, w * 0.8f, h * 0.1f, w, h, 0f, h), 0, 4)
            c.concat(m)
            c.rotate(-heading(), w / 2f, h / 2f)
        }
        c.save()
        c.scale(vs, vs, width / 2f, height / 2f)
        val ew = if (tiltOn) Math.hypot(width.toDouble(), height.toDouble()) * 1.3 / vs else width / vs.toDouble()
        val eh = if (tiltOn) ew else height / vs.toDouble()
        val left = cx - ew / 2.0; val top = cy - eh / 2.0
        val tx0 = floor(left / 256).toInt(); val tx1 = floor((left + ew) / 256).toInt()
        val ty0 = floor(top / 256).toInt(); val ty1 = floor((top + eh) / 256).toInt()
        for (ty in ty0..ty1) for (tx in tx0..tx1) {
            if (ty < 0 || ty >= n) continue
            val x = ((tx % n) + n) % n
            val sx = (tx * 256 - cx + width / 2.0).toFloat(); val sy = (ty * 256 - cy + height / 2.0).toFloat()
            val b = Tiles.peek(zoom, x, ty)
            if (b != null) c.drawBitmap(b, null, RectF(sx, sy, sx + 256, sy + 256), tilePaint)
            else {
                c.drawLine(sx, sy, sx + 256, sy, grid); c.drawLine(sx, sy, sx, sy + 256, grid)
                Tiles.request(context, zoom, x, ty) { invalidate() }
            }
        }
        // route
        if (pts.size >= 2) {
            val step = max(1, pts.size / 900)
            val xy = ArrayList<Pair<Float, Float>>(); val idx = ArrayList<Int>()
            var i = 0
            while (i < pts.size) { xy += px(pts[i].first, pts[i].second); idx += i; i += step }
            if (idx.last() != pts.size - 1) { xy += px(pts.last().first, pts.last().second); idx += pts.size - 1 }
            casing.strokeWidth = (if (compact) 6 else 9) * d
            seg.strokeWidth = (if (compact) 3.5f else 5.5f) * d
            val path = Path(); path.moveTo(xy[0].first, xy[0].second)
            for (k in 1 until xy.size) path.lineTo(xy[k].first, xy[k].second)
            c.drawPath(path, casing)
            val sp = spd
            for (k in 1 until xy.size) {
                val v = if (sp != null && idx[k] < sp.size) sp[idx[k]] else -1.0
                val lm = lims
                seg.color = if (lm != null) {
                    val lim = lm.getOrNull(idx[k])
                    if (lim == null || lim <= 0) Color.parseColor("#8A94A0")
                    else if (v < 0 || v <= lim + 2) Color.parseColor("#2EBD85") else if (v <= lim + 10) Color.parseColor("#FFB300") else Color.parseColor("#E5383B")
                } else if (v >= 0) speedColor(v) else Color.parseColor("#2F7BFF")
                if (progress >= 0 && idx[k] > progress * (pts.size - 1)) seg.alpha = 90 else seg.alpha = 255
                c.drawLine(xy[k - 1].first, xy[k - 1].second, xy[k].first, xy[k].second, seg)
            }
            seg.alpha = 255
            for (m in marks) { val (x, y) = px(m.first, m.second); fill.color = Color.WHITE; c.drawCircle(x, y, 5 * d, fill); fill.color = m.third; c.drawCircle(x, y, 3.5f * d, fill) }
            val nearK = if (progress >= 0 && pts.size >= 2) markerIndex() else -1
            for ((i, pn) in pins.withIndex()) {
                val (x, y) = px(pn.first, pn.second)
                val near = nearK >= 0 && Loc.dist(pts[nearK].first, pts[nearK].second, pn.first, pn.second) * 1000 < 60
                signs.getOrNull(i)?.let { drawSign(c, x, y, it, i == selPin || near) } ?: drawPin(c, x, y, pn.third, i == selPin || near, tiltOn)
            }
            val (sx, sy) = px(pts.first().first, pts.first().second)
            val (ex, ey) = px(pts.last().first, pts.last().second)
            if (compact) { dot(c, sx, sy, Color.parseColor("#2EBD85")); dot(c, ex, ey, Color.parseColor("#E5383B")) }
            else { callout(c, sx, sy, depLabel ?: "Dep.", Color.parseColor("#2F7BFF"), true); callout(c, ex, ey, arrLabel ?: "Arr.", Color.parseColor("#E5383B"), false) }
            maxPin?.let { mp -> val (mx, my) = px(mp.first, mp.second); callout(c, mx, my, mp.third, Color.parseColor("#7B3FF2"), true) }
            if (progress >= 0) {
                val k = (progress * (pts.size - 1)).roundToInt().coerceIn(0, pts.size - 1)
                val (x, y) = px(pts[k].first, pts[k].second)
                val k0 = (k - 2).coerceAtLeast(0); val k1 = (k + 3).coerceAtMost(pts.size - 1)
                val (x0, y0) = px(pts[k0].first, pts[k0].second); val (x1, y1) = px(pts[k1].first, pts[k1].second)
                val ang = if (Math.hypot((x1 - x0).toDouble(), (y1 - y0).toDouble()) < 2 * d) carAng else Math.toDegrees(Math.atan2((y1 - y0).toDouble(), (x1 - x0).toDouble())).toFloat().also { carAng = it }
                drawCar(c, x, y, ang)
            }
        }
        if (pts.size < 2) for ((i, pn) in pins.withIndex()) { val (x, y) = px(pn.first, pn.second); signs.getOrNull(i)?.let { drawSign(c, x, y, it, i == selPin) } ?: drawPin(c, x, y, pn.third, i == selPin, false) }
        pendingPin?.let { (la, lo) -> val (x, y) = px(la, lo); fill.color = Color.WHITE; c.drawCircle(x, y, 9 * d, fill); fill.color = Color.parseColor("#2F7BFF"); c.drawCircle(x, y, 6 * d, fill) }
        me?.let { (la, lo) ->
            val (x, y) = px(la, lo)
            fill.color = Color.argb(60, 47, 123, 255); c.drawCircle(x, y, 22 * d, fill)
            fill.color = Color.WHITE; c.drawCircle(x, y, 9 * d, fill); fill.color = Color.parseColor("#2F7BFF"); c.drawCircle(x, y, 6.5f * d, fill)
        }
        c.restore()
        if (tiltOn) c.restore()
        if (!compact) c.drawText("© OpenStreetMap", width - attr.measureText("© OpenStreetMap") - 6 * d, height - 5 * d, attr)
    }

    private var carAng = -90f
    /** A small car seen from above, nose pointing along the direction of travel. */
    private fun drawCar(c: Canvas, x: Float, y: Float, ang: Float) {
        c.save(); c.translate(x, y); c.rotate(ang)
        fill.color = Color.argb(60, 47, 123, 255); c.drawCircle(0f, 0f, 22 * d, fill)
        fill.color = Color.argb(90, 0, 0, 0); c.drawRoundRect(RectF(-14 * d, -7.5f * d, 14 * d, 9 * d), 6 * d, 6 * d, fill)
        fill.color = Color.WHITE; c.drawRoundRect(RectF(-14 * d, -8 * d, 14 * d, 8 * d), 6 * d, 6 * d, fill)
        fill.color = Color.parseColor("#2F7BFF"); c.drawRoundRect(RectF(-12.5f * d, -6.5f * d, 12.5f * d, 6.5f * d), 5 * d, 5 * d, fill)
        fill.color = Color.parseColor("#BFD9FF")
        val ws = Path(); ws.moveTo(3 * d, -5 * d); ws.lineTo(7.5f * d, -4 * d); ws.lineTo(7.5f * d, 4 * d); ws.lineTo(3 * d, 5 * d); ws.close(); c.drawPath(ws, fill)
        val rs = Path(); rs.moveTo(-6 * d, -4.5f * d); rs.lineTo(-9 * d, -3.5f * d); rs.lineTo(-9 * d, 3.5f * d); rs.lineTo(-6 * d, 4.5f * d); rs.close(); c.drawPath(rs, fill)
        fill.color = Color.parseColor("#FFE066"); c.drawCircle(12 * d, -4 * d, 1.6f * d, fill); c.drawCircle(12 * d, 4 * d, 1.6f * d, fill)
        c.restore()
    }

    private fun dot(c: Canvas, x: Float, y: Float, col: Int) {
        fill.color = Color.WHITE; c.drawCircle(x, y, 6 * d, fill); fill.color = col; c.drawCircle(x, y, 4 * d, fill)
    }

    private fun callout(c: Canvas, x: Float, y: Float, label: String, col: Int, above: Boolean) {
        dot(c, x, y, col)
        val w = txt.measureText(label) + 20 * d; val h = 26 * d
        var l = x - w / 2; l = l.coerceIn(4 * d, width - w - 4 * d)
        val t = if (above) y - 12 * d - h else y + 12 * d
        fill.color = col
        c.drawRoundRect(RectF(l, t, l + w, t + h), 8 * d, 8 * d, fill)
        val tri = Path()
        if (above) { tri.moveTo(x - 5 * d, t + h); tri.lineTo(x + 5 * d, t + h); tri.lineTo(x, t + h + 6 * d) }
        else { tri.moveTo(x - 5 * d, t); tri.lineTo(x + 5 * d, t); tri.lineTo(x, t - 6 * d) }
        tri.close(); c.drawPath(tri, fill)
        c.drawText(label, l + 10 * d, t + h / 2 + 4.3f * d, txt)
    }
}
