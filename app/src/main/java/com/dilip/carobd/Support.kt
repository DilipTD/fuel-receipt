package com.dilip.carobd

import android.content.ContentValues
import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.OutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/* ---------------- Global settings ---------------- */

object Prefs {
    private lateinit var sp: SharedPreferences
    private var spApp: Context? = null
    val appContext: Context? get() = spApp
    fun init(ctx: Context) {
        val app = ctx.applicationContext
        if (!::sp.isInitialized || spApp !== app) { sp = app.getSharedPreferences("car_obd", Context.MODE_PRIVATE); spApp = app }
        // one time: the road assistant now runs only while the ELM327 adapter is connected
        if (!sp.getBoolean("roadModeElmV1", false)) sp.edit().putString("roadMode", "elm").putBoolean("roadModeElmV1", true).apply()
    }

    private fun dbl(k: String, def: Double) = sp.getString(k, null)?.toDoubleOrNull() ?: def
    private fun putD(k: String, v: Double) = sp.edit().putString(k, v.toString()).apply()
    private fun b(k: String, def: Boolean) = sp.getBoolean(k, def)
    private fun putB(k: String, v: Boolean) = sp.edit().putBoolean(k, v).apply()

    var consentVersion: Int get() = sp.getInt("consentV", 0)
        set(v) = sp.edit().putInt("consentV", v).apply()

    // v3.9 – road assistant & backup
    /** Optional: keep the GPS (and the background service) running even when the adapter is disconnected or out of reach. Off by default. */
    var gpsAlways: Boolean get() = b("gpsAlways", false)
        set(v) = sp.edit().putBoolean("gpsAlways", v).apply()
    /** Record a trip from GPS alone (moving 8 km/h or more) when the adapter is not connected. */
    var gpsTrips: Boolean get() = b("gpsTrips", false)
        set(v) = sp.edit().putBoolean("gpsTrips", v).apply()
    /** GPS stays on without the adapter only when you chose that (Settings) or the road assistant is set to always. By default GPS is used only while the adapter is connected. */
    val gpsKeep: Boolean get() = gpsAlways || (roadAssist && roadMode == "always")
    var roadAssist: Boolean get() = b("roadAssist", true)
        set(v) = putB("roadAssist", v)
    var roadAnnounce: Boolean get() = b("roadAnnounce", true)
        set(v) = putB("roadAnnounce", v)
    var alertMap: Boolean get() = b("alertMap", true)
        set(v) = putB("alertMap", v)
    var alertTrip: Boolean get() = b("alertTrip", true)
        set(v) = putB("alertTrip", v)
    var autoLearn: Boolean get() = b("autoLearn", true)
        set(v) = putB("autoLearn", v)
    var autoLearnT: Long get() = sp.getLong("autoLearnT", 0L)
        set(v) = sp.edit().putLong("autoLearnT", v).apply()
    /** Last known readings kept after the car is off ("pid=value;pid=value"), so dashboards show them instead of "--". */
    var lastValues: String get() = sp.getString("lastValues", "") ?: ""
        set(v) = sp.edit().putString("lastValues", v).apply()
    /** Learned phone mounting for the G-meter ("fx,fy,fz,count,ux,uy,uz"), see PhoneG. */
    var gMount: String get() = sp.getString("gMount", "") ?: ""
        set(v) = sp.edit().putString("gMount", v).apply()
    var autoLearnLog: String get() = sp.getString("autoLearnLog", "") ?: ""
        set(v) = sp.edit().putString("autoLearnLog", v).apply()
    var cityMax: Int get() = sp.getInt("spCityMax", 50); set(v) = sp.edit().putInt("spCityMax", v).apply()
    var roadMax: Int get() = sp.getInt("spRoadMax", 80); set(v) = sp.edit().putInt("spRoadMax", v).apply()
    fun odoSource(vid: Long): String = sp.getString("odoSrc$vid", "") ?: ""
    fun setOdoSource(vid: Long, v: String) = sp.edit().putString("odoSrc$vid", v).apply()
    var replaySel: String get() = sp.getString("replaySel", "spd,rpm") ?: "spd,rpm"; set(v) = sp.edit().putString("replaySel", v).apply()
    var replayImperial: Boolean get() = sp.getBoolean("replayImperial", false); set(v) = sp.edit().putBoolean("replayImperial", v).apply()
    var replaySpeed: Int get() = sp.getInt("replaySpeed", 11); set(v) = sp.edit().putInt("replaySpeed", v).apply()
    var trafficKey: String get() = sp.getString("trafficKey", "") ?: ""
        set(v) = sp.edit().putString("trafficKey", v.trim()).apply()
    var tomDay: String get() = sp.getString("tomDay", "") ?: ""; set(v) = sp.edit().putString("tomDay", v).apply()
    var tomCount: Int get() = sp.getInt("tomCount", 0); set(v) = sp.edit().putInt("tomCount", v).apply()
    var alertTraffic: Boolean get() = b("alertTraffic", true)
        set(v) = putB("alertTraffic", v)
    var roadHazards: Boolean get() = b("roadHazards", true)
        set(v) = putB("roadHazards", v)
    var roadEstWarn: Boolean get() = b("roadEstWarn", false)
        set(v) = putB("roadEstWarn", v)
    var tripHidden: String
        get() = sp.getString("tripHidden", "") ?: ""
        set(v) = sp.edit().putString("tripHidden", v).apply()
    var speedMargin: Int
        get() = sp.getInt("speedMargin", 5)
        set(v) = sp.edit().putInt("speedMargin", v).apply()
    var cloudUri: String
        get() = sp.getString("cloudUri", "") ?: ""
        set(v) = sp.edit().putString("cloudUri", v).apply()
    var cloudName: String
        get() = sp.getString("cloudName", "") ?: ""
        set(v) = sp.edit().putString("cloudName", v).apply()
    var autoBackup: Boolean get() = b("autoBackup", true)
        set(v) = putB("autoBackup", v)
    var lastBackupT: Long
        get() = sp.getLong("lastBackupT", 0L)
        set(v) = sp.edit().putLong("lastBackupT", v).apply()
    var lastBackupWhere: String
        get() = sp.getString("lastBackupWhere", "") ?: ""
        set(v) = sp.edit().putString("lastBackupWhere", v).apply()

    var activeVehicle: Long
        get() = sp.getLong("activeVehicle", 0L)
        set(v) = sp.edit().putLong("activeVehicle", v).apply()
    /** 0 = Performance, 1 = Balanced (default), 2 = Eco */
    var powerMode: Int
        get() = sp.getInt("powerMode", 1)
        set(v) = sp.edit().putInt("powerMode", v).apply()
    var pollDelayMs: Int
        get() = sp.getInt("pollDelay", 0)
        set(v) = sp.edit().putInt("pollDelay", v).apply()
    var protocol: String
        get() = sp.getString("protocol", "0") ?: "0"
        set(v) = sp.edit().putString("protocol", v).apply()
    var economyUnit: String   // "km/L" or "L/100km"
        get() = sp.getString("econ", "km/L") ?: "km/L"
        set(v) = sp.edit().putString("econ", v).apply()

    var csvLogging: Boolean get() = b("csv", false)
        set(v) = putB("csv", v)
    var autoTrip: Boolean get() = b("autoTrip", true)
        set(v) = putB("autoTrip", v)
    var keepScreenOn: Boolean get() = b("screenOn", true)
        set(v) = putB("screenOn", v)
    var gpsEnabled: Boolean get() = b("gps", true)
        set(v) = putB("gps", v)
    var wakeWord: Boolean get() = b("wakeWord", false)
        set(v) = putB("wakeWord", v)
    var voiceNotifBtn: Boolean get() = b("voiceNotifBtn", true)
        set(v) = putB("voiceNotifBtn", v)
    var voiceVolKey: Boolean get() = b("voiceVolKey", false)
        set(v) = putB("voiceVolKey", v)
    var voiceAlerts: Boolean get() = b("voice", true)
        set(v) = putB("voice", v)
    /** Spoken voice: "any", "female" or "male". */
    var voiceGender: String get() = sp.getString("voiceGender", "any") ?: "any"
        set(v) { sp.edit().putString("voiceGender", v).apply() }
    /** English accent for spoken alerts: "auto", "en-GB", "en-US" or "en-IN". */
    var voiceAccent: String get() = sp.getString("voiceAccent", "auto") ?: "auto"
        set(v) { sp.edit().putString("voiceAccent", v).apply() }
    var beepAlerts: Boolean get() = b("beep", true)
        set(v) = putB("beep", v)
    var eventAlerts: Boolean get() = b("eventAlerts", true)
        set(v) = putB("eventAlerts", v)
    var autoConnect: Boolean get() = b("autoConnect", true)
        set(v) = putB("autoConnect", v)
    var backgroundWatch: Boolean get() = b("bgWatch", true)
        set(v) = putB("bgWatch", v)
    var autoReconnect: Boolean get() = b("autoReconnect", true)
        set(v) = putB("autoReconnect", v)
    var autoDtc: Boolean get() = b("autoDtc", true)
        set(v) = putB("autoDtc", v)
    var tripNotify: Boolean get() = b("tripNotify", true)
        set(v) = putB("tripNotify", v)
    var autoExport: Boolean get() = b("autoExport", false)
        set(v) = putB("autoExport", v)
    var autoExportFmt: String get() = sp.getString("autoExportFmt", "csv,gpx") ?: "csv,gpx"
        set(v) { sp.edit().putString("autoExportFmt", v).apply() }

    // v3 – alerts
    var alertNotify: Boolean get() = b("alertNotify", true)
        set(v) = putB("alertNotify", v)
    var notifyDrivingEvents: Boolean get() = b("notifyDrive", false)
        set(v) = putB("notifyDrive", v)
    var coolantMax: Double get() = dbl("coolMax", 105.0)
        set(v) = putD("coolMax", v)
    /** Vehicle class used to pick the right road speed limit: Car, Truck or Bus. Stored per vehicle. */
    fun vehicleClass(id: Long): String = sp.getString("vclass_$id", "Car") ?: "Car"
    fun setVehicleClass(id: Long, c: String) = sp.edit().putString("vclass_$id", c).apply()
    /** Setup guide shown once. Existing users (who already accepted the privacy text or connected) do not see it. */
    var setupStep: Int
        get() = sp.getInt("setupStep", 0)
        set(v) = sp.edit().putInt("setupStep", v).apply()
    var setupAfterRestore: Boolean
        get() = sp.getBoolean("setupAfterRestore", false)
        set(v) = sp.edit().putBoolean("setupAfterRestore", v).apply()
    var restoreFromSetup: Boolean
        get() = sp.getBoolean("restoreFromSetup", false)
        set(v) = sp.edit().putBoolean("restoreFromSetup", v).apply()
    var roadAssistChosen: Boolean
        get() = sp.getBoolean("roadAssistChosen", false)
        set(v) = sp.edit().putBoolean("roadAssistChosen", v).apply()
    fun permAsked(k: String) = sp.getBoolean("permAsked_$k", false)
    fun setPermAsked(k: String) = sp.edit().putBoolean("permAsked_$k", true).apply()
    var setupDone: Boolean
        get() = sp.getBoolean("setupDone", true)
        set(v) = sp.edit().putBoolean("setupDone", v).apply()
    fun initSetup() {
        if (!sp.contains("setupDone")) sp.edit().putBoolean("setupDone", consentVersion > 0 || lastAddr.isNotEmpty()).apply()
    }
    var signMap: String
        get() = sp.getString("signMap", "[]") ?: "[]"
        set(v) = sp.edit().putString("signMap", v).apply()
    var signBuiltin: Boolean
        get() = sp.getBoolean("signBuiltin", true)
        set(v) = sp.edit().putBoolean("signBuiltin", v).apply()
    var adasLane: Boolean
        get() = sp.getBoolean("adasLane", true)
        set(v) = sp.edit().putBoolean("adasLane", v).apply()
    var adasLight: Boolean
        get() = sp.getBoolean("adasLight", true)
        set(v) = sp.edit().putBoolean("adasLight", v).apply()
    var adasPlus: Boolean
        get() = sp.getBoolean("adasPlus", true)
        set(v) = sp.edit().putBoolean("adasPlus", v).apply()
    var adasPed: Boolean
        get() = sp.getBoolean("adasPed", true)
        set(v) = sp.edit().putBoolean("adasPed", v).apply()
    /** "always" = road assistant works on its own; "elm" = only while the ELM327 adapter is connected. */
    var limitSource: String   // where the speed limit comes from: signs (camera only), map (camera signs + the limit marked on the map for your direction; no guesses), est (also estimates)
        get() = sp.getString("limitSource", "map") ?: "map"
        set(v) = sp.edit().putString("limitSource", v).apply()
    var roadRules: String   // estimated-limit rules: auto, IN (India), DE (Germany), XX (general)
        get() = sp.getString("roadRules", "auto") ?: "auto"
        set(v) = sp.edit().putString("roadRules", v).apply()
    var roadMode: String
        get() = sp.getString("roadMode", "elm") ?: "elm"
        set(v) = sp.edit().putString("roadMode", v).putBoolean("roadModeElmV1", true).apply()
    var adasDep: Int      // lane departure sensitivity: offset in % of lane width that triggers the warning (20 = sensitive, 40 = relaxed)
        get() = sp.getInt("adasDep", 22)
        set(v) = sp.edit().putInt("adasDep", v.coerceIn(15, 45)).apply()
    var adasHorizon: Int  // where lane-line search starts, % of picture height (horizon line)
        get() = sp.getInt("adasHorizon", 52)
        set(v) = sp.edit().putInt("adasHorizon", v.coerceIn(35, 70)).apply()
    var adasCarW: Int     // assumed width of the car ahead in cm (distance estimate)
        get() = sp.getInt("adasCarW", 180)
        set(v) = sp.edit().putInt("adasCarW", v.coerceIn(140, 300)).apply()
    var proLifetime: Boolean
        get() = sp.getBoolean("proLifetime", false)
        set(v) = sp.edit().putBoolean("proLifetime", v).apply()
    var proSub: Boolean
        get() = sp.getBoolean("proSub", false)
        set(v) = sp.edit().putBoolean("proSub", v).apply()
    var proChecked: Long
        get() = sp.getLong("proChecked", 0L)
        set(v) = sp.edit().putLong("proChecked", v).apply()
    var adasFcw: Boolean
        get() = sp.getBoolean("adasFcw", true)
        set(v) = sp.edit().putBoolean("adasFcw", v).apply()
    /** Where the car bonnet starts in the picture, in percent of the height (rows below are ignored). */
    var adasHood: Int
        get() = sp.getInt("adasHood", 86).coerceIn(60, 98)
        set(v) = sp.edit().putInt("adasHood", v).apply()
    var welcomed: Boolean
        get() = sp.getBoolean("welcomed", false)
        set(v) = sp.edit().putBoolean("welcomed", v).apply()
    var permsPrompted: Boolean
        get() = sp.getBoolean("permsPrompted", false)
        set(v) = sp.edit().putBoolean("permsPrompted", v).apply()
    fun askedPerm(k: String) = sp.getBoolean("asked_$k", false)
    fun markAskedPerm(k: String) = sp.edit().putBoolean("asked_$k", true).apply()
    /** Phone-to-phone sync (iPhone ⇄ Android) over an MQTT broker, encrypted with a shared sync key. */
    var syncOn: Boolean get() = b("syncOn", false)
        set(v) = putB("syncOn", v)
    var syncKey: String get() = sp.getString("syncKey", "") ?: ""
        set(v) = sp.edit().putString("syncKey", v).apply()
    var syncHost: String get() = sp.getString("syncHost", "broker.emqx.io") ?: "broker.emqx.io"
        set(v) = sp.edit().putString("syncHost", v).apply()
    var syncPort: Int get() = sp.getInt("syncPort", 8883)
        set(v) = sp.edit().putInt("syncPort", v).apply()
    var syncTls: Boolean get() = b("syncTls", true)
        set(v) = putB("syncTls", v)
    var syncUser: String get() = sp.getString("syncUser", "") ?: ""
        set(v) = sp.edit().putString("syncUser", v).apply()
    var syncPass: String get() = sp.getString("syncPass", "") ?: ""
        set(v) = sp.edit().putString("syncPass", v).apply()
    /** Random id of this phone, so it ignores its own messages. */
    val syncDev: String get() {
        var t = sp.getString("syncDev", "") ?: ""
        if (t.length < 8) { t = java.util.UUID.randomUUID().toString().replace("-", "").take(12); sp.edit().putString("syncDev", t).apply() }
        return t
    }
    /** JSON maps kept by Sync: what was already sent/received, and deleted records still to announce. */
    var syncPushed: String get() = sp.getString("syncPushed", "{}") ?: "{}"
        set(v) = sp.edit().putString("syncPushed", v).apply()
    var syncTombs: String get() = sp.getString("syncTombs", "{}") ?: "{}"
        set(v) = sp.edit().putString("syncTombs", v).apply()
    var syncVehU: Long get() = sp.getLong("syncVehU", 0L)
        set(v) = sp.edit().putLong("syncVehU", v).apply()
    var syncLastT: Long get() = sp.getLong("syncLastT", 0L)
        set(v) = sp.edit().putLong("syncLastT", v).apply()
    var mqttOn: Boolean get() = b("mqttOn", false)
        set(v) = putB("mqttOn", v)
    var mqttHost: String get() = sp.getString("mqttHost", "") ?: ""
        set(v) = sp.edit().putString("mqttHost", v).apply()
    var mqttPort: Int get() = sp.getInt("mqttPort", 1883)
        set(v) = sp.edit().putInt("mqttPort", v).apply()
    var mqttUser: String get() = sp.getString("mqttUser", "") ?: ""
        set(v) = sp.edit().putString("mqttUser", v).apply()
    var mqttPass: String get() = sp.getString("mqttPass", "") ?: ""
        set(v) = sp.edit().putString("mqttPass", v).apply()
    var mqttTls: Boolean get() = b("mqttTls", false)
        set(v) = putB("mqttTls", v)
    var mqttBase: String get() = sp.getString("mqttBase", "carobd") ?: "carobd"
        set(v) = sp.edit().putString("mqttBase", v).apply()
    var mqttDisc: String get() = sp.getString("mqttDisc", "homeassistant") ?: "homeassistant"
        set(v) = sp.edit().putString("mqttDisc", v).apply()
    var dashUrl: String get() = sp.getString("dashUrl", "") ?: ""
        set(v) = sp.edit().putString("dashUrl", v).apply()
    /** Random secret that makes this install's topics on a public broker impossible to guess. */
    val dashToken: String get() {
        var t = sp.getString("dashToken", "") ?: ""
        if (t.length < 16) { t = java.util.UUID.randomUUID().toString().replace("-", "").take(20); sp.edit().putString("dashToken", t).apply() }
        return t
    }
    var dashWsPort: Int get() = sp.getInt("dashWsPort", 8884)
        set(v) = sp.edit().putInt("dashWsPort", v).apply()
    var mqttSec: Int get() = sp.getInt("mqttSec", 5)
        set(v) = sp.edit().putInt("mqttSec", v).apply()
    var tripQuery: String get() = sp.getString("tripQuery", "") ?: ""
        set(v) = sp.edit().putString("tripQuery", v).apply()
    var tripFilter: Int get() = sp.getInt("tripFilter", 0)
        set(v) = sp.edit().putInt("tripFilter", v).apply()
    var unitDist: String get() = sp.getString("uDist", "km") ?: "km"
        set(v) = sp.edit().putString("uDist", v).apply()
    var unitFuel: String get() = sp.getString("uFuel", "Litre (L)") ?: "Litre (L)"
        set(v) = sp.edit().putString("uFuel", v).apply()
    var unitTemp: String get() = sp.getString("uTemp", "°C") ?: "°C"
        set(v) = sp.edit().putString("uTemp", v).apply()
    var unitPress: String get() = sp.getString("uPress", "kPa") ?: "kPa"
        set(v) = sp.edit().putString("uPress", v).apply()
    var unitTorque: String get() = sp.getString("uTorque", "Nm") ?: "Nm"
        set(v) = sp.edit().putString("uTorque", v).apply()
    var currency: String get() = sp.getString("currency", "₹") ?: "₹"
        set(v) = sp.edit().putString("currency", v).apply()
    var time24: Boolean get() = b("time24", true)
        set(v) = putB("time24", v)
    var language: String get() = sp.getString("lang", "system") ?: "system"
        set(v) = sp.edit().putString("lang", v).apply()
    var theme: String get() = sp.getString("theme", "dark") ?: "dark"
        set(v) = sp.edit().putString("theme", v).apply()
    var speedCorrPct: Double get() = dbl("spdCorr", 0.0)
        set(v) = putD("spdCorr", v)
    /** Trip distance follows the "Vehicle speed from" setting. */
    val distMethod: String get() = if (speedSource == "gps") "GPS" else "ECU"
    /** Where the vehicle speed comes from: "car" (OBD), "gps" or "auto" (car when it reports speed, else GPS). */
    /** Moving-average window for the vehicle speed, in seconds (0 = off, raw speed). */
    /** Version stamp of the last remote (web dashboard) settings change that was applied. */
    var remoteV: Long get() = sp.getLong("remoteV", 0L)
        set(v) = sp.edit().putLong("remoteV", v).apply()
    var speedAvgSec: Int get() = sp.getInt("speedAvgSec", 0)
        set(v) = sp.edit().putInt("speedAvgSec", v.coerceIn(0, 30)).apply()
    var speedSource: String get() = sp.getString("speedSource", "car") ?: "car"
        set(v) = sp.edit().putString("speedSource", v).apply()
    var voltMethod: String get() = sp.getString("voltMethod", "ADAPTER") ?: "ADAPTER"
        set(v) = sp.edit().putString("voltMethod", v).apply()
    var reportFormat: String
        get() = sp.getString("reportFormat", "pdf") ?: "pdf"
        set(v) = sp.edit().putString("reportFormat", v).apply()
    var purchasePrice: Double get() = dbl("buyPrice", 0.0)
        set(v) = putD("buyPrice", v)
    var currentValue: Double get() = dbl("curValue", 0.0)
        set(v) = putD("curValue", v)
    var healthSnap: String get() = sp.getString("healthSnap", "") ?: ""
        set(v) = sp.edit().putString("healthSnap", v).apply()
    var battType: String get() = sp.getString("battType", "Lead-acid (flooded)") ?: "Lead-acid (flooded)"
        set(v) = sp.edit().putString("battType", v).apply()
    var battCca: Int get() = sp.getInt("battCca", 0)
        set(v) = sp.edit().putInt("battCca", v).apply()
    var battAh: Int get() = sp.getInt("battAh", 0)
        set(v) = sp.edit().putInt("battAh", v).apply()
    /** Last battery voltages (newest last, comma separated) so the Battery AI chart and charging average survive a restart. */
    var battHistSnap: String get() = sp.getString("battHistSnap", "") ?: ""
        set(v) = sp.edit().putString("battHistSnap", v).apply()
    var battSince: Long get() = sp.getLong("battSince", 0L)
        set(v) = sp.edit().putLong("battSince", v).apply()
    var perfKg: Int get() = sp.getInt("perfKg", 1300)
        set(v) = sp.edit().putInt("perfKg", v).apply()
    var chargeMinV: Double get() = dbl("chgMin", 13.0)
        set(v) = putD("chgMin", v)
    var chargeMaxV: Double get() = dbl("chgMax", 15.2)
        set(v) = putD("chgMax", v)
    var parkLowV: Double get() = dbl("parkLow", 12.2)
        set(v) = putD("parkLow", v)
    var crankLowV: Double get() = dbl("crankLow", 9.6)
        set(v) = putD("crankLow", v)
    var lowFuelPct: Double get() = dbl("lowFuel", 12.0)
        set(v) = putD("lowFuel", v)

    // v3 – automation
    var autoStartCarBt: Boolean get() = b("autoCarBt", false)
        set(v) = putB("autoCarBt", v)
    var carBtAddr: String
        get() = sp.getString("carBtAddr", "") ?: ""
        set(v) = sp.edit().putString("carBtAddr", v).apply()
    var carBtName: String
        get() = sp.getString("carBtName", "") ?: ""
        set(v) = sp.edit().putString("carBtName", v).apply()
    var skipVin: Boolean get() = sp.getBoolean("skipVin", false)
        set(v) = sp.edit().putBoolean("skipVin", v).apply()
    var warmStart: Boolean get() = sp.getBoolean("warmStart", false)
        set(v) = sp.edit().putBoolean("warmStart", v).apply()
    var drvStartSpeed: Int get() = sp.getInt("drvStartSpeed", 8)
        set(v) = sp.edit().putInt("drvStartSpeed", v).apply()
    var drvStartSecs: Int get() = sp.getInt("drvStartSecs", 4)
        set(v) = sp.edit().putInt("drvStartSecs", v).apply()
    var drvCooldownS: Int get() = sp.getInt("drvCooldownS", 15)
        set(v) = sp.edit().putInt("drvCooldownS", v).apply()
    var drvEndMin: Int get() = sp.getInt("drvEndMin", 3)
        set(v) = sp.edit().putInt("drvEndMin", v).apply()
    var drvIgnoreEarlyMin: Int get() = sp.getInt("drvIgnoreEarlyMin", 0)
        set(v) = sp.edit().putInt("drvIgnoreEarlyMin", v).apply()
    var drvOffSecs: Int get() = sp.getInt("drvOffSecs", 90)
        set(v) = sp.edit().putInt("drvOffSecs", v).apply()
    var drvMinLenMin: Int get() = sp.getInt("drvMinLenMin", 0)
        set(v) = sp.edit().putInt("drvMinLenMin", v).apply()
    var drvMinDistKm: Float get() = sp.getFloat("drvMinDistKm", 0f)
        set(v) = sp.edit().putFloat("drvMinDistKm", v).apply()
    var tripMergeMin: Int
        get() = sp.getInt("tripMerge", 3)
        set(v) = sp.edit().putInt("tripMerge", v).apply()

    // v3 – stored state
    var parkLat: Double get() = dbl("parkLat", 0.0)
        set(v) = putD("parkLat", v)
    var parkLon: Double get() = dbl("parkLon", 0.0)
        set(v) = putD("parkLon", v)
    var parkT: Long
        get() = sp.getLong("parkT", 0L)
        set(v) = sp.edit().putLong("parkT", v).apply()
    var crankHistory: String
        get() = sp.getString("crankHist", "[]") ?: "[]"
        set(v) = sp.edit().putString("crankHist", v).apply()
    var perfRuns: String
        get() = sp.getString("perfRuns", "[]") ?: "[]"
        set(v) = sp.edit().putString("perfRuns", v).apply()

    var accelG: Double get() = dbl("accG", 0.22)
        set(v) = putD("accG", v)
    var brakeG: Double get() = dbl("brkG", 0.24)
        set(v) = putD("brkG", v)
    var suddenG: Double get() = dbl("sudG", 0.40)
        set(v) = putD("sudG", v)
    var cornerG: Double get() = dbl("corG", 0.30)
        set(v) = putD("corG", v)
    var longIdleS: Int
        get() = sp.getInt("idleS", 180)
        set(v) = sp.edit().putInt("idleS", v).apply()

    var lastType: Int
        get() = sp.getInt("lastType", 0)
        set(v) = sp.edit().putInt("lastType", v).apply()
    var lastAddr: String
        get() = sp.getString("lastAddr", "") ?: ""
        set(v) = sp.edit().putString("lastAddr", v).apply()
    /** Corrections and hazards you pressed Save on in the Review page: they stay in force but are no longer listed there ("f<road id>", "h<hazard id>"). */
    var reviewedKeys: Set<String>
        get() = (sp.getString("reviewedKeys", "") ?: "").split(",").filter { it.isNotEmpty() }.toSet()
        set(v) = sp.edit().putString("reviewedKeys", v.joinToString(",")).apply()
    var roadFix: String
        get() = sp.getString("roadFix", "{}") ?: "{}"
        set(v) = sp.edit().putString("roadFix", v).apply()
    var roadUserHaz: String
        get() = sp.getString("roadUserHaz", "[]") ?: "[]"
        set(v) = sp.edit().putString("roadUserHaz", v).apply()
    var signLib: String
        get() = sp.getString("signLib", "[]") ?: "[]"
        set(v) = sp.edit().putString("signLib", v).apply()
    var mapRadiusKm: Int
        get() = sp.getInt("mapRadiusKm", 50)
        set(v) = sp.edit().putInt("mapRadiusKm", v).apply()
    var mapAuto: Boolean
        get() = sp.getBoolean("mapAuto", true)
        set(v) = sp.edit().putBoolean("mapAuto", v).apply()
    var roadCam2: String
        get() = sp.getString("roadCam2", "{}") ?: "{}"
        set(v) = sp.edit().putString("roadCam2", v).apply()
    var signAuto: Boolean get() = b("signAuto", true)
        set(v) = putB("signAuto", v)
    var signSpeak: Boolean get() = b("signSpeak", true)
        set(v) = putB("signSpeak", v)
    var liveBaseline: String
        get() = sp.getString("liveBaseline", "{}") ?: "{}"
        set(v) = sp.edit().putString("liveBaseline", v).apply()
    var livePins: String
        get() = sp.getString("livePins", "") ?: ""
        set(v) = sp.edit().putString("livePins", v).apply()
    var liveSortIssues: Boolean get() = b("liveSortIssues", true)
        set(v) = putB("liveSortIssues", v)
    /** How the Live data readings are drawn: cards, dials, list, tiles or words. */
    var liveStyle: String
        get() = sp.getString("liveStyle", "cards") ?: "cards"
        set(v) = sp.edit().putString("liveStyle", v).apply()
    var wifiHost: String
        get() = sp.getString("host", "192.168.0.10") ?: "192.168.0.10"
        set(v) = sp.edit().putString("host", v).apply()
    var wifiPort: Int
        get() = sp.getInt("port", 35000)
        set(v) = sp.edit().putInt("port", v).apply()
}

/* ---------------- Helpers ---------------- */

fun stamp(): String = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())

/** Writes files to Downloads/CarOBD (no storage permission needed on Android 10+). */
object Exporter {
    fun open(ctx: Context, name: String, mime: String = "text/csv"): OutputStream? = try {
        if (Build.VERSION.SDK_INT >= 29) {
            val v = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/CarOBD")
            }
            val uri = ctx.contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, v)
            uri?.let { ctx.contentResolver.openOutputStream(it) }
        } else {
            @Suppress("DEPRECATION")
            val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "CarOBD")
            dir.mkdirs()
            FileOutputStream(File(dir, name))
        }
    } catch (_: Exception) {
        null
    }

    /** Writes text, returns the user-visible path or null. */
    fun writeText(ctx: Context, name: String, mime: String, text: String): String? {
        val os = open(ctx, name, mime) ?: return null
        return try {
            os.bufferedWriter().use { it.write(text) }
            "Downloads/CarOBD/$name"
        } catch (_: Exception) {
            null
        }
    }
}


/** Moving average of the vehicle speed over the last few seconds (window set in Settings > Corrections). */
object SpeedAvg {
    private val buf = ArrayDeque<Pair<Long, Double>>()

    @Synchronized fun add(tMs: Long, v: Double, windowSec: Int = Prefs.speedAvgSec): Double {
        if (windowSec <= 0) { buf.clear(); return v }
        if (v < 1.0) { buf.clear(); return v }          // a stop shows as 0 straight away, no ghost speed
        buf.addLast(tMs to v)
        while (buf.isNotEmpty() && tMs - buf.first().first > windowSec * 1000L) buf.removeFirst()
        return buf.sumOf { it.second } / buf.size
    }
}
