package com.dilip.carobd

/**
 * Many cars do not report the standard odometer (Mode 01 PID A6). This looks for it in the car's other control units:
 * it reads every data identifier (UDS service 22) in a few common ranges and keeps the ones whose value equals the
 * odometer reading the driver types in from the dashboard. The match is then read live while driving.
 */
object OdoSrc {
    /** One place the odometer can be read from: control-unit address, data identifier, byte offset, length, scale. */
    class Src(val header: String, val did: Int, val off: Int, val len: Int, val scale: Double, val little: Boolean) {
        fun encode() = "$header|${"%04X".format(did)}|$off|$len|$scale|${if (little) 1 else 0}"
        override fun toString() = "$header · DID ${"%04X".format(did)} · byte $off · $len bytes · ×$scale"
    }

    @Volatile var cancel = false

    fun decode(s: String): Src? = try {
        val p = s.split("|")
        Src(p[0], p[1].toInt(16), p[2].toInt(), p[3].toInt(), p[4].toDouble(), p[5] == "1")
    } catch (_: Exception) { null }

    /** Known odometer locations by make. Tata (Nexon): body unit 0x756, data identifier A001, three bytes, whole km (e.g. 00 40 61 = 16481 km). */
    val TATA = Src("756", 0xA001, 0, 3, 1.0, false)
    fun preset(make: String): Src? = if (make.contains("tata", ignoreCase = true)) TATA else null

    /** The source saved for the vehicle, else the built-in one for its make (Tata only). */
    fun get(vid: Long): Src? {
        Prefs.odoSource(vid).takeIf { it.isNotEmpty() }?.let { decode(it) }?.let { return it }
        val v = ObdManager.vehicle
        return if (v.id == vid) preset(v.make) else null
    }
    fun set(vid: Long, s: Src?) = Prefs.setOdoSource(vid, s?.encode() ?: "")

    /** The data bytes that follow a positive answer for [did], or null. */
    private fun payload(rs: List<EcuResponse>, did: Int): IntArray? {
        val r = rs.firstOrNull { it.data.size >= 4 && it.data[0] == 0x62 && it.data[1] == (did shr 8) && it.data[2] == (did and 0xFF) } ?: return null
        return r.data.copyOfRange(3, r.data.size)
    }

    fun value(p: IntArray, s: Src): Double? {
        if (p.size < s.off + s.len) return null
        var raw = 0L
        if (s.little) for (k in s.len - 1 downTo 0) raw = (raw shl 8) + p[s.off + k] else for (k in 0 until s.len) raw = (raw shl 8) + p[s.off + k]
        return raw * s.scale
    }

    /** Reads the chosen source once. */
    fun read(e: Elm327, s: Src): Double? {
        return try {
            val rs = e.request("22%04X".format(s.did), s.header, timeout = 1500)
            payload(rs, s.did)?.let { value(it, s) }
        } catch (_: Exception) { null } finally { try { e.setHeader(null) } catch (_: Exception) {} }
    }

    private val HEADERS = listOf("7E0", "7E1", "7E2", "7E3", "7E4", "7E5", "7B0", "7C0", "7D0", "7A0", "720", "726", "714", "743", "746", "760", "703", "702", "706", "710")
    private val RANGES = listOf(0xF100..0xF1FF, 0x0100..0x02FF, 0x2000..0x20FF)

    /** Searches for [target] km. Returns a report; a single clear match is saved for the vehicle. */
    fun find(e: Elm327, target: Double, vid: Long, progress: (String) -> Unit): String {
        cancel = false
        val sb = StringBuilder()
        if (target < 10) return "Type the odometer reading from the dashboard (at least 10 km)."
        progress("Trying the standard odometer…")
        try {
            e.pid01(0xA6)?.let { d ->
                Pids.byId[0xA6]?.decode?.invoke(d)?.let { v ->
                    if (v > 0) {
                        ObdManager.vehicle.odoKm = v; Db.saveVehicle(ObdManager.vehicle)
                        set(vid, null)
                        return "The car reports its odometer in the standard way: %.1f km. It is now read live.".format(v)
                    }
                }
            }
        } catch (_: Exception) {}
        preset(ObdManager.vehicle.make)?.let { p ->
            progress("Trying the built-in ${ObdManager.vehicle.make} odometer…")
            read(e, p)?.takeIf { it > 0 }?.let { v ->
                set(vid, p); ObdManager.vehicle.odoKm = v; Db.saveVehicle(ObdManager.vehicle)
                return "Found the ${ObdManager.vehicle.make} odometer: $p = %.0f km. It is read live from now on.".format(v)
            }
        }
        if (!e.isCan) return "The standard odometer is not reported and this connection is not CAN, so no other control unit can be searched."
        val found = ArrayList<Pair<Src, Double>>()
        var alive = 0
        loop@ for ((hi, h) in HEADERS.withIndex()) {
            if (cancel) break
            progress("Looking for control unit $h (${hi + 1}/${HEADERS.size})…")
            val probe = try { e.request("22F190", h, timeout = 800) } catch (_: Exception) { emptyList() }
            if (probe.isEmpty()) continue
            alive++
            for (range in RANGES) for (did in range) {
                if (cancel) break@loop
                if (did % 16 == 0) progress("Control unit $h · data %04X · ${found.size} match(es)".format(did))
                val rs = try { e.request("22%04X".format(did), h, timeout = 700) } catch (_: Exception) { continue }
                val p = payload(rs, did) ?: continue
                for (len in 2..4) for (off in 0..(p.size - len)) for (le in listOf(false, true)) for (sc in listOf(1.0, 0.1, 0.01)) {
                    val s = Src(h, did, off, len, sc, le)
                    val v = value(p, s) ?: continue
                    if (Math.abs(v - target) <= 1.5 && p.size - off >= len) found.add(s to v)
                }
            }
        }
        try { e.setHeader(null) } catch (_: Exception) {}
        sb.append("Searched $alive control unit(s) that answered.\n")
        if (cancel) sb.append("Stopped early.\n")
        // prefer the plain 3-byte / 4-byte whole-km or 0.1 km readings
        val best = found.sortedWith(compareBy({ Math.abs(it.second - target) }, { if (it.first.scale == 1.0) 0 else 1 }, { Math.abs(it.first.len - 3) })).firstOrNull()
        if (best == null) {
            sb.append("No data value equal to $target km was found. The odometer may live in a unit this search does not reach; you can still type it in the vehicle page and the app adds trip distance.")
            return sb.toString()
        }
        set(vid, best.first)
        ObdManager.vehicle.odoKm = best.second; Db.saveVehicle(ObdManager.vehicle)
        sb.append("Found: ${best.first} = %.1f km.\nSaved for this vehicle. It is read live from now on.".format(best.second))
        if (found.size > 1) sb.append("\n(${found.size} matching places; the clearest one was used. Drive a little and check the odometer follows the dashboard.)")
        return sb.toString()
    }
}
