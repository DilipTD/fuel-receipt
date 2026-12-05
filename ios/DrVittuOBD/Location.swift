// ═══════════════════════════════════════════════════════════
// FILE: Location.swift
// WHAT: GPS service used for trips, speed limits and fill-up location.
// DEBUG: Check location permission if speed/route is empty.
// ═══════════════════════════════════════════════════════════

import Foundation
import CoreLocation
import UIKit

final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var last: CLLocation?
    @Published var speedKmh = 0.0
    @Published var auth: CLAuthorizationStatus = .notDetermined
    var onFix: ((CLLocation) -> Void)?
    private let mgr = CLLocationManager()

    override init() {
        super.init()
        mgr.delegate = self
        mgr.desiredAccuracy = kCLLocationAccuracyBest
        mgr.activityType = .automotiveNavigation
        mgr.pausesLocationUpdatesAutomatically = false
        mgr.distanceFilter = 3
        mgr.allowsBackgroundLocationUpdates = true
        mgr.showsBackgroundLocationIndicator = true
    }

    /// GPS only runs while the OBD adapter is connected (or a manual GPS drive is on); set false to keep it fully off.
    private var wanted = true

    func stop() { wanted = false; mgr.stopUpdatingLocation(); speedKmh = 0 }

    func start() {
        wanted = true
        if mgr.authorizationStatus == .notDetermined { mgr.requestWhenInUseAuthorization() }
        mgr.startUpdatingLocation()
    }

    func requestAlways() { mgr.requestAlwaysAuthorization() }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        auth = m.authorizationStatus
        if wanted, auth == .authorizedWhenInUse || auth == .authorizedAlways { m.startUpdatingLocation() }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        for l in locs {
            last = l
            speedKmh = l.speed >= 0 ? l.speed * 3.6 : 0
            onFix?(l)
        }
    }
}
