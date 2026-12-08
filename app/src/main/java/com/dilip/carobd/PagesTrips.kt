package com.dilip.carobd

import android.os.Build

import android.app.AlertDialog
import android.graphics.Color
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import java.util.Calendar
import java.util.Date
import java.util.Locale

/* ============================ Place names (reverse geocoding, cached) ============================ */

object Geo {
    private val cache = java.util.concurrent.ConcurrentHashMap<String, String>()
    private val ends = java.util.concurrent.ConcurrentHashMap<Long, Pair<Pair<Double, Double>, Pair<Double, Double>>>()
    private val ex = java.util.concurrent.Executors.newFixedThreadPool(2)
    private val main = android.os.Handler(android.os.Looper.getMainLooper())

    /** First and last GPS point of a trip (computed off the UI thread). */
    fun endpoints(tripId: Long, cb: (Pair<Pair<Double, Double>, Pair<Double, Double>>?) -> Unit) {
        ends[tripId]?.let { cb(it); return }
        ex.execute {
            val g = try { Db.track(tripId).filter { it.lat != null && it.lon != null } } catch (_: Exception) { emptyList() }
            val r = if (g.size >= 2) (g.first().lat!! to g.first().lon!!) to (g.last().lat!! to g.last().lon!!) else null
            if (r != null) ends[tripId] = r
            main.post { cb(r) }
        }
    }

    fun endsCached(id: Long) = ends[id]

    class Route(val pts: List<Pair<Double, Double>>, val speeds: List<Double>, val tp: List<TrackPoint> = emptyList()) {
        /** Speed limit on every point (grey where none is set), same rule as the driving replay. */
        fun limits(): List<Int?> = tp.map { RoadData.effectiveAt(it.wid, it.lim, it.lat, it.lon)?.takeIf { v -> v > 0 } }
    }
    private val routes = java.util.concurrent.ConcurrentHashMap<Long, Route>()

    /** GPS route of a trip (loaded off the UI thread, cached). */
    fun route(tripId: Long, cb: (Route?) -> Unit) {
        routes[tripId]?.let { cb(it); return }
        ex.execute {
            val g = try { Db.track(tripId).filter { it.lat != null && it.lon != null } } catch (_: Exception) { emptyList() }
            val r = if (g.size >= 2) Route(g.map { it.lat!! to it.lon!! }, g.map { it.speed }, g) else null
            if (r != null) { routes[tripId] = r; ends[tripId] = r.pts.first() to r.pts.last() }
            main.post { cb(r) }
        }
    }

    /** Place name if it is already known (no lookup). */
    fun cached(ctx: android.content.Context, lat: Double, lon: Double): String? {
        val key = "%.3f,%.3f".format(Locale.US, lat, lon)
        return cache[key] ?: ctx.getSharedPreferences("geo_cache", android.content.Context.MODE_PRIVATE).getString(key, null)
    }

    fun name(ctx: android.content.Context, lat: Double, lon: Double, cb: (String) -> Unit) {
        val key = "%.3f,%.3f".format(Locale.US, lat, lon)
        cache[key]?.let { cb(it); return }
        val sp = ctx.getSharedPreferences("geo_cache", android.content.Context.MODE_PRIVATE)
        sp.getString(key, null)?.let { cache[key] = it; cb(it); return }
        ex.execute {
            val txt = try {
                val ad = android.location.Geocoder(ctx, Locale.getDefault()).getFromLocation(lat, lon, 1)?.firstOrNull()
                if (ad == null) null else listOfNotNull(
                    ad.thoroughfare ?: ad.featureName?.takeIf { f -> f.any { c -> c.isLetter() } },
                    ad.subLocality, ad.locality, ad.adminArea
                ).distinct().take(3).joinToString(", ").ifBlank { null }
            } catch (_: Exception) { null }
            val out = txt ?: "%.4f, %.4f".format(Locale.US, lat, lon)
            if (txt != null) { cache[key] = txt; sp.edit().putString(key, txt).apply() }
            main.post { cb(out) }
        }
    }
}

/* ============================ Driving log ============================ */

class TripsPage(a: MainActivity) : Page(a) {
    private lateinit var cur: TextView
    private lateinit var hist: LinearLayout
    private lateinit var chips: LinearLayout
    private lateinit var noteTv: TextView
    private lateinit var selBar: LinearLayout
    private var histSig = ""
    private var filter = Prefs.tripFilter
    private var query = TripQuery.load()
    private var search = ""
    private var selecting = false
    private val selected = LinkedHashSet<Long>()
    private val tools get() = TripListTools(a, ui)

    private fun circle(txt: String, on: Boolean, click: (View) -> Unit) = ui.tv(txt, 17f, if (on) Ui.ACC else Ui.WHITE, true).apply {
        gravity = android.view.Gravity.CENTER
        background = android.graphics.drawable.GradientDrawable().apply { shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(if (on) Ui.alpha(Ui.ACC, 50) else Color.parseColor("#1AFFFFFF")) }
        setOnClickListener { click(it) }; ui.pressAnim(this)
    }

    override fun build(): View {
        val c = ui.col()
        // toolbar: select, filter & sort, more
        c.addView(LinearLayout(a).apply {
            gravity = android.view.Gravity.END or android.view.Gravity.CENTER_VERTICAL
            val sz = ui.dp(40)
            addView(circle("✓", false) { selecting = !selecting; selected.clear(); noteTv.visibility = View.GONE; histSig = ""; refresh() }, LinearLayout.LayoutParams(sz, sz).apply { rightMargin = ui.dp(8) })
            addView(circle("☰", false) { openFilter() }, LinearLayout.LayoutParams(sz, sz).apply { rightMargin = ui.dp(8) })
            addView(circle("⋯", false) { v ->
                val pm = android.widget.PopupMenu(a, v)
                pm.menu.add(0, 1, 0, "Merge Trips"); pm.menu.add(0, 2, 1, "Import GPX"); pm.menu.add(0, 3, 2, "Export"); pm.menu.add(0, 4, 3, "Add Trip Manually")
                pm.setOnMenuItemClickListener {
                    when (it.itemId) {
                        1 -> { selecting = true; selected.clear(); note("Select two or more trips, then tap Merge."); histSig = ""; refresh() }
                        2 -> tools.pickGpx()
                        3 -> exportAll()
                        4 -> manualTrip()
                    }; true
                }
                pm.show()
            }, LinearLayout.LayoutParams(sz, sz))
        }, ui.lp(2))
        // search
        val se = ui.edit("Search by name, city, date, note, tag...", "").apply {
            addTextChangedListener(object : android.text.TextWatcher {
                override fun afterTextChanged(s: android.text.Editable?) { search = s.toString(); histSig = ""; refresh() }
                override fun beforeTextChanged(s: CharSequence?, x: Int, y: Int, z: Int) {}
                override fun onTextChanged(s: CharSequence?, x: Int, y: Int, z: Int) {}
            })
        }
        c.addView(se, ui.lp(8))
        chips = LinearLayout(a)
        c.addView(android.widget.HorizontalScrollView(a).apply { isHorizontalScrollBarEnabled = false; addView(chips) }, ui.lp(8))
        noteTv = ui.tv("", 12.5f, Ui.ACC).apply { visibility = View.GONE }
        c.addView(noteTv, ui.lp(6))
        selBar = LinearLayout(a).apply {
            visibility = View.GONE
            addView(ui.btn("Merge") { doMerge() }); addView(ui.btn("Favorite", Ui.ORANGE) { favSel() }); addView(ui.btn("Delete", Ui.BAD) { delSel() })
        }
        c.addView(selBar, ui.lp(8))
        cur = ui.card("", 13f).apply { visibility = View.GONE; setOnClickListener { } }
        c.addView(cur, ui.lp(8))
        c.addView(ui.row(
            ui.btn("Start", Ui.GOOD) { ObdManager.stopTrip(); ObdManager.startTrip(); histSig = "" },
            ui.btn("Stop", Ui.BAD) { ObdManager.stopTrip(); histSig = "" }
        ), ui.lp(8))
        hist = ui.vbox()
        c.addView(hist)
        val sv = ui.scroll(c)
        fun fab(ic: Ic, size: Int, bg: Int, fg: Int, onClick: () -> Unit) = ImageView(a).apply {
            setImageDrawable(ui.icon(ic, fg, size / 2)); scaleType = ImageView.ScaleType.CENTER
            background = android.graphics.drawable.GradientDrawable().apply { shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(bg) }
            elevation = ui.dp(6).toFloat(); setOnClickListener { onClick() }
        }
        val up = fab(Ic.CHEV, 44, Color.parseColor("#2A3441"), Ui.WHITE) { sv.smoothScrollTo(0, 0) }.apply { rotation = -90f }
        val add = fab(Ic.PLUS, 56, Ui.ACC, Ui.WHITE) { manualTrip() }
        val fabs = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL; gravity = android.view.Gravity.CENTER_HORIZONTAL
            addView(up, LinearLayout.LayoutParams(ui.dp(44), ui.dp(44)).apply { bottomMargin = ui.dp(12) })
            addView(add, LinearLayout.LayoutParams(ui.dp(56), ui.dp(56)))
        }
        return FrameLayout(a).apply {
            addView(sv, FrameLayout.LayoutParams(Ui.MATCH, Ui.MATCH))
            addView(fabs, FrameLayout.LayoutParams(Ui.WRAP, Ui.WRAP, android.view.Gravity.END or android.view.Gravity.BOTTOM).apply { rightMargin = ui.dp(18); bottomMargin = ui.dp(104) })
        }
    }

    private fun note(s: String) { noteTv.text = s; noteTv.visibility = View.VISIBLE }

    private fun openFilter() {
        val allTags = Db.trips(ObdManager.vehicle.id, 0, 2000).flatMap { it.tags.split(',') }.map { it.trim() }.filter { it.isNotEmpty() }.distinct().sorted()
        tools.filterDialog(query, filter, { filter = it; Prefs.tripFilter = it }, allTags) { histSig = ""; refresh() }
    }

    /** Called from MainActivity with the chosen GPX file. */
    fun gpxPicked(uri: android.net.Uri?) {
        note(if (tools.importGpx(uri)) "GPX imported as a new trip." else "That file has no usable route.")
        histSig = ""; refresh()
    }

    private fun doMerge() {
        if (selected.size < 2) { ui.toast("Select two or more trips"); return }
        AlertDialog.Builder(a).setTitle("Merge ${selected.size} trips?").setMessage("They become one drive with the routes joined. The originals are removed.")
            .setPositiveButton("Merge") { _, _ -> tools.merge(selected.toSet()); selected.clear(); selecting = false; note("Trips merged."); histSig = ""; refresh() }
            .setNegativeButton("Cancel", null).show()
    }
    private fun favSel() { for (id in selected) Db.trip(id)?.let { it.fav = !it.fav; Db.updateTrip(it) }; selected.clear(); selecting = false; histSig = ""; refresh() }
    private fun delSel() {
        if (selected.isEmpty()) return
        AlertDialog.Builder(a).setTitle("Delete ${selected.size} trips?").setMessage("They will be removed with their routes.")
            .setPositiveButton("Delete") { _, _ -> for (id in selected) Db.deleteTrip(id); selected.clear(); selecting = false; TripMetrics.clear(); histSig = ""; refresh() }
            .setNegativeButton("Cancel", null).show()
    }

    private fun manualTrip() {
        val v = ObdManager.vehicle
        val now = System.currentTimeMillis()
        val date = ui.edit("Date (yyyy-MM-dd)", ui.date(now, "yyyy-MM-dd"))
        val time = ui.edit("Start time (HH:mm)", ui.date(now, "HH:mm"))
        val dist = ui.edit("Distance (km)", "", true)
        val dur = ui.edit("Duration (minutes)", "", true)
        val l = ui.vbox().apply {
            setPadding(ui.dp(20), ui.dp(8), ui.dp(20), 0)
            addView(date); addView(time); addView(dist); addView(dur)
        }
        AlertDialog.Builder(a).setTitle("Add a drive manually").setView(l)
            .setPositiveButton("Save") { _, _ ->
                val km = dist.text.toString().toDoubleOrNull(); val mins = dur.text.toString().toDoubleOrNull() ?: 0.0
                val st = try { java.text.SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US).parse(date.text.toString() + " " + time.text.toString())?.time } catch (_: Exception) { null }
                if (km == null || km <= 0 || st == null) { ui.toast("Enter a valid date, time and distance"); return@setPositiveButton }
                val t = Trip(st, v.id).apply {
                    end = st + (mins * 60_000).toLong(); distanceKm = km; movingS = mins * 60.0; odoStart = v.odoKm
                    fuelPrice = v.fuelPrice; co2PerUnit = v.spec.co2PerUnit
                    val e = ObdManager.longTermKmpl(); if (e != null && e > 0) fuel = km / e
                }
                Db.insertTrip(t); histSig = ""; refresh(); ui.toast("Drive added")
            }.setNegativeButton("Cancel", null).show()
    }

    override fun onShow() { histSig = "" }

    private fun tag(score: Int) = when { score >= 85 -> "Smooth" to Ui.GOOD; score >= 65 -> "Normal" to Ui.ACC; else -> "Aggressive" to Ui.BAD }


    private fun chip(ic: String, text: String) = ui.tv("$ic  $text", 11.5f, Ui.ACC, true).apply {
        background = ui.rounded(Ui.alpha(Ui.ACC, 40), 8); setPadding(ui.dp(9), ui.dp(5), ui.dp(9), ui.dp(5))
        layoutParams = LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { rightMargin = ui.dp(8) }
    }

    private fun daySt(v: String, cap: String) = ui.vbox().apply { addView(ui.tv(v, 18f, Ui.WHITE, true)); addView(ui.tv(cap, 9.5f, Ui.DIM, true)) }

    override fun refresh() {
        val m = ObdManager
        val t = m.engine.current
        if (t == null) cur.visibility = View.GONE else {
            cur.visibility = View.VISIBLE
            cur.text = "● Recording   ${ui.dist(t.distanceKm, 2)} · ${ui.hms(t.durationS)} · ${ui.econ(t.kmpl)}\n" +
                    "${ui.vol(t.fuel, 2)} · ${ui.money(t.cost)} · max ${ui.spd(t.maxSpeed, 0)} · score ${t.score}"
        }
        selBar.visibility = if (selecting) View.VISIBLE else View.GONE
        val vid = if (query.vehicle != 0L) query.vehicle else m.vehicle.id
        val (since, until) = TripFilter.range(filter, vid)
        val base = Db.trips(vid, since, 2000).filter { it.start < until }
        val trips = query.apply(a, base, search)
        val s = filter.toString() + ":" + base.size + ":" + (base.firstOrNull()?.id ?: 0) + ":" + search + ":" + selecting + ":" + selected.size + ":" + query.sort + query.activeCount + ":" + vid + ":" + (base.firstOrNull()?.name ?: "") + base.count { it.fav } + trips.size
        if (s == histSig) return
        histSig = s
        chips.removeAllViews()
        chips.addView(chip("↕", TripQuery.SORTS[query.sort])); chips.addView(chip("◷", TripFilter.names[filter.coerceIn(0, TripFilter.names.size - 1)]))
        if (query.favOnly) chips.addView(chip("★", "Favorites"))
        if (query.tags.isNotEmpty()) chips.addView(chip("#", query.tags.joinToString(" ")))
        if (query.moreCount > 0) chips.addView(chip("⚙", "More filters"))
        hist.removeAllViews()
        if (trips.isEmpty()) {
            hist.addView(ui.iconCard(Ic.ROUTE, Ui.ACC, if (base.isEmpty()) "No drives yet" else "No trips match", if (base.isEmpty()) "Trips are saved automatically" else "Change the search, period or filters"), ui.lp(14)); return
        }
        val perDay = trips.groupBy { ui.date(it.start, "EEE/MMM/dd") }
        var day = ""
        for (tr in trips) {
            val d = ui.date(tr.start, "EEE/MMM/dd")
            if (d != day) {
                day = d
                val g = perDay[d].orEmpty()
                hist.addView(ui.tv(d, 20f, Ui.WHITE, true), ui.lp(16))
                hist.addView(ui.row(daySt("%.1f %s".format(Units.km(g.sumOf { it.distanceKm }), Units.distLabel), "DISTANCE"), daySt("${(g.sumOf { it.durationS } / 60).toInt()}m", "DURATION"), daySt("%.0f %s".format(Units.spd(g.maxOf { it.maxSpeed }), Units.spdLabel), "TOP SPEED")), ui.lp(6))
                hist.addView(ui.tv("${g.size} trip${if (g.size == 1) "" else "s"}", 10.5f, Ui.ACC, true).apply { gravity = android.view.Gravity.CENTER }, ui.lp(6))
            }
            val startTv = ui.tv("…", 12.5f, Ui.DIM).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END }
            val endTv = ui.tv("…", 12.5f, Ui.DIM).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END }
            fun place(col: Int, tv: TextView) = LinearLayout(a).apply {
                gravity = android.view.Gravity.CENTER_VERTICAL
                addView(View(a).apply { background = ui.rounded(col, 20) }, LinearLayout.LayoutParams(ui.dp(7), ui.dp(7)).apply { rightMargin = ui.dp(8) })
                addView(tv, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            }
            fun stat(v: String, cap: String) = ui.vbox().apply { addView(ui.tv(v, 20f, Ui.WHITE, true)); addView(ui.tv(cap, 9.5f, Ui.DIM, true)) }
            fun glass(txt: String, click: () -> Unit) = ui.tv(txt, 15f, Ui.WHITE, true).apply {
                gravity = android.view.Gravity.CENTER
                background = android.graphics.drawable.GradientDrawable().apply { shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(Color.parseColor("#99222B36")) }
                setOnClickListener { click() }
            }
            val mapV = TileMapView(a, true).apply {
                lazyLoader = { mv -> Geo.route(tr.id) { r -> if (r != null) { mv.setRoute(r.pts, r.speeds); mv.setLimits(r.limits()) } else mv.post { mv.visibility = View.GONE } } }
            }
            val sel = tr.id in selected
            val mapFrame = FrameLayout(a).apply {
                addView(mapV, FrameLayout.LayoutParams(Ui.MATCH, Ui.MATCH))
                addView(ui.tv("◷ " + ui.date(tr.start, "h:mm a") + " - " + ui.date(if (tr.end > 0) tr.end else tr.start, "h:mm a"), 11.5f, Ui.WHITE, true).apply {
                    background = ui.rounded(Color.parseColor("#99222B36"), 14); setPadding(ui.dp(9), ui.dp(5), ui.dp(9), ui.dp(5))
                }, FrameLayout.LayoutParams(Ui.WRAP, Ui.WRAP, android.view.Gravity.TOP or android.view.Gravity.START).apply { topMargin = ui.dp(8); leftMargin = ui.dp(8) })
                if (!selecting) {
                    addView(LinearLayout(a).apply {
                        addView(glass("⇪") { shareGpx(tr) }, LinearLayout.LayoutParams(ui.dp(34), ui.dp(34)).apply { rightMargin = ui.dp(8) })
                        addView(glass("▶") { a.selectedTripId = tr.id; a.show("TripReplay") }, LinearLayout.LayoutParams(ui.dp(34), ui.dp(34)))
                    }, FrameLayout.LayoutParams(Ui.WRAP, Ui.WRAP, android.view.Gravity.BOTTOM or android.view.Gravity.END).apply { bottomMargin = ui.dp(8); rightMargin = ui.dp(8) })
                } else {
                    addView(ui.tv(if (sel) "●" else "○", 24f, if (sel) Ui.ACC else Ui.WHITE, true), FrameLayout.LayoutParams(Ui.WRAP, Ui.WRAP, android.view.Gravity.TOP or android.view.Gravity.END).apply { topMargin = ui.dp(6); rightMargin = ui.dp(10) })
                }
            }
            val card = LinearLayout(a).apply {
                orientation = LinearLayout.VERTICAL
                background = ui.rounded(Ui.CARD, 20)
                setPadding(ui.dp(14), ui.dp(14), ui.dp(14), ui.dp(14))
                addView(mapFrame, LinearLayout.LayoutParams(Ui.MATCH, ui.dp(130)).apply { bottomMargin = ui.dp(10) })
                addView(ui.tv((if (tr.fav) "★ " else "") + (if (tr.name.isNotBlank()) tr.name else "Trip " + ui.date(tr.start, "dd MMM yy HH:mm")), 16f, Ui.WHITE, true).apply { maxLines = 1 })
                addView(place(Ui.GOOD, startTv), ui.lp(6)); addView(place(Ui.BAD, endTv), ui.lp(4))
                addView(ui.row(stat("%.1f %s".format(Units.km(tr.distanceKm), Units.distLabel), "DISTANCE"), stat("${(tr.durationS / 60).toInt()}m", "DURATION"), stat("%.0f %s".format(Units.spd(tr.maxSpeed), Units.spdLabel), "MAX")), ui.lp(8))
                setOnClickListener {
                    if (selecting) { if (!selected.add(tr.id)) selected.remove(tr.id); histSig = ""; refresh() }
                    else { a.selectedTripId = tr.id; a.show("TripDetail") }
                }
            }
            ui.pressAnim(card)
            if (selecting) hist.addView(card, ui.lp(8))
            else hist.addView(ui.swipeDelete(card, "Delete this drive?", "${ui.date(tr.start, "EEE dd MMM, HH:mm")} · ${"%.1f".format(tr.distanceKm)} km will be removed with its route.") {
                Db.deleteTrip(tr.id); TripMetrics.clear(); histSig = ""; refresh()
            }, ui.lp(8))
            Geo.endpoints(tr.id) { ep ->
                if (ep == null) { startTv.text = "No GPS"; endTv.text = "No GPS"; return@endpoints }
                Geo.name(a, ep.first.first, ep.first.second) { startTv.text = it }
                Geo.name(a, ep.second.first, ep.second.second) { endTv.text = it }
            }
        }
    }

    private fun shareGpx(t: Trip) {
        val g = Db.track(t.id).filter { it.lat != null && it.lon != null }
        if (g.size < 2) { ui.toast("No GPS route to share"); return }
        val s = g.first(); val e = g.last()
        val txt = "Drive ${ui.date(t.start, "EEE dd MMM yyyy")}\n${ui.date(t.start, "HH:mm")} → ${ui.date(if (t.end > 0) t.end else t.start, "HH:mm")} · " +
                "${ui.dist(t.distanceKm, 2)} · ${(t.durationS / 60).toInt()} min\n" +
                "https://www.google.com/maps/dir/?api=1&origin=${s.lat},${s.lon}&destination=${e.lat},${e.lon}\n— ${AppInfo.NAME}"
        a.startActivity(android.content.Intent.createChooser(android.content.Intent(android.content.Intent.ACTION_SEND).setType("text/plain").putExtra(android.content.Intent.EXTRA_TEXT, txt), "Share drive"))
    }

    private fun exportAll() {
        val v = ObdManager.vehicle
        val (since, until) = TripFilter.range(filter, v.id)
        val trips = Db.trips(v.id, since).filter { it.start < until }
        val sb = StringBuilder("start,end,duration_min,distance_km,fuel,economy_km_per_unit,cost,avg_kmh,moving_avg_kmh,max_kmh,max_rpm,idle_min,co2_kg,score,rapid_acc,hard_brake,sudden_brake,cornering,overspeed,overspeed_s,over_rev,best_0_100_s\n")
        for (t in trips) {
            sb.append(listOf(
                ui.date(t.start, "yyyy-MM-dd HH:mm"), ui.date(t.end, "yyyy-MM-dd HH:mm"), "%.1f".format(t.durationS / 60),
                "%.2f".format(t.distanceKm), "%.3f".format(t.fuel), t.kmpl?.let { "%.2f".format(it) } ?: "",
                "%.2f".format(t.cost), "%.1f".format(t.avgSpeed), "%.1f".format(t.movingAvgSpeed), "%.0f".format(t.maxSpeed),
                "%.0f".format(t.maxRpm), "%.1f".format(t.idleS / 60), "%.2f".format(t.co2Kg), t.score, t.rapidAcc,
                t.hardBrake, t.suddenBrake, t.corner, t.overspeed, "%.0f".format(t.overspeedS), t.overRev, "%.1f".format(t.best0100)
            ).joinToString(",")).append("\n")
        }
        val p = ReportFmt.exportCsvText(a, "carobd_trips_${stamp()}", "Drives", v.title + "  ·  " + TripFilter.names[filter.coerceIn(0, TripFilter.names.size - 1)], sb.toString())
        ui.toast(if (p != null) "Saved to $p" else "Export failed")
    }
}

/** Time filter for the drive list (same choices as the fuel-log style period menu). */
object TripFilter {
    val names = listOf("All time", "Year-To-Date", "Previous year", "This month", "Previous month", "Last 30 days", "Last 3 months",
        "Last 6 months", "Last 12 months", "Today", "Yesterday", "Since last fill-up")

    private fun dayStart(): Calendar = Calendar.getInstance().apply { set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0) }

    /** (from, until) in epoch ms. until is exclusive. */
    fun range(i: Int, vid: Long): Pair<Long, Long> {
        val now = System.currentTimeMillis(); val inf = Long.MAX_VALUE
        return when (i) {
            1 -> dayStart().apply { set(Calendar.DAY_OF_YEAR, 1) }.timeInMillis to inf
            2 -> { val s = dayStart().apply { set(Calendar.DAY_OF_YEAR, 1) }; val e = s.timeInMillis; s.add(Calendar.YEAR, -1); s.timeInMillis to e }
            3 -> dayStart().apply { set(Calendar.DAY_OF_MONTH, 1) }.timeInMillis to inf
            4 -> { val s = dayStart().apply { set(Calendar.DAY_OF_MONTH, 1) }; val e = s.timeInMillis; s.add(Calendar.MONTH, -1); s.timeInMillis to e }
            5 -> now - 30 * 86_400_000L to inf
            6 -> dayStart().apply { add(Calendar.MONTH, -3) }.timeInMillis to inf
            7 -> dayStart().apply { add(Calendar.MONTH, -6) }.timeInMillis to inf
            8 -> dayStart().apply { add(Calendar.MONTH, -12) }.timeInMillis to inf
            9 -> dayStart().timeInMillis to inf
            10 -> { val s = dayStart(); val e = s.timeInMillis; s.add(Calendar.DAY_OF_YEAR, -1); s.timeInMillis to e }
            11 -> (try { Db.fuelLogs(vid).firstOrNull()?.t } catch (_: Exception) { null } ?: 0L) to inf
            else -> 0L to inf
        }
    }

    fun describe(i: Int, from: Long, until: Long, n: Int): String {
        val f = java.text.SimpleDateFormat("dd MMM yyyy", Locale.getDefault())
        val span = when {
            i == 0 -> "All drives"
            i == 11 && from == 0L -> "No fill-up logged yet – showing all drives"
            until == Long.MAX_VALUE -> "${f.format(Date(from))} – now"
            else -> "${f.format(Date(from))} – ${f.format(Date(until - 1))}"
        }
        return "$span · $n drive${if (n == 1) "" else "s"}"
    }
}

/* ============================ Trip detail ============================ */

class TripDetailPage(a: MainActivity) : Page(a) {
    override val parent = "Trips"
    private lateinit var box: LinearLayout

    override fun build(): View {
        box = ui.col()
        return ui.scroll(box)
    }

    override fun onShow() {
        box.removeAllViews()
        val t = Db.trip(a.selectedTripId)
        if (t == null) {
            box.addView(ui.tv("Trip not found.", 14f, Ui.DIM)); return
        }
        val u = (Db.vehicle(t.vehicleId) ?: ObdManager.vehicle).spec.unit
        val track = Db.track(t.id)
        val events = Db.events(t.id)

        val tools = TripTools(a, ui)
        val gps0 = track.filter { it.lat != null && it.lon != null }
        // Page order follows the iPhone Trip details page (the master):
        //   title, photo, tags, note, route map, insights, statistics grid, Driving records, General data, Speed profile,
        //   Road speed limit vs actual, the analysis cards, Segments, Replay Route / View Route Map, Heart rate / Noise / Elevation,
        //   Export / manage, Delete drive.
        // title: the name (or the date), then a yellow star for a favourite and a small chart icon when the drive is left out of the statistics
        val titleTv = ui.tv(if (t.name.isNotBlank()) t.name else ui.date(t.start, "EEE/MMM/dd"), 28f, Ui.WHITE, true)
        if (t.fav || t.excluded) {
            val sp = android.text.SpannableStringBuilder(titleTv.text)
            if (t.fav) {
                sp.append(" ★")
                sp.setSpan(android.text.style.ForegroundColorSpan(Color.parseColor("#FFD60A")), sp.length - 1, sp.length, android.text.Spannable.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
            if (t.excluded) {
                val chartIc = ui.icon(Ic.CHART, Ui.DIM, 16).also { it.setBounds(0, 0, ui.dp(16), ui.dp(16)) }
                sp.append(" ")     // one placeholder character that the icon is drawn over
                sp.setSpan(android.text.style.ImageSpan(chartIc, android.text.style.ImageSpan.ALIGN_BASELINE), sp.length - 1, sp.length, android.text.Spannable.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
            titleTv.text = sp
        }
        box.addView(LinearLayout(a).apply {
            gravity = android.view.Gravity.CENTER_VERTICAL
            addView(titleTv, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            addView(tools.header(t, track, { onShow() }, { if (gps0.size > 1) share(t, gps0.first(), gps0.last()) else ui.toast("No GPS route to share") }))
        }, ui.lp(6))
        tools.info(box, t)

        val gpsTrack = track.filter { it.lat != null && it.lon != null }
        if (gpsTrack.size < 2) box.addView(ui.iconCard(Ic.ROUTE, Ui.WARN, "No GPS route", "Enable GPS in Settings to record the route of your drives"), ui.lp(6))
        else {
            val map = TileMapView(a)
            map.setRoute(gpsTrack.map { it.lat!! to it.lon!! }, gpsTrack.map { it.speed },
                events.filter { it.lat != null && it.lon != null }.map { Triple(it.lat!!, it.lon!!, Ui.eventColor(it.type)) },
                "Dep. " + ui.date(t.start, "HH:mm"), "Arr. " + ui.date(if (t.end > 0) t.end else t.start, "HH:mm"))
            map.setLimits(gpsTrack.map { RoadData.effectiveAt(it.wid, it.lim, it.lat, it.lon)?.takeIf { v -> v > 0 } })
            val fl = FrameLayout(a)
            fl.addView(map, FrameLayout.LayoutParams(Ui.MATCH, ui.dp(300)))
            fl.addView(ImageView(a).apply {
                setImageDrawable(ui.icon(Ic.SHARE, Ui.WHITE, 18)); scaleType = ImageView.ScaleType.CENTER
                background = android.graphics.drawable.GradientDrawable().apply { shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(Color.parseColor("#CC10161F")) }
                setOnClickListener { share(t, gpsTrack.first(), gpsTrack.last()) }
            }, FrameLayout.LayoutParams(ui.dp(40), ui.dp(40), android.view.Gravity.TOP or android.view.Gravity.END).apply { topMargin = ui.dp(10); rightMargin = ui.dp(10) })
            val mapMax = track.indices.maxByOrNull { track[it].speed }
            if (mapMax != null && track.size > 4 && track[mapMax].speed >= 1 && track[mapMax].lat != null && track[mapMax].lon != null) {
                map.maxPin = Triple(track[mapMax].lat!!, track[mapMax].lon!!, "▶ Max ${ui.spd(track[mapMax].speed, 0)}")
                map.onMaxTap = { a.selectedTripId = t.id; a.replayMaxIdx = mapMax; a.show("TripReplay") }
            }
            if (mapMax != null && track.size > 4 && track[mapMax].speed >= 1) fl.addView(LinearLayout(a).apply {
                gravity = android.view.Gravity.CENTER_VERTICAL
                background = ui.rounded(Color.parseColor("#D910161F"), 20); setPadding(ui.dp(12), ui.dp(8), ui.dp(12), ui.dp(8))
                addView(ui.tv("▶  Max ${ui.spd(track[mapMax].speed, 0)} · short replay", 12f, Ui.WHITE, true))
                setOnClickListener { a.selectedTripId = t.id; a.replayMaxIdx = mapMax; a.show("TripReplay") }
                ui.pressAnim(this)
            }, FrameLayout.LayoutParams(Ui.WRAP, Ui.WRAP, android.view.Gravity.TOP or android.view.Gravity.START).apply { topMargin = ui.dp(10); leftMargin = ui.dp(10) })
            fl.addView(LinearLayout(a).apply {
                gravity = android.view.Gravity.CENTER_VERTICAL
                background = ui.rounded(Color.parseColor("#E610161F"), 24); setPadding(ui.dp(16), ui.dp(10), ui.dp(12), ui.dp(10))
                addView(ui.tv("Want to see precise data?  ", 12.5f, Ui.WHITE))
                addView(ui.tv("Driving Replay", 12.5f, Ui.ACC, true))
                addView(ui.iconView(Ic.CHEV, Ui.ACC, 14))
                setOnClickListener { a.show("TripReplay") }
                ui.pressAnim(this)
            }, FrameLayout.LayoutParams(Ui.WRAP, Ui.WRAP, android.view.Gravity.BOTTOM or android.view.Gravity.CENTER_HORIZONTAL).apply { bottomMargin = ui.dp(16) })
            map.setOnClickListener { a.show("TripReplay") }
            box.addView(fl, ui.lp(6))
        }

        val an = TripAn(track, track.map { RoadData.effectiveAt(it.wid, it.lim, it.lat, it.lon)?.takeIf { v -> v > 0 } }, Prefs.speedMargin)
        val anUi = TripAnalysis(a, ui)
        // insights headline and the statistics grid come straight under the map; Segments, the route cards and the heart rate / noise / elevation cards follow the analysis cards further down
        if (track.size > 1) anUi.top(box, t, an)

        // driving record card
        val tagTxt = when { t.score >= 85 -> "Smooth" to Ui.GOOD; t.score >= 65 -> "Normal" to Ui.ACC; else -> "Aggressive" to Ui.BAD }
        val depTv = ui.tv("…", 14f, Ui.DIM); val arrTv = ui.tv("…", 14f, Ui.DIM)
        box.addView(LinearLayout(a).apply {
            gravity = android.view.Gravity.CENTER_VERTICAL
            setPadding(0, ui.dp(20), 0, ui.dp(8))
            addView(ui.badge(Ic.DOC, Ui.ACC, 28), LinearLayout.LayoutParams(ui.dp(28), ui.dp(28)).apply { rightMargin = ui.dp(10) })
            addView(ui.tv("Driving records", 16f, Ui.WHITE, true), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            addView(ui.tv("Edit ›", 15f, Ui.ACC, true).apply { setPadding(ui.dp(10), ui.dp(4), 0, ui.dp(4)); setOnClickListener { editTrip(t) } })
        })
        box.addView(LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            background = ui.rounded(Ui.CARD, 20); setPadding(ui.dp(16), ui.dp(14), ui.dp(16), ui.dp(10))
            addView(ui.chip(tagTxt.first, tagTxt.second, Ic.FLAG))
            addView(LinearLayout(a).apply {
                gravity = android.view.Gravity.TOP
                addView(ui.iconView(Ic.PIN, Ui.ACC, 22), LinearLayout.LayoutParams(ui.dp(22), ui.dp(22)).apply { rightMargin = ui.dp(10) })
                addView(ui.tv("Dep.", 17f, Ui.WHITE, true), LinearLayout.LayoutParams(ui.dp(56), Ui.WRAP))
                addView(ui.vbox().apply { addView(ui.tv(ui.date(t.start, "HH:mm"), 15f, Ui.WHITE)); addView(depTv) }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            }, ui.lp(12))
            addView(LinearLayout(a).apply {
                gravity = android.view.Gravity.TOP
                addView(ui.iconView(Ic.PIN, Ui.BAD, 22), LinearLayout.LayoutParams(ui.dp(22), ui.dp(22)).apply { rightMargin = ui.dp(10) })
                addView(ui.tv("Arr.", 17f, Ui.WHITE, true), LinearLayout.LayoutParams(ui.dp(56), Ui.WRAP))
                addView(ui.vbox().apply { addView(ui.tv(ui.date(if (t.end > 0) t.end else t.start, "HH:mm"), 15f, Ui.WHITE)); addView(arrTv) }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            }, ui.lp(12))
            addView(View(a).apply { setBackgroundColor(Ui.STROKE) }, LinearLayout.LayoutParams(Ui.MATCH, 1).apply { topMargin = ui.dp(12); bottomMargin = ui.dp(4) })
            addView(ui.dotRow("Time", "${(t.durationS / 60).toInt()}m", Ic.CLOCK))
            addView(ui.dotRow("Dist.", ui.dist(t.distanceKm, 2), Ic.CAR))
            addView(ui.dotRow("Odometer on Dep.", if (t.odoStart > 0) ui.dist(t.odoStart, 0) else "- km", Ic.CHECK, Ui.GOOD))
            addView(ui.dotRow("Odometer on Arr.", if (t.odoStart > 0) ui.dist(t.odoStart + t.distanceKm, 0) else "- km", Ic.CHECK, Ui.GOOD))
            addView(ui.tv("You can write the total distance with edit function.", 12f, Ui.DIM), ui.lp(8))   // shown, as on the iPhone
        }, ui.lp(6))
        Geo.endpoints(t.id) { ep ->
            if (ep == null) { depTv.text = "No GPS data"; arrTv.text = "No GPS data" }
            else {
                Geo.name(a, ep.first.first, ep.first.second) { depTv.text = it }
                Geo.name(a, ep.second.first, ep.second.second) { arrTv.text = it }
            }
        }

        // general data
        val rpms = track.map { it.rpm }.filter { it > 300 }
        val eco = XlsxBook.ecoScore(t).toDouble()
        // values the drive did not store (older drives, GPS-only speed) are worked out from the route points
        val maxIdx = track.indices.maxByOrNull { track[it].speed }
        val maxSp = if (t.maxSpeed >= 1) t.maxSpeed else (maxIdx?.let { track[it].speed } ?: 0.0)
        var movingPts = 0.0; var idlePts = 0.0
        for (i in 1 until track.size) {
            val dt = ((track[i].t - track[i - 1].t) / 1000.0).coerceIn(0.0, 10.0)
            if (track[i].speed > 2) movingPts += dt else if (track[i].speed < 1 && track[i].rpm > 300) idlePts += dt
        }
        val movingSec = if (t.movingS > 1) t.movingS else movingPts
        val avgSp = if (movingSec > 1) t.distanceKm / (movingSec / 3600.0) else if (t.durationS > 0) t.distanceKm / (t.durationS / 3600.0) else 0.0
        val idleSec = if (t.idleS > 1) t.idleS else idlePts
        val maxCool = if (t.maxCoolant > 0) t.maxCoolant else track.mapNotNull { it.pids?.get(0x05) ?: it.pids?.get(0x67) }.maxOrNull()
        box.addView(ui.section("General data", Ic.GRID))
        box.addView(LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            background = ui.rounded(Ui.CARD, 20); setPadding(ui.dp(16), ui.dp(8), ui.dp(16), ui.dp(8))
            addView(ui.dotRow("Safety score", "${t.score} P", Ic.SHIELD, tagTxt.second))
            addView(ui.dotRow("Economic score", "%.0f P".format(eco), Ic.LEAF, Ui.GOOD))
            addView(ui.dotRow("Fuel efficiency", ui.econ(t.kmpl, u), Ic.CHART))
            addView(ui.dotRow("Fuel consumed", ui.vol(t.fuel, 2), Ic.FUEL))
            addView(ui.dotRow("Carbon emissions", ui.f(t.co2Kg, 2, " kg CO₂"), Ic.WIND))
            addView(ui.dotRow("Fuel cost (${Prefs.currency})", "%.2f".format(t.cost), Ic.DATABASE))
            // rated mileage block: only when a rated km/L is set in Garage and this drive has fuel data
            Rated.pct(t)?.let { pc ->
                val good = pc >= 100.0
                addView(ui.dotRow("Rated mileage", ui.econ(Rated.km(), u), Ic.LEAF))
                addView(ui.dotRow("Vs rated", Rated.line(t) ?: "-", Ic.CHART, if (good) Ui.GOOD else if (pc >= 85) Ui.WARN else Ui.BAD))
                Rated.extraFuel(t)?.let { ex ->
                    addView(ui.dotRow(if (ex > 0) "Extra fuel vs rated" else "Fuel saved vs rated", "%s · %s%.2f".format(ui.vol(Math.abs(ex), 2), Prefs.currency, Math.abs(ex) * t.fuelPrice), Ic.FUEL, if (ex > 0) Ui.BAD else Ui.GOOD))
                }
                val why = Rated.causes(t)
                if (!good && why.isNotEmpty()) addView(ui.tv("Why it fell short: " + why.joinToString(", ") + ".", 12.5f, Ui.DIM), ui.lp(4))
            }
            addView(ui.dotRow("Rapid decel.", "${t.hardBrake + t.suddenBrake} times", Ic.WARN))
            addView(ui.dotRow("Rapid acc.", "${t.rapidAcc} times", Ic.BOLT))
            addView(ui.dotRow("Speeding", "${t.overspeed} times", Ic.GAUGE))
            addView(ui.dotRow("Harsh cornering", "${t.corner} times", Ic.ROUTE))
            addView(ui.dotRow("Avg. speed", ui.spd(avgSp, 0), Ic.GAUGE))
            addView(ui.dotRow("Max speed", ui.spd(maxSp, 0), Ic.GAUGE))
            if (maxIdx != null && track.size > 4 && maxSp >= 1) addView(ui.dotRow("Short replay of the max speed spot  ›", "▶", Ic.GAUGE, Ui.ACC).apply {
                setOnClickListener { a.selectedTripId = t.id; a.replayMaxIdx = maxIdx; a.show("TripReplay") }
                ui.pressAnim(this)
            })
            addView(ui.dotRow("Avg. RPM", if (rpms.isEmpty()) "-" else "%.0f RPM".format(rpms.average()), Ic.ENGINE))
            addView(ui.dotRow("Max RPM", ui.f(t.maxRpm, 0, " RPM"), Ic.ENGINE))
            addView(ui.dotRow("Max coolant temp", ui.f(maxCool, 0, " °C"), Ic.THERM))
            addView(ui.dotRow("Idle", ui.hms(idleSec), Ic.TIMER))
            if (t.best0100 > 0) addView(ui.dotRow("0-100 km/h", ui.f(t.best0100, 1, " s"), Ic.TIMER))
        }, ui.lp(6))

        if (TripSections.on("limit")) box.addView(speedProfile(track), ui.lp(6))
        if (TripSections.on("limit")) box.addView(limitReport(track), ui.lp(6))
        // the analysis cards (time at speed, speed over time, G-force, stops, sprint, violations, ...)
        if (track.size > 1) anUi.more(box, t, track, track.map { RoadData.effectiveAt(it.wid, it.lim, it.lat, it.lon)?.takeIf { v -> v > 0 } }, an)

        // then the Segments card, the Replay Route / View Route Map cards and the heart rate / noise / elevation cards, in the iPhone order
        tools.segmentsCard(box, t, track) { onShow() }
        if (gpsTrack.size > 1 && TripSections.on("routes")) tools.routeCards(box, track)
        if (Build.VERSION.SDK_INT >= 26 && TripSections.on("health")) TripHealthCards(a, ui).add(box, t, track)
        if (track.size > 1 && TripSections.on("health")) { val env = TripEnvCards(a, ui); env.noise(box, track); env.elevation(box, track) }

        // everything above this line goes into the PDF; the export buttons and Delete drive do not
        val exportFrom = box.childCount
        box.addView(ui.section("Export / manage", Ic.SHARE))
        box.addView(ui.row(
            ui.btn("PDF") { exportPdf(t, exportFrom) },
            ui.btn("GPX") { export(t, track, events, "gpx") },
            ui.btn("KML") { export(t, track, events, "kml") }
        ), ui.lp())
        box.addView(ui.row(
            ui.btn("CSV") { export(t, track, events, "csv") },
            ui.btn("Excel") { export(t, track, events, "xlsx") }
        ), ui.lp(8))
        // red Delete drive button at the very bottom, asks first, like the iPhone
        box.addView(ui.btn("Delete drive", Ui.CARD) { confirmDelete(t) }.apply {
            setTextColor(Ui.BAD)                                       // red label, no icon: the iPhone shows only the red words
            setCompoundDrawablesRelative(null, null, null, null)       // remove the automatic trash icon that btn() adds for "Delete"
            gravity = android.view.Gravity.CENTER                      // centred label
        }, ui.lp(8))
    }

    /** "Delete this drive?" question; on Delete the drive is removed and the Trips list opens. */
    private fun confirmDelete(t: Trip) {
        AlertDialog.Builder(a).setTitle("Delete this drive?")
            .setPositiveButton("Delete drive") { _, _ -> Db.deleteTrip(t.id); a.show("Trips") }
            .setNegativeButton("Cancel", null).show()
    }


    /** Time and distance split by speed band (stopped / city / road / highway); band limits are editable. */
    private fun speedProfile(track: List<TrackPoint>): View {
        val city = Prefs.cityMax.toDouble(); val road = Prefs.roadMax.toDouble()
        val sec = DoubleArray(4); val km = DoubleArray(4); var stops = 0; var wasStopped = false
        for (i in 1 until track.size) {
            val dt = ((track[i].t - track[i - 1].t) / 1000.0).coerceIn(0.0, 5.0)
            val v = track[i].speed
            val b = when { v < 1.0 -> 0; v <= city -> 1; v <= road -> 2; else -> 3 }
            sec[b] += dt; km[b] += v * dt / 3600.0
            if (b == 0 && !wasStopped && dt > 0) stops++
            wasStopped = b == 0
        }
        val total = sec.sum()
        val cols = intArrayOf(Color.parseColor("#9AA0AC"), Color.parseColor("#47A08A"), Color.parseColor("#3F78F0"), Color.parseColor("#6240DC"))
        val names = arrayOf("Stopped", "City speed", "Road speed", "Highway speed")
        val subs = arrayOf("", "up to ${Units.spd(city).toInt()} ${Units.spdLabel}", "${Units.spd(city).toInt()}–${Units.spd(road).toInt()} ${Units.spdLabel}", "over ${Units.spd(road).toInt()} ${Units.spdLabel}")
        val root = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; background = ui.rounded(Ui.CARD, 20); setPadding(ui.dp(16), ui.dp(14), ui.dp(16), ui.dp(10)) }
        root.addView(LinearLayout(a).apply {
            gravity = android.view.Gravity.CENTER_VERTICAL
            addView(ui.tv("Speed profile", 18f, Ui.WHITE, true), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            addView(ui.iconView(Ic.SLIDERS, Ui.DIM, 22).apply { setOnClickListener { limitsDialog() } })
        })
        root.addView(LinearLayout(a).apply {
            for (i in 0..3) if (sec[i] > 0 && total > 0)
                addView(View(a).apply { background = ui.rounded(cols[i], 4) }, LinearLayout.LayoutParams(0, ui.dp(16), sec[i].toFloat()).apply { marginEnd = ui.dp(2) })
        }, ui.lp(10))
        for (i in 0..3) {
            val value = if (i == 0) ui.hms(sec[0]) else if (sec[i] < 1) "–" else "${ui.hms(sec[i])} · ${ui.dist(km[i], 1)}"
            root.addView(LinearLayout(a).apply {
                gravity = android.view.Gravity.CENTER_VERTICAL; setPadding(0, ui.dp(8), 0, ui.dp(8))
                addView(View(a).apply { background = ui.rounded(cols[i], 20) }, LinearLayout.LayoutParams(ui.dp(14), ui.dp(14)).apply { rightMargin = ui.dp(14) })
                addView(ui.vbox().apply {
                    addView(ui.tv(names[i], 16f, Ui.WHITE))
                    addView(ui.tv(if (i == 0) "$stops stop${if (stops == 1) "" else "s"}" else subs[i], 12.5f, Ui.DIM))
                }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(ui.tv(value, 15f, Ui.WHITE))
            })
        }
        return root
    }

    private fun limitsDialog() {
        val c = ui.edit("City up to (km/h)", Prefs.cityMax.toString(), true)
        val r = ui.edit("Road up to (km/h)", Prefs.roadMax.toString(), true)
        val l = ui.col().apply { addView(c); addView(r) }
        AlertDialog.Builder(a).setTitle("Speed profile limits (km/h)").setView(l)
            .setPositiveButton("Save") { _, _ ->
                val cv = c.text.toString().toIntOrNull() ?: 50; val rv = r.text.toString().toIntOrNull() ?: 80
                Prefs.cityMax = cv.coerceIn(10, 200); Prefs.roadMax = maxOf(rv, cv + 1).coerceIn(20, 250); onShow()
            }.setNegativeButton("Cancel", null).show()
    }


    /** Actual speed against the road speed limit; your corrected limits (saved in the database) replace the recorded ones. */
    private fun limitReport(track: List<TrackPoint>): View {
        val margin = Prefs.speedMargin.toDouble()
        val sec = DoubleArray(4); val km = DoubleArray(4)          // 0 within, 1 over by up to 10, 2 over by more, 3 no limit known
        var maxOver = 0.0
        class Seg(var over: Double = 0.0, var limit: Int = 0, var lat: Double = 0.0, var lon: Double = 0.0, var total: Double = 0.0)
        val segs = LinkedHashMap<Long, Seg>()
        for (i in 1 until track.size) {
            val p = track[i]
            val dt = ((p.t - track[i - 1].t) / 1000.0).coerceIn(0.0, 5.0)
            val v = p.speed
            if (v < 3.0 || dt <= 0) continue
            val lim = RoadData.effectiveAt(p.wid, p.lim, p.lat, p.lon)
            val b = when { lim == null -> 3; v <= lim + margin -> 0; v <= lim + 10 -> 1; else -> 2 }
            sec[b] += dt; km[b] += v * dt / 3600.0
            if (lim != null && p.wid != 0L) {
                val sg = segs.getOrPut(p.wid) { Seg(0.0, lim, p.lat ?: 0.0, p.lon ?: 0.0) }
                sg.total += dt; sg.limit = lim
                if (b >= 1) { sg.over += dt; if (sg.lat == 0.0 && p.lat != null) { sg.lat = p.lat; sg.lon = p.lon ?: 0.0 } }
            }
            if (lim != null && v > lim) maxOver = maxOf(maxOver, v - lim)
        }
        val known = sec[0] + sec[1] + sec[2]
        val cols = intArrayOf(Ui.GOOD, Ui.WARN, Ui.BAD, Ui.DIM)
        val names = arrayOf("Within the limit", "Over by up to 10 km/h", "Over by more than 10 km/h", "No limit data")
        val root = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; background = ui.rounded(Ui.CARD, 20); setPadding(ui.dp(16), ui.dp(14), ui.dp(16), ui.dp(10)) }
        root.addView(LinearLayout(a).apply {
            gravity = android.view.Gravity.CENTER_VERTICAL
            addView(ui.iconView(Ic.GAUGE, Ui.ACC, 22), LinearLayout.LayoutParams(ui.dp(22), ui.dp(22)).apply { rightMargin = ui.dp(10) })
            addView(ui.tv("Road speed limit vs actual", 18f, Ui.WHITE, true), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
        })
        if (known <= 0) {
            root.addView(ui.tv(if (sec[3] > 0) "No road speed-limit data was recorded on this drive. Turn on the Road assistant before driving to compare your speed with the limit." else "Not enough moving data on this drive.", 13f, Ui.DIM), ui.lp(8))
            return root
        }
        val over = sec[1] + sec[2]
        root.addView(ui.tv(if (over < 1) "You stayed within the limit" else "Over the limit for ${ui.hms(over)} (${(over * 100 / known).toInt()} % of the time)",
            15f, if (over < 1) Ui.GOOD else if (sec[2] > 0) Ui.BAD else Ui.WARN, true), ui.lp(8))
        if (maxOver > 0) root.addView(ui.tv("Highest speed above the limit: +${Units.spd(maxOver).toInt()} ${Units.spdLabel}", 12.5f, Ui.DIM), ui.lp(2))   // shown, as on the iPhone
        root.addView(LinearLayout(a).apply {
            for (i in 0..3) if (sec[i] > 0) addView(View(a).apply { background = ui.rounded(cols[i], 4) }, LinearLayout.LayoutParams(0, ui.dp(14), sec[i].toFloat()).apply { marginEnd = ui.dp(2) })
        }, ui.lp(10))
        for (i in 0..3) if (sec[i] > 0) root.addView(LinearLayout(a).apply {
            gravity = android.view.Gravity.CENTER_VERTICAL; setPadding(0, ui.dp(7), 0, ui.dp(7))
            addView(View(a).apply { background = ui.rounded(cols[i], 20) }, LinearLayout.LayoutParams(ui.dp(14), ui.dp(14)).apply { rightMargin = ui.dp(14) })
            addView(ui.tv(names[i], 15f, Ui.WHITE), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            addView(ui.tv("${ui.hms(sec[i])} · ${ui.dist(km[i], 1)}", 14f, Ui.WHITE))
        })
        return root
    }

    private fun editTrip(t: Trip) {
        val dist = ui.edit("Total distance (km)", "%.2f".format(Locale.US, t.distanceKm), true)
        val odo = ui.edit("Odometer on departure (km)", if (t.odoStart > 0) "%.0f".format(Locale.US, t.odoStart) else "", true)
        val l = ui.vbox().apply { setPadding(ui.dp(20), ui.dp(8), ui.dp(20), 0); addView(dist); addView(odo) }
        AlertDialog.Builder(a).setTitle("Edit driving record").setView(l)
            .setPositiveButton("Save") { _, _ ->
                dist.text.toString().toDoubleOrNull()?.takeIf { it >= 0 }?.let { t.distanceKm = it }
                odo.text.toString().toDoubleOrNull()?.takeIf { it >= 0 }?.let { t.odoStart = it }
                Db.updateTrip(t); onShow(); ui.toast("Saved")
            }.setNegativeButton("Cancel", null).show()
    }

    private fun share(t: Trip, s: TrackPoint, e: TrackPoint) {
        val txt = "Drive ${ui.date(t.start, "EEE dd MMM yyyy")}\n${ui.date(t.start, "HH:mm")} → ${ui.date(if (t.end > 0) t.end else t.start, "HH:mm")} · " +
                "${ui.dist(t.distanceKm, 2)} · ${(t.durationS / 60).toInt()} min\n" +
                "https://www.google.com/maps/dir/?api=1&origin=${s.lat},${s.lon}&destination=${e.lat},${e.lon}\n— ${AppInfo.NAME}"
        a.startActivity(android.content.Intent.createChooser(android.content.Intent(android.content.Intent.ACTION_SEND)
            .setType("text/plain").putExtra(android.content.Intent.EXTRA_TEXT, txt), "Share drive"))
    }

    /** Saves the Trip details page as a multi-page PDF (everything above the Export section), split between cards. */
    private fun exportPdf(t: Trip, exportFrom: Int) {
        val w = box.width
        if (w <= 0 || exportFrom <= 0) { ui.toast("Open the page fully first"); return }
        val contentBottom = box.getChildAt(exportFrom - 1).bottom
        val footer = (28 * a.resources.displayMetrics.density).toInt()
        val pageH = (w * 1.414f).toInt()
        val usable = pageH - footer
        // page breaks fall between cards where possible
        val tops = ArrayList<Int>(); var top = 0
        tops.add(0)
        for (i in 0 until exportFrom) {
            val c = box.getChildAt(i)
            if (c.visibility == View.GONE) continue
            if (c.bottom - top > usable && c.top > top) { top = c.top; tops.add(top) }
            while (c.bottom - top > usable) { top += usable; tops.add(top) }
        }
        val doc = android.graphics.pdf.PdfDocument()
        try {
            val bg = Ui.BG
            val paint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply { color = Ui.DIM; textSize = 11f * a.resources.displayMetrics.density }
            for ((n, pt) in tops.withIndex()) {
                if (pt >= contentBottom) break
                val page = doc.startPage(android.graphics.pdf.PdfDocument.PageInfo.Builder(w, pageH, n + 1).create())
                val cv = page.canvas
                cv.drawColor(bg)
                cv.save()
                cv.clipRect(0, 0, w, minOf(usable, contentBottom - pt))
                cv.translate(0f, -pt.toFloat())
                box.draw(cv)
                cv.restore()
                cv.drawText("${AppInfo.NAME} · ${ui.date(t.start, "dd MMM yyyy HH:mm")} · page ${n + 1}/${tops.count { it < contentBottom }}", 16f * a.resources.displayMetrics.density, (pageH - footer / 2).toFloat(), paint)
                doc.finishPage(page)
            }
            val name = "carobd_trip_${ui.date(t.start, "yyyyMMdd_HHmm")}.pdf"
            val os = Exporter.open(a, name, "application/pdf")
            if (os == null) { ui.toast("Export failed"); return }
            os.use { doc.writeTo(it) }
            ui.toast("Saved to Downloads/CarOBD/$name")
        } catch (e: Exception) { ui.toast("PDF failed: " + (e.message ?: "")) } finally { doc.close() }
    }

    private fun export(t: Trip, track: List<TrackPoint>, events: List<DriveEvent>, kind: String) {
        val iso = java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", java.util.Locale.US).apply {
            timeZone = java.util.TimeZone.getTimeZone("UTC")
        }
        val name = "carobd_trip_${ui.date(t.start, "yyyyMMdd_HHmm")}.$kind"
        val gps = track.filter { it.lat != null && it.lon != null }
        if (kind == "xlsx") {
            val xn = "carobd_trip_${ui.date(t.start, "yyyyMMdd_HHmm")}.xlsx"
            ui.toast("Preparing Excel…")
            val first = gps.firstOrNull(); val last = gps.lastOrNull()
            val vt = Db.vehicle(t.vehicleId)?.title ?: ObdManager.vehicle.title
            Thread {
                val dep = TripPlaces.name(a, first?.lat, first?.lon)
                val arr = TripPlaces.name(a, last?.lat, last?.lon)
                val ok = try {
                    val os = Exporter.open(a, xn, "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
                    os != null && run { os.use { it.write(XlsxBook.build(XlsxBook.tripBook(t, track, dep, arr))) }; true }
                } catch (_: Exception) { false }
                a.runOnUiThread { ui.toast(if (ok) "Saved to Downloads/CarOBD/$xn" else "Export failed") }
            }.start()
            return
        }
        val text = when (kind) {
            "gpx" -> buildString {
                append("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"CarOBD\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n")
                for (e in events) if (e.lat != null) append("<wpt lat=\"${e.lat}\" lon=\"${e.lon}\"><time>${iso.format(e.t)}</time><name>${e.label}</name></wpt>\n")
                append("<trk><name>Trip ${ui.date(t.start)}</name><trkseg>\n")
                for (p in gps) append("<trkpt lat=\"${p.lat}\" lon=\"${p.lon}\"><time>${iso.format(p.t)}</time><desc>${"%.0f".format(p.speed)} km/h ${"%.0f".format(p.rpm)} rpm</desc></trkpt>\n")
                append("</trkseg></trk>\n</gpx>\n")
            }
            "kml" -> buildString {
                append("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<kml xmlns=\"http://www.opengis.net/kml/2.2\"><Document><name>Trip ${ui.date(t.start)}</name>\n")
                append("<Style id=\"r\"><LineStyle><color>ffff8800</color><width>4</width></LineStyle></Style>\n")
                append("<Placemark><name>Route</name><styleUrl>#r</styleUrl><LineString><tessellate>1</tessellate><coordinates>\n")
                for (p in gps) append("${p.lon},${p.lat},0\n")
                append("</coordinates></LineString></Placemark>\n")
                for (e in events) if (e.lat != null) append("<Placemark><name>${e.label}</name><Point><coordinates>${e.lon},${e.lat},0</coordinates></Point></Placemark>\n")
                append("</Document></kml>\n")
            }
            else -> buildString {
                append("time,lat,lon,obd_speed_kmh,rpm,gps_speed_kmh\n")
                for (p in track) append("${iso.format(p.t)},${p.lat ?: ""},${p.lon ?: ""},${"%.0f".format(p.speed)},${"%.0f".format(p.rpm)},${p.gpsSpeed?.let { "%.1f".format(it) } ?: ""}\n")
            }
        }
        val mime = when (kind) { "gpx" -> "application/gpx+xml"; "kml" -> "application/vnd.google-earth.kml+xml"; else -> "text/csv" }
        val path = Exporter.writeText(a, name, mime, text)
        ui.toast(if (path != null) "Saved to $path" else "Export failed")
    }
}

/** One speed-limit violation: a run of points above the road limit (plus margin). Indexes are into the GPS points of the drive. */
class Violation(val from: Int, val to: Int, val peakIdx: Int, val peak: Double, val limit: Int, val over: Double, val secs: Double, val km: Double)

/** Sub page of the trip details: every speed-limit violation with time, place, speed, limit and duration, a summary and a shareable report. */
class ViolationsPage(a: MainActivity) : Page(a) {
    override val parent = "TripDetail"
    private lateinit var box: LinearLayout

    override fun build(): View { box = ui.col(); return ui.scroll(box) }

    companion object {
        fun compute(p: List<TrackPoint>, limits: List<Int?>, margin: Int): List<Violation> {
            val out = ArrayList<Violation>()
            var start = -1; var peakIdx = -1; var peakOver = 0.0; var lim = 0
            fun close(end: Int) {
                if (start < 0) return
                var secs = 0.0; var km = 0.0
                for (i in start + 1..end) { val dt = ((p[i].t - p[i - 1].t) / 1000.0).coerceIn(0.0, 5.0); secs += dt; km += p[i].speed * dt / 3600.0 }
                out += Violation(start, end, peakIdx, p[peakIdx].speed, lim, peakOver, secs, km)
                start = -1; peakIdx = -1; peakOver = 0.0
            }
            for (i in 1 until p.size) {
                val v = p[i].speed; val l = limits.getOrNull(i)
                if (v >= 3 && l != null && l > 0 && v - l > margin) {
                    if (start < 0) { start = i; lim = l }
                    if (v - l > peakOver) { peakOver = v - l; peakIdx = i; lim = l }
                } else close(i - 1)
            }
            close(p.size - 1)
            return out
        }
    }

    private fun sev(over: Double) = if (over <= 10) "Minor" to Ui.WARN else if (over <= 20) "Moderate" to Color.rgb(255, 140, 40) else "Severe" to Ui.BAD

    override fun onShow() {
        box.removeAllViews()
        val t = Db.trip(a.selectedTripId) ?: run { box.addView(ui.tv("Trip not found.", 14f, Ui.DIM)); return }
        val p = Db.track(t.id).filter { it.lat != null && it.lon != null }
        val limits = p.map { RoadData.effectiveAt(it.wid, it.lim, it.lat, it.lon)?.takeIf { v -> v > 0 } }
        val list = compute(p, limits, Prefs.speedMargin)
        box.addView(ui.section("Speed limit violations", Ic.WARN))
        box.addView(ui.tv(ui.date(t.start, "EEE dd MMM yyyy HH:mm") + " · " + ui.dist(t.distanceKm), 12f, Ui.DIM), ui.lp(4))
        val minor = list.count { it.over <= 10 }; val mod = list.count { it.over > 10 && it.over <= 20 }; val sevN = list.count { it.over > 20 }
        val totalS = list.sumOf { it.secs }; val totalKm = list.sumOf { it.km }
        box.addView(LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            background = ui.rounded(Ui.CARD, 20); setPadding(ui.dp(16), ui.dp(14), ui.dp(16), ui.dp(14))
            addView(ui.row(
                ui.vbox().apply { addView(ui.tv("${list.size}", 34f, if (list.isEmpty()) Ui.GOOD else Ui.BAD, true)); addView(ui.tv("violations", 11f, Ui.DIM)) },
                ui.vbox().apply { gravity = android.view.Gravity.END; addView(ui.tv("+%.0f %s".format(Units.spd(list.maxOfOrNull { it.over } ?: 0.0), Units.spdLabel), 24f, Ui.WHITE, true).apply { gravity = android.view.Gravity.END }); addView(ui.tv("peak over limit", 11f, Ui.DIM).apply { gravity = android.view.Gravity.END }) }), ui.lp(2))
            addView(ui.tv("● $minor minor   ● $mod moderate   ● $sevN severe", 12f, Ui.DIM), ui.lp(8))
            addView(ui.dotRow("Time over the limit", "%d min %02d s".format((totalS / 60).toInt(), (totalS % 60).toInt()), Ic.TIMER))
            addView(ui.dotRow("Distance over the limit", ui.dist(totalKm), Ic.ROUTE))
            addView(ui.dotRow("Share of the drive", if (t.durationS > 0) "%.1f %%".format(totalS * 100 / t.durationS) else "--", Ic.CHART))
            addView(ui.dotRow("Margin allowed", "${Prefs.speedMargin} ${Units.spdLabel}", Ic.GAUGE))
        }, ui.lp(8))
        if (list.isEmpty()) box.addView(ui.iconCard(Ic.CHECK, Ui.GOOD, "No violations", "You stayed within the road limit on this drive."), ui.lp(8))
        val lines = ArrayList<String>()
        for ((n, v) in list.withIndex()) {
            val (sn, sc) = sev(v.over)
            val place = ui.tv("…", 12f, Ui.DIM)
            val time = ui.date(p[v.from].t, "HH:mm:ss")
            val head = "#${n + 1}  $sn  +%.0f %s".format(Units.spd(v.over), Units.spdLabel)
            val detail = "%s in a %s zone · %.0f s · %s".format(ui.spd(v.peak, 0), ui.spd(v.limit.toDouble(), 0), v.secs, ui.dist(v.km))
            box.addView(LinearLayout(a).apply {
                orientation = LinearLayout.VERTICAL
                background = ui.rounded(Ui.CARD, 16); setPadding(ui.dp(14), ui.dp(10), ui.dp(14), ui.dp(10))
                addView(ui.row(ui.tv(head, 15f, sc, true), ui.tv(time, 12f, Ui.DIM).apply { gravity = android.view.Gravity.END }))
                addView(ui.tv(detail, 12.5f, Ui.WHITE))
                addView(place)
                addView(ui.tv("▶ Short replay of this spot  ›", 12.5f, Ui.ACC, true), ui.lp(4))
                setOnClickListener { a.selectedTripId = t.id; a.replayAt = v.peakIdx; a.show("TripReplay") }
                ui.pressAnim(this)
            }, ui.lp(6))
            Geo.name(a, p[v.peakIdx].lat!!, p[v.peakIdx].lon!!) { place.text = it }
            lines += "#${n + 1} $time $sn: ${ui.spd(v.peak, 0)} in ${ui.spd(v.limit.toDouble(), 0)} zone (+%.0f), %.0f s, %s".format(Units.spd(v.over), v.secs, ui.dist(v.km))
        }
        box.addView(ui.btn("Share report", Ui.ACC) {
            val txt = StringBuilder("Speed limit violation report\n${ui.date(t.start, "EEE dd MMM yyyy HH:mm")} · ${ui.dist(t.distanceKm)}\n")
            txt.append("${list.size} violations ($minor minor, $mod moderate, $sevN severe) · time over the limit %d min %02d s · %s\n\n".format((totalS / 60).toInt(), (totalS % 60).toInt(), ui.dist(totalKm)))
            Rated.line(t)?.let { l -> txt.append("Mileage: %s km/L, %s%s\n".format(Locale.US, t.kmpl?.let { "%.1f".format(Locale.US, it) } ?: "-", l, Rated.extraFuel(t)?.let { ", %+.2f L vs rated".format(Locale.US, it) } ?: "")) }
            lines.filter { it.isNotEmpty() }.forEach { txt.append(it).append('\n') }
            txt.append("\n— Dr. Vittu OBDII Pro")
            a.startActivity(android.content.Intent.createChooser(android.content.Intent(android.content.Intent.ACTION_SEND).apply { type = "text/plain"; putExtra(android.content.Intent.EXTRA_TEXT, txt.toString()) }, "Share report"))
        }, ui.lp(12))
    }
}
