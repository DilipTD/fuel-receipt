import SwiftUI
import MapKit
import Charts

struct TripsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var rec: Recorder

    private var groups: [(String, [Trip])] {
        let d = Dictionary(grouping: store.trips) { $0.start.text("yyyy-MM-dd") }
        return d.keys.sorted(by: >).map { (d[$0]![0].start.text("EEE, dd MMM"), d[$0]!.sorted { $0.start > $1.start }) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                CardBox {
                    HStack {
                        sum("Distance", Units.distText(store.trips.reduce(0) { $0 + $1.distanceKm }, 0))
                        sum("Drives", "\(store.trips.count)")
                        sum("Economy", store.avgEconomy().map { String(format: "%.1f km/L", $0) } ?? "--")
                    }
                    HStack(spacing: 10) {
                        Button { rec.startManual() } label: { btn("Start", "play.fill", Theme.good) }.disabled(rec.active)
                        Button { rec.stopManual() } label: { btn("Stop", "stop.fill", Theme.bad) }.disabled(!rec.active)
                    }
                    if rec.active { Text("Recording · " + Units.distText(rec.liveKm, 2)).font(.system(size: 13)).foregroundColor(Theme.warn) }
                    else { Text("Drives start by themselves when the car moves faster than 8 km/h.").font(.system(size: 12)).foregroundColor(Theme.dim) }
                }
                if store.trips.isEmpty {
                    CardBox { Text("No drives yet. Allow location access and drive – trips are recorded automatically.").foregroundColor(Theme.dim).font(.system(size: 14)) }
                }
                ForEach(groups, id: \.0) { day, list in
                    HStack {
                        Text(day).font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                        Spacer()
                        Text("\(list.count) drives · " + Units.distText(list.reduce(0) { $0 + $1.distanceKm })).font(.system(size: 12)).foregroundColor(Theme.dim)
                    }.padding(.top, 6)
                    ForEach(list) { t in
                        NavigationLink { TripDetailView(trip: t) } label: { row(t) }
                    }
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Drives")
    }

    private func sum(_ t: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t).font(.system(size: 12)).foregroundColor(Theme.dim)
            Text(v).font(.system(size: 18, weight: .bold)).foregroundColor(.white)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func btn(_ t: String, _ icon: String, _ c: Color) -> some View {
        Label(t, systemImage: icon).font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(c).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func row(_ t: Trip) -> some View {
        CardBox {
            HStack(alignment: .firstTextBaseline) {
                Text(String(format: "%.2f", Units.dist(t.distanceKm))).font(.system(size: 30, weight: .bold)).foregroundColor(Theme.acc)
                Text(Units.distLabel).font(.system(size: 18, weight: .bold)).foregroundColor(Theme.dim)
                Spacer()
                Text((t.kmpl.map { String(format: "%.1f km/L", $0) } ?? "–") + (t.fuelL > 0 ? " · " + store.vehicle.currency + String(format: "%.0f", t.fuelL * store.vehicle.fuelPrice) : ""))
                    .font(.system(size: 12.5)).foregroundColor(Theme.dim)
            }
            Label("\(t.start.text("HH:mm")) ~ \(t.end.text("HH:mm")) (\(Int(t.durationS / 60)) min)", systemImage: "clock").font(.system(size: 14)).foregroundColor(.white)
            Label("Top " + String(format: "%.0f %@", Units.speed(t.maxSpeed), Units.speedLabel) + " · Odometer " + String(format: "%.0f", Units.dist(t.odoStart)) + " " + Units.distLabel, systemImage: "flag").font(.system(size: 13)).foregroundColor(Theme.dim)
        }
    }
}

struct TripDetailView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let trip: Trip
    @State private var points: [TrackPoint] = []
    @State private var confirm = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Text(trip.start.text("EEE, dd MMM yyyy")).font(.system(size: 26, weight: .bold)).foregroundColor(.white).frame(maxWidth: .infinity, alignment: .leading)
                if points.count >= 2 {
                    RouteMap(points: points).frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    HStack(spacing: 14) {
                        legend("≤ 40", Theme.good); legend("40–80", Theme.warn); legend("> 80", Theme.bad)
                        Spacer()
                    }
                }
                CardBox {
                    row("Departure", trip.start.text("HH:mm"))
                    row("Arrival", trip.end.text("HH:mm"))
                    row("Time", "\(Int(trip.durationS / 60)) min")
                    row("Distance", Units.distText(trip.distanceKm, 2))
                    row("Average speed (moving)", String(format: "%.0f %@", Units.speed(trip.avgSpeed), Units.speedLabel))
                    row("Top speed", String(format: "%.0f %@", Units.speed(trip.maxSpeed), Units.speedLabel))
                    row("Idle time", "\(Int(trip.idleS / 60)) min")
                    row("Odometer on departure", Units.distText(trip.odoStart, 0))
                    row("Odometer on arrival", Units.distText(trip.odoStart + trip.distanceKm, 0))
                    if let e = trip.kmpl { row("Economy", String(format: "%.1f km/L", e)) }
                    if trip.fuelL > 0 { row("Fuel (estimated)", String(format: "%.2f L · %@%.0f", trip.fuelL, store.vehicle.currency, trip.fuelL * store.vehicle.fuelPrice)) }
                }
                if points.count >= 2 {
                    CardBox {
                        Text("Speed (\(Units.speedLabel))").font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                        Chart {
                            ForEach(Array(points.enumerated()), id: \.offset) { i, p in
                                LineMark(x: .value("Minutes", (p.t - (points.first?.t ?? 0)) / 60), y: .value("Speed", Units.speed(p.speed)))
                                    .foregroundStyle(Theme.acc)
                            }
                        }.frame(height: 160)
                    }
                }
                HStack(spacing: 10) {
                    if let u = store.csv(for: trip) { ShareLink(item: u) { Label("Export CSV", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity).padding(.vertical, 10).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 12)) } }
                    Button(role: .destructive) { confirm = true } label: { Label("Delete", systemImage: "trash").frame(maxWidth: .infinity).padding(.vertical, 10).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 12)) }
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Trip details")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { points = store.track(trip.id) }
        .confirmationDialog("Delete this drive?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Delete drive", role: .destructive) { store.delete(trip: trip); dismiss() }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(k).foregroundColor(Theme.dim); Spacer(); Text(v).foregroundColor(.white).bold() }.font(.system(size: 14)).padding(.vertical, 2)
    }

    private func legend(_ t: String, _ c: Color) -> some View {
        HStack(spacing: 5) { Circle().fill(c).frame(width: 9, height: 9); Text(t).font(.system(size: 12)).foregroundColor(Theme.dim) }
    }
}

final class SpeedLine: MKPolyline { var color: UIColor = .systemGreen }

/// Route drawn in segments coloured by speed (green slow, orange medium, red fast).
struct RouteMap: UIViewRepresentable {
    let points: [TrackPoint]

    func makeUIView(context: Context) -> MKMapView {
        let m = MKMapView()
        m.delegate = context.coordinator
        m.overrideUserInterfaceStyle = .light
        m.pointOfInterestFilter = .excludingAll
        return m
    }

    static func band(_ s: Double) -> Int { s <= 40 ? 0 : s <= 80 ? 1 : 2 }
    static let colors: [UIColor] = [UIColor(red: 0.18, green: 0.74, blue: 0.52, alpha: 1), UIColor(red: 1, green: 0.70, blue: 0, alpha: 1), UIColor(red: 0.90, green: 0.22, blue: 0.23, alpha: 1)]

    func updateUIView(_ m: MKMapView, context: Context) {
        guard m.overlays.isEmpty, points.count >= 2 else { return }
        var i = 0
        while i < points.count - 1 {
            let b = RouteMap.band(points[i + 1].speed)
            var j = i + 1
            while j < points.count - 1 && RouteMap.band(points[j + 1].speed) == b { j += 1 }
            var coords = points[i...j].map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
            let line = SpeedLine(coordinates: &coords, count: coords.count)
            line.color = RouteMap.colors[b]
            m.addOverlay(line)
            i = j
        }
        let a = MKPointAnnotation(); a.title = "Dep. " + Date(timeIntervalSince1970: points.first!.t).text("HH:mm")
        a.coordinate = CLLocationCoordinate2D(latitude: points.first!.lat, longitude: points.first!.lon)
        let z = MKPointAnnotation(); z.title = "Arr. " + Date(timeIntervalSince1970: points.last!.t).text("HH:mm")
        z.coordinate = CLLocationCoordinate2D(latitude: points.last!.lat, longitude: points.last!.lon)
        m.addAnnotations([a, z])
        var rect = MKMapRect.null
        for p in points { rect = rect.union(MKMapRect(origin: MKMapPoint(CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)), size: MKMapSize(width: 0, height: 0))) }
        m.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 50, left: 40, bottom: 50, right: 40), animated: false)
    }

    func makeCoordinator() -> Coord { Coord() }

    final class Coord: NSObject, MKMapViewDelegate {
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let l = overlay as? SpeedLine {
                let r = MKPolylineRenderer(polyline: l)
                r.strokeColor = l.color; r.lineWidth = 5; r.lineCap = .round; r.lineJoin = .round
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }
    }
}
