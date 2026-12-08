package com.dilip.carobd

import android.app.AlertDialog
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.view.Gravity
import android.view.View
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.PopupMenu
import android.widget.SeekBar
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import kotlin.math.max
import kotlin.math.min

/*
 * FILE: TripTools.kt
 * WHAT: Trip Details header buttons and menu (rename, favourite, location, vehicle, note, tags, photo, live map,
 *       segment, trim, split, exclude from stats, configure sections, delete), the Replay Route / View Route Map
 *       cards and the Segments card. Same options as the iPhone TripTools.swift.
 */

object TripSections {
    val all = listOf(
        "insights" to "Trip Insights", "grid" to "Statistics grid", "speed" to "Time at Speed", "speedtime" to "Speed Over Time", "gforce" to "G-Force",
        "stops" to "Stops", "hours" to "Distance by Hour", "sprint" to "Sprint Results", "viol" to "Speed Limit Violations",
        "accbrake" to "Acceleration & Braking", "turns" to "Turns", "maxloc" to "Max Speed Location", "routes" to "Replay & Route Map",
        "health" to "Heart Rate & Noise", "limit" to "Speed profile & limits")
    fun hidden(): Set<String> = Prefs.tripHidden.split(',').filter { it.isNotBlank() }.toSet()
    fun on(key: String) = key !in hidden()
}

object TripCut {
    class Stats(var km: Double = 0.0, var moveS: Double = 0.0, var idleS: Double = 0.0, var maxSpeed: Double = 0.0, var durS: Double = 0.0)

    fun stats(p: List<TrackPoint>): Stats {
        val s = Stats()
        if (p.size < 2) return s
        for (i in 1 until p.size) {
            val dt = ((p[i].t - p[i - 1].t) / 1000.0).coerceIn(0.0, 5.0); val v = p[i].speed
            s.km += v * dt / 3600.0
            if (v >= 1) s.moveS += dt else s.idleS += dt
            s.maxSpeed = max(s.maxSpeed, v)
        }
        s.durS = (p.last().t - p.first().t) / 1000.0
        return s
    }

    fun timeAt(p: List<TrackPoint>, f: Double): Long = p.first().t + ((p.last().t - p.first().t) * f).toLong()

    fun slice(p: List<TrackPoint>, a: Double, b: Double): List<TrackPoint> {
        if (p.size < 2) return p
        val t0 = timeAt(p, a); val t1 = timeAt(p, b)
        return p.filter { it.t in t0..t1 }
    }

    /** Re-computes a trip from the part of the track that is kept; fuel and counters follow by distance. */
    fun rebuild(t: Trip, pts: List<TrackPoint>) {
        val s = stats(pts)
        val ratio = if (t.distanceKm > 0) min(1.0, s.km / t.distanceKm) else 1.0
        t.start = pts.first().t; t.end = pts.last().t
        t.distanceKm = s.km; t.maxSpeed = s.maxSpeed; t.movingS = s.moveS; t.idleS = s.idleS
        t.fuel *= ratio
        fun sc(v: Int) = Math.round(v * ratio).toInt()
        t.rapidAcc = sc(t.rapidAcc); t.hardBrake = sc(t.hardBrake); t.suddenBrake = sc(t.suddenBrake); t.corner = sc(t.corner); t.overspeed = sc(t.overspeed)
    }
}

class TripTools(private val a: MainActivity, private val ui: Ui) {
    companion object { const val REQ_PHOTO = 96 }

    private var photoTrip = 0L
    private var photoDone: (() -> Unit)? = null

    // ---------- header ----------

    private fun circle(content: View, click: () -> Unit): View = LinearLayout(a).apply {
        gravity = Gravity.CENTER
        background = ui.rounded(Ui.CARD, 40)
        addView(content)
        setOnClickListener { click() }
        ui.pressAnim(this)
    }

    /** Share and menu buttons at the top right of the page. */
    fun header(t: Trip, track: List<TrackPoint>, reload: () -> Unit, share: () -> Unit): View = LinearLayout(a).apply {
        gravity = Gravity.CENTER_VERTICAL or Gravity.END
        val s = circle(ui.iconView(Ic.SHARE, Ui.WHITE, 18)) { share() }
        addView(s, LinearLayout.LayoutParams(ui.dp(42), ui.dp(42)).apply { rightMargin = ui.dp(8) })
        lateinit var m: View
        m = circle(ui.tv("⋯", 22f, Ui.WHITE, true).apply { gravity = Gravity.CENTER }) { menu(m, t, track, reload) }
        addView(m, LinearLayout.LayoutParams(ui.dp(42), ui.dp(42)))
    }

    private fun menu(anchor: View, t: Trip, track: List<TrackPoint>, reload: () -> Unit) {
        val pm = PopupMenu(a, anchor)
        val m = pm.menu
        m.add(0, 1, 0, "Rename Trip")
        m.add(0, 2, 1, if (t.fav) "Remove from Favorites" else "Add to Favorites")
        m.add(0, 3, 2, "Location")
        m.add(0, 4, 3, "Change Vehicle")
        m.add(0, 5, 4, "Add Note")
        m.add(0, 6, 5, "Tags")
        m.add(0, 7, 6, "Add Photo")
        m.add(0, 8, 7, "Show on Live Map")
        m.add(0, 9, 8, "Create Segment")
        m.add(0, 10, 9, "Trim Trip")
        m.add(0, 11, 10, "Split Trip")
        m.add(0, 12, 11, if (t.excluded) "Include in Stats" else "Exclude from Stats")
        m.add(0, 13, 12, "Configure Sections")
        m.add(0, 14, 13, "Delete")
        pm.setOnMenuItemClickListener { i ->
            when (i.itemId) {
                1 -> textDialog("Rename Trip", t.name, "Trip name") { t.name = it; save(t, reload) }
                2 -> { t.fav = !t.fav; save(t, reload) }
                3 -> location(track)
                4 -> vehicle(t, reload)
                5 -> textDialog("Add Note", t.note, "Note") { t.note = it; save(t, reload) }
                6 -> textDialog("Tags (comma separated)", t.tags, "work, family, holiday") { t.tags = it.split(',').map { s -> s.trim() }.filter { s -> s.isNotEmpty() }.joinToString(","); save(t, reload) }
                7 -> photoMenu(t, reload)
                8 -> a.show("TripReplay")
                9 -> cut("segment", t, track, reload)
                10 -> cut("trim", t, track, reload)
                11 -> cut("split", t, track, reload)
                12 -> { t.excluded = !t.excluded; save(t, reload) }
                13 -> configure(reload)
                14 -> delete(t, reload)
            }
            true
        }
        pm.show()
    }

    private fun save(t: Trip, reload: () -> Unit) { Db.updateTrip(t); reload() }

    private fun textDialog(title: String, value: String, hint: String, ok: (String) -> Unit) {
        val e = ui.edit(hint, value)
        AlertDialog.Builder(a).setTitle(title).setView(LinearLayout(a).apply { setPadding(ui.dp(20), ui.dp(8), ui.dp(20), 0); addView(e) })
            .setPositiveButton("Save") { _, _ -> ok(e.text.toString().trim()) }.setNegativeButton("Cancel", null).show()
    }

    private fun location(track: List<TrackPoint>) {
        val g = track.filter { it.lat != null && it.lon != null }
        if (g.size < 2) { ui.toast("No GPS route for this drive"); return }
        AlertDialog.Builder(a).setTitle("Location").setItems(arrayOf("Departure in Maps", "Arrival in Maps")) { _, w ->
            val p = if (w == 0) g.first() else g.last()
            try { a.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse("geo:${p.lat},${p.lon}?q=${p.lat},${p.lon}"))) } catch (_: Exception) { ui.toast("No maps app found") }
        }.show()
    }

    private fun vehicle(t: Trip, reload: () -> Unit) {
        val vs = Db.vehicles().filter { it.id != t.vehicleId }
        if (vs.isEmpty()) { ui.toast("Add another vehicle in the Garage first."); return }
        AlertDialog.Builder(a).setTitle("Change Vehicle").setItems(vs.map { it.name.ifBlank { "Vehicle ${it.id}" } }.toTypedArray()) { _, w ->
            Db.moveTrip(t.id, vs[w].id); a.show("Trips")
        }.setNegativeButton("Cancel", null).show()
    }

    // ---------- photo ----------

    private fun photoMenu(t: Trip, reload: () -> Unit) {
        AlertDialog.Builder(a).setTitle("Add Photo").setItems(if (t.photo.isNotEmpty()) arrayOf("Take a photo", "Choose from gallery", "Remove photo") else arrayOf("Take a photo", "Choose from gallery")) { _, w ->
            if (w <= 1) {
                photoTrip = t.id; photoDone = reload
                if (w == 0) VehiclePhoto.take(a) { bmp -> if (bmp != null) saveBitmap(bmp) }
                else {
                    val i = android.content.Intent(android.content.Intent.ACTION_OPEN_DOCUMENT).apply { addCategory(android.content.Intent.CATEGORY_OPENABLE); type = "image/*" }
                    @Suppress("DEPRECATION") a.startActivityForResult(i, REQ_PHOTO)
                }
            } else { try { File(t.photo).delete() } catch (_: Exception) {}; t.photo = ""; save(t, reload) }
        }.show()
    }

    fun photoResult(uri: android.net.Uri?) {
        if (uri == null) return
        try { saveBitmap(a.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it) } ?: return) } catch (_: Exception) { ui.toast("Could not read that photo") }
    }

    private fun saveBitmap(bmp: Bitmap) {
        val t = Db.trip(photoTrip) ?: return
        try {
            val k = 1600f / max(bmp.width, bmp.height).toFloat()
            val out = if (k < 1f) Bitmap.createScaledBitmap(bmp, (bmp.width * k).toInt(), (bmp.height * k).toInt(), true) else bmp
            val dir = File(a.filesDir, "trip_photos"); dir.mkdirs()
            val f = File(dir, "trip_${t.id}.jpg")
            f.outputStream().use { out.compress(Bitmap.CompressFormat.JPEG, 82, it) }
            t.photo = f.absolutePath; Db.updateTrip(t); photoDone?.invoke()
        } catch (_: Exception) { ui.toast("Could not read that photo") }
    }

    // ---------- segment / trim / split ----------

    private fun cut(kind: String, t: Trip, track: List<TrackPoint>, reload: () -> Unit) {
        if (track.size < 4) { ui.toast("No route data to cut"); return }
        var from = 0.0; var to = 1.0; var at = 0.5
        val info = ui.tv("", 13f, Ui.DIM)
        val nameE = ui.edit("Segment name", "")
        val tFrom = ui.tv("", 13f, Ui.WHITE); val tTo = ui.tv("", 13f, Ui.WHITE)
        fun fmt(f: Double) = ui.date(TripCut.timeAt(track, f), "HH:mm:ss")
        fun refresh() {
            if (kind == "split") {
                val p1 = TripCut.stats(TripCut.slice(track, 0.0, at)); val p2 = TripCut.stats(TripCut.slice(track, at, 1.0))
                tFrom.text = "Split point  ${fmt(at)}"
                info.text = "First: ${ui.dist(p1.km, 2)} · ${(p1.durS / 60).toInt()} min\nSecond: ${ui.dist(p2.km, 2)} · ${(p2.durS / 60).toInt()} min"
            } else {
                val s = TripCut.stats(TripCut.slice(track, min(from, to), max(from, to)))
                tFrom.text = "From  ${fmt(from)}"; tTo.text = "To  ${fmt(to)}"
                info.text = "${ui.dist(s.km, 2)} · ${(s.durS / 60).toInt()} min ${(s.durS % 60).toInt()} s · max ${ui.spd(s.maxSpeed, 0)}"
            }
        }
        fun seek(init: Double, set: (Double) -> Unit) = SeekBar(a).apply {
            max = 1000; progress = (init * 1000).toInt()
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(s: SeekBar?, p: Int, u: Boolean) { set(p / 1000.0); refresh() }
                override fun onStartTrackingTouch(s: SeekBar?) {}
                override fun onStopTrackingTouch(s: SeekBar?) {}
            })
        }
        val box = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(ui.dp(20), ui.dp(8), ui.dp(20), 0) }
        if (kind == "segment") box.addView(nameE)
        box.addView(tFrom, ui.lp(10))
        if (kind == "split") box.addView(seek(0.5) { at = it }) else { box.addView(seek(0.0) { from = it }); box.addView(tTo, ui.lp(10)); box.addView(seek(1.0) { to = it }) }
        box.addView(info, ui.lp(10))
        if (kind == "trim") box.addView(ui.tv("Everything outside the selected part is deleted from this drive. This cannot be undone.", 12f, Ui.DIM), ui.lp(8))
        if (kind == "split") box.addView(ui.tv("The drive becomes two drives. Fuel and counters are shared out by distance.", 12f, Ui.DIM), ui.lp(8))
        refresh()
        val title = when (kind) { "segment" -> "Create Segment"; "trim" -> "Trim Trip"; else -> "Split Trip" }
        AlertDialog.Builder(a).setTitle(title).setView(box)
            .setPositiveButton(if (kind == "segment") "Save" else title.substringBefore(' ')) { _, _ -> applyCut(kind, t, track, min(from, to), max(from, to), at, nameE.text.toString().trim(), reload) }
            .setNegativeButton("Cancel", null).show()
    }

    private fun applyCut(kind: String, t: Trip, track: List<TrackPoint>, f: Double, g: Double, at: Double, name: String, reload: () -> Unit) {
        when (kind) {
            "segment" -> {
                if (g - f < 0.05) { ui.toast("Select a longer part"); return }
                val arr = try { JSONArray(t.segs.ifBlank { "[]" }) } catch (_: Exception) { JSONArray() }
                arr.put(JSONObject().put("n", name.ifBlank { "Segment ${arr.length() + 1}" }).put("a", f).put("b", g))
                t.segs = arr.toString(); save(t, reload)
            }
            "trim" -> {
                if (g - f < 0.05) { ui.toast("Select a longer part"); return }
                Db.trimTrack(t.id, TripCut.timeAt(track, f), TripCut.timeAt(track, g))
                val kept = Db.track(t.id); if (kept.size < 2) return
                TripCut.rebuild(t, kept); save(t, reload)
            }
            else -> {
                val tAt = TripCut.timeAt(track, at)
                val p1 = track.filter { it.t < tAt }; val p2 = track.filter { it.t >= tAt }
                if (p1.size < 2 || p2.size < 2) { ui.toast("Pick a point inside the drive"); return }
                val second = Trip(p2.first().t, t.vehicleId).also { it.loadJson(t.toJson()); it.name = ""; it.segs = ""; it.photo = "" }
                val oldKm = t.distanceKm
                val k1 = TripCut.stats(p1).km; val k2 = TripCut.stats(p2).km
                Db.insertTrip(second)
                Db.splitTrack(t.id, second.id, tAt)
                t.distanceKm = oldKm; second.distanceKm = oldKm
                t.segs = ""
                TripCut.rebuild(t, p1); TripCut.rebuild(second, p2)
                if (k1 + k2 > 0) { /* fuel was scaled by each part's own share of the distance */ }
                Db.updateTrip(t); Db.updateTrip(second); reload()
            }
        }
    }

    // ---------- configure / delete ----------

    private fun configure(reload: () -> Unit) {
        val hidden = TripSections.hidden().toMutableSet()
        val checked = BooleanArray(TripSections.all.size) { TripSections.all[it].first !in hidden }
        AlertDialog.Builder(a).setTitle("Configure Sections")
            .setMultiChoiceItems(TripSections.all.map { it.second }.toTypedArray(), checked) { _, i, on -> checked[i] = on }
            .setPositiveButton("Done") { _, _ ->
                Prefs.tripHidden = TripSections.all.filterIndexed { i, _ -> !checked[i] }.joinToString(",") { it.first }; reload()
            }.setNeutralButton("Show all") { _, _ -> Prefs.tripHidden = ""; reload() }.setNegativeButton("Cancel", null).show()
    }

    private fun delete(t: Trip, reload: () -> Unit) {
        AlertDialog.Builder(a).setTitle("Delete").setItems(arrayOf("Delete Route Data", "Delete Trip")) { _, w ->
            if (w == 0) AlertDialog.Builder(a).setTitle("Delete route data?").setMessage("The map, speed charts and analysis of this drive are removed. The drive itself stays in the list.")
                .setPositiveButton("Delete") { _, _ -> Db.deleteTrack(t.id); reload() }.setNegativeButton("Cancel", null).show()
            else AlertDialog.Builder(a).setTitle("Delete this drive?").setPositiveButton("Delete") { _, _ -> Db.deleteTrip(t.id); a.show("Trips") }.setNegativeButton("Cancel", null).show()
        }.show()
    }

    // ---------- cards ----------

    /** Name, favourite, photo, tags and note under the page title. */
    fun info(parent: LinearLayout, t: Trip) {
        if (t.photo.isNotEmpty() && File(t.photo).exists()) {
            parent.addView(ImageView(a).apply {
                scaleType = ImageView.ScaleType.CENTER_CROP; setImageBitmap(BitmapFactory.decodeFile(t.photo, BitmapFactory.Options().apply { inSampleSize = 2 }))
                background = ui.rounded(Ui.CARD, 20); clipToOutline = true
            }, LinearLayout.LayoutParams(Ui.MATCH, ui.dp(170)).apply { topMargin = ui.dp(8) })
        }
        // tags as small accent capsules in a sideways-scrolling row, like the iPhone
        val tagList = t.tags.split(',').map { it.trim() }.filter { it.isNotEmpty() }
        if (tagList.isNotEmpty()) parent.addView(android.widget.HorizontalScrollView(a).apply {
            isHorizontalScrollBarEnabled = false
            addView(LinearLayout(a).apply {
                for (tg in tagList) addView(ui.chip("#$tg", Ui.ACC), LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { rightMargin = ui.dp(6) })
            })
        }, ui.lp(8))
        if (t.note.isNotEmpty()) parent.addView(ui.card("✎  ${t.note}", 13f, Ui.DIM), ui.lp(8))
    }

    fun routeCards(parent: LinearLayout, track: List<TrackPoint>) {
        parent.addView(ui.iconCard(Ic.PLAY, Ui.ACC, "Replay Route", "Animate your journey with live speed") { a.show("TripReplay") }, ui.lp(10))
        parent.addView(ui.iconCard(Ic.NAV, Ui.GOOD, "View Route Map", "Route with key speed locations") { routeMap(track) }, ui.lp(8))
    }

    private fun routeMap(track: List<TrackPoint>) {
        val g = track.filter { it.lat != null && it.lon != null }
        if (g.size < 2) { ui.toast("No GPS route for this drive"); return }
        val map = TileMapView(a)
        map.setRoute(g.map { it.lat!! to it.lon!! }, g.map { it.speed }, emptyList(), "Dep.", "Arr.")
        val d = android.app.Dialog(a, android.R.style.Theme_Black_NoTitleBar_Fullscreen)
        val root = android.widget.FrameLayout(a)
        root.addView(map, android.widget.FrameLayout.LayoutParams(Ui.MATCH, Ui.MATCH))
        root.addView(ui.btn("Close") { d.dismiss() }, android.widget.FrameLayout.LayoutParams(Ui.WRAP, Ui.WRAP, Gravity.TOP or Gravity.END).apply { topMargin = ui.dp(36); rightMargin = ui.dp(14) })
        d.setContentView(root); d.show()
    }

    fun segmentsCard(parent: LinearLayout, t: Trip, track: List<TrackPoint>, reload: () -> Unit) {
        val arr = try { JSONArray(t.segs.ifBlank { "[]" }) } catch (_: Exception) { JSONArray() }
        if (arr.length() == 0 || track.size < 4) return
        val card = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; background = ui.rounded(Ui.CARD, 20); setPadding(ui.dp(16), ui.dp(14), ui.dp(16), ui.dp(10)) }
        card.addView(ui.tv("Segments", 17f, Ui.WHITE, true))
        for (i in 0 until arr.length()) {
            val o = arr.getJSONObject(i)
            val s = TripCut.stats(TripCut.slice(track, o.optDouble("a"), o.optDouble("b", 1.0)))
            card.addView(LinearLayout(a).apply {
                gravity = Gravity.CENTER_VERTICAL; setPadding(0, ui.dp(8), 0, ui.dp(4))
                addView(ui.vbox().apply {
                    addView(ui.tv(o.optString("n"), 15f, Ui.WHITE, true))
                    addView(ui.tv("${ui.dist(s.km, 2)} · ${(s.durS / 60).toInt()} min · max ${ui.spd(s.maxSpeed, 0)}", 12f, Ui.DIM))
                }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                addView(ui.iconView(Ic.TRASH, Ui.DIM, 20).apply {
                    setOnClickListener {
                        val n = JSONArray(); for (k in 0 until arr.length()) if (k != i) n.put(arr.getJSONObject(k))
                        t.segs = n.toString(); Db.updateTrip(t); reload()
                    }
                })
            })
        }
        parent.addView(card, ui.lp(10))
    }
}
