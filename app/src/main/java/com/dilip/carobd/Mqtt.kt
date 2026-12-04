package com.dilip.carobd

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.net.InetSocketAddress
import java.net.Socket
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory

/** Minimal MQTT 3.1.1 publisher (QoS 0) with Home Assistant MQTT discovery. No third-party libraries. */
class MqttClient(private val host: String, private val port: Int, private val tls: Boolean,
                 private val user: String, private val pass: String, private val clientId: String,
                 private val willTopic: String) {
    private var sock: Socket? = null
    private var out: DataOutputStream? = null
    private var inp: DataInputStream? = null
    @Volatile var lastWrite = 0L

    private fun str(b: ByteArrayOutputStream, s: String) { val d = s.toByteArray(Charsets.UTF_8); b.write(d.size shr 8); b.write(d.size and 255); b.write(d) }
    private fun remLen(n: Int): ByteArray { val o = ByteArrayOutputStream(); var x = n; do { var d = x % 128; x /= 128; if (x > 0) d = d or 128; o.write(d) } while (x > 0); return o.toByteArray() }

    /** Returns null on success or a readable error. */
    fun connect(): String? {
        try {
            val s = Socket()
            s.connect(InetSocketAddress(host, port), 8000)
            s.soTimeout = 8000; s.tcpNoDelay = true
            var use: Socket = s
            if (tls) {
                val ss = (SSLSocketFactory.getDefault() as SSLSocketFactory).createSocket(s, host, port, true) as SSLSocket
                ss.startHandshake()
                if (!HttpsURLConnection.getDefaultHostnameVerifier().verify(host, ss.session)) { ss.close(); return "TLS certificate does not match the host name" }
                use = ss
            }
            sock = use; out = DataOutputStream(use.getOutputStream()); inp = DataInputStream(use.getInputStream())
            val vh = ByteArrayOutputStream()
            str(vh, "MQTT"); vh.write(4)
            var flags = 0x02 or 0x04 or 0x20
            if (user.isNotEmpty()) flags = flags or 0x80
            if (user.isNotEmpty() && pass.isNotEmpty()) flags = flags or 0x40
            vh.write(flags); vh.write(0); vh.write(60)
            str(vh, clientId); str(vh, willTopic); str(vh, "offline")
            if (user.isNotEmpty()) str(vh, user)
            if (user.isNotEmpty() && pass.isNotEmpty()) str(vh, pass)
            val body = vh.toByteArray()
            val o = out!!
            o.write(0x10); o.write(remLen(body.size)); o.write(body); o.flush()
            val h = ByteArray(4); inp!!.readFully(h)
            if (h[0].toInt() != 0x20) return "Not an MQTT broker (unexpected reply)"
            return when (h[3].toInt()) {
                0 -> { lastWrite = System.currentTimeMillis(); null }
                1 -> "Broker refused the protocol version"
                2 -> "Broker rejected the client id"
                3 -> "Broker unavailable"
                4 -> "Wrong user name or password"
                5 -> "Not authorised – check the broker user's permissions"
                else -> "Broker refused (code ${h[3]})"
            }
        } catch (e: java.net.UnknownHostException) { close(); return "Unknown host \"$host\"" }
        catch (e: java.net.SocketTimeoutException) { close(); return "Timed out connecting to $host:$port" }
        catch (e: javax.net.ssl.SSLException) { close(); return "TLS error: ${e.message}" }
        catch (e: Exception) { close(); return e.message ?: e.javaClass.simpleName }
    }

    @Synchronized fun publish(topic: String, payload: String, retain: Boolean = false) {
        val b = ByteArrayOutputStream(); str(b, topic); b.write(payload.toByteArray(Charsets.UTF_8))
        val body = b.toByteArray(); val o = out ?: throw java.io.IOException("not connected")
        o.write(0x30 or (if (retain) 1 else 0)); o.write(remLen(body.size)); o.write(body); o.flush()
        lastWrite = System.currentTimeMillis()
    }

    @Synchronized fun ping() { val o = out ?: throw java.io.IOException("not connected"); o.write(0xC0); o.write(0); o.flush(); lastWrite = System.currentTimeMillis() }

    @Synchronized fun subscribe(topic: String) {
        val b = ByteArrayOutputStream(); b.write(0); b.write(1); str(b, topic); b.write(0)
        val body = b.toByteArray(); val o = out ?: throw java.io.IOException("not connected")
        o.write(0x82); o.write(remLen(body.size)); o.write(body); o.flush(); lastWrite = System.currentTimeMillis()
    }

    /** Reads whatever the broker sent (PUBLISH packets go to [onMsg]; acks and ping replies are dropped). */
    fun poll(onMsg: (String, String) -> Unit) {
        val i = inp ?: return
        while (i.available() >= 2) {
            val t = i.readUnsignedByte(); var len = 0; var mul = 1; var d: Int
            do { d = i.readUnsignedByte(); len += (d and 127) * mul; mul *= 128 } while (d and 128 != 0)
            val body = ByteArray(len); i.readFully(body)
            if (t shr 4 == 3 && len >= 2) {
                val tl = (body[0].toInt() and 255) * 256 + (body[1].toInt() and 255)
                if (2 + tl > len) continue
                val topic = String(body, 2, tl, Charsets.UTF_8)
                val skip = if ((t shr 1) and 3 > 0) 2 else 0
                val ps = 2 + tl + skip
                if (ps <= len) onMsg(topic, String(body, ps, len - ps, Charsets.UTF_8))
            }
        }
    }

    /** Throw away incoming PINGRESP etc. */
    fun drain() { try { val i = inp ?: return; val n = i.available(); if (n > 0) i.skipBytes(n) } catch (_: Exception) {} }

    fun close(polite: Boolean = false) {
        try { if (polite) { out?.write(0xE0); out?.write(0); out?.flush() } } catch (_: Exception) {}
        try { sock?.close() } catch (_: Exception) {}
        sock = null; out = null; inp = null
    }
}

object Mqtt {
    @Volatile var status = "Off"
    @Volatile var lastOkT = 0L
    @Volatile var sent = 0L
    @Volatile private var resend = false
    @Volatile private var reconnect = false
    private var th: Thread? = null
    private val lock = Object()

    private class Ent(val kind: String, val key: String, val name: String, val unit: String? = null, val dc: String? = null,
                      val icon: String? = null, val sc: String? = null, val diag: Boolean = false, val expire: Boolean = true)

    private val ents = listOf(
        Ent("sensor", "speed", "Speed", "km/h", "speed", "mdi:speedometer", "measurement"),
        Ent("sensor", "rpm", "Engine speed", "rpm", null, "mdi:engine", "measurement"),
        Ent("sensor", "coolant", "Coolant temperature", "°C", "temperature", null, "measurement"),
        Ent("sensor", "intake_temp", "Intake air temperature", "°C", "temperature", null, "measurement"),
        Ent("sensor", "ambient_temp", "Ambient temperature", "°C", "temperature", null, "measurement"),
        Ent("sensor", "throttle", "Throttle", "%", null, "mdi:car-cruise-control", "measurement"),
        Ent("sensor", "load", "Engine load", "%", null, "mdi:engine-outline", "measurement"),
        Ent("sensor", "fuel_level", "Fuel level", "%", null, "mdi:gas-station", "measurement"),
        Ent("sensor", "battery_voltage", "Battery voltage", "V", "voltage", null, "measurement"),
        Ent("sensor", "range", "Range", "km", "distance", "mdi:map-marker-distance", "measurement"),
        Ent("sensor", "trip_distance", "Trip distance", "km", "distance", "mdi:road-variant", "measurement", expire = false),
        Ent("sensor", "economy", "Instant economy", "km/L", null, "mdi:leaf", "measurement"),
        Ent("sensor", "trip_economy", "Trip economy", "km/L", null, "mdi:leaf", "measurement", expire = false),
        Ent("sensor", "fuel_rate", "Fuel rate", "L/h", null, "mdi:gas-station-outline", "measurement"),
        Ent("sensor", "odometer", "Odometer", "km", "distance", "mdi:counter", "total_increasing", expire = false),
        Ent("sensor", "trip_score", "Driving score", null, null, "mdi:steering", "measurement", expire = false),
        Ent("sensor", "health_score", "Car health score", null, null, "mdi:car-wrench", "measurement", true, false),
        Ent("sensor", "dtc_count", "Fault codes", null, null, "mdi:alert-circle-outline", "measurement", true, false),
        Ent("sensor", "road_limit", "Road speed limit", "km/h", null, "mdi:speed-limit", "measurement"),
        Ent("binary_sensor", "engine", "Engine running", null, "running"),
        Ent("binary_sensor", "connected", "OBD adapter connected", null, "connectivity", null, null, true),
        Ent("binary_sensor", "mil", "Check-engine lamp", null, "problem", null, null, true),
        Ent("binary_sensor", "overspeed", "Over speed", null, "problem")
    )

    /** Topic root the web dashboard subscribes to. */
    fun topicRoot() = base()
    fun deviceId() = "carobd_${ObdManager.vehicle.id}"
    private fun base() = Prefs.mqttBase.trim().trim('/').ifEmpty { "carobd" } + "/" + deviceId()

    @Suppress("UNUSED_PARAMETER") fun ensureStarted(ctx: Context) {
        synchronized(lock) { if (th?.isAlive == true) return; th = Thread({ loop() }, "mqtt").apply { isDaemon = true; start() } }
    }
    /** Re-read settings and reconnect now. */
    fun apply(ctx: Context) { reconnect = true; ensureStarted(ctx); synchronized(lock) { lock.notifyAll() } }
    fun resendDiscovery(ctx: Context) { resend = true; ensureStarted(ctx); synchronized(lock) { lock.notifyAll() } }

    private fun sleepMs(ms: Long) { synchronized(lock) { try { lock.wait(ms) } catch (_: InterruptedException) {} } }

    private fun newClient() = MqttClient(Prefs.mqttHost.trim(), Prefs.mqttPort, Prefs.mqttTls, Prefs.mqttUser, Prefs.mqttPass,
        "carobd-" + Prefs.dashToken.take(10) + "-" + deviceId() + "-" + (System.nanoTime() % 1000), base() + "/availability")

    /** Quick check used by the "Test connection" button. */
    fun test(cb: (String) -> Unit) {
        Thread {
            if (Prefs.mqttHost.isBlank()) { cb("Enter the broker address first"); return@Thread }
            val c = newClient(); val e = c.connect()
            if (e == null) { try { c.publish(base() + "/test", "ok"); } catch (_: Exception) {}; c.close(true); cb("Connected to ${Prefs.mqttHost}:${Prefs.mqttPort} ✓") } else cb("Failed: $e")
        }.start()
    }

    private fun f(v: Double?, d: Int = 0): String? = v?.let { if (d == 0) "%.0f".format(java.util.Locale.US, it) else "%.${d}f".format(java.util.Locale.US, it) }

    private var healthAt = 0L; private var healthV: Int? = null
    private fun snapshot(): Map<String, String> {
        val m = ObdManager; val v = m.values; val e = m.engine; val t = e.current; val veh = m.vehicle
        val connected = m.state == ObdManager.State.CONNECTED
        val out = LinkedHashMap<String, String?>()
        out["connected"] = if (connected) "ON" else "OFF"
        out["engine"] = if (connected && m.engineOn) "ON" else "OFF"
        if (connected) {
            out["speed"] = f(v[0x0D]); out["rpm"] = f(v[0x0C]); out["coolant"] = f(v[0x05]); out["intake_temp"] = f(v[0x0F])
            out["ambient_temp"] = f(v[0x46]); out["throttle"] = f(v[0x11] ?: v[0x45]); out["load"] = f(v[0x04]); out["fuel_level"] = f(v[0x2F])
            out["battery_voltage"] = f(m.batteryV ?: v[0x42], 2); out["range"] = f(m.rangeKm()); out["economy"] = f(e.instantKmpl, 1)
            out["fuel_rate"] = f(m.fuelRate(), 2)
            m.monitorRaw?.let { d -> out["mil"] = if (d[0] and 0x80 != 0) "ON" else "OFF"; out["dtc_count"] = (d[0] and 0x7F).toString() }
            out["overspeed"] = if (e.overspeedNow) "ON" else "OFF"
            val now = System.currentTimeMillis()
            if (now - healthAt > 60_000) { healthAt = now; healthV = try { HealthScore.compute().score } catch (_: Exception) { null } }
            out["health_score"] = healthV?.toString()
        }
        out["trip_distance"] = f(t?.distanceKm, 2); out["trip_economy"] = f(t?.kmpl, 1); out["trip_score"] = t?.score?.toString()
        out["odometer"] = if (veh.odoKm > 0) f(veh.odoKm, 1) else null
        out["road_limit"] = RoadAssist.info?.limit?.toString()
        return out.filterValues { it != null }.mapValues { it.value!! }
    }

    /** Free public brokers are shared by everyone: Home Assistant discovery there would publish your secret topic and collide with other users. */
    fun isPublicBroker(): Boolean { val h = Prefs.mqttHost.trim().lowercase(); return listOf("broker.emqx.io", "broker.hivemq.com", "test.mosquitto.org", "mqtt.eclipseprojects.io").any { h == it } }

    private fun discovery(c: MqttClient) {
        if (isPublicBroker()) return
        val veh = ObdManager.vehicle; val id = deviceId(); val b = base(); val disc = Prefs.mqttDisc.trim().trim('/').ifEmpty { "homeassistant" }
        val dev = JSONObject().put("identifiers", JSONArray().put(id)).put("name", veh.name.ifBlank { "Car" })
            .put("manufacturer", veh.make.ifBlank { "Dr. Vittu OBDII Pro" }).put("model", veh.model.ifBlank { "OBD-II vehicle" }).put("sw_version", AppInfo.VERSION)
        for (e in ents) {
            val o = JSONObject().put("name", e.name).put("unique_id", "${id}_${e.key}").put("object_id", "${id}_${e.key}").put("has_entity_name", true)
                .put("state_topic", "$b/${e.key}").put("availability_topic", "$b/availability").put("device", dev)
            if (e.kind == "binary_sensor") o.put("payload_on", "ON").put("payload_off", "OFF")
            e.unit?.let { o.put("unit_of_measurement", it) }; e.dc?.let { o.put("device_class", it) }; e.icon?.let { o.put("icon", it) }
            e.sc?.let { o.put("state_class", it) }
            if (e.diag) o.put("entity_category", "diagnostic")
            if (e.kind == "sensor" && e.expire) o.put("expire_after", 180)
            c.publish("$disc/${e.kind}/$id/${e.key}/config", o.toString(), true)
        }
        val tr = JSONObject().put("name", "Location").put("unique_id", "${id}_location").put("object_id", "${id}_location").put("has_entity_name", true)
            .put("json_attributes_topic", "$b/location").put("availability_topic", "$b/availability").put("source_type", "gps").put("icon", "mdi:car").put("device", dev)
        c.publish("$disc/device_tracker/$id/location/config", tr.toString(), true)
    }

    private var dailyAt = 0L
    private var extraAt = 0L; private var pidsAt = 0L; private val sigs = HashMap<String, String>()
    private fun putIfChanged(cl: MqttClient, topic: String, js: String, retain: Boolean) {
        if (sigs[topic] == js) return
        sigs[topic] = js; cl.publish(topic, js, retain); sent++
    }

    /** Every OBD reading the car reports (name, value, unit), for the dashboard's OBD Data table. */
    private fun pidsJson(): String {
        val m = ObdManager; val a = JSONArray()
        if (m.state != ObdManager.State.CONNECTED) return a.toString()
        m.batteryV?.let { a.put(JSONObject().put("a", "Adapter").put("n", "Adapter voltage").put("v", "%.2f".format(java.util.Locale.US, it)).put("u", "V")) }
        val sup = m.supported
        for (d in Pids.list) {
            if (d.pid >= 0x10000 || Pids.isBitmap(d.pid) || (sup.isNotEmpty() && d.pid !in sup)) continue
            val v = m.values[d.pid]; val t = m.texts[d.pid]
            if (v == null && t == null) continue
            a.put(JSONObject().put("a", "01 %02X".format(d.pid)).put("n", d.name).put("v", if (t != null && v == null) t else "%.${d.decimals}f".format(java.util.Locale.US, v ?: 0.0)).put("u", d.unit))
        }
        return a.toString()
    }

    /** Slower data: health checks, alerts and fuel log. */
    private fun extras(cl: MqttClient, now: Long) {
        if (now - extraAt < 60_000 && sigs.containsKey(base() + "/health")) return
        extraAt = now; val b = base(); val veh = ObdManager.vehicle
        try {
            val h = HealthScore.compute(); val items = JSONArray()
            for (i in h.items) items.put(JSONObject().put("n", i.name).put("s", i.status).put("d", i.detail))
            putIfChanged(cl, "$b/health", JSONObject().put("score", h.score).put("items", items).toString(), true)
        } catch (_: Exception) {}
        try {
            val al = JSONArray()
            for (r in Db.alerts(120).filter { it.vehicleId == veh.id }) al.put(JSONObject().put("t", r.t).put("l", r.level).put("title", r.title).put("text", r.text))
            putIfChanged(cl, "$b/alerts", al.toString(), true)
        } catch (_: Exception) {}
        if (now - dailyAt > 600_000 || !sigs.containsKey("$b/daily")) { dailyAt = now; try { putIfChanged(cl, "$b/daily", dailyJson(veh.id), true) } catch (_: Exception) {} }   // a year of trips: rebuild only every 10 min
        putIfChanged(cl, "$b/config", configJson(), true)
        putIfChanged(cl, "$b/settings", settingsJson(), true)
        try { putIfChanged(cl, "$b/maint", maintJson(), true) } catch (_: Exception) {}
        try {
            val fl = Db.fuelLogs(veh.id).sortedByDescending { it.t }.take(120); val fa = JSONArray()
            for (f in fl) fa.put(JSONObject().put("t", f.t).put("odo", f.odo).put("qty", f.qty).put("cost", f.cost).put("full", f.full).put("station", f.station))
            putIfChanged(cl, "$b/fuel", fa.toString(), true)
        } catch (_: Exception) {}
    }

    /** Settings the web dashboard may change. Anything else in the message is ignored. */
    private fun applyRemote(cl: MqttClient, payload: String) {
        try {
            val o = JSONObject(payload); val v = o.optLong("v", 0L)
            if (v <= Prefs.remoteV) return
            Prefs.remoteV = v
            val done = ArrayList<String>()
            fun i(k: String, lo: Int, hi: Int, set: (Int) -> Unit) { if (o.has(k)) { set(o.getInt(k).coerceIn(lo, hi)); done += k } }
            fun b(k: String, set: (Boolean) -> Unit) { if (o.has(k)) { set(o.getBoolean(k)); done += k } }
            fun st(k: String, ok: List<String>, set: (String) -> Unit) { if (o.has(k)) { val x = o.getString(k); if (x in ok) { set(x); done += k } } }
            i("powerMode", 0, 2) { Prefs.powerMode = it }; i("mqttSec", 1, 60) { Prefs.mqttSec = it }; i("speedAvgSec", 0, 30) { Prefs.speedAvgSec = it }
            i("speedMargin", 0, 30) { Prefs.speedMargin = it }; i("cityMax", 20, 120) { Prefs.cityMax = it }; i("roadMax", 40, 160) { Prefs.roadMax = it }
            st("economyUnit", listOf("km/L", "L/100km")) { Prefs.economyUnit = it }
            st("unitDist", Units.distances) { Prefs.unitDist = it }; st("unitFuel", Units.fuels) { Prefs.unitFuel = it }; st("unitTemp", Units.temps) { Prefs.unitTemp = it }
            if (o.has("currency")) { val c = o.getString("currency").trim().take(4); if (c.isNotEmpty()) { Prefs.currency = c; done += "currency" } }
            b("voiceAlerts") { Prefs.voiceAlerts = it }; b("beepAlerts") { Prefs.beepAlerts = it }; b("eventAlerts") { Prefs.eventAlerts = it }
            b("tripNotify") { Prefs.tripNotify = it }; b("alertNotify") { Prefs.alertNotify = it }; b("autoTrip") { Prefs.autoTrip = it }
            b("roadAnnounce") { Prefs.roadAnnounce = it }; b("roadHazards") { Prefs.roadHazards = it }; b("autoConnect") { Prefs.autoConnect = it }
            b("keepScreenOn") { Prefs.keepScreenOn = it }; b("csvLogging") { Prefs.csvLogging = it }; b("autoDtc") { Prefs.autoDtc = it }
            // vehicle values
            val veh = ObdManager.vehicle; var vChanged = false
            if (o.has("speedLimit")) { veh.speedLimit = o.getInt("speedLimit").coerceIn(40, 300); vChanged = true; done += "speedLimit" }
            if (o.has("rpmLimit")) { veh.rpmLimit = o.getInt("rpmLimit").coerceIn(2000, 9000); vChanged = true; done += "rpmLimit" }
            if (o.has("fuelPrice")) { veh.fuelPrice = o.getDouble("fuelPrice").coerceIn(0.0, 10000.0); vChanged = true; done += "fuelPrice" }
            if (vChanged) Db.saveVehicle(veh)
            // actions
            o.optJSONObject("fuelAdd")?.let { f ->
                val qty = f.optDouble("qty", 0.0)
                if (qty > 0) {
                    Db.saveFuel(FuelLog(0, veh.id, f.optLong("t", System.currentTimeMillis()), f.optDouble("odo", veh.odoKm), qty, f.optDouble("cost", 0.0),
                        f.optBoolean("full", true), "Added from web dashboard", f.optString("station", "").take(60)))
                    done += "fuelAdd"; sigs.remove(base() + "/fuel")
                }
            }
            o.optJSONArray("maintDone")?.let { arr ->
                for (k in 0 until arr.length()) {
                    val m = arr.optJSONObject(k) ?: continue
                    val item = Db.maintItems(veh.id).firstOrNull { it.id == m.optLong("id") } ?: continue
                    val odo = m.optDouble("odo", veh.odoKm).let { if (it > 0) it else veh.odoKm }
                    item.lastKm = odo; item.lastT = System.currentTimeMillis(); Db.saveMaint(item)
                    Db.insertRecord(MaintRecord(0, veh.id, item.id, item.name, System.currentTimeMillis(), odo, m.optDouble("cost", 0.0), m.optString("note", "").take(120)))
                    if (odo > veh.odoKm) { veh.odoKm = odo; Db.saveVehicle(veh) }
                    done += "maint:" + item.name
                }
                sigs.remove(base() + "/maint")
            }
            if (vChanged || done.any { it.startsWith("maint") }) { try { ObdManager.reloadVehicle() } catch (_: Throwable) {} }
            try { ObdService.refreshWake() } catch (_: Throwable) {}
            sigs.remove(base() + "/config"); sigs.remove(base() + "/settings"); extraAt = 0L; tripsAt = 0L
            cl.publish(base() + "/ack", JSONObject().put("v", v).put("ok", true).put("n", done.size).put("applied", JSONArray(done)).put("t", System.currentTimeMillis()).toString(), true)
        } catch (e: Exception) {
            try { cl.publish(base() + "/ack", JSONObject().put("v", Prefs.remoteV).put("ok", false).put("msg", e.message ?: "error").toString(), true) } catch (_: Exception) {}
        }
    }

    private fun configJson() = JSONObject().put("powerMode", Prefs.powerMode).put("mqttSec", Prefs.mqttSec).put("speedAvgSec", Prefs.speedAvgSec).put("v", Prefs.remoteV).toString()

    /** Every setting the dashboard can change, with current values. */
    private fun settingsJson(): String {
        val v = ObdManager.vehicle
        return JSONObject().put("powerMode", Prefs.powerMode).put("mqttSec", Prefs.mqttSec).put("speedAvgSec", Prefs.speedAvgSec)
            .put("speedMargin", Prefs.speedMargin).put("cityMax", Prefs.cityMax).put("roadMax", Prefs.roadMax)
            .put("economyUnit", Prefs.economyUnit).put("unitDist", Prefs.unitDist).put("unitFuel", Prefs.unitFuel).put("unitTemp", Prefs.unitTemp).put("currency", Prefs.currency)
            .put("voiceAlerts", Prefs.voiceAlerts).put("beepAlerts", Prefs.beepAlerts).put("eventAlerts", Prefs.eventAlerts).put("tripNotify", Prefs.tripNotify)
            .put("alertNotify", Prefs.alertNotify).put("autoTrip", Prefs.autoTrip).put("roadAnnounce", Prefs.roadAnnounce).put("roadHazards", Prefs.roadHazards)
            .put("autoConnect", Prefs.autoConnect).put("keepScreenOn", Prefs.keepScreenOn).put("csvLogging", Prefs.csvLogging).put("autoDtc", Prefs.autoDtc)
            .put("speedLimit", v.speedLimit).put("rpmLimit", v.rpmLimit).put("fuelPrice", v.fuelPrice)
            .put("name", v.name).put("make", v.make).put("model", v.model).put("odo", Math.round(v.odoKm)).put("tank", v.tankL).put("fuelUnit", v.spec.unit).put("v", Prefs.remoteV).toString()
    }

    /** Service schedule with what is due, for the dashboard's Service tab. */
    private fun maintJson(): String {
        val v = ObdManager.vehicle; val a = JSONArray()
        for (d in Maint.dueList(v)) a.put(JSONObject().put("id", d.item.id).put("n", d.item.name).put("ikm", d.item.intervalKm).put("idays", d.item.intervalDays)
            .put("lkm", Math.round(d.item.lastKm)).put("lt", d.item.lastT).put("km", d.kmLeft?.let { Math.round(it) }).put("days", d.daysLeft).put("over", d.overdue).put("soon", d.soon))
        val rec = JSONArray()
        try { for (r in Db.records(v.id).take(40)) rec.put(JSONObject().put("n", r.name).put("t", r.t).put("odo", Math.round(r.odo)).put("cost", r.cost).put("note", r.note)) } catch (_: Exception) {}
        return JSONObject().put("items", a).put("records", rec).toString()
    }

    /** One summary per day for the last 60 days: the dashboard's sortable "database". */
    private fun dailyJson(vid: Long): String {
        val f = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US)
        val days = java.util.TreeMap<String, DoubleArray>()   // n, km, fuel, cost, max, overS, idleMin, brake, acc, movMin
        for (t in Db.trips(vid, System.currentTimeMillis() - 365L * 86_400_000L, 6000)) {
            val a = days.getOrPut(f.format(java.util.Date(t.start))) { DoubleArray(10) }
            a[0] += 1.0; a[1] += t.distanceKm; a[2] += t.fuel; a[3] += t.cost; a[4] = maxOf(a[4], t.maxSpeed)
            a[5] += t.overspeedS; a[6] += t.idleS / 60.0; a[7] += (t.hardBrake + t.suddenBrake).toDouble(); a[8] += t.rapidAcc.toDouble(); a[9] += t.movingS / 60.0
        }
        val arr = JSONArray()
        for ((d, a) in days) arr.put(JSONObject().put("d", d).put("n", a[0].toInt()).put("km", Math.round(a[1] * 100) / 100.0).put("fuel", Math.round(a[2] * 100) / 100.0)
            .put("cost", Math.round(a[3] * 100) / 100.0).put("max", Math.round(a[4])).put("overS", Math.round(a[5])).put("idle", Math.round(a[6])).put("brake", a[7].toInt()).put("acc", a[8].toInt()).put("mov", Math.round(a[9])))
        return arr.toString()
    }

    private var tripsAt = 0L; private var tripsSig = ""
    /** Retained summary of the car and its last trips, so a web dashboard opened later still shows them. */
    private fun history(cl: MqttClient, now: Long, force: Boolean) {
        if (!force && now - tripsAt < 120_000) return
        tripsAt = now
        val b = base(); val veh = ObdManager.vehicle
        val list = try { Db.trips(veh.id, 0, 150) } catch (_: Exception) { emptyList() }
        val arr = JSONArray()
        for (t in list) arr.put(JSONObject().put("id", t.id).put("start", t.start).put("end", t.end)
            .put("km", Math.round(t.distanceKm * 100) / 100.0).put("fuel", Math.round(t.fuel * 100) / 100.0)
            .put("max", Math.round(t.maxSpeed)).put("idle", Math.round(t.idleS)).put("moving", Math.round(t.movingS))
            .put("over", t.overspeed).put("brake", t.hardBrake + t.suddenBrake).put("acc", t.rapidAcc)
            .put("rpm", Math.round(t.maxRpm)).put("cool", Math.round(t.maxCoolant)).put("idleFuel", Math.round(t.idleFuel * 100) / 100.0)
            .put("corner", t.corner).put("overS", Math.round(t.overspeedS)).put("rev", t.overRev).put("best0100", Math.round(t.best0100 * 10) / 10.0)
            .put("fs", Math.round(t.fuelStartPct)).put("fe", Math.round(t.fuelEndPct)).put("price", t.fuelPrice))
        val js = arr.toString()
        if (force || js != tripsSig) { cl.publish("$b/trips", js, true); tripsSig = js; sent++ }
        cl.publish("$b/info", JSONObject().put("name", veh.name.ifBlank { "Car" }).put("make", veh.make).put("model", veh.model)
            .put("app", AppInfo.VERSION).put("t", now).toString(), true)
    }

    private fun loop() {
        var c: MqttClient? = null; var backoff = 3000L; var discVid = -1L
        var lastLocJs = ""
        var settle = true   // one publish round after start / settings change, even with the adapter off
        val last = HashMap<String, String>(); val lastT = HashMap<String, Long>(); var lastLoc = ""; var lastLocT = 0L
        while (true) {
            try {
                val on = Prefs.mqttOn && Prefs.mqttHost.isNotBlank()
                if (reconnect) settle = true
                val active = ObdManager.state == ObdManager.State.CONNECTED
                // Power saving: with the adapter off there is nothing new to send, so no open socket, no keep-alive pings, no work
                if (on && !active && c == null && !settle) { status = "Idle – connects when the adapter connects"; sleepMs(30_000); continue }
                if (reconnect || !on) {
                    reconnect = false
                    if (c != null) { try { c.publish(base() + "/availability", "offline", true) } catch (_: Exception) {}; c.close(true); c = null }
                    if (!on) { status = if (Prefs.mqttOn) "Enter the broker address" else "Off"; sleepMs(2000); continue }
                }
                if (c == null) {
                    status = "Connecting to ${Prefs.mqttHost}…"
                    val n = newClient(); val err = n.connect()
                    if (err != null) { status = "Error: $err – retrying"; sleepMs(backoff); backoff = minOf(backoff * 2, 60_000); continue }
                    try { n.subscribe(base() + "/set") } catch (_: Exception) {}
                    c = n; backoff = 3000; last.clear(); lastT.clear(); discVid = -1; lastLoc = ""; sigs.clear(); tripsSig = ""; extraAt = 0L
                }
                val cl: MqttClient = c
                if (discVid != ObdManager.vehicle.id || resend) {
                    resend = false; discovery(cl); discVid = ObdManager.vehicle.id; cl.publish(base() + "/availability", "online", true)
                }
                val now = System.currentTimeMillis(); val b = base()
                history(cl, now, last.isEmpty()); extras(cl, now)
                if (now - pidsAt >= 3000) { pidsAt = now; putIfChanged(cl, "$b/pids", pidsJson(), false) }
                for ((k, v) in snapshot()) {
                    if (last[k] != v || now - (lastT[k] ?: 0L) > 60_000) { cl.publish("$b/$k", v, false); last[k] = v; lastT[k] = now; sent++ }
                }
                Gps.last?.let { l ->
                    if (now - l.time < 120_000) {
                        val js = JSONObject().put("latitude", l.latitude).put("longitude", l.longitude).put("gps_accuracy", l.accuracy.toDouble())
                            .put("speed", (l.speed * 3.6).toInt()).put("t", now).put("parked", false).toString()
                        lastLocJs = js
                        val key = "%.4f,%.4f".format(l.latitude, l.longitude)
                        if (key != lastLoc || now - lastLocT > 60_000) { cl.publish("$b/location", js, true); lastLoc = key; lastLocT = now; sent++ }
                    }
                }
                lastOkT = now
                if (!active) {
                    // adapter gone: leave the final state (offline) on the broker, then close the connection and sleep
                    try {
                        cl.publish("$b/availability", "offline", true)
                        // leave the parking spot on the broker so the dashboard can show where the car is
                        if (lastLocJs.isNotEmpty()) cl.publish("$b/location", try { JSONObject(lastLocJs).put("parked", true).toString() } catch (_: Exception) { lastLocJs }, true)
                    } catch (_: Exception) {}
                    cl.close(true); c = null; settle = false
                    status = "Idle – connects when the adapter connects"; sleepMs(30_000); continue
                }
                if (now - cl.lastWrite > 30_000) cl.ping()
                cl.poll { _, p -> applyRemote(cl, p) }
                status = "Connected to ${Prefs.mqttHost}:${Prefs.mqttPort}"
            } catch (e: Exception) {
                status = "Disconnected: ${e.message ?: e.javaClass.simpleName} – reconnecting"
                try { c?.close() } catch (_: Exception) {}; c = null
                sleepMs(3000); continue
            }
            sleepMs(if (ObdManager.state == ObdManager.State.CONNECTED && !ObdManager.engineOn) 20_000L else Prefs.mqttSec.coerceIn(1, 60) * 1000L)
        }
    }
}
