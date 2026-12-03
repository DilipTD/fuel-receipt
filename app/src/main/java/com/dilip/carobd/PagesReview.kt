package com.dilip.carobd

import android.app.AlertDialog
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import android.widget.ScrollView

/**
 * One place for every map correction: road speed limits you set (also spot and TomTom limits) and hazards you reported.
 * Each is drawn on the map as its road sign (speed-limit disc or warning triangle). The map shows only these signs, never a trip route.
 * Tap a row to find it on the map; long-press the map to drop a pin and set a limit or report a hazard there.
 */
class ReviewPage(a: MainActivity) : Page(a) {
    override val parent = "More"
    private lateinit var box: LinearLayout
    private lateinit var scroll: ScrollView
    var map: TileMapView? = null; private set
    private var keepView = false
    /** Index of each listed fix / hazard on the map (fixes first, then hazards). */
    private val fixPin = HashMap<Long, Int>(); private val hazPin = HashMap<Long, Int>()
    private var showSaved = false

    override fun build(): View { box = ui.col(); scroll = ui.scroll(box) as ScrollView; return scroll }

    override fun onShow() {
        box.removeAllViews(); fixPin.clear(); hazPin.clear()
        val rev = Prefs.reviewedKeys
        val allFixes = RoadData.allFixes(); val allHaz = RoadData.hazardList()
        val savedN = allFixes.count { "f${it.way}" in rev } + allHaz.count { "h${it.id}" in rev }
        val all = if (showSaved) allFixes else allFixes.filter { "f${it.way}" !in rev }
        val groups = all.filter { it.road.startsWith("span:") }.groupBy { it.road }
        val fixes = all.filter { !it.road.startsWith("span:") } + groups.values.map { it.first() }
        val haz = if (showSaved) allHaz else allHaz.filter { "h${it.id}" !in rev }
        box.addView(ui.section("🗺 Review map corrections"))
        val signs = ArrayList<TileMapView.SignPin>()
        for (f in fixes) if (f.lat != 0.0 || f.lon != 0.0) { fixPin[f.way] = signs.size; signs += TileMapView.SignPin(f.lat, f.lon, "limit", f.limit, "Limit ${Units.sStr(f.limit.toDouble())}") }
        for (h in haz) if (h.lat != 0.0 || h.lon != 0.0) { hazPin[h.id] = signs.size; signs += TileMapView.SignPin(h.lat, h.lon, h.kind, 0, h.label.ifEmpty { RoadAssist.labelFor(h.kind) }) }
        val m = TileMapView(a)
        m.onLongPress = { la, lo -> m.setPending(la to lo); place(la, lo, m) }
        m.showSigns(signs)
        if (signs.isEmpty()) { val g = Gps.fresh(); if (g != null) m.lookAt(g.latitude, g.longitude, 15) else m.lookAt(22.3, 70.0, 5) }
        map = m
        box.addView(m, LinearLayout.LayoutParams(Ui.MATCH, ui.dp(300)))
        box.addView(ui.tv("Long-press the map to drop a pin, then set the speed limit (one pin sets the whole road until it ends) or report a hazard. Tap a row below to find it on the map.", 12f, Ui.DIM), ui.lp(8))
        box.addView(ui.tv("${fixes.size} road limit${if (fixes.size == 1) "" else "s"} · ${haz.size} hazard${if (haz.size == 1) "" else "s"}", 12.5f, Ui.WHITE, true), ui.lp(6))
        if (fixes.isEmpty() && haz.isEmpty()) box.addView(ui.iconCard(Ic.CHECK, Ui.GOOD, "Nothing to review", if (savedN > 0) "All your corrections are saved. They stay in force; use Show saved to see them again." else "Road limits you correct and hazards you report appear here."), ui.lp(8))
        if (!showSaved && (fixes.isNotEmpty() || haz.isNotEmpty())) box.addView(ui.btn("Save corrections", Ui.GOOD) {
            Prefs.reviewedKeys = Prefs.reviewedKeys + all.map { "f${it.way}" } + haz.map { "h${it.id}" }
            RoadAssist.reloadUserData(); ui.toast("Saved – they stay in force and are removed from this list"); onShow()
        }, ui.lp(8))
        if (savedN > 0 || showSaved) box.addView(ui.btn(if (showSaved) "Hide saved corrections" else "Show saved ($savedN)", Ui.CARD) { showSaved = !showSaved; onShow() }, ui.lp(6))

        if (fixes.isNotEmpty()) {
            box.addView(ui.tv("Road speed limits", 17f, Ui.WHITE, true), ui.lp(10))
            for (f in fixes) {
                val grp = groups[f.road]
                val name = ui.tv(if (grp != null) "Stretch of road" else if (f.road.isNotEmpty()) f.road else if (f.way < 0) "Spot on the road" else "Road segment", 15f, Ui.WHITE)
                val sub = ui.tv("Limit ${Units.sStr(f.limit.toDouble())}" + (if (f.road == "TomTom") " · from TomTom" else " · set by you") + if (f.lat == 0.0 && f.lon == 0.0) " · position unknown" else "", 12f, Ui.DIM)
                val row = LinearLayout(a).apply {
                    gravity = Gravity.CENTER_VERTICAL; setPadding(ui.dp(14), ui.dp(10), ui.dp(6), ui.dp(10)); background = ui.rounded(Ui.CARD, 14)
                    addView(ui.vbox().apply { addView(name); addView(sub) }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                    addView(ui.tv("Correct", 14f, Ui.ACC, true).apply { setPadding(ui.dp(10), ui.dp(8), ui.dp(8), ui.dp(8)); setOnClickListener { change(f, grp) } })
                    addView(ui.tv("Remove", 14f, Ui.BAD, true).apply {
                        setPadding(ui.dp(8), ui.dp(8), ui.dp(10), ui.dp(8))
                        setOnClickListener { (grp ?: listOf(f)).forEach { g -> RoadData.setFix(g.way, null, "", g.lat, g.lon) }; RoadAssist.reloadUserData(); ui.toast("Correction removed"); onShow() }
                    })
                    setOnClickListener { locate(fixPin[f.way]) }
                }
                if (f.lat != 0.0 && f.road.isEmpty()) Geo.name(a, f.lat, f.lon) { name.text = it }
                else if (f.lat != 0.0) Geo.name(a, f.lat, f.lon) { sub.text = sub.text.toString() + " · " + it }
                box.addView(row, ui.lp(6))
            }
        }
        if (haz.isNotEmpty()) {
            box.addView(ui.tv("Hazard reports", 17f, Ui.WHITE, true), ui.lp(14))
            for (h in haz) {
                val sub = ui.tv(ui.date(h.t, "dd MMM HH:mm"), 12f, Ui.DIM)
                val row = LinearLayout(a).apply {
                    gravity = Gravity.CENTER_VERTICAL; setPadding(ui.dp(14), ui.dp(10), ui.dp(6), ui.dp(10)); background = ui.rounded(Ui.CARD, 14)
                    addView(ui.vbox().apply { addView(ui.tv(h.label.ifEmpty { RoadAssist.labelFor(h.kind) }, 15f, Ui.WHITE)); addView(sub) }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                    addView(ui.tv("Delete", 14f, Ui.BAD, true).apply {
                        setPadding(ui.dp(10), ui.dp(8), ui.dp(10), ui.dp(8))
                        setOnClickListener { RoadData.deleteHazard(h.id); RoadAssist.reloadUserData(); ui.toast("Hazard deleted"); onShow() }
                    })
                    setOnClickListener { locate(hazPin[h.id]) }
                }
                Geo.name(a, h.lat, h.lon) { sub.text = ui.date(h.t, "dd MMM HH:mm") + " · " + it }
                box.addView(row, ui.lp(6))
            }
        }
        addNoLimitList()
        if (fixes.isNotEmpty() || haz.isNotEmpty()) box.addView(ui.btn("Remove all corrections and hazards", Ui.CARD) {
            AlertDialog.Builder(a).setTitle("Remove everything listed?").setMessage("Roads go back to the saved map limit and all your hazard reports are deleted. This cannot be undone.")
                .setPositiveButton("Remove all") { _, _ ->
                    RoadData.allFixes().forEach { RoadData.setFix(it.way, null, "", it.lat, it.lon) }; Prefs.reviewedKeys = emptySet()
                    RoadData.hazardList().toList().forEach { RoadData.deleteHazard(it.id) }
                    RoadAssist.reloadUserData(); onShow()
                }.setNegativeButton("Cancel", null).show()
        }, ui.lp(14))
    }

    private class NoLim(val lat: Double, val lon: Double, var n: Int, val t: Long)
    private var noLimToken = 0

    /** Roads you drove (recent trips) that have no speed limit set; tap a row to find the spot on the map. */
    private fun addNoLimitList() {
        box.addView(ui.tv("No speed limit set", 17f, Ui.WHITE, true), ui.lp(14))
        val holder = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        val status = ui.tv("Checking recent trips…", 12.5f, Ui.DIM)
        holder.addView(status); box.addView(holder, ui.lp(6))
        val token = ++noLimToken
        Thread {
            val out = LinkedHashMap<Long, NoLim>()
            try {
                for (t in Db.trips(Db.activeVehicle().id, 0, 20)) {
                    for (p in Db.track(t.id)) {
                        val la = p.lat ?: continue; val lo = p.lon ?: continue
                        if (p.speed <= 5) continue
                        if (RoadData.effectiveAt(p.wid, p.lim, la, lo)?.let { it > 0 } == true) continue
                        val k = RoadData.cellId(la, lo)
                        val e = out[k]; if (e == null) { if (out.size < 60) out[k] = NoLim(la, lo, 1, t.start) } else e.n++
                    }
                }
            } catch (_: Exception) {}
            val rows = out.values.sortedByDescending { it.n }
            a.runOnUiThread {
                if (token != noLimToken || holder.parent == null) return@runOnUiThread
                holder.removeAllViews()
                if (rows.isEmpty()) { holder.addView(ui.iconCard(Ic.CHECK, Ui.GOOD, "No gaps", "Every road in your recent trips has a speed limit."), ui.lp(2)); return@runOnUiThread }
                holder.addView(ui.tv("${rows.size} road spot${if (rows.size == 1) "" else "s"} without a limit. Tap one to see it on the map.", 12f, Ui.DIM))
                for (r in rows) {
                    val name = ui.tv("No speed limit set", 15f, Ui.WHITE)
                    val sub = ui.tv("${r.n} s driven here · " + ui.date(r.t, "dd MMM"), 12f, Ui.DIM)
                    val row = LinearLayout(a).apply {
                        setPadding(ui.dp(14), ui.dp(10), ui.dp(10), ui.dp(10)); background = ui.rounded(Ui.CARD, 14)
                        addView(name); addView(sub); orientation = LinearLayout.VERTICAL
                        setOnClickListener { map?.let { m -> m.lookAt(r.lat, r.lon, 17); m.setPending(r.lat to r.lon) }; scroll.post { scroll.smoothScrollTo(0, 0) } }
                    }
                    Geo.name(a, r.lat, r.lon) { name.text = "No limit · $it" }
                    holder.addView(row, ui.lp(6))
                }
            }
        }.start()
    }

    /** Shows the pin on the map: scrolls back to the map, centres and selects it. */
    fun locate(i: Int?) {
        if (i == null) { ui.toast("This one has no position on the map"); return }
        map?.focusPin(i); scroll.post { scroll.smoothScrollTo(0, 0) }
    }

    /** Long-press on the map: choose what to put at that spot. */
    private fun place(la: Double, lo: Double, m: TileMapView) {
        AlertDialog.Builder(a).setTitle("Pin here").setItems(arrayOf("Set road speed limit here", "Report a hazard here")) { _, k ->
            if (k == 0) limitDialog(la, lo, m) else hazardDialog(la, lo, m)
        }.setOnCancelListener { m.setPending(null) }.show()
    }

    private fun limitDialog(la: Double, lo: Double, m: TileMapView) {
        val opts = listOf(20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120)
        AlertDialog.Builder(a).setTitle("Real speed limit at this pin").setItems(opts.map { Units.sStr(it.toDouble()) }.toTypedArray()) { _, k ->
            val onRoad = setLimitAt(la, lo, opts[k]); ui.toast("Saved – ${Units.sStr(opts[k].toDouble())} " + (if (onRoad) "for this whole road, until it ends" else "for about 100 m here (this road is not on the saved map)")); onShow()
        }.setOnCancelListener { m.setPending(null) }.show()
    }

    private fun hazardDialog(la: Double, lo: Double, m: TileMapView) {
        val kinds = HazardQuick.kinds
        AlertDialog.Builder(a).setTitle("Hazard at this pin").setItems(kinds.map { RoadAssist.labelFor(it) }.toTypedArray()) { _, k ->
            RoadData.addHazard(kinds[k], la, lo, RoadAssist.labelFor(kinds[k])); RoadAssist.reloadUserData(); ui.toast("Hazard saved"); onShow()
        }.setOnCancelListener { m.setPending(null) }.show()
    }

    /** Sets the limit for the road at a map position (for the whole road if the saved map has it, else for about 100 m around the pin). */
    fun setLimitAt(la: Double, lo: Double, limit: Int): Boolean {
        val way = try { RoadAssist.wayNear(la, lo, 90.0) } catch (_: Exception) { 0L }
        RoadData.setFix(if (way != 0L) way else RoadData.cellId(la, lo), limit, "", la, lo)
        RoadAssist.reloadUserData()
        return way != 0L
    }

    private fun change(f: RoadData.FixRow, grp: List<RoadData.FixRow>?) {
        val opts = listOf(20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120)
        AlertDialog.Builder(a).setTitle("Real speed limit (now ${Units.sStr(f.limit.toDouble())})")
            .setItems(opts.map { Units.sStr(it.toDouble()) }.toTypedArray()) { _, k ->
                (grp ?: listOf(f)).forEach { g -> RoadData.setFix(g.way, opts[k], g.road, g.lat, g.lon) }; RoadAssist.reloadUserData(); ui.toast("Saved"); onShow()
            }.show()
    }
}
