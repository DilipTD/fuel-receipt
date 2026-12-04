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

/// Route drawn in segments coloured by speed (green slow, orange medium, red fast). Optional moving car marker.
struct RouteMap: UIViewRepresentable {
    let points: [TrackPoint]
    var marker: Int? = nil
    var follow = false
    var interactive = true
    var limits: [Int?]? = nil

    func makeUIView(context: Context) -> MKMapView {
        let m = MKMapView()
        m.delegate = context.coordinator
        m.overrideUserInterfaceStyle = .light
        m.pointOfInterestFilter = .excludingAll
        m.isScrollEnabled = interactive; m.isZoomEnabled = interactive; m.isRotateEnabled = false; m.isPitchEnabled = false
        return m
    }

    static func band(_ s: Double) -> Int { s <= 40 ? 0 : s <= 80 ? 1 : 2 }
    static func band(_ s: Double, limit: Int?) -> Int {
        guard let l = limit, l > 0 else { return band(s) }
        return s <= Double(l) * 1.02 ? 0 : s <= Double(l) * 1.12 ? 1 : 2
    }
    static let colors: [UIColor] = [UIColor(red: 0.18, green: 0.74, blue: 0.52, alpha: 1), UIColor(red: 1, green: 0.70, blue: 0, alpha: 1), UIColor(red: 0.90, green: 0.22, blue: 0.23, alpha: 1)]

    func updateUIView(_ m: MKMapView, context: Context) {
        guard points.count >= 2 else { return }
        let key = limits?.count ?? -1
        if key != context.coordinator.limitsKey { m.removeOverlays(m.overlays); context.coordinator.limitsKey = key }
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
            if interactive {
                let a = MKPointAnnotation(); a.title = "Dep. " + Date(timeIntervalSince1970: points.first!.t).text("HH:mm")
                a.coordinate = CLLocationCoordinate2D(latitude: points.first!.lat, longitude: points.first!.lon)
                let z = MKPointAnnotation(); z.title = "Arr. " + Date(timeIntervalSince1970: points.last!.t).text("HH:mm")
                z.coordinate = CLLocationCoordinate2D(latitude: points.last!.lat, longitude: points.last!.lon)
                m.addAnnotations([a, z])
            }
            var rect = MKMapRect.null
            for p in points { rect = rect.union(MKMapRect(origin: MKMapPoint(CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)), size: MKMapSize(width: 0, height: 0))) }
            m.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 40, left: 36, bottom: 40, right: 36), animated: false)
        }
        if let k = marker, k >= 0, k < points.count {
            let c = CLLocationCoordinate2D(latitude: points[k].lat, longitude: points[k].lon)
            if let pin = context.coordinator.pin { pin.coordinate = c }
            else { let p = CarPin(); p.coordinate = c; context.coordinator.pin = p; m.addAnnotation(p) }
            if follow { m.setCenter(c, animated: false) }
        }
    }

    func makeCoordinator() -> Coord { Coord() }

    final class Coord: NSObject, MKMapViewDelegate {
        var pin: CarPin?
        var limitsKey = -2
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let l = overlay as? SpeedLine {
                let r = MKPolylineRenderer(polyline: l)
                r.strokeColor = l.color; r.lineWidth = 5; r.lineCap = .round; r.lineJoin = .round
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }
        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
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

/// Driving replay: a car marker moves along the route with live speed / rpm / distance.
struct TripReplayView: View {
    let trip: Trip
    let points: [TrackPoint]
    @State private var limits: [Int?]? = nil
    @State private var frac = 0.0
    @State private var playing = false
    @State private var mul = 4.0
    @State private var follow = true
    @State private var cum: [Double] = []
    private let tick = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()

    private var idx: Int { min(points.count - 1, max(0, Int(frac * Double(points.count - 1)))) }
    private var dur: Double { max(1, (points.last?.t ?? 0) - (points.first?.t ?? 0)) }

    var body: some View {
        let p = points[idx]
        let band = RouteMap.band(p.speed, limit: (limits != nil && idx < limits!.count) ? limits![idx] : nil)
        let col = [Theme.good, Theme.warn, Theme.bad][band]
        VStack(spacing: 0) {
            RouteMap(points: points, marker: idx, follow: follow, limits: limits).ignoresSafeArea(edges: .top)
            VStack(spacing: 12) {
                HStack(alignment: .lastTextBaseline) {
                    Text(String(format: "%.0f", Units.speed(p.speed))).font(.system(size: 54, weight: .bold, design: .rounded)).foregroundColor(col)
                    Text(Units.speedLabel).font(.system(size: 16)).foregroundColor(Theme.dim)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Date(timeIntervalSince1970: p.t).text("HH:mm:ss")).font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                        Text(String(format: "%.0f rpm · %.2f %@", p.rpm, Units.dist(idx < cum.count ? cum[idx] : 0), Units.distLabel)).font(.system(size: 12)).foregroundColor(Theme.dim)
                    }
                }
                Slider(value: $frac, in: 0...1) { e in if e { playing = false } }.tint(Theme.acc)
                HStack(spacing: 10) {
                    Button { if frac >= 0.999 { frac = 0 }; playing.toggle() } label: {
                        Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 20)).frame(width: 52, height: 40)
                            .background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    ForEach([1.0, 4.0, 10.0, 30.0], id: \.self) { m in
                        Text("\(Int(m))×").font(.system(size: 13, weight: .bold)).frame(maxWidth: .infinity).frame(height: 40)
                            .background(mul == m ? Theme.acc.opacity(0.3) : Theme.card).foregroundColor(mul == m ? .white : Theme.dim)
                            .clipShape(RoundedRectangle(cornerRadius: 12)).onTapGesture { mul = m }
                    }
                    Image(systemName: follow ? "location.fill" : "location").frame(width: 44, height: 40).background(Theme.card)
                        .foregroundColor(follow ? Theme.acc : Theme.dim).clipShape(RoundedRectangle(cornerRadius: 12)).onTapGesture { follow.toggle() }
                }
            }
            .padding(16).background(Theme.bg)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Driving replay").navigationBarTitleDisplayMode(.inline)
        .onAppear { cum = TripEvents.cumulativeKm(points) }
        .task { limits = await RoadAssist.shared.limits(for: points) }
        .onReceive(tick) { _ in
            guard playing else { return }
            frac += 0.1 * mul / dur
            if frac >= 1 { frac = 1; playing = false }
        }
    }
}
