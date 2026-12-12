package com.dilip.carobd

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.WindowInsets
import android.view.WindowManager
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView

@SuppressLint("MissingPermission", "SetTextI18n")
/** Screens that show live gauges and need fast polling. */
val LIVE_PAGES = setOf("Dash", "Live", "Car", "HUD", "Perf", "Battery", "Health")

class MainActivity : Activity() {
    lateinit var ui: Ui
    private lateinit var header: LinearLayout
    private lateinit var titleTv: TextView
    private lateinit var titleIc: android.widget.ImageView
    private lateinit var titleChip: LinearLayout
    private lateinit var titleBar: View
    private lateinit var subTv: TextView
    private lateinit var stDot: View
    private var dotAnim: android.animation.ObjectAnimator? = null
    private lateinit var stTv: TextView
    private lateinit var stBox: LinearLayout
    private lateinit var backBtn: android.widget.ImageView
    private lateinit var logo: LogoView
    lateinit var searchBtn: android.widget.ImageView
    lateinit var gearBtn: android.widget.ImageView
    private var configShown = false
    private val navIcons = HashMap<String, IconDrawable>()
    private val navLabels = HashMap<String, TextView>()
    private val titles = mapOf(
        "Connect" to "Connect", "Home" to "Home", "Road" to "Road assistant", "Signs" to "ADAS", "Vision" to "Drive vision", "Pro" to "Pro", "Welcome" to "Welcome", "Backup" to "Backup & Export", "ExportData" to "Export Data", "AutoExport" to "Export When a Trip Ends", "TripReplay" to "Driving replay", "Violations" to "Speed limit violations", "Dash" to "Gauges", "Live" to "Live data", "Trips" to "Trips", "Diag" to "Diagnostics",
        "More" to "My car", "Garage" to "Garage", "Fuel" to "Fuel log", "Maint" to "Maintenance", "Analysis" to "Analysis",
        "Settings" to "Settings", "Alerts" to "Alert centre", "Review" to "Review", "ObdData" to "OBD Data", "Cloud" to "Web dashboard", "Perf" to "Performance", "Battery" to "Battery",
        "About" to "Help & about", "Docs" to "Documents", "Perms" to "Permissions", "Health" to "Car health", "Car" to "Drive mode", "FuelAdd" to "Fill-up", "TripDetail" to "Trip details", "HeartDetail" to "Heart rate", "HUD" to "HUD", "Reports" to "Reports", "Faq" to "Help & FAQ", "Calc" to "Calculator", "Reset" to "Service reset", "Stats" to "Statistics", "StatsDetail" to "Statistics"
    )
    /** Icon and accent colour that make each page title recognisable. */
    private fun titleStyle(name: String): Pair<Ic, Int> = when (name) {
        "Connect" -> Ic.PLUG to Ui.CYAN; "Home" -> Ic.HOME to Ui.CYAN; "Road" -> Ic.NAV to Color.parseColor("#2FB67A")
        "Signs" -> Ic.SCAN to Ui.VIOLET; "Vision" -> Ic.SCAN to Ui.VIOLET; "Welcome" -> Ic.CHECK to Ui.CYAN
        "Pro" -> Ic.BOLT to Color.parseColor("#FFB300"); "Backup" -> Ic.CLOUD to Ui.VIOLET; "ExportData" -> Ic.UPLOAD to Ui.CYAN; "AutoExport" -> Ic.REFRESH to Ui.GOOD; "TripReplay" -> Ic.ROUTE to Ui.CYAN; "Violations" -> Ic.WARN to Ui.BAD; "Dash" -> Ic.GAUGE to Ui.CYAN
        "More" -> Ic.CAR to Ui.CYAN; "Garage" -> Ic.CAR to Color.parseColor("#FF8A3D"); "Fuel", "FuelAdd" -> Ic.FUEL to Color.parseColor("#FFB300")
        "Maint" -> Ic.WRENCH to Color.parseColor("#FF8A3D"); "Analysis" -> Ic.CHART to Ui.VIOLET; "Settings" -> Ic.GEAR to Color.parseColor("#9AA7B5")
        "Review" -> Ic.NAV to Color.parseColor("#2FB67A"); "ObdData" -> Ic.DATABASE to Ui.CYAN; "Cloud" -> Ic.CLOUD to Ui.CYAN; "Alerts" -> Ic.BELL to Color.parseColor("#E5484D"); "Perf" -> Ic.TIMER to Color.parseColor("#FF8A3D"); "Battery" -> Ic.BATTERY to Color.parseColor("#2FB67A")
        "About" -> Ic.INFO to Ui.CYAN; "Docs" -> Ic.DOC to Ui.VIOLET; "Legal" -> Ic.SHIELD to Ui.VIOLET; "Perms" -> Ic.SHIELD to Color.parseColor("#2FB67A")
        "Health" -> Ic.PULSE to Color.parseColor("#2FB67A"); "Car" -> Ic.CAR to Ui.CYAN; "TripDetail" -> Ic.ROUTE to Ui.CYAN; "HeartDetail" -> Ic.PULSE to Ui.BAD; "HUD" -> Ic.GAUGE to Ui.CYAN; "Stats", "StatsDetail" -> Ic.CHART to Ui.CYAN
        else -> Ic.GRID to Ui.CYAN
    }
    private lateinit var content: FrameLayout
    private lateinit var rootRef: View
    private var inFull = false
    private lateinit var nav: FrameLayout
    private lateinit var navRow: LinearLayout
    private lateinit var navWrap: FrameLayout
    private lateinit var navInd: View
    val pages = LinkedHashMap<String, Page>()
    private val navButtons = HashMap<String, LinearLayout>()
    var current = "Home"
        private set
    private var lastState = ObdManager.State.DISCONNECTED
    var btAdapter: BluetoothAdapter? = null
    var selectedTripId = 0L
    /** Set by "Short replay of the max speed spot": index (in the GPS points of the trip) to centre a 30 s replay on, else -1. */
    var replayMaxIdx = -1
    /** Index (in the GPS points of the drive) of a spot to open the short replay at, e.g. a speed-limit violation; -1 = none. */
    var replayAt = -1
    var selectedFuelId = 0L
    private val tabs = listOf("Home", "Trips", "Fuel", "More")
    private val handler = Handler(Looper.getMainLooper())

    private val tick = object : Runnable {
        override fun run() {
            refresh()
            handler.postDelayed(this, if (ObdManager.livePage) 250L else 500L)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Prefs.init(this)
        Theme.palette()
        ObdManager.init(this)
        ui = Ui(this)
        // "Lock to this car": a different car's VIN than the saved one -> ask whether to switch vehicle, update the VIN or keep going
        ObdManager.vinListener = { saved, found, match -> runOnUiThread {
            val cur = ObdManager.vehicle
            val b = android.app.AlertDialog.Builder(this).setTitle("Different car connected")
                .setMessage("This car's VIN is $found.\n\n\"${cur.name}\" is saved with VIN $saved.\n\n" +
                    (if (match != null) "The VIN matches your saved vehicle \"${match.name}\". " else "No saved vehicle has this VIN (add it in Garage). ") +
                    "Trips, fuel and battery history are recorded under the active vehicle, so they would be mixed with the wrong car.")
                .setNegativeButton("Keep ${cur.name}") { _, _ -> ObdManager.keepVin(found) }
                .setNeutralButton("Same car – update VIN") { _, _ -> cur.vin = found; Db.saveVehicle(cur); ui.toast("VIN updated") }
            if (match != null) b.setPositiveButton("Switch to ${match.name}") { _, _ ->
                if (ObdManager.engine.current != null) ObdManager.stopTrip()
                Prefs.activeVehicle = match.id; ObdManager.reloadVehicle(); ui.toast("Switched to ${match.name}")
            }
            b.show()
        } }
        btAdapter = (getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter
        window.statusBarColor = Ui.BG
        window.navigationBarColor = Ui.CARD

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Ui.BG)
        }
        logo = LogoView(this)
        backBtn = ui.iconView(Ic.BACK, Ui.WHITE, 22).apply {
            background = ui.rounded(Ui.CARD, 12)
            setPadding(ui.dp(7), ui.dp(7), ui.dp(7), ui.dp(7))
            setOnClickListener { onBackPressed() }
            visibility = View.GONE
        }
        titleTv = ui.tv("", 22f, Ui.WHITE, true)
        subTv = ui.tv("", 11.5f, Ui.DIM).apply { isSingleLine = true; ellipsize = android.text.TextUtils.TruncateAt.END }
        stDot = View(this)
        stTv = ui.tv("", 11.5f, Ui.WHITE, true)
        stBox = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(ui.dp(10), ui.dp(6), ui.dp(12), ui.dp(6))
            addView(stDot, LinearLayout.LayoutParams(ui.dp(9), ui.dp(9)).apply { rightMargin = ui.dp(6) })
            addView(stTv)
            setOnClickListener { show("Connect") }
        }
        header = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(ui.dp(16), ui.dp(14), ui.dp(16), ui.dp(12))
            addView(backBtn, LinearLayout.LayoutParams(ui.dp(38), ui.dp(38)).apply { rightMargin = ui.dp(10) })
            addView(logo, LinearLayout.LayoutParams(ui.dp(38), ui.dp(38)).apply { rightMargin = ui.dp(10) })
            titleIc = ui.iconView(Ic.GRID, Ui.WHITE, 17)
            titleChip = LinearLayout(this@MainActivity).apply { gravity = Gravity.CENTER; addView(titleIc) }
            titleBar = View(this@MainActivity); titleChip.visibility = View.GONE; titleBar.visibility = View.GONE   // iOS style: plain title, no accent chip or bar
            addView(LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                addView(LinearLayout(this@MainActivity).apply {
                    gravity = Gravity.CENTER_VERTICAL
                    addView(titleChip, LinearLayout.LayoutParams(ui.dp(28), ui.dp(28)).apply { rightMargin = ui.dp(8) })
                    addView(titleTv)
                })
                addView(titleBar, LinearLayout.LayoutParams(ui.dp(56), ui.dp(3)))
                addView(subTv)
            }, LinearLayout.LayoutParams(0, Ui.WRAP, 1f))
            searchBtn = ui.iconView(Ic.SEARCH, Ui.WHITE, 20).apply {
                background = ui.rounded(Ui.CARD, 12)
                setPadding(ui.dp(8), ui.dp(8), ui.dp(8), ui.dp(8))
                contentDescription = "Search"
                setOnClickListener { searchDialog() }
            }
            gearBtn = ui.iconView(Ic.GEAR, Ui.WHITE, 20).apply {
                background = ui.rounded(Ui.CARD, 12)
                setPadding(ui.dp(8), ui.dp(8), ui.dp(8), ui.dp(8))
                contentDescription = "Settings of this page"
                visibility = View.GONE
                setOnClickListener { toggleConfig() }
            }
            addView(gearBtn, LinearLayout.LayoutParams(ui.dp(38), ui.dp(38)).apply { rightMargin = ui.dp(8) })
            addView(searchBtn, LinearLayout.LayoutParams(ui.dp(38), ui.dp(38)).apply { rightMargin = ui.dp(8) })
            addView(stBox)
        }
        root.addView(header)
        content = FrameLayout(this)
        root.addView(content, LinearLayout.LayoutParams(Ui.MATCH, 0, 1f))
        navRow = LinearLayout(this)
        navInd = View(this).apply { background = ui.rounded(Color.parseColor("#2A3340"), 28) }
        nav = FrameLayout(this).apply {
            background = android.graphics.drawable.GradientDrawable().apply {
                cornerRadius = ui.dp(34).toFloat(); setColor(Color.parseColor("#F0161C24")); setStroke(ui.dp(1), Color.parseColor("#3A4452"))
            }
            elevation = ui.dp(10).toFloat()
            setPadding(ui.dp(6), ui.dp(6), ui.dp(6), ui.dp(6))
            addView(navInd, FrameLayout.LayoutParams(0, 0))
            addView(navRow, FrameLayout.LayoutParams(Ui.MATCH, Ui.WRAP))
        }
        navWrap = FrameLayout(this).apply {
            setPadding(ui.dp(16), ui.dp(4), ui.dp(16), ui.dp(14))
            addView(nav, FrameLayout.LayoutParams(Ui.MATCH, Ui.WRAP))
        }
        val tabIcons = mapOf("Home" to Ic.HOME, "Trips" to Ic.ROUTE, "Fuel" to Ic.FUEL, "More" to Ic.GRID)
        val tabNames = mapOf("Home" to "Home", "Trips" to "Drives", "Fuel" to "Fuel", "More" to "More")
        for (name in tabs) {
            val dr = IconDrawable(tabIcons[name] ?: Ic.GRID, Ui.DIM, ui.dp(24))
            val lbl = ui.tv(tabNames[name] ?: name, 11f, Ui.DIM).apply { gravity = Gravity.CENTER }
            val item = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER_HORIZONTAL
                setPadding(0, ui.dp(7), 0, ui.dp(6))
                addView(android.widget.ImageView(this@MainActivity).apply { setImageDrawable(dr) },
                    LinearLayout.LayoutParams(ui.dp(24), ui.dp(24)))
                addView(lbl, LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { topMargin = ui.dp(2) })
                setOnClickListener { show(name) }
            }
            navRow.addView(item, LinearLayout.LayoutParams(0, Ui.WRAP, 1f).apply { leftMargin = ui.dp(2); rightMargin = ui.dp(2) })
            navButtons[name] = item; navIcons[name] = dr; navLabels[name] = lbl
        }
        root.addView(navWrap)
        val frame = FrameLayout(this)
        frame.addView(root, FrameLayout.LayoutParams(Ui.MATCH, Ui.MATCH))
        val showWelcome = !Prefs.welcomed
        val splash = buildSplash()
        if (showWelcome) frame.addView(splash, FrameLayout.LayoutParams(Ui.MATCH, Ui.MATCH))
        setContentView(frame)
        // Android 15/16 draw apps edge-to-edge: keep the content clear of the status bar, navigation bar and camera cut-out
        root.setOnApplyWindowInsetsListener { v, ins ->
            val full = current == "Car" || current == "HUD" || current == "Vision"
            var l = 0; var t = 0; var r = 0; var b = 0
            if (!full) {
                if (Build.VERSION.SDK_INT >= 30) {
                    val i = ins.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout()); l = i.left; t = i.top; r = i.right; b = i.bottom
                } else {
                    @Suppress("DEPRECATION") run { l = ins.systemWindowInsetLeft; t = ins.systemWindowInsetTop; r = ins.systemWindowInsetRight; b = ins.systemWindowInsetBottom }
                }
            }
            v.setPadding(l, t, r, b)
            ins
        }
        Theme.applyRoot(this, root)
        rootRef = root
        if (showWelcome) {
            Prefs.welcomed = true
            handler.postDelayed({
                splash.animate().alpha(0f).setDuration(450).withEndAction { splash.visibility = View.GONE }.start()
            }, if (savedInstanceState == null) 2200L else 0L)
        }

        pages["Connect"] = ConnectPage(this)
        pages["Home"] = HomePage(this)
        pages["Road"] = RoadPage(this)
        pages["Signs"] = SignPage(this)
        pages["Vision"] = VisionPage(this)
        pages["Backup"] = BackupPage(this)
        pages["ExportData"] = ExportPage(this)
        pages["AutoExport"] = AutoExportPage(this)
        pages["TripReplay"] = TripReplayPage(this)
        pages["Violations"] = ViolationsPage(this)
        pages["Dash"] = DashPage(this)
        pages["Live"] = LivePage(this)
        pages["Trips"] = TripsPage(this)
        pages["Diag"] = DiagPage(this)
        pages["More"] = MorePage(this)
        pages["HUD"] = HudPage(this)
        pages["TripDetail"] = TripDetailPage(this)
        pages["HeartDetail"] = HeartDetailPage(this)
        pages["Garage"] = GaragePage(this)
        pages["Fuel"] = FuelPage(this)
        pages["Maint"] = MaintPage(this)
        pages["Analysis"] = AnalysisPage(this)
        pages["Settings"] = SettingsPage(this)
        pages["Alerts"] = AlertsPage(this)
        pages["Review"] = ReviewPage(this)
        pages["ObdData"] = ObdDataPage(this)
        pages["Cloud"] = CloudPage(this)
        pages["Perf"] = PerformancePage(this)
        pages["Battery"] = BatteryPage(this)
        pages["About"] = AboutPage(this)
        pages["Perms"] = PermissionsPage(this)
        pages["Welcome"] = WelcomePage(this)
        pages["Docs"] = DocsPage(this)
        pages["Health"] = HealthPage(this)
        pages["Car"] = CarDashPage(this)
        pages["FuelAdd"] = FuelAddPage(this)
        pages["Faq"] = FaqPage(this)
        pages["Reports"] = ReportsPage(this)
        pages["Calc"] = CalcPage(this)
        pages["Stats"] = StatsPage(this)
        pages["StatsDetail"] = StatsDetailPage(this)
        pages["Pro"] = ProPage(this)
        for (p in pages.values) {
            p.view = p.build()
            content.addView(p.view, FrameLayout.LayoutParams(Ui.MATCH, Ui.MATCH))
        }
        val firstRun = Prefs.lastAddr.isEmpty() && Prefs.lastType != 2
        Prefs.initSetup()
        // after a restore from the setup screen, only the permissions step is left (skipped when everything is already allowed)
        if (Prefs.setupDone && Prefs.setupAfterRestore && (pages["Welcome"] as WelcomePage).let { w -> w.permList().all { it.optional || w.granted(it) } }) Prefs.setupAfterRestore = false
        val inSetup = (!Prefs.setupDone || Prefs.setupAfterRestore) && ObdManager.state != ObdManager.State.CONNECTED
        show(if (inSetup) "Welcome" else if (firstRun && ObdManager.state != ObdManager.State.CONNECTED) "Connect" else "Home")
        intent?.getStringExtra("open")?.let { openExtra(it, 400) }
        // no pop-ups during setup: privacy is agreed and permissions are given on the Welcome steps
        if (!inSetup) { if (Legal.needsConsent(this)) Legal.consent(this) { requestPermsOnce() } else requestPermsOnce() }
        Maint.schedule(this)
        Mqtt.ensureStarted(applicationContext)
        Sync.ensureStarted()
        if (Prefs.backgroundWatch || Prefs.gpsKeep || Prefs.wakeWord) ObdService.start(this)
        if (Prefs.gpsKeep) Gps.start(this)
        Thread { try { Backup.auto(applicationContext) } catch (_: Exception) {} }.start()
        if (Prefs.autoConnect && ObdManager.state == ObdManager.State.DISCONNECTED) {
            handler.postDelayed({ (pages["Connect"] as ConnectPage).autoConnect() }, 1500)
        }
    }

    /** Opens a page or starts a quick action from a notification button or an app-icon shortcut. */
    private fun openExtra(what: String, delay: Long) {
        when (what) {
            "HazardQuick" -> handler.postDelayed({ HazardQuick.show(this) }, delay)
            "VoiceCmd" -> handler.postDelayed({ VoiceCmd.listen(this) }, delay + 300)
            else -> show(what)
        }
    }

    override fun onKeyDown(keyCode: Int, event: android.view.KeyEvent): Boolean {
        if (keyCode == android.view.KeyEvent.KEYCODE_VOLUME_UP && Prefs.voiceVolKey) { event.startTracking(); return true }
        return super.onKeyDown(keyCode, event)
    }

    override fun onKeyLongPress(keyCode: Int, event: android.view.KeyEvent): Boolean {
        if (keyCode == android.view.KeyEvent.KEYCODE_VOLUME_UP && Prefs.voiceVolKey) { VoiceCmd.listen(this); return true }
        return super.onKeyLongPress(keyCode, event)
    }

    override fun onKeyUp(keyCode: Int, event: android.view.KeyEvent): Boolean {
        if (keyCode == android.view.KeyEvent.KEYCODE_VOLUME_UP && Prefs.voiceVolKey) {
            // a short press still raises the volume; a long press was the voice command
            if (event.flags and android.view.KeyEvent.FLAG_CANCELED_LONG_PRESS == 0)
                try { (getSystemService(AUDIO_SERVICE) as android.media.AudioManager).adjustStreamVolume(android.media.AudioManager.STREAM_MUSIC, android.media.AudioManager.ADJUST_RAISE, android.media.AudioManager.FLAG_SHOW_UI) } catch (_: Exception) {}
            return true
        }
        return super.onKeyUp(keyCode, event)
    }

    override fun onNewIntent(intent: Intent?) {
        super.onNewIntent(intent)
        intent?.getStringExtra("open")?.let { openExtra(it, 150) }
    }

    private fun buildSplash(): View {
        val box = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            background = android.graphics.drawable.GradientDrawable(
                android.graphics.drawable.GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(Color.parseColor("#13263A"), Color.parseColor("#0A0D10"))
            )
            isClickable = true
        }
        box.addView(LogoView(this), LinearLayout.LayoutParams(ui.dp(150), ui.dp(150)))
        box.addView(ui.tv(AppInfo.NAME, 30f, Ui.WHITE, true).apply { gravity = Gravity.CENTER },
            LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { topMargin = ui.dp(18) })
        box.addView(ui.tv("Universal OBD-II diagnostics & trip logger", 14f, Ui.DIM).apply { gravity = Gravity.CENTER })
        box.addView(ui.tv("Version ${AppInfo.VERSION}", 13f, Color.parseColor("#00E5FF")).apply { gravity = Gravity.CENTER },
            LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { topMargin = ui.dp(10) })
        box.addView(ui.tv("Developed by ${AppInfo.DEVELOPER}", 15f, Ui.WHITE, true).apply { gravity = Gravity.CENTER },
            LinearLayout.LayoutParams(Ui.WRAP, Ui.WRAP).apply { topMargin = ui.dp(40) })
        return box
    }

    override fun onResume() {
        super.onResume()
        if (Prefs.gpsKeep) try { Gps.start(this) } catch (_: Exception) {}
        if (Prefs.wakeWord) { try { ObdService.start(this) } catch (_: Exception) {}; try { WakeWord.start(this) } catch (_: Throwable) {} }
        ObdManager.appVisible = true
        ObdManager.livePage = current in LIVE_PAGES
        handler.post(tick)
    }

    override fun onDestroy() {
        super.onDestroy()
        ObdManager.vinListener = null   // the dialog belongs to this activity
        Pro.end()
    }

    override fun onPause() {
        VoiceCmd.stop()
        super.onPause()
        ObdManager.appVisible = false
        try { pages[current]?.onHide() } catch (_: Throwable) {}
        handler.removeCallbacks(tick)
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        val p = pages[current]?.parent
        if (p != null) show(p)
        else {
            @Suppress("DEPRECATION")
            super.onBackPressed()
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == FuelAddPage.REQ_CAM || requestCode == FuelAddPage.REQ_PICK) {
            (pages["FuelAdd"] as FuelAddPage).photoResult(requestCode, resultCode == RESULT_OK, data?.data); return
        }
        if (requestCode == VehiclePhoto.REQ_CAM || requestCode == VehiclePhoto.REQ_PICK) {
            VehiclePhoto.result(this, requestCode, resultCode == RESULT_OK, data?.data); return
        }
        if (requestCode == TripTools.REQ_PHOTO) { if (resultCode == RESULT_OK) TripTools(this, ui).photoResult(data?.data); (pages["TripDetail"] as? TripDetailPage)?.onShow(); return }
        if (requestCode == 95) { (pages["TripDetail"] as? TripDetailPage)?.onShow(); return }
        if (requestCode == TripListTools.REQ_GPX) { if (resultCode == RESULT_OK) (pages["Trips"] as? TripsPage)?.gpxPicked(data?.data); return }
        if (requestCode == FuelPage.REQ_EXPORT) { if (resultCode == RESULT_OK) (pages["Fuel"] as FuelPage).exportPicked(data?.data); return }
        if (requestCode == FuelPage.REQ_IMPORT) { if (resultCode == RESULT_OK) (pages["Fuel"] as FuelPage).importPicked(data?.data); return }
        if (requestCode == DocsPage.REQ_CAM || requestCode == DocsPage.REQ_PICK) {
            (pages["Docs"] as DocsPage).fileResult(requestCode, resultCode == RESULT_OK, data?.data); return
        }
        if (resultCode != RESULT_OK) return
        val uri = data?.data ?: return
        val bp = pages["Backup"] as BackupPage
        when (requestCode) {
            SettingsPage.REQ_RESTORE, BackupPage.REQ_CLOUD_OPEN -> bp.restoreFrom(uri)
            BackupPage.REQ_CLOUD_CREATE -> bp.cloudCreated(uri)
            BackupPage.REQ_LOCAL_SAVE -> bp.localSaved(uri)
        }
    }

    /* ---------------- permissions ---------------- */

    private fun neededPerms(): Array<String> {
        val l = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= 31) {
            l += Manifest.permission.BLUETOOTH_SCAN
            l += Manifest.permission.BLUETOOTH_CONNECT
        }
        l += Manifest.permission.ACCESS_FINE_LOCATION
        l += Manifest.permission.ACCESS_COARSE_LOCATION
        if (Build.VERSION.SDK_INT >= 33) l += Manifest.permission.POST_NOTIFICATIONS
        if (Build.VERSION.SDK_INT <= 28) l += Manifest.permission.WRITE_EXTERNAL_STORAGE
        return l.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }.toTypedArray()
    }

    /** Asks for the permissions only the first time after installation; later the Permissions page or a feature asks if needed. */
    private fun requestPermsOnce() {
        if (Prefs.permsPrompted) return
        Prefs.permsPrompted = true
        requestPerms()
    }

    fun requestPerms() {
        val p = neededPerms()
        if (p.isNotEmpty()) requestPermissions(p, 1)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == VoiceCmd.REQ) { if (Prefs.wakeWord) ObdService.start(this); return }
        (pages["Connect"] as? ConnectPage)?.refreshDevices()
        (pages["Perms"] as? PermissionsPage)?.onShow()
        (pages["Welcome"] as? WelcomePage)?.onPermsResult()
        if (Prefs.backgroundWatch || Prefs.gpsKeep || Prefs.wakeWord) ObdService.start(this)
        if (Prefs.gpsKeep) try { Gps.start(this) } catch (_: Exception) {}
        try { WakeWord.start(this) } catch (_: Throwable) {}
    }

    fun hasBtPerms(): Boolean =
        if (Build.VERSION.SDK_INT >= 31)
            checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED &&
                    checkSelfPermission(Manifest.permission.BLUETOOTH_SCAN) == PackageManager.PERMISSION_GRANTED
        else true

    /* ---------------- navigation ---------------- */

    private fun moveIndicator(item: View) {
        item.post {
            if (item.width == 0) return@post
            val lp = navInd.layoutParams as FrameLayout.LayoutParams
            val first = navInd.width == 0
            lp.width = item.width; lp.height = item.height; navInd.layoutParams = lp
            val tx = (item.left + nav.paddingLeft).toFloat()
            if (first) { navInd.x = tx; navInd.y = nav.paddingTop.toFloat() }
            else navInd.animate().x(tx).setDuration(320).setInterpolator(android.view.animation.OvershootInterpolator(1.2f)).start()
        }
    }

    /** Extra words that lead to a page. */
    private val searchWords = mapOf(
        "Maint" to "service oil reminder", "Diag" to "dtc fault code scan error clear", "Live" to "pid sensor data", "Dash" to "gauge dial",
        "Fuel" to "fill refuel mileage economy", "Trips" to "journey drive history", "Battery" to "voltage charging alternator charging circuit", "ObdData" to "pid table address value unit parameters", "Cloud" to "web dashboard cloud mqtt remote online browser",
        "Review" to "map speed limit hazard sign correct", "Road" to "speed limit hazard ai assistant gps", "Settings" to "preferences options units language gps",
        "Backup" to "cloud export restore", "Reports" to "pdf export", "Health" to "score condition", "Perf" to "0-100 acceleration test",
        "Alerts" to "warning notification", "Garage" to "vehicle tools", "Connect" to "adapter bluetooth wifi elm327", "Perms" to "permission location", "Faq" to "help support"
    )
    private val searchHide = setOf("Welcome", "TripDetail", "HeartDetail", "FuelAdd", "HUD", "Car", "Vision")

    /** Top-right search: type to jump straight to any page. */
    fun searchDialog() {
        val box = EditText(this).apply {
            hint = Lang.t("Search pages and tools"); setSingleLine(true)
            setTextColor(Ui.WHITE); setHintTextColor(Ui.DIM); setPadding(ui.dp(14), ui.dp(10), ui.dp(14), ui.dp(10))
            background = ui.rounded(Ui.CARD, 12)
        }
        val list = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val sv = android.widget.ScrollView(this).apply { addView(list) }
        val col = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL; setPadding(ui.dp(16), ui.dp(10), ui.dp(16), ui.dp(6))
            addView(box); addView(sv, LinearLayout.LayoutParams(Ui.MATCH, ui.dp(320)).apply { topMargin = ui.dp(8) })
        }
        val dlg = android.app.AlertDialog.Builder(this).setView(col).create()
        fun fill(q: String) {
            list.removeAllViews()
            val t = q.trim().lowercase()
            val hits = pages.keys.filter { it !in searchHide && titles.containsKey(it) }.filter { k ->
                t.isEmpty() || Lang.t(titles[k]!!).lowercase().contains(t) || titles[k]!!.lowercase().contains(t) || (searchWords[k] ?: "").contains(t)
            }.sortedBy { k -> if (t.isNotEmpty() && Lang.t(titles[k]!!).lowercase().startsWith(t)) 0 else 1 }
            if (hits.isEmpty()) list.addView(ui.tv(Lang.t("Nothing found"), 14f, Ui.DIM).apply { setPadding(ui.dp(6), ui.dp(14), ui.dp(6), ui.dp(14)) })
            hits.forEach { k ->
                val (ic, c) = titleStyle(k)
                list.addView(LinearLayout(this).apply {
                    gravity = Gravity.CENTER_VERTICAL; setPadding(ui.dp(8), ui.dp(11), ui.dp(8), ui.dp(11))
                    addView(ui.iconView(ic, c, 20), LinearLayout.LayoutParams(ui.dp(26), ui.dp(26)).apply { rightMargin = ui.dp(12) })
                    addView(ui.tv(Lang.t(titles[k]!!), 15f, Ui.WHITE))
                    setOnClickListener { dlg.dismiss(); show(k) }
                })
            }
        }
        box.addTextChangedListener(object : android.text.TextWatcher {
            override fun afterTextChanged(e: android.text.Editable?) { fill(e?.toString() ?: "") }
            override fun beforeTextChanged(a: CharSequence?, b: Int, c: Int, d: Int) {}
            override fun onTextChanged(a: CharSequence?, b: Int, c: Int, d: Int) {}
        })
        fill("")
        dlg.window?.setBackgroundDrawable(ui.rounded(Ui.BG, 18))
        dlg.show()
        box.requestFocus()
    }

    /** The gear at the top right opens this page's settings (they are hidden until then). */
    fun toggleConfig() {
        val vs = pages[current]?.configViews() ?: return
        if (vs.isEmpty()) return
        configShown = !configShown
        vs.forEach { it.visibility = if (configShown) View.VISIBLE else View.GONE }
        gearBtn.background = ui.rounded(if (configShown) Ui.CYAN else Ui.CARD, 12)
        gearBtn.setImageDrawable(IconDrawable(Ic.GEAR, if (configShown) Ui.BG else Ui.WHITE, ui.dp(20)))
        if (configShown) vs.first().post { try { (pages[current]?.view as? android.widget.ScrollView)?.smoothScrollTo(0, vs.first().top) } catch (_: Throwable) {} }
    }

    private fun resetConfig(name: String) {
        configShown = false
        val vs = pages[name]?.configViews() ?: emptyList()
        vs.forEach { it.visibility = View.GONE }
        gearBtn.visibility = if (vs.isEmpty()) View.GONE else View.VISIBLE
        gearBtn.background = ui.rounded(Ui.CARD, 12)
        gearBtn.setImageDrawable(IconDrawable(Ic.GEAR, Ui.WHITE, ui.dp(20)))
    }

    /** Lets a page with sub-sections (Settings) show the section name in the header. */
    fun setPageTitle(t: String) { titleTv.text = Lang.t(t) }

    fun show(name: String) {
        if (!pages.containsKey(name)) return
        Pro.pages[name]?.let { if (!Pro.allow(this, it)) return }
        val prev = current
        if (prev != name) try { pages[prev]?.onHide() } catch (_: Throwable) {}
        current = name
        ObdManager.livePage = name in LIVE_PAGES
        pages.forEach { (k, p) -> p.view.visibility = if (k == name) View.VISIBLE else View.GONE }
        var tab = name
        var guard = 0
        while (tab !in tabs && guard++ < 4) tab = pages[tab]?.parent ?: "More"
        navButtons.forEach { (k, v) ->
            val on = k == tab
            navIcons[k]?.color = if (on) Ui.ACC else Ui.DIM
            navLabels[k]?.setTextColor(if (on) Ui.ACC else Ui.DIM)
            if (on) moveIndicator(v)
            if (on && prev != name) {
                v.scaleX = 0.8f; v.scaleY = 0.8f
                v.animate().scaleX(1f).scaleY(1f).setDuration(380).setInterpolator(android.view.animation.OvershootInterpolator(3.5f)).start()
            }
        }
        titleTv.text = Lang.t(titles[name] ?: name)
        run {
            val (ic, col) = titleStyle(name)
            titleIc.setImageDrawable(IconDrawable(ic, col, ui.dp(17)))
            titleChip.background = ui.rounded(Color.argb(46, Color.red(col), Color.green(col), Color.blue(col)), 9)
            titleBar.background = android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.LEFT_RIGHT, intArrayOf(col, Color.argb(0, Color.red(col), Color.green(col), Color.blue(col)))).apply { cornerRadius = ui.dp(2).toFloat() }
        }
        Theme.counter(this, rootRef)
        val hasBack = pages[name]?.parent != null
        backBtn.visibility = if (hasBack) View.VISIBLE else View.GONE
        logo.visibility = View.GONE   // simple page-name header, no app logo
        val full = name == "HUD" || name == "Car" || name == "Vision"
        requestedOrientation = if (name == "Car" || name == "Vision") android.content.pm.ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            else android.content.pm.ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        if (name != "Perf" && PerfMeter.mode != PerfMeter.Mode.IDLE) PerfMeter.cancel()
        if (full != inFull) { inFull = full; goFullScreen(full) }
        navWrap.visibility = if (full) View.GONE else View.VISIBLE
        header.visibility = if (full) View.GONE else View.VISIBLE
        pages[name]?.onShow()
        resetConfig(name)
        if (prev != name && name != "Car" && name != "HUD" && name != "Vision") pages[name]?.view?.let { pv ->
            pv.alpha = 0f; pv.translationX = ui.dp(28).toFloat()
            pv.animate().alpha(1f).translationX(0f).setDuration(260).setInterpolator(android.view.animation.DecelerateInterpolator(1.6f)).start()
            ui.staggerIn(pv)
        }
        refresh()
    }

    /** Real full-screen for Drive mode / HUD: hides status and navigation bars and draws under the display cut-out. */
    @Suppress("DEPRECATION")
    private fun goFullScreen(on: Boolean) {
        val d = window.decorView
        try { rootRef.requestApplyInsets() } catch (_: Throwable) {}
        if (on) {
            d.systemUiVisibility = View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_FULLSCREEN or
                View.SYSTEM_UI_FLAG_LAYOUT_STABLE or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
            if (Build.VERSION.SDK_INT >= 28) window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            d.systemUiVisibility = View.SYSTEM_UI_FLAG_VISIBLE
            if (Build.VERSION.SDK_INT >= 28) window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_DEFAULT
            }
            if (!(ObdManager.state == ObdManager.State.CONNECTED && Prefs.keepScreenOn)) window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            Theme.applyRoot(this, rootRef)
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && (current == "Car" || current == "HUD" || current == "Vision")) goFullScreen(true)
    }

    private fun refresh() {
        val m = ObdManager
        val st = m.state
        subTv.text = when (st) {
            ObdManager.State.CONNECTED -> "${m.vehicle.name} · ${m.deviceName}" + if (m.engineOn) " · ${m.cycleMs} ms" else ""
            ObdManager.State.CONNECTING -> m.status
            ObdManager.State.DISCONNECTED -> "${m.vehicle.name} · v${AppInfo.VERSION} · by ${AppInfo.DEVELOPER}"
        }
        val (stText, stCol) = when (st) {
            ObdManager.State.CONNECTED -> if (m.engineOn) (ui.f(m.batteryV, 1, " V")) to Color.parseColor("#2EE59D") else "Ign. off" to Ui.WARN
            ObdManager.State.CONNECTING -> "Linking" to Ui.WARN
            else -> "Offline" to Ui.DIM
        }
        stTv.text = stText
        if (st == ObdManager.State.CONNECTING) {
            if (dotAnim == null) dotAnim = android.animation.ObjectAnimator.ofFloat(stDot, "alpha", 1f, 0.2f).apply {
                duration = 600; repeatCount = android.animation.ValueAnimator.INFINITE; repeatMode = android.animation.ValueAnimator.REVERSE; start()
            }
        } else { dotAnim?.cancel(); dotAnim = null; stDot.alpha = 1f }
        stDot.background = android.graphics.drawable.GradientDrawable().apply { shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(stCol) }
        stBox.background = ui.rounded(Ui.alpha(stCol, 40), 16)
        stTv.setTextColor(Ui.lighten(stCol, 1.2f))
        if (st != lastState) {
            lastState = st
            if (st == ObdManager.State.CONNECTED && Prefs.keepScreenOn)
                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            if (st == ObdManager.State.CONNECTED && current == "Connect") {
                show("Home"); return
            }
        }
        try {
            pages[current]?.refresh()
        } catch (e: Exception) {
            ObdManager.log("UI: ${e.message}")
        }
    }
}
