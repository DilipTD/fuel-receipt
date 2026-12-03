package com.dilip.carobd

import android.app.AlertDialog
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout

/** One place for every map correction: road speed limits you set (also spot and TomTom limits) and hazards you reported. The map shows only these pins, never a trip route. */
class ReviewPage(a: MainActivity) : Page(a) {
    override val parent = "More"
    private lateinit var box: LinearLayout
    var map: TileMapView? = null; private set

    override fun build(): View { box = ui.col(); return ui.scroll(box) }

    override fun onShow() {
        box.removeAllViews()
        val fixes = RoadData.allFixes()
        val haz = RoadData.hazardList()
        box.addView(ui.section("🗺 Review map corrections"))
        if (fixes.isEmpty() && haz.isEmpty()) {
            box.addView(ui.iconCard(Ic.CHECK, Ui.GOOD, "Nothing to review", "Road limits you correct and hazards you report appear here."), ui.lp(6))
            map = null
            return
        }
        val pins = fixes.filter { it.lat != 0.0 || it.lon != 0.0 }.map { Triple(it.lat, it.lon, Units.sStr(it.limit.toDouble())) } +
            haz.filter { it.lat != 0.0 || it.lon != 0.0 }.map { Triple(it.lat, it.lon, it.label.ifEmpty { RoadAssist.labelFor(it.kind) }) }
        if (pins.isNotEmpty()) {
            val m = TileMapView(a)
            m.showOnlyPins(pins)
            map = m
            box.addView(m, LinearLayout.LayoutParams(Ui.MATCH, ui.dp(260)))
        } else map = null
        box.addView(ui.tv("${fixes.size} road limit${if (fixes.size == 1) "" else "s"} · ${haz.size} hazard${if (haz.size == 1) "" else "s"}. Tap a row to change it.", 12f, Ui.DIM), ui.lp(8))

        if (fixes.isNotEmpty()) {
            box.addView(ui.tv("Road speed limits", 17f, Ui.WHITE, true), ui.lp(10))
            for (f in fixes) {
                val name = ui.tv(if (f.road.isNotEmpty()) f.road else if (f.way < 0) "Spot on the road" else "Road segment", 15f, Ui.WHITE)
                val sub = ui.tv("Limit ${Units.sStr(f.limit.toDouble())}" + (if (f.road == "TomTom") " · from TomTom" else " · set by you"), 12f, Ui.DIM)
                val row = LinearLayout(a).apply {
                    gravity = Gravity.CENTER_VERTICAL; setPadding(ui.dp(14), ui.dp(10), ui.dp(10), ui.dp(10)); background = ui.rounded(Ui.CARD, 14)
                    addView(ui.vbox().apply { addView(name); addView(sub) }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                    addView(ui.tv("Remove", 14f, Ui.BAD, true).apply {
                        setPadding(ui.dp(10), ui.dp(8), ui.dp(10), ui.dp(8))
                        setOnClickListener { RoadData.setFix(f.way, null, "", f.lat, f.lon); RoadAssist.reloadUserData(); ui.toast("Correction removed"); onShow() }
                    })
                    setOnClickListener { change(f) }
                }
                if (f.lat != 0.0 && f.road.isEmpty()) Geo.name(a, f.lat, f.lon) { name.text = it }
                box.addView(row, ui.lp(6))
            }
        }
        if (haz.isNotEmpty()) {
            box.addView(ui.tv("Hazard reports", 17f, Ui.WHITE, true), ui.lp(14))
            for (h in haz) {
                val sub = ui.tv(ui.date(h.t, "dd MMM HH:mm"), 12f, Ui.DIM)
                val row = LinearLayout(a).apply {
                    gravity = Gravity.CENTER_VERTICAL; setPadding(ui.dp(14), ui.dp(10), ui.dp(10), ui.dp(10)); background = ui.rounded(Ui.CARD, 14)
                    addView(ui.vbox().apply { addView(ui.tv(h.label.ifEmpty { RoadAssist.labelFor(h.kind) }, 15f, Ui.WHITE)); addView(sub) }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                    addView(ui.tv("Delete", 14f, Ui.BAD, true).apply {
                        setPadding(ui.dp(10), ui.dp(8), ui.dp(10), ui.dp(8))
                        setOnClickListener { RoadData.deleteHazard(h.id); RoadAssist.reloadUserData(); ui.toast("Hazard deleted"); onShow() }
                    })
                }
                Geo.name(a, h.lat, h.lon) { sub.text = ui.date(h.t, "dd MMM HH:mm") + " · " + it }
                box.addView(row, ui.lp(6))
            }
        }
        box.addView(ui.btn("Remove all corrections and hazards", Ui.CARD) {
            AlertDialog.Builder(a).setTitle("Remove everything listed?").setMessage("Roads go back to the saved map limit and all your hazard reports are deleted. This cannot be undone.")
                .setPositiveButton("Remove all") { _, _ ->
                    RoadData.allFixes().forEach { RoadData.setFix(it.way, null, "", it.lat, it.lon) }
                    RoadData.hazardList().toList().forEach { RoadData.deleteHazard(it.id) }
                    RoadAssist.reloadUserData(); onShow()
                }.setNegativeButton("Cancel", null).show()
        }, ui.lp(14))
    }

    private fun change(f: RoadData.FixRow) {
        val opts = listOf(20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120)
        AlertDialog.Builder(a).setTitle("Real speed limit (now ${Units.sStr(f.limit.toDouble())})")
            .setItems(opts.map { Units.sStr(it.toDouble()) }.toTypedArray()) { _, k ->
                RoadData.setFix(f.way, opts[k], f.road, f.lat, f.lon); RoadAssist.reloadUserData(); ui.toast("Saved"); onShow()
            }.show()
    }
}
