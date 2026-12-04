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
    }

    private func endTrip() {
        active = false
        if let l = lastLocation { UserDefaults.standard.set([l.coordinate.latitude, l.coordinate.longitude, Date().timeIntervalSince1970], forKey: "parkSpot") }
        let end = Date()
        defer { points = []; liveKm = 0; liveScore = nil }
        guard km >= 0.3, points.count >= 2 else { return }
        let t = Trip(start: start, end: end, distanceKm: km, fuelL: fuelL, maxSpeed: maxSpeed, idleS: idleS, movingS: movingS, odoStart: odoStart,
                     score: TripEvents.score(TripEvents.analyze(points, limit: Double(store.vehicle.speedAlert)), km: km))
        store.add(trip: t, track: points)
    }

    private func fix(_ l: CLLocation) {
        guard l.horizontalAccuracy >= 0, l.horizontalAccuracy < 65 else { return }
        var speed = l.speed >= 0 ? l.speed * 3.6 : 0
        if obd.connected, let s = obd.speed { speed = s }
        liveSpeed = speed
        lastLocation = l
        RoadAssist.shared.onLocation(l, speedKmh: speed)
        if !active && speed > store.vehicle.autoStartKmh { startTrip() }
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
        if let r = FuelMath.rateLph(obd.values, store.vehicle) { fuelL += r * dt / 3600 * store.vehicle.fuelCorr }
        if points.isEmpty || l.timestamp.timeIntervalSince1970 - (points.last?.t ?? 0) >= 1 {
            points.append(TrackPoint(t: l.timestamp.timeIntervalSince1970, lat: l.coordinate.latitude, lon: l.coordinate.longitude, speed: speed, rpm: obd.values[0x0C] ?? 0))
        }
        liveKm = km
        if now.timeIntervalSince(scoreAt) > 10, km > 0.2 {
            scoreAt = now
            liveScore = TripEvents.score(TripEvents.analyze(points, limit: Double(store.vehicle.speedAlert)), km: km)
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
