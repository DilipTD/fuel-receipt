package com.dilip.carobd

import java.util.Locale

/**
 * Keeps two vehicle settings up to date by itself while the car is used:
 *  - Fuel correction factor: after every new full-tank fill-up, compares the litres really put in (pump) with what the app measured on the trips
 *    in between, and moves the factor halfway towards the match (never more than 12 % per fill-up).
 *  - Volumetric efficiency: while driving warm on a car that reports mass air flow, works out the engine's real air intake from MAF / MAP / RPM / IAT
 *    and moves the stored value slowly towards the average.
 * Both can be switched off (Settings > Corrections). Every change is written to a short log.
 */
object AutoLearn {
    /** Learns the fuel factor from the newest full fill-up. Returns a message when the factor changed, else null. */
    fun onFill(vid: Long): String? {
        if (!Prefs.autoLearn) return null
        val v = Db.vehicle(vid) ?: return null
        if (v.isEv) return null
        val logs = Db.fuelLogs(vid).sortedBy { it.t }
        val fulls = logs.filter { it.full }
        if (fulls.size < 2) return null
        val l = fulls.last(); val p = fulls[fulls.size - 2]
        if (l.t <= Prefs.autoLearnT) return null                       // this fill-up was already used
        val between = logs.filter { it.t > p.t && it.t <= l.t }
        if (between.any { it.note.contains("[missed]") }) return null  // a fill-up is missing: the litres would not match
        val real = between.sumOf { it.qty }
        val trips = Db.trips(vid, p.t).filter { it.start in p.t until l.t }
        val appFuel = trips.sumOf { it.fuel }; val appKm = trips.sumOf { it.distanceKm }
        val odoKm = l.odo - p.odo
        if (real < 5.0 || appFuel < 1.0 || odoKm < 30.0) return null
        if (appKm / odoKm !in 0.85..1.15) return null                    // trips do not cover the driven distance: the result would be biased
        val old = v.fuelCorr
        val wanted = real / appFuel * old
        val nw = (old + 0.5 * (wanted - old)).coerceIn(old * 0.88, old * 1.12).coerceIn(0.5, 2.0)
        Prefs.autoLearnT = l.t
        if (kotlin.math.abs(nw / old - 1.0) < 0.005) return null
        v.fuelCorr = nw; Db.saveVehicle(v)
        if (ObdManager.vehicle.id == vid) ObdManager.reloadVehicle()
        val msg = "Fuel factor %.3f → %.3f (pump %.1f %s, app %.1f %s)".format(Locale.US, old, nw, real, v.spec.unit, appFuel, v.spec.unit)
        note(msg); return msg
    }

    private var veSum = 0.0; private var veN = 0; private var veT = 0L; private var veVid = -1L

    /**
     * One look at the engine: when MAF, MAP and RPM are available and the engine is warm and loaded steadily, adds a volumetric-efficiency sample.
     * After 300 samples the stored value moves 30 % towards their average.
     */
    fun feedVe(v: Vehicle, rpm: Double, mapKpa: Double?, iatC: Double?, mafGs: Double, coolantC: Double?, now: Long = System.currentTimeMillis()): Double? {
        if (!Prefs.autoLearn || v.isEv || mapKpa == null || v.dispL <= 0.2) return null
        if (now - veT < 1000) return null
        veT = now
        if (veVid != v.id) { veSum = 0.0; veN = 0; veVid = v.id }
        if (rpm !in 1200.0..4500.0 || mafGs < 1.0 || mapKpa < 30.0 || (coolantC != null && coolantC < 70.0)) return null
        val imap = rpm * mapKpa / ((iatC ?: 30.0) + 273.15) / 2.0
        val ve = mafGs * 8.314 * 60.0 / (imap * v.dispL * 28.97)
        if (ve !in 0.3..1.3) return null
        veSum += ve; veN++
        if (veN < 300) return null
        val avg = veSum / veN; veSum = 0.0; veN = 0
        val old = v.ve
        val nw = (old + 0.3 * (avg - old)).coerceIn(0.5, 1.1)
        if (kotlin.math.abs(nw - old) < 0.002) return null
        v.ve = nw; Db.saveVehicle(v)
        note("Volumetric efficiency %.3f → %.3f (measured %.3f)".format(Locale.US, old, nw, avg))
        return nw
    }

    private fun note(s: String) {
        val stamp = java.text.SimpleDateFormat("dd MMM HH:mm", Locale.US).format(java.util.Date())
        Prefs.autoLearnLog = (listOf("$stamp  $s") + Prefs.autoLearnLog.split("\n").filter { it.isNotBlank() }).take(8).joinToString("\n")
    }
}
