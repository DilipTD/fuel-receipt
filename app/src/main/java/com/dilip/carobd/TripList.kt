package com.dilip.carobd

import android.app.AlertDialog
import android.net.Uri
import android.view.Gravity
import android.view.View
import android.widget.CheckBox
import android.widget.LinearLayout
import android.widget.PopupMenu
import android.widget.ScrollView
import android.widget.Switch
import org.json.JSONArray
import org.json.JSONObject

/*
 * FILE: TripList.kt
 * WHAT: Trips list tools — search match, Filter & Sort dialog, merge trips, GPX import and the per-trip numbers they need.
 * DEBUG: TripQuery decides which drives show; TripMetrics reads elevation/load/throttle/stops from the saved track (cached).
 */

class RangeF(var on: Boolean = false, var lo: Double = 0.0, var hi: Double = 0.0) {
    fun ok(v: Double) = !on || (v >= lo && (hi <= 0 || v <= hi))
    fun json() = JSONObject().put("on", on).put("lo", lo).put("hi", hi)
    companion object { fun of(o: JSONObject?) = if (o == null) RangeF() else RangeF(o.optBoolean("on"), o.optDouble("lo", 0.0), o.optDouble("hi", 0.0)) }
}

class TripQuery {
    companion object {
        val SORTS = listOf("Newest First", "Oldest First", "Longest Distance", "Highest Speed", "Longest Duration", "Highest Avg Speed", "Most Elevation Gain", "Most Moving Time", "Most Stops")
        val RANGES = listOf("dist" to "Distance", "spd" to "Max Speed", "dur" to "Duration", "elev" to "Elevation Gain", "rpm" to "Max Engine RPM", "load" to "Max Engine Load", "abs" to "Max Absolute Load", "thr" to "Max Throttle")
        fun load(): TripQuery = try { from(JSONObject(Prefs.tripQuery)) } catch (_: Exception) { TripQuery() }
        private fun from(o: JSONObject) = TripQuery().apply {
            sort = o.optInt("sort"); favOnly = o.optBoolean("fav"); vehicle = o.optLong("veh")
            o.optJSONArray("tags")?.let { for (i in 0 until it.length()) tags.add(it.getString(i)) }
            for ((k, _) in RANGES) ranges[k] = RangeF.of(o.optJSONObject(k))
        }
    }
    var sort = 0
    var favOnly = false
    var vehicle = 0L                       // 0 = the vehicle in use
    val tags = LinkedHashSet<String>()
    val ranges = LinkedHashMap<String, RangeF>().apply { for ((k, _) in RANGES) put(k, RangeF()) }

    fun save() { Prefs.tripQuery = JSONObject().put("sort", sort).put("fav", favOnly).put("veh", vehicle).put("tags", JSONArray(tags.toList())).also { o -> for ((k, r) in ranges) o.put(k, r.json()) }.toString() }
    fun reset() { sort = 0; favOnly = false; vehicle = 0L; tags.clear(); for (r in ranges.values) { r.on = false; r.lo = 0.0; r.hi = 0.0 } }
    val activeCount get() = (if (favOnly) 1 else 0) + (if (tags.isNotEmpty()) 1 else 0) + (if (vehicle != 0L) 1 else 0) + ranges.values.count { it.on }
    val moreCount get() = activeCount - (if (favOnly) 1 else 0) - (if (tags.isNotEmpty()) 1 else 0)

    fun matches(a: MainActivity, t: Trip, q: String): Boolean {
        val s = q.trim().lowercase()
        if (s.isEmpty()) return true
        val hay = StringBuilder().append(t.name).append(' ').append(t.note).append(' ').append(t.tags).append(' ').append(a.ui.date(t.start, "dd MMM yyyy EEEE MMMM HH:mm")).append(' ')
        TripMetrics.ends(t)?.let { (f, l) -> Geo.cached(a, f.first, f.second)?.let { hay.append(it).append(' ') }; Geo.cached(a, l.first, l.second)?.let { hay.append(it) } }
        return hay.toString().lowercase().contains(s)
    }

    fun apply(a: MainActivity, list: List<Trip>, search: String): List<Trip> {
        val r = ranges
        val out = list.filter { t ->
            if (favOnly && !t.fav) return@filter false
            if (tags.isNotEmpty() && t.tags.split(',').map { it.trim() }.none { it in tags }) return@filter false
            if (!r["dist"]!!.ok(Units.km(t.distanceKm)) || !r["spd"]!!.ok(Units.spd(t.maxSpeed)) || !r["dur"]!!.ok(t.durationS / 60) || !r["rpm"]!!.ok(t.maxRpm)) return@filter false
            if (r["elev"]!!.on || r["load"]!!.on || r["abs"]!!.on || r["thr"]!!.on) {
                val m = TripMetrics.of(t)
                if (!r["elev"]!!.ok(m.elevGain) || !r["load"]!!.ok(m.maxLoad) || !r["abs"]!!.ok(m.maxAbs) || !r["thr"]!!.ok(m.maxThr)) return@filter false
            }
            matches(a, t, search)
        }
        return when (sort) {
            1 -> out.sortedBy { it.start }
            2 -> out.sortedByDescending { it.distanceKm }
            3 -> out.sortedByDescending { it.maxSpeed }
            4 -> out.sortedByDescending { it.durationS }
            5 -> out.sortedByDescending { it.movingAvgSpeed }
            6 -> out.sortedByDescending { TripMetrics.of(it).elevGain }
            7 -> out.sortedByDescending { it.movingS }
            8 -> out.sortedByDescending { TripMetrics.of(it).stops }
            else -> out.sortedByDescending { it.start }
        }
    }
}

object TripMetrics {
    class M(var elevGain: Double = 0.0, var maxLoad: Double = 0.0, var maxAbs: Double = 0.0, var maxThr: Double = 0.0, var stops: Int = 0)
    private val cache = HashMap<Long, M>()
    fun clear() = cache.clear()

    fun ends(t: Trip): Pair<Pair<Double, Double>, Pair<Double, Double>>? = Geo.endsCached(t.id)

    fun of(t: Trip): M = cache.getOrPut(t.id) {
        val p = try { Db.track(t.id) } catch (_: Exception) { emptyList() }
        val m = M()
        val alt = p.mapNotNull { it.pids?.get(TrackKeys.ALT) }
        if (alt.size > 2) {
            val s = alt.indices.map { i -> (maxOf(0, i - 2)..minOf(alt.size - 1, i + 2)).map { alt[it] }.average() }
            for (i in 1 until s.size) { val d = s[i] - s[i - 1]; if (d > 0.5) m.elevGain += d }
        }
        var still = false
        for (x in p) {
            m.maxLoad = maxOf(m.maxLoad, x.pids?.get(0x04) ?: 0.0); m.maxAbs = maxOf(m.maxAbs, x.pids?.get(0x43) ?: 0.0); m.maxThr = maxOf(m.maxThr, x.pids?.get(0x11) ?: 0.0)
            val st = x.speed < 1
            if (st && !still) m.stops++
            still = st
        }
        m
    }
}

class TripListTools(private val a: MainActivity, private val ui: Ui) {
    companion object { const val REQ_GPX = 92 }

    /** Joins the chosen drives into one drive and removes the originals. */
    fun merge(ids: Set<Long>): Boolean {
        val sel = ids.mapNotNull { Db.trip(it) }.sortedBy { it.start }
        if (sel.size < 2) return false
        val f = sel.first()
        val m = Trip(f.start, f.vehicleId).apply {
            end = sel.maxOf { it.end }; distanceKm = sel.sumOf { it.distanceKm }; fuel = sel.sumOf { it.fuel }
            idleS = sel.sumOf { it.idleS }; idleFuel = sel.sumOf { it.idleFuel }; movingS = sel.sumOf { it.movingS }
            maxSpeed = sel.maxOf { it.maxSpeed }; maxRpm = sel.maxOf { it.maxRpm }; maxCoolant = sel.maxOf { it.maxCoolant }
            fuelStartPct = f.fuelStartPct; fuelEndPct = sel.last().fuelEndPct; odoStart = f.odoStart
            rapidAcc = sel.sumOf { it.rapidAcc }; hardBrake = sel.sumOf { it.hardBrake }; suddenBrake = sel.sumOf { it.suddenBrake }; corner = sel.sumOf { it.corner }
            overspeed = sel.sumOf { it.overspeed }; overspeedS = sel.sumOf { it.overspeedS }; overRev = sel.sumOf { it.overRev }; coldRev = sel.sumOf { it.coldRev }; longIdle = sel.sumOf { it.longIdle }
            best0100 = sel.map { it.best0100 }.filter { it > 0 }.minOrNull() ?: 0.0; best060 = sel.map { it.best060 }.filter { it > 0 }.minOrNull() ?: 0.0
            gpsKm = sel.sumOf { it.gpsKm }; sumObdSpd = sel.sumOf { it.sumObdSpd }; sumGpsSpd = sel.sumOf { it.sumGpsSpd }
            fuelPrice = f.fuelPrice; co2PerUnit = f.co2PerUnit; odoCounted = sel.sumOf { it.odoCounted }
            tags = sel.flatMap { it.tags.split(',') }.map { it.trim() }.filter { it.isNotEmpty() }.distinct().joinToString(",")
            fav = sel.any { it.fav }
        }
        Db.insertTrip(m)
        sel.flatMap { Db.track(it.id) }.sortedBy { it.t }.forEach { Db.insertTrack(m.id, it) }
        for (t in sel) { Db.reassignEvents(t.id, m.id); Db.deleteTrip(t.id) }
        TripMetrics.clear()
        return true
    }

    fun pickGpx() {
        val i = android.content.Intent(android.content.Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(android.content.Intent.CATEGORY_OPENABLE); type = "*/*"
            putExtra(android.content.Intent.EXTRA_MIME_TYPES, arrayOf("application/gpx+xml", "application/xml", "text/xml", "application/octet-stream", "text/plain"))
        }
        try { @Suppress("DEPRECATION") a.startActivityForResult(i, REQ_GPX) } catch (_: Exception) { ui.toast("No file picker found") }
    }

    /** Reads a GPX file (track points with time and optional elevation) and saves it as a drive. */
    fun importGpx(uri: Uri?): Boolean {
        if (uri == null) return false
        class P(val lat: Double, val lon: Double, var t: Long, val ele: Double?)
        val raw = ArrayList<P>()
        try {
            a.contentResolver.openInputStream(uri)?.use { ins ->
                val x = android.util.Xml.newPullParser(); x.setInput(ins, null)
                var lat = 0.0; var lon = 0.0; var t = 0L; var ele: Double? = null; var inPt = false; var tag = ""
                var ev = x.eventType
                while (ev != org.xmlpull.v1.XmlPullParser.END_DOCUMENT) {
                    when (ev) {
                        org.xmlpull.v1.XmlPullParser.START_TAG -> {
                            tag = x.name
                            if (tag == "trkpt") { inPt = true; lat = x.getAttributeValue(null, "lat")?.toDoubleOrNull() ?: 0.0; lon = x.getAttributeValue(null, "lon")?.toDoubleOrNull() ?: 0.0; t = 0L; ele = null }
                        }
                        org.xmlpull.v1.XmlPullParser.TEXT -> if (inPt) {
                            val s = x.text.trim()
                            if (tag == "ele") ele = s.toDoubleOrNull()
                            else if (tag == "time" && s.isNotEmpty()) t = parseTime(s)
                        }
                        org.xmlpull.v1.XmlPullParser.END_TAG -> if (x.name == "trkpt") { raw.add(P(lat, lon, t, ele)); inPt = false } else tag = ""
                    }
                    ev = x.next()
                }
            }
        } catch (_: Exception) { return false }
        if (raw.size < 2) return false
        if (raw.any { it.t == 0L }) { var t = System.currentTimeMillis() - raw.size * 1000L; for (p in raw) { p.t = t; t += 1000 } }
        raw.sortBy { it.t }
        val pts = raw.mapIndexed { i, r ->
            var kmh = 0.0
            if (i > 0) { val p = raw[i - 1]; val res = FloatArray(1); android.location.Location.distanceBetween(p.lat, p.lon, r.lat, r.lon, res); kmh = res[0] / maxOf(0.5, (r.t - p.t) / 1000.0) * 3.6 }
            TrackPoint(r.t, r.lat, r.lon, minOf(kmh, 300.0), 0.0, kmh, r.ele?.let { mapOf(TrackKeys.ALT to it) })
        }
        val s = TripCut.stats(pts)
        val v = ObdManager.vehicle
        val t = Trip(pts.first().t, v.id).apply {
            imported = true; end = pts.last().t; distanceKm = s.km; movingS = s.moveS; idleS = s.idleS; maxSpeed = s.maxSpeed; odoStart = 0.0
            fuelPrice = v.fuelPrice; co2PerUnit = v.spec.co2PerUnit
            name = try { a.contentResolver.query(uri, null, null, null, null)?.use { c -> if (c.moveToFirst()) c.getString(c.getColumnIndexOrThrow(android.provider.OpenableColumns.DISPLAY_NAME)).substringBeforeLast('.') else "" } ?: "" } catch (_: Exception) { "" }
        }
        Db.insertTrip(t)
        pts.forEach { Db.insertTrack(t.id, it) }
        return true
    }

    private fun parseTime(s: String): Long {
        for (f in listOf("yyyy-MM-dd'T'HH:mm:ss.SSSX", "yyyy-MM-dd'T'HH:mm:ssX", "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", "yyyy-MM-dd'T'HH:mm:ss'Z'")) {
            try { return java.text.SimpleDateFormat(f, java.util.Locale.US).apply { timeZone = java.util.TimeZone.getTimeZone("UTC") }.parse(s)!!.time } catch (_: Exception) {}
        }
        return 0L
    }

    /** The Filter & Sort sheet. [onDone] runs when it is closed. */
    fun filterDialog(q: TripQuery, period: Int, setPeriod: (Int) -> Unit, allTags: List<String>, onDone: () -> Unit) {
        val box = ui.vbox().apply { setPadding(ui.dp(16), ui.dp(12), ui.dp(16), ui.dp(24)) }
        var curPeriod = period
        fun head(t: String) = box.addView(ui.tv(t, 14f, Ui.DIM, true), ui.lp(14))
        fun card() = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; background = ui.rounded(Ui.CARD, 18); setPadding(ui.dp(14), ui.dp(8), ui.dp(14), ui.dp(8)) }

        fun build() {
            box.removeAllViews()
            head("Sort By")
            box.addView(card().apply {
                TripQuery.SORTS.forEachIndexed { i, s ->
                    addView(LinearLayout(a).apply {
                        gravity = Gravity.CENTER_VERTICAL; setPadding(0, ui.dp(11), 0, ui.dp(11))
                        addView(ui.tv(s, 15f, Ui.ACC), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                        if (q.sort == i) addView(ui.tv("✓", 16f, Ui.ACC, true))
                        setOnClickListener { q.sort = i; build() }
                    })
                }
            }, ui.lp(6))
            box.addView(card().apply {
                addView(LinearLayout(a).apply {
                    gravity = Gravity.CENTER_VERTICAL; setPadding(0, ui.dp(8), 0, ui.dp(8))
                    addView(ui.tv("★  Favorites Only", 15f, Ui.WHITE), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                    addView(Switch(a).apply { isChecked = q.favOnly; setOnCheckedChangeListener { _, c -> q.favOnly = c } })
                })
            }, ui.lp(12))
            box.addView(ui.tv("Show only the trips you starred.", 11.5f, Ui.DIM), ui.lp(4))
            head("Date Range")
            box.addView(card().apply {
                addView(LinearLayout(a).apply {
                    gravity = Gravity.CENTER_VERTICAL; setPadding(0, ui.dp(10), 0, ui.dp(10))
                    addView(ui.tv("Period", 15f, Ui.WHITE), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                    addView(ui.tv(TripFilter.names[curPeriod.coerceIn(0, TripFilter.names.size - 1)] + " ⇅", 14.5f, Ui.ACC, true))
                    setOnClickListener { v ->
                        val pm = PopupMenu(a, v)
                        TripFilter.names.forEachIndexed { i, n -> pm.menu.add(0, i, i, n).apply { isCheckable = true; isChecked = i == curPeriod } }
                        pm.menu.setGroupCheckable(0, true, true)
                        pm.setOnMenuItemClickListener { curPeriod = it.itemId; setPeriod(curPeriod); build(); true }
                        pm.show()
                    }
                })
            }, ui.lp(6))
            val vs = Db.vehicles()
            if (vs.size > 1) {
                box.addView(card().apply {
                    addView(LinearLayout(a).apply {
                        gravity = Gravity.CENTER_VERTICAL; setPadding(0, ui.dp(10), 0, ui.dp(10))
                        addView(ui.tv("Vehicle", 15f, Ui.WHITE), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                        val cur = vs.firstOrNull { it.id == q.vehicle }?.name?.ifBlank { "Vehicle ${q.vehicle}" } ?: "Current"
                        addView(ui.tv("$cur ⇅", 14.5f, Ui.ACC, true))
                        setOnClickListener { v ->
                            val pm = PopupMenu(a, v)
                            pm.menu.add(0, 0, 0, "Current vehicle")
                            vs.forEachIndexed { i, x -> pm.menu.add(0, i + 1, i + 1, x.name.ifBlank { "Vehicle ${x.id}" }) }
                            pm.setOnMenuItemClickListener { q.vehicle = if (it.itemId == 0) 0L else vs[it.itemId - 1].id; build(); true }
                            pm.show()
                        }
                    })
                }, ui.lp(12))
            }
            if (allTags.isNotEmpty()) {
                box.addView(card().apply {
                    addView(ui.tv("Tags", 15f, Ui.WHITE), ui.lp(6))
                    for (t in allTags) addView(CheckBox(a).apply {
                        text = "#$t"; setTextColor(Ui.WHITE); isChecked = t in q.tags
                        setOnCheckedChangeListener { _, c -> if (c) q.tags.add(t) else q.tags.remove(t) }
                    })
                }, ui.lp(12))
            }
            val units = mapOf("dist" to Units.distLabel, "spd" to Units.spdLabel, "dur" to "min", "elev" to "m", "rpm" to "rpm", "load" to "%", "abs" to "%", "thr" to "%")
            for ((k, label) in TripQuery.RANGES) {
                val r = q.ranges[k]!!
                box.addView(card().apply {
                    addView(LinearLayout(a).apply {
                        gravity = Gravity.CENTER_VERTICAL; setPadding(0, ui.dp(8), 0, ui.dp(8))
                        addView(ui.tv(label, 15f, Ui.WHITE), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                        addView(Switch(a).apply { isChecked = r.on; setOnCheckedChangeListener { _, c -> r.on = c; build() } })
                    })
                    if (r.on) {
                        val lo = ui.edit("Min", if (r.lo == 0.0) "" else r.lo.toString(), true)
                        val hi = ui.edit("Max (blank = any)", if (r.hi == 0.0) "" else r.hi.toString(), true)
                        lo.addTextChangedListener(object : android.text.TextWatcher {
                            override fun afterTextChanged(s: android.text.Editable?) { r.lo = s.toString().toDoubleOrNull() ?: 0.0 }
                            override fun beforeTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
                            override fun onTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
                        })
                        hi.addTextChangedListener(object : android.text.TextWatcher {
                            override fun afterTextChanged(s: android.text.Editable?) { r.hi = s.toString().toDoubleOrNull() ?: 0.0 }
                            override fun beforeTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
                            override fun onTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
                        })
                        addView(ui.row(lo, hi), ui.lp(2))
                        addView(ui.tv(units[k] ?: "", 11f, Ui.DIM), ui.lp(2))
                    }
                }, ui.lp(8))
            }
        }
        build()
        AlertDialog.Builder(a, android.R.style.Theme_Material_Dialog_Alert).setTitle("Filter & Sort").setView(ScrollView(a).apply { addView(box) })
            .setPositiveButton("Done") { _, _ -> q.save(); onDone() }
            .setNeutralButton("Reset") { _, _ -> q.reset(); setPeriod(0); q.save(); onDone() }
            .setOnCancelListener { q.save(); onDone() }.show()
    }
}
