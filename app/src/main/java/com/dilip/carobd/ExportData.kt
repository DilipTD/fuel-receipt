package com.dilip.carobd

// FILE: ExportData.kt
// WHAT: "Export Data" page – full / vehicle backup, automatic export when a trip ends, and CSV / PDF export of
//       trips, fuel logs, maintenance logs, expense logs and OBD data. Files go to Downloads/CarOBD.
// DEBUG: ExportTables.build(kind, vid) makes the rows; ExportPage.go writes them; AutoExport.run is called from ObdManager.stopTrip.

import android.app.AlertDialog
import android.content.Context
import android.view.View
import android.widget.LinearLayout
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class ExportTable(val title: String, val headers: List<String>, val rows: List<List<String>>)

object ExportTables {
    val kinds = listOf("trips" to "Trips", "fuel" to "Fuel Logs", "maint" to "Maintenance Logs", "expense" to "Expense Logs", "obd" to "OBD Data")
    private fun d(t: Long, f: String = "yyyy-MM-dd HH:mm") = SimpleDateFormat(f, Locale.US).format(Date(t))
    private fun f(v: Double, n: Int = 1) = "%.${n}f".format(Locale.US, v)

    fun build(kind: String, v: Vehicle): ExportTable {
        val name = v.title
        return when (kind) {
            "trips" -> ExportTable("Trips – $name",
                listOf("Start", "End", "Min", "km", "Fuel", "km/unit", "Cost", "Avg km/h", "Max km/h", "Max RPM", "Idle min", "CO2 kg", "Score"),
                Db.trips(v.id, 0, 100000).map { t ->
                    listOf(d(t.start), d(t.end), f(t.durationS / 60), f(t.distanceKm, 2), f(t.fuel, 2), t.kmpl?.let { f(it) } ?: "", f(t.cost, 2),
                        f(t.avgSpeed, 0), f(t.maxSpeed, 0), f(t.maxRpm, 0), f(t.idleS / 60), f(t.co2Kg, 2), "${t.score}")
                })
            "fuel" -> ExportTable("Fuel Logs – $name", listOf("Date", "Odometer", "Quantity", "Cost", "Price/unit", "Full tank", "Gas tank", "Station", "Note"),
                Db.fuelLogsAll(v.id).sortedByDescending { it.t }.map { l ->
                    listOf(d(l.t), f(l.odo, 0), f(l.qty, 2), f(l.cost, 2), if (l.qty > 0) f(l.cost / l.qty, 2) else "", if (l.full) "yes" else "no", if (l.gas) "yes" else "no", l.station, l.note)
                })
            "maint" -> ExportTable("Maintenance Logs – $name", listOf("Date", "Service", "Odometer", "Cost", "Note"),
                Db.records(v.id).map { r -> listOf(d(r.t, "yyyy-MM-dd"), r.name, f(r.odo, 0), f(r.cost, 2), r.note) })
            "expense" -> {
                val all = ArrayList<Pair<Long, List<String>>>()
                Db.fuelLogsAll(v.id).forEach { l -> all += l.t to listOf(d(l.t, "yyyy-MM-dd"), "Fuel", l.station.ifEmpty { "Fill-up ${f(l.qty)}" }, f(l.cost, 2), f(l.odo, 0)) }
                Db.records(v.id).forEach { r -> all += r.t to listOf(d(r.t, "yyyy-MM-dd"), "Maintenance", r.name, f(r.cost, 2), f(r.odo, 0)) }
                val rows = all.sortedByDescending { it.first }.map { it.second }
                val total = rows.sumOf { it[3].toDoubleOrNull() ?: 0.0 }
                ExportTable("Expense Logs – $name", listOf("Date", "Category", "Description", "Amount", "Odometer"), rows + listOf(listOf("", "", "Total", f(total, 2), "")))
            }
            else -> {
                val rows = ArrayList<List<String>>()
                for (t in Db.trips(v.id, 0, 100000)) {
                    val p = Db.track(t.id)
                    fun vals(k: Int) = p.mapNotNull { it.pids?.get(k) }
                    val load = vals(0x04); val cool = vals(0x05); val thr = vals(0x11); val maf = vals(0x10); val iat = vals(0x0F); val volt = vals(0x42)
                    val rpm = p.map { it.rpm }.filter { it > 300 }
                    if (load.isEmpty() && cool.isEmpty() && rpm.isEmpty()) continue
                    fun avg(a: List<Double>) = if (a.isEmpty()) "" else f(a.average())
                    fun mx(a: List<Double>) = a.maxOrNull()?.let { f(it) } ?: ""
                    rows += listOf(d(t.start), "${p.size}", avg(rpm), mx(rpm), avg(load), mx(load), avg(cool), mx(cool), avg(thr), mx(thr), avg(maf), mx(iat), avg(volt), f(t.fuel, 2))
                }
                ExportTable("OBD Data – $name", listOf("Start", "Samples", "Avg RPM", "Max RPM", "Avg load %", "Max load %", "Avg coolant C", "Max coolant C",
                    "Avg throttle %", "Max throttle %", "Avg MAF g/s", "Max IAT C", "Avg volts", "Fuel"), rows)
            }
        }
    }

    fun csv(t: ExportTable): String {
        fun esc(s: String) = if (s.contains(',') || s.contains('"') || s.contains('\n')) "\"" + s.replace("\"", "\"\"") + "\"" else s
        val sb = StringBuilder("﻿").append(t.headers.joinToString(",") { esc(it) }).append("\n")
        t.rows.forEach { r -> sb.append(r.joinToString(",") { esc(it) }).append("\n") }
        return sb.toString()
    }

    fun write(ctx: Context, t: ExportTable, base: String, pdf: Boolean): String? =
        if (pdf) ReportFmt.exportTable(ctx, base, t.title, ObdManager.vehicle.title, t.headers, t.rows, only = "pdf")
        else Exporter.writeText(ctx, "$base.csv", "text/csv", csv(t))
}

object AutoExport {
    val formats: Set<String> get() = Prefs.autoExportFmt.split(",").filter { it.isNotBlank() }.toSet()
    fun setFormats(s: Set<String>) { Prefs.autoExportFmt = s.joinToString(",") }

    /** Called when a trip has been saved – writes the chosen files to Downloads/CarOBD. */
    fun run(ctx: Context, t: Trip) {
        if (!Prefs.autoExport) return
        Thread {
            try {
                val base = "trip_" + SimpleDateFormat("yyyyMMdd_HHmm", Locale.US).format(Date(t.start))
                val one = ExportTable("Trip " + SimpleDateFormat("d MMM yyyy HH:mm", Locale.US).format(Date(t.start)),
                    listOf("Start", "End", "Min", "km", "Fuel", "Max km/h", "Score"),
                    listOf(listOf(SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US).format(Date(t.start)), SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US).format(Date(t.end)),
                        "%.1f".format(Locale.US, t.durationS / 60), "%.2f".format(Locale.US, t.distanceKm), "%.2f".format(Locale.US, t.fuel), "%.0f".format(Locale.US, t.maxSpeed), "${t.score}")))
                val f = formats
                if ("csv" in f) ExportTables.write(ctx, one, base, false)
                if ("pdf" in f) ExportTables.write(ctx, one, base, true)
                if ("gpx" in f) {
                    val pts = Db.track(t.id).filter { it.lat != null && it.lon != null }
                    if (pts.size > 1) {
                        val iso = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply { timeZone = java.util.TimeZone.getTimeZone("UTC") }
                        val s = buildString {
                            append("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"CarOBD\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n<trk><name>Trip ${iso.format(Date(t.start))}</name><trkseg>\n")
                            for (p in pts) append("<trkpt lat=\"${p.lat}\" lon=\"${p.lon}\"><time>${iso.format(Date(p.t))}</time><desc>${"%.0f".format(p.speed)} km/h ${"%.0f".format(p.rpm)} rpm</desc></trkpt>\n")
                            append("</trkseg></trk>\n</gpx>\n")
                        }
                        Exporter.writeText(ctx, "$base.gpx", "application/gpx+xml", s)
                    }
                }
            } catch (_: Exception) {}
        }.start()
    }
}

class ExportPage(a: MainActivity) : Page(a) {
    override val parent = "More"
    private lateinit var box: LinearLayout
    override fun build(): View { box = ui.col(); return ui.scroll(box) }
    override fun onShow() { refresh() }

    private fun work(msg: String, task: () -> String?) {
        ui.toast(msg)
        Thread {
            val p = try { task() } catch (e: Exception) { null }
            a.runOnUiThread { ui.toast(if (p != null) "Saved to $p" else "Export failed") }
        }.start()
    }

    override fun refresh() { box.removeAllViews(); fill(box) }

    /** Adds the export sections to [box] (used by the combined Backup & Export page). */
    fun fill(box: LinearLayout) {
        box.addView(ui.section("Quick backup", Ic.DATABASE))
        box.addView(ui.iconCard(Ic.DATABASE, Ui.VIOLET, "Full Backup", "All trips, GPS data, fuel, maintenance & expenses", Ui.CARD) {
            work("Creating backup…") {
                val name = Backup.fileName()
                val os = Exporter.open(a, name, "application/octet-stream")
                if (os == null) null else { Backup.write(a.applicationContext, os); "Downloads/CarOBD/$name" }
            }
        }, ui.lp(6))
        box.addView(ui.iconCard(Ic.CAR, Ui.ACC, "Vehicle Backup", "Back up selected vehicles and their data", Ui.CARD) { vehicleBackup() }, ui.lp(6))
        box.addView(ui.tv("Save all your data to a file you can restore later. Restore it with the options below.", 11.5f, Ui.DIM))

        box.addView(ui.section("Automatic Export", Ic.CLOCK))
        box.addView(ui.iconCard(Ic.REFRESH, Ui.GOOD, "Export When a Trip Ends", if (Prefs.autoExport) "On" else "Off", Ui.CARD) { a.show("AutoExport") }, ui.lp(6))
        box.addView(ui.tv("Save a copy of every trip the moment it ends.", 11.5f, Ui.DIM))

        val ics = mapOf("trips" to Ic.ROUTE, "fuel" to Ic.FUEL, "maint" to Ic.WRENCH, "expense" to Ic.DOC, "obd" to Ic.CHART)
        for ((k, title) in ExportTables.kinds) {
            box.addView(ui.section(title, ics[k]))
            box.addView(ui.btn("Export as CSV", Ui.CARD) { go(k, false) }, ui.lp(4))
            box.addView(ui.btn("Export as PDF", Ui.CARD) { go(k, true) }, ui.lp(4))
            if (k == "obd") box.addView(ui.tv("Per-trip engine data from your OBD adapter (RPM, load, temperatures, fuel). Only trips recorded with an adapter are included.", 11.5f, Ui.DIM))
        }
    }

    private fun go(kind: String, pdf: Boolean) {
        val v = ObdManager.vehicle
        work("Exporting…") { ExportTables.write(a, ExportTables.build(kind, v), "carobd_${kind}_${stamp()}", pdf) }
    }

    private fun vehicleBackup() {
        val list = Db.vehicles()
        if (list.isEmpty()) { ui.toast("No vehicles yet."); return }
        val sel = BooleanArray(list.size) { list[it].id == ObdManager.vehicle.id }
        AlertDialog.Builder(a).setTitle("Vehicle Backup")
            .setMultiChoiceItems(list.map { it.title }.toTypedArray(), sel) { _, i, on -> sel[i] = on }
            .setPositiveButton("Back up") { _, _ ->
                val chosen = list.filterIndexed { i, _ -> sel[i] }
                if (chosen.isEmpty()) return@setPositiveButton
                work("Creating backup…") {
                    var last: String? = null
                    for (v in chosen) {
                        val o = JSONObject().put("app", "CarOBD").put("kind", "vehicle").put("version", AppInfo.VERSION).put("time", System.currentTimeMillis())
                            .put("vehicle", JSONObject(v.toJson()))
                            .put("trips", JSONArray().also { arr -> Db.trips(v.id, 0, 100000).forEach { t -> arr.put(JSONObject(t.toJson()).put("start", t.start).put("end", t.end)) } })
                            .put("fuel", JSONArray().also { arr -> Db.fuelLogsAll(v.id).forEach { l -> arr.put(JSONObject().put("t", l.t).put("odo", l.odo).put("qty", l.qty).put("cost", l.cost).put("full", l.full).put("gas", l.gas).put("station", l.station).put("note", l.note)) } })
                            .put("maintenance", JSONArray().also { arr -> Db.records(v.id).forEach { r -> arr.put(JSONObject().put("t", r.t).put("name", r.name).put("odo", r.odo).put("cost", r.cost).put("note", r.note)) } })
                        val nm = v.name.replace(Regex("[^A-Za-z0-9]+"), "_")
                        last = Exporter.writeText(a, "carobd_vehicle_${nm}_${stamp()}.json", "application/json", o.toString(1))
                    }
                    last
                }
            }.setNegativeButton("Cancel", null).show()
    }
}

class AutoExportPage(a: MainActivity) : Page(a) {
    override val parent = "Backup"
    private lateinit var box: LinearLayout
    override fun build(): View { box = ui.col(); return ui.scroll(box) }
    override fun onShow() { refresh() }

    override fun refresh() {
        box.removeAllViews()
        box.addView(ui.section("Export When a Trip Ends", Ic.REFRESH))
        val on = ui.check("Export When a Trip Ends", Prefs.autoExport)
        on.setOnCheckedChangeListener { _, v -> Prefs.autoExport = v }
        box.addView(on, ui.lp(6))
        box.addView(ui.tv("Every trip is saved to Downloads/CarOBD as soon as it ends – after a normal stop, a manual stop or a lost connection.", 11.5f, Ui.DIM))
        box.addView(ui.section("Files", Ic.DOC))
        val f = AutoExport.formats.toMutableSet()
        for ((k, label) in listOf("csv" to "CSV (summary)", "gpx" to "GPX (route)", "pdf" to "PDF (summary)")) {
            val sw = ui.check(label, k in f)
            sw.setOnCheckedChangeListener { _, v -> if (v) f += k else f -= k; AutoExport.setFormats(f) }
            box.addView(sw, ui.lp(4))
        }
    }
}
