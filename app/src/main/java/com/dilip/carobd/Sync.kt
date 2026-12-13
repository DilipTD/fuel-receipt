package com.dilip.carobd

import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.IOException
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketTimeoutException
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory

/**
 * Phone-to-phone sync (iPhone ⇄ Android) through an MQTT broker.
 * Every record (trip with its route, fill-up, service record, service item, car profile, odometer) is one retained, AES-GCM encrypted
 * message under a topic derived from the shared sync key, so the broker only ever sees scrambled data and the key itself never leaves the phone.
 * The iPhone app (Sync.swift) uses exactly the same topics and message format.
 */
object Sync {
    @Volatile var status = "Off"
    @Volatile var sent = 0
    @Volatile var got = 0
    @Volatile private var reconnect = false
    @Volatile private var dirty = true
    @Volatile private var applying = false
    private var th: Thread? = null
    private val lock = Object()
    private val stLock = Any()

    // ───────────── keys and encryption ─────────────

    fun norm(k: String) = k.filter { it.isLetterOrDigit() }.uppercase()
    fun pretty(k: String) = norm(k).chunked(4).joinToString("-")
    fun newKey(): String {
        val a = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"; val r = SecureRandom()
        return pretty((1..16).map { a[r.nextInt(a.length)] }.joinToString(""))
    }
    private fun sha(s: String) = MessageDigest.getInstance("SHA-256").digest(s.toByteArray()).joinToString("") { "%02x".format(it) }
    fun root(): String = "carobd-sync/" + sha(norm(Prefs.syncKey)).take(16)

    private var keyFor = ""; private var keyBytes: SecretKeySpec? = null
    private fun aes(): SecretKeySpec {
        val n = norm(Prefs.syncKey)
        if (n != keyFor || keyBytes == null) {
            val f = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
            keyBytes = SecretKeySpec(f.generateSecret(PBEKeySpec(n.toCharArray(), "carobd-sync-v1".toByteArray(), 10000, 256)).encoded, "AES"); keyFor = n
        }
        return keyBytes!!
    }
    private fun enc(plain: String): String {
        val iv = ByteArray(12).also { SecureRandom().nextBytes(it) }
        val c = Cipher.getInstance("AES/GCM/NoPadding"); c.init(Cipher.ENCRYPT_MODE, aes(), GCMParameterSpec(128, iv))
        return Base64.encodeToString(iv + c.doFinal(plain.toByteArray(Charsets.UTF_8)), Base64.NO_WRAP)
    }
    private fun dec(b64: String): String? = try {
        val all = Base64.decode(b64.trim(), Base64.DEFAULT)
        val c = Cipher.getInstance("AES/GCM/NoPadding"); c.init(Cipher.DECRYPT_MODE, aes(), GCMParameterSpec(128, all.copyOfRange(0, 12)))
        String(c.doFinal(all, 12, all.size - 12), Charsets.UTF_8)
    } catch (_: Exception) { null }

    // ───────────── what was already sent, and deletions ─────────────

    private fun slug(s: String) = s.lowercase().filter { it.isLetterOrDigit() }.take(16)
    fun tripKey(start: Long) = (start / 1000).toString()
    fun fuelKey(f: FuelLog) = "${f.t / 1000}-${Math.round(f.qty * 100)}-${if (f.gas) 1 else 0}"
    private fun recKey(r: MaintRecord) = "${r.t / 1000}-${slug(r.name)}"

    private fun pushedMap(): JSONObject = try { JSONObject(Prefs.syncPushed) } catch (_: Exception) { JSONObject() }
    private fun tombMap(): JSONObject = try { JSONObject(Prefs.syncTombs) } catch (_: Exception) { JSONObject() }
    private fun markPushed(k: String, sig: String = "") = synchronized(stLock) { Prefs.syncPushed = pushedMap().put(k, sig).toString() }
    private fun isPushed(k: String) = synchronized(stLock) { pushedMap().has(k) }
    private fun sigOf(k: String) = synchronized(stLock) { pushedMap().optString(k, "\u0000") }
    private fun isTombed(k: String) = synchronized(stLock) { tombMap().has(k) }

    /** Called when the user deletes a record here; announced to the other phone on the next round. */
    fun tomb(kind: String, key: String) {
        if (applying) return
        synchronized(stLock) {
            val k = "$kind/$key"; val p = pushedMap()
            if (!p.has(k)) return          // never sent anywhere, nothing to undo
            p.remove(k); Prefs.syncPushed = p.toString()
            Prefs.syncTombs = tombMap().put(k, 0).toString()   // 0 = still to announce
        }
        dirty = true; wake()
    }

    // ───────────── thread control ─────────────

    fun ensureStarted() { synchronized(lock) { if (th?.isAlive == true) return; th = Thread({ loop() }, "sync").apply { isDaemon = true; start() } } }
    /** Settings changed: reconnect. */
    fun apply() { reconnect = true; dirty = true; ensureStarted(); wake() }
    /** New data on this phone (a trip was saved…): send it soon. */
    fun kick() { dirty = true; wake() }
    /** Forget what was sent so every record is sent again (and ask the other phone to do the same). */
    fun resendAll() { Prefs.syncPushed = "{}"; reconnect = true; dirty = true; ensureStarted(); wake() }
    private fun wake() { synchronized(lock) { lock.notifyAll() } }
    private fun sleepMs(ms: Long) { synchronized(lock) { try { lock.wait(ms) } catch (_: InterruptedException) {} } }

    // ───────────── MQTT link (own small client, reads with a short timeout) ─────────────

    private class Link(val host: String, val port: Int, val tls: Boolean, val user: String, val pass: String, val id: String, val will: String) {
        private var sock: Socket? = null
        private var out: OutputStream? = null
        private var inp: DataInputStream? = null
        var lastWrite = 0L
        private fun str(b: ByteArrayOutputStream, s: String) { val d = s.toByteArray(Charsets.UTF_8); b.write(d.size shr 8); b.write(d.size and 255); b.write(d) }
        private fun remLen(n: Int): ByteArray { val o = ByteArrayOutputStream(); var x = n; do { var d = x % 128; x /= 128; if (x > 0) d = d or 128; o.write(d) } while (x > 0); return o.toByteArray() }

        fun connect(): String? {
            try {
                val s = Socket(); s.connect(InetSocketAddress(host, port), 8000); s.soTimeout = 10000; s.tcpNoDelay = true
                var use: Socket = s
                if (tls) {
                    val ss = (SSLSocketFactory.getDefault() as SSLSocketFactory).createSocket(s, host, port, true) as SSLSocket
                    ss.startHandshake()
                    if (!HttpsURLConnection.getDefaultHostnameVerifier().verify(host, ss.session)) { ss.close(); return "TLS certificate does not match the host name" }
                    use = ss
                }
                sock = use; out = use.getOutputStream(); inp = DataInputStream(use.getInputStream())
                val vh = ByteArrayOutputStream(); str(vh, "MQTT"); vh.write(4)
                var flags = 0x02 or 0x04 or 0x20
                if (user.isNotEmpty()) flags = flags or 0x80
                if (user.isNotEmpty() && pass.isNotEmpty()) flags = flags or 0x40
                vh.write(flags); vh.write(0); vh.write(60)
                str(vh, id); str(vh, will); str(vh, "offline")
                if (user.isNotEmpty()) str(vh, user)
                if (user.isNotEmpty() && pass.isNotEmpty()) str(vh, pass)
                val body = vh.toByteArray(); val o = out!!
                o.write(0x10); o.write(remLen(body.size)); o.write(body); o.flush()
                val h = ByteArray(4); inp!!.readFully(h)
                if (h[0].toInt() != 0x20) return "Not an MQTT broker"
                lastWrite = System.currentTimeMillis()
                return when (h[3].toInt()) { 0 -> null; 4 -> "Wrong user name or password"; 5 -> "Not authorised on the broker"; else -> "Broker refused (code ${h[3]})" }
            } catch (e: java.net.UnknownHostException) { close(); return "Unknown host \"$host\"" }
            catch (e: SocketTimeoutException) { close(); return "Timed out connecting to $host:$port" }
            catch (e: Exception) { close(); return e.message ?: e.javaClass.simpleName }
        }

        fun publish(topic: String, payload: String, retain: Boolean = true) {
            val b = ByteArrayOutputStream(); str(b, topic); b.write(payload.toByteArray(Charsets.UTF_8))
            val body = b.toByteArray(); val o = out ?: throw IOException("not connected")
            o.write(if (retain) 0x31 else 0x30); o.write(remLen(body.size)); o.write(body); o.flush(); lastWrite = System.currentTimeMillis()
        }
        fun subscribe(topic: String) {
            val b = ByteArrayOutputStream(); b.write(0); b.write(1); str(b, topic); b.write(0)
            val body = b.toByteArray(); val o = out ?: throw IOException("not connected")
            o.write(0x82); o.write(remLen(body.size)); o.write(body); o.flush(); lastWrite = System.currentTimeMillis()
        }
        fun ping() { val o = out ?: throw IOException("not connected"); o.write(0xC0); o.write(0); o.flush(); lastWrite = System.currentTimeMillis() }

        /** Waits up to [waitMs] for one packet. null = nothing arrived; empty array = a packet that is not a message; else [topic, payload]. */
        fun read(waitMs: Int): Array<String>? {
            val s = sock ?: throw IOException("not connected"); val i = inp ?: throw IOException("not connected")
            s.soTimeout = waitMs
            val t = try { i.read() } catch (_: SocketTimeoutException) { return null }
            if (t < 0) throw IOException("Connection closed by the broker")
            s.soTimeout = 20000
            var len = 0; var mul = 1; var d: Int
            do { d = i.readUnsignedByte(); len += (d and 127) * mul; mul *= 128 } while (d and 128 != 0)
            val body = ByteArray(len); i.readFully(body)
            if (t shr 4 != 3 || len < 2) return arrayOf()
            val tl = (body[0].toInt() and 255) * 256 + (body[1].toInt() and 255)
            if (2 + tl > len) return arrayOf()
            val topic = String(body, 2, tl, Charsets.UTF_8)
            val ps = 2 + tl + (if ((t shr 1) and 3 > 0) 2 else 0)
            return if (ps <= len) arrayOf(topic, String(body, ps, len - ps, Charsets.UTF_8)) else arrayOf()
        }

        fun close() { try { sock?.close() } catch (_: Exception) {}; sock = null; out = null; inp = null }
    }

    // ───────────── building messages ─────────────

    private fun env(u: Long, del: Boolean, d: JSONObject?): String =
        enc(JSONObject().put("u", u).put("from", Prefs.syncDev).put("del", del).apply { if (d != null) put("d", d) }.toString())

    private fun r5(v: Double) = Math.round(v * 100000.0) / 100000.0

    private fun trackJson(tripId: Long): JSONArray {
        val tr = Db.track(tripId).filter { it.lat != null && it.lon != null }
        val n = tr.size; val step = maxOf(1, Math.ceil(n / 300.0).toInt()); val a = JSONArray()
        fun add(p: TrackPoint) = a.put(JSONArray().put(p.t).put(r5(p.lat!!)).put(r5(p.lon!!)).put(Math.round(p.speed * 10) / 10.0).put(Math.round(p.rpm))
            .put(p.pids?.get(TrackKeys.ALT) ?: JSONObject.NULL).put(p.gpsSpeed ?: JSONObject.NULL))
        var i = 0
        while (i < n) { add(tr[i]); i += step }
        if (n > 0 && (n - 1) % step != 0) add(tr[n - 1])
        return a
    }

    private fun tripPayload(t: Trip): JSONObject {
        val d = JSONObject(t.toJson()); d.remove("photo"); d.remove("segs"); d.remove("imp"); d.put("start", t.start)
        if (System.currentTimeMillis() - t.start < 120L * 86_400_000L) d.put("trk", trackJson(t.id))
        return d
    }

    private fun vehSig(v: Vehicle) = "%.2f|%.2f|%.3f|%.2f|%d".format(java.util.Locale.US, v.tankL, v.fuelPrice, v.fuelCorr, v.ratedKmpl, v.speedLimit) + "|" + v.name + "|" + v.dispL

    /** Sends everything that is new on this phone, and the deletions. */
    private fun pushAll(cl: Link, topic: String) {
        val v = ObdManager.vehicle; val vid = v.id; val now = System.currentTimeMillis()
        val pm = synchronized(stLock) { pushedMap() }; val tm0 = synchronized(stLock) { tombMap() }   // read once: they are looked up hundreds of times
        fun isPushed(k: String) = pm.has(k)
        fun isTombed(k: String) = tm0.has(k)
        fun sigOf(k: String) = pm.optString(k, "\u0000")
        fun send(kind: String, key: String, d: JSONObject, sig: String = "") {
            cl.publish("$topic/$kind/$key", env(now, false, d)); markPushed("$kind/$key", sig); pm.put("$kind/$key", sig); sent++
        }
        for (t in Db.trips(vid, 0, 300)) {
            if (t.end <= 0L) continue
            val k = "trip/${tripKey(t.start)}"; if (isPushed(k) || isTombed(k)) continue
            send("trip", tripKey(t.start), tripPayload(t))
        }
        for (f in Db.fuelLogsAll(vid)) {
            val k = "fuel/${fuelKey(f)}"; if (isPushed(k) || isTombed(k)) continue
            send("fuel", fuelKey(f), JSONObject().put("t", f.t).put("odo", f.odo).put("qty", f.qty).put("cost", f.cost).put("full", f.full)
                .put("note", f.note).put("station", f.station).put("gas", f.gas).apply { f.lat?.let { put("lat", it) }; f.lon?.let { put("lon", it) } })
        }
        for (r in Db.records(vid)) {
            val k = "rec/${recKey(r)}"; if (isPushed(k) || isTombed(k)) continue
            send("rec", recKey(r), JSONObject().put("name", r.name).put("t", r.t).put("odo", r.odo).put("cost", r.cost).put("note", r.note))
        }
        for (m in Db.maintItems(vid)) {
            val sig = "${m.intervalKm}|${m.intervalDays}|${m.lastKm}|${m.lastT}"; val key = slug(m.name)
            if (key.isEmpty() || sigOf("maint/$key") == sig) continue
            send("maint", key, JSONObject().put("name", m.name).put("ikm", m.intervalKm).put("idays", m.intervalDays).put("lkm", m.lastKm).put("lt", m.lastT), sig)
        }
        val vs = vehSig(v)
        if (sigOf("veh/p") != vs) { send("veh", "p", JSONObject().put("tank", v.tankL).put("price", v.fuelPrice).put("corr", v.fuelCorr).put("rated", v.ratedKmpl).put("spd", v.speedLimit).put("name", v.name).put("disp", v.dispL).put("fuel", v.fuel), vs); Prefs.syncVehU = now }
        val os = Math.round(v.odoKm).toString()
        if (sigOf("odo/o") != os && v.odoKm > 0) send("odo", "o", JSONObject().put("odo", v.odoKm), os)
        // deletions
        val tm = synchronized(stLock) { tombMap() }
        for (k in tm.keys().asSequence().toList()) {
            if (tm.optInt(k, 1) != 0) continue
            cl.publish("$topic/$k", env(now, true, null)); sent++
            synchronized(stLock) { Prefs.syncTombs = tombMap().put(k, 1).toString() }
        }
    }

    // ───────────── receiving ─────────────

    private fun handle(topic: String, payload: String, root: String) {
        val rel = topic.removePrefix("$root/"); if (rel == topic) return
        val kind = rel.substringBefore('/'); val key = rel.substringAfter('/', "")
        if (kind == "_hello") {                                   // a fresh phone asks for everything again
            if (key != Prefs.syncDev) { Prefs.syncPushed = "{}"; dirty = true; wake() }
            return
        }
        if (kind.startsWith("_") || key.isEmpty()) return
        val j = try { JSONObject(dec(payload) ?: return) } catch (_: Exception) { return }
        if (j.optString("from") == Prefs.syncDev) return
        got++
        applying = true
        try {
            if (j.optBoolean("del")) applyDelete(kind, key) else applyRecord(kind, key, j.optJSONObject("d") ?: return, j.optLong("u"))
        } catch (_: Exception) {
        } finally { applying = false }
    }

    private fun applyDelete(kind: String, key: String) {
        val vid = ObdManager.vehicle.id; val k = "$kind/$key"
        when (kind) {
            "trip" -> Db.tripAt(vid, (key.toLongOrNull() ?: return) * 1000)?.let { Db.deleteTrip(it.id) }
            "fuel" -> Db.fuelLogsAll(vid).firstOrNull { fuelKey(it) == key }?.let { Db.deleteFuel(it.id) }
            "rec" -> Db.records(vid).firstOrNull { recKey(it) == key }?.let { Db.deleteRecord(it.id) }
            else -> return
        }
        synchronized(stLock) {
            val p = pushedMap(); p.remove(k); Prefs.syncPushed = p.toString()
            Prefs.syncTombs = tombMap().put(k, 1).toString()   // 1 = already known everywhere
        }
        try { TripMetrics.clear() } catch (_: Throwable) {}
    }

    private fun applyRecord(kind: String, key: String, d: JSONObject, u: Long) {
        val v = ObdManager.vehicle; val vid = v.id; val k = "$kind/$key"
        when (kind) {
            "trip" -> {
                if (isTombed(k)) return
                val start = d.optLong("start", key.toLongOrNull()?.times(1000) ?: return)
                if (Db.tripAt(vid, start) == null) {
                    val t = Trip(start, vid); t.loadJson(d.toString()); if (t.end <= 0L) return
                    Db.insertTrip(t)
                    d.optJSONArray("trk")?.let { a ->
                        for (i in 0 until a.length()) {
                            val p = a.optJSONArray(i) ?: continue
                            val alt = if (p.isNull(5)) null else p.optDouble(5); val gps = if (p.isNull(6)) null else p.optDouble(6)
                            Db.insertTrack(t.id, TrackPoint(p.optLong(0), p.optDouble(1), p.optDouble(2), p.optDouble(3), p.optDouble(4), gps, alt?.let { mapOf(TrackKeys.ALT to it) }))
                        }
                    }
                    try { TripMetrics.clear() } catch (_: Throwable) {}
                }
                markPushed(k)
            }
            "fuel" -> {
                if (isTombed(k)) return
                val f = FuelLog(0, vid, d.optLong("t"), d.optDouble("odo"), d.optDouble("qty"), d.optDouble("cost"), d.optBoolean("full", true), d.optString("note"),
                    d.optString("station"), if (d.has("lat")) d.optDouble("lat") else null, if (d.has("lon")) d.optDouble("lon") else null, "", d.optBoolean("gas"))
                if (Db.fuelLogsAll(vid).none { fuelKey(it) == key }) Db.saveFuel(f)
                markPushed(k)
            }
            "rec" -> {
                if (isTombed(k)) return
                val r = MaintRecord(0, vid, 0, d.optString("name"), d.optLong("t"), d.optDouble("odo"), d.optDouble("cost"), d.optString("note"))
                if (Db.records(vid).none { recKey(it) == key }) {
                    r.itemId = Db.maintItems(vid).firstOrNull { slug(it.name) == slug(r.name) }?.id ?: 0L
                    Db.insertRecord(r)
                }
                markPushed(k)
            }
            "maint" -> {
                val lt = d.optLong("lt"); val cur = Db.maintItems(vid).firstOrNull { slug(it.name) == key }
                val m = cur ?: MaintItem(0, vid, d.optString("name"), 0.0, 0, 0.0, 0L, true)
                if (cur == null || lt > cur.lastT) {
                    m.intervalKm = d.optDouble("ikm"); m.intervalDays = d.optInt("idays"); m.lastKm = d.optDouble("lkm"); m.lastT = lt; Db.saveMaint(m)
                }
                markPushed(k, "${m.intervalKm}|${m.intervalDays}|${m.lastKm}|${m.lastT}")
            }
            "veh" -> {
                if (u > Prefs.syncVehU) {
                    v.tankL = d.optDouble("tank", v.tankL); v.fuelPrice = d.optDouble("price", v.fuelPrice); v.fuelCorr = d.optDouble("corr", v.fuelCorr)
                    v.ratedKmpl = d.optDouble("rated", v.ratedKmpl); v.speedLimit = d.optInt("spd", v.speedLimit)
                    if (d.optString("name").isNotBlank()) v.name = d.optString("name"); if (d.has("disp")) v.dispL = d.optDouble("disp", v.dispL)
                    Db.saveVehicle(v); Prefs.syncVehU = u
                }
                markPushed(k, vehSig(v))
            }
            "odo" -> {
                val o = d.optDouble("odo")
                if (o > v.odoKm) { v.odoKm = o; Db.saveVehicle(v) }
                markPushed(k, Math.round(v.odoKm).toString())
            }
        }
    }

    // ───────────── the loop ─────────────

    private fun loop() {
        var c: Link? = null; var backoff = 3000L; var opened = 0L; var lastScan = 0L; var topic = ""
        while (true) {
            try {
                val on = Prefs.syncOn && norm(Prefs.syncKey).length >= 8 && Prefs.syncHost.isNotBlank()
                if (reconnect || !on) {
                    reconnect = false
                    c?.close(); c = null
                    if (!on) { status = if (Prefs.syncOn) "Enter the sync key" else "Off"; sleepMs(2500); continue }
                }
                if (c == null) {
                    status = "Connecting to ${Prefs.syncHost}…"
                    topic = root()
                    val n = Link(Prefs.syncHost.trim(), Prefs.syncPort, Prefs.syncTls, Prefs.syncUser, Prefs.syncPass, "carobd-sync-" + Prefs.syncDev, "$topic/_will/" + Prefs.syncDev)
                    val err = n.connect()
                    if (err != null) { status = "Error: $err – retrying"; sleepMs(backoff); backoff = minOf(backoff * 2, 60_000); continue }
                    n.subscribe("$topic/#")
                    if (pushedMap().length() == 0) try { n.publish("$topic/_hello/" + Prefs.syncDev, "1", false) } catch (_: Exception) {}   // fresh install: ask the other phone to resend
                    c = n; backoff = 3000; opened = System.currentTimeMillis(); dirty = true
                    status = "Connected – reading what the other phone sent…"
                }
                val cl: Link = c
                var n = 0
                while (n < 400) {
                    val m = cl.read(if (n == 0) 800 else 50) ?: break
                    if (m.size == 2) handle(m[0], m[1], topic)
                    n++
                }
                val now = System.currentTimeMillis()
                // wait a moment after connecting so the other phone's data is read first (no double sends)
                if (now - opened > 3500 && (dirty || now - lastScan > 20_000)) {
                    dirty = false; lastScan = now
                    pushAll(cl, topic)
                    Prefs.syncLastT = now
                }
                if (now - cl.lastWrite > 30_000) cl.ping()
                status = "Connected to ${Prefs.syncHost} · sent $sent · received $got"
            } catch (e: Exception) {
                status = "Disconnected: ${e.message ?: e.javaClass.simpleName} – reconnecting"
                try { c?.close() } catch (_: Exception) {}; c = null
                sleepMs(4000)
            }
        }
    }
}
