// ═══════════════════════════════════════════════════════════
// FILE: TripExtras.swift
// WHAT: Trip extras: driving events (harsh brake etc.), route map with speed colours, pins,
//        replay.
// DEBUG: TripEvents detects events from the track; RouteMap draws the polyline.
// ═══════════════════════════════════════════════════════════

import SwiftUI
import MapKit
import CoreLocation

struct DriveEvent: Identifiable {
    let id = UUID()
    let kind: Int        // 0 over-speed, 1 harsh braking, 2 rapid acceleration
    let idx: Int
    let t: Double
    let value: Double

    var title: String { kind == 0 ? "Over-speed" : kind == 1 ? "Harsh braking" : "Rapid acceleration" }
    var icon: String { kind == 0 ? "speedometer" : kind == 1 ? "exclamationmark.octagon.fill" : "bolt.fill" }
    var color: Color { kind == 0 ? Theme.bad : kind == 1 ? Theme.warn : Theme.orange }
}

enum TripEvents {
    static func analyze(_ p: [TrackPoint], limit: Double) -> [DriveEvent] {
        var out: [DriveEvent] = []
        var over = false, peak = 0.0, peakI = 0, lastBrake = -99.0, lastAcc = -99.0
        for i in 0..<p.count {
            let s = p[i].speed
            if s > limit { if !over { over = true; peak = s; peakI = i } else if s > peak { peak = s; peakI = i } }
            else if over && s <= limit - 3 { out.append(DriveEvent(kind: 0, idx: peakI, t: p[peakI].t, value: peak)); over = false }
            if i > 0 {
                let dt = p[i].t - p[i - 1].t
                if dt >= 0.5 && dt <= 5 {
                    let a = (s - p[i - 1].speed) / dt
                    if a <= -11 && p[i].t - lastBrake > 5 { out.append(DriveEvent(kind: 1, idx: i, t: p[i].t, value: -a)); lastBrake = p[i].t }
                    if a >= 9 && p[i].t - lastAcc > 5 { out.append(DriveEvent(kind: 2, idx: i, t: p[i].t, value: a)); lastAcc = p[i].t }
                }
            }
        }
        if over { out.append(DriveEvent(kind: 0, idx: peakI, t: p[peakI].t, value: peak)) }
        return out.sorted { $0.t < $1.t }
    }

    static func score(_ e: [DriveEvent], km: Double) -> Int {
        let pen = e.reduce(0.0) { $0 + ($1.kind == 0 ? 3 : $1.kind == 1 ? 4 : 2) }
        return max(0, 100 - min(100, Int(pen / max(1, km / 10))))
    }

    static func cumulativeKm(_ p: [TrackPoint]) -> [Double] {
        var c = [0.0]
        for i in 1..<max(p.count, 1) where i < p.count {
            let d = CLLocation(latitude: p[i].lat, longitude: p[i].lon).distance(from: CLLocation(latitude: p[i - 1].lat, longitude: p[i - 1].lon)) / 1000
            c.append(c[i - 1] + (d < 0.5 ? d : 0))
        }
        return c
    }
}

final class SpeedLine: MKPolyline { var color: UIColor = .systemGreen }
final class CarPin: MKPointAnnotation {}
final class EndPin: MKPointAnnotation { var dep = true }
final class MaxPin: MKPointAnnotation {}
final class EventPin: MKPointAnnotation { var color: UIColor = .systemRed; var symbol = "exclamationmark" }

/// Route drawn in segments coloured by speed against the limit (green, orange, red), Dep./Arr. pins, event pins,
/// an optional moving car marker, 3D tilt and tap-to-jump (same as the Android TileMapView).
struct RouteMap: UIViewRepresentable {
    let points: [TrackPoint]
    var marker: Int? = nil
    var follow = false
    var interactive = true
    var limits: [Int?]? = nil
    var events: [DriveEvent] = []
    var tilt = false
    var onTap: ((Int) -> Void)? = nil
    /// Point of the trip's top speed: drawn as a "Max" pin; tapping it calls onMaxTap (short replay) instead of onTap.
    var maxIdx: Int? = nil
    var onMaxTap: (() -> Void)? = nil

    func makeUIView(context: Context) -> MKMapView {
        let m = MKMapView()
        m.delegate = context.coordinator
        m.overrideUserInterfaceStyle = .light
        m.pointOfInterestFilter = .excludingAll
        m.isScrollEnabled = interactive; m.isZoomEnabled = interactive; m.isRotateEnabled = interactive; m.isPitchEnabled = interactive
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coord.tapped(_:)))
        m.addGestureRecognizer(tap)
        return m
    }

    static func band(_ s: Double) -> Int { s <= 40 ? 0 : s <= 80 ? 1 : 2 }
    static func band(_ s: Double, limit: Int?) -> Int {
        guard let l = limit, l > 0 else { return band(s) }
        return s <= Double(l) * 1.02 ? 0 : s <= Double(l) * 1.12 ? 1 : 2
    }
    static let colors: [UIColor] = [UIColor(red: 0.18, green: 0.74, blue: 0.52, alpha: 1), UIColor(red: 1, green: 0.70, blue: 0, alpha: 1), UIColor(red: 0.90, green: 0.22, blue: 0.23, alpha: 1)]

    func limitsKey() -> Int {
        var h = Hasher()
        h.combine(points.count)
        for l in limits ?? [] { h.combine(l ?? -1) }
        h.combine(limits == nil)
        return h.finalize()
    }

    func updateUIView(_ m: MKMapView, context: Context) {
        let co = context.coordinator
        co.points = points; co.onTap = onTap; co.onMaxTap = onMaxTap; co.maxIdx = maxIdx
        if let k = maxIdx, k >= 0, k < points.count, !co.maxAdded {
            co.maxAdded = true
            let p = MaxPin(); p.title = String(format: "Max %.0f %@", Units.speed(points[k].speed), Units.speedLabel)
            p.coordinate = CLLocationCoordinate2D(latitude: points[k].lat, longitude: points[k].lon)
            m.addAnnotation(p)
        }
        guard points.count >= 2 else { return }
        let key = limitsKey()
        if key != co.limitsKey { m.removeOverlays(m.overlays); co.limitsKey = key }
        func band(_ i: Int) -> Int { RouteMap.band(points[i].speed, limit: (limits != nil && i < limits!.count) ? limits![i] : nil) }
        if m.overlays.isEmpty {
            var i = 0
            while i < points.count - 1 {
                let b = band(i + 1)
                var j = i + 1
                while j < points.count - 1 && band(j + 1) == b { j += 1 }
                var coords = points[i...j].map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
                let line = SpeedLine(coordinates: &coords, count: coords.count)
                line.color = RouteMap.colors[b]
                m.addOverlay(line)
                i = j
            }
            if !co.fitted {
                co.fitted = true
                var rect = MKMapRect.null
                for p in points { rect = rect.union(MKMapRect(origin: MKMapPoint(CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)), size: MKMapSize(width: 0, height: 0))) }
                m.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 50, left: 40, bottom: 60, right: 40), animated: false)
            }
        }
        if !co.endsAdded {
            co.endsAdded = true
            let a = EndPin(); a.dep = true; a.title = "Dep. " + Date(timeIntervalSince1970: points.first!.t).text("HH:mm")
            a.coordinate = CLLocationCoordinate2D(latitude: points.first!.lat, longitude: points.first!.lon)
            let z = EndPin(); z.dep = false; z.title = "Arr. " + Date(timeIntervalSince1970: points.last!.t).text("HH:mm")
            z.coordinate = CLLocationCoordinate2D(latitude: points.last!.lat, longitude: points.last!.lon)
            m.addAnnotations([a, z])
        }
        if co.eventsCount != events.count {
            m.removeAnnotations(m.annotations.filter { $0 is EventPin })
            co.eventsCount = events.count
            for e in events where e.idx >= 0 && e.idx < points.count {
                let p = EventPin(); p.title = e.title
                p.coordinate = CLLocationCoordinate2D(latitude: points[e.idx].lat, longitude: points[e.idx].lon)
                p.color = e.kind == 0 ? RouteMap.colors[2] : (e.kind == 1 ? RouteMap.colors[1] : UIColor(red: 1, green: 0.55, blue: 0.2, alpha: 1))
                p.symbol = e.kind == 0 ? "speedometer" : (e.kind == 1 ? "exclamationmark.octagon.fill" : "bolt.fill")
                m.addAnnotation(p)
            }
        }
        if let k = marker, k >= 0, k < points.count {
            let c = CLLocationCoordinate2D(latitude: points[k].lat, longitude: points[k].lon)
            if let pin = co.pin { pin.coordinate = c }
            else { let p = CarPin(); p.coordinate = c; co.pin = p; m.addAnnotation(p) }
            if follow || tilt != co.tilt {
                co.tilt = tilt
                let dist: Double = tilt ? 700 : (co.followed ? max(m.camera.centerCoordinateDistance, 300) : min(max(m.camera.centerCoordinateDistance, 300), 1500))
                co.followed = true
                let cam = MKMapCamera(lookingAtCenter: c, fromDistance: dist, pitch: tilt ? 60 : 0, heading: tilt ? heading(k) : 0)
                m.setCamera(cam, animated: false)
            }
        }
    }

    func heading(_ k: Int) -> CLLocationDirection {
        let a = points[max(0, k - 1)], b = points[min(points.count - 1, k + 1)]
        if a.lat == b.lat && a.lon == b.lon { return 0 }
        return RoadGeo.bearing(a.lat, a.lon, b.lat, b.lon)
    }

    func makeCoordinator() -> Coord { Coord() }

    final class Coord: NSObject, MKMapViewDelegate {
        var pin: CarPin?
        var limitsKey = -2
        var fitted = false
        var endsAdded = false
        var eventsCount = -1
        var tilt = false
        var followed = false
        var points: [TrackPoint] = []
        var onTap: ((Int) -> Void)?
        var onMaxTap: (() -> Void)?
        var maxIdx: Int?
        var maxAdded = false

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let m = g.view as? MKMapView, points.count > 1 else { return }
            if let k = maxIdx, k >= 0, k < points.count, let mt = onMaxTap {
                let sp = m.convert(CLLocationCoordinate2D(latitude: points[k].lat, longitude: points[k].lon), toPointTo: m)
                let t = g.location(in: m)
                // the pin sits above its coordinate: accept a generous box around it
                if abs(t.x - sp.x) < 46 && t.y > sp.y - 70 && t.y < sp.y + 24 { mt(); return }
            }
            guard let cb = onTap else { return }
            let c = m.convert(g.location(in: m), toCoordinateFrom: m)
            let cosL = cos(c.latitude * .pi / 180)
            var best = 0, bd = Double.greatestFiniteMagnitude
            for (k, p) in points.enumerated() {
                let dy = p.lat - c.latitude, dx = (p.lon - c.longitude) * cosL
                let d = dy * dy + dx * dx
                if d < bd { bd = d; best = k }
            }
            cb(best)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let l = overlay as? SpeedLine {
                let r = MKPolylineRenderer(polyline: l)
                r.strokeColor = l.color; r.lineWidth = 5; r.lineCap = .round; r.lineJoin = .round
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }
        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let e = annotation as? EndPin {
                let v = MKMarkerAnnotationView(annotation: e, reuseIdentifier: "end")
                v.markerTintColor = e.dep ? UIColor(red: 0.18, green: 0.48, blue: 1, alpha: 1) : UIColor(red: 0.90, green: 0.22, blue: 0.23, alpha: 1)
                v.glyphImage = UIImage(systemName: e.dep ? "flag.fill" : "flag.checkered")
                v.titleVisibility = .visible; v.canShowCallout = false
                return v
            }
            if let e = annotation as? MaxPin {
                let v = MKMarkerAnnotationView(annotation: e, reuseIdentifier: "max")
                v.markerTintColor = UIColor(red: 0.45, green: 0.25, blue: 0.95, alpha: 1)
                v.glyphImage = UIImage(systemName: "play.fill")
                v.titleVisibility = .visible; v.canShowCallout = false; v.displayPriority = .required; v.isEnabled = false
                return v
            }
            if let e = annotation as? EventPin {
                let v = MKMarkerAnnotationView(annotation: e, reuseIdentifier: "ev")
                v.markerTintColor = e.color; v.glyphImage = UIImage(systemName: e.symbol)
                v.titleVisibility = .hidden; v.canShowCallout = true; v.displayPriority = .defaultHigh
                return v
            }
            guard annotation is CarPin else { return nil }
            let v = MKAnnotationView(annotation: annotation, reuseIdentifier: "car")
            let d: CGFloat = 22
            let img = UIGraphicsImageRenderer(size: CGSize(width: d, height: d)).image { _ in
                UIColor.white.setFill(); UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: d, height: d)).fill()
                UIColor(red: 0.18, green: 0.48, blue: 1, alpha: 1).setFill(); UIBezierPath(ovalIn: CGRect(x: 3, y: 3, width: d - 6, height: d - 6)).fill()
            }
            v.image = img; v.canShowCallout = false; v.layer.zPosition = 10
            return v
        }
    }
}

/// One reading that can be shown in the replay (Android ReplaySigs).
struct ReplaySig: Identifiable {
    let key: String
    let group: String
    let name: String
    let unit: String
    let dec: Int
    let vals: [Double?]
    var count: Int { vals.filter { $0 != nil }.count }
    var id: String { key }
    static let colors: [Color] = [Color(red: 0.18, green: 0.61, blue: 1), Color(red: 1, green: 0.70, blue: 0), Color(red: 0.18, green: 0.74, blue: 0.52), Color(red: 0.90, green: 0.22, blue: 0.23),
                                  Color(red: 0.56, green: 0.42, blue: 1), Color(red: 0, green: 0.83, blue: 0.91), Color(red: 1, green: 0.54, blue: 0.24), Color(red: 0.91, green: 0.36, blue: 0.66)]
    static let MAX = 8

    static func build(_ pts: [TrackPoint], _ limits: [Int?]?) -> [ReplaySig] {
        var out: [ReplaySig] = []
        out.append(ReplaySig(key: "spd", group: "Standard OBD-II", name: "Vehicle Speed Sensor", unit: "km/h", dec: 0, vals: pts.map { $0.speed }))
        out.append(ReplaySig(key: "rpm", group: "Standard OBD-II", name: "Engine RPM", unit: "rpm", dec: 0, vals: pts.map { $0.rpm > 0 ? $0.rpm : nil }))
        if pts.contains(where: { $0.gps != nil }) { out.append(ReplaySig(key: "gps", group: "Misc.", name: "GPS speed", unit: "km/h", dec: 0, vals: pts.map { $0.gps })) }
        if let l = limits, l.contains(where: { $0 != nil }) {
            out.append(ReplaySig(key: "lim", group: "Misc.", name: "Road speed limit", unit: "km/h", dec: 0, vals: pts.indices.map { i in i < l.count ? l[i].map(Double.init) : nil }))
        }
        var ids = Set<String>()
        for p in pts { for k in (p.pids ?? [:]).keys { ids.insert(k) } }
        for k in ids.sorted(by: { (Int($0, radix: 16) ?? 0) < (Int($1, radix: 16) ?? 0) }) {
            let vals = pts.map { $0.pids?[k] }
            if k == "FFA1" { out.append(ReplaySig(key: "p" + k, group: "Misc.", name: "Altitude (GPS)", unit: "m", dec: 0, vals: vals)); continue }
            if k == "FFA2" { out.append(ReplaySig(key: "p" + k, group: "Misc.", name: "Noise level", unit: "dB", dec: 0, vals: vals)); continue }
            // only one-byte OBD-II PIDs have a name; anything bigger (pseudo or extended keys) must not be forced into UInt8
            let d = Int(k, radix: 16).flatMap { UInt8(exactly: $0) }.flatMap { Pids.byId[$0] }
            out.append(ReplaySig(key: "p" + k, group: d == nil ? "Misc." : "Standard OBD-II", name: d?.name ?? ("PID " + k), unit: d?.unit ?? "", dec: d?.decimals ?? 1, vals: vals))
        }
        return out.filter { $0.count > 0 }.sorted { $0.count > $1.count }
    }

    static func conv(_ v: Double, _ unit: String, _ imp: Bool) -> (Double, String) {
        guard imp else { return (v, unit) }
        switch unit {
        case "km/h": return (v * 0.621371, "mph")
        case "°C": return (v * 9 / 5 + 32, "°F")
        case "kPa": return (v * 0.145038, "psi")
        case "km": return (v * 0.621371, "mi")
        default: return (v, unit)
        }
    }
    static func fmt(_ v: Double, _ dec: Int) -> String { dec <= 0 || abs(v) >= 1000 ? String(format: "%.0f", v) : String(format: "%.\(dec)f", v) }
}

/// Lines of the chosen readings around the replay position with a cursor at "now"; drag to move the replay.
struct ReplayGraphView: View {
    let sigs: [ReplaySig]
    let cursor: Int
    let focus: Int
    let imperial: Bool
    let times: [Double]
    let seek: (Int) -> Void
    @State var dragStart: Int?
    let window = 120

    func range(_ s: ReplaySig) -> (Double, Double) {
        let v = s.vals.compactMap { $0 }
        let lo = v.min() ?? 0, hi = v.max() ?? 1
        return (lo, hi > lo ? hi : lo + 1)
    }

}

/// Driving replay (same layout as the Android app): map with the player, limit sign you can correct, 3D view,
/// Drive Data panel (graph or text of any recorded reading), speed legend and the events of the drive.
struct TripReplayView: View {
    let trip: Trip
    let points: [TrackPoint]
    init(trip: Trip, points: [TrackPoint], startFrac: Double = 0) {
        self.trip = trip; self.points = points
        _frac = State(initialValue: startFrac)
    }
    @EnvironmentObject var store: Store
    @StateObject var road = RoadAssist.shared
    @State var limits: [Int?]? = nil
    @State var frac = 0.0
    @State var playing = false
    @State var tilt = false
    @State var textMode = false
    @State var focus = 0
    @State var picking = false
    @State var correcting = false
    @State var sigs: [ReplaySig] = []
    @AppStorage("replaySpeed") var mul = 3
    @AppStorage("replaySel") var selRaw = ""
    @AppStorage("replayImperial") var imperial = false
    let speeds = [1, 3, 7, 9, 11]
    let tick = Timer.publish(every: 0.06, on: .main, in: .common).autoconnect()

    var idx: Int { min(points.count - 1, max(0, Int((frac * Double(points.count - 1)).rounded(.down)))) }
    var dur: Double { max(10, (points.last?.t ?? 0) - (points.first?.t ?? 0)) }
    var events: [DriveEvent] { TripEvents.analyze(points, limit: Double(store.vehicle.speedAlert)) }

    var shown: [ReplaySig] {
        let keys = selRaw.split(separator: ",").map(String.init)
        let sel = keys.compactMap { k in sigs.first { $0.key == k } }
        let base = sel.isEmpty ? sigs.filter { $0.key == "spd" || $0.key == "rpm" } : sel
        return Array(base.prefix(ReplaySig.MAX))
    }

    func limitHere() -> Int? {
        guard !points.isEmpty else { return nil }
        let p = points[idx]
        let stored: Int? = (limits != nil && idx < limits!.count) ? limits![idx] : p.lim
        return road.limitAt(p.lat, p.lon, stored: stored)
    }

    // MARK: map + player

    // MARK: Drive Data

    func valueText(_ sg: ReplaySig) -> String {
        guard idx < sg.vals.count, let v = sg.vals[idx] else { return "-" }
        let c = ReplaySig.conv(v, sg.unit, imperial)
        return ReplaySig.fmt(c.0, sg.dec) + (c.1.isEmpty ? "" : " " + c.1)
    }

    // MARK: limit correction

    /// The part of the drive that is one road: continuous points on the same heading, back and forward from here.
    func stretch(_ i: Int) -> [(Double, Double)] {
        func ok(_ p: TrackPoint, _ q: TrackPoint) -> Bool { RoadGeo.meters(p.lat, p.lon, q.lat, q.lon) < 400 && abs(q.t - p.t) < 90 }
        var ref: Double? = nil
        for k in [i + 1, i - 1] where k >= 0 && k < points.count && ok(points[i], points[k]) && RoadGeo.meters(points[i].lat, points[i].lon, points[k].lat, points[k].lon) > 3 {
            ref = k > i ? RoadGeo.bearing(points[i].lat, points[i].lon, points[k].lat, points[k].lon) : RoadGeo.bearing(points[k].lat, points[k].lon, points[i].lat, points[i].lon)
            break
        }
        var out: [(Double, Double)] = [(points[i].lat, points[i].lon)]
        for dir in [1, -1] {
            var k = i + dir
            while k >= 0 && k < points.count && ok(points[k - dir], points[k]) {
                let a = dir > 0 ? points[k - 1] : points[k], b = dir > 0 ? points[k] : points[k + 1]
                if RoadGeo.meters(a.lat, a.lon, b.lat, b.lon) > 3, let r = ref, RoadGeo.angDiff(RoadGeo.bearing(a.lat, a.lon, b.lat, b.lon), r) > 35 { break }
                out.append((points[k].lat, points[k].lon))
                k += dir
            }
        }
        return out
    }

    func correct(_ v: Int?) {
        let p = points[idx]
        if let w = road.wayNear(p.lat, p.lon) { road.setFix(w, v) }
        road.setSpan(stretch(idx), v)
        Task {
            let l = await RoadAssist.shared.limits(for: points)
            limits = l
            sigs = ReplaySig.build(points, l)
        }
    }
}

/// Full-screen "Data to display": search, request counts, tick boxes, change unit, Save (Android pickData).
struct DataPicker: View {
    let sigs: [ReplaySig]
    @Binding var selRaw: String
    @Binding var imperial: Bool
    @Environment(\.dismiss) var dismiss
    @State var chosen: [String] = []
    @State var q = ""
    @State var note = ""

    func toggle(_ k: String) {
        if let i = chosen.firstIndex(of: k) { chosen.remove(at: i); note = "" }
        else if chosen.count >= ReplaySig.MAX { note = "at most \(ReplaySig.MAX) at a time" }
        else { chosen.append(k); note = "" }
    }
}
