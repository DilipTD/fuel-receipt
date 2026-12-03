package com.dilip.carobd

/**
 * Tata (Nexon) readings that are not standard OBD: UDS service 22 on the engine unit (7E0) and the body unit (756).
 * Only values checked against a scan-tool capture are included (e.g. 0x83 = 13.1 V, 0x4B = 75 %, 0x59 × 0.75 = 66.75 %).
 */
object TataPids {
    class T(val id: Int, val header: String, val did: Int, val name: String, val unit: String, val decimals: Int, val scale: Double, val text: ((Double) -> String)? = null)

    private const val BASE = 0x10000
    val list = listOf(
        T(BASE + 1, "7E0", 0x1258, "Battery supply voltage (Tata)", "V", 1, 0.1),
        T(BASE + 2, "7E0", 0x12CE, "Battery state of charge (Tata)", "%", 0, 1.0),
        T(BASE + 3, "7E0", 0x12D1, "Battery state of health (Tata)", "%", 0, 1.0),
        T(BASE + 4, "7E0", 0x10C8, "Engine load (Tata)", "%", 2, 0.75),
        T(BASE + 5, "7E0", 0x1259, "Vehicle speed (Tata)", "km/h", 0, 1.0),
        T(BASE + 6, "7E0", 0x1263, "Current gear (Tata)", "", 0, 1.0),
        T(BASE + 7, "756", 0xA00D, "Parking brake (Tata)", "", 0, 1.0) { v -> if (v > 0.5) "Applied" else "Released" }
    )
    val ids: Set<Int> = list.map { it.id }.toSet()
    val defs: List<PidDef> = list.map { t -> PidDef(t.id, t.name, t.unit, t.decimals, { it[0] * t.scale }, t.text?.let { f -> { d: IntArray -> f(d[0] * t.scale) } }) }
    fun applies(make: String) = make.contains("tata", ignoreCase = true)

    private var next = 0
    /** Reads the next reading in turn (one per call, so the main loop stays fast). Returns id to value, or null. */
    fun readNext(e: Elm327): Pair<Int, Double>? {
        val t = list[next % list.size]; next++
        return try {
            val rs = e.request("22%04X".format(t.did), t.header, timeout = 1200)
            val r = rs.firstOrNull { it.data.size >= 4 && it.data[0] == 0x62 && it.data[1] == (t.did shr 8) && it.data[2] == (t.did and 0xFF) }
            r?.let { t.id to it.data[3] * t.scale }
        } catch (_: Exception) { null } finally { try { e.setHeader(null) } catch (_: Exception) {} }
    }
}
