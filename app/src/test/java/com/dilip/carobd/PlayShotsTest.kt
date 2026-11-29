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

    private fun waitFor(ms: Long, c: () -> Boolean): Boolean { val end = System.currentTimeMillis() + ms; while (System.currentTimeMillis() < end) { if (c()) return true; Thread.sleep(200); idle(200) }; return c() }

    @Test
    fun screenshots() {
        prep()
        Report.head("Play Store screenshots")
        try { launch() } catch (e: Throwable) { Report.bad("start", e); Report.flush("Play screenshots"); return }
        val v = Db.activeVehicle(); v.name = "My car"; v.make = "Volkswagen"; v.model = "Polo"; v.fuel = "Petrol"; v.speedLimit = 90; v.rpmLimit = 6000; Db.saveVehicle(v); ObdManager.reloadVehicle()
        lateinit var emu: EmuTransport
        ObdManager.connect(act) { EmuTransport(::drive, pids).also { emu = it } }
        if (!waitFor(25_000) { ObdManager.state == ObdManager.State.CONNECTED }) { Report.bad("no connection"); Report.flush("Play screenshots"); return }
        waitFor(40_000) { (ObdManager.values[0x0D] ?: 0.0) > 70 }
        Thread.sleep(2500); idle(500)
        val live = listOf("Home" to "home", "Dash" to "gauges", "Live" to "live_data", "Car" to "car_status", "Health" to "health", "Perf" to "performance", "Battery" to "battery")
        var n = 1
        for ((k, name) in live) { if (showPage(k)) { try { act.pages[k]!!.refresh() } catch (_: Throwable) {}; idle(400); shot(n++, name) } }
        for ((k, name) in listOf("Diag" to "fault_codes", "Trips" to "trips", "Signs" to "adas", "Garage" to "garage", "Reset" to "service_reset", "Fuel" to "fuel_log", "Road" to "road_assistant")) {
            if (showPage(k)) { try { act.pages[k]!!.refresh() } catch (_: Throwable) {}; idle(400); shot(n++, name) }
        }
        try { ObdManager.disconnect() } catch (_: Throwable) {}
        Report.flush("Play screenshots")
    }
}
