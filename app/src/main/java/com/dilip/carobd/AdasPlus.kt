package com.dilip.carobd

/**
 * Advanced driver warnings that combine the camera (signs, traffic lights), the road map ahead and the car's speed:
 * red light, stop / give-way / no-entry, curves, school and pedestrian zones, speed breakers, railway crossings, slippery road,
 * over-speed against the sign or map limit, and a break reminder. It also keeps the signs that stay in force
 * (no overtaking, heavy vehicles prohibited…) until an end sign or about 2 km / 5 minutes. WARNINGS ONLY – the driver stays in control.
 */
object AdasPlus {
    class Warn(val text: String, val level: Int, val say: String, val key: String)

    @Volatile var top: Warn? = null
    @Volatile var all: List<Warn> = emptyList()
    /** Sign ids (SignNet.KB) still in force, newest first. */
    @Volatile var rules: List<Int> = emptyList()
    @Volatile var ahead: List<Pair<RoadAssist.Hazard, Int>> = emptyList()
    @Volatile var drivingMin = 0
    /** Phone battery percent (set by the service; -1 unknown). */
    @Volatile var phoneBattery = -1
    private val ruleAt = LinkedHashMap<Int, Pair<Long, Double>>()   // id -> (time, odometer km)
    private var movingSince = 0L; private var stoppedSince = 0L; private var lastT = 0L; private var km = 0.0
    private val HOLD = setOf(9, 10, 15, 16)
    private val ENDS = mapOf(41 to setOf(9), 42 to setOf(10), 32 to setOf(9, 10), 6 to emptySet())

    fun reset() { try { Traffic.reset() } catch (_: Throwable) {}; top = null; all = emptyList(); rules = emptyList(); ahead = emptyList(); ruleAt.clear(); movingSince = 0; stoppedSince = 0; lastT = 0; km = 0.0 }

    private fun seen(id: Int, now: Long, withinMs: Long) = SignEngine.recent.any { it.id == id && now - it.t < withinMs }

    @Synchronized
    fun update(now: Long = System.currentTimeMillis(), spd: Double = RoadAssist.speedKmh) {
        if (!Prefs.adasPlus) { top = null; all = emptyList(); return }
        if (lastT > 0) km += spd / 3600.0 * ((now - lastT).coerceIn(0, 5000) / 1000.0)
        // driving time (resets after a 10-minute stop)
        if (spd > 5) { if (movingSince == 0L) movingSince = now; stoppedSince = 0 }
        else { if (stoppedSince == 0L) stoppedSince = now; if (now - stoppedSince > 10 * 60_000) movingSince = 0 }
        lastT = now
        drivingMin = if (movingSince > 0) ((now - movingSince) / 60_000).toInt() else 0

        // signs that stay in force
        for (s in SignEngine.recent) {
            if (now - s.t > 3000) continue
            if (s.id in HOLD) ruleAt[s.id] = now to km
            ENDS[s.id]?.forEach { ruleAt.remove(it) }
        }
        ruleAt.entries.removeAll { now - it.value.first > 5 * 60_000 && km - it.value.second > 2.0 }
        rules = ruleAt.keys.reversed().toList()

        ahead = try { RoadAssist.ahead().take(3) } catch (_: Throwable) { emptyList() }

        val w = ArrayList<Warn>()
        val limit = if (SignEngine.lastLimit > 0 && now - SignEngine.lastLimitAt < 20_000) SignEngine.lastLimit else RoadAssist.info?.limit
        if (Perception.light == 1 && spd > 25) w += Warn("RED LIGHT – STOP", 2, "Red light ahead. Stop.", "ap-red")
        if (seen(17, now, 6000)) w += Warn("NO ENTRY", 2, "No entry. Do not go in.", "ap-noentry")
        if (seen(14, now, 8000) && spd > 30) w += Warn("STOP SIGN – SLOW DOWN", 2, "Stop sign ahead. Slow down.", "ap-stop")
        if (limit != null && spd > limit + Prefs.speedMargin + 20) w += Warn("OVER SPEED: LIMIT $limit", 2, "Much too fast. Limit is $limit.", "ap-over2")
        else if (limit != null && spd > limit + Prefs.speedMargin && spd > 10) w += Warn("OVER SPEED: LIMIT $limit", 1, "Over the speed limit of $limit.", "ap-over")
        if (seen(13, now, 8000) && spd > 40) w += Warn("GIVE WAY AHEAD", 1, "Give way ahead.", "ap-giveway")
        val curveSign = listOf(19, 20, 21).any { seen(it, now, 10_000) }
        val mapCurve = ahead.firstOrNull { it.first.kind == "curve" && it.second < 300 }
        if (mapCurve != null && mapCurve.first.adv > 0 && spd > mapCurve.first.adv + 10) w += Warn("CURVE – EASE TO ${mapCurve.first.adv}", 1, "Sharp curve. Ease to ${mapCurve.first.adv}.", "ap-curve")
        else if ((curveSign || mapCurve != null) && spd > 50) w += Warn("CURVE AHEAD – SLOW DOWN", 1, "Curve ahead. Slow down.", "ap-curve")
        val school = seen(28, now, 15_000) || ahead.any { it.first.kind == "school" && it.second < 250 }
        if (school && spd > 30) w += Warn("SCHOOL ZONE – SLOW DOWN", 1, "School zone. Watch for children.", "ap-school")
        if (seen(27, now, 10_000) && spd > 40) w += Warn("PEDESTRIAN CROSSING", 1, "Pedestrian crossing ahead.", "ap-pedx")
        if (seen(40, now, 10_000) && spd > 40) w += Warn("ROUNDABOUT AHEAD", 1, "Roundabout ahead.", "ap-round")
        if ((seen(23, now, 15_000) || seen(30, now, 15_000)) && spd > 60) w += Warn("SLIPPERY ROAD", 1, "Slippery road. Slow down.", "ap-slip")
        val bump = seen(22, now, 10_000) || ahead.any { (it.first.kind == "bump" || it.first.kind == "pothole") && it.second < 150 }
        if (bump && spd > 30) { val bd = ahead.filter { it.first.kind == "bump" || it.first.kind == "pothole" }.minOfOrNull { it.second }; w += Warn("SPEED BREAKER AHEAD" + (if (bd != null) " · $bd m" else ""), if (bd != null && bd < 80 && spd > 40) 2 else 1, "Speed breaker ahead. Slow down.", "ap-bump") }
        if (ahead.any { it.first.kind == "rail" && it.second < 300 } && spd > 20) w += Warn("RAILWAY CROSSING AHEAD", 1, "Level crossing ahead.", "ap-rail")
        if (seen(25, now, 10_000) && spd > 40) w += Warn("ROAD WORKS AHEAD", 1, "Road works ahead.", "ap-work")
        if (9 in ruleAt && Adas.departing != 0) w += Warn("NO OVERTAKING ZONE", 1, "No overtaking here.", "ap-noover")
        // more map hazards ahead (banner + voice), each with its distance
        if (Prefs.alertMap && spd > 20) {
            val tbl = listOf(
                Triple("camera", "SPEED CAMERA", "Speed camera ahead."), Triple("hospital", "HOSPITAL ZONE – KEEP QUIET", "Hospital zone ahead."),
                Triple("toll", "TOLL PLAZA", "Toll plaza ahead."), Triple("tunnel", "TUNNEL – HEADLIGHTS ON", "Tunnel ahead. Headlights on."),
                Triple("hill", "STEEP HILL", "Steep hill ahead. Use a low gear."), Triple("junction", "DANGEROUS JUNCTION", "Dangerous junction ahead."),
                Triple("rocks", "FALLING ROCKS", "Falling rocks area ahead."), Triple("narrow", "ROAD NARROWS", "Road narrows ahead."),
                Triple("animal", "ANIMALS ON ROAD", "Animals on the road ahead."), Triple("flood", "WATERLOGGING", "Waterlogging ahead. Slow down."),
                Triple("work", "ROAD WORKS", "Road works ahead."), Triple("cross", "PEDESTRIAN CROSSING", "Pedestrian crossing ahead."),
                Triple("rumble", "RUMBLE STRIPS", "Rumble strips ahead."))
            for ((k, title, say) in tbl) {
                val h = ahead.firstOrNull { it.first.kind == k && it.second < 400 } ?: continue
                val camOver = k == "camera" && limit != null && spd > limit + Prefs.speedMargin
                w += Warn("$title · ${h.second} m", if (camOver) 2 else 1, if (camOver) "Speed camera ahead. Slow down to $limit." else say, "ap-m-$k")
            }
        }
        if (Prefs.alertTraffic) {
            try { Traffic.update(now, spd) } catch (_: Throwable) {}
            val sg = ahead.firstOrNull { it.first.kind == "signal" && it.second < 200 }
            if (sg != null && spd > 25) w += Warn("TRAFFIC SIGNAL AHEAD · ${sg.second} m", if (Perception.light == 1) 2 else 1, if (Perception.light == 1) "Traffic signal ahead is red. Stop." else "Traffic signal ahead. Be ready to stop.", "ap-signal")
            val j = Traffic.jamAhead
            if (j != null && spd > 8) w += Warn(if (j.closed) "ROAD CLOSED AHEAD · ${j.distM} m" else "TRAFFIC JAM AHEAD · ${j.distM} m · ${j.cur} km/h", if (j.distM < 800 && spd > 40) 2 else 1,
                if (j.closed) "Road closed ahead in ${j.distM} meters." else "Traffic jam ahead in ${j.distM} meters. Traffic is moving at ${j.cur}. Slow down.", "ap-jam")
            val tinc = Traffic.incidentAhead
            if (tinc != null && spd > 8) w += Warn("${tinc.kind.uppercase()} AHEAD · ${tinc.distM} m", if (tinc.severe && tinc.distM < 1000) 2 else 1,
                "${tinc.kind} ahead in ${tinc.distM} meters. ${if (tinc.text != tinc.kind) tinc.text + ". " else ""}Be careful.", "ap-inc-${tinc.kind}")
            if (j == null && Traffic.inJam) w += Warn("SLOW TRAFFIC – JAM", 1, "You are in slow traffic. Keep a safe distance.", "ap-injam")
        }
        if (Prefs.alertTrip) {
            val hr = java.util.Calendar.getInstance().get(java.util.Calendar.HOUR_OF_DAY)
            if (spd > 20 && hr in 0..4) w += Warn("LATE-NIGHT DRIVE – STAY ALERT", 1, "It is late at night. Stay alert and rest if you feel sleepy.", "ap-night")
            try {
                val i = Prefs.appContext?.registerReceiver(null, android.content.IntentFilter(android.content.Intent.ACTION_BATTERY_CHANGED))
                if (i != null) { val lv = i.getIntExtra("level", -1); val sc = i.getIntExtra("scale", 100); val pl = i.getIntExtra("plugged", 0)
                    phoneBattery = if (pl != 0 || lv < 0) -1 else lv * 100 / sc }
            } catch (_: Throwable) {}
            val bat = phoneBattery
            if (spd > 5 && bat in 1..14) w += Warn("PHONE BATTERY $bat%", 1, "Phone battery is low. Plug in the charger.", "ap-phonebat")
            if (spd > 20 && RoadAssist.lastFix > 0 && now - RoadAssist.lastFix > 20_000) w += Warn("GPS SIGNAL LOST", 1, "GPS signal lost. Road alerts are paused.", "ap-gps")
        }
        if (drivingMin >= 120) w += Warn("TAKE A BREAK (${drivingMin / 60} h ${drivingMin % 60} min)", 1, "You have been driving for over two hours. Please take a break.", "ap-break")
        all = w.sortedByDescending { it.level }
        top = all.firstOrNull()
        top?.let { t -> try { Alerts.announce(t.key, t.say, if (t.key == "ap-break") 20 * 60_000L else 20_000L) } catch (_: Throwable) {} }
    }
}
