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

    private fun pickExport() {
        val v = ObdManager.vehicle
        val logs = Db.fuelLogs(v.id)
        if (logs.isEmpty()) { ui.toast("No fill-ups to export"); return }
        val day = ui.date(System.currentTimeMillis(), "yyyy-MM-dd")
        exportBytes = FuelImport.exportXlsx(v.name.ifBlank { "My car" }, logs, "fuel-log-$day")
        exportCount = logs.size
        val i = android.content.Intent(android.content.Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(android.content.Intent.CATEGORY_OPENABLE)
            type = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
            putExtra(android.content.Intent.EXTRA_TITLE, "fuel-log-$day.xlsx")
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
            putExtra(android.content.Intent.EXTRA_MIME_TYPES, arrayOf("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", "application/octet-stream", "application/zip"))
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

        // header
        val add = ui.iconView(Ic.PLUS, Ui.WHITE, 26).apply {
            background = ui.rounded(Ui.ACC, 26)
            setPadding(ui.dp(11), ui.dp(11), ui.dp(11), ui.dp(11))
            setOnClickListener { a.selectedFuelId = 0; a.show("FuelAdd") }
            ui.pressAnim(this)
        }
        fun round(ic: Ic, desc: String, tag: String, go: () -> Unit) = ui.iconView(ic, Ui.WHITE, 22).apply {
            background = ui.rounded(Ui.CARD, 26)
            setPadding(ui.dp(10), ui.dp(10), ui.dp(10), ui.dp(10))
            contentDescription = desc; this.tag = tag
            setOnClickListener { go() }
            ui.pressAnim(this)
        }
        box.addView(LinearLayout(a).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(ui.tv("Fill-ups", 30f, Ui.WHITE, true), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            addView(round(Ic.DOWNLOAD, "Import fuel log from Excel", "fuel_import") { pickImport() }, LinearLayout.LayoutParams(ui.dp(44), ui.dp(44)).apply { rightMargin = ui.dp(8) })
            addView(round(Ic.UPLOAD, "Export fuel log to Excel", "fuel_export") { pickExport() }, LinearLayout.LayoutParams(ui.dp(44), ui.dp(44)).apply { rightMargin = ui.dp(10) })
            addView(add, LinearLayout.LayoutParams(ui.dp(48), ui.dp(48)))
        })
        box.addView(ui.row(
            *listOf(Triple(0, "List", Ic.DOC), Triple(1, "Stats", Ic.CHART), Triple(2, "Charts", Ic.PULSE)).map { (m, l, _) ->
                ui.btn(l, if (m == mode) Ui.ACC else Ui.CARD) { mode = m; onShow() }
            }.toTypedArray()), ui.lp(8))

        if (logs.isEmpty()) {
            box.addView(ui.iconCard(Ic.FUEL, Ui.ORANGE, "No fill-ups yet", "Tap + to add your first one") { a.selectedFuelId = 0; a.show("FuelAdd") }, ui.lp(14))
            return
        }
        when (mode) { 0 -> list(info, u); 1 -> stats(info, u, v); else -> charts(info, u) }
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
                box.addView(card(head("Average fuel consumption", ec(r.econAvg)),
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
        if (econ.size < 2 && price.size < 2) box.addView(ui.tv("Add two or more full-tank fill-ups to see more charts.", 13f, Ui.DIM), ui.lp(12))
    }
}
