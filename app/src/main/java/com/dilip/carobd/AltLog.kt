package com.dilip.carobd

/** Records voltage, engine speed and load while the engine runs, and judges the charging circuit (battery, alternator, regulator, belt, wiring). */
object AltLog {
    class S(val t: Long, val v: Double, val rpm: Double, val load: Double, val ecuV: Double? = null, val temp: Double? = null, val soc: Double? = null)
    private val list = ArrayList<S>()
    private var lastT = 0L

    @Synchronized fun clear() { list.clear(); lastT = 0L }
    @Synchronized fun samples(): List<S> = list.toList()

    /** Called from the live loop; keeps one sample every 2 s for about 20 minutes. */
    @Synchronized fun sample() {
        val now = System.currentTimeMillis()
        if (now - lastT < 2000) return
        val v = ObdManager.batteryV ?: ObdManager.values[0x42] ?: return
        val rpm = ObdManager.values[0x0C] ?: return
        lastT = now
        list.add(S(now, v, rpm, ObdManager.values[0x04] ?: 0.0, ObdManager.values[0x42], ObdManager.values[0x46] ?: ObdManager.values[0x0F], ObdManager.values[0x10002]))
        while (list.size > 600) list.removeAt(0)
    }

    class Finding(val level: Int, val title: String, val text: String)   // 0 good, 1 warn, 2 bad
    class Result(val n: Int, val avg: Double, val min: Double, val max: Double, val sd: Double,
                 val idle: Double?, val cruise: Double?, val loadAvg: Double?, val lowShare: Double, val findings: List<Finding>,
                 val score: Int = 100, val bins: List<Pair<String, Double?>> = emptyList(), val chargeShare: Double = 0.0, val dips: Int = 0,
                 val wiring: Double? = null, val expected: Double? = null, val socDelta: Double? = null)

    /** Judges samples taken with the engine running (more than 450 rpm). Null until there are enough of them. */
    fun analyze(all: List<S> = samples(), maxV: Double = Prefs.chargeMaxV): Result? {
        val run = all.filter { it.rpm > 450 }
        if (run.size < 5) return null
        val vs = run.map { it.v }
        val avg = vs.average(); val mn = vs.min(); val mx = vs.max()
        val sd = Math.sqrt(vs.map { (it - avg) * (it - avg) }.average())
        val idle = run.filter { it.rpm < 1100 }.map { it.v }.takeIf { it.size >= 3 }?.average()
        val cruise = run.filter { it.rpm > 1800 }.map { it.v }.takeIf { it.size >= 3 }?.average()
        val heavy = run.filter { it.load > 60 }.map { it.v }.takeIf { it.size >= 3 }?.average()
        val low = run.count { it.v < 13.0 } * 100.0 / run.size
        val f = ArrayList<Finding>()
        when {
            avg > maxV -> f += Finding(2, "Over-voltage", "Average %.2f V is above %.1f V. The regulator may be faulty; this can damage the battery and electronics.".format(avg, maxV))
            avg < 12.8 -> f += Finding(2, "Not charging", "Average %.2f V with the engine running. The alternator, its belt, the fuse or the wiring may have failed.".format(avg))
            avg < 13.3 -> f += Finding(1, "Weak charging", "Average %.2f V is low. Check the belt, the alternator output and the battery terminals. Cars with a smart alternator may lower the voltage on purpose when the battery is full.".format(avg))
            else -> f += Finding(0, "Charging level normal", "Average %.2f V while running (%.2f–%.2f V).".format(avg, mn, mx))
        }
        if (idle != null && cruise != null && cruise - idle > 0.6 && idle < 13.2)
            f += Finding(1, "Low output at idle", "%.2f V at idle but %.2f V when revved. A slipping belt or a tired alternator often does this.".format(idle, cruise))
        if (sd > 0.45) f += Finding(1, "Unstable voltage", "The voltage moves by ±%.2f V. A loose connection, bad earth or worn brushes can cause this. A smart alternator also varies it, so compare with a drive at steady speed.".format(sd))
        else f += Finding(0, "Steady voltage", "Voltage varies only ±%.2f V.".format(sd))
        if (heavy != null && heavy < 12.9) f += Finding(1, "Sags under load", "%.2f V when the engine load is high. The alternator may not keep up with the electrical load.".format(heavy))
        if (low > 25) f += Finding(1, "Often below 13 V", "%.0f %% of the readings were below 13.0 V.".format(low))
        // advanced: voltage by engine speed, charge/float time share, sudden dips, wiring drop, temperature, charge level trend
        fun bin(lo: Double, hi: Double) = run.filter { it.rpm >= lo && it.rpm < hi }.map { it.v }.takeIf { it.size >= 2 }?.average()
        val bins = listOf("Idle (<1100)" to bin(450.0, 1100.0), "1100–1800" to bin(1100.0, 1800.0), "1800–2600" to bin(1800.0, 2600.0), "Above 2600" to bin(2600.0, 99999.0))
        val charge = run.count { it.v >= 13.6 } * 100.0 / run.size
        var dips = 0
        for (i in 1 until run.size) if (run[i - 1].v - run[i].v > 0.5) dips++
        val wiring = run.filter { it.ecuV != null }.map { it.v - it.ecuV!! }.takeIf { it.size >= 5 }?.average()
        val temp = run.mapNotNull { it.temp }.takeIf { it.size >= 5 }?.average()
        val expected = temp?.let { 14.4 - 0.018 * (it - 25.0) }
        val socs = run.mapNotNull { it.soc }
        val socDelta = if (socs.size >= 10) socs.last() - socs.first() else null
        if (dips >= 3) f += Finding(1, "Sudden voltage dips", "$dips drops of more than 0.5 V within a few seconds. Switching loads (fans, lights, wipers) or a poor connection can cause this.")
        if (wiring != null && Math.abs(wiring) > 0.35) f += Finding(1, "Voltage difference in the wiring", "The adapter and the engine unit disagree by %.2f V. Check the battery terminals, the earth strap and the OBD socket.".format(wiring))
        if (expected != null) f += if (avg < expected - 0.8) Finding(1, "Below expected for the temperature", "At about %.0f °C a lead-acid battery usually charges at ≈ %.1f V; you see %.2f V.".format(temp, expected, avg))
            else Finding(0, "Matches the temperature", "Expected ≈ %.1f V at about %.0f °C (lead-acid); you see %.2f V.".format(expected, temp, avg))
        if (socDelta != null) f += if (socDelta <= -2 && avg >= 13.3) Finding(1, "Charge level falling while charging", "The battery's charge level dropped %.0f points although the voltage is %.2f V. The loads may exceed the alternator output.".format(-socDelta, avg))
            else if (socDelta >= 1) Finding(0, "Battery is charging up", "Charge level rose %.0f points during this drive.".format(socDelta))
            else Finding(0, "Charge level steady", "Charge level changed by %.0f points.".format(socDelta))
        var score = 100
        for (x in f) score -= when (x.level) { 2 -> 35; 1 -> 15; else -> 0 }
        return Result(run.size, avg, mn, mx, sd, idle, cruise, heavy, low, f, score.coerceIn(0, 100), bins, charge, dips, wiring, expected, socDelta)
    }
}
