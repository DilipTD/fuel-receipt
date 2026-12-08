package com.dilip.carobd

import android.graphics.Bitmap
import android.graphics.Canvas
import android.view.View
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.LooperMode
import java.io.File

/** Renders the real app screens (with the built-in car emulator) as 1080×1920 PNGs for the Play Store listing. */
@RunWith(org.robolectric.RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "w360dp-h640dp-port-xxhdpi")
@LooperMode(LooperMode.Mode.PAUSED)
@org.robolectric.annotation.GraphicsMode(org.robolectric.annotation.GraphicsMode.Mode.NATIVE)
class PlayShotsTest : SimBase() {
    private val pids = setOf(0x01, 0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x11, 0x1C, 0x1F, 0x20, 0x21, 0x2F, 0x30, 0x31, 0x33, 0x3C, 0x40, 0x42, 0x46, 0x4E)
    private fun drive(t: Double): EmuTransport.Car = when {
        t < 4 -> EmuTransport.Car(820.0, 0.0, coolant = 70.0)
        t < 12 -> { val s = (t - 4) * 12; EmuTransport.Car(1500 + s * 25, s, coolant = 82.0, throttle = 60.0, load = 70.0, maf = 30.0) }
        t < 60 -> EmuTransport.Car(2300.0, 78.0, coolant = 90.0, throttle = 32.0, load = 45.0, maf = 18.0)
        else -> EmuTransport.Car(800.0, 0.0, coolant = 90.0)
    }

    private fun shot(n: Int, name: String) {
        try {
            val v = act.window.decorView
            val w = 1080; val h = 1920
            v.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(h, View.MeasureSpec.EXACTLY))
            v.layout(0, 0, w, h)
            val bm = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            v.draw(Canvas(bm))
            val f = File("build/playshots/%02d_%s.png".format(n, name)); f.parentFile?.mkdirs()
            f.outputStream().use { bm.compress(Bitmap.CompressFormat.PNG, 100, it) }
            Report.ok("Screenshot $name (${f.length() / 1024} KB)")
        } catch (e: Throwable) { Report.bad("Screenshot $name failed", e) }
    }


    @Test
    fun screenshots() {
        prep()
        Report.head("Play Store screenshots")
        try { launch() } catch (e: Throwable) { Report.bad("start", e); Report.flush("Play screenshots"); return }
        val v = Db.activeVehicle(); v.name = "My car"; v.make = "Volkswagen"; v.model = "Polo"; v.fuel = "Petrol"; v.speedLimit = 90; v.rpmLimit = 6000; Db.saveVehicle(v); ObdManager.reloadVehicle()
        ObdManager.connect(act) { EmuTransport(::drive, pids) }
        if (!waitFor(25_000) { ObdManager.state == ObdManager.State.CONNECTED }) { Report.bad("no connection"); Report.flush("Play screenshots"); return }
        waitFor(40_000) { (ObdManager.values[0x0D] ?: 0.0) > 70 }
        Thread.sleep(2500); idle(500)
        val live = listOf("Home" to "home", "Dash" to "gauges", "Live" to "live_data", "Car" to "car_status", "Health" to "health", "Perf" to "performance", "Battery" to "battery")
        var n = 1
        for ((k, name) in live) { if (showPage(k)) { try { act.pages[k]!!.refresh() } catch (_: Throwable) {}; idle(400); shot(n++, name) } }
        for ((k, name) in listOf("Diag" to "fault_codes", "Trips" to "trips", "Signs" to "adas", "Garage" to "garage", "Fuel" to "fuel_log", "Road" to "road_assistant")) {
            if (showPage(k)) { try { act.pages[k]!!.refresh() } catch (_: Throwable) {}; idle(400); shot(n++, name) }
        }
        try { ObdManager.disconnect() } catch (_: Throwable) {}
        Report.flush("Play screenshots")
    }

    /** One page drawn from top to bottom (the normal shot shows only the first screen), so every row of a long page can be checked by eye. */
    private fun tall(page: String, name: String, maxH: Int = 16000) {
        try {
            val root = act.pages[page]!!.view
            val sv = if (root is android.widget.ScrollView) root else allViews(root).filterIsInstance<android.widget.ScrollView>().firstOrNull()
            if (sv == null) { Report.bad("Picture $name: no scroll view"); return }
            val content = sv.getChildAt(0)
            val w = 1080
            content.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED))
            val full = content.measuredHeight
            content.layout(0, 0, w, full)
            val bm = Bitmap.createBitmap(w, minOf(full, maxH), Bitmap.Config.ARGB_8888)
            val cv = Canvas(bm)
            cv.drawColor(Ui.BG)
            content.draw(cv)
            val f = File("build/playshots/%s.png".format(name)); f.parentFile?.mkdirs()
            f.outputStream().use { bm.compress(Bitmap.CompressFormat.PNG, 100, it) }
            Report.ok("Picture $name (${f.length() / 1024} KB, page ${full}px tall)")
            sv.requestLayout()
        } catch (e: Throwable) { Report.bad("Picture $name failed", e) }
    }

    /** The Live data page in each of its five view styles; the car runs hot with a weak charging voltage so amber and red readings show up too. */
    @Test
    fun liveStyles() {
        prep()
        Report.head("Live data view styles")
        try { launch() } catch (e: Throwable) { Report.bad("start", e); Report.flush("Live data view styles"); return }
        val v = Db.activeVehicle(); v.name = "My car"; v.make = "Volkswagen"; v.model = "Polo"; v.fuel = "Petrol"; v.speedLimit = 90; v.rpmLimit = 6000; Db.saveVehicle(v); ObdManager.reloadVehicle()
        ObdManager.connect(act) { EmuTransport({ _ -> EmuTransport.Car(2300.0, 78.0, coolant = 108.0, throttle = 32.0, load = 45.0, maf = 18.0, volt = 12.1) }, pids) }
        if (!waitFor(25_000) { ObdManager.state == ObdManager.State.CONNECTED }) { Report.bad("no connection"); Report.flush("Live data view styles"); return }
        waitFor(40_000) { (ObdManager.values[0x0D] ?: 0.0) > 70 }
        Thread.sleep(2500); idle(500)
        for ((i, st) in listOf("cards", "dials", "list", "tiles", "words").withIndex()) {
            Prefs.liveStyle = st
            if (!showPage("Live")) continue
            for (k in 1..2) {
                try { act.pages["Live"]!!.refresh() } catch (e: Throwable) { Report.bad("Live page refresh in the '$st' style crashed", e) }
                idle(400)
            }
            tall("Live", "live_${i + 1}_$st")
        }
        Prefs.liveStyle = "cards"
        try { ObdManager.disconnect() } catch (_: Throwable) {}
        Report.flush("Live data view styles")
    }
}
