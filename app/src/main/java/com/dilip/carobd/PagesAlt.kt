package com.dilip.carobd

import android.graphics.Color
import android.view.View
import android.widget.LinearLayout

private fun lvlColor(l: Int) = when (l) { 2 -> Ui.BAD; 1 -> Ui.WARN; else -> Ui.GOOD }

/** Charging-circuit analysis drawn into any page: voltage against engine speed and load while the engine runs, with plain verdicts. */
object AltUi {
    /** Rebuilds [box]; returns quickly when nothing changed since [sig]. Returns the new signature. */
    fun draw(a: MainActivity, ui: Ui, box: LinearLayout, oldSig: String, force: Boolean = false): String {
        val m = ObdManager
        val tata = TataPids.applies(m.vehicle)
        if (tata) TataPids.wantRaw()
        val all = AltLog.samples()
        val s = "${all.size}|${m.batteryV}|${m.values[0x0C]}|${m.values[0x42]}|${m.values[0x10001]}|${m.values[0x10002]}|${m.values[0x10003]}|" + TataPids.rawHex.entries.joinToString { "${it.key}${it.value}" }
        if (!force && s == oldSig) return oldSig
        box.removeAllViews()
        box.addView(ui.section("⚡ Alternator & charging circuit"))
        val running = m.engineOn && (m.values[0x0C] ?: 0.0) > 450
        val v = m.batteryV
        val (t1, v1) = ui.stat(Ic.BATTERY, "Voltage now", Ui.WARN); v1.text = v?.let { "%.2f V".format(it) } ?: "--"
        val (t2, v2) = ui.stat(Ic.ENGINE, "Engine", Ui.CYAN); v2.text = m.values[0x0C]?.let { "%.0f rpm".format(it) } ?: "--"
        val (t3, v3) = ui.stat(Ic.GAUGE, "Engine load", Ui.ORANGE); v3.text = m.values[0x04]?.let { "%.0f %%".format(it) } ?: "--"
        box.addView(ui.row(t1, t2, t3), ui.lp(6))
        if (tata) {
            val (t4, v4) = ui.stat(Ic.BATTERY, "Battery SOC", Ui.GOOD); v4.text = m.values[0x10002]?.let { "%.0f %%".format(it) } ?: "--"
            val (t5, v5) = ui.stat(Ic.SHIELD, "Battery SOH", Ui.GOOD); v5.text = m.values[0x10003]?.let { "%.0f %%".format(it) } ?: "--"
            val (t6, v6) = ui.stat(Ic.BOLT, "Supply (ECU)", Ui.WARN); v6.text = m.values[0x10001]?.let { "%.1f V".format(it) } ?: "--"
            box.addView(ui.row(t4, t5, t6), ui.lp(6))
        }
        val r = AltLog.analyze()
        if (r == null) {
            box.addView(ui.iconCard(Ic.INFO, Ui.CYAN, if (running) "Collecting data" else "Start the engine",
                "Needs about a minute with the engine running. Idle first, then rev gently to 2000 rpm and switch on the headlights and fan for the best check.", Ui.CARD), ui.lp(8))
        } else {
            val worst = r.findings.maxOf { it.level }
            box.addView(ui.iconCard(if (worst == 0) Ic.CHECK else Ic.WARN, lvlColor(worst),
                "Charging score ${r.score} / 100 · " + when (worst) { 0 -> "healthy"; 1 -> "check it"; else -> "fault likely" },
                "Based on ${r.n} readings (${r.n * 2} s) with the engine running.", Ui.CARD), ui.lp(8))
            val (a1, b1) = ui.stat(Ic.BOLT, "Average", Ui.GOOD); b1.text = "%.2f V".format(r.avg)
            val (a2, b2) = ui.stat(Ic.CHART, "Range", Ui.ORANGE); b2.text = "%.1f–%.1f".format(r.min, r.max)
            val (a3, b3) = ui.stat(Ic.PULSE, "Ripple ±", Ui.VIOLET); b3.text = "%.2f V".format(r.sd)
            box.addView(ui.row(a1, a2, a3), ui.lp(6))
            val (a4, b4) = ui.stat(Ic.TIMER, "At idle", Ui.CYAN); b4.text = r.idle?.let { "%.2f V".format(it) } ?: "--"
            val (a5, b5) = ui.stat(Ic.ENGINE, "Revved", Ui.CYAN); b5.text = r.cruise?.let { "%.2f V".format(it) } ?: "--"
            val (a6, b6) = ui.stat(Ic.GAUGE, "Heavy load", Ui.ORANGE); b6.text = r.loadAvg?.let { "%.2f V".format(it) } ?: "--"
            box.addView(ui.row(a4, a5, a6), ui.lp(6))
            val (a7, b7) = ui.stat(Ic.BOLT, "Charging time", Ui.GOOD); b7.text = "%.0f %%".format(r.chargeShare)
            val (a8, b8) = ui.stat(Ic.WARN, "Below 13 V", Ui.WARN); b8.text = "%.0f %%".format(r.lowShare)
            val (a9, b9) = ui.stat(Ic.PULSE, "Sudden dips", Ui.PINK); b9.text = "${r.dips}"
            box.addView(ui.row(a7, a8, a9), ui.lp(6))
            val sb = StringBuilder("Voltage by engine speed\n")
            for ((l, x) in r.bins) sb.append("%-14s %s\n".format(l, x?.let { "%.2f V".format(it) } ?: "--"))
            r.wiring?.let { sb.append("Adapter − engine unit  %+.2f V\n".format(it)) }
            r.expected?.let { sb.append("Expected for temperature ≈ %.1f V\n".format(it)) }
            r.socDelta?.let { sb.append("Charge level change    %+.0f points\n".format(it)) }
            box.addView(ui.mono(sb.toString().trimEnd(), 12f), ui.lp(8))
            for (f in r.findings) box.addView(ui.iconCard(if (f.level == 0) Ic.CHECK else Ic.WARN, lvlColor(f.level), f.title, f.text, Ui.CARD), ui.lp(6))
        }
        val run = all.filter { it.rpm > 450 }
        if (run.size >= 3) {
            val c1 = LineChart(a, 150); c1.set(run.map { it.v.toFloat() }.toFloatArray(), "Battery voltage", " V", Color.parseColor("#FFB300")); box.addView(c1, ui.lp(10))
            val c2 = LineChart(a, 120); c2.set(run.map { it.rpm.toFloat() }.toFloatArray(), "Engine speed", " rpm", Color.parseColor("#4FC3F7")); box.addView(c2, ui.lp(8))
        }
        // the readings that matter for the charging circuit
        box.addView(ui.section("Charging PIDs", Ic.CODE))
        // one card per reading: value, a verdict and what it means
        class P(val ic: Ic, val name: String, val value: String?, val lvl: Int, val note: String)
        val ps = ArrayList<P>()
        fun noData(ic: Ic, n: String) = ps.add(P(ic, n, null, -1, "Not reported by the car right now."))
        val av = m.batteryV; val ev = m.values[0x42]
        fun voltVerdict(x: Double): Pair<Int, String> = if (running) when {
            x > 15.0 -> 2 to "Too high while running: the regulator may be faulty."
            x < 12.8 -> 2 to "Below 12.8 V with the engine running: not charging."
            x < 13.3 -> 1 to "Low charge voltage: weak alternator, loose belt or bad cable."
            x <= 14.8 -> 0 to "Normal charging voltage."
            else -> 1 to "Slightly high; fine only on a cold battery."
        } else when {
            x < 11.8 -> 2 to "Battery nearly flat. Charge it and test again."
            x < 12.4 -> 1 to "Partly discharged. Start the engine to check charging."
            else -> 0 to "Good resting voltage. Start the engine to test the alternator."
        }
        if (av != null) { val (l, n) = voltVerdict(av); ps.add(P(Ic.BATTERY, "Adapter voltage", "%.2f V".format(av), l, n)) } else noData(Ic.BATTERY, "Adapter voltage")
        if (ev != null) {
            val (l, n0) = voltVerdict(ev)
            val d = if (av != null) av - ev else null
            val (l2, n) = if (d != null && Math.abs(d) > 0.4) maxOf(l, 1) to "$n0 The adapter and engine unit differ by %.2f V: check the OBD socket and its wiring.".format(d) else l to n0
            ps.add(P(Ic.BOLT, "Engine unit voltage (42)", "%.2f V".format(ev), l2, n))
        } else noData(Ic.BOLT, "Engine unit voltage (42)")
        m.values[0x0C]?.let { r -> ps.add(P(Ic.ENGINE, "Engine speed (0C)", "%.0f rpm".format(r), 0, if (r < 450) "Engine off or cranking." else if (r < 1100) "Idle. Alternator output is lowest here." else "Revved: charging should be at its best.")) } ?: noData(Ic.ENGINE, "Engine speed (0C)")
        m.values[0x04]?.let { x -> ps.add(P(Ic.GAUGE, "Calculated load (04)", "%.0f %%".format(x), if (x > 85) 1 else 0, if (x > 85) "Heavy engine load: the alternator also works harder." else "Normal load.")) } ?: noData(Ic.GAUGE, "Calculated load (04)")
        m.values[0x43]?.let { x -> ps.add(P(Ic.GAUGE, "Absolute load (43)", "%.0f %%".format(x), if (x > 90) 1 else 0, if (x > 90) "High air load for the engine speed." else "Normal.")) } ?: noData(Ic.GAUGE, "Absolute load (43)")
        m.values[0x05]?.let { x -> ps.add(P(Ic.THERM, "Coolant (05)", "%.0f °C".format(x), if (x > 108) 2 else if (x > 100) 1 else 0, if (x > 108) "Overheating." else if (x > 100) "Running hot." else if (x < 60) "Still warming up; charging voltage is higher on a cold engine." else "Normal.")) } ?: noData(Ic.THERM, "Coolant (05)")
        m.values[0x0F]?.let { x -> ps.add(P(Ic.WIND, "Intake air (0F)", "%.0f °C".format(x), if (x > 60) 1 else 0, if (x > 60) "Hot intake air; heat soak in the engine bay." else "Normal.")) }
        m.values[0x46]?.let { x -> ps.add(P(Ic.SUN, "Ambient (46)", "%.0f °C".format(x), 0, "Used to judge the expected charging voltage.")) }
        m.values[0x5C]?.let { x -> ps.add(P(Ic.DROP, "Oil temperature (5C)", "%.0f °C".format(x), if (x > 130) 2 else if (x > 115) 1 else 0, if (x > 130) "Oil too hot." else if (x > 115) "Oil running hot." else "Normal.")) }
        if (tata) {
            val t = TataPids.list
            t.getOrNull(0)?.let { d -> m.values[d.id]?.let { x -> val (l, n) = voltVerdict(x); ps.add(P(Ic.BOLT, "Battery supply voltage", "%.1f V".format(x), l, n)) } ?: noData(Ic.BOLT, "Battery supply voltage") }
            t.getOrNull(1)?.let { d -> m.values[d.id]?.let { x -> ps.add(P(Ic.BATTERY, "Battery state of charge", "%.0f %%".format(x), if (x < 30) 2 else if (x < 60) 1 else 0, if (x < 30) "Very low charge: drive a long way or charge it." else if (x < 60) "Moderate charge; a longer drive will top it up." else "Well charged.")) } ?: noData(Ic.BATTERY, "Battery state of charge") }
            t.getOrNull(2)?.let { d -> m.values[d.id]?.let { x -> ps.add(P(Ic.SHIELD, "Battery state of health", "%.0f %%".format(x), if (x < 60) 2 else if (x < 80) 1 else 0, if (x < 60) "Battery is worn out: plan a replacement." else if (x < 80) "Ageing: capacity is dropping." else "Healthy battery.")) } ?: noData(Ic.SHIELD, "Battery state of health") }
        }
        val known = ps.filter { it.lvl >= 0 }
        val worst = known.maxOfOrNull { it.lvl } ?: 0
        val bad = known.count { it.lvl == 2 }; val warn = known.count { it.lvl == 1 }
        val vc = if (known.isEmpty()) Ui.CYAN else lvlColor(worst)
        box.addView(LinearLayout(a).apply {
            gravity = android.view.Gravity.CENTER_VERTICAL
            background = ui.outlined(Color.argb(46, Color.red(vc), Color.green(vc), Color.blue(vc)), vc, 16, 2)
            setPadding(ui.dp(14), ui.dp(12), ui.dp(14), ui.dp(12))
            addView(ui.badge(if (known.isEmpty()) Ic.INFO else if (worst == 0) Ic.CHECK else Ic.WARN, vc, 40), LinearLayout.LayoutParams(ui.dp(40), ui.dp(40)).apply { rightMargin = ui.dp(12) })
            addView(LinearLayout(a).apply {
                orientation = LinearLayout.VERTICAL
                addView(ui.tv(if (known.isEmpty()) "No readings yet" else when (worst) { 0 -> "All normal"; 1 -> "$warn to check"; else -> "$bad fault" + (if (bad > 1) "s" else "") + (if (warn > 0) " · $warn to check" else "") }, 18f, vc, true))
                addView(ui.tv(if (known.isEmpty()) "Connect the adapter and start the engine." else (if (running) "Engine running: charging test" else "Engine off: resting battery") + " · ${known.size} readings", 12f, Ui.DIM))
            }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
        }, ui.lp(8))
        val short = mapOf("Adapter voltage" to "ADAPTER", "Engine unit voltage (42)" to "ECU VOLT", "Engine speed (0C)" to "RPM", "Calculated load (04)" to "LOAD",
            "Absolute load (43)" to "ABS LOAD", "Coolant (05)" to "COOLANT", "Intake air (0F)" to "INTAKE", "Ambient (46)" to "AMBIENT", "Oil temperature (5C)" to "OIL",
            "Battery supply voltage" to "SUPPLY", "Battery state of charge" to "CHARGE", "Battery state of health" to "HEALTH")
        val tiles = known.filter { it.lvl >= 0 }.map { q ->
            val col = lvlColor(q.lvl)
            val tag = when (q.lvl) { 0 -> "OK"; 1 -> "CHECK"; else -> "FAULT" }
            LinearLayout(a).apply {
                orientation = LinearLayout.VERTICAL
                background = ui.outlined(Color.argb(40, Color.red(col), Color.green(col), Color.blue(col)), col, 16, 2)
                setPadding(ui.dp(12), ui.dp(10), ui.dp(12), ui.dp(10))
                addView(LinearLayout(a).apply {
                    gravity = android.view.Gravity.CENTER_VERTICAL
                    addView(ui.iconView(q.ic, col, 16), LinearLayout.LayoutParams(ui.dp(18), ui.dp(18)).apply { rightMargin = ui.dp(6) })
                    addView(ui.tv(short[q.name] ?: q.name.uppercase(), 11f, Ui.DIM, true), LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
                    addView(ui.tv(tag, 10f, col, true))
                })
                addView(ui.tv(q.value ?: "--", 22f, Color.WHITE, true), ui.lp(4))
                addView(ui.tv(q.note, 11f, col), ui.lp(2))
            }
        }
        tiles.chunked(2).forEach { pair ->
            box.addView(ui.grid(*(pair + (if (pair.size == 1) listOf<View>(View(a)) else emptyList())).toTypedArray()), ui.lp(8))
        }
        box.addView(ui.tv("Uses the battery voltage and engine data every car reports. A smart alternator may lower the voltage on purpose, so judge a steady drive, not one moment.", 11.5f, Ui.DIM), ui.lp(4))
        box.addView(ui.btn("Clear readings", Ui.CARD) { AltLog.clear(); draw(a, ui, box, "", true) }, ui.lp(10))
        return s
    }
}

class AlternatorPage(a: MainActivity) : Page(a) {
    override val parent = "More"
    private lateinit var box: LinearLayout
    private var sig = ""
    override fun build(): View { box = ui.col(); return ui.scroll(box) }
    override fun onShow() { sig = AltUi.draw(a, ui, box, "", true) }
    override fun refresh() { sig = AltUi.draw(a, ui, box, sig) }
}

/** Extended (make-specific): every reading from the scan-tool capture. Verified ones are decoded; the others are shown as raw bytes. */
class TataDataPage(a: MainActivity) : Page(a) {
    override val parent = "More"
    private lateinit var box: LinearLayout
    private var sig = ""

    override fun build(): View { box = ui.col(); return ui.scroll(box) }
    override fun onShow() { sig = ""; draw() }
    override fun refresh() { draw() }

    private fun draw() {
        val m = ObdManager
        val tata = TataPids.applies(m.vehicle)
        if (tata) TataPids.wantRaw()
        val s = "${m.vehicle.make}|" + TataPids.list.joinToString { "${m.values[it.id]}" } + TataPids.rawHex.entries.joinToString { "${it.key}${it.value}" }
        if (s == sig) return
        sig = s
        box.removeAllViews()
        box.addView(ui.section("Extended data"))
        if (!tata) {
            box.addView(ui.iconCard(Ic.INFO, Ui.WARN, "Not available for this vehicle", "These readings exist only for supported makes. Other vehicles use the standard OBD readings, shown on Live data.", Ui.CARD), ui.lp(6))
            return
        }
        if (m.state != ObdManager.State.CONNECTED) box.addView(ui.iconCard(Ic.PLUG, Ui.WARN, "Not connected", "Connect the adapter. The readings come from the engine unit (7E0) and the body unit (756).", Ui.CARD), ui.lp(6))
        box.addView(ui.tv("Decoded readings", 17f, Ui.WHITE, true), ui.lp(10))
        for (t in TataPids.list) {
            val v = m.values[t.id]
            val shown = if (v == null) "no answer" else m.texts[t.id] ?: ("%.${t.decimals}f".format(v) + if (t.unit.isEmpty()) "" else " ${t.unit}")
            box.addView(ui.iconCard(Ic.CHECK, if (v == null) Ui.DIM else Ui.GOOD, t.name.removeSuffix(" (ext.)"), "$shown   ·   ${t.header} DID ${"%04X".format(t.did)}", Ui.CARD), ui.lp(6))
        }
        box.addView(ui.tv("Raw readings (scale not confirmed)", 17f, Ui.WHITE, true), ui.lp(14))
        box.addView(ui.tv("Bytes are shown as the car sends them. Note the dashboard value next to the bytes, and the scale can be worked out and added.", 12f, Ui.DIM), ui.lp(4))
        for (r in TataPids.raw) {
            val hex = TataPids.rawHex[r.did]
            box.addView(ui.iconCard(Ic.CODE, if (hex == null) Ui.DIM else Ui.WARN, r.name, (hex ?: "no answer yet") + "   ·   ${r.header} DID ${"%04X".format(r.did)}\n${r.hint}", Ui.CARD), ui.lp(6))
        }
    }
}
