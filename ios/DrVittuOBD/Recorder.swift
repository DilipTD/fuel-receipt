import Foundation
import CoreLocation
import UIKit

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
    /// Readings saved with every second of a drive (same list as the Android app's TRACK_PIDS).
    private static let trackPids: [UInt8] = [0x49, 0x11, 0x23, 0x10, 0x2F, 0x63, 0x04, 0x0B, 0x5C, 0x05, 0x06, 0x08, 0x07, 0x09, 0x46, 0x33, 0x5B, 0x7A, 0x7C, 0x0F, 0x78, 0x79, 0x42, 0x0E, 0x5E, 0x44, 0x34, 0x24]
    private func point(_ t: Double, _ la: Double, _ lo: Double, _ speed: Double, gps: Double?) -> TrackPoint {
        var m: [String: Double] = [:]
        for p in Recorder.trackPids { if let v = obd.values[p] { m[String(format: "%X", p)] = v } }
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
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func begin() { loc.start() }

    func startManual() { if !active { manualGps = !obd.connected; startTrip(obd.connected ? .obd : .gps) } }
    func stopManual() { if active { endTrip() } }

    private func startTrip(_ src: Source) {
        source = src
        zeroRpmSince = nil; lostSince = nil; obdT = nil
        if resumeLast() { return }
        active = true
        points = []; km = 0; fuelL = 0; maxSpeed = 0; idleS = 0; movingS = 0
        start = Date(); lastT = start; lastFix = nil; stillSince = nil
        odoStart = store.vehicle.odoKm
        liveKm = 0
        cRapid = 0; cHard = 0; cSudden = 0; cCorner = 0; cOver = 0; cOverRev = 0; cCold = 0; cLongIdle = 0
        overS = 0; maxRpm = 0; maxCool = 0; idleFuel = 0; fuelStart = obd.fuelLevel; rpmSum = 0; rpmN = 0
        best0100 = 0; launchAt = nil; prevSpeed = 0; prevT = nil; prevCourse = nil
        wasOver = false; wasOverRev = false; wasCold = false; idleRun = 0; longIdleCounted = false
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
        return true
    }

    /// Same thresholds as the Android trip engine: 0.22 g rapid acceleration, 0.24 g hard braking, 0.40 g sudden braking, 0.30 g cornering.
    private func counters(_ speed: Double, _ l: CLLocation?, _ now: Date, _ dt: Double) {
        let v = obd.values, rpm = v[0x0C] ?? 0
        if let pt = prevT {
            let d = now.timeIntervalSince(pt)
            if d >= 0.5 && d <= 3 && now.timeIntervalSince(lastEventAt) > 3 {
                let a = (speed - prevSpeed) / 3.6 / d / 9.81
                if a >= Prefs.accelG { cRapid += 1; lastEventAt = now }
                else if a <= -Prefs.suddenG { cSudden += 1; lastEventAt = now }
                else if a <= -Prefs.brakeG { cHard += 1; lastEventAt = now }
                if let l = l, let pc = prevCourse, l.course >= 0, speed > 20 {
                    var dc = abs(l.course - pc); if dc > 180 { dc = 360 - dc }
                    let lat = speed / 3.6 * (dc * .pi / 180 / d) / 9.81
                    if lat >= Prefs.cornerG { cCorner += 1; lastEventAt = now }
                }
            }
        }
        prevSpeed = speed; prevT = now
        if let l = l, l.course >= 0 { prevCourse = l.course }
        let lim = Double(store.vehicle.speedAlert)
        let over = speed > lim
        if over { overS += dt; if !wasOver { cOver += 1 } }
        wasOver = over
        let revLimit = store.vehicle.diesel ? 4500.0 : 6000.0
        let isOverRev = rpm > revLimit
        if isOverRev && !wasOverRev { cOverRev += 1 }
        wasOverRev = isOverRev
        let cold = (v[0x05] ?? 90) < 60 && rpm > 3000
        if cold && !wasCold { cCold += 1 }
        wasCold = cold
        if speed < 2 && rpm > 400 {
            idleRun += dt
            if let r = FuelMath.rateLph(v, store.vehicle) { idleFuel += r * dt / 3600 * store.vehicle.fuelCorr }
            if idleRun > Prefs.longIdleS && !longIdleCounted { cLongIdle += 1; longIdleCounted = true }
        } else { idleRun = 0; longIdleCounted = false }
        if rpm > 300 { maxRpm = max(maxRpm, rpm); rpmSum += rpm; rpmN += 1 }
        if let c = v[0x05] { maxCool = max(maxCool, c) }
        if speed < 1 { launchAt = now } else if speed >= 100, let la = launchAt { let t = now.timeIntervalSince(la); if t > 2 && t < 60 && (best0100 == 0 || t < best0100) { best0100 = t }; launchAt = nil }
    }

    private func endTrip() {
        active = false
        manualGps = false; zeroRpmSince = nil; lostSince = nil; obdT = nil
        if let l = lastLocation { UserDefaults.standard.set([l.coordinate.latitude, l.coordinate.longitude, Date().timeIntervalSince1970], forKey: "parkSpot") }
        let end = Date()
        defer { points = []; liveKm = 0; liveScore = nil }
        // same rule as the Android app: keep the trip if it moved at least 50 m or lasted more than a minute
        guard km > 0.05 || end.timeIntervalSince(start) > 60 else { return }
        var t = Trip(start: start, end: end, distanceKm: km, fuelL: fuelL, maxSpeed: maxSpeed, idleS: idleS, movingS: movingS, odoStart: odoStart)
        t.rapidAcc = cRapid; t.hardBrake = cHard; t.suddenBrake = cSudden; t.corner = cCorner; t.overspeed = cOver; t.overspeedS = overS
        t.overRev = cOverRev; t.coldRev = cCold; t.longIdle = cLongIdle
        t.maxRpm = maxRpm > 0 ? maxRpm : nil; t.maxCoolant = maxCool > 0 ? maxCool : nil; t.avgRpm = rpmN > 0 ? rpmSum / rpmN : nil
        t.fuelStartPct = fuelStart; t.fuelEndPct = obd.fuelLevel; t.idleFuel = idleFuel; t.best0100 = best0100 > 0 ? best0100 : nil
        t.fuelPrice = store.vehicle.fuelPrice; t.co2PerUnit = store.vehicle.diesel ? 2.68 : 2.31
        t.score = t.countersScore
        store.add(trip: t, track: points)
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
            gpsMoveN = kmh >= 8 ? gpsMoveN + 1 : 0
            if gpsMoveN >= 4 { startTrip(.gps); lastFix = l }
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
        counters(kmh, l, now, dt)
        if points.isEmpty || l.timestamp.timeIntervalSince1970 - (points.last?.t ?? 0) >= 1 {
            points.append(point(l.timestamp.timeIntervalSince1970, l.coordinate.latitude, l.coordinate.longitude, kmh, gps: kmh))
        }
        liveKm = km
        updateScore(now)
        if let s = stillSince, now.timeIntervalSince(s) > 180, !manualGps { gpsMoveN = 0; endTrip() }
    }

    private var manualGps = false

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
                if sp > 2 { movingS += dt } else if running { idleS += dt }
                maxSpeed = max(maxSpeed, sp)
                counters(sp, lastLocation, now, dt)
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
                    if let z = zeroRpmSince, now.timeIntervalSince(z) > 90 { endTrip() }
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
