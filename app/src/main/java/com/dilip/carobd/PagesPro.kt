package com.dilip.carobd

import android.content.Intent
import android.net.Uri
import android.view.View
import android.widget.LinearLayout

class ProPage(a: MainActivity) : Page(a) {
    override val parent = "More"
    private lateinit var box: LinearLayout

    override fun build(): View { box = ui.col(); return ui.scroll(box) }

    override fun onShow() { draw(); Pro.start(a) { a.runOnUiThread { if (a.current == "Pro") draw() } } }

    private fun draw() {
        box.removeAllViews()
        val on = Pro.isPro() && Pro.gated
        box.addView(ui.iconCard(Ic.BOLT, if (on) Ui.GOOD else Ui.CYAN, if (on) "Pro is active" else "Dr.Vittu OBDII Pro",
            if (!Pro.gated) "This build has every feature unlocked."
            else if (on) (if (Prefs.proLifetime) "Lifetime Pro – thank you for supporting the app." else "Yearly Pro is active.")
            else "Unlock the driver-assist features. Live data, fault codes, trips, fuel, garage, documents and backup stay free."))
        box.addView(ui.section("Pro includes", Ic.CHECK))
        for (t in listOf("Drive vision (ADAS): lane lines, vehicle ahead, distance, traffic-light colour, pedestrians", "Road assistant: speed limits, speed breakers, cameras, school zones, sign map",
            "Voice commands and hazard reporting by voice", "Service reset steps by car make, linked to the VIN", "Trip replay"))
            box.addView(ui.tv("•  $t", 13f, Ui.WHITE), ui.lp(3))
        if (Pro.gated && !on) {
            box.addView(ui.section("Choose", Ic.PLUG))
            val y = Pro.price(Pro.YEARLY); val l = Pro.price(Pro.LIFETIME)
            box.addView(ui.btn("Yearly Pro – " + (y?.let { "$it / year" } ?: "loading price…"), Ui.CYAN) { Pro.buy(a, Pro.YEARLY) }, ui.lp(6))
            box.addView(ui.btn("Lifetime Pro – " + (l?.let { "$it once" } ?: "loading price…"), Ui.GOOD) { Pro.buy(a, Pro.LIFETIME) }, ui.lp(6))
            box.addView(ui.btn("Restore purchases", Ui.CARD) { Pro.status = "Checking Google Play…"; Pro.start(a) { a.runOnUiThread { if (a.current == "Pro") draw() } }; draw() }, ui.lp(6))
        }
        if (Pro.gated && Prefs.proSub) box.addView(ui.btn("Manage or cancel subscription", Ui.CARD) {
            try { a.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/account/subscriptions?package=" + a.packageName))) } catch (_: Throwable) {}
        }, ui.lp(6))
        if (Pro.status.isNotEmpty()) box.addView(ui.tv(Pro.status, 12.5f, Ui.DIM), ui.lp(6))
        box.addView(ui.tv("Payments are handled by Google Play. The app never sees your card details. Subscriptions renew yearly until cancelled in Google Play; you can cancel any time. Refunds follow Google Play's policy.", 11.5f, Ui.DIM), ui.lp(8))
    }
}
