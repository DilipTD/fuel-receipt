package com.dilip.carobd

import android.graphics.Color
import android.graphics.Typeface
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout
import android.widget.TextView

/** Every standard OBD-II reading as a plain table: name, address (mode and PID), value and unit. */
class ObdDataPage(a: MainActivity) : Page(a) {
    override val parent = "More"
    private lateinit var box: LinearLayout
    private var sig = ""

    override fun build(): View { box = ui.col(); return ui.scroll(box) }
    override fun onShow() { sig = ""; draw() }
    override fun refresh() { draw() }

    private fun cell(t: String, w: Float, bold: Boolean = false, col: Int = Ui.WHITE, right: Boolean = false) = ui.tv(t, 12.5f, col, bold).apply {
        typeface = if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
        if (right) gravity = Gravity.END
        layoutParams = LinearLayout.LayoutParams(0, Ui.WRAP, w)
    }

    private fun draw() {
        val m = ObdManager
        val sup = m.supported
        val defs = Pids.list.filter { it.pid < 0x10000 && !Pids.isBitmap(it.pid) && (sup.isEmpty() || it.pid in sup) }
        val s = "${m.state}|${sup.size}|" + defs.joinToString { "${m.values[it.pid]}${m.texts[it.pid]}" } + "|${m.batteryV}"
        if (s == sig) return
        sig = s
        box.removeAllViews()
        box.addView(ui.section("OBD Data", Ic.DATABASE))
        if (m.state != ObdManager.State.CONNECTED) box.addView(ui.iconCard(Ic.PLUG, Ui.WARN, "Not connected", "Connect the adapter to see live values.", Ui.CARD), ui.lp(6))
        val table = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            background = ui.rounded(Ui.CARD, 14)
            setPadding(ui.dp(10), ui.dp(8), ui.dp(10), ui.dp(8))
        }
        fun row(n: String, ad: String, v: String, u: String, head: Boolean = false, tint: Int = 0) {
            val r = LinearLayout(a).apply {
                setPadding(ui.dp(2), ui.dp(7), ui.dp(2), ui.dp(7))
                if (tint != 0) setBackgroundColor(tint)
                addView(cell(n, 3.1f, head, if (head) Ui.DIM else Ui.WHITE))
                addView(cell(ad, 1.2f, head, if (head) Ui.DIM else Ui.CYAN))
                addView(cell(v, 1.7f, head, if (head) Ui.DIM else Ui.GOOD, true))
                addView(cell(u, 1.0f, head, Ui.DIM).apply { setPadding(ui.dp(8), 0, 0, 0) })
            }
            table.addView(r)
        }
        row("Name", "Address", "Value", "Unit", true)
        row("Adapter voltage", "ATRV", m.batteryV?.let { "%.2f".format(it) } ?: "--", "V")
        var k = 0
        for (d in defs) {
            val txt = m.texts[d.pid]
            val v = m.values[d.pid]
            val shown = txt ?: v?.let { "%.${d.decimals}f".format(it) } ?: "--"
            row(d.name, "01 %02X".format(d.pid and 0xFF), shown, if (txt != null) "" else d.unit, false, if (k++ % 2 == 1) Color.argb(18, 255, 255, 255) else 0)
        }
        box.addView(table, ui.lp(8))
        box.addView(ui.tv("Address is the standard OBD-II mode 01 and PID in hex. Only readings your car reports are listed.", 11.5f, Ui.DIM), ui.lp(8))
    }
}
