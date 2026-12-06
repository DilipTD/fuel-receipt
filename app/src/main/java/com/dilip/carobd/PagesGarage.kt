package com.dilip.carobd

import android.app.AlertDialog
import android.graphics.Color
import android.view.View
import android.widget.ArrayAdapter
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.Spinner
import java.text.SimpleDateFormat
import java.util.Calendar
import android.widget.TextView
import java.util.Locale

/** Shows a simple form dialog. */
fun Page.formDialog(title: String, fields: List<Pair<String, View>>, okText: String = "Save", onOk: () -> Unit) {
    val box = ui.vbox().apply { setPadding(ui.dp(16), ui.dp(8), ui.dp(16), 0) }
    for ((label, v) in fields) box.addView(ui.labeled(label, v), ui.lp(6))
    AlertDialog.Builder(a).setTitle(title).setView(ui.scroll(box))
        .setPositiveButton(okText) { _, _ -> onOk() }
        .setNegativeButton("Cancel", null).show()
}

fun Page.rawFormDialog(title: String, rows: List<View>, okText: String = "Save", onOk: () -> Unit) {
    val box = ui.vbox().apply { setPadding(ui.dp(16), ui.dp(8), ui.dp(16), 0) }
    for (r in rows) box.addView(r, ui.lp(6))
    AlertDialog.Builder(a).setTitle(title).setView(ui.scroll(box))
        .setPositiveButton(okText) { _, _ -> onOk() }
        .setNegativeButton("Cancel", null).show()
}

fun EditText.num(): Double? = text.toString().trim().replace(",", ".").toDoubleOrNull()

/* ============================ More (hub) ============================ */

class MorePage(a: MainActivity) : Page(a) {
    private lateinit var box: LinearLayout
    private var hero: CarHeroView? = null
    private var openGroup = 0   // accordion: index of the open group, -1 = all closed

    override fun build(): View {
        box = ui.col()
        return ui.scroll(box)
    }

    override fun onShow() {
        box.removeAllViews()
        val v = ObdManager.vehicle
        hero = null

        val due = Maint.dueList(v).filter { it.overdue || it.soon }
        if (due.isNotEmpty()) {
            box.addView(ui.iconCard(Ic.WRENCH, if (due.any { it.overdue }) Ui.BAD else Ui.WARN, "Maintenance attention",
                due.take(4).joinToString("\n") { "${it.item.name}: ${it.text}" },
                if (due.any { it.overdue }) Color.parseColor("#3A1A1D") else Color.parseColor("#3A2C0A")) { a.show("Maint") }, ui.lp(10))
        }

        val dueDocs = Docs.due(v.id)
        if (dueDocs.isNotEmpty()) {
            val bad = dueDocs.any { (Docs.days(it) ?: 0) < 0 }
            box.addView(ui.iconCard(Ic.DOC, if (bad) Ui.BAD else Ui.WARN, "Documents need renewal",
                dueDocs.take(4).joinToString("\n") { "${it.title.ifBlank { it.type }}: ${Docs.status(it).first}" },
                if (bad) Color.parseColor("#3A1A1D") else Color.parseColor("#3A2C0A")) { a.show("Docs") }, ui.lp(10))
        }

        val alertN = try { Db.alertCountSince(System.currentTimeMillis() - 7 * 86_400_000L) } catch (_: Exception) { 0 }
        class Item(val label: String, val color: Int, val go: () -> Unit)
        class Group(val title: String, val ic: Ic, val items: List<Item>)
        val groups = listOf(
            Group("Drive & assist", Ic.GAUGE, listOf(
                Item("Live data", Ui.ACC) { a.show("Live") }, Item("Drive mode", Ui.CYAN) { a.show("Car") },
                Item("Road assistant", Ui.GOOD) { a.show("Road") }, Item("ADAS", Ui.CYAN) { a.show("Signs") },
                Item("Drive vision", Ui.CYAN) { a.show("Vision") }, Item("HUD", Ui.ACC) { a.show("HUD") },
                Item("Performance", Ui.PINK) { a.show("Perf") })),
            Group("Trips & reports", Ic.CHART, listOf(
                Item("Drives", Ui.CYAN) { a.show("Trips") }, Item("Statistics", Ui.CYAN) { a.show("Stats") },
                Item("Driving style", Ui.VIOLET) { a.show("Analysis") }, Item("Map review", Ui.GOOD) { a.show("Review") },
                Item("Reports", Ui.VIOLET) { a.show("Reports") }, Item("OBD Data", Ui.CYAN) { a.show("ObdData") })),
            Group("Health & alerts", Ic.PULSE, listOf(
                Item("Diagnose", Ui.PINK) { a.show("Diag") }, Item("Car health", Ui.GOOD) { a.show("Health") },
                Item("Battery AI", Ui.GOOD) { a.show("Battery") },
                Item(if (alertN > 0) "Alerts ($alertN)" else "Alerts", Ui.BAD) { a.show("Alerts") })),
            Group("My car", Ic.CAR, listOf(
                Item("Fill-ups", Ui.ORANGE) { a.show("Fuel") }, Item("Service", Ui.WARN) { a.show("Maint") },
                Item("Garage", Ui.ACC) { a.show("Garage") }, Item("Documents", Ui.VIOLET) { a.show("Docs") },
                Item("Parking", Ui.ORANGE) { openParking() }, Item("Calculator", Ui.GOOD) { a.show("Calc") })),
            Group("App & settings", Ic.GEAR, listOf(
                Item("Connect", Ui.GOOD) { a.show("Connect") }, Item("Settings", Ui.VIOLET) { a.show("Settings") },
                Item("Web dashboard", Ui.CYAN) { a.show("Cloud") }, Item("Permissions", Ui.ORANGE) { a.show("Perms") },
                Item("Setup guide", Ui.GOOD) { a.show("Welcome") }, Item("Help", Ui.WARN) { a.show("Faq") },
                Item("Privacy & legal", Ui.GOOD) { a.show("Legal") }, Item("Pro", Color.parseColor("#FFB300")) { a.show("Pro") },
                Item("About", Ui.ACC) { a.show("About") }))
        )
        fun tiles(items: List<Item>): View {
            val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
            items.chunked(3).forEach { row ->
                val views = row.map { ui.menuTile(iconOf(it.label), it.label, it.color, it.go) }.toMutableList<View>()
                while (views.size < 3) views.add(View(a))
                col.addView(ui.grid(*views.toTypedArray()), ui.lp(8))
            }
            return col
        }

        // search box: type to jump straight to any feature
        val search = ui.edit("Search features…", "")
        box.addView(search, ui.lp(2))
        val list = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        box.addView(list)

        fun render() {
            list.removeAllViews()
            val q = search.text.toString().trim().lowercase()
            if (q.isNotEmpty()) {
                val hits = groups.flatMap { it.items }.filter { it.label.lowercase().contains(q) }
                if (hits.isEmpty()) list.addView(ui.hint("No feature matches “$q”.", 13f), ui.lp(14))
                else list.addView(tiles(hits), ui.lp(12))
                return
            }
            groups.forEachIndexed { i, g ->
                val open = openGroup == i
                list.addView(LinearLayout(a).apply {
                    gravity = android.view.Gravity.CENTER_VERTICAL
                    background = ui.rounded(if (open) Ui.SEL else Ui.CARD, 18)
                    setPadding(ui.dp(14), ui.dp(14), ui.dp(14), ui.dp(14))
                    addView(ui.iconView(g.ic, Ui.ACC, 24), LinearLayout.LayoutParams(ui.dp(24), ui.dp(24)).apply { rightMargin = ui.dp(12) })
                    addView(LinearLayout(a).apply {
                        orientation = LinearLayout.VERTICAL
                        addView(ui.tv(g.title, 16f, Ui.WHITE, true))
                        addView(ui.tv(g.items.joinToString(" · ") { it.label.substringBefore(" (") }, 11.5f, Ui.DIM).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END })
                    }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                    addView(ui.chip(g.items.size.toString(), Ui.ACC))
                    setOnClickListener { openGroup = if (open) -1 else i; render() }
                    ui.pressAnim(this)
                }, ui.lp(if (i == 0) 12 else 8))
                if (open) list.addView(tiles(g.items), ui.lp(8))
            }
        }
        search.addTextChangedListener(object : android.text.TextWatcher {
            override fun afterTextChanged(e: android.text.Editable?) { render() }
            override fun beforeTextChanged(s: CharSequence?, st: Int, c: Int, af: Int) {}
            override fun onTextChanged(s: CharSequence?, st: Int, b: Int, c: Int) {}
        })
        render()
        box.addView(ui.hint("${AppInfo.NAME} v${AppInfo.VERSION}\nSoftware developed by ${AppInfo.DEVELOPER}", 12f).apply {
            gravity = android.view.Gravity.CENTER
        }, ui.lp(22))
    }

    private fun iconOf(l: String): Ic = when {
        l.startsWith("Live") -> Ic.CHART; l.startsWith("Fill") -> Ic.FUEL; l.startsWith("Service") -> Ic.WRENCH; l.startsWith("AI diag") -> Ic.SHIELD; l.startsWith("Emission") -> Ic.LEAF; l.startsWith("Map review") -> Ic.NAV; l.startsWith("Help") -> Ic.INFO; l.startsWith("ADAS") -> Ic.SCAN; l.startsWith("Road") -> Ic.NAV; l.startsWith("Backup") -> Ic.DATABASE; l.startsWith("Diag") -> Ic.PULSE; l.startsWith("Drive") -> Ic.GAUGE
        l.startsWith("Car health") -> Ic.SHIELD; l.startsWith("Driving") -> Ic.USER; l.startsWith("Maint") -> Ic.WRENCH
        l.startsWith("Garage") -> Ic.CAR; l.startsWith("Setup") -> Ic.CHECK; l.startsWith("Alerts") -> Ic.BELL; l.startsWith("Perf") -> Ic.TIMER
        l.startsWith("OBD Data") -> Ic.DATABASE; l.startsWith("Web dash") -> Ic.CLOUD; l.startsWith("Review") -> Ic.NAV
        l.startsWith("Battery") -> Ic.BATTERY; l.startsWith("HUD") -> Ic.MONITOR; l.startsWith("Parking") -> Ic.PIN
        l.startsWith("Connect") -> Ic.PLUG; l.startsWith("Settings") -> Ic.GEAR; l.startsWith("Pro") -> Ic.BOLT; l.startsWith("About") -> Ic.INFO; l.startsWith("Privacy") -> Ic.SHIELD; l.startsWith("Permissions") -> Ic.SLIDERS; l.startsWith("Home Assistant") -> Ic.HOME; l.startsWith("Documents") -> Ic.DOC
        l.startsWith("Statistics") -> Ic.CHART; l.startsWith("Reports") -> Ic.DOC; l.startsWith("Calc") -> Ic.CHART; l.startsWith("Help") -> Ic.INFO
        l.startsWith("Petrol") -> Ic.FUEL; l.startsWith("Service") -> Ic.WRENCH; l.startsWith("Find") -> Ic.PIN
        l.startsWith("EV") -> Ic.BOLT; l.startsWith("Tyre") -> Ic.WIND; l.startsWith("Car wash") -> Ic.DROP
        else -> Ic.GRID
    }

    override fun refresh() {
        val m = ObdManager
        hero?.state = when (m.state) {
            ObdManager.State.CONNECTED -> if (m.engineOn) 2 else 3
            ObdManager.State.CONNECTING -> 1
            else -> 0
        }
        hero?.speed = m.values[0x0D] ?: 0.0
    }
}

/* ============================ Garage ============================ */

class GaragePage(a: MainActivity) : Page(a) {
    override val parent = "More"
    private lateinit var box: LinearLayout

    override fun build(): View {
        box = ui.col()
        return ui.scroll(box)
    }

    override fun onShow() {
        box.removeAllViews()
        box.addView(ui.section("Vehicles"))
        box.addView(ui.hint("The vehicle with the green frame is the one in use. Tap another vehicle to switch. Tap a vehicle's picture to add or change its photo.", 12f), ui.lp(2))
        val active = ObdManager.vehicle.id
        for (v in Db.vehicles()) {
            val on = v.id == active
            val col = if (on) Ui.GOOD else Ui.DIM
            val card = LinearLayout(a).apply {
                orientation = LinearLayout.VERTICAL
                background = if (on) ui.outlined(Ui.SEL, Ui.GOOD, 20, 3) else ui.rounded(Ui.CARD, 20)
                setPadding(ui.dp(14), ui.dp(12), ui.dp(14), ui.dp(12))
                addView(LinearLayout(a).apply {
                    gravity = android.view.Gravity.CENTER_VERTICAL
                    val ref = RefImage.load(a, v.id)
                    addView(
                        (if (ref != null) android.widget.ImageView(a).apply {
                            setImageBitmap(ref); scaleType = android.widget.ImageView.ScaleType.CENTER_CROP
                            background = ui.rounded(Ui.CARD, 10); clipToOutline = true
                        } else ui.badge(Ic.CAR, col, 44)).apply { tag = "photo:${v.id}"; setOnClickListener { changePhoto(v) } },
                        LinearLayout.LayoutParams(ui.dp(if (ref != null) 72 else 44), ui.dp(44)).apply { rightMargin = ui.dp(12) })
                    addView(ui.vbox().apply {
                        addView(ui.tv(v.title, 16f, Ui.WHITE, true))
                        addView(ui.tv("${v.fuel} · ${v.dispL} L · odo ${ui.dist(v.odoKm, 0)}" + (if (v.year > 0) " · ${v.year}" else ""), 12.5f, Ui.DIM))
                    }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                    if (on) addView(ui.chip("IN USE", Ui.GOOD, Ic.CHECK))
                })
                addView(ui.row(
                    if (on) ui.btn("✔ Selected", Ui.GOOD) { }.apply { isEnabled = false; alpha = 0.85f }
                    else ui.btn("Use this", Ui.ACC) {
                        if (ObdManager.engine.current != null) ObdManager.stopTrip()
                        Prefs.activeVehicle = v.id; ObdManager.reloadVehicle(); onShow()
                    },
                    ui.btn("Edit", Ui.CARD) { edit(v) },
                    ui.btn("Delete", Ui.BAD) {
                        AlertDialog.Builder(a).setTitle("Delete ${v.name} and all its trips, fuel and service history?")
                            .setPositiveButton("Delete") { _, _ ->
                                Docs.purge(a, v.id)
                                RefImage.file(a, v.id).delete()
                                Db.deleteVehicle(v.id)
                                if (v.id == Prefs.activeVehicle) { Prefs.activeVehicle = 0; ObdManager.reloadVehicle() }
                                onShow()
                            }.setNegativeButton("Cancel", null).show()
                    }
                ), ui.lp(10))
            }
            if (!on) card.setOnClickListener {
                if (ObdManager.engine.current != null) ObdManager.stopTrip()
                Prefs.activeVehicle = v.id; ObdManager.reloadVehicle(); onShow()
            }
            box.addView(card, ui.lp(10))
        }
        box.addView(ui.btn("+ Add vehicle", Ui.GOOD) { VehicleWizard(this) { onShow() }.show() }, ui.lp(14))
        box.addView(ui.hint("Tip: speed limit drives overspeed alerts; RPM limit drives over-rev alerts. " +
                "Fuel correction is set automatically from the Fuel log (full-to-full fills).", 12f), ui.lp())
    }

    /** Take or choose a photo for an existing vehicle and keep it with the vehicle. */
    private fun changePhoto(v: Vehicle) {
        VehiclePhoto.choose(a) { bmp ->
            if (bmp != null) { RefImage.save(a, v.id, bmp); ui.toast("Photo saved"); onShow() }
        }
    }

    private fun edit(v: Vehicle) {
        val name = ui.edit("My car", v.name)
        val make = ui.edit("e.g. Maruti, Hyundai, Toyota", v.make)
        val model = ui.edit("e.g. Swift, Creta, City", v.model)
        val year = ui.edit("2022", if (v.year > 0) v.year.toString() else "", true)
        val fuel = Spinner(a).apply {
            adapter = ArrayAdapter(a, android.R.layout.simple_spinner_dropdown_item, Fuels.all.map { it.name })
            setSelection(Fuels.all.indexOfFirst { it.name == v.fuel }.coerceAtLeast(0))
        }
        val vtypes = listOf("Car", "Truck", "Bus")
        val vtype = Spinner(a).apply {
            adapter = ArrayAdapter(a, android.R.layout.simple_spinner_dropdown_item, listOf("Car / SUV / van", "Truck / heavy goods", "Bus"))
            setSelection(vtypes.indexOf(if (v.id == 0L) "Car" else Prefs.vehicleClass(v.id)).coerceAtLeast(0))
        }
        val disp = ui.edit("litres", v.dispL.toString(), true)
        val tank = ui.edit("litres / kg / kWh", v.tankL.toString(), true)
        val gasTank = ui.edit("kg / litres", if (v.gasTank > 0) v.gasTank.toString() else "", true)
        val gasPrice = ui.edit("per unit", if (v.gasPrice > 0) v.gasPrice.toString() else "", true)
        val ve = ui.edit("0.80–0.90", v.ve.toString(), true)
        val price = ui.edit("per unit", v.fuelPrice.toString(), true)
        val corr = ui.edit("1.00", "%.3f".format(Locale.US, v.fuelCorr), true)
        val odo = ui.edit("km", "%.0f".format(Locale.US, v.odoKm), true)
        val spd = ui.edit("km/h", v.speedLimit.toString(), true)
        val rpm = ui.edit("rpm", v.rpmLimit.toString(), true)
        val vinE = ui.edit("17 characters (or Documents → Fetch VIN)", v.vin)
        val regE = ui.edit("e.g. KA01AB1234", v.regNo)
        fun labeledRow(label: String, view: View) = ui.labeled(label, view)
        val rDisp = labeledRow("Engine displacement (L)", disp); val rTank = labeledRow("Tank", tank); val rVe = labeledRow("Volumetric efficiency", ve)
        val rGas = labeledRow("Gas tank", gasTank); val rGasPrice = labeledRow("Gas price", gasPrice)
        val rPrice = labeledRow("Fuel price", price); val rRpm = labeledRow("Over-rev alert (rpm)", rpm)
        val rCorr = labeledRow("Fuel correction factor", corr)
        val fuelNote = ui.tv("", 11.5f, Ui.DIM)
        val suggest = ui.tv("", 12.5f, Ui.ACC).apply { visibility = View.GONE }
        val ecuCode = ObdManager.values[0x51]?.toInt()
        fun refreshSuggest() {
            val list = (listOfNotNull(ecuCode?.let { Fuels.fromObd(it) }) + Fuels.suggestFor(make.text.toString())).distinct()
            suggest.visibility = if (list.isEmpty()) View.GONE else View.VISIBLE
            suggest.text = if (ecuCode != null && Fuels.fromObd(ecuCode) != null) "Suggested fuel types (car reports ${ObdManager.texts[0x51] ?: "its fuel"}) – tap to choose"
                else "Fuel types usually offered for ${make.text.toString().trim()} – tap to choose"
            suggest.setOnClickListener {
                AlertDialog.Builder(a).setTitle("Suggested fuel types")
                    .setItems(list.toTypedArray()) { _, i -> fuel.setSelection(Fuels.all.indexOfFirst { it.name == list[i] }.coerceAtLeast(0)) }
                    .setNegativeButton("Cancel", null).show()
            }
        }
        make.addTextChangedListener(object : android.text.TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, st: Int, c: Int, af: Int) {}
            override fun onTextChanged(s: CharSequence?, st: Int, b: Int, c: Int) { refreshSuggest() }
            override fun afterTextChanged(s: android.text.Editable?) {}
        })
        fun defRpm(f: String) = if (Fuels.get(f).diesel) 4500 else 6000
        var lastFuel = v.fuel
        fun applyFuel(f: String) {
            val sp = Fuels.get(f); val ev = sp.kind == "ev" || sp.kind == "h2"
            val lbl = { r: LinearLayout, t: String -> (r.getChildAt(0) as TextView).text = t }
            rDisp.visibility = if (ev) View.GONE else View.VISIBLE
            rVe.visibility = if (ev) View.GONE else View.VISIBLE
            rRpm.visibility = if (ev) View.GONE else View.VISIBLE
            lbl(rTank, when (sp.kind) { "ev" -> "Battery capacity (kWh)"; "h2" -> "Hydrogen tank capacity (kg)"; else -> "Tank capacity (${sp.unit})" })
            tank.hint = sp.unit
            lbl(rPrice, "Price per ${sp.unit} (${Prefs.currency})")
            val g = Fuels.gasOf(f)
            rGas.visibility = if (g != null) View.VISIBLE else View.GONE; rGasPrice.visibility = rGas.visibility
            if (g != null) { lbl(rGas, "${g.name} tank capacity (${g.unit})"); lbl(rGasPrice, "${g.name} price per ${g.unit} (${Prefs.currency})") }
            lbl(rCorr, if (ev) "Energy correction factor" else "Fuel correction factor")
            lbl(rDisp, if (sp.kind == "hybrid") "${if (sp.diesel) "Diesel" else "Petrol"} engine displacement (L)" else "Engine displacement (L)")
            lbl(rVe, when {
                sp.diesel -> "Volumetric efficiency (turbo diesel ~0.90–1.0)"
                sp.kind == "gas" && sp.unit == "kg" -> "Volumetric efficiency (natural gas ~0.80)"
                else -> "Volumetric efficiency (0.80–0.90)"
            })
            fuelNote.text = sp.note + (if (sp.kind == "h2") ". Consumption comes from the fuel log; there is no engine data." else "")
            // follow the typical limits for the fuel unless the user already typed their own
            if (!ev && rpm.num()?.toInt() == defRpm(lastFuel)) rpm.setText(defRpm(f).toString())
            if (rpm.text.isNullOrBlank() && !ev) rpm.setText(defRpm(f).toString())
            lastFuel = f
        }
        fuel.onItemSelectedListener = object : android.widget.AdapterView.OnItemSelectedListener {
            override fun onItemSelected(p: android.widget.AdapterView<*>?, view: View?, pos: Int, id: Long) { applyFuel(Fuels.all[pos].name) }
            override fun onNothingSelected(p: android.widget.AdapterView<*>?) {}
        }
        applyFuel(v.fuel); refreshSuggest()
        rawFormDialog(if (v.id == 0L) "Add vehicle" else "Edit ${v.name}", listOf(
            labeledRow("Name", name), labeledRow("Make", make), labeledRow("Model", model), labeledRow("Year", year), labeledRow("Vehicle type (road speed limits)", vtype), labeledRow("Fuel type", fuel), suggest, fuelNote,
            rDisp, rTank, rGas, rVe, rPrice, rGasPrice, rCorr, labeledRow("Odometer (km)", odo),
            ui.btn("Vehicle photo", Ui.CARD) { if (v.id == 0L) ui.toast("Save the vehicle first") else changePhoto(v) },
            labeledRow("Overspeed alert (km/h)", spd), rRpm,
            labeledRow("VIN", vinE), labeledRow("Registration number", regE)
        )) {
            val isNew = v.id == 0L
            v.name = name.text.toString().ifBlank { "My car" }
            v.make = make.text.toString().trim(); v.model = model.text.toString().trim()
            v.year = year.num()?.toInt() ?: 0
            v.fuel = Fuels.all[fuel.selectedItemPosition.coerceAtLeast(0)].name
            if (!v.isEv) disp.num()?.let { v.dispL = it }; tank.num()?.let { v.tankL = it }; ve.num()?.let { v.ve = it }
            price.num()?.let { v.fuelPrice = it }; v.gasTank = if (v.isDual) (gasTank.num() ?: 0.0) else 0.0; v.gasPrice = if (v.isDual) (gasPrice.num() ?: 0.0) else 0.0; corr.num()?.let { v.fuelCorr = it }; odo.num()?.let { v.odoKm = it }
            spd.num()?.let { v.speedLimit = it.toInt() }; rpm.num()?.let { v.rpmLimit = it.toInt() }
            v.vin = vinE.text.toString().trim().uppercase().replace(" ", ""); v.regNo = regE.text.toString().trim().uppercase()
            Db.saveVehicle(v)
            Prefs.setVehicleClass(v.id, vtypes[vtype.selectedItemPosition.coerceAtLeast(0)])
            RoadAssist.reloadUserData()
            if (isNew) {
                Maint.loadDefaults(v)
                Prefs.activeVehicle = v.id
            }
            ObdManager.reloadVehicle()
            onShow()
        }
    }
}

/* ============================ Maintenance ============================ */

class MaintPage(a: MainActivity) : Page(a) {
    override val parent = "More"
    private lateinit var box: LinearLayout

    override fun build(): View {
        box = ui.col()
        return ui.scroll(box)
    }

    override fun onShow() {
        box.removeAllViews()
        val v = ObdManager.vehicle
        box.addView(ui.section("Maintenance – ${v.name}"))
        val odo = ui.edit("km", "%.0f".format(Locale.US, v.odoKm), true)
        box.addView(ui.row(ui.labeled("Current odometer (km)", odo), ui.btn("Update odometer") {
            odo.num()?.let { v.odoKm = it; Db.saveVehicle(v); ObdManager.reloadVehicle(); ui.toast("Odometer updated"); onShow() }
        }), ui.lp())

        val due = Maint.dueList(v)
        if (due.isEmpty()) {
            box.addView(ui.tv("No service items.", 13f, Ui.DIM), ui.lp())
            box.addView(ui.btn("Load default service schedule") { Maint.loadDefaults(v); onShow() }, ui.lp())
        }
        box.addView(ui.hint("Tap an item: mark done / edit interval / delete.", 12f), ui.lp())
        for (d in due) {
            val bg = when {
                d.overdue -> Ui.BAD
                d.soon -> 0xFF8A6D00.toInt()
                else -> Ui.CARD
            }
            val item = d.item
            val interval = listOfNotNull(
                if (item.intervalKm > 0) "every ${ui.f(item.intervalKm, 0)} km" else null,
                if (item.intervalDays > 0) "every ${item.intervalDays} days" else null
            ).joinToString(" / ")
            val (mic, mcol) = Maint.iconFor(item.name)
            box.addView(ui.iconCard(mic, if (d.overdue) Color.WHITE else mcol, item.name,
                "${d.text}\n$interval · last ${ui.date(item.lastT, "dd MMM yy")} @ ${ui.dist(item.lastKm, 0)}", bg) { itemMenu(item) }, ui.lp(5))
        }

        box.addView(ui.section("Add custom item"))
        val n = ui.edit("e.g. Clutch oil, FASTag recharge", "")
        val km = ui.edit("km (0 = none)", "", true)
        val days = ui.edit("days (0 = none)", "", true)
        box.addView(n, ui.lp())
        box.addView(ui.row(km, days), ui.lp(6))
        box.addView(ui.btn("Add item", Ui.GOOD) {
            if (n.text.isBlank()) { ui.toast("Enter a name"); return@btn }
            Db.saveMaint(MaintItem(0, v.id, n.text.toString().trim(), km.num() ?: 0.0, days.num()?.toInt() ?: 0, v.odoKm, System.currentTimeMillis()))
            onShow()
        }, ui.lp(6))

        val recs = Db.records(v.id)
        box.addView(ui.section("Service history · total ${ui.money(recs.sumOf { it.cost })}"))
        if (recs.isNotEmpty()) box.addView(ui.tv("Swipe a record to the left to delete it", 11.5f, Ui.DIM))
        if (recs.isEmpty()) box.addView(ui.tv("No service records yet.", 13f, Ui.DIM))
        for (r in recs) {
            val (ric, rcol) = Maint.iconFor(r.name)
            box.addView(ui.swipeDelete(ui.iconCard(ric, rcol, r.name, "${ui.date(r.t, "dd MMM yyyy")} · ${ui.dist(r.odo, 0)} · ${ui.money(r.cost)}" +
                    (if (r.note.isNotEmpty()) "\n${r.note}" else ""), Ui.CARD),
                "Delete this service record?", r.name) { Db.deleteRecord(r.id); onShow() }, ui.lp(4))
        }
        box.addView(ui.btn("Export service history (${ReportFmt.label})", Ui.CARD) {
            val sb = StringBuilder("date,odometer_km,item,cost,note\n")
            recs.forEach { sb.append("${ui.date(it.t, "yyyy-MM-dd")},${"%.0f".format(it.odo)},\"${it.name}\",${"%.2f".format(it.cost)},\"${it.note.replace("\"", "'")}\"\n") }
            val p = ReportFmt.exportCsvText(a, "carobd_service_${stamp()}", "Service history", ObdManager.vehicle.title, sb.toString())
            ui.toast(if (p != null) "Saved to $p" else "Export failed")
        }, ui.lp(10))
    }

    private fun itemMenu(item: MaintItem) {
        AlertDialog.Builder(a).setTitle(item.name)
            .setItems(arrayOf("Mark as done", "Edit interval", "Delete item")) { _, which ->
                when (which) {
                    0 -> markDone(item)
                    1 -> editItem(item)
                    2 -> { Db.deleteMaint(item.id); onShow() }
                }
            }.show()
    }

    private fun markDone(item: MaintItem) {
        val v = ObdManager.vehicle
        val odo = ui.edit("km", "%.0f".format(Locale.US, v.odoKm), true)
        val cost = ui.edit("${Prefs.currency}", "", true)
        val note = ui.edit("workshop / parts / note", "")
        formDialog("Done: ${item.name}", listOf("Odometer" to odo, "Cost" to cost, "Note" to note)) {
            val o = odo.num() ?: v.odoKm
            item.lastKm = o; item.lastT = System.currentTimeMillis()
            Db.saveMaint(item)
            Db.insertRecord(MaintRecord(0, v.id, item.id, item.name, System.currentTimeMillis(), o, cost.num() ?: 0.0, note.text.toString()))
            if (o > v.odoKm) { v.odoKm = o; Db.saveVehicle(v); ObdManager.reloadVehicle() }
            onShow()
        }
    }

    private fun editItem(item: MaintItem) {
        val name = ui.edit("name", item.name)
        val km = ui.edit("km", "%.0f".format(Locale.US, item.intervalKm), true)
        val days = ui.edit("days", item.intervalDays.toString(), true)
        val lastKm = ui.edit("km", "%.0f".format(Locale.US, item.lastKm), true)
        val lastDate = ui.edit("yyyy-MM-dd", ui.date(item.lastT, "yyyy-MM-dd"))
        formDialog("Edit ${item.name}", listOf(
            "Name" to name, "Interval km (0 = none)" to km, "Interval days (0 = none)" to days,
            "Last done at km" to lastKm, "Last done on (yyyy-MM-dd)" to lastDate
        )) {
            item.name = name.text.toString().ifBlank { item.name }
            item.intervalKm = km.num() ?: item.intervalKm
            item.intervalDays = days.num()?.toInt() ?: item.intervalDays
            item.lastKm = lastKm.num() ?: item.lastKm
            try {
                SimpleDateFormat("yyyy-MM-dd", Locale.US).parse(lastDate.text.toString())?.let { item.lastT = it.time }
            } catch (_: Exception) {
            }
            Db.saveMaint(item)
            onShow()
        }
    }
}
