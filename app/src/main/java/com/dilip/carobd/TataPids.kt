package com.dilip.carobd

/**
 * Tata (Nexon) readings that are not standard OBD: UDS service 22 on the engine unit (7E0) and the body unit (756).
 * Only values checked against a scan-tool capture are included (e.g. 0x83 = 13.1 V, 0x4B = 75 %, 0x59 × 0.75 = 66.75 %).
 */
object TataPids {
    class T(val id: Int, val header: String, val did: Int, val name: String, val unit: String, val decimals: Int, val scale: Double, val text: ((Double) -> String)? = null)

    private const val BASE = 0x10000
    val list = listOf(
        T(BASE + 1, "7E0", 0x1258, "Battery supply voltage (ext.)", "V", 1, 0.1),
        T(BASE + 2, "7E0", 0x12CE, "Battery state of charge (ext.)", "%", 0, 1.0),
        T(BASE + 3, "7E0", 0x12D1, "Battery state of health (ext.)", "%", 0, 1.0),
        T(BASE + 4, "7E0", 0x10C8, "Engine load (ext.)", "%", 2, 0.75),
        T(BASE + 5, "7E0", 0x1259, "Vehicle speed (ext.)", "km/h", 0, 1.0),
        T(BASE + 6, "7E0", 0x1263, "Current gear (ext.)", "", 0, 1.0),
        T(BASE + 7, "756", 0xA00D, "Parking brake (ext.)", "", 0, 1.0) { v -> if (v > 0.5) "Applied" else "Released" }
    )
    val ids: Set<Int> = list.map { it.id }.toSet()
    val defs: List<PidDef> = list.map { t -> PidDef(t.id, t.name, t.unit, t.decimals, { it[0] * t.scale }, t.text?.let { f -> { d: IntArray -> f(d[0] * t.scale) } }) }
    fun applies(make: String) = make.contains("tata", ignoreCase = true)
    /** The vehicle is a Tata: by make, or by a model / name that says so (older vehicles may have no make saved). */
    fun applies(v: Vehicle) = listOf(v.make, v.model, v.name).any { it.contains("tata", true) || it.contains("nexon", true) }

    /** Readings from the scan-tool capture whose scale is not confirmed yet: shown as raw bytes on the Tata page, read only while that page or the Alternator page is open. */
    class R(val header: String, val did: Int, val name: String, val hint: String)
    val raw = listOf(
        R("7E0", 0x12D6, "Battery current", "capture: 51 A, bytes FF FF CC B8"),
        R("7E0", 0x12EA, "Alternator setpoint voltage", "capture: 10.6 V, byte 00"),
        R("7E0", 0x12EE, "Smart alternator PWM duty", "capture: 0 %, byte 5E"),
        R("7E0", 0x12DA, "Alternator voltage set by EMS", "capture: byte AC"),
        R("7E0", 0x12BD, "Engine speed", "capture: engine off, 00 00"),
        R("7E0", 0x12F4, "Auxiliary current", "capture: 12.36 A, bytes 00 C5"),
        R("7E0", 0x1003, "Throttle position", "capture: 7.06 %, byte 05"),
        R("7E0", 0x1066, "Fuel flow", "capture: 0 l/s"),
        R("7E0", 0x1274, "Main brake switch", "capture: byte 20"),
        R("756", 0xA009, "Coolant temperature", "capture: 83 °C, byte 52"),
        R("756", 0xA001, "Odometer", "capture: 16481 km, bytes 00 40 61")
    )
    /** Hex of the last answer for each raw reading, by DID. */
    val rawHex = java.util.concurrent.ConcurrentHashMap<Int, String>()
    @Volatile private var rawUntil = 0L
    /** A page that shows the raw readings calls this while it is on screen. */
    fun wantRaw() { rawUntil = System.currentTimeMillis() + 6000 }
    private var nextRaw = 0

    private var next = 0
    /** Reads the next reading in turn (one per call, so the main loop stays fast). Returns id to value, or null. */
    fun readNext(e: Elm327): Pair<Int, Double>? {
        if (System.currentTimeMillis() < rawUntil && next % 3 == 2) {
            val r = raw[nextRaw++ % raw.size]; next++
            try {
                val rs = e.request("22%04X".format(r.did), r.header, timeout = 1200)
                rs.firstOrNull { it.data.size >= 4 && it.data[0] == 0x62 && it.data[1] == (r.did shr 8) && it.data[2] == (r.did and 0xFF) }?.let {
                    rawHex[r.did] = it.data.drop(3).joinToString(" ") { b -> "%02X".format(b) }
                }
            } catch (_: Exception) {} finally { try { e.setHeader(null) } catch (_: Exception) {} }
            return null
        }
        val t = list[next % list.size]; next++
        return try {
            val rs = e.request("22%04X".format(t.did), t.header, timeout = 1200)
            val r = rs.firstOrNull { it.data.size >= 4 && it.data[0] == 0x62 && it.data[1] == (t.did shr 8) && it.data[2] == (t.did and 0xFF) }
            r?.let { t.id to it.data[3] * t.scale }
        } catch (_: Exception) { null } finally { try { e.setHeader(null) } catch (_: Exception) {} }
    }
}
