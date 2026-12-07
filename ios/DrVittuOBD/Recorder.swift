// ═══════════════════════════════════════════════════════════
// FILE: Recorder.swift
// WHAT: Records trips (GPS track, speed, events) while driving and saves them.
// DEBUG: Starts/ends from speed rules (autoStartKmh / autoEndMin). Trip not saved? check the
//        end conditions here.
// ═══════════════════════════════════════════════════════════

import Foundation
import CoreLocation
import UIKit
import Combine

/// Records drives like the Android app: a trip starts when the ELM327 adapter is connected and the engine runs (RPM > 400),
/// ends 90 s after the engine stops or 20 s after the adapter stops answering. Stops shorter than the merge time continue
/// the same trip. GPS-only trips (adapter not connected) are recorded only when that option is switched on.
@MainActor
final class Recorder: ObservableObject {
    @Published var active = false
    @Published var liveKm = 0.0
    @Published var liveSpeed = 0.0
    @Published var liveScore: Int?
    private var scoreAt = Date.distantPast

    let loc = LocationService()
    private let obd: OBDManager
    private let store = Store.shared

    private var points: [TrackPoint] = []
    private(set) var start = Date()
    private var odoStart = 0.0
    private var km = 0.0
    private var fuelL = 0.0
    private(set) var maxSpeed = 0.0
    private var idleS = 0.0
    private(set) var movingS = 0.0
    private var lastFix: CLLocation?
    private(set) var lastLocation: CLLocation? { didSet { Recorder.lastShared = lastLocation } }
    static var lastShared: CLLocation?
    private var lastT = Date()
    private var stillSince: Date?
    private var lastAlert = Date.distantPast
    private var timer: Timer?
    enum Source { case obd, gps }
    private(set) var source = Source.obd
    private var zeroRpmSince: Date?
    private var lostSince: Date?
    private var gpsMoveN = 0
    private var obdT: Date?
    /// Last GPS fix time while an adapter trip has no adapter speed (GPS then supplies speed and moving time).
    private var gpsObdT: Date?
    /// Readings saved with every second of a drive (same list as the Android app's TRACK_PIDS).
    private static let trackPids: [UInt8] = [0x49, 0x11, 0x23, 0x10, 0x2F, 0x63, 0x04, 0x0B, 0x5C, 0x05, 0x06, 0x08, 0x07, 0x09, 0x46, 0x33, 0x5B, 0x7A, 0x7C, 0x0F, 0x78, 0x79, 0x42, 0x0E, 0x5E, 0x44, 0x34, 0x24]
    private func point(_ t: Double, _ la: Double, _ lo: Double, _ speed: Double, gps: Double?) -> TrackPoint {
        var m: [String: Double] = [:]
        for p in Recorder.trackPids { if let v = obd.values[p] { m[String(format: "%X", p)] = v } }
        if let l = lastLocation, l.verticalAccuracy >= 0 { m["FFA1"] = l.altitude }
        var tp = TrackPoint(t: t, lat: la, lon: lo, speed: speed, rpm: obd.values[0x0C] ?? 0)
        if !m.isEmpty { tp.pids = m }
        tp.gps = gps
        tp.lim = RoadAssist.shared.effectiveLimit
        return tp
    }
    // Android-style driving counters for the current drive
    private var cRapid = 0, cHard = 0, cSudden = 0, cCorner = 0, cOver = 0, cOverRev = 0, cCold = 0, cLongIdle = 0
    private var overS = 0.0, maxRpm = 0.0, maxCool = 0.0, idleFuel = 0.0, fuelStart: Double?, rpmSum = 0.0, rpmN = 0.0
    private var best0100 = 0.0, launchAt: Date?, prevSpeed = 0.0, prevT: Date?, prevCourse: Double?
    private var wasOver = false, wasOverRev = false, wasCold = false, idleRun = 0.0, longIdleCounted = false, lastEventAt = Date.distantPast

    init(obd: OBDManager) {
        self.obd = obd
        loc.onFix = { [weak self] l in Task { @MainActor in self?.fix(l) } }
        startTimer()
        // GPS follows the OBD link: adapter disconnected -> GPS fully off, adapter connected -> GPS on
        gpsSub = obd.$state.removeDuplicates().sink { [weak self] st in
            Task { @MainActor in
                guard let self = self else { return }
                if st == .connected { self.powerGen += 1; self.loc.start(); self.startTimer() }
                else if st == .disconnected, !self.manualGps {
                    // same 20 s grace as the Android app: a short Bluetooth drop must not end the drive;
                    // tick() saves it after 20 s, and only then GPS and the timer are switched off
                    self.powerGen += 1
                    let g = self.powerGen
                    let wait: UInt64 = self.active ? 25_000_000_000 : 0
                    try? await Task.sleep(nanoseconds: wait)
                    guard g == self.powerGen, !self.obd.connected, !self.manualGps else { return }
                    if self.active { self.endTrip() }
                    if let l = self.loc.last, Date().timeIntervalSince(l.timestamp) < 600 { ParkSpot.save(l.coordinate, auto: true) }   // remember where the car was left
                    if Prefs.gpsTrips { return }   // "record a trip from GPS" is on: keep GPS and the timer for GPS-only drives
                    self.loc.stop()
                    self.timer?.invalidate(); self.timer = nil   // zero power: no 1 s wake-ups while the adapter is away
                }
            }
        }
    }
    private var gpsSub: AnyCancellable?
    private var powerGen = 0

    private func startTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func begin() { if obd.connected || Prefs.gpsTrips { loc.start() } else { loc.stop() } }

    /// Called when the "Record a trip from GPS" setting changes: GPS runs without an adapter only while that setting is on.
    func applyGpsSetting() {
        if obd.connected || Prefs.gpsTrips { loc.start(); startTimer() }
        else if !active { loc.stop(); timer?.invalidate(); timer = nil }
    }

    func startManual() { if !active { loc.start(); startTimer(); manualGps = !obd.connected; startTrip(obd.connected ? .obd : .gps) } }
    func stopManual() { if active { endTrip(); if !obd.connected { loc.stop(); timer?.invalidate(); timer = nil } } }

    private func startTrip(_ src: Source) {
        source = src
        zeroRpmSince = nil; lostSince = nil; obdT = nil; gpsObdT = nil
        if resumeLast() { return }
        active = true
        points = []; km = 0; fuelL = 0; maxSpeed = 0; idleS = 0; movingS = 0
        start = Date(); lastT = start; lastFix = nil; stillSince = nil
        odoStart = store.vehicle.odoKm
        liveKm = 0
        cRapid = 0; cHard = 0; cSudden = 0; cCorner = 0; cOver = 0; cOverRev = 0; cCold = 0; cLongIdle = 0
        overS = 0; maxRpm = 0; maxCool = 0; idleFuel = 0; fuelStart = obd.liveFuel; rpmSum = 0; rpmN = 0
        best0100 = 0; launchAt = nil; prevSpeed = 0; prevT = nil; prevCourse = nil
        wasOver = false; wasOverRev = false; wasCold = false; idleRun = 0; longIdleCounted = false
        resetEngine()
    }

    /// Stops shorter than the merge time (fuel stop, traffic light) continue the last trip, like the Android app.
    private func resumeLast() -> Bool {
        let merge = Prefs.tripMergeMin
        guard merge > 0, let last = store.trips.max(by: { $0.start < $1.start }), Date().timeIntervalSince(last.end) < merge * 60, Date().timeIntervalSince(last.end) >= 0 else { return false }
        points = store.track(last.id)
        store.delete(trip: last)
        store.vehicle.odoKm = max(0, store.vehicle.odoKm - last.distanceKm)
        active = true
        km = last.distanceKm; fuelL = last.fuelL; maxSpeed = last.maxSpeed; idleS = last.idleS; movingS = last.movingS
        start = last.start; lastT = Date(); lastFix = nil; stillSince = nil
        odoStart = last.odoStart
        liveKm = km
        cRapid = last.rapidAcc ?? 0; cHard = last.hardBrake ?? 0; cSudden = last.suddenBrake ?? 0; cCorner = last.corner ?? 0
        cOver = last.overspeed ?? 0; cOverRev = last.overRev ?? 0; cCold = last.coldRev ?? 0; cLongIdle = last.longIdle ?? 0
        overS = last.overspeedS ?? 0; maxRpm = last.maxRpm ?? 0; maxCool = last.maxCoolant ?? 0; idleFuel = last.idleFuel ?? 0
        fuelStart = last.fuelStartPct; best0100 = last.best0100 ?? 0
        rpmN = 0; rpmSum = 0
        if let a = last.avgRpm { rpmN = 1; rpmSum = a }
        launchAt = nil; prevSpeed = 0; prevT = nil; prevCourse = nil
        wasOver = false; wasOverRev = false; wasCold = false; idleRun = 0; longIdleCounted = false
        resetEngine()
        return true
    }

    // Android TripEngine state: episodes are counted once, at their end, with hysteresis (re-arm at 60 % of the threshold)
    private var spdHist: [(Date, Double)] = []
    private var inAcc = false, inBrk = false, accPeak = 0.0, brkPeak = 0.0
    private var osStart: Date?, osPeak = 0.0
    private var revArmed = true, lastColdRev = Date.distantPast
    private var idleStart: Date?
    private var zeroT: Date?
    private var cornerArmed = true
    private var cornerFix: CLLocation?

    private func resetEngine() {
        spdHist = []; inAcc = false; inBrk = false; accPeak = 0; brkPeak = 0
        osStart = nil; osPeak = 0; revArmed = true; idleStart = nil; zeroT = nil; cornerArmed = true; cornerFix = nil
    }

    /// Same rules as the Android TripEngine.update(): rapid acceleration / hard and sudden braking over a ~1 s window,
    /// overspeed episodes of 3 s or more, over-rev with re-arm 500 rpm below the limit, cold high RPM at most once a minute,
    /// long idle counted when the idle ends, 0–100 km/h timing.
    private func counters(_ speed: Double, _ now: Date, _ dt: Double) {
        let v = obd.values
        let rpm = v[0x0C] ?? 0
        let running = rpm > 300
        // idle
        if speed < 1 && running {
            if idleStart == nil { idleStart = now }
            if let r = FuelMath.rateLph(v, store.vehicle) { idleFuel += r * dt / 3600 * store.vehicle.fuelCorr }
        } else { finishIdle(now) }
        if rpm > 300 { maxRpm = max(maxRpm, rpm); rpmSum += rpm; rpmN += 1 }
        if let c = v[0x05] ?? v[0x67] { maxCool = max(maxCool, c) }
        // longitudinal acceleration
        spdHist.append((now, speed))
        while spdHist.count > 2, let f = spdHist.first, now.timeIntervalSince(f.0) > 3 { spdHist.removeFirst() }
        if let ref = spdHist.last(where: { now.timeIntervalSince($0.0) >= 0.9 }) {
            let span = now.timeIntervalSince(ref.0)
            let acc: Double = (speed - ref.1) / 3.6 / span / 9.81
            if acc >= Prefs.accelG { inAcc = true; accPeak = max(accPeak, acc) }
            else if inAcc && acc < Prefs.accelG * 0.6 { cRapid += 1; lastEventAt = now; inAcc = false; accPeak = 0 }
            let dec = -acc
            if dec >= Prefs.brakeG { inBrk = true; brkPeak = max(brkPeak, dec) }
            else if inBrk && dec < Prefs.brakeG * 0.6 {
                if brkPeak >= Prefs.suddenG { cSudden += 1 } else { cHard += 1 }
                lastEventAt = now; inBrk = false; brkPeak = 0
            }
        }
        // overspeed
        let lim = Double(store.vehicle.speedAlert)
        if speed > lim {
            if osStart == nil { osStart = now; osPeak = speed }
            osPeak = max(osPeak, speed)
            overS += dt
        } else if speed < lim - 2 { finishOverspeed(now) }
        // over-rev and cold engine high RPM
        let rl = Prefs.rpmLimit
        if rpm > rl && revArmed { revArmed = false; cOverRev += 1 } else if rpm < rl - 500 { revArmed = true }
        if let c = v[0x05], c < 60, rpm > 3000, now.timeIntervalSince(lastColdRev) > 60 { lastColdRev = now; cCold += 1 }
        // 0–100 km/h
        if speed <= 1 { zeroT = now }
        else if let z = zeroT {
            let el = now.timeIntervalSince(z)
            if el > 30 { zeroT = nil }
            else if speed >= 100 && el > 3 { if best0100 == 0 || el < best0100 { best0100 = el }; zeroT = nil }
        }
    }

    private func finishOverspeed(_ now: Date) {
        if let s = osStart { if now.timeIntervalSince(s) >= 3 { cOver += 1 }; osStart = nil }
    }

    private func finishIdle(_ now: Date) {
        if let s = idleStart { if now.timeIntervalSince(s) > Prefs.longIdleS { cLongIdle += 1 }; idleStart = nil }
    }

    /// Harsh cornering from the GPS bearing rate between fixes (Android TripEngine.onGps).
    private func cornering(_ l: CLLocation) {
        let p = cornerFix
        cornerFix = l
        guard let p = p, l.speed >= 0, l.horizontalAccuracy <= 25 else { return }
        let dt = l.timestamp.timeIntervalSince(p.timestamp)
        guard dt > 0, dt <= 4, l.course >= 0, p.course >= 0, l.speed > 5.5 else { return }
        let signed = (l.course - p.course + 540).truncatingRemainder(dividingBy: 360) - 180
        let lat: Double = l.speed * abs(signed) * .pi / 180 / dt / 9.81
        if lat >= Prefs.cornerG && cornerArmed { cornerArmed = false; cCorner += 1; lastEventAt = Date() }
        else if lat < Prefs.cornerG * 0.6 { cornerArmed = true }
    }

    private func endTrip() {
        finishOverspeed(Date()); finishIdle(Date())
        active = false
        manualGps = false; zeroRpmSince = nil; lostSince = nil; obdT = nil
        if let l = lastLocation { UserDefaults.standard.set([l.coordinate.latitude, l.coordinate.longitude, Date().timeIntervalSince1970], forKey: "parkSpot") }
        let end = Date()
        lastTripEnd = end
        defer { points = []; liveKm = 0; liveScore = nil }
        // same rule as the Android app: keep the trip if it moved at least 50 m or lasted more than a minute
        guard km > 0.05 || end.timeIntervalSince(start) > 60 else { return }
        // "Auto-delete short trips" (Driving settings)
        if Prefs.drvMinLenMin > 0, end.timeIntervalSince(start) < Prefs.drvMinLenMin * 60 { return }
        if Prefs.drvMinDistKm > 0, km < Prefs.drvMinDistKm { return }
        if maxSpeed < 1 { maxSpeed = points.map { $0.speed }.max() ?? 0 }
        if movingS < 1, points.count > 1 {
            for i in 1..<points.count where points[i].speed > 2 { movingS += min(10, max(0, points[i].t - points[i - 1].t)) }
        }
        var t = Trip(start: start, end: end, distanceKm: km, fuelL: fuelL, maxSpeed: maxSpeed, idleS: idleS, movingS: movingS, odoStart: odoStart)
        t.rapidAcc = cRapid; t.hardBrake = cHard; t.suddenBrake = cSudden; t.corner = cCorner; t.overspeed = cOver; t.overspeedS = overS
        t.overRev = cOverRev; t.coldRev = cCold; t.longIdle = cLongIdle
        t.maxRpm = maxRpm > 0 ? maxRpm : nil; t.maxCoolant = maxCool > 0 ? maxCool : nil; t.avgRpm = rpmN > 0 ? rpmSum / rpmN : nil
        t.fuelStartPct = fuelStart; t.fuelEndPct = obd.liveFuel; t.idleFuel = idleFuel; t.best0100 = best0100 > 0 ? best0100 : nil
        t.fuelPrice = store.vehicle.fuelPrice; t.co2PerUnit = store.vehicle.co2PerUnit
        t.score = t.countersScore
        store.add(trip: t, track: points)
        AutoExport.run(t, points, store)
    }

    private var obdSpeed: Double? {
        guard obd.connected, Prefs.speedSource != "gps", let s = obd.speed else { return nil }
        return s * (1 + Prefs.speedCorrPct / 100)
    }

    /// Engine running as the Android app sees it: RPM above 400 (speed when the car has no RPM reading).
    private var engineRunning: Bool {
        guard obd.connected else { return false }
        if let r = obd.values[0x0C] { return r > 400 }
        return (obd.speed ?? 0) > 0.5
    }

    private func fix(_ l: CLLocation) {
        guard l.horizontalAccuracy >= 0, l.horizontalAccuracy < 65 else { return }
        let gpsKmh = l.speed >= 0 ? l.speed * 3.6 : 0
        let speed = obdSpeed ?? gpsKmh
        liveSpeed = speed
        lastLocation = l
        RoadAssist.shared.onLocation(l, speedKmh: speed)
        if active { cornering(l) }
        let now = Date()
        if active && source == .obd {
            // the adapter drives distance and counters; GPS only adds the route
            if points.isEmpty || l.timestamp.timeIntervalSince1970 - (points.last?.t ?? 0) >= 1 {
                points.append(point(l.timestamp.timeIntervalSince1970, l.coordinate.latitude, l.coordinate.longitude, speed, gps: gpsKmh))
            }
            if let p = lastFix, obdSpeed == nil {
                let d = l.distance(from: p) / 1000
                if d < 0.5 && gpsKmh > 1.5 { km += d; liveKm = km }
            }
            if obdSpeed == nil {
                // no speed from the adapter (no PID 0D, or speed source = GPS): GPS fills max speed, moving and idle time
                let dt = gpsObdT.map { min(5, max(0, now.timeIntervalSince($0))) } ?? 0
                gpsObdT = now
                if gpsKmh > 2 { movingS += dt } else if engineRunning { idleS += dt }
                maxSpeed = max(maxSpeed, gpsKmh)
                counters(gpsKmh, now, dt)
            }
            lastFix = l
            return
        }
        gpsDrive(l, gpsKmh, now)
    }

    /// Trips from GPS alone when the adapter is not connected (Android: "Record a trip from GPS…", off by default).
    private func gpsDrive(_ l: CLLocation, _ kmh: Double, _ now: Date) {
        if !Prefs.gpsTrips { if active && source == .gps && !manualGps { endTrip() }; gpsMoveN = 0; if !(active && manualGps) { return } }
        if obd.connected && engineRunning { gpsMoveN = 0; return }
        if !active {
            guard l.horizontalAccuracy <= 30, Prefs.autoTrip else { return }
            gpsMoveN = kmh >= Prefs.drvStartSpeed ? gpsMoveN + 1 : 0
            if gpsMoveN >= Int(Prefs.drvStartSecs), now.timeIntervalSince(lastTripEnd) >= Prefs.drvCooldownS { startTrip(.gps); lastFix = l }
            return
        }
        guard source == .gps else { return }
        let dt = min(10, max(0, now.timeIntervalSince(lastT)))
        lastT = now
        if let p = lastFix {
            let d = l.distance(from: p) / 1000
            if d < 0.5 && kmh > 1.5 { km += d }
        }
        lastFix = l
        if kmh > 2 { movingS += dt; stillSince = nil } else { idleS += dt; if stillSince == nil { stillSince = now } }
        maxSpeed = max(maxSpeed, kmh)
        counters(kmh, now, dt)
        if points.isEmpty || l.timestamp.timeIntervalSince1970 - (points.last?.t ?? 0) >= 1 {
            points.append(point(l.timestamp.timeIntervalSince1970, l.coordinate.latitude, l.coordinate.longitude, kmh, gps: kmh))
        }
        liveKm = km
        updateScore(now)
        if let s = stillSince, now.timeIntervalSince(s) > Prefs.drvEndMin * 60, now.timeIntervalSince(start) > Prefs.drvIgnoreEarlyMin * 60, !manualGps { gpsMoveN = 0; endTrip() }
    }

    private var manualGps = false
    private var lastTripEnd = Date.distantPast

    private func updateScore(_ now: Date) {
        guard now.timeIntervalSince(scoreAt) > 10, km > 0.2 else { return }
        scoreAt = now
        var tmp = Trip(start: start, end: now, distanceKm: km, fuelL: 0, maxSpeed: 0, idleS: 0, movingS: 0, odoStart: 0)
        tmp.rapidAcc = cRapid; tmp.hardBrake = cHard; tmp.suddenBrake = cSudden; tmp.corner = cCorner; tmp.overspeedS = overS; tmp.overRev = cOverRev; tmp.coldRev = cCold; tmp.longIdle = cLongIdle
        liveScore = tmp.countersScore
    }

    /// Every second: the adapter-based trip engine (same rules as the Android ObdManager).
    private func tick() {
        let now = Date()
        if obd.connected {
            lostSince = nil
            let running = engineRunning
            if !active && Prefs.autoTrip && running { startTrip(.obd) }
            guard active, source == .obd || running else { return }
            if source == .gps && running { source = .obd; manualGps = false }
            let dt = obdT.map { min(5, max(0, now.timeIntervalSince($0))) } ?? 0
            obdT = now
            if let sp = obdSpeed {
                liveSpeed = sp
                if obd.speed != nil { km += sp * dt / 3600 }
                if sp >= 1 { movingS += dt } else if running { idleS += dt }
                maxSpeed = max(maxSpeed, sp)
                counters(sp, now, dt)
                if lastLocation == nil || now.timeIntervalSince(lastLocation!.timestamp) > 5 {
                    if points.isEmpty || now.timeIntervalSince1970 - (points.last?.t ?? 0) >= 1 {
                        let c = lastLocation?.coordinate
                        if let c = c { points.append(point(now.timeIntervalSince1970, c.latitude, c.longitude, sp, gps: nil)) }
                    }
                }
            }
            if let r = FuelMath.rateLph(obd.values, store.vehicle), running { fuelL += r * dt / 3600 * store.vehicle.fuelCorr }
            liveKm = km
            updateScore(now)
            if speedAlertDue(now) { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
            if Prefs.autoTrip {
                if !running {
                    if zeroRpmSince == nil { zeroRpmSince = now }
                    if let z = zeroRpmSince, now.timeIntervalSince(z) > Prefs.drvOffSecs { endTrip() }
                } else { zeroRpmSince = nil }
            }
        } else if active && source == .obd {
            // adapter gone (ignition off or out of range): save after 20 s, like the Android app
            obdT = nil
            if lostSince == nil { lostSince = now }
            if let ls = lostSince, now.timeIntervalSince(ls) > 20 { endTrip() }
        }
    }

    private func speedAlertDue(_ now: Date) -> Bool {
        guard liveSpeed > Double(store.vehicle.speedAlert), now.timeIntervalSince(lastAlert) > 6 else { return false }
        lastAlert = now
        return true
    }
}
