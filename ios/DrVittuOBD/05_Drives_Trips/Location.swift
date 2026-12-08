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
        mgr.showsBackgroundLocationIndicator = false   // the blue pill is only turned on while a trip really needs GPS (see start/stop)
    }

    /// GPS only runs while the OBD adapter is connected (or a manual GPS drive is on).
    /// Starts false: a background launch (wake-up from significant-change) must NOT switch full GPS on, or the
    /// location arrow and the blue "background location" indicator would stay lit although no trip is running.
    private var wanted = false

    /// True while normal GPS updates are wanted (adapter connected or GPS trip on). Fixes that arrive otherwise are only wake-ups.
    private var running = false  // false until start() is called (adapter connected / GPS trip on); stop() turns it off again

    func stop() {
        wanted = false; running = false                  // no normal GPS wanted any more
        mgr.stopUpdatingLocation()                       // switch the GPS chip off
        mgr.showsBackgroundLocationIndicator = false     // and hide the blue background-location pill
        speedKmh = 0
    }

    func start() {
        wanted = true
        running = true                                                    // normal GPS updates are wanted now
        if mgr.authorizationStatus == .notDetermined { mgr.requestWhenInUseAuthorization() }
        // background logging needs "Always": ask once the app has "While Using" (iOS shows the upgrade prompt itself)
        if mgr.authorizationStatus == .authorizedWhenInUse, Prefs.bgLog { mgr.requestAlwaysAuthorization() }
        mgr.showsBackgroundLocationIndicator = true      // honest indicator: GPS is really running for a trip
        mgr.startUpdatingLocation()
    }

    /// Cheap wake-up service: iOS relaunches the closed app when the phone has moved a few hundred metres (needs "Always").
    func armWake() {
        guard Prefs.bgLog, mgr.authorizationStatus == .authorizedAlways else { return }   // only with the setting on and Always allowed
        mgr.startMonitoringSignificantLocationChanges()                                    // low power, survives the app being closed
    }

    func requestAlways() { mgr.requestAlwaysAuthorization() }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        auth = m.authorizationStatus
        armWake()   // Always was just granted (or already is): arm the wake-up
        if wanted, auth == .authorizedWhenInUse || auth == .authorizedAlways { m.startUpdatingLocation() }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        // no normal updates wanted: this is only the wake-up fix; tell the app to look for the adapter and do not record the point
        if !running { NotificationCenter.default.post(name: .locationWake, object: nil); return }
        for l in locs {
            last = l
            speedKmh = l.speed >= 0 ? l.speed * 3.6 : 0
            onFix?(l)
        }
    }
}

extension Notification.Name {
    /// Posted when iOS wakes the app because the phone moved (the car may be starting).
    static let locationWake = Notification.Name("locationWake")
}
