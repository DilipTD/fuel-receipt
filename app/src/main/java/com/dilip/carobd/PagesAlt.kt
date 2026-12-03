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
        val pl = StringBuilder()
        fun line(n: String, x: String?) { pl.append("%-24s %s\n".format(n, x ?: "--")) }
        line("Adapter voltage", m.batteryV?.let { "%.2f V".format(it) })
        line("Engine unit voltage (42)", m.values[0x42]?.let { "%.2f V".format(it) })
        line("Engine speed (0C)", m.values[0x0C]?.let { "%.0f rpm".format(it) })
        line("Calculated load (04)", m.values[0x04]?.let { "%.0f %%".format(it) })
        line("Absolute load (43)", m.values[0x43]?.let { "%.0f %%".format(it) })
        line("Coolant (05)", m.values[0x05]?.let { "%.0f °C".format(it) })
        line("Intake air (0F)", m.values[0x0F]?.let { "%.0f °C".format(it) })
        line("Ambient (46)", m.values[0x46]?.let { "%.0f °C".format(it) })
        line("Oil temperature (5C)", m.values[0x5C]?.let { "%.0f °C".format(it) })
        if (tata) {
            for (t in TataPids.list.take(3)) line(t.name.removeSuffix(" (ext.)"), m.values[t.id]?.let { "%.${t.decimals}f".format(it) + " " + t.unit })
            for (rw in TataPids.raw.filter { it.did in listOf(0x12D6, 0x12EA, 0x12EE, 0x12DA, 0x12F4) }) line(rw.name, TataPids.rawHex[rw.did])
        }
        box.addView(ui.mono(pl.toString().trimEnd(), 12f), ui.lp(4))
        if (tata) box.addView(ui.tv("The smart-alternator values (setpoint, PWM duty, current) are raw bytes until their scale is confirmed. All raw readings are on the Extended data page.", 11.5f, Ui.DIM), ui.lp(4))
        else box.addView(ui.tv("Uses the battery voltage and engine data every car reports. A smart alternator may lower the voltage on purpose, so judge a steady drive, not one moment.", 11.5f, Ui.DIM), ui.lp(4))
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
