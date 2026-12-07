package com.dilip.carobd

import android.app.AlertDialog
import android.app.DatePickerDialog
import android.app.TimePickerDialog
import android.graphics.Color
import android.text.Editable
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import java.util.Calendar
import java.util.Locale

private const val MISSED = "[missed]"

/** Per-fill derived numbers used by the list, stats and charts. */
class FillInfo(val log: FuelLog, val sinceKm: Double, val econ: Double?, val tripCost: Double, val tripFuel: Double, val tripN: Int)

object FuelMath {
    fun analyse(vid: Long, logs: List<FuelLog>): List<FillInfo> {
        val asc = logs.sortedWith(compareBy({ it.t }, { it.odo }))
        val trips = Db.trips(vid)
        val out = ArrayList<FillInfo>()
        var prev: FuelLog? = null
        var prevFull: FuelLog? = null
        var qtySinceFull = 0.0
        for (l in asc) {
            var econ: Double? = null
            if (prevFull != null) qtySinceFull += l.qty
            if (l.full) {
                val p = prevFull
                if (p != null && !l.note.contains(MISSED) && l.odo > p.odo && qtySinceFull > 0) econ = (l.odo - p.odo) / qtySinceFull
                prevFull = l; qtySinceFull = 0.0
            }
            if (l.note.contains(MISSED)) { prevFull = if (l.full) l else null; qtySinceFull = 0.0 }
            val from = prev?.t ?: 0L
            val tr = if (prev == null) emptyList() else trips.filter { it.start >= from && it.start < l.t }
            out += FillInfo(l, if (prev != null && l.odo > prev.odo) l.odo - prev.odo else 0.0, econ,
                tr.sumOf { it.cost }, tr.sumOf { it.fuel }, tr.size)
            prev = l
        }
        return out.reversed()
    }

    /** Re-prices every trip with the price of the latest fill-up made before it started. */
    fun repriceTrips(vid: Long) {
        val fills = Db.fuelLogs(vid).filter { it.qty > 0 && it.cost > 0 }.sortedBy { it.t }
        if (fills.isEmpty()) return
        for (t in Db.trips(vid)) {
            val f = fills.lastOrNull { it.t <= t.start } ?: fills.first()
            val price = f.cost / f.qty
            if (kotlin.math.abs(price - t.fuelPrice) > 0.001) { t.fuelPrice = price; try { Db.updateTrip(t) } catch (_: Exception) {} }
        }
    }
}

/* ============================ Fill-ups list ============================ */

class FuelPage(a: MainActivity) : Page(a) {
    override val parent: String? = null
    private lateinit var box: LinearLayout
    private var mode = 0

    override fun build(): View { box = ui.col(); return ui.scroll(box) }

    companion object { const val REQ_IMPORT = 93; const val REQ_EXPORT = 94 }
    private var exportBytes = ByteArray(0)
    private var exportCount = 0

    private var exportCsv = false

    /** Asks for the format (Excel or CSV), then for the place to save it. */
    private fun pickExport() {
        val v = ObdManager.vehicle
        val logs = Db.fuelLogs(v.id)
        if (logs.isEmpty()) { ui.toast("No fill-ups to export"); return }
        AlertDialog.Builder(a).setTitle("Export fuel log")
            .setItems(arrayOf("Excel (.xlsx)", "CSV (.csv)")) { _, which -> exportAs(which == 1) }
            .setNegativeButton("Cancel", null).show()
    }

    private fun exportAs(csv: Boolean) {
        val v = ObdManager.vehicle
        val logs = Db.fuelLogs(v.id)
        val day = ui.date(System.currentTimeMillis(), "yyyy-MM-dd")
        exportCsv = csv
        exportBytes = if (csv) FuelImport.export(v.name.ifBlank { "My car" }, logs).toByteArray(Charsets.UTF_8)
                      else FuelImport.exportXlsx(v.name.ifBlank { "My car" }, logs, "fuel-log-$day")
        exportCount = logs.size
        val i = android.content.Intent(android.content.Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(android.content.Intent.CATEGORY_OPENABLE)
            type = if (csv) "text/csv" else "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
            putExtra(android.content.Intent.EXTRA_TITLE, "fuel-log-$day." + if (csv) "csv" else "xlsx")
        }
        @Suppress("DEPRECATION") a.startActivityForResult(i, REQ_EXPORT)
    }

    /** Called with the place the user chose: writes the file there. */
    fun exportPicked(uri: android.net.Uri?) {
        if (uri == null) return
        val ok = try { a.contentResolver.openOutputStream(uri, "wt")?.use { it.write(exportBytes) } != null } catch (_: Exception) { false }
        ui.toast(if (ok) "Fuel log saved ($exportCount fill-ups)" else "Could not save the file")
    }

    private fun pickImport() {
        val i = android.content.Intent(android.content.Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(android.content.Intent.CATEGORY_OPENABLE); type = "*/*"
            putExtra(android.content.Intent.EXTRA_MIME_TYPES, arrayOf("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", "application/vnd.ms-excel", "text/csv", "text/comma-separated-values", "text/plain", "application/csv", "application/octet-stream", "application/zip"))
        }
        @Suppress("DEPRECATION") a.startActivityForResult(i, REQ_IMPORT)
    }

    /** Called with the chosen file: reads it, shows what was found, and imports after confirmation. */
    fun importPicked(uri: android.net.Uri?) {
        if (uri == null) return
        val text = try { a.contentResolver.openInputStream(uri)?.use { FuelImport.decodeAny(it.readBytes()) } } catch (_: Exception) { null }
        if (text == null) { ui.toast("Could not read that file"); return }
        val p = FuelImport.parse(text)
        if (p.rows.isEmpty()) { AlertDialog.Builder(a).setTitle("Import fuel log").setMessage(if (p.note.isNotEmpty()) p.note else "No fill-ups found in this file" + if (p.skipped > 0) " (${p.skipped} rows could not be read: check the date and number columns)" else "").setPositiveButton("OK", null).show(); return }
        val v = ObdManager.vehicle
        val dup = FuelImport.duplicates(v.id, p.rows)
        val first = p.rows.minOf { it.t }; val last = p.rows.maxOf { it.t }
        val msg = "${p.rows.size} fill-ups found (${ui.date(first, "dd MMM yyyy")} to ${ui.date(last, "dd MMM yyyy")})\n" +
            "%.1f litres · %s\n".format(Locale.US, p.rows.sumOf { it.qty }, ui.money(p.rows.sumOf { it.cost })) +
            (if (dup > 0) "$dup already in your log will be skipped\n" else "") +
            (if (p.skipped > 0) "${p.skipped} unreadable rows ignored\n" else "") + (if (p.note.isNotEmpty()) p.note + "\n" else "") +
            "\nImport into ${v.name.ifBlank { "this vehicle" }}?"
        AlertDialog.Builder(a).setTitle("Import fuel log").setMessage(msg)
            .setPositiveButton("Import") { _, _ -> val r = FuelImport.import(v.id, p.rows); ui.toast("Imported ${r.added} fill-ups" + if (r.duplicates > 0) ", skipped ${r.duplicates} duplicates" else ""); onShow() }
            .setNegativeButton("Cancel", null).show()
    }

    override fun onShow() {
        box.removeAllViews()
        val v = ObdManager.vehicle
        val u = v.spec.unit
        val logs = Db.fuelLogs(v.id)
        val info = FuelMath.analyse(v.id, logs)

        // header: one "more" button with Import, Export and Add, like the Drives page
        box.addView(LinearLayout(a).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(ui.tv("Fill-ups", 30f, Ui.WHITE, true), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            addView(ui.tv("⋯", 17f, Ui.WHITE, true).apply {
                gravity = Gravity.CENTER
                background = android.graphics.drawable.GradientDrawable().apply { shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(Color.parseColor("#1AFFFFFF")) }
                contentDescription = "More"; tag = "fuel_more"
                setOnClickListener { v ->
                    val pm = android.widget.PopupMenu(a, v)
                    pm.menu.add(0, 1, 0, "Import fuel log"); pm.menu.add(0, 2, 1, "Export fuel log"); pm.menu.add(0, 3, 2, "Add fill-up")
                    pm.setOnMenuItemClickListener {
                        when (it.itemId) { 1 -> pickImport(); 2 -> pickExport(); 3 -> { a.selectedFuelId = 0; a.show("FuelAdd") } }; true
                    }
                    pm.show()
                }
                ui.pressAnim(this)
            }, LinearLayout.LayoutParams(ui.dp(40), ui.dp(40)))
        })
        box.addView(ui.row(
            *listOf(Triple(0, "List", Ic.DOC), Triple(1, "Stats", Ic.CHART), Triple(2, "Charts", Ic.PULSE)).map { (m, l, _) ->
                ui.btn(l, if (m == mode) Ui.ACC else Ui.CARD) { mode = m; onShow() }
            }.toTypedArray()), ui.lp(8))

        if (logs.isEmpty() && Db.gasLogs(v.id).isEmpty()) {            box.addView(ui.iconCard(Ic.FUEL, Ui.ORANGE, "No fill-ups yet", "Tap + to add your first one") { a.selectedFuelId = 0; a.show("FuelAdd") }, ui.lp(14))
            return
        }
        when (mode) { 0 -> { list(info, u); gasList(v) }; 1 -> stats(info, u, v); else -> charts(info, u) }
    }

    private fun list(info: List<FillInfo>, u: String) {
        val avg = info.mapNotNull { it.econ }.average().takeIf { !it.isNaN() }
        val byMonth = info.groupBy { ui.date(it.log.t, "MMMM yyyy") }
        val (c1, d1) = ui.stat(Ic.DATABASE, "Total spent", Ui.ORANGE); d1.text = ui.money(info.sumOf { it.log.cost })
        val (c2, d2) = ui.stat(Ic.LEAF, "Avg economy", Ui.GOOD); d2.text = avg?.let { "%.1f".format(Locale.US, it) } ?: "--"
        val last = info.maxByOrNull { it.log.t }?.log
        val (c3, d3) = ui.stat(Ic.CALENDAR, "Last fill-up", Ui.CYAN); d3.text = last?.let { ui.date(it.t, "dd MMM") } ?: "--"
        box.addView(ui.row(c1, c2, c3), ui.lp(12))
        var month = ""
        for (f in info) {
            val l = f.log
            val m = ui.date(l.t, "MMMM yyyy")
            if (m != month) {
                month = m
                val g = byMonth[m].orEmpty()
                box.addView(LinearLayout(a).apply {
                    gravity = Gravity.CENTER_VERTICAL
                    addView(ui.tv(m, 16f, Ui.WHITE, true), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                    addView(ui.tv("${ui.money(g.sumOf { it.log.cost })} · %.1f %s · ${g.size} fill-up${if (g.size == 1) "" else "s"}".format(Locale.US, g.sumOf { it.log.qty }, u), 12f, Ui.DIM))
                }, ui.lp(16))
            }
            val ppu = if (l.qty > 0) l.cost / l.qty else 0.0
            val card = LinearLayout(a).apply {
                orientation = LinearLayout.VERTICAL
                background = ui.rounded(Ui.CARD, 22)
                setPadding(ui.dp(14), ui.dp(14), ui.dp(14), ui.dp(12))
                // top row
                addView(LinearLayout(a).apply {
                    gravity = Gravity.CENTER_VERTICAL
                    addView(ui.badge(Ic.FUEL, Ui.VIOLET, 48), LinearLayout.LayoutParams(ui.dp(48), ui.dp(48)).apply { rightMargin = ui.dp(12) })
                    addView(ui.vbox().apply {
                        addView(ui.tv(ui.date(l.t, "dd-MM-yyyy"), 17f, Ui.WHITE, true))
                        addView(ui.tv(ui.money(l.cost).let { "$it" }, 19f, Ui.WHITE, true))
                    }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                    addView(ui.vbox().apply {
                        gravity = Gravity.END
                        addView(ui.tv("%,.0f km".format(l.odo), 17f, Ui.WHITE, true).apply { gravity = Gravity.END })
                        if (f.sinceKm > 0) addView(ui.chip(Units.dStr(f.sinceKm), Ui.VIOLET), ui.lp(4))
                    })
                })
                addView(View(a).apply { setBackgroundColor(Color.parseColor("#3A3A4C")) }, LinearLayout.LayoutParams(Ui.MATCH, 1).apply { topMargin = ui.dp(10); bottomMargin = ui.dp(8) })
                addView(infoRow(Ic.DROP, Ui.VIOLET, "%.2f %s → ${Prefs.currency}%.2f/%s%s".format(Locale.US, l.qty, u, ppu, u, if (l.full) "" else "  (partial)"), Ui.WHITE))
                val econCol = f.econ?.let { e -> if (avg != null && e < avg * 0.95) Ui.BAD else Ui.GOOD } ?: Ui.DIM
                addView(LinearLayout(a).apply {
                    gravity = Gravity.CENTER_VERTICAL
                    addView(ui.iconView(Ic.CHART, Ui.VIOLET, 18), LinearLayout.LayoutParams(ui.dp(18), ui.dp(18)).apply { rightMargin = ui.dp(10) })
                    addView(ui.tv(f.econ?.let { "%.2f km/%s".format(Locale.US, it, u) } ?: "-- km/$u", 15f, econCol, true))
                    // percentage of the rated mileage for this tank
                    if (f.econ != null && ObdManager.vehicle.ratedKmpl > 0) addView(ui.tv(" · %.0f%%".format(Locale.US, f.econ / ObdManager.vehicle.ratedKmpl * 100), 13f, Ui.DIM))
                    addView(ui.iconView(Ic.DATABASE, Ui.VIOLET, 18), LinearLayout.LayoutParams(ui.dp(18), ui.dp(18)).apply { leftMargin = ui.dp(16); rightMargin = ui.dp(8) })
                    addView(ui.tv(if (f.sinceKm > 0 && l.cost > 0) "${Prefs.currency}%.3f/${Units.distLabel}".format(Locale.US, l.cost / Units.km(f.sinceKm)) else "--", 15f, Ui.DIM))
                }, ui.lp(8))
                if (l.station.isNotEmpty() || l.lat != null) addView(infoRow(Ic.PIN, Ui.ORANGE, l.station.ifEmpty { "Location saved" }, Ui.WHITE), ui.lp(8))
                if (l.receipt.isNotEmpty()) addView(LinearLayout(a).apply {
                    gravity = Gravity.CENTER_VERTICAL
                    addView(ui.chip("Receipt attached", Ui.GOOD, Ic.DOC))
                }, ui.lp(8))
                if (f.tripN > 0) addView(infoRow(Ic.ROUTE, Ui.CYAN, "OBD trips ${f.tripN} · %.1f %s · ${Prefs.currency}%.0f".format(Locale.US, f.tripFuel, u, f.tripCost), Ui.CYAN), ui.lp(8))
            }
            card.setOnClickListener { a.selectedFuelId = l.id; a.show("FuelAdd") }
            ui.pressAnim(card)
            box.addView(ui.swipeDelete(card, "Delete this fill-up?", "${ui.date(l.t, "dd MMM yyyy")} · ${ui.money(l.cost)}" + if (l.receipt.isNotEmpty()) " (the attached receipt is removed too)" else "") {
                Receipts.delete(a, l.receipt)
                Db.deleteFuel(l.id); FuelMath.repriceTrips(ObdManager.vehicle.id); onShow()
            }, ui.lp(8))
        }
    }

    /** Fill-ups into the second (gas) tank of a bi-fuel car. */
    private fun gasList(v: Vehicle) {
        val gs = v.gasSpec ?: return
        val rows = Db.gasLogs(v.id)
        if (rows.isEmpty()) return
        box.addView(ui.section("${gs.name} tank", Ic.FUEL))
        for (l in rows) {
            val ppu = if (l.qty > 0) l.cost / l.qty else 0.0
            val card = LinearLayout(a).apply {
                orientation = LinearLayout.VERTICAL
                background = ui.rounded(Ui.CARD, 22)
                setPadding(ui.dp(14), ui.dp(14), ui.dp(14), ui.dp(12))
                addView(LinearLayout(a).apply {
                    gravity = Gravity.CENTER_VERTICAL
                    addView(ui.badge(Ic.FUEL, Ui.CYAN, 48), LinearLayout.LayoutParams(ui.dp(48), ui.dp(48)).apply { rightMargin = ui.dp(12) })
                    addView(ui.vbox().apply {
                        addView(ui.tv(ui.date(l.t, "dd-MM-yyyy"), 17f, Ui.WHITE, true))
                        addView(ui.tv(ui.money(l.cost), 19f, Ui.WHITE, true))
                    }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                    addView(ui.tv("%,.0f km".format(l.odo), 17f, Ui.WHITE, true))
                })
                addView(infoRow(Ic.DROP, Ui.CYAN, "%.2f %s → ${Prefs.currency}%.2f/%s".format(Locale.US, l.qty, gs.unit, ppu, gs.unit), Ui.WHITE), ui.lp(8))
                if (l.station.isNotEmpty()) addView(infoRow(Ic.PIN, Ui.ORANGE, l.station, Ui.WHITE), ui.lp(8))
            }
            card.setOnClickListener { a.selectedFuelId = l.id; a.show("FuelAdd") }
            ui.pressAnim(card)
            box.addView(ui.swipeDelete(card, "Delete this ${gs.name} fill-up?", "${ui.date(l.t, "dd MMM yyyy")} · ${ui.money(l.cost)}") {
                Receipts.delete(a, l.receipt); Db.deleteFuel(l.id); onShow()
            }, ui.lp(8))
        }
    }

    private fun infoRow(ic: Ic, col: Int, text: String, tcol: Int) = LinearLayout(a).apply {
        gravity = Gravity.CENTER_VERTICAL
        addView(ui.iconView(ic, col, 18), LinearLayout.LayoutParams(ui.dp(18), ui.dp(18)).apply { rightMargin = ui.dp(10) })
        addView(ui.tv(text, 15f, tcol))
    }

    private var statTab = 0

    /** Purple header card with big icons, like the Fuelio stats page. */
    private fun hero(vararg icons: Ic): View = LinearLayout(a).apply {
        gravity = Gravity.CENTER
        background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TL_BR, intArrayOf(Color.parseColor("#9B7BFF"), Color.parseColor("#7A55E8"))).apply { cornerRadius = ui.dp(20).toFloat() }
        for ((i, ic) in icons.withIndex()) addView(ui.iconView(ic, if (i == 0) Ui.WHITE else Color.parseColor("#FFD9E0"), if (i == 0) 52 else 40), LinearLayout.LayoutParams(ui.dp(if (i == 0) 64 else 52), ui.dp(if (i == 0) 64 else 52)).apply { leftMargin = ui.dp(10); rightMargin = ui.dp(10) })
        minimumHeight = ui.dp(110)
    }

    private fun card(vararg rows: View): LinearLayout = LinearLayout(a).apply {
        orientation = LinearLayout.VERTICAL
        background = ui.rounded(Ui.CARD, 18); setPadding(ui.dp(16), ui.dp(14), ui.dp(16), ui.dp(14))
        for (r in rows) addView(r)
    }

    private fun cell(ic: Ic?, value: String, caption: String, color: Int = Ui.VIOLET, arrow: Pair<String, Int>? = null): LinearLayout = LinearLayout(a).apply {
        orientation = LinearLayout.VERTICAL
        addView(LinearLayout(a).apply {
            gravity = Gravity.CENTER_VERTICAL
            if (ic != null) addView(ui.iconView(ic, color, 18), LinearLayout.LayoutParams(ui.dp(20), ui.dp(20)).apply { rightMargin = ui.dp(6) })
            if (arrow != null) addView(ui.tv(arrow.first, 16f, arrow.second, true), LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { rightMargin = ui.dp(6) })
            addView(ui.tv(value, 15f, Ui.WHITE, true))
        })
        if (caption.isNotEmpty()) addView(ui.tv(caption, 11f, Ui.DIM), LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { topMargin = ui.dp(3) })
        layoutParams = LinearLayout.LayoutParams(0, Ui.WRAP, 1f)
    }

    private fun divider(): View = View(a).apply {
        setBackgroundColor(Ui.STROKE)
        layoutParams = LinearLayout.LayoutParams(Ui.MATCH, ui.dp(1)).apply { topMargin = ui.dp(12); bottomMargin = ui.dp(12) }
    }

    private fun top(v: View, dp: Int = 12): View { v.layoutParams = LinearLayout.LayoutParams(Ui.MATCH, Ui.WRAP).apply { topMargin = ui.dp(dp) }; return v }

    private fun grid(vararg cells: View): LinearLayout = LinearLayout(a).apply {
        orientation = LinearLayout.HORIZONTAL
        for (c in cells) addView(c)
    }

    private fun head(title: String, big: String): View = LinearLayout(a).apply {
        orientation = LinearLayout.VERTICAL
        addView(ui.tv(title, 14f, Ui.DIM))
        addView(ui.tv(big, 24f, Ui.WHITE, true), LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { topMargin = ui.dp(4); bottomMargin = ui.dp(10) })
    }

    private fun gap(top: Int = 14) = ui.lp(top)

    /** Four cells: this year / this month on one line, previous year / previous month on the next. */
    private fun periods(p: Period, f: (Double) -> String, ic: Ic?, trend: Boolean = false, color: Int = Ui.VIOLET): View = LinearLayout(a).apply {
        orientation = LinearLayout.VERTICAL
        fun arrow(cur: Double, prev: Double): Pair<String, Int>? {
            if (!trend || prev <= 0) return null
            val ch = (cur - prev) / prev
            return when { ch < -0.05 -> "↘" to Ui.GOOD; ch > 0.05 -> "↗" to Ui.BAD; else -> "→" to Ui.DIM }
        }
        fun c(value: Double, caption: String, prev: Double): LinearLayout = cell(if (trend) null else ic, f(value), caption, color, arrow(value, prev))
        addView(grid(c(p.thisYear, "This year", p.prevYear), c(p.thisMonth, "This month", p.prevMonth)))
        addView(top(grid(cell(null, f(p.prevYear), "Previous year"), cell(null, f(p.prevMonth), "Previous month"))))
    }

    private fun small(title: String): View = ui.tv(title.uppercase(), 11f, Ui.DIM, true).apply { layoutParams = LinearLayout.LayoutParams(0, Ui.WRAP, 1f) }

    private fun stats(info: List<FillInfo>, u: String, v: Vehicle) {
        val r = FuelStats.compute(info)
        val cur = Prefs.currency
        fun m(x: Double?) = x?.let { "$cur%,.2f".format(Locale.US, it) } ?: "--"
        fun l(x: Double?) = x?.let { "%,.2f $u".format(Locale.US, it).replace(".00 ", " ") } ?: "--"
        fun l1(x: Double) = "%,.1f $u".format(Locale.US, x).replace(".0 ", " ")
        fun km(x: Double?) = x?.let { Units.dStr(it, 0) } ?: "--"
        fun kmx(x: Double?) = x?.let { Units.dStr(it, 1) } ?: "--"
        fun ec(x: Double?) = x?.let { "%.2f ${Units.label("km")}/$u".format(Locale.US, Units.km(it)) } ?: "--"
        box.addView(ui.row(
            *listOf("Fill-ups", "Costs", "Distance").mapIndexed { i, t -> ui.btn(t, if (i == statTab) Ui.ACC else Ui.CARD) { statTab = i; onShow() } }.toTypedArray()), ui.lp(10))
        when (statTab) {
            0 -> {
                box.addView(hero(Ic.FUEL, Ic.DROP), ui.lp(12))
                box.addView(card(head("Fill-ups", "${r.count.total.toInt()}"), periods(r.count, { "%.0f".format(it) }, Ic.FUEL)), gap())
                box.addView(card(head("Fuel", l(r.qty.total)), periods(r.qty, { l1(it) }, Ic.DROP),
                    divider(), grid(cell(Ic.DOWNLOAD, l(r.minFill), "Min fill-up"), cell(Ic.UPLOAD, l(r.maxFill), "Max fill-up"))), gap())
                val rt = v.ratedKmpl
                val vsRated = if (rt > 0 && r.econAvg != null) ui.tv("Rated %.1f km/%s · your tanks average %.0f %% of it".format(Locale.US, rt, u, r.econAvg / rt * 100), 12.5f,
                    if (r.econAvg >= rt) Ui.GOOD else if (r.econAvg >= rt * 0.85) Ui.WARN else Ui.BAD) else View(a)
                box.addView(card(head("Average fuel consumption", ec(r.econAvg)), vsRated,
                    top(grid(cell(Ic.LEAF, ec(r.econBest), "Best fuel consumption", Ui.GOOD), cell(Ic.WARN, ec(r.econWorst), "Worst fuel consumption", Ui.BAD)))), gap())
                calibration(info, u, v)
            }
            1 -> {
                box.addView(hero(Ic.FUEL, Ic.DATABASE), ui.lp(12))
                box.addView(card(head("Costs", "$cur%,.2f".format(Locale.US, r.cost.total)), periods(r.cost, { "$cur%,.2f".format(Locale.US, it) }, null, trend = true)), gap())
                box.addView(card(grid(small("Bills"), small("Fuel price")),
                    top(grid(cell(Ic.DATABASE, m(r.lowBill), "Lowest bill", Ui.GOOD), cell(Ic.FUEL, m(r.bestPrice), "Best price", Ui.GOOD))),
                    top(grid(cell(Ic.DATABASE, m(r.highBill), "Highest bill", Ui.BAD), cell(Ic.FUEL, m(r.worstPrice), "Worst price", Ui.BAD)))), gap())
                box.addView(card(head("Average cost per kilometre", r.ckmAvg?.let { "$cur%.3f/km".format(Locale.US, it) } ?: "--"),
                    top(grid(cell(Ic.DATABASE, r.ckmBest?.let { "$cur%.3f/km".format(Locale.US, it) } ?: "--", "Best cost per kilometre", Ui.GOOD),
                        cell(Ic.DATABASE, r.ckmWorst?.let { "$cur%.3f/km".format(Locale.US, it) } ?: "--", "Worst cost per kilometre", Ui.BAD)))), gap())
                box.addView(card(grid(small("Average cost per day"), small("Average cost per month")),
                    top(grid(cell(Ic.DATABASE, m(r.costPerDay), "", Ui.BAD), cell(Ic.DATABASE, m(r.costPerMonth), "", Ui.BAD)), 8)), gap())
                val trips = info.sumOf { it.tripCost }
                if (trips > 0) box.addView(card(head("Cost of OBD-recorded trips", ui.money(trips))), gap())
            }
            else -> {
                box.addView(hero(Ic.CAR, Ic.GAUGE), ui.lp(12))
                box.addView(card(head("Distance driven (first to last fill-up)", km(r.distTotal))), gap())
                box.addView(card(head("Last odo counter value", km(r.lastOdo)), periods(r.dist, { Units.dStr(it, 0) }, Ic.GAUGE)), gap())
                box.addView(card(grid(small("Avg mileage per day"), small("Avg mileage per month")),
                    top(grid(cell(Ic.CAR, kmx(r.kmPerDay), "", Ui.VIOLET), cell(Ic.CAR, kmx(r.kmPerMonth), "", Ui.VIOLET)), 8)), gap())
            }
        }
    }

    private fun calibration(info: List<FillInfo>, u: String, v: Vehicle) {
        val logs = info.map { it.log }
        val ffs = info.filter { it.econ != null }
        if (ffs.size >= 1) {
            val l = ffs.first().log
            val idx = info.indexOfFirst { it.log.id == l.id }
            val pf = info.drop(idx + 1).firstOrNull { it.log.full }?.log
            if (pf != null) {
                val real = logs.filter { it.t > pf.t && it.t <= l.t }.sumOf { it.qty }
                val appFuel = Db.trips(v.id, pf.t).filter { it.start < l.t }.sumOf { it.fuel }
                if (appFuel > 0.5 && real > 0) {
                    val factor = (real / appFuel * v.fuelCorr).coerceIn(0.3, 3.0)
                    box.addView(ui.section("Calibration", Ic.SLIDERS))
                    box.addView(LinearLayout(a).apply {
                        orientation = LinearLayout.VERTICAL
                        background = ui.rounded(Ui.CARD, 18); setPadding(ui.dp(14), ui.dp(8), ui.dp(14), ui.dp(10))
                        addView(ui.dotRow("App measured", "%.2f $u".format(appFuel)))
                        addView(ui.dotRow("Real (pump)", "%.2f $u".format(real)))
                        addView(ui.dotRow("Suggested ×", "%.3f".format(factor), null, Ui.GOOD))
                        addView(ui.btn("Apply calibration") { v.fuelCorr = factor; Db.saveVehicle(v); ObdManager.reloadVehicle(); ui.toast("Applied"); onShow() }, ui.lp(6))
                    }, ui.lp(6))
                }
            }
        }
    }

    private fun charts(info: List<FillInfo>, u: String) {
        val r = FuelStats.compute(info)
        val asc = info.sortedWith(compareBy({ it.log.t }, { it.log.odo }))
        val cur = Prefs.currency
        val econ = asc.mapNotNull { it.econ }
        if (econ.size >= 2) {
            box.addView(ui.section("Fuel economy", Ic.LEAF))
            val c = LineChart(a, 150); c.set(econ.map { it.toFloat() }.toFloatArray(), "Economy per fill", " km/$u", Color.parseColor("#3DDC97")); box.addView(c, ui.lp(8))
            val ma = FuelStats.movingAvg(econ, 3)
            val c2 = LineChart(a, 150); c2.set(ma.map { it.toFloat() }.toFloatArray(), "Trend (3-fill average)", " km/$u", Color.parseColor("#00D4E8")); box.addView(c2, ui.lp(8))
        }
        val price = asc.filter { it.log.qty > 0 && it.log.cost > 0 }.map { (it.log.cost / it.log.qty).toFloat() }
        if (price.size >= 2) {
            box.addView(ui.section("Fuel price", Ic.DROP))
            val c = LineChart(a, 150); c.set(price.toFloatArray(), "Price per $u", " $cur", Color.parseColor("#FFB300")); box.addView(c, ui.lp(8))
        }
        val ckm = asc.filter { it.sinceKm > 0 && it.log.cost > 0 }.map { (it.log.cost / it.sinceKm).toFloat() }
        if (ckm.size >= 2) {
            val c = LineChart(a, 150); c.set(ckm.toFloatArray(), "Cost per km", " $cur", Color.parseColor("#FF5C93")); box.addView(c, ui.lp(8))
        }
        val sizes = asc.filter { it.log.qty > 0 }.map { it.log.qty.toFloat() }
        if (sizes.size >= 2) {
            val c = LineChart(a, 150); c.set(sizes.toFloatArray(), "Fill-up size", " $u", Color.parseColor("#8E6BFF")); box.addView(c, ui.lp(8))
        }
        if (r.months.any { it.cost > 0 }) {
            box.addView(ui.section("Last 12 months", Ic.CALENDAR))
            val labels = r.months.map { it.label }
            val b1 = BarChart(a); b1.set(labels, r.months.map { it.cost.toFloat() }, "Spend per month ($cur)"); box.addView(b1, ui.lp(8))
            val b2 = BarChart(a); b2.set(labels, r.months.map { it.qty.toFloat() }, "Fuel per month ($u)"); box.addView(b2, ui.lp(8))
            if (r.months.any { it.km > 0 }) { val b3 = BarChart(a); b3.set(labels, r.months.map { it.km.toFloat() }, "Distance per month (km)"); box.addView(b3, ui.lp(8)) }
            val b4 = BarChart(a); b4.set(labels, r.months.map { it.fills.toFloat() }, "Fill-ups per month"); box.addView(b4, ui.lp(8))
        }
        box.addView(ui.section("Spending split", Ic.DATABASE))
        val dn = DonutView(a)
        val spendTrips = info.sumOf { it.tripCost }
        val spend = info.sumOf { it.log.cost }
        dn.set(listOf(Triple("OBD trips", spendTrips.toFloat(), Ui.CYAN), Triple("Other", (spend - spendTrips).coerceAtLeast(0.0).toFloat(), Ui.VIOLET)), ui.money(spend), "spent")
        box.addView(dn, ui.lp(10))
        if (econ.size < 2 && price.size < 2) box.addView(ui.hint("Add two or more full-tank fill-ups to see more charts.", 13f), ui.lp(12))
    }
}

/* ============================ Add / edit fill-up ============================ */

class FuelAddPage(a: MainActivity) : Page(a) {
    private var gasSel = false
    override val parent = "Fuel"
    private lateinit var box: LinearLayout
    private var tripMeter = false
    private var fields: Array<Any>? = null
    private val cal: Calendar = Calendar.getInstance()
    private var station = ""; private var sLat: Double? = null; private var sLon: Double? = null; private var receipt = ""
    private lateinit var stationEt: EditText
    private lateinit var placeBox: LinearLayout
    private lateinit var receiptBox: LinearLayout
    private var camUri: android.net.Uri? = null
    companion object { const val REQ_CAM = 91; const val REQ_PICK = 92 }

    override fun build(): View { box = ui.col(); return ui.scroll(box) }

    override fun onShow() {
        box.removeAllViews()
        val v = ObdManager.vehicle
        val u = v.spec.unit
        val all = Db.fuelLogsAll(v.id)
        val existing = all.firstOrNull { it.id == a.selectedFuelId }
        gasSel = existing?.gas == true
        val others = all.filter { it.id != existing?.id }
        val lastOdo = others.maxOfOrNull { it.odo } ?: v.odoKm
        cal.timeInMillis = existing?.t ?: System.currentTimeMillis()
        tripMeter = false
        station = existing?.station ?: ""; sLat = existing?.lat; sLon = existing?.lon; receipt = existing?.receipt ?: ""
        if (existing == null) Loc.here(a, false)?.let { sLat = it.first; sLon = it.second }

        box.addView(ui.row(
            ui.btn("Cancel", Ui.CARD) { if (receipt != existing?.receipt) Receipts.delete(a, receipt); a.show("Fuel") },
            ui.btn(if (existing == null) "Save" else "Update", Ui.GOOD) { save(existing, lastOdo) }
        ), ui.lp(2))
        box.addView(ui.tv(if (existing == null) "New fill-up" else "Edit fill-up", 26f, Ui.WHITE, true), ui.lp(10))

        // odometer / trip meter
        val seg0 = ui.btn("Odo counter", Ui.ACC) {}
        val seg1 = ui.btn("Trip meter", Ui.CARD) {}
        val odo = ui.edit("0", existing?.let { "%.0f".format(Locale.US, it.odo) } ?: "", true)
        val odoLabel = ui.tv("Odo counter (km)", 14f, Ui.WHITE)
        val last = ui.tv("Last value: %,.0f km".format(lastOdo), 12f, Ui.DIM)
        fun paint() {
            seg0.background = ui.rounded(if (!tripMeter) Ui.ACC else Ui.CARD, 12); seg1.background = ui.rounded(if (tripMeter) Ui.ACC else Ui.CARD, 12)
            odoLabel.text = if (tripMeter) "Trip meter (km since last fill-up)" else "Odo counter (km)"
        }
        seg0.setOnClickListener { tripMeter = false; paint() }
        seg1.setOnClickListener { tripMeter = true; paint() }
        val card1 = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; background = ui.rounded(Ui.CARD, 20); setPadding(ui.dp(14), ui.dp(14), ui.dp(14), ui.dp(14)) }
        card1.addView(ui.row(seg0, seg1))
        card1.addView(odoLabel, ui.lp(12)); card1.addView(odo, ui.lp(4)); card1.addView(last, ui.lp(4))

        val gsp = v.gasSpec
        val tankSeg0 = ui.btn("Petrol tank".let { if (v.spec.diesel) "Diesel tank" else it }, Ui.ACC) {}
        val tankSeg1 = ui.btn("${gsp?.name ?: "Gas"} tank", Ui.CARD) {}
        val qty = ui.edit("0", existing?.let { "%.2f".format(Locale.US, it.qty) } ?: "", true)
        val price = ui.edit("0", if (existing != null && existing.qty > 0) "%.2f".format(Locale.US, existing.cost / existing.qty) else "%.2f".format(Locale.US, v.fuelPrice), true)
        val cost = ui.edit("0", existing?.let { "%.2f".format(Locale.US, it.cost) } ?: "", true)
        val qtyRow = ui.labeled("Fuel ($u)", qty); val priceRow = ui.labeled("Fuel price (${Prefs.currency}/$u)", price)
        fun paintTank() {
            tankSeg0.background = ui.rounded(if (!gasSel) Ui.ACC else Ui.CARD, 12); tankSeg1.background = ui.rounded(if (gasSel) Ui.ACC else Ui.CARD, 12)
            val un = if (gasSel) (gsp?.unit ?: u) else u
            (qtyRow.getChildAt(0) as TextView).text = (if (gasSel) "${gsp?.name} ($un)" else "Fuel ($un)")
            (priceRow.getChildAt(0) as TextView).text = "Fuel price (${Prefs.currency}/$un)"
        }
        if (gsp != null) {
            tankSeg0.setOnClickListener { gasSel = false; if (existing == null) price.setText("%.2f".format(Locale.US, v.fuelPrice)); paintTank() }
            tankSeg1.setOnClickListener { gasSel = true; if (existing == null) price.setText(if (v.gasPrice > 0) "%.2f".format(Locale.US, v.gasPrice) else ""); paintTank() }
            card1.addView(ui.row(tankSeg0, tankSeg1), ui.lp(12))
            paintTank()
        }
        card1.addView(ui.row(qtyRow, priceRow), ui.lp(12))
        card1.addView(ui.labeled("Total cost (${Prefs.currency})", cost), ui.lp(8))
        card1.addView(ui.chip("Auto-calculates any 2 → 3rd", Ui.CYAN, Ic.BOLT), ui.lp(10))
        box.addView(card1, ui.lp(8))
        paint()

        // auto calculation: the field edited least recently is derived from the other two
        val order = ArrayList<EditText>()
        if (existing != null) { order += qty; order += price } else order += price
        var guard = false
        fun calc(changed: EditText) {
            order.remove(changed); order.add(changed)
            if (order.size < 2) return
            val target = listOf(qty, price, cost).firstOrNull { it !in order.takeLast(2) } ?: return
            val q = qty.num(); val p = price.num(); val c = cost.num()
            val res = when (target) {
                cost -> if (q != null && p != null) q * p else null
                price -> if (q != null && c != null && q > 0) c / q else null
                else -> if (c != null && p != null && p > 0) c / p else null
            } ?: return
            guard = true; target.setText("%.2f".format(Locale.US, res)); guard = false
        }
        for (f in listOf(qty, price, cost)) f.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, st: Int, c: Int, af: Int) {}
            override fun onTextChanged(s: CharSequence?, st: Int, b: Int, c: Int) {}
            override fun afterTextChanged(s: Editable?) { if (!guard && f.hasFocus()) calc(f) }
        })

        // date & time
        val dateBtn = ui.btn(ui.date(cal.timeInMillis, "dd MMM yyyy"), Ui.CARD) {}
        val timeBtn = ui.btn(ui.date(cal.timeInMillis, "h:mm a"), Ui.CARD) {}
        dateBtn.setOnClickListener {
            DatePickerDialog(a, { _, y, m, d -> cal.set(y, m, d); dateBtn.text = ui.date(cal.timeInMillis, "dd MMM yyyy") },
                cal.get(Calendar.YEAR), cal.get(Calendar.MONTH), cal.get(Calendar.DAY_OF_MONTH)).show()
        }
        timeBtn.setOnClickListener {
            TimePickerDialog(a, { _, h, mi -> cal.set(Calendar.HOUR_OF_DAY, h); cal.set(Calendar.MINUTE, mi); timeBtn.text = ui.date(cal.timeInMillis, "h:mm a") },
                cal.get(Calendar.HOUR_OF_DAY), cal.get(Calendar.MINUTE), false).show()
        }
        box.addView(ui.section("Date", Ic.CALENDAR))
        box.addView(ui.row(dateBtn, timeBtn), ui.lp(2))

        val full = ui.check("Full tank", existing?.full ?: true)
        val missed = ui.check("Missed previous fill-up", existing?.note?.contains(MISSED) == true)
        val note = ui.edit("Note", existing?.note?.replace(MISSED, "")?.trim() ?: "")
        box.addView(LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL; background = ui.rounded(Ui.CARD, 20); setPadding(ui.dp(14), ui.dp(10), ui.dp(14), ui.dp(10))
            addView(full); addView(missed, ui.lp(8)); addView(note, ui.lp(10))
        }, ui.lp(14))
        fields = arrayOf(odo, qty, price, cost, full, missed, note)
        stationUi(existing)
        receiptUi(existing)
        if (existing != null) box.addView(ui.btn("Delete fill-up", Ui.BAD) {
            AlertDialog.Builder(a).setTitle("Delete this fill-up?")
                .setPositiveButton("Delete") { _, _ -> Receipts.delete(a, existing.receipt); Db.deleteFuel(existing.id); FuelMath.repriceTrips(v.id); a.show("Fuel") }
                .setNegativeButton("Cancel", null).show()
        }, ui.lp(12))
    }

    /* ---------- station (GPS) ---------- */

    private fun stationUi(existing: FuelLog?) {
        stationEt = ui.edit("Petrol station name", station)
        placeBox = ui.vbox()
        val card = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; background = ui.rounded(Ui.CARD, 20); setPadding(ui.dp(14), ui.dp(12), ui.dp(14), ui.dp(12)) }
        card.addView(LinearLayout(a).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(ui.badge(Ic.PIN, Ui.ORANGE, 32), LinearLayout.LayoutParams(ui.dp(32), ui.dp(32)).apply { rightMargin = ui.dp(10) })
            addView(ui.tv("Petrol station", 16f, Ui.WHITE, true))
        })
        card.addView(stationEt, ui.lp(10))
        card.addView(ui.row(
            ui.btn("Use my location", Ui.ORANGE) { captureLocation(true) },
            ui.btn("Clear", Ui.CARD) { sLat = null; sLon = null; renderPlace() }
        ), ui.lp(8))
        card.addView(placeBox, ui.lp(8))
        box.addView(ui.section("Location", Ic.PIN))
        box.addView(card, ui.lp(2))
        renderPlace()
        if (existing == null && sLat != null && station.isEmpty()) lookupName()
    }

    private fun captureLocation(manual: Boolean) {
        val h = Loc.here(a, false)
        if (h == null) { ui.toast(if (Gps.hasPermission(a)) "No GPS fix yet – wait a few seconds outdoors" else "Allow location permission first"); return }
        sLat = h.first; sLon = h.second; renderPlace(); if (manual || stationEt.text.isEmpty()) lookupName()
    }

    private fun lookupName() {
        val la = sLat ?: return; val lo = sLon ?: return
        Receipts.stationNear(la, lo) { n -> if (n != null && stationEt.text.isEmpty() && sLat == la) stationEt.setText(n) }
    }

    private fun renderPlace() {
        placeBox.removeAllViews()
        val la = sLat; val lo = sLon
        if (la == null || lo == null) { placeBox.addView(ui.hint("No location attached – tap \"Use my location\" while at the station.", 12f)); return }
        val map = TileMapView(a); map.setPlace(la, lo, 16)
        placeBox.addView(map, LinearLayout.LayoutParams(Ui.MATCH, ui.dp(140)))
        val addr = ui.tv("%.5f, %.5f".format(Locale.US, la, lo), 12.5f, Ui.WHITE)
        Geo.name(a, la, lo) { addr.text = it }
        placeBox.addView(addr, ui.lp(8))
    }

    /* ---------- receipt photo ---------- */

    @Suppress("UNUSED_PARAMETER") private fun receiptUi(existing: FuelLog?) {
        receiptBox = ui.vbox()
        val card = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; background = ui.rounded(Ui.CARD, 20); setPadding(ui.dp(14), ui.dp(12), ui.dp(14), ui.dp(12)) }
        card.addView(LinearLayout(a).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(ui.badge(Ic.DOC, Ui.GOOD, 32), LinearLayout.LayoutParams(ui.dp(32), ui.dp(32)).apply { rightMargin = ui.dp(10) })
            addView(ui.tv("Receipt", 16f, Ui.WHITE, true))
        })
        card.addView(ui.row(ui.btn("Take photo", Ui.GOOD) { takePhoto() }, ui.btn("Choose image", Ui.CARD) { pickImage() }), ui.lp(8))
        card.addView(receiptBox, ui.lp(8))
        box.addView(ui.section("Receipt", Ic.DOC))
        box.addView(card, ui.lp(2))
        renderReceipt()
    }

    private fun renderReceipt() {
        receiptBox.removeAllViews()
        if (receipt.isEmpty()) { receiptBox.addView(ui.tv("No receipt attached.", 12f, Ui.DIM)); return }
        val bmp = Receipts.bitmap(a, receipt, 700)
        if (bmp == null) { receiptBox.addView(ui.tv("Receipt file not found.", 12f, Ui.BAD)); return }
        receiptBox.addView(android.widget.ImageView(a).apply {
            setImageBitmap(bmp); scaleType = android.widget.ImageView.ScaleType.CENTER_CROP; adjustViewBounds = false
            background = ui.rounded(Ui.SEL, 14); clipToOutline = true
            outlineProvider = object : android.view.ViewOutlineProvider() { override fun getOutline(v: View, o: android.graphics.Outline) { o.setRoundRect(0, 0, v.width, v.height, ui.dp(14).toFloat()) } }
            setOnClickListener { showFull() }
        }, LinearLayout.LayoutParams(Ui.MATCH, ui.dp(190)))
        receiptBox.addView(ui.row(
            ui.btn("View full size", Ui.CARD) { showFull() },
            ui.btn("Remove", Ui.BAD) {
                AlertDialog.Builder(a).setTitle("Remove this receipt?").setPositiveButton("Remove") { _, _ -> receipt = ""; renderReceipt() }.setNegativeButton("Cancel", null).show()
            }
        ), ui.lp(8))
    }

    private fun showFull() {
        val bmp = Receipts.bitmap(a, receipt, 1600) ?: return
        val iv = android.widget.ImageView(a).apply { setImageBitmap(bmp); adjustViewBounds = true; setBackgroundColor(Color.BLACK) }
        AlertDialog.Builder(a).setView(android.widget.ScrollView(a).apply { addView(iv) }).setPositiveButton("Close", null).show()
    }

    private fun takePhoto() {
        try {
            val cv = android.content.ContentValues().apply {
                put(android.provider.MediaStore.Images.Media.DISPLAY_NAME, "carobd_receipt_${System.currentTimeMillis()}.jpg")
                put(android.provider.MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
                if (android.os.Build.VERSION.SDK_INT >= 29) put(android.provider.MediaStore.Images.Media.RELATIVE_PATH, "Pictures/CarOBD")
            }
            camUri = a.contentResolver.insert(android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI, cv)
            val i = android.content.Intent(android.provider.MediaStore.ACTION_IMAGE_CAPTURE).putExtra(android.provider.MediaStore.EXTRA_OUTPUT, camUri)
            @Suppress("DEPRECATION") a.startActivityForResult(i, REQ_CAM)
        } catch (e: Exception) { ui.toast("Camera not available – use Choose image") }
    }

    private fun pickImage() {
        val i = android.content.Intent(android.content.Intent.ACTION_OPEN_DOCUMENT).apply { addCategory(android.content.Intent.CATEGORY_OPENABLE); type = "image/*" }
        @Suppress("DEPRECATION") a.startActivityForResult(i, REQ_PICK)
    }

    fun photoResult(req: Int, ok: Boolean, uri: android.net.Uri?) {
        val src = if (req == REQ_CAM) camUri else uri
        if (!ok || src == null) { if (req == REQ_CAM) camUri?.let { try { a.contentResolver.delete(it, null, null) } catch (_: Exception) {} }; return }
        val name = Receipts.save(a, src)
        if (req == REQ_CAM) try { a.contentResolver.delete(src, null, null) } catch (_: Exception) {}
        if (name == null) { ui.toast("Could not read the image"); return }
        if (receipt.isNotEmpty() && receipt != (Db.fuelLogs(ObdManager.vehicle.id).firstOrNull { it.id == a.selectedFuelId }?.receipt ?: "")) Receipts.delete(a, receipt)
        receipt = name; renderReceipt()
    }

    private fun save(existing: FuelLog?, lastOdo: Double) {
        val f = fields ?: return
        val odoE = f[0] as EditText; val qtyE = f[1] as EditText; val priceE = f[2] as EditText; val costE = f[3] as EditText
        val full = (f[4] as android.widget.Switch).isChecked; val missed = (f[5] as android.widget.Switch).isChecked
        val note = (f[6] as EditText).text.toString().trim()
        val v = ObdManager.vehicle
        val q = qtyE.num(); val o0 = odoE.num()
        val p = priceE.num()
        val c = costE.num() ?: if (q != null && p != null) q * p else null
        if (q == null || q <= 0 || c == null) { ui.toast("Enter fuel quantity and price or cost"); return }
        val odo = if (tripMeter) lastOdo + (o0 ?: 0.0) else (o0 ?: v.odoKm)
        val log = FuelLog(existing?.id ?: 0, v.id, cal.timeInMillis, odo, q, c, full, (note + if (missed) " $MISSED" else "").trim(),
            stationEt.text.toString().trim(), sLat, sLon, receipt, gasSel && v.isDual)
        if (existing != null && existing.receipt.isNotEmpty() && existing.receipt != receipt) Receipts.delete(a, existing.receipt)
        Db.saveFuel(log)
        if (log.gas) { if (c > 0) v.gasPrice = c / q } else if (c > 0) v.fuelPrice = c / q
        if (odo > v.odoKm) v.odoKm = odo
        Db.saveVehicle(v); ObdManager.reloadVehicle()
        if (log.gas) { ui.toast("Saved · ${v.gasSpec?.name ?: "gas"} fill-up · ${Prefs.currency}%.2f/%s".format(Locale.US, c / q, v.gasSpec?.unit ?: "")); a.show("Fuel"); return }
        FuelMath.repriceTrips(v.id)
        val learned = try { AutoLearn.onFill(v.id) } catch (_: Throwable) { null }
        ui.toast("Saved · price ${Prefs.currency}%.2f/%s applied to trips".format(Locale.US, c / q, v.spec.unit) + (if (learned != null) "\n$learned" else ""))
        a.show("Fuel")
    }

}
