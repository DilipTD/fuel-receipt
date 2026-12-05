import Foundation
import CoreLocation
import UIKit

/// Records drives automatically (starts when the car moves, ends after 3 minutes standing still).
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
    // Android-style driving counters for the current drive
    private var cRapid = 0, cHard = 0, cSudden = 0, cCorner = 0, cOver = 0, cOverRev = 0, cCold = 0, cLongIdle = 0
    private var overS = 0.0, maxRpm = 0.0, maxCool = 0.0, idleFuel = 0.0, fuelStart: Double?, rpmSum = 0.0, rpmN = 0.0
    private var best0100 = 0.0, launchAt: Date?, prevSpeed = 0.0, prevT: Date?, prevCourse: Double?
    private var wasOver = false, wasOverRev = false, wasCold = false, idleRun = 0.0, longIdleCounted = false, lastEventAt = Date.distantPast

    init(obd: OBDManager) {
        self.obd = obd
        loc.onFix = { [weak self] l in Task { @MainActor in self?.fix(l) } }
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func begin() { loc.start() }

    func startManual() { if !active { startTrip() } }
    func stopManual() { if active { endTrip() } }

    private func startTrip() {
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

    /// Same thresholds as the Android trip engine: 0.22 g rapid acceleration, 0.24 g hard braking, 0.40 g sudden braking, 0.30 g cornering.
    private func counters(_ speed: Double, _ l: CLLocation, _ now: Date, _ dt: Double) {
        let v = obd.values, rpm = v[0x0C] ?? 0
        if let pt = prevT {
            let d = now.timeIntervalSince(pt)
            if d >= 0.5 && d <= 3 && now.timeIntervalSince(lastEventAt) > 3 {
                let a = (speed - prevSpeed) / 3.6 / d / 9.81
                if a >= Prefs.accelG { cRapid += 1; lastEventAt = now }
                else if a <= -Prefs.suddenG { cSudden += 1; lastEventAt = now }
                else if a <= -Prefs.brakeG { cHard += 1; lastEventAt = now }
                if let pc = prevCourse, l.course >= 0, speed > 20 {
                    var dc = abs(l.course - pc); if dc > 180 { dc = 360 - dc }
                    let lat = speed / 3.6 * (dc * .pi / 180 / d) / 9.81
                    if lat >= Prefs.cornerG { cCorner += 1; lastEventAt = now }
                }
            }
        }
        prevSpeed = speed; prevT = now; prevCourse = l.course >= 0 ? l.course : prevCourse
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
        if let l = lastLocation { UserDefaults.standard.set([l.coordinate.latitude, l.coordinate.longitude, Date().timeIntervalSince1970], forKey: "parkSpot") }
        let end = Date()
        defer { points = []; liveKm = 0; liveScore = nil }
        guard km >= 0.3, points.count >= 2 else { return }
        var t = Trip(start: start, end: end, distanceKm: km, fuelL: fuelL, maxSpeed: maxSpeed, idleS: idleS, movingS: movingS, odoStart: odoStart)
        t.rapidAcc = cRapid; t.hardBrake = cHard; t.suddenBrake = cSudden; t.corner = cCorner; t.overspeed = cOver; t.overspeedS = overS
        t.overRev = cOverRev; t.coldRev = cCold; t.longIdle = cLongIdle
        t.maxRpm = maxRpm > 0 ? maxRpm : nil; t.maxCoolant = maxCool > 0 ? maxCool : nil; t.avgRpm = rpmN > 0 ? rpmSum / rpmN : nil
        t.fuelStartPct = fuelStart; t.fuelEndPct = obd.fuelLevel; t.idleFuel = idleFuel; t.best0100 = best0100 > 0 ? best0100 : nil
        t.fuelPrice = store.vehicle.fuelPrice; t.co2PerUnit = store.vehicle.diesel ? 2.68 : 2.31
        t.score = t.countersScore
        store.add(trip: t, track: points)
    }

    private func fix(_ l: CLLocation) {
        guard l.horizontalAccuracy >= 0, l.horizontalAccuracy < 65 else { return }
        var speed = l.speed >= 0 ? l.speed * 3.6 : 0
        if obd.connected, Prefs.speedSource != "gps", let s = obd.speed { speed = s * (1 + Prefs.speedCorrPct / 100) }
        liveSpeed = speed
        lastLocation = l
        RoadAssist.shared.onLocation(l, speedKmh: speed)
        if !active && Prefs.autoTrip && speed > store.vehicle.autoStartKmh { startTrip() }
        guard active else { return }
        let now = Date()
        let dt = min(10, max(0, now.timeIntervalSince(lastT)))
        lastT = now
        if let p = lastFix {
            let d = l.distance(from: p) / 1000
            if d < 0.5 && speed > 1.5 { km += d }
        }
        lastFix = l
        if speed > 2 { movingS += dt; stillSince = nil } else { idleS += dt; if stillSince == nil { stillSince = now } }
        maxSpeed = max(maxSpeed, speed)
        counters(speed, l, now, dt)
        if let r = FuelMath.rateLph(obd.values, store.vehicle) { fuelL += r * dt / 3600 * store.vehicle.fuelCorr }
        if points.isEmpty || l.timestamp.timeIntervalSince1970 - (points.last?.t ?? 0) >= 1 {
            points.append(TrackPoint(t: l.timestamp.timeIntervalSince1970, lat: l.coordinate.latitude, lon: l.coordinate.longitude, speed: speed, rpm: obd.values[0x0C] ?? 0))
        }
        liveKm = km
        if now.timeIntervalSince(scoreAt) > 10, km > 0.2 {
            scoreAt = now
            var tmp = Trip(start: start, end: now, distanceKm: km, fuelL: 0, maxSpeed: 0, idleS: 0, movingS: 0, odoStart: 0)
            tmp.rapidAcc = cRapid; tmp.hardBrake = cHard; tmp.suddenBrake = cSudden; tmp.corner = cCorner; tmp.overspeedS = overS; tmp.overRev = cOverRev; tmp.coldRev = cCold; tmp.longIdle = cLongIdle
            liveScore = tmp.countersScore
        }
        if speed > Double(store.vehicle.speedAlert), now.timeIntervalSince(lastAlert) > 6 {
            lastAlert = now
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }

    private func tick() {
        guard active else { return }
        if let s = stillSince, Date().timeIntervalSince(s) > store.vehicle.autoEndMin * 60 { endTrip() }
        else if stillSince == nil, Date().timeIntervalSince(lastT) > store.vehicle.autoEndMin * 60 { endTrip() }
    }
}
