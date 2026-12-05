package com.dilip.carobd

import android.annotation.SuppressLint
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.TextView
import java.util.Calendar

/* ============================ Home (overview) ============================ */

@SuppressLint("SetTextI18n")
class HomePage(a: MainActivity) : Page(a) {
    private lateinit var box: LinearLayout
    private var heroView: CarHeroView? = null
    private var gen = 0
    private var carView: SmartCarView? = null
    private var roadTv: TextView? = null
    private var roadSub: TextView? = null
    private var signView: RoadSignView? = null
    private var fuelTv: TextView? = null
    private var rangeTv: TextView? = null
    private var battTv: TextView? = null

    override fun build(): View { box = ui.col(); return ui.scroll(box) }

    override fun onShow() { buildContent() }

    override fun refresh() {
        val m = ObdManager
        val ri = RoadAssist.info
        signView?.let { it.limit = ri?.limit; it.estimated = ri?.estimated == true; it.over = ri?.limit != null && RoadAssist.speedKmh > ri.limit + Prefs.speedMargin }
        if (ri == null && Prefs.roadAssist) roadTv?.text = "Road AI · " + (if (!RoadAssist.active()) RoadAssist.modeText() else Gps.statusText(a))
        roadSub?.text = if (ri == null) "" else "${RoadAssist.compass(RoadAssist.heading)} · " + Units.sStr(RoadAssist.speedKmh) + (ri.limit?.let { " · limit " + Units.sStr(it.toDouble()) } ?: "")
        carView?.let { it.engineOn = m.engineOn && m.state == ObdManager.State.CONNECTED; it.speedKmh = m.values[0x0D] ?: 0.0 }
        val conn = m.state == ObdManager.State.CONNECTED
        fuelTv?.text = ui.f(m.values[0x2F], 0, " %")
        rangeTv?.text = ui.dist(m.rangeKm(), 0)
        battTv?.text = if (conn) ui.f(m.batteryV, 1, " V") else "--"
        heroView?.let { hv ->
            val vh = m.vehicle
            hv.title = vh.name
            hv.subtitle = when (m.state) {
                ObdManager.State.CONNECTED -> if (m.engineOn) "Connected · ${m.deviceName}" else "Connected · ignition on, engine off"
                ObdManager.State.CONNECTING -> m.status
                else -> "Offline · tap to connect to the adapter"
            }
            hv.state = when (m.state) { ObdManager.State.CONNECTED -> if (m.engineOn) 2 else 3; ObdManager.State.CONNECTING -> 1; else -> 0 }
            hv.speed = m.values[0x0D] ?: 0.0
            hv.linkIc = if (conn) Ic.BOLT else Ic.BLUETOOTH
            hv.chips = listOf(Ic.GAUGE to ui.dist(vh.odoKm, 0), Ic.FUEL to vh.fuel)
            hv.invalidate()
        }
    }

    private fun roundBtn(ic: Ic, onClick: () -> Unit) = ImageView(a).apply {
        setImageDrawable(ui.icon(ic, Ui.WHITE, 16)); scaleType = ImageView.ScaleType.CENTER
        background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(Ui.alpha(Ui.ACC, 60)) }
        setOnClickListener { onClick() }
    }

    private fun buildContent() {
        val my = ++gen
        box.removeAllViews()
        val m = ObdManager
        val v = m.vehicle
        val now = System.currentTimeMillis()

        // greeting + vehicle hero card (same as the iPhone app)
        val h = Calendar.getInstance().get(Calendar.HOUR_OF_DAY)
        box.addView(ui.tv(when { h < 12 -> "Good morning"; h < 17 -> "Good afternoon"; else -> "Good evening" } + " · " +
                ui.date(now, "EEE, dd MMM"), 13f, Ui.DIM), ui.lp(0))
        val hv = CarHeroView(a).apply { setOnClickListener { a.show("Connect") } }
        heroView = hv
        box.addView(hv, ui.lp(10))
        refresh()

        // AI status with animated car
        val st = SmartAi.status()
        val stCol = when (st.overall) { 2 -> Ui.BAD; 1 -> Ui.WARN; else -> Ui.GOOD }
        val car = SmartCarView(a).apply {
            zones = st.zones; overall = st.overall; engineOn = m.engineOn && m.state == ObdManager.State.CONNECTED
            speedKmh = m.values[0x0D] ?: 0.0
        }
        carView = car
        box.addView(LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            background = ui.outlined(Ui.CARD, Ui.alpha(stCol, 130), 20, 1); setPadding(ui.dp(12), ui.dp(12), ui.dp(12), ui.dp(12))
            addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL
                addView(ui.chip("AI", Ui.VIOLET, Ic.SHIELD), LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { rightMargin = ui.dp(8) })
                addView(ui.tv(st.headline, 14.5f, Ui.WHITE, true), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(View(a).apply { background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(stCol) } }, LinearLayout.LayoutParams(ui.dp(10), ui.dp(10)))
            })
            // zone status chips (no car picture, same as the iPhone app)
            addView(HorizontalScrollView(a).apply {
                isHorizontalScrollBarEnabled = false
                addView(LinearLayout(a).apply {
                    for (z in listOf("Engine", "Cooling", "Battery", "Fuel", "Service", "Codes")) {
                        val sev = st.zones.entries.firstOrNull { it.key.equals(z, true) || (z == "Codes" && it.key.equals("DTC", true)) }?.value ?: 0
                        val col = when (sev) { 2 -> Ui.BAD; 1 -> Ui.WARN; else -> Ui.GOOD }
                        addView(LinearLayout(a).apply {
                            gravity = Gravity.CENTER_VERTICAL
                            background = ui.rounded(Ui.alpha(col, 40), 16); setPadding(ui.dp(10), ui.dp(5), ui.dp(12), ui.dp(5))
                            addView(View(a).apply { background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(col) } }, LinearLayout.LayoutParams(ui.dp(7), ui.dp(7)).apply { rightMargin = ui.dp(6) })
                            addView(ui.tv(z, 11.5f, Ui.WHITE, true))
                        }, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { rightMargin = ui.dp(6) })
                    }
                })
            }, LinearLayout.LayoutParams(Ui.MATCH, Ui.WRAP).apply { topMargin = ui.dp(10); bottomMargin = ui.dp(4) })
            if (st.alerts.isEmpty()) addView(ui.hint("Engine, battery, cooling, fuel and service are all being watched by the on-device AI.", 12f))
            else st.alerts.take(3).forEach { al ->
                val col = if (al.sev >= 2) Ui.BAD else Ui.WARN
                addView(ui.iconCard(al.ic, col, al.title, al.detail, Ui.SEL) { a.show(al.page) }, ui.lp(8))
            }
            if (st.alerts.size > 3) addView(ui.tv("+ ${st.alerts.size - 3} more · open Diagnose", 12f, Ui.DIM).apply { setOnClickListener { a.show("Diag") } }, ui.lp(8))
            SmartAi.insights().take(2).forEach { (ic, tx) ->
                addView(LinearLayout(a).apply {
                    gravity = Gravity.CENTER_VERTICAL
                    addView(ui.iconView(ic, Ui.VIOLET, 16), LinearLayout.LayoutParams(ui.dp(16), ui.dp(16)).apply { rightMargin = ui.dp(8) })
                    addView(ui.tv(tx, 12f, Color.parseColor("#C8D3DE")))
                }, ui.lp(8))
            }
            addView(ui.btn("AI diagnosis", Ui.VIOLET) { a.show("Diag") }, ui.lp(10))
        }, ui.lp(10))

        // Road AI strip
        run {
            val ri = RoadAssist.info
            val sg = RoadSignView(a).apply { limit = ri?.limit; estimated = ri?.estimated == true; scaleX = 0.6f; scaleY = 0.6f }
            roadTv = ui.tv(if (!Prefs.roadAssist) "Road assistant is off" else ri?.let { listOf(it.ref, it.road).filter { s -> s.isNotEmpty() }.joinToString(" · ").ifEmpty { "Current road" } } ?: "Road AI · " + Gps.statusText(a), 14f, Ui.WHITE, true)
            roadSub = ui.tv("", 12f, Ui.DIM)
            box.addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL
                background = ui.rounded(Ui.CARD, 20); setPadding(0, 0, ui.dp(14), 0)
                addView(sg, LinearLayout.LayoutParams(ui.dp(56), ui.dp(56)))
                addView(ui.vbox().apply { addView(roadTv); addView(roadSub) }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(ui.chip("Road AI", Ui.GOOD, Ic.NAV))
                setOnClickListener { a.show("Road") }; ui.pressAnim(this)
            }, ui.lp(10))
            signView = sg
        }

        // nearby petrol stations with the price you last paid there
        val near = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; background = ui.rounded(Ui.CARD, 20); setPadding(ui.dp(14), ui.dp(12), ui.dp(14), ui.dp(12)) }
        box.addView(near, ui.lp(10))
        loadNearby(near)

        // overview numbers
        val month = Calendar.getInstance().apply { set(Calendar.DAY_OF_MONTH, 1); set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0) }.timeInMillis
        val trips = Db.trips(v.id, month, 400)
        val km = trips.sumOf { it.distanceKm }; val fuel = trips.sumOf { it.fuel }; val spend = trips.sumOf { it.cost }
        box.addView(ui.section("Overview · this month", Ic.CHART))
        val (s1, t1) = ui.stat(Ic.ROUTE, "Distance", Ui.ACC); t1.text = ui.dist(km, 0)
        val (s2, t2) = ui.stat(Ic.CAR, "Drives", Ui.CYAN); t2.text = trips.size.toString()
        val (s3, t3) = ui.stat(Ic.LEAF, "Economy", Ui.GOOD); t3.text = ui.econ(if (fuel > 0) km / fuel else null)
        val (s4, t4) = ui.stat(Ic.DATABASE, "Fuel spend", Ui.VIOLET); t4.text = ui.money(spend)
        val (s5, t5) = ui.stat(Ic.CLOCK, "Drive time", Ui.ORANGE); t5.text = "%.1f h".format(trips.sumOf { it.durationS } / 3600.0)
        val (s6, t6) = ui.stat(Ic.SHIELD, "Avg score", Ui.PINK); t6.text = if (trips.isNotEmpty()) trips.map { it.score }.average().toInt().toString() else "--"
        box.addView(ui.row(s1, s2, s3), ui.lp(2)); box.addView(ui.row(s4, s5, s6), ui.lp(8))

        // car status
        box.addView(ui.section("Car status", Ic.SHIELD))
        val hs = try { HealthScore.compute().score } catch (_: Exception) { -1 }
        val due = try { Maint.dueList(v).firstOrNull() } catch (_: Exception) { null }
        val alertN = try { Db.alertCountSince(now - 7 * 86_400_000L) } catch (_: Exception) { 0 }
        val range = m.rangeKm()
        val fl = m.values[0x2F]
        val (c1, d1) = ui.stat(Ic.SHIELD, "Health", Ui.GOOD); d1.text = if (hs >= 0) "$hs / 100" else "--"
        val (c2, d2) = ui.stat(if (v.isEv) Ic.BATTERY else Ic.FUEL, if (v.isEv) "Charge" else "Fuel", Ui.ORANGE); d2.text = ui.f(fl, 0, " %")
        val (c3, d3) = ui.stat(Ic.ROUTE, "Range", Ui.CYAN); d3.text = ui.dist(range, 0)
        val (c4, d4) = ui.stat(Ic.WRENCH, "Next service", Ui.WARN); d4.text = due?.let { if (it.kmLeft != null) Units.dStr(it.kmLeft) else "${it.daysLeft} d" } ?: "--"
        val (c5, d5) = ui.stat(Ic.BELL, "Alerts · 7d", Ui.PINK); d5.text = alertN.toString()
        val (c6, d6) = ui.stat(Ic.BATTERY, "Battery", Ui.ACC); d6.text = if (m.state == ObdManager.State.CONNECTED) ui.f(m.batteryV, 1, " V") else "--"
        fuelTv = d2; rangeTv = d3; battTv = d6
        c1.setOnClickListener { a.show("Health") }; c4.setOnClickListener { a.show("Maint") }; c5.setOnClickListener { a.show("Alerts") }; c6.setOnClickListener { a.show("Battery") }
        box.addView(ui.row(c1, c2, c3), ui.lp(2)); box.addView(ui.row(c4, c5, c6), ui.lp(8))

        // last drive with map
        val last = trips.firstOrNull() ?: Db.trips(v.id, 0, 1).firstOrNull()
        box.addView(ui.section("Last drive", Ic.ROUTE))
        if (last == null) box.addView(ui.iconCard(Ic.ROUTE, Ui.ACC, "No drives yet", "Trips are recorded automatically"))
        else {
            val map = TileMapView(a, true)
            map.lazyLoader = { mv -> Geo.route(last.id) { r -> if (r != null) mv.setRoute(r.pts, r.speeds) else mv.post { mv.visibility = View.GONE } } }
            val sTv = ui.tv("…", 13f, Ui.WHITE); val eTv = ui.tv("…", 13f, Ui.WHITE)
            box.addView(LinearLayout(a).apply {
                orientation = LinearLayout.VERTICAL
                background = ui.rounded(Ui.CARD, 20); setPadding(ui.dp(12), ui.dp(12), ui.dp(12), ui.dp(12))
                addView(map, LinearLayout.LayoutParams(Ui.MATCH, ui.dp(150)))
                addView(LinearLayout(a).apply {
                    gravity = Gravity.BOTTOM
                    addView(ui.tv("%.2f".format(last.distanceKm), 26f, Ui.ACC, true))
                    addView(ui.tv(" " + Units.distLabel, 16f, Ui.DIM, true), LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { bottomMargin = ui.dp(2) })
                    addView(View(a), LinearLayout.LayoutParams(0, 1, 1f))
                    addView(ui.tv(ui.date(last.start, "EEE dd MMM · HH:mm") + " · ${(last.durationS / 60).toInt()} min", 12.5f, Ui.DIM))
                }, ui.lp(10))
                addView(ui.row(
                    LinearLayout(a).apply { gravity = Gravity.CENTER_VERTICAL
                        addView(ui.iconView(Ic.FLAG, Ui.ACC, 16), LinearLayout.LayoutParams(ui.dp(16), ui.dp(16)).apply { rightMargin = ui.dp(6) }); addView(sTv) },
                    LinearLayout(a).apply { gravity = Gravity.CENTER_VERTICAL
                        addView(ui.iconView(Ic.FLAG, Ui.BAD, 16), LinearLayout.LayoutParams(ui.dp(16), ui.dp(16)).apply { rightMargin = ui.dp(6) }); addView(eTv) }
                ), ui.lp(6))
                setOnClickListener { a.selectedTripId = last.id; a.show("TripDetail") }
                ui.pressAnim(this)
            }, ui.lp(2))
            Geo.endpoints(last.id) { ep ->
                if (my != gen) return@endpoints
                if (ep == null) { sTv.text = "No GPS"; eTv.text = "No GPS"; return@endpoints }
                Geo.name(a, ep.first.first, ep.first.second) { sTv.text = it }
                Geo.name(a, ep.second.first, ep.second.second) { eTv.text = it }
            }
        }

        // quick actions
        box.addView(ui.section("Quick actions", Ic.GRID))
        box.addView(ui.grid(
            ui.menuTile(Ic.CHART, "Live data", Ui.ACC) { a.show("Live") },
            ui.menuTile(Ic.GAUGE, "Drive mode", Ui.CYAN) { a.show("Car") },
            ui.menuTile(Ic.FUEL, "Add fill-up", Ui.ORANGE) { a.selectedFuelId = 0L; a.show("FuelAdd") }
        ), ui.lp(8))
        box.addView(ui.grid(
            ui.menuTile(Ic.PULSE, "Diagnose", Ui.PINK) { a.show("Diag") },
            ui.menuTile(Ic.PIN, "Parking", Ui.VIOLET) { openParking() },
            ui.menuTile(Ic.SHIELD, "Car health", Ui.GOOD) { a.show("Health") }
        ), ui.lp(10))
        box.addView(ui.grid(
            HazardQuick.entryTile(a, "Report hazard") { HazardQuick.show(a) },
            ui.menuTile(Ic.VOICE, "Voice report", Ui.CYAN) { VoiceCmd.listen(a) }
        ), ui.lp(10))
        box.addView(ui.grid(
            ui.menuTile(Ic.SCAN, "ADAS", Ui.VIOLET) { a.show("Signs") },
            ui.menuTile(Ic.ROUTE, "Road assistant", Ui.GOOD) { a.show("Road") }
        ), ui.lp(10))
        box.addView(ui.grid(
            ui.menuTile(Ic.WARN, "Taught signs", Ui.ORANGE) { a.show("Signs") }
        ), ui.lp(10))
        box.addView(ui.hint("${AppInfo.NAME} v${AppInfo.VERSION}\nSoftware developed by ${AppInfo.DEVELOPER}", 12f).apply { gravity = Gravity.CENTER }, ui.lp(22))
    }

    private fun nearbyHeader(text: String, bold: String = "") = LinearLayout(a).apply {
        gravity = Gravity.CENTER_VERTICAL
        addView(ui.iconView(Ic.FUEL, Ui.VIOLET, 22), LinearLayout.LayoutParams(ui.dp(22), ui.dp(22)).apply { rightMargin = ui.dp(10) })
        if (bold.isNotEmpty()) addView(ui.tv(bold, 16f, Ui.WHITE, true).apply { setPadding(0, 0, ui.dp(6), 0) })
        addView(ui.tv(text, 16f, Ui.WHITE))
    }

    private fun loadNearby(near: LinearLayout) {
        near.removeAllViews()
        near.addView(nearbyHeader("Petrol stations nearby"))
        val here = Loc.here(a, false)
        if (here == null) { near.addView(ui.tv("Turn on location to find petrol stations near you.", 12.5f, Ui.DIM), ui.lp(6)); return }
        near.addView(ui.tv("Searching…", 12.5f, Ui.DIM), ui.lp(6))
        Stations.find(here.first, here.second) { list ->
            if (!near.isAttachedToWindow) return@find
            near.removeAllViews()
            if (list.isEmpty()) { near.addView(nearbyHeader("No petrol stations found nearby")); return@find }
            near.addView(nearbyHeader("Nearby petrol stations", list.size.toString()))
            val row = LinearLayout(a).apply { setPadding(0, ui.dp(10), 0, 0) }
            for (st in list) {
                val circle = android.widget.FrameLayout(a).apply {
                    background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(Color.WHITE) }
                    addView(ui.iconView(Ic.FUEL, Color.parseColor("#6B4FD6"), 26), FrameLayout.LayoutParams(ui.dp(26), ui.dp(26), Gravity.CENTER))
                }
                val info = ui.vbox().apply {
                    addView(ui.tv(st.name, 14f, Ui.WHITE, true).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END; maxWidth = ui.dp(110) })
                    addView(ui.tv(st.price?.let { "${Prefs.currency}%.2f/%s".format(java.util.Locale.US, it, ObdManager.vehicle.spec.unit) } ?: "—", 13f, if (st.price != null) Ui.GOOD else Ui.DIM, st.price != null))
                    addView(ui.tv(ui.dist(st.dist / 1000.0, 1), 12.5f, Ui.DIM))
                }
                val item = LinearLayout(a).apply {
                    orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL
                    addView(LinearLayout(a).apply {
                        gravity = Gravity.CENTER_VERTICAL
                        addView(circle, LinearLayout.LayoutParams(ui.dp(52), ui.dp(52)).apply { rightMargin = ui.dp(10) })
                        addView(info)
                    })
                    addView(ui.tv(if (st.price == null) "NEARBY" else if (st.exact) "PAID HERE LAST" else "YOUR LAST FILL-UP", 10.5f, Ui.DIM).apply { setPadding(0, ui.dp(4), 0, 0) })
                    setOnClickListener {
                        try { a.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse("geo:${st.lat},${st.lon}?q=${st.lat},${st.lon}(${android.net.Uri.encode(st.name)})"))) } catch (_: Exception) {}
                    }
                }
                row.addView(item, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { rightMargin = ui.dp(22) })
            }
            near.addView(android.widget.HorizontalScrollView(a).apply { isHorizontalScrollBarEnabled = false; addView(row) })
        }
    }
}

/* ============================ Driving replay ============================ */

@SuppressLint("SetTextI18n")
class TripReplayPage(a: MainActivity) : Page(a) {
    override val parent = "TripDetail"
    private lateinit var box: LinearLayout
    private val h = android.os.Handler(android.os.Looper.getMainLooper())
    private var playing = false
    private var frac = 0f
    private var pts: List<TrackPoint> = emptyList()
    private lateinit var map: TileMapView
    private lateinit var seek: android.widget.SeekBar
    private lateinit var timeTv: TextView
    private lateinit var playBtn: TextView
    private lateinit var speedTv: TextView
    private lateinit var tiltTv: TextView
    private lateinit var limitSign: LimitSign
    private lateinit var graph: ReplayGraph
    private lateinit var content: LinearLayout
    private lateinit var chipRow: LinearLayout
    private lateinit var tabGraph: TextView
    private lateinit var tabText: TextView
    private var tripMs = 60_000f
    private var sigs: List<ReplaySig> = emptyList()
    private var shown: List<ReplaySig> = emptyList()
    private var focus = 0
    private var textMode = false
    private var lastPanel = -1
    private val speeds = listOf(1, 3, 7, 9, 11)

    private val tick = object : Runnable {
        override fun run() {
            if (!playing) return
            if (a.current != "TripReplay") { playing = false; return }
            frac += 60f * Prefs.replaySpeed / tripMs
            if (frac >= 1f) { frac = 1f; playing = false; playBtn.text = "▶" }
            apply(); if (playing) h.postDelayed(this, 60)
        }
    }

    override fun build(): View { box = ui.col(); return ui.scroll(box) }

    /** Tap on the sign: pick the real limit of the road at this replay position; saved in the database for every trip. */
    /** The part of the drive that is one road: continuous points on the same heading, back and forward from point [i]. */
    private fun stretch(i: Int): List<TrackPoint> {
        fun brg(p: TrackPoint, q: TrackPoint): Double {
            val dy = (q.lat!! - p.lat!!); val dx = (q.lon!! - p.lon!!) * Math.cos(Math.toRadians(p.lat))
            return Math.toDegrees(Math.atan2(dx, dy))
        }
        fun diff(x: Double, y: Double) = Math.abs(((x - y + 540.0) % 360.0) - 180.0)
        fun ok(p: TrackPoint, q: TrackPoint) = p.lat != null && p.lon != null && q.lat != null && q.lon != null &&
            Loc.dist(p.lat, p.lon, q.lat, q.lon) * 1000 < 400 && Math.abs(q.t - p.t) < 90_000
        var ref: Double? = null
        for (k in listOf(i + 1, i - 1)) if (k in pts.indices && ok(pts[i], pts[k]) && Loc.dist(pts[i].lat!!, pts[i].lon!!, pts[k].lat!!, pts[k].lon!!) * 1000 > 3) { ref = if (k > i) brg(pts[i], pts[k]) else brg(pts[k], pts[i]); break }
        val out = ArrayList<TrackPoint>(); out += pts[i]
        for (dir in intArrayOf(1, -1)) {
            var k = i + dir
            while (k in pts.indices && ok(pts[k - dir], pts[k])) {
                val d = Loc.dist(pts[k - dir].lat!!, pts[k - dir].lon!!, pts[k].lat!!, pts[k].lon!!) * 1000
                if (d > 3 && ref != null) { val b = if (dir > 0) brg(pts[k - 1], pts[k]) else brg(pts[k], pts[k + 1]); if (diff(b, ref) > 35) break }
                out += pts[k]; k += dir
            }
        }
        return out
    }

    private fun correctLimit() {
        if (pts.isEmpty()) return
        playing = false; playBtn.text = "▶"
        val i = index()
        val p = pts[i]
        val la = p.lat ?: return; val lo = p.lon ?: return
        // one road, one limit: the saved-map road (and its continuation) if known, plus every point of this straight stretch of the drive
        val way = if (p.wid != 0L) p.wid else RoadAssist.wayNear(la, lo, 90.0)
        val span = stretch(i).map { it.lat!! to it.lon!! }
        val cur = RoadData.effectiveAt(way, p.lim, p.lat, p.lon)
        val opts = listOf(20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120)
        val items = opts.map { Units.sStr(it.toDouble()) }.toMutableList()
        val mine = (way != 0L && RoadData.fix(way) != null) || RoadData.segFix(la, lo) != null
        if (mine) items.add("Remove my correction")
        android.app.AlertDialog.Builder(a).setTitle("Real speed limit here" + (cur?.let { " (now ${Units.sStr(it.toDouble())})" } ?: "")).setItems(items.toTypedArray()) { _, k ->
            val tag = "span:" + System.currentTimeMillis()
            if (k < opts.size) {
                if (way != 0L) RoadData.setFix(way, opts[k], "", la, lo)
                RoadData.setSpan(span, opts[k], tag)
                ui.toast("Saved – ${Units.sStr(opts[k].toDouble())} for this whole road")
            } else {
                if (way != 0L) RoadData.setFix(way, null, "", la, lo)
                RoadData.setSpan(span, null, tag)
                ui.toast("Correction removed")
            }
            RoadAssist.reloadUserData()
            refreshLimits(); lastPanel = -1; apply()
        }.show()
    }

    /** Gives the map the speed limit at every point of the drive (grey where none is set). */
    private fun refreshLimits() {
        if (!::map.isInitialized || pts.isEmpty()) return
        map.setLimits(pts.map { RoadData.effectiveAt(it.wid, it.lim, it.lat, it.lon)?.takeIf { v -> v > 0 } })
    }

    private fun index() = (frac * (pts.size - 1)).toInt().coerceIn(0, pts.size - 1)

    private fun apply() {
        if (pts.isEmpty()) return
        val i = index()
        map.setProgress(frac)
        timeTv.text = ui.date(pts[i].t, "HH:mm:ss")
        limitSign.set(RoadData.effectiveAt(pts[i].wid, pts[i].lim, pts[i].lat, pts[i].lon), pts[i].speed)
        seek.progress = (frac * 1000).toInt()
        if (i != lastPanel) { lastPanel = i; updatePanel() }
    }

    /** Lines (graph) or values (text) of the chosen readings at the current replay position. */
    private fun updatePanel() {
        if (shown.isEmpty() || pts.isEmpty()) return
        val imp = Prefs.replayImperial
        if (!textMode) {
            graph.set(shown.mapIndexed { k, sg ->
                val vals = DoubleArray(pts.size) { i -> sg.get(pts[i]) ?: Double.NaN }
                val ok = vals.filter { !it.isNaN() }
                ReplayGraph.Line(sg.name, sg.unit, sg.decimals, ReplaySigs.COLORS[k % ReplaySigs.COLORS.size], vals, ok.minOrNull() ?: 0.0, ok.maxOrNull() ?: 1.0)
            }, index(), focus, imp)
        } else {
            content.removeAllViews()
            for ((k, sg) in shown.withIndex()) {
                val v = sg.get(pts[index()])
                val txt = if (v == null) "-" else ReplaySigs.conv(v, sg.unit, imp).let { (cv, u) -> ReplaySigs.fmt(cv, sg.decimals) + (if (u.isNotEmpty()) " $u" else "") }
                content.addView(LinearLayout(a).apply {
                    setPadding(0, ui.dp(7), 0, ui.dp(7))
                    addView(ui.tv(sg.name, 14f, ReplaySigs.COLORS[k % ReplaySigs.COLORS.size]), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                    addView(ui.tv(txt, 15f, Ui.WHITE, true))
                })
            }
        }
    }

    private fun chips() {
        chipRow.removeAllViews()
        chipRow.addView(ui.tv("Select ▾", 13f, Ui.WHITE).apply {
            background = ui.rounded(Color.parseColor("#26323F"), 18); setPadding(ui.dp(14), ui.dp(7), ui.dp(14), ui.dp(7)); setOnClickListener { pickData() }
        }, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { rightMargin = ui.dp(8) })
        for ((k, sg) in shown.withIndex()) {
            val col = ReplaySigs.COLORS[k % ReplaySigs.COLORS.size]
            chipRow.addView(ui.tv("● ${sg.name}", 13f, Color.WHITE).apply {
                setTextColor(Color.WHITE)
                background = android.graphics.drawable.GradientDrawable().apply { cornerRadius = ui.dp(18).toFloat(); setColor(Color.parseColor("#1F2A38")); setStroke(ui.dp(if (k == focus) 2 else 1), if (k == focus) col else Color.parseColor("#33414F")) }
                setPadding(ui.dp(12), ui.dp(7), ui.dp(12), ui.dp(7)); maxLines = 1
                setOnClickListener { focus = k; chips(); lastPanel = -1; updatePanel() }
            }, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { rightMargin = ui.dp(8) })
        }
    }

    private fun rebuildPanel() {
        shown = ReplaySigs.selected(sigs); focus = focus.coerceIn(0, max0(shown.size - 1)); chips(); lastPanel = -1
        tabGraph.setTextColor(if (!textMode) Ui.ACC else Ui.DIM); tabText.setTextColor(if (textMode) Ui.ACC else Ui.DIM)
        content.removeAllViews()
        if (!textMode) content.addView(graph, LinearLayout.LayoutParams(Ui.MATCH, Ui.WRAP))
        updatePanel()
    }
    private fun max0(v: Int) = if (v < 0) 0 else v

    /** Full-screen "Data to display": search, request counts, tick boxes, change unit, Save. */
    private fun pickData() {
        val dlg = android.app.Dialog(a, android.R.style.Theme_Material_NoActionBar_Fullscreen)
        val chosen = LinkedHashSet(shown.map { it.key })
        val bg = Color.parseColor("#141B27")
        val root = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(bg); setPadding(ui.dp(14), ui.dp(30), ui.dp(14), ui.dp(12)) }
        val unitBtn = ui.tv("", 14f, Ui.ACC, true).apply { background = ui.rounded(Color.parseColor("#26323F"), 18); setPadding(ui.dp(14), ui.dp(8), ui.dp(14), ui.dp(8)) }
        fun unitText() { unitBtn.text = "change unit: " + if (Prefs.replayImperial) "mph · °F · psi" else "km/h · °C · kPa" }
        unitText()
        unitBtn.setOnClickListener { Prefs.replayImperial = !Prefs.replayImperial; unitText() }
        root.addView(LinearLayout(a).apply {
            gravity = android.view.Gravity.CENTER_VERTICAL
            addView(ui.tv("‹", 30f, Ui.WHITE).apply { setPadding(ui.dp(6), 0, ui.dp(14), 0); setOnClickListener { dlg.dismiss() } })
            addView(ui.tv("Data to display", 16f, Ui.WHITE, true), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            addView(unitBtn)
        })
        val search = ui.edit("Search", "")
        root.addView(search, ui.lp(10))
        val count = ui.tv("", 12f, Ui.DIM)
        root.addView(count, ui.lp(8))
        val list = ui.col()
        root.addView(android.widget.ScrollView(a).apply { addView(list) }, LinearLayout.LayoutParams(Ui.MATCH, 0, 1f))
        fun fill() {
            list.removeAllViews()
            val q = search.text.toString().trim().lowercase()
            count.text = "Selected ${chosen.size} of ${ReplaySigs.MAX} · sorted by most requests"
            for (sg in sigs.filter { q.isEmpty() || it.name.lowercase().contains(q) }) {
                val cb = android.widget.CheckBox(a).apply { isChecked = sg.key in chosen; isClickable = false; isFocusable = false }
                list.addView(LinearLayout(a).apply {
                    gravity = android.view.Gravity.CENTER_VERTICAL; setPadding(0, ui.dp(10), 0, ui.dp(10))
                    addView(ui.vbox().apply {
                        addView(ui.tv(sg.group, 12f, Ui.ACC)); addView(ui.tv(sg.name, 16f, Ui.WHITE)); addView(ui.tv("Requests:${sg.count}", 12f, Ui.DIM))
                    }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                    addView(cb)
                    setOnClickListener {
                        if (sg.key in chosen) chosen.remove(sg.key) else if (chosen.size >= ReplaySigs.MAX) ui.toast("At most ${ReplaySigs.MAX} at a time") else chosen.add(sg.key)
                        cb.isChecked = sg.key in chosen; count.text = "Selected ${chosen.size} of ${ReplaySigs.MAX} · sorted by most requests"
                    }
                })
            }
        }
        search.addTextChangedListener(object : android.text.TextWatcher {
            override fun afterTextChanged(e: android.text.Editable?) { fill() }
            override fun beforeTextChanged(x: CharSequence?, s: Int, c: Int, a: Int) {}
            override fun onTextChanged(x: CharSequence?, s: Int, b: Int, c: Int) {}
        })
        fill()
        root.addView(ui.btn("Save", Ui.ACC) {
            Prefs.replaySel = chosen.joinToString(","); dlg.dismiss(); rebuildPanel()
        }, ui.lp(8))
        dlg.setContentView(root)
        dlg.setOnDismissListener { rebuildPanel() }
        dlg.show()
    }

    override fun onShow() {
        playing = false; frac = 0f; h.removeCallbacks(tick); lastPanel = -1; focus = 0
        box.removeAllViews()
        val t = Db.trip(a.selectedTripId) ?: run { box.addView(ui.tv("Trip not found.", 14f, Ui.DIM)); return }
        pts = Db.track(t.id).filter { it.lat != null && it.lon != null }
        box.addView(ui.tv(ui.date(t.start, "EEE/MMM/dd · HH:mm"), 20f, Ui.WHITE, true), ui.lp(4))
        if (pts.size < 2) { box.addView(ui.iconCard(Ic.ROUTE, Ui.WARN, "No GPS route", "Enable GPS in Settings to record routes"), ui.lp(12)); return }
        tripMs = (pts.last().t - pts.first().t).toFloat().coerceAtLeast(10_000f)
        sigs = ReplaySigs.build(pts)
        map = TileMapView(a)
        val evs = Db.events(t.id)
        map.setRoute(pts.map { it.lat!! to it.lon!! }, pts.map { it.speed }, emptyList(), "Dep.", "Arr.")
        // tap the map: the blue dot (and the whole replay) jumps to the nearest point of the drive
        map.onMapTap = { la, lo ->
            if (pts.size > 1) {
                val cos = Math.cos(Math.toRadians(la))
                var best = 0; var bd = Double.MAX_VALUE
                for ((k, p) in pts.withIndex()) {
                    val dy = ((p.lat ?: continue) - la); val dx = ((p.lon ?: continue) - lo) * cos
                    val d = dy * dy + dx * dx
                    if (d < bd) { bd = d; best = k }
                }
                playing = false; playBtn.text = "▶"
                frac = best.toFloat() / (pts.size - 1)
                apply()
            }
        }
        map.setPins(evs.filter { it.lat != null && it.lon != null }.map { Triple(it.lat!!, it.lon!!, Ui.eventName(it.type)) })
        map.setProgress(0f)
        refreshLimits()

        // map with the player on top of it
        timeTv = ui.tv("", 15f, Color.WHITE, true)
        playBtn = ui.tv("▶", 22f, Color.WHITE).apply { setPadding(ui.dp(4), 0, ui.dp(12), 0); setOnClickListener {
            if (playing) { playing = false; text = "▶" } else { if (frac >= 1f) frac = 0f; playing = true; text = "❚❚"; h.post(tick) }
        } }
        speedTv = ui.tv("${Prefs.replaySpeed} x", 15f, Color.WHITE, true).apply { setPadding(ui.dp(12), ui.dp(4), ui.dp(4), ui.dp(4)); setOnClickListener {
            val nx = speeds[(speeds.indexOf(Prefs.replaySpeed) + 1) % speeds.size]; Prefs.replaySpeed = nx; text = "$nx x"
        } }
        seek = android.widget.SeekBar(a).apply {
            max = 1000
            setOnSeekBarChangeListener(object : android.widget.SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(s: android.widget.SeekBar, p: Int, user: Boolean) { if (user) { frac = p / 1000f; apply() } }
                override fun onStartTrackingTouch(s: android.widget.SeekBar) {}
                override fun onStopTrackingTouch(s: android.widget.SeekBar) {}
            })
        }
        tiltTv = ui.tv("3D", 13f, Color.parseColor("#1B2430"), true).apply {
            background = ui.rounded(Color.WHITE, 12); gravity = Gravity.CENTER; setPadding(ui.dp(10), ui.dp(8), ui.dp(10), ui.dp(8))
            setOnClickListener { map.setTilt(!map.isTilt()); text = if (map.isTilt()) "2D" else "3D"; apply() }
        }
        val frame = android.widget.FrameLayout(a)
        frame.addView(map, android.widget.FrameLayout.LayoutParams(Ui.MATCH, Ui.MATCH))
        limitSign = LimitSign(a)
        limitSign.setOnClickListener { correctLimit() }
        frame.addView(limitSign, android.widget.FrameLayout.LayoutParams(Ui.WRAP, Ui.WRAP, Gravity.TOP or Gravity.END).apply { topMargin = ui.dp(10); rightMargin = ui.dp(10) })
        frame.addView(tiltTv, android.widget.FrameLayout.LayoutParams(Ui.WRAP, Ui.WRAP, Gravity.TOP or Gravity.START).apply { topMargin = ui.dp(12); leftMargin = ui.dp(12) })
        frame.addView(LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL; setBackgroundColor(Color.parseColor("#990F1623")); setPadding(ui.dp(14), ui.dp(8), ui.dp(14), ui.dp(6))
            addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL
                addView(playBtn); addView(timeTv, LinearLayout.LayoutParams(0, Ui.WRAP, 1f)); addView(speedTv)
            })
            addView(seek)
        }, android.widget.FrameLayout.LayoutParams(Ui.MATCH, Ui.WRAP, Gravity.BOTTOM))
        box.addView(frame, LinearLayout.LayoutParams(Ui.MATCH, ui.dp(440)).apply { topMargin = ui.dp(10) })

        // Drive Data panel
        val panel = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; background = ui.rounded(Color.parseColor("#141B27"), 20); setPadding(ui.dp(14), ui.dp(12), ui.dp(14), ui.dp(10)) }
        tabGraph = ui.tv("Graph", 14f, Ui.ACC, true).apply { setPadding(ui.dp(6), ui.dp(4), ui.dp(6), ui.dp(4)); setOnClickListener { textMode = false; rebuildPanel() } }
        tabText = ui.tv("Text", 14f, Ui.DIM, true).apply { setPadding(ui.dp(6), ui.dp(4), ui.dp(6), ui.dp(4)); setOnClickListener { textMode = true; rebuildPanel() } }
        panel.addView(LinearLayout(a).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(ui.tv("Drive Data", 18f, Ui.WHITE, true), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            addView(tabGraph); addView(ui.tv("|", 14f, Ui.DIM)); addView(tabText)
        })
        chipRow = LinearLayout(a)
        panel.addView(android.widget.HorizontalScrollView(a).apply { isHorizontalScrollBarEnabled = false; addView(chipRow) }, ui.lp(10))
        graph = ReplayGraph(a)
        graph.onSeek = { i -> if (pts.size > 1) { playing = false; playBtn.text = "▶"; frac = i.toFloat() / (pts.size - 1); apply() } }
        content = ui.col()
        panel.addView(content, ui.lp(6))
        box.addView(panel, ui.lp(10))
        textMode = false
        rebuildPanel()

        box.addView(LinearLayout(a).apply {
            gravity = android.view.Gravity.CENTER
            for ((c, l) in listOf(Ui.speedColor3(0.0) to "Below " + Units.sStr(50.0), Ui.speedColor3(60.0) to "%.0f–%s".format(Units.spd(50.0), Units.sStr(80.0)), Ui.speedColor3(100.0) to "Above " + Units.sStr(80.0))) {
                addView(View(a).apply { background = android.graphics.drawable.GradientDrawable().apply { shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(c) } }, LinearLayout.LayoutParams(ui.dp(12), ui.dp(12)).apply { rightMargin = ui.dp(5) })
                addView(ui.tv(l, 11.5f, Ui.DIM), LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { rightMargin = ui.dp(14) })
            }
        }, ui.lp(8))
        box.addView(ui.section("Events on this drive (${evs.size})", Ic.FLAG))
        if (evs.isEmpty()) box.addView(ui.iconCard(Ic.CHECK, Ui.GOOD, "Smooth drive", "No over-speed, harsh braking or rapid acceleration events.", Ui.CARD), ui.lp(4))
        else {
            box.addView(ui.hint("Tap an event to jump to it in the replay. Large pins on the map mark them; tap a pin to see its name.", 11.5f), ui.lp(2))
            for (e in evs) {
                val sc = Ui.speedColor3(e.speed)
                box.addView(ui.iconCard(Ui.eventIcon(e.type), sc, Ui.eventName(e.type),
                    "${ui.date(e.t, "HH:mm:ss")} · ${"%.0f".format(e.speed)} km/h · ${e.label.substringAfter(e.type).trim()}", Ui.CARD) {
                    if (pts.isNotEmpty()) {
                        val i = pts.indexOfFirst { it.t >= e.t }.let { if (it < 0) pts.size - 1 else it }
                        frac = i.toFloat() / (pts.size - 1).coerceAtLeast(1); playing = false; playBtn.text = "▶"; apply()
                    }
                }, ui.lp(4))
            }
        }
        apply()
    }
}
