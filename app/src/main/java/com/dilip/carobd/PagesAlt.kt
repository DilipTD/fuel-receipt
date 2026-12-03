package com.dilip.carobd

import android.graphics.Color
import android.view.View
import android.widget.LinearLayout

private fun lvlColor(l: Int) = when (l) { 2 -> Ui.BAD; 1 -> Ui.WARN; else -> Ui.GOOD }

/** Charging-circuit analysis: voltage against engine speed and load while the engine runs, with plain verdicts. */
class AlternatorPage(a: MainActivity) : Page(a) {
    override val parent = "More"
    private lateinit var box: LinearLayout
    private var sig = ""

    override fun build(): View { box = ui.col(); return ui.scroll(box) }
    override fun onShow() { sig = ""; draw() }
    override fun refresh() { draw() }

    private fun draw() {
        val m = ObdManager
        val tata = TataPids.applies(m.vehicle.make)
        if (tata) TataPids.wantRaw()
        val all = AltLog.samples()
        val s = "${all.size}|${m.batteryV}|${m.values[0x0C]}|${m.values[0x10001]}|${m.values[0x10002]}|${m.values[0x10003]}"
        if (s == sig) return
        sig = s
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
                when (worst) { 0 -> "Charging circuit looks healthy"; 1 -> "Check the charging circuit"; else -> "Charging fault likely" },
                "Based on ${r.n} readings (${r.n * 2} s) with the engine running.", Ui.CARD), ui.lp(8))
            val (a1, b1) = ui.stat(Ic.BOLT, "Average", Ui.GOOD); b1.text = "%.2f V".format(r.avg)
            val (a2, b2) = ui.stat(Ic.CHART, "Range", Ui.ORANGE); b2.text = "%.1f–%.1f".format(r.min, r.max)
            val (a3, b3) = ui.stat(Ic.PULSE, "Ripple ±", Ui.VIOLET); b3.text = "%.2f V".format(r.sd)
            box.addView(ui.row(a1, a2, a3), ui.lp(6))
            val (a4, b4) = ui.stat(Ic.TIMER, "At idle", Ui.CYAN); b4.text = r.idle?.let { "%.2f V".format(it) } ?: "--"
            val (a5, b5) = ui.stat(Ic.ENGINE, "Revved", Ui.CYAN); b5.text = r.cruise?.let { "%.2f V".format(it) } ?: "--"
            val (a6, b6) = ui.stat(Ic.GAUGE, "Heavy load", Ui.ORANGE); b6.text = r.loadAvg?.let { "%.2f V".format(it) } ?: "--"
            box.addView(ui.row(a4, a5, a6), ui.lp(6))
            for (f in r.findings) box.addView(ui.iconCard(if (f.level == 0) Ic.CHECK else Ic.WARN, lvlColor(f.level), f.title, f.text, Ui.CARD), ui.lp(6))
        }
        val run = all.filter { it.rpm > 450 }
        if (run.size >= 3) {
            val c1 = LineChart(a, 150); c1.set(run.map { it.v.toFloat() }.toFloatArray(), "Battery voltage", " V", Color.parseColor("#FFB300")); box.addView(c1, ui.lp(10))
            val c2 = LineChart(a, 120); c2.set(run.map { it.rpm.toFloat() }.toFloatArray(), "Engine speed", " rpm", Color.parseColor("#4FC3F7")); box.addView(c2, ui.lp(8))
        }
        if (tata) {
            box.addView(ui.section("Smart alternator", Ic.BOLT))
            box.addView(ui.tv("Setpoint, PWM duty and current are listed on the Extended data page as raw bytes until their scale is confirmed.", 12f, Ui.DIM), ui.lp(4))
            box.addView(ui.btn("Open extended data", Ui.CARD) { a.show("TataData") }, ui.lp(6))
        } else box.addView(ui.tv("Uses the battery voltage and engine data every car reports. A smart alternator may lower the voltage on purpose, so judge a steady drive, not one moment.", 12f, Ui.DIM), ui.lp(10))
        box.addView(ui.btn("Clear readings", Ui.CARD) { AltLog.clear(); sig = ""; draw() }, ui.lp(10))
    }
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
        val tata = TataPids.applies(m.vehicle.make)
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
