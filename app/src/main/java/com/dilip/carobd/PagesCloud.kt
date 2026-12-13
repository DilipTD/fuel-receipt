package com.dilip.carobd

import android.content.Intent
import android.view.View
import android.widget.LinearLayout

/**
 * Web dashboard: the app publishes to a cloud MQTT broker (works from any network) and the dashboard web page subscribes to it.
 * This page walks through the setup and builds the link for the dashboard.
 */
class CloudPage(a: MainActivity) : Page(a) {
    override val parent = "More"
    private val DEFAULT_DASH = "https://raw.githack.com/DilipTD/fuel-receipt/car-obd-app/docs/dashboard.html"
    private lateinit var box: LinearLayout

    override fun build(): View { box = ui.col(); return ui.scroll(box) }
    override fun onShow() { draw() }
    /** The page is refreshed often (status changes); rebuilding it would wipe the field being typed in, so only the status card is updated. */
    override fun refresh() { drawStatus(); drawSyncStatus() }
    private var syncBox: LinearLayout? = null

    private fun drawSyncStatus() {
        val sb = syncBox ?: return
        sb.removeAllViews()
        val st = Sync.status; val ok = st.startsWith("Connected")
        val last = Prefs.syncLastT
        sb.addView(ui.iconCard(Ic.PLUG, if (ok) Ui.GOOD else if (Prefs.syncOn) Ui.WARN else Ui.DIM, if (ok) "Phone sync is running" else st,
            if (ok) st + (if (last > 0) " · last check " + ui.date(last, "HH:mm:ss") else "") else if (Prefs.syncKey.isBlank()) "Create a key below, then enter the same key on the other phone" else Prefs.syncHost, Ui.CARD), ui.lp(2))
    }

    /** iPhone ⇄ Android sync: same key on both phones, data travels encrypted through an MQTT broker. */
    private fun drawSync() {
        box.addView(ui.section("Phone sync · iPhone ⇄ Android", Ic.CLOUD))
        box.addView(ui.hint("Keeps drives (with routes), fill-ups, service records and your car's settings the same on your iPhone and Android phone. Drive with either phone; the other one is updated automatically. Data is encrypted with your sync key before it leaves the phone.", 12.5f), ui.lp(4))
        syncBox = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        box.addView(syncBox, ui.lp(6)); drawSyncStatus()
        if (Sync.norm(Prefs.syncKey).isEmpty()) {
            box.addView(ui.btn("Create sync key (first phone)", Ui.GOOD) {
                Prefs.syncKey = Sync.newKey(); Prefs.syncOn = true; Sync.apply(); ui.toast("Sync key created – enter the same key on the other phone"); draw()
            }, ui.lp(6))
            val key = ui.edit("XXXX-XXXX-XXXX-XXXX", "")
            box.addView(ui.labeled("Or enter the key from your other phone", key), ui.lp(8))
            box.addView(ui.btn("Join with this key", Ui.ACC) {
                val k = key.text.toString()
                if (Sync.norm(k).length < 12) ui.toast("The key has 16 letters and numbers") else { Prefs.syncKey = Sync.pretty(k); Prefs.syncOn = true; Sync.apply(); ui.toast("Joining…"); draw() }
            }, ui.lp(6))
        } else {
            box.addView(ui.card("Your sync key (enter the same on the other phone):\n" + Sync.pretty(Prefs.syncKey), 13f), ui.lp(6))
            box.addView(ui.row(
                ui.btn("Copy key", Ui.ACC) { (a.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager).setPrimaryClip(android.content.ClipData.newPlainText("sync key", Sync.pretty(Prefs.syncKey))); ui.toast("Key copied") },
                ui.btn("Share", Ui.CARD) { a.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply { type = "text/plain"; putExtra(Intent.EXTRA_TEXT, "Dr. Vittu OBDII sync key:\n" + Sync.pretty(Prefs.syncKey)) }, "Share sync key")) }
            ), ui.lp(6))
            box.addView(ui.check("Phone sync is on", Prefs.syncOn).apply { setOnCheckedChangeListener { _, on -> Prefs.syncOn = on; Sync.apply(); box.postDelayed({ drawSyncStatus() }, 1500) } }, ui.lp(6))
            box.addView(ui.row(
                ui.btn("Sync now", Ui.GOOD) { Sync.apply(); ui.toast("Syncing…"); box.postDelayed({ drawSyncStatus() }, 2500) },
                ui.btn("Resend everything", Ui.CARD) { Sync.resendAll(); ui.toast("Sending everything again…"); box.postDelayed({ drawSyncStatus() }, 2500) },
                ui.btn("Use another key", Ui.CARD) { Prefs.syncKey = ""; Prefs.syncOn = false; Prefs.syncPushed = "{}"; Prefs.syncTombs = "{}"; Sync.apply(); draw() }
            ), ui.lp(6))
        }
        val sh = ui.edit("broker.emqx.io", Prefs.syncHost); val sp = ui.edit("8883", Prefs.syncPort.toString())
        val su = ui.edit("optional", Prefs.syncUser); val spw = ui.edit("optional", Prefs.syncPass).apply { inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD }
        box.addView(ui.hint("Broker for phone sync. The free public one works with no sign-up; your data stays encrypted. Use your own broker if you prefer.", 11.5f), ui.lp(8))
        box.addView(ui.labeled("Broker address", sh), ui.lp(4)); box.addView(ui.labeled("Port (8883 = encrypted)", sp), ui.lp(4))
        box.addView(ui.labeled("User", su), ui.lp(4)); box.addView(ui.labeled("Password", spw), ui.lp(4))
        box.addView(ui.btn("Save broker settings", Ui.CARD) {
            Prefs.syncHost = sh.text.toString().trim().ifEmpty { "broker.emqx.io" }; Prefs.syncPort = sp.text.toString().trim().toIntOrNull() ?: 8883
            Prefs.syncTls = Prefs.syncPort != 1883; Prefs.syncUser = su.text.toString().trim(); Prefs.syncPass = spw.text.toString().trim()
            Sync.apply(); ui.toast("Saved"); box.postDelayed({ drawSyncStatus() }, 2000)
        }, ui.lp(6))
    }
    private var statusBox: LinearLayout? = null

    private fun drawStatus() {
        val sb = statusBox ?: return
        sb.removeAllViews()
        val st = Mqtt.status
        val ok = st.startsWith("Connected")
        sb.addView(ui.iconCard(Ic.PLUG, if (ok) Ui.GOOD else if (Prefs.mqttOn) Ui.WARN else Ui.DIM, if (ok) "Sending to the cloud" else st,
            if (Prefs.mqttHost.isBlank()) "Step 1 below" else "${Prefs.mqttHost}:${Prefs.mqttPort} · ${Mqtt.sent} messages sent", Ui.CARD), ui.lp(2))
    }

    /** Where the dashboard page is hosted; the settings travel in the part after # so they never reach a server. */
    private fun link(): String {
        val q = "h=" + java.net.URLEncoder.encode(Prefs.mqttHost.trim(), "UTF-8") + "&p=" + Prefs.dashWsPort + "&t=" + java.net.URLEncoder.encode(Mqtt.topicRoot(), "UTF-8") +
            (if (Prefs.mqttUser.isNotEmpty()) "&u=" + java.net.URLEncoder.encode(Prefs.mqttUser, "UTF-8") else "")
        return dashBase() + "#" + q
    }

    /** host:websocket-port/topic – everything the dashboard needs, no password inside. */
    private fun pairing() = "${Prefs.mqttHost.trim()}:${Prefs.dashWsPort}/${Mqtt.topicRoot()}"

    private fun dashBase() = Prefs.dashUrl.trim().ifEmpty { DEFAULT_DASH }

    private fun draw() {
        box.removeAllViews()
        drawSync()
        box.addView(ui.section("Web dashboard", Ic.CLOUD))
        box.addView(ui.hint("See your car live from any browser, on any network. The app sends data to a cloud broker; the dashboard reads it from there. Only while the adapter is connected.", 12.5f), ui.lp(4))
        statusBox = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        box.addView(statusBox, ui.lp(8)); drawStatus()

        box.addView(ui.section("Quick start · free public server", Ic.PLUG))
        box.addView(ui.card("No sign-up. Uses the free public broker broker.emqx.io with a secret random topic made for this phone, so nobody can find your data without the pairing code. Public servers are open to everyone, so keep the pairing code private.", 12f), ui.lp(4))
        box.addView(ui.btn("Use free public server", Ui.GOOD) {
            Prefs.mqttHost = "broker.emqx.io"; Prefs.mqttPort = 8883; Prefs.mqttTls = true; Prefs.dashWsPort = 8084
            Prefs.mqttUser = ""; Prefs.mqttPass = ""; Prefs.mqttBase = "carobd-" + Prefs.dashToken; Prefs.mqttOn = true; if (Prefs.mqttSec > 5) Prefs.mqttSec = 5
            Mqtt.apply(a); ui.toast("Connecting…"); draw(); box.postDelayed({ drawStatus() }, 2500)
        }, ui.lp(6))
        if (Prefs.mqttHost.isNotBlank()) {
            box.addView(ui.btn("Open dashboard in browser", Ui.ACC) { try { a.startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse(link()))) } catch (_: Exception) { ui.toast("No browser found") } }, ui.lp(6))
            val code = pairing()
            box.addView(ui.card("Pairing code (type or paste it into the dashboard):\n$code", 12.5f), ui.lp(6))
            box.addView(ui.row(
                ui.btn("Copy pairing code", Ui.ACC) { (a.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager).setPrimaryClip(android.content.ClipData.newPlainText("pairing", code)); ui.toast("Pairing code copied") },
                ui.btn("Share", Ui.CARD) { a.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply { type = "text/plain"; putExtra(Intent.EXTRA_TEXT, "Dr. Vittu OBDII dashboard pairing code:\n$code") }, "Share pairing code")) }
            ), ui.lp(6))
        }
        box.addView(ui.section("Or your own broker", Ic.DATABASE))
        box.addView(ui.card("Create a free broker (HiveMQ Cloud, about 2 minutes): sign up, create a Serverless cluster, then Access Management → add a user and password with Publish and Subscribe. Copy the cluster address (like abc123.s1.eu.hivemq.cloud).", 12f), ui.lp(4))
        val host = ui.edit("abc123.s1.eu.hivemq.cloud", Prefs.mqttHost)
        val user = ui.edit("broker user", Prefs.mqttUser)
        val pass = ui.edit("broker password", Prefs.mqttPass).apply { inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD }
        val dash = ui.edit("leave empty to use the built-in dashboard address", Prefs.dashUrl)
        box.addView(ui.labeled("Cluster address", host), ui.lp(6))
        box.addView(ui.labeled("User", user), ui.lp(6))
        box.addView(ui.labeled("Password", pass), ui.lp(6))
        fun save() {
            Prefs.mqttHost = host.text.toString().trim(); Prefs.mqttUser = user.text.toString().trim(); Prefs.mqttPass = pass.text.toString().trim()
            Prefs.dashUrl = dash.text.toString().trim()
            Prefs.mqttTls = true; Prefs.mqttPort = 8883; Prefs.dashWsPort = if (Prefs.mqttHost.endsWith("emqx.io")) 8084 else 8884; Prefs.mqttOn = Prefs.mqttHost.isNotBlank(); if (Prefs.mqttSec > 5) Prefs.mqttSec = 5
            Mqtt.apply(a)
        }
        box.addView(ui.row(
            ui.btn("Save & connect", Ui.GOOD) { save(); ui.toast("Connecting…"); a.runOnUiThread { box.postDelayed({ drawStatus() }, 2500) } },
            ui.btn("Test", Ui.CARD) { save(); Mqtt.test { m -> a.runOnUiThread { ui.toast(m) } } }
        ), ui.lp(8))

        box.addView(ui.section("2 · Open the dashboard", Ic.CLOUD))
        box.addView(ui.card("Host the dashboard.html file anywhere (GitHub Pages, any web host) or just open it from your computer or phone. Paste its address below to get a ready-made link.", 12f), ui.lp(4))
        box.addView(ui.labeled("Dashboard address (optional)", dash), ui.lp(6))
        val l = link()
        box.addView(ui.row(
            ui.btn("Share link", Ui.ACC) {
                save()
                a.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply { type = "text/plain"
                    putExtra(Intent.EXTRA_TEXT, "Dr. Vittu OBDII dashboard (enter the broker password on first open):\n" + link()) }, "Share dashboard link"))
            },
            ui.btn("Copy link", Ui.CARD) { save(); (a.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager).setPrimaryClip(android.content.ClipData.newPlainText("dashboard", link())); ui.toast("Link copied") }
        ), ui.lp(8))
        box.addView(ui.tv(l, 11f, Ui.DIM), ui.lp(4))
        box.addView(ui.section("What the dashboard shows", Ic.INFO))
        box.addView(ui.card("Live speed, RPM, coolant, battery, fuel, range, economy and road limit; engine / adapter / check-engine status; the car's position on a map with its trail; and your last 20 trips.\n\n" +
            "The broker password is never put in the link. You type it once in the dashboard and it stays in that browser only. Data travels encrypted (TLS). Home Assistant can read the same broker too.", 12f), ui.lp(6))
    }
}
