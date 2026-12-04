import SwiftUI
import MapKit
import Charts

struct TripRow: View {
    @EnvironmentObject var store: Store
    let t: Trip
    @State private var pts: [TrackPoint] = []
    @State private var lim: [Int?]? = nil

    private func econLine(_ t: Trip) -> String {
        let e: String = t.kmpl.map { String(format: "%.1f km/L", $0) } ?? "–"
        if t.fuelL <= 0 { return e }
        let cost: String = store.vehicle.currency + String(format: "%.0f", t.fuelL * store.vehicle.fuelPrice)
        return e + " · " + cost
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if pts.count > 1 {
                RouteMap(points: pts, interactive: false, limits: lim).frame(height: 110).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).allowsHitTesting(false)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(String(format: "%.2f", Units.dist(t.distanceKm))).font(.system(size: 30, weight: .bold)).foregroundColor(Theme.acc)
                Text(Units.distLabel).font(.system(size: 18, weight: .bold)).foregroundColor(Theme.dim)
                Spacer()
                if let s = t.score { Pill(text: "Score \(s)", color: s >= 80 ? Theme.good : s >= 55 ? Theme.warn : Theme.bad) }
            }
            Label("\(t.start.text("HH:mm")) ~ \(t.end.text("HH:mm")) (\(Int(t.durationS / 60)) min)", systemImage: "clock").font(.system(size: 14)).foregroundColor(.white)
            HStack {
                Label("Top " + String(format: "%.0f %@", Units.speed(t.maxSpeed), Units.speedLabel), systemImage: "flag").font(.system(size: 13)).foregroundColor(Theme.dim)
                Spacer()
                Text(econLine(t))
                    .font(.system(size: 12.5)).foregroundColor(Theme.dim)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onAppear { if pts.isEmpty { pts = store.track(t.id) } }
        .task { if lim == nil { let p = store.track(t.id); if p.count > 1 { lim = await RoadAssist.shared.limits(for: p) } } }
    }
}

struct TripsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var rec: Recorder
    @State private var month = "All"

    private var months: [String] {
        let m = Set(store.trips.map { $0.start.text("yyyy-MM") })
        return ["All"] + m.sorted(by: >)
    }
    private var list: [Trip] { month == "All" ? store.trips : store.trips.filter { $0.start.text("yyyy-MM") == month } }
    private var groups: [(String, [Trip])] {
        let d = Dictionary(grouping: list) { $0.start.text("yyyy-MM-dd") }
        return d.keys.sorted(by: >).map { (d[$0]![0].start.text("EEE, dd MMM"), d[$0]!.sorted { $0.start > $1.start }) }
    }

    var body: some View {
        let km = list.reduce(0) { $0 + $1.distanceKm }
        let litres = list.reduce(0) { $0 + $1.fuelL }
        let scores = list.compactMap { $0.score }
        ScrollView {
            LazyVStack(spacing: 10) {
                HStack(spacing: 10) {
                    StatTile(icon: "point.topleft.down.curvedto.point.bottomright.up", label: "Distance", value: Units.distText(km, 0), color: Theme.acc)
                    StatTile(icon: "car.fill", label: "Drives", value: "\(list.count)", color: Theme.cyan)
                    StatTile(icon: "leaf.fill", label: "Economy", value: litres > 0.1 ? String(format: "%.1f km/L", km / litres) : "--", color: Theme.good)
                }
                HStack(spacing: 10) {
                    StatTile(icon: "clock.fill", label: "Drive time", value: String(format: "%.1f h", list.reduce(0) { $0 + $1.durationS } / 3600), color: Theme.orange)
                    StatTile(icon: "creditcard.fill", label: "Fuel cost", value: store.vehicle.currency + String(format: "%.0f", litres * store.vehicle.fuelPrice), color: Theme.violet)
                    StatTile(icon: "shield.fill", label: "Avg score", value: scores.isEmpty ? "--" : "\(scores.reduce(0, +) / scores.count)", color: Theme.pink)
                }
                if months.count > 2 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(months, id: \.self) { m in
                                let on = m == month
                                Text(m == "All" ? "All" : (DateFormatter.monthKey.date(from: m)?.text("MMM yyyy") ?? m)).font(.system(size: 13, weight: on ? .bold : .regular))
                                    .foregroundColor(on ? .white : Theme.dim).padding(.horizontal, 14).padding(.vertical, 8)
                                    .background(on ? Theme.acc : Theme.card).clipShape(Capsule()).onTapGesture { month = m }
                            }
                        }
                    }
                }
                HStack(spacing: 10) {
                    Button { rec.startManual() } label: { btn("Start", "play.fill", Theme.good) }.disabled(rec.active)
                    Button { rec.stopManual() } label: { btn("Stop", "stop.fill", Theme.bad) }.disabled(!rec.active)
                }
                if rec.active { Text("Recording · " + Units.distText(rec.liveKm, 2)).font(.system(size: 13)).foregroundColor(Theme.warn).frame(maxWidth: .infinity, alignment: .leading) }
                else { Text("Drives start by themselves when the car moves faster than 8 km/h.").font(.system(size: 12)).foregroundColor(Theme.dim).frame(maxWidth: .infinity, alignment: .leading) }
                if list.isEmpty {
                    HStack(spacing: 12) {
                        IconBadge(icon: "point.topleft.down.curvedto.point.bottomright.up", color: Theme.acc, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No drives yet").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                            Text("Allow location access and drive – trips are recorded automatically").font(.system(size: 12)).foregroundColor(Theme.dim)
                        }
                        Spacer()
                    }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                ForEach(groups, id: \.0) { day, items in
                    HStack {
                        Text(day).font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                        Spacer()
                        Text("\(items.count) drives · " + Units.distText(items.reduce(0) { $0 + $1.distanceKm })).font(.system(size: 12)).foregroundColor(Theme.dim)
                    }.padding(.top, 6)
                    ForEach(items) { t in
                        NavigationLink { TripDetailView(trip: t) } label: { TripRow(t: t) }.buttonStyle(.plain)
                    }
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Drives")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func btn(_ t: String, _ icon: String, _ c: Color) -> some View {
        Label(t, systemImage: icon).font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(c).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

extension DateFormatter {
    static let monthKey: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM"; return f }()
}

struct TripDetailView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let trip: Trip
    @State private var points: [TrackPoint] = []
    @State private var confirm = false
    @State private var limits: [Int?]? = nil
    @State private var pdf: PDFItem?

    var body: some View {
        let events = TripEvents.analyze(points, limit: Double(store.vehicle.speedAlert))
        let score = trip.score ?? TripEvents.score(events, km: trip.distanceKm)
        ScrollView {
            VStack(spacing: 10) {
                Text(trip.start.text("EEE, dd MMM yyyy")).font(.system(size: 26, weight: .bold)).foregroundColor(.white).frame(maxWidth: .infinity, alignment: .leading)
                if points.count >= 2 {
                    RouteMap(points: points, limits: limits).frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    HStack(spacing: 14) {
                        if limits == nil { legend("≤ 40", Theme.good); legend("40–80", Theme.warn); legend("> 80", Theme.bad); Text("checking speed limits…").font(.system(size: 11)).foregroundColor(Theme.dim) } else { legend("within the limit", Theme.good); legend("up to +10 %", Theme.warn); legend("over the limit", Theme.bad) }
                        Spacer()
                    }
                    NavigationLink { TripReplayView(trip: trip, points: points) } label: {
                        Label("Driving replay", systemImage: "play.circle.fill").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                HStack(spacing: 10) {
                    StatTile(icon: "point.topleft.down.curvedto.point.bottomright.up", label: "Distance", value: Units.distText(trip.distanceKm, 2), color: Theme.acc)
                    StatTile(icon: "clock.fill", label: "Time", value: "\(Int(trip.durationS / 60)) min", color: Theme.cyan)
                    StatTile(icon: "shield.fill", label: "Drive score", value: "\(score)", color: score >= 80 ? Theme.good : score >= 55 ? Theme.warn : Theme.bad)
                }
                HStack(spacing: 10) {
                    StatTile(icon: "speedometer", label: "Avg speed", value: String(format: "%.0f %@", Units.speed(trip.avgSpeed), Units.speedLabel), color: Theme.orange)
                    StatTile(icon: "bolt.fill", label: "Top speed", value: String(format: "%.0f %@", Units.speed(trip.maxSpeed), Units.speedLabel), color: Theme.pink)
                    StatTile(icon: "leaf.fill", label: "Economy", value: trip.kmpl.map { String(format: "%.1f km/L", $0) } ?? "--", color: Theme.good)
                }
                CardBox {
                    row("Departure", trip.start.text("HH:mm"))
                    row("Arrival", trip.end.text("HH:mm"))
                    row("Idle time", "\(Int(trip.idleS / 60)) min")
                    row("Odometer on departure", Units.distText(trip.odoStart, 0))
                    row("Odometer on arrival", Units.distText(trip.odoStart + trip.distanceKm, 0))
                    if trip.fuelL > 0 { row("Fuel (estimated)", String(format: "%.2f L · %@%.0f", trip.fuelL, store.vehicle.currency, trip.fuelL * store.vehicle.fuelPrice)) }
                }
                if points.count >= 2 {
                    SectionTitle(text: "Speed", icon: "chart.xyaxis.line")
                    CardBox {
                        Text("Speed (\(Units.speedLabel))").font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                        Chart {
                            ForEach(Array(points.enumerated()), id: \.offset) { i, p in
                                LineMark(x: .value("Minutes", (p.t - (points.first?.t ?? 0)) / 60), y: .value("Speed", Units.speed(p.speed))).foregroundStyle(Theme.acc)
                            }
                        }.frame(height: 160)
                    }
                    SectionTitle(text: "Events on this drive (\(events.count))", icon: "flag.fill")
                    if events.isEmpty {
                        HStack(spacing: 12) {
                            IconBadge(icon: "checkmark.circle.fill", color: Theme.good, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Smooth drive").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                                Text("No over-speed, harsh braking or rapid acceleration events.").font(.system(size: 12)).foregroundColor(Theme.dim)
                            }
                            Spacer()
                        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    ForEach(events) { e in
                        HStack(spacing: 12) {
                            IconBadge(icon: e.icon, color: e.color, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.title).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                                Text(Date(timeIntervalSince1970: e.t).text("HH:mm:ss") + " · " + (e.kind == 0 ? String(format: "%.0f %@", Units.speed(e.value), Units.speedLabel) : String(format: "%.0f %@/s", Units.speed(e.value), Units.speedLabel)))
                                    .font(.system(size: 12)).foregroundColor(Theme.dim)
                            }
                            Spacer()
                        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                }
                Button {
                    if let u = TripReport.pdf(trip: trip, points: points, events: events, score: score, vehicle: store.vehicle) { pdf = PDFItem(url: u) }
                } label: { Label("PDF drive report", systemImage: "doc.richtext.fill").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12).background(Theme.violet).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12)) }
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
        .sheet(item: $pdf) { ShareSheet(items: [$0.url]) }
        .task { let p = store.track(trip.id); limits = await RoadAssist.shared.limits(for: p) }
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
