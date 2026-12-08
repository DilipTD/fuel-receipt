// ═══════════════════════════════════════════════════════════
// FILE: TripsView.swift
// WHAT: Drives page: trip list with filters, manual trip, trip detail and edit, speed bands.
// DEBUG: Manual trip fuel is estimated from Store.avgEconomy; cost shows 0 until a fill-up
//        exists.
// ═══════════════════════════════════════════════════════════

import SwiftUI
import UniformTypeIdentifiers
import MapKit
import Charts
import CoreLocation

// MARK: - Place names for the start and end of a drive (reverse geocoded once, then cached)

@MainActor
enum Places {
    private static var cache: [String: String] = UserDefaults.standard.dictionary(forKey: "placeNames") as? [String: String] ?? [:]
    private static let geo = CLGeocoder()
    private static var queue: [(String, CLLocation, (String) -> Void)] = []
    private static var busy = false

    static func cached(_ lat: Double, _ lon: Double) -> String? { cache[String(format: "%.4f,%.4f", lat, lon)] }

    static func name(_ lat: Double, _ lon: Double, _ done: @escaping (String) -> Void) {
        let key = String(format: "%.4f,%.4f", lat, lon)
        if let c = cache[key] { done(c); return }
        queue.append((key, CLLocation(latitude: lat, longitude: lon), done)); next()
    }
    private static func next() {
        guard !busy, !queue.isEmpty else { return }
        busy = true
        let (key, loc, done) = queue.removeFirst()
        geo.reverseGeocodeLocation(loc) { pl, _ in
            Task { @MainActor in
                let p = pl?.first
                let parts = [p?.name, p?.subLocality ?? p?.locality].compactMap { $0 }.filter { !$0.isEmpty }
                var seen = Set<String>()
                let s = parts.filter { seen.insert($0).inserted }.joined(separator: ", ")
                let txt = s.isEmpty ? String(format: "%.4f, %.4f", loc.coordinate.latitude, loc.coordinate.longitude) : s
                cache[key] = txt; UserDefaults.standard.set(cache, forKey: "placeNames")
                done(txt); busy = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { next() }
            }
        }
    }
}

// MARK: - Period filter (same choices as the Android app)

enum TripFilter {
    static let names = ["All time", "Year-To-Date", "Previous year", "This month", "Previous month", "Last 30 days", "Last 3 months",
                        "Last 6 months", "Last 12 months", "Today", "Yesterday", "Since last fill-up"]
    @MainActor static func range(_ i: Int, _ store: Store) -> (Date, Date) {
        let c = Calendar.current, now = Date(), day = c.startOfDay(for: now), inf = Date.distantFuture
        let yearStart = c.date(from: c.dateComponents([.year], from: now)) ?? day
        let monthStart = c.date(from: c.dateComponents([.year, .month], from: now)) ?? day
        switch i {
        case 1: return (yearStart, inf)
        case 2: return (c.date(byAdding: .year, value: -1, to: yearStart) ?? yearStart, yearStart)
        case 3: return (monthStart, inf)
        case 4: return (c.date(byAdding: .month, value: -1, to: monthStart) ?? monthStart, monthStart)
        case 5: return (now.addingTimeInterval(-30 * 86400), inf)
        case 6: return (c.date(byAdding: .month, value: -3, to: day) ?? day, inf)
        case 7: return (c.date(byAdding: .month, value: -6, to: day) ?? day, inf)
        case 8: return (c.date(byAdding: .month, value: -12, to: day) ?? day, inf)
        case 9: return (day, inf)
        case 10: return (c.date(byAdding: .day, value: -1, to: day) ?? day, day)
        case 11: return (store.fuel.map { $0.date }.max() ?? .distantPast, inf)
        default: return (.distantPast, inf)
        }
    }
    static func describe(_ i: Int, _ r: (Date, Date), _ n: Int) -> String {
        let span: String
        if i == 0 { span = "All drives" }
        else if i == 11 && r.0 == .distantPast { span = "No fill-up logged yet – showing all drives" }
        else if r.1 == .distantFuture { span = r.0.text("dd MMM yyyy") + " – now" }
        else { span = r.0.text("dd MMM yyyy") + " – " + r.1.addingTimeInterval(-1).text("dd MMM yyyy") }
        return "\(span) · \(n) drive\(n == 1 ? "" : "s")"
    }
}

// MARK: - Drive card in the list

struct TripRow: View {
    @EnvironmentObject var store: Store
    let t: Trip
    var onShare: () -> Void = {}
    var onPlay: () -> Void = {}
    @State private var pts: [TrackPoint] = []
    @State private var lim: [Int?]? = nil
    @State private var dep = "…"
    @State private var arr = "…"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                if pts.count > 1 {
                    RouteMap(points: pts, interactive: false, limits: lim).allowsHitTesting(false)
                } else { Theme.bg.opacity(0.5) }
                HStack(spacing: 5) { Image(systemName: "clock").font(.system(size: 10)); Text(timeRange).font(.system(size: 11.5, weight: .semibold)) }
                    .foregroundColor(.white).padding(.horizontal, 9).padding(.vertical, 5).background(.ultraThinMaterial).clipShape(Capsule()).padding(8)
                HStack(spacing: 8) {
                    Spacer()
                    Button { onShare() } label: { Image(systemName: "square.and.arrow.up").font(.system(size: 14, weight: .semibold)).foregroundColor(.white).frame(width: 34, height: 34).background(.ultraThinMaterial).clipShape(Circle()) }
                    Button { onPlay() } label: { Image(systemName: "play.fill").font(.system(size: 13, weight: .semibold)).foregroundColor(.white).frame(width: 34, height: 34).background(.ultraThinMaterial).clipShape(Circle()) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(8)
            }.frame(height: 130).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            HStack(spacing: 6) {
                Text(title).font(.system(size: 16, weight: .bold)).foregroundColor(.white).lineLimit(1)
                if t.fav == true { Image(systemName: "star.fill").font(.system(size: 12)).foregroundColor(Theme.acc) }
                Spacer()
            }
            place(Theme.good, dep)
            place(Theme.bad, arr)
            HStack {
                stat(String(format: "%.1f", Units.dist(t.distanceKm)), Units.distLabel, "DISTANCE")
                Spacer(); stat("\(Int(t.durationS / 60))m", "", "DURATION")
                Spacer(); stat(String(format: "%.0f", Units.speed(t.maxSpeed)), Units.speedLabel, "MAX")
            }.padding(.top, 2)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onAppear {
            if pts.isEmpty { pts = store.track(t.id) }
            if let a = pts.first, let b = pts.last { Places.name(a.lat, a.lon) { dep = $0 }; Places.name(b.lat, b.lon) { arr = $0 } } else { dep = "No GPS"; arr = "No GPS" }
        }
        .task { if lim == nil { let p = store.track(t.id); if p.count > 1 { lim = await RoadAssist.shared.limits(for: p) } } }
    }

    private var title: String { t.name ?? ("Trip " + t.start.text("dd MMM yy HH:mm")) }
    private var timeRange: String { t.start.text("h:mm a") + " - " + t.end.text("h:mm a") }
    private func place(_ c: Color, _ s: String) -> some View {
        HStack(spacing: 8) { Circle().fill(c).frame(width: 7, height: 7); Text(s.loc).font(.system(size: 12.5)).foregroundColor(Theme.dim).lineLimit(1) }
    }
    private func stat(_ v: String, _ u: String, _ cap: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 2) { Text(v).font(.system(size: 20, weight: .bold)).foregroundColor(.white); Text(u).font(.system(size: 10)).foregroundColor(Theme.dim) }
            Text(cap.loc).font(.system(size: 9.5, weight: .semibold)).foregroundColor(Theme.dim)
        }
    }
}

// MARK: - Drives page

/// Start/Stop buttons and the live recording line. Lives in its own view so the 1-2 updates per second
/// while driving redraw only this bar, not the whole (long) list of drives.
private struct RecordingBar: View {
    @EnvironmentObject var rec: Recorder
    private func btn(_ t: String, _ c: Color) -> some View {
        Text(LocalizedStringKey(t)).font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 11).background(c).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
    }
    private var line: String {
        let a: String = "● Recording   " + Units.distText(rec.liveKm, 2)
        let b: String = " · " + hms(Date().timeIntervalSince(rec.start))
        let c: String = " · max " + String(format: "%.0f %@", Units.speed(rec.maxSpeed), Units.speedLabel)
        let d: String = rec.liveScore.map { " · score \($0)" } ?? ""
        return a + b + c + d
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if rec.active {
                Text(line).font(.system(size: 13)).foregroundColor(.white).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14))
            }
            HStack(spacing: 10) {
                Button { rec.stopManual(); rec.startManual() } label: { btn("Start", Theme.good) }
                Button { rec.stopManual() } label: { btn("Stop", Theme.bad) }
            }
        }
    }
}

struct TripsView: View {
    @EnvironmentObject var store: Store
    @AppStorage("tripFilter") private var filter = 0
    @AppStorage("tripQuery") private var qRaw = ""
    @State private var share: PDFItem?
    @State private var adding = false
    @State private var confirmDelete: Trip?
    @State private var scroll = ScrollTracker()
    @State private var search = ""
    @State private var showFilter = false
    @State private var selecting = false
    @State private var selected: Set<UUID> = []
    @State private var importing = false
    @State private var playing: Trip?
    @State private var note: String?
    @State private var confirmBulk = false

    private var q: Binding<TripQuery> { Binding(get: { TripQuery.load(qRaw) }, set: { qRaw = $0.raw }) }

    var body: some View {
        let r = TripFilter.range(filter, store)
        let query = TripQuery.load(qRaw)
        let list = filtered(r, query)
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        CollapsingTitle(title: "Trips", tracker: scroll).id("top").trackScroll(scroll)
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass").foregroundColor(Theme.dim)
                            TextField("Search by name, city, date, note, tag...".loc, text: $search).foregroundColor(.white).autocorrectionDisabled()
                            if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(Theme.dim) } }
                        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                FilterChip(icon: query.sort.icon, text: query.sort.title)
                                FilterChip(icon: "clock.arrow.circlepath", text: TripFilter.names[min(filter, TripFilter.names.count - 1)])
                                if query.favOnly { FilterChip(icon: "star.fill", text: "Favorites") }
                                if !query.tags.isEmpty { FilterChip(icon: "tag.fill", text: query.tags.map { "#" + $0 }.joined(separator: " ")) }
                                if query.activeCount - (query.favOnly ? 1 : 0) - (query.tags.isEmpty ? 0 : 1) > 0 { FilterChip(icon: "slider.horizontal.3", text: "More filters") }
                            }
                        }
                        if let n = note { Text(n.loc).font(.system(size: 12.5)).foregroundColor(Theme.acc) }
                        RecordingBar()
                        if list.isEmpty {
                            HStack(spacing: 12) {
                                IconBadge(icon: "point.topleft.down.curvedto.point.bottomright.up", color: Theme.acc, size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(store.trips.isEmpty ? "No drives yet" : "No trips match").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                                    Text(store.trips.isEmpty ? "Trips are saved automatically" : "Change the search, period or filters").font(.system(size: 12)).foregroundColor(Theme.dim)
                                }
                                Spacer()
                            }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)).padding(.top, 14)
                        }
                        ForEach(groups(list), id: \.0) { day, items in
                            Text(day.loc).font(.system(size: 20, weight: .bold)).foregroundColor(.white).padding(.top, 14)
                            daySummary(items)
                            ForEach(items) { t in card(t) }
                        }
                    }.padding(.horizontal, 16).padding(.top, 16).padding(.bottom, selecting ? 150 : 120)
                }.coordinateSpace(name: "scrollSpace")
                if selecting { selectBar() } else { FloatingActions(proxy: proxy) { adding = true } }
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { BarTitle(title: "Trips", tracker: scroll) }
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button { selecting.toggle(); selected = []; note = nil } label: { GlassIcon(icon: "checkmark.circle", tint: selecting ? Theme.acc : .white, filled: selecting) }
                Button { showFilter = true } label: { GlassIcon(icon: "line.3.horizontal.decrease.circle", tint: query.activeCount > 0 ? Theme.acc : .white, filled: query.activeCount > 0) }
                Menu {
                    Button { selecting = true; selected = []; note = "Select two or more trips, then tap Merge." } label: { Label("Merge Trips", systemImage: "figure.walk") }
                    Button { importing = true } label: { Label("Import GPX", systemImage: "square.and.arrow.down") }
                    Button { if let u = exportAll(list) { share = PDFItem(url: u) } } label: { Label("Export CSV", systemImage: "square.and.arrow.up") }
                    Button { adding = true } label: { Label("Add Trip Manually", systemImage: "plus") }
                } label: { GlassIcon(icon: "ellipsis.circle") }
            }
        }
        .sheet(item: $share) { ShareSheet(items: [$0.url]) }
        .sheet(isPresented: $adding) { NavigationStack { ManualTripView() } }
        .sheet(isPresented: $showFilter) { TripFilterSheet(q: q, period: $filter, tags: allTags) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "gpx") ?? .xml, .xml, .data]) { res in
            if case .success(let u) = res { note = store.importGPX(u) ? "GPX imported as a new trip." : "That file has no usable route." }
        }
        .navigationDestination(isPresented: Binding(get: { playing != nil }, set: { if !$0 { playing = nil } })) {
            if let t = playing { TripReplayView(trip: t, points: store.track(t.id)) }
        }
        .confirmationDialog("Delete this drive?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let t = confirmDelete { store.delete(trip: t) }; confirmDelete = nil }
        } message: { Text(deleteMessage()) }
        .confirmationDialog("Delete \(selected.count) trips?", isPresented: $confirmBulk, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { for t in store.trips where selected.contains(t.id) { store.delete(trip: t) }; selected = []; selecting = false }
        }
    }

    private var allTags: [String] { Array(Set(store.trips.flatMap { $0.tags ?? [] })).sorted() }

    @ViewBuilder private func card(_ t: Trip) -> some View {
        if selecting {
            Button { if selected.contains(t.id) { selected.remove(t.id) } else { selected.insert(t.id) } } label: {
                TripRow(t: t).overlay(alignment: .topTrailing) {
                    Image(systemName: selected.contains(t.id) ? "checkmark.circle.fill" : "circle").font(.system(size: 24)).foregroundColor(selected.contains(t.id) ? Theme.acc : .white).padding(18)
                }
            }.buttonStyle(.plain)
        } else {
            SwipeDelete(onDelete: { confirmDelete = t }) {
                NavigationLink { TripDetailView(trip: t) } label: {
                    TripRow(t: t, onShare: { if let u = TripExport.gpx(t, store.track(t.id)) { share = PDFItem(url: u) } }, onPlay: { playing = t })
                }.buttonStyle(.plain)
            }
            .contextMenu { Button(role: .destructive) { confirmDelete = t } label: { Label("Delete drive", systemImage: "trash") } }
        }
    }

    private func selectBar() -> some View {
        HStack(spacing: 10) {
            Button { store.merge(selected); selected = []; selecting = false; note = "Trips merged." } label: { btn(Lf("Merge (%@)", "\(selected.count)"), selected.count > 1 ? Theme.acc : Theme.dim) }.disabled(selected.count < 2)
            Button { for id in selected { store.edit(id) { $0.fav = !($0.fav ?? false) } }; selected = []; selecting = false } label: { btn("Favorite", Theme.orange) }.disabled(selected.isEmpty)
            Button { confirmBulk = true } label: { btn("Delete", Theme.bad) }.disabled(selected.isEmpty)
        }.padding(.horizontal, 16).padding(.bottom, 14).padding(.top, 10).frame(maxWidth: .infinity).background(.ultraThinMaterial)
    }

    private func daySummary(_ items: [Trip]) -> some View {
        let km: Double = items.reduce(0.0) { $0 + $1.distanceKm }
        let secs: Double = items.reduce(0.0) { $0 + $1.durationS }
        let top: Double = items.map { $0.maxSpeed }.max() ?? 0
        return VStack(spacing: 6) {
            HStack {
                daySt(String(format: "%.1f", Units.dist(km)), Units.distLabel, "DISTANCE"); Spacer()
                daySt("\(Int(secs / 60))m", "", "DURATION"); Spacer()
                daySt(String(format: "%.0f", Units.speed(top)), Units.speedLabel, "TOP SPEED")
            }
            HStack { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1); Text(Lf(items.count == 1 ? "%@ trip" : "%@ trips", "\(items.count)")).font(.system(size: 10.5, weight: .semibold)).foregroundColor(Theme.acc).padding(.horizontal, 8).padding(.vertical, 2).background(Theme.acc.opacity(0.15)).clipShape(Capsule()); Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) }
        }.padding(.bottom, 4)
    }
    private func daySt(_ v: String, _ u: String, _ cap: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 2) { Text(v).font(.system(size: 18, weight: .bold)).foregroundColor(.white); Text(u).font(.system(size: 9.5)).foregroundColor(Theme.dim) }
            Text(cap.loc).font(.system(size: 9.5, weight: .semibold)).foregroundColor(Theme.dim)
        }
    }

    private func econText(_ km: Double, _ l: Double) -> String { l > 0 ? Units.econText(km / l) : "--" }

    private func filtered(_ r: (Date, Date), _ q: TripQuery) -> [Trip] { q.apply(store.trips.filter { $0.start >= r.0 && $0.start < r.1 }, search: search, store: store) }

    private func deleteMessage() -> String {
        guard let t = confirmDelete else { return "" }
        let when: String = t.start.text("EEE dd MMM, HH:mm")
        return when + " · " + String(format: "%.1f", t.distanceKm) + " km will be removed with its route."
    }

    private func groups(_ list: [Trip]) -> [(String, [Trip])] {
        var out: [(String, [Trip])] = []
        for t in list { let d = t.start.text("EEE/MMM/dd"); if out.last?.0 == d { out[out.count - 1].1.append(t) } else { out.append((d, [t])) } }
        return out
    }


    private func btn(_ t: String, _ c: Color) -> some View {
        Text(LocalizedStringKey(t)).font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 11).background(c).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func exportAll(_ list: [Trip]) -> URL? {
        var s = "start,end,duration_min,distance_km,fuel,economy_km_per_unit,cost,avg_kmh,max_kmh,max_rpm,idle_min,co2_kg,score,rapid_acc,hard_brake,sudden_brake,cornering,overspeed,overspeed_s,over_rev,best_0_100_s\n"
        let p = store.vehicle.fuelPrice
        for t in list {
            var c: [String] = []
            c.append(t.start.text("yyyy-MM-dd HH:mm")); c.append(t.end.text("yyyy-MM-dd HH:mm")); c.append(String(format: "%.1f", t.durationS / 60))
            c.append(String(format: "%.2f", t.distanceKm)); c.append(String(format: "%.3f", t.fuelL)); c.append(t.kmpl.map { String(format: "%.2f", $0) } ?? "")
            c.append(String(format: "%.2f", t.cost(p))); c.append(String(format: "%.1f", t.avgSpeed)); c.append(String(format: "%.0f", t.maxSpeed))
            c.append(String(format: "%.0f", t.maxRpm ?? 0)); c.append(String(format: "%.1f", t.idleS / 60)); c.append(String(format: "%.2f", t.co2Kg))
            c.append("\(t.driveScore)"); c.append("\(t.rapidAcc ?? 0)"); c.append("\(t.hardBrake ?? 0)"); c.append("\(t.suddenBrake ?? 0)")
            c.append("\(t.corner ?? 0)"); c.append("\(t.overspeed ?? 0)"); c.append(String(format: "%.0f", t.overspeedS ?? 0))
            c.append("\(t.overRev ?? 0)"); c.append(String(format: "%.1f", t.best0100 ?? 0))
            s += c.joined(separator: ",") + "\n"
        }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("carobd_trips_\(Date().text("yyyyMMdd_HHmm")).csv")
        return (try? s.write(to: u, atomically: true, encoding: .utf8)) != nil ? u : nil
    }
}

func hms(_ s: Double) -> String {
    let t = Int(max(0, s)); let h = t / 3600, m = t / 60 % 60, sec = t % 60
    return h > 0 ? String(format: "%dh %02dm", h, m) : String(format: "%dm %02ds", m, sec)
}

extension DateFormatter {
    static let monthKey: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM"; return f }()
}

struct ManualTripView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var date = Date()
    @State private var dist = ""
    @State private var mins = ""
    var body: some View {
        Form {
            Section("Add a drive manually") {
                DatePicker("Start", selection: $date)
                TextField("Distance (km)", text: $dist).keyboardType(.decimalPad)
                TextField("Duration (minutes)", text: $mins).keyboardType(.numberPad)
            }
            Section {
                Button("Save") {
                    guard let km = Double(dist.replacingOccurrences(of: ",", with: ".")), km > 0 else { return }
                    let m = Double(mins) ?? 0
                    var t = Trip(start: date, end: date.addingTimeInterval(m * 60), distanceKm: km, fuelL: 0, maxSpeed: 0, idleS: 0, movingS: m * 60, odoStart: store.vehicle.odoKm)
                    if let e = store.avgEconomy(), e > 0 { t.fuelL = km / e }
                    t.fuelPrice = store.vehicle.fuelPrice
                    store.trips.append(t); store.trips.sort { $0.start > $1.start }
                    dismiss()
                }.bold()
            }
        }
        .navigationTitle("Add drive").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }
}

// MARK: - Trip details (same sections as the Android app)

struct TripDetailView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let trip: Trip
    @State private var points: [TrackPoint] = []
    @State private var limits: [Int?]? = nil
    @State private var dep = "…"
    @State private var arr = "…"
    @State private var share: PDFItem?
    @State private var editing = false
    @State private var confirm = false
    @State private var limitsSheet = false
    @State private var showReplay = false
    @State private var showShort = false
    @AppStorage("tripHidden") private var hiddenRaw = ""
    @AppStorage("cityMax") private var cityMax = 50
    @AppStorage("roadMax") private var roadMax = 80
    @AppStorage("speedMargin") private var margin = 3

    private var t: Trip { store.trips.first { $0.id == trip.id } ?? trip }

    var body: some View {
        let t = self.t
        let tagInfo = t.tag
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(t.name ?? t.start.text("EEE/MMM/dd")).font(.system(size: 28, weight: .bold)).foregroundColor(.white)
                    if t.fav == true { Image(systemName: "star.fill").foregroundColor(.yellow) }
                    if t.excluded == true { Image(systemName: "chart.bar.xaxis").foregroundColor(Theme.dim).font(.system(size: 14)) }
                }
                if let img = TripPhoto.image(t) { Image(uiImage: img).resizable().scaledToFill().frame(height: 170).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)) }
                if let tg = t.tags, !tg.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 6) { ForEach(tg, id: \.self) { Text("#" + $0).font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10).padding(.vertical, 5).background(Theme.acc.opacity(0.2)).foregroundColor(Theme.acc).clipShape(Capsule()) } } }
                }
                if let n = t.note, !n.isEmpty { Label(n, systemImage: "note.text").font(.system(size: 13)).foregroundColor(Theme.dim).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14)) }
                if points.count < 2 {
                    card { HStack(spacing: 12) { IconBadge(icon: "point.topleft.down.curvedto.point.bottomright.up", color: Theme.warn, size: 40)
                        VStack(alignment: .leading) { Text("No GPS route").font(.system(size: 15, weight: .bold)).foregroundColor(.white); Text("Allow location access to record the route of your drives").font(.system(size: 12)).foregroundColor(Theme.dim) } } }
                } else {
                    ZStack {
                        RouteMap(points: points, interactive: false, limits: limits, events: TripEvents.analyze(points, limit: Double(store.vehicle.speedAlert)),
                                 onTap: { _ in showReplay = true },
                                 maxIdx: points.count > 4 ? points.indices.max(by: { points[$0].speed < points[$1].speed }).flatMap { points[$0].speed >= 1 ? $0 : nil } : nil,
                                 onMaxTap: { showShort = true })
                        VStack {
                            HStack(alignment: .top) {
                                if let mi = points.indices.max(by: { points[$0].speed < points[$1].speed }), points[mi].speed >= 1, points.count > 4 {
                                    let from = max(0, mi - 15), to = min(points.count - 1, mi + 15)
                                    NavigationLink { TripReplayView(trip: t, points: Array(points[from...to]), startFrac: Double(mi - from) / Double(max(1, to - from))) } label: {
                                        HStack(spacing: 5) { Image(systemName: "play.circle.fill").foregroundColor(Theme.acc); Text(String(format: "Max %.0f %@ · short replay", Units.speed(points[mi].speed), Units.speedLabel)).foregroundColor(.white) }
                                            .font(.system(size: 12, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 9).background(Color(red: 0.06, green: 0.09, blue: 0.12).opacity(0.85)).clipShape(Capsule())
                                    }
                                }
                                Spacer(); Button { shareText() } label: { Image(systemName: "square.and.arrow.up").font(.system(size: 16, weight: .semibold)).foregroundColor(.white).frame(width: 40, height: 40).background(Color(red: 0.06, green: 0.09, blue: 0.12).opacity(0.8)).clipShape(Circle()) } }
                            Spacer()
                            NavigationLink { TripReplayView(trip: t, points: points) } label: {
                                HStack(spacing: 4) { Text("Want to see precise data?  ").foregroundColor(.white); Text("Driving Replay").bold().foregroundColor(Theme.acc); Image(systemName: "chevron.right").foregroundColor(Theme.acc) }
                                    .font(.system(size: 12.5)).padding(.horizontal, 16).padding(.vertical, 10).background(Color(red: 0.06, green: 0.09, blue: 0.12).opacity(0.9)).clipShape(Capsule())
                            }
                        }.padding(10).padding(.bottom, 6)
                    }.frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }

                if points.count > 1 { TripAnalysisView(part: .top, trip: t, points: points, limits: limits).padding(.top, 4) }

                // driving records
                HStack(spacing: 10) {
                    IconBadge(icon: "doc.text.fill", color: Theme.acc, size: 28)
                    Text("Driving records").font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                    Spacer()
                    Button("Edit ›") { editing = true }.font(.system(size: 15, weight: .bold)).foregroundColor(Theme.acc)
                }.padding(.top, 20).padding(.bottom, 4)
                card {
                    Label(LocalizedStringKey(tagInfo.0), systemImage: "flag.fill").font(.system(size: 13, weight: .bold)).foregroundColor(tagInfo.1).padding(.horizontal, 10).padding(.vertical, 5).background(tagInfo.1.opacity(0.18)).clipShape(Capsule())
                    place("mappin.circle.fill", Theme.acc, "Dep.", t.start.text("HH:mm"), dep)
                    place("mappin.circle.fill", Theme.bad, "Arr.", t.end.text("HH:mm"), arr)
                    Divider().background(Color.white.opacity(0.12)).padding(.vertical, 4)
                    dot("clock", "Time", "\(Int(t.durationS / 60))m")
                    dot(vehicleIcon, "Dist.", Units.distText(t.distanceKm, 2))
                    dot("checkmark.circle.fill", "Odometer on Dep.", t.odoStart > 0 ? Units.distText(t.odoStart, 0) : "- km", Theme.good)
                    dot("checkmark.circle.fill", "Odometer on Arr.", t.odoStart > 0 ? Units.distText(t.odoStart + t.distanceKm, 0) : "- km", Theme.good)
                    Text("You can write the total distance with edit function.").font(.system(size: 12)).foregroundColor(Theme.dim).padding(.top, 4)
                }

                // general data
                SectionTitle(text: "General data", icon: "square.grid.2x2.fill").padding(.top, 10)
                card { generalData(t, tagInfo.1) }

                if !TripSections.hiddenSet(hiddenRaw).contains("limit") {
                    speedProfile.padding(.top, 6)
                    limitReport.padding(.top, 6)
                }
                if points.count > 1 { TripAnalysisView(part: .more, trip: t, points: points, limits: limits) }
                if let sg = t.segs, !sg.isEmpty, points.count > 3 { segmentsCard(t, sg) }
                if points.count > 1, !TripSections.hiddenSet(hiddenRaw).contains("routes") { TripRouteCards(trip: t, points: points, limits: limits).padding(.top, 10) }
                if points.count > 1, !TripSections.hiddenSet(hiddenRaw).contains("health") { TripHealthCards(trip: t, points: points).padding(.top, 4) }

                SectionTitle(text: "Export / manage", icon: "square.and.arrow.up").padding(.top, 10)
                HStack(spacing: 8) {
                    exportBtn("PDF") { TripReport.pdf(trip: t, points: points, events: TripEvents.analyze(points, limit: Double(store.vehicle.speedAlert)), score: t.driveScore, vehicle: store.vehicle) }
                    exportBtn("GPX") { TripExport.gpx(t, points) }
                    exportBtn("KML") { TripExport.kml(t, points) }
                }
                HStack(spacing: 8) {
                    exportBtn("CSV") { store.csv(for: t) }
                    exportBtn("Excel") { TripExport.xlsx(t, points, dep: dep, arr: arr, ecoRef: store.avgEconomy()) }
                }
                Button(role: .destructive) { confirm = true } label: { Text("Delete drive").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 11).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 12)) }.padding(.top, 4)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Trip details").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button { shareText() } label: { Image(systemName: "square.and.arrow.up").foregroundColor(.white) }
                TripMenuButton(trip: t, points: points) { showReplay = true }
            }
        }
        .navigationDestination(isPresented: $showReplay) { TripReplayView(trip: t, points: points) }
        .navigationDestination(isPresented: $showShort) { shortReplayView() }
        .onAppear {
            points = store.track(trip.id)
            if let a = points.first, let b = points.last { Places.name(a.lat, a.lon) { dep = $0 }; Places.name(b.lat, b.lon) { arr = $0 } } else { dep = "No GPS data"; arr = "No GPS data" }
        }
        .task { let p = store.track(trip.id); if p.count > 1 { limits = await RoadAssist.shared.limits(for: p) } }
        .sheet(item: $share) { ShareSheet(items: [$0.url]) }
        .sheet(isPresented: $editing) { NavigationStack { EditTripView(trip: t) } }
        .sheet(isPresented: $limitsSheet) { NavigationStack { SpeedBandsView() } }
        .confirmationDialog("Delete this drive?", isPresented: $confirm, titleVisibility: .visible) { Button("Delete drive", role: .destructive) { store.delete(trip: t); dismiss() } }
    }

    /// Values the drive did not store (older drives, GPS-only speed) are worked out from the route points.
    /// Replay of about 30 points around the top-speed spot, starting at the spot.
    @ViewBuilder private func shortReplayView() -> some View {
        if let mi = points.indices.max(by: { points[$0].speed < points[$1].speed }), points.count > 4 {
            let from = max(0, mi - 15), to = min(points.count - 1, mi + 15)
            TripReplayView(trip: t, points: Array(points[from...to]), startFrac: Double(mi - from) / Double(max(1, to - from)))
        } else { TripReplayView(trip: t, points: points) }
    }

    private func facts(_ t: Trip) -> (maxIdx: Int?, maxSp: Double, avgSp: Double, idleSec: Double, maxCool: Double?) {
        let maxIdx: Int? = points.indices.max { points[$0].speed < points[$1].speed }
        let maxSp: Double = t.maxSpeed >= 1 ? t.maxSpeed : (maxIdx.map { points[$0].speed } ?? 0)
        var moving = 0.0, idle = 0.0
        for i in 1..<max(1, points.count) {
            let dt = min(10, max(0, points[i].t - points[i - 1].t))
            if points[i].speed > 2 { moving += dt } else if points[i].speed < 1 && points[i].rpm > 300 { idle += dt }
        }
        let movingSec: Double = t.movingS > 1 ? t.movingS : moving
        let avgSp: Double = movingSec > 1 ? t.distanceKm / (movingSec / 3600) : t.distanceKm / (t.durationS / 3600)
        let idleSec: Double = t.idleS > 1 ? t.idleS : idle
        let maxCool: Double? = t.maxCoolant ?? points.compactMap { $0.pids?["5"] ?? $0.pids?["67"] }.max()
        return (maxIdx, maxSp, avgSp, idleSec, maxCool)
    }

    @ViewBuilder private func generalData(_ t: Trip, _ tc: Color) -> some View {
        let rpms = points.map { $0.rpm }.filter { $0 > 300 }
        let avgRpm: Double? = t.avgRpm ?? (rpms.isEmpty ? nil : rpms.reduce(0, +) / Double(rpms.count))
        let ev = TripEvents.analyze(points, limit: Double(store.vehicle.speedAlert))
        let brakes: Int = brakeCount(t, ev)
        let accs: Int = t.hasCounters ? (t.rapidAcc ?? 0) : ev.filter { $0.kind == 2 }.count
        let speeding: Int = t.hasCounters ? (t.overspeed ?? 0) : ev.filter { $0.kind == 0 }.count
        let eco: Double = ecoScore(t, accs, brakes)
        let f = facts(t)
        let maxIdx = f.maxIdx, maxSp = f.maxSp, avgSp = f.avgSp, idleSec = f.idleSec, maxCool = f.maxCool
        dot("shield.fill", "Safety score", "\(t.driveScore) P", tc)
        dot("leaf.fill", "Economic score", String(format: "%.0f P", eco), Theme.good)
        dot("chart.bar.fill", "Fuel efficiency", t.kmpl.map { Units.econText($0) } ?? "--")
        dot("fuelpump.fill", "Fuel consumed", String(format: "%.2f L", t.fuelL))
        dot("wind", "Carbon emissions", String(format: "%.2f kg CO₂", t.co2Kg))
        dot("creditcard.fill", "Fuel cost (\(store.vehicle.currency))", String(format: "%.2f", t.cost(store.vehicle.fuelPrice)))
        // rated mileage block: only when a rated km/L is set and this drive has fuel data
        if let pc = Rated.pct(t) {
            let good = pc >= 100   // at or above the rating
            dot("leaf.fill", "Rated mileage", Units.econText(Rated.km))   // the rating itself
            dot("chart.bar.fill", "Vs rated", Rated.line(t) ?? "-", good ? Theme.good : (pc >= 85 ? Theme.warn : Theme.bad))   // green / amber / red
            if let ex = Rated.extraFuel(t) {
                // extra litres (red) or saved litres (green) and what that is worth in money
                dot("fuelpump.fill", ex > 0 ? "Extra fuel vs rated" : "Fuel saved vs rated", String(format: "%.2f L · %@%.2f", abs(ex), store.vehicle.currency, abs(ex) * (t.fuelPrice ?? store.vehicle.fuelPrice)), ex > 0 ? Theme.bad : Theme.good)
            }
            let why = Rated.causes(t)   // habits that cost fuel on this drive
            if !good && !why.isEmpty { Text("Why it fell short: " + why.joined(separator: ", ") + ".").font(.system(size: 12.5)).foregroundColor(Theme.dim) }
        }
        dot("exclamationmark.triangle.fill", "Rapid decel.", "\(brakes) times")
        dot("bolt.fill", "Rapid acc.", "\(accs) times")
        dot("gauge.with.needle", "Speeding", "\(speeding) times")
        dot("arrow.triangle.turn.up.right.diamond.fill", "Harsh cornering", "\(t.corner ?? 0) times")
        dot("speedometer", "Avg. speed", String(format: "%.0f %@", Units.speed(avgSp), Units.speedLabel))
        dot("speedometer", "Max speed", String(format: "%.0f %@", Units.speed(maxSp), Units.speedLabel))
        if let mi = maxIdx, points.count > 4, maxSp >= 1 {
            let from = max(0, mi - 15), to = min(points.count - 1, mi + 15)
            NavigationLink { TripReplayView(trip: t, points: Array(points[from...to]), startFrac: Double(mi - from) / Double(max(1, to - from))) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "play.circle.fill").foregroundColor(Theme.acc)
                    Text("Short replay of the max speed spot").foregroundColor(Theme.acc)
                    Spacer()
                    Image(systemName: "chevron.right").foregroundColor(Theme.acc)
                }.font(.system(size: 14, weight: .semibold)).padding(.vertical, 4)
            }
        }
        dot("gauge.with.dots.needle.67percent", "Avg. RPM", avgRpm.map { String(format: "%.0f RPM", $0) } ?? "-")
        dot("gauge.with.dots.needle.100percent", "Max RPM", maxRpmText(t))
        dot("thermometer.medium", "Max coolant temp", maxCool.map { String(format: "%.0f %@", Units.temp($0), Units.tempLabel) } ?? "-")
        dot("timer", "Idle", hms(idleSec))
        if let b = t.best0100, b > 0 { dot("stopwatch", "0-100 km/h", String(format: "%.1f s", b)) }
    }

    private var speedProfile: some View {
        var sec = [0.0, 0, 0, 0], km = [0.0, 0, 0, 0], stops = 0, wasStopped = false
        for i in 1..<max(1, points.count) {
            let dt = min(5, max(0, points[i].t - points[i - 1].t)), v = points[i].speed
            let b = v < 1 ? 0 : v <= Double(cityMax) ? 1 : v <= Double(roadMax) ? 2 : 3
            sec[b] += dt; km[b] += v * dt / 3600
            if b == 0 && !wasStopped && dt > 0 { stops += 1 }
            wasStopped = b == 0
        }
        let cols: [Color] = TripDetailView.bandColors
        let names = ["Stopped", "City speed", "Road speed", "Highway speed"]
        let c = Int(Units.speed(Double(cityMax))), r = Int(Units.speed(Double(roadMax)))
        let subs = ["\(stops) stop\(stops == 1 ? "" : "s")", "up to \(c) \(Units.speedLabel)", "\(c)–\(r) \(Units.speedLabel)", "over \(r) \(Units.speedLabel)"]
        return VStack(alignment: .leading, spacing: 0) {
            HStack { Text("Speed profile").font(.system(size: 18, weight: .bold)).foregroundColor(.white); Spacer(); Button { limitsSheet = true } label: { Image(systemName: "slider.horizontal.3").foregroundColor(Theme.dim).font(.system(size: 20)) } }
            bar(sec, cols).padding(.vertical, 10)
            ForEach(0..<4, id: \.self) { i in
                HStack(spacing: 14) {
                    Circle().fill(cols[i]).frame(width: 14, height: 14)
                    VStack(alignment: .leading, spacing: 1) { Text(LocalizedStringKey(names[i])).font(.system(size: 16)).foregroundColor(.white); Text(subs[i]).font(.system(size: 12.5)).foregroundColor(Theme.dim) }
                    Spacer()
                    Text(bandValue(i, sec, km)).font(.system(size: 15)).foregroundColor(.white)
                }.padding(.vertical, 8)
            }
        }.padding(16).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var limitReport: some View {
        var sec = [0.0, 0, 0, 0], km = [0.0, 0, 0, 0], maxOver = 0.0
        if let lim = limits, lim.count == points.count {
            for i in 1..<max(1, points.count) {
                let p = points[i], dt = min(5, max(0, p.t - points[i - 1].t)), v = p.speed
                if v < 3 || dt <= 0 { continue }
                let l = lim[i]
                let b: Int
                if let l, l > 0 { b = v <= Double(l + margin) ? 0 : v <= Double(l + 10) ? 1 : 2; if v > Double(l) { maxOver = max(maxOver, v - Double(l)) } } else { b = 3 }
                sec[b] += dt; km[b] += v * dt / 3600
            }
        }
        let known = sec[0] + sec[1] + sec[2], over = sec[1] + sec[2]
        let cols = [Theme.good, Theme.warn, Theme.bad, Theme.dim]
        let names = ["Within the limit", "Over by up to 10 km/h", "Over by more than 10 km/h", "No limit data"]
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) { Image(systemName: "gauge.with.needle").foregroundColor(Theme.acc).font(.system(size: 20)); Text("Road speed limit vs actual").font(.system(size: 18, weight: .bold)).foregroundColor(.white) }
            if limits == nil {
                Text("Checking the road speed limits…").font(.system(size: 13)).foregroundColor(Theme.dim).padding(.top, 8)
            } else if known <= 0 {
                Text(sec[3] > 0 ? "No road speed-limit data was found for this drive. Turn on the Road assistant before driving to compare your speed with the limit." : "Not enough moving data on this drive.").font(.system(size: 13)).foregroundColor(Theme.dim).padding(.top, 8)
            } else {
                Text(over < 1 ? "You stayed within the limit" : Lf("Over the limit for %@ (%@ %% of the time)", hms(over), "\(Int(over * 100 / known))"))
                    .font(.system(size: 15, weight: .bold)).foregroundColor(over < 1 ? Theme.good : sec[2] > 0 ? Theme.bad : Theme.warn).padding(.top, 8)
                if maxOver > 0 { Text(Lf("Highest speed above the limit: +%@ %@", "\(Int(Units.speed(maxOver)))", "\(Units.speedLabel)")).font(.system(size: 12.5)).foregroundColor(Theme.dim).padding(.top, 2) }
                bar(sec, cols).padding(.vertical, 10)
                ForEach(0..<4, id: \.self) { i in
                    if sec[i] > 0 {
                        HStack(spacing: 14) {
                            Circle().fill(cols[i]).frame(width: 14, height: 14)
                            Text(LocalizedStringKey(names[i])).font(.system(size: 15)).foregroundColor(.white)
                            Spacer()
                                    Text(spanText(sec[i], km[i])).font(.system(size: 14)).foregroundColor(.white)
                        }.padding(.vertical, 7)
                    }
                }
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func segmentsCard(_ t: Trip, _ sg: [TripSeg]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Image(systemName: "scissors").foregroundColor(Theme.acc); Text("Segments").font(.system(size: 17, weight: .bold)).foregroundColor(.white) }
            ForEach(sg) { g in
                let st = TripCut.stats(TripCut.slice(points, g.from, g.to))
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(g.name).font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                        Text("\(Units.distText(st.km, 2)) · \(Int(st.durS / 60)) min · max \(Int(Units.speed(st.maxSpeed))) \(Units.speedLabel)").font(.system(size: 12)).foregroundColor(Theme.dim)
                    }
                    Spacer()
                    Button { store.edit(t.id) { $0.segs?.removeAll { $0.id == g.id } } } label: { Image(systemName: "trash").foregroundColor(Theme.dim) }
                }
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)).padding(.top, 8)
    }

    private func bandValue(_ i: Int, _ sec: [Double], _ km: [Double]) -> String {
        if i == 0 { return hms(sec[0]) }
        if sec[i] < 1 { return "–" }
        let d: String = Units.distText(km[i], 1)
        return hms(sec[i]) + " · " + d
    }

    private func spanText(_ s: Double, _ k: Double) -> String {
        let d: String = Units.distText(k, 1)
        return hms(s) + " · " + d
    }

    private func segWidth(_ w: CGFloat, _ part: Double, _ total: Double) -> CGFloat {
        let f = CGFloat(part / max(1, total))
        return max(2, (w - 6) * f)
    }

    private func bar(_ sec: [Double], _ cols: [Color]) -> some View {
        let total = sec.reduce(0, +)
        return GeometryReader { g in
            HStack(spacing: 2) {
                ForEach(0..<sec.count, id: \.self) { i in
                    if sec[i] > 0 { RoundedRectangle(cornerRadius: 4).fill(cols[i]).frame(width: segWidth(g.size.width, sec[i], total)) }
                }
            }
        }.frame(height: 16)
    }

    static let bandColors: [Color] = [Color(red: 0.6, green: 0.63, blue: 0.67), Color(red: 0.28, green: 0.63, blue: 0.54), Color(red: 0.25, green: 0.47, blue: 0.94), Color(red: 0.38, green: 0.25, blue: 0.86)]

    private func brakeCount(_ t: Trip, _ ev: [DriveEvent]) -> Int {
        if !t.hasCounters { return ev.filter { $0.kind == 1 }.count }
        let a: Int = t.hardBrake ?? 0
        let b: Int = t.suddenBrake ?? 0
        return a + b
    }

    /// Economic score 0-100 (same function as the Excel export and the Android app).
    private func ecoScore(_ t: Trip, _ accs: Int, _ brakes: Int) -> Double { Double(XlsxBook.ecoScore(t, ref: store.avgEconomy())) }

    private func maxRpmText(_ t: Trip) -> String {
        let m: Double? = t.maxRpm ?? points.map { $0.rpm }.max()
        guard let v = m else { return "-" }
        return String(format: "%.0f RPM", v)
    }

    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) { c() }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func place(_ icon: String, _ c: Color, _ label: String, _ time: String, _ name: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundColor(c).font(.system(size: 20))
            Text(LocalizedStringKey(label)).font(.system(size: 17, weight: .bold)).foregroundColor(.white).frame(width: 52, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) { Text(time.loc).font(.system(size: 15)).foregroundColor(.white); Text(name.loc).font(.system(size: 14)).foregroundColor(Theme.dim) }
            Spacer()
        }.padding(.top, 8)
    }

    private func dot(_ icon: String, _ label: String, _ value: String, _ c: Color = Theme.dim) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundColor(c).font(.system(size: 14)).frame(width: 20)
            Text(LocalizedStringKey(label)).font(.system(size: 14)).foregroundColor(Theme.dim)
            Spacer()
            Text(value.loc).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
        }.padding(.vertical, 5)
    }

    private func exportBtn(_ t: String, _ make: @escaping () -> URL?) -> some View {
        Button { if let u = make() { share = PDFItem(url: u) } } label: {
            Text(t.loc).font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 11).background(Theme.card).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    private func shareText() {
        guard let s = points.first, let e = points.last else { return }
        let txt = "Drive \(t.start.text("EEE dd MMM yyyy"))\n\(t.start.text("HH:mm")) → \(t.end.text("HH:mm")) · \(Units.distText(t.distanceKm, 2)) · \(Int(t.durationS / 60)) min\nhttps://www.google.com/maps/dir/?api=1&origin=\(s.lat),\(s.lon)&destination=\(e.lat),\(e.lon)\n— Dr. Vittu OBDII Pro"
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("drive.txt")
        if (try? txt.write(to: u, atomically: true, encoding: .utf8)) != nil { share = PDFItem(url: u) }
    }
}

struct EditTripView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let trip: Trip
    @State private var dist = ""
    @State private var odo = ""
    var body: some View {
        Form {
            Section("Edit driving record") {
                HStack { Text("Total distance (km)"); Spacer(); TextField("", text: $dist).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 110) }
                HStack { Text("Odometer on departure (km)"); Spacer(); TextField("", text: $odo).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 110) }
            }
            Section {
                Button("Save") {
                    if let i = store.trips.firstIndex(where: { $0.id == trip.id }) {
                        if let d = Double(dist.replacingOccurrences(of: ",", with: ".")), d >= 0 { store.trips[i].distanceKm = d }
                        if let o = Double(odo.replacingOccurrences(of: ",", with: ".")), o >= 0 { store.trips[i].odoStart = o }
                    }
                    dismiss()
                }.bold()
            }
        }
        .navigationTitle("Edit").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .onAppear { dist = String(format: "%.2f", trip.distanceKm); odo = trip.odoStart > 0 ? String(format: "%.0f", trip.odoStart) : "" }
    }
}

struct SpeedBandsView: View {
    @Environment(\.dismiss) var dismiss
    @AppStorage("cityMax") private var cityMax = 50
    @AppStorage("roadMax") private var roadMax = 80
    @AppStorage("speedMargin") private var margin = 3
    var body: some View {
        Form {
            Section("Speed profile limits (km/h)") {
                Stepper(Lf("City up to %@", "\(cityMax)"), value: $cityMax, in: 10...200, step: 5)
                Stepper(Lf("Road up to %@", "\(roadMax)"), value: $roadMax, in: 20...250, step: 5)
                Stepper(Lf("Allowed margin over the limit: %@", "\(margin)"), value: $margin, in: 0...30)
            }
        }
        .navigationTitle("Speed bands").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { if roadMax <= cityMax { roadMax = cityMax + 5 }; dismiss() } } }
    }
}

// MARK: - GPX, KML and Excel exports

enum TripExport {
    private static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
    private static func save(_ name: String, _ data: Data) -> URL? {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        return (try? data.write(to: u)) != nil ? u : nil
    }
    static func gpx(_ t: Trip, _ p: [TrackPoint]) -> URL? {
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"CarOBD\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n<trk><name>Trip \(t.start.text("yyyy-MM-dd HH:mm"))</name><trkseg>\n"
        for x in p { s += "<trkpt lat=\"\(x.lat)\" lon=\"\(x.lon)\"><time>\(iso.string(from: Date(timeIntervalSince1970: x.t)))</time><desc>\(Int(x.speed)) km/h \(Int(x.rpm)) rpm</desc></trkpt>\n" }
        s += "</trkseg></trk>\n</gpx>\n"
        return save("carobd_trip_\(t.start.text("yyyyMMdd_HHmm")).gpx", Data(s.utf8))
    }
    static func kml(_ t: Trip, _ p: [TrackPoint]) -> URL? {
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<kml xmlns=\"http://www.opengis.net/kml/2.2\"><Document><name>Trip \(t.start.text("yyyy-MM-dd HH:mm"))</name>\n<Style id=\"r\"><LineStyle><color>ffff8800</color><width>4</width></LineStyle></Style>\n<Placemark><name>Route</name><styleUrl>#r</styleUrl><LineString><tessellate>1</tessellate><coordinates>\n"
        for x in p { s += "\(x.lon),\(x.lat),0\n" }
        s += "</coordinates></LineString></Placemark>\n</Document></kml>\n"
        return save("carobd_trip_\(t.start.text("yyyyMMdd_HHmm")).kml", Data(s.utf8))
    }

    /// Excel workbook, identical to the Android app's trip Excel (see TripBook.swift).
    static func xlsx(_ t: Trip, _ p: [TrackPoint], dep: String, arr: String, ecoRef: Double?) -> URL? {
        let data = XlsxBook.build(XlsxBook.tripBook(t, p, dep: dep, arr: arr, ecoRef: ecoRef))
        return save("carobd_trip_\(t.start.text("yyyyMMdd_HHmm")).xlsx", data)
    }
}

/// Writes a zip archive with stored (uncompressed) entries.
enum Zip {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in var c = UInt32(i); for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }; return c }
    static func crc32(_ d: Data) -> UInt32 { var c: UInt32 = 0xFFFFFFFF; for b in d { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }; return c ^ 0xFFFFFFFF }
    static func stored(_ files: [(String, Data)]) -> Data {
        var out = Data(), cd = Data()
        func w16(_ d: inout Data, _ v: Int) { d.append(UInt8(v & 255)); d.append(UInt8((v >> 8) & 255)) }
        func w32(_ d: inout Data, _ v: UInt32) { for k in 0..<4 { d.append(UInt8((v >> (8 * UInt32(k))) & 255)) } }
        for (name, data) in files {
            let n = Data(name.utf8)
            let crc: UInt32 = crc32(data)
            let off = UInt32(out.count)
            let sz = UInt32(data.count)
            w32(&out, 0x04034b50); w16(&out, 20); w16(&out, 0); w16(&out, 0); w16(&out, 0); w16(&out, 0x21)
            w32(&out, crc); w32(&out, sz); w32(&out, sz); w16(&out, n.count); w16(&out, 0)
            out.append(n); out.append(data)
            w32(&cd, 0x02014b50); w16(&cd, 20); w16(&cd, 20); w16(&cd, 0); w16(&cd, 0); w16(&cd, 0); w16(&cd, 0x21)
            w32(&cd, crc); w32(&cd, sz); w32(&cd, sz); w16(&cd, n.count); w16(&cd, 0); w16(&cd, 0); w16(&cd, 0); w16(&cd, 0)
            w32(&cd, 0); w32(&cd, off); cd.append(n)
        }
        let cdOff = UInt32(out.count)
        out.append(cd)
        w32(&out, 0x06054b50); w16(&out, 0); w16(&out, 0); w16(&out, files.count); w16(&out, files.count)
        w32(&out, UInt32(cd.count)); w32(&out, cdOff); w16(&out, 0)
        return out
    }
}


/// Trip Excel workbook. Same layout as the Android app ("Driving records" summary + second-by-second "Driving Details", 28 columns),
/// which is the master: change this file only to follow ReportFormats.kt (XlsxBook).

/// A styled cell: s 0 plain, 1 centred, 2 grey bold header, 3 bold 14 pt title, 4 bold centred, 5 date (dd-mm-yyyy).
struct XC {
    let v: Any?
    let s: Int
    init(_ v: Any?, _ s: Int = 1) { self.v = v; self.s = s }
}

struct XSheet {
    let name: String
    let rows: [[Any?]]
    var merges: [String] = []
    var widths: [Int] = []
    var defaultStyle = 1
}

enum XlsxBook {
    private static func esc(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        return String(t.unicodeScalars.filter { $0.value >= 32 || $0 == "\n" || $0 == "\t" })
    }
    private static func col(_ i: Int) -> String {
        var n = i, s = ""
        repeat { s = String(UnicodeScalar(UInt8(65 + n % 26))) + s; n = n / 26 - 1 } while n >= 0
        return s
    }
    private static func num(_ d: Double) -> String {
        var s = String(format: "%.7f", d)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s == "-0" ? "0" : s
    }

    private static func sheetXml(_ sh: XSheet) -> String {
        var x = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">"
        if !sh.widths.isEmpty {
            x += "<cols>"
            for (i, w) in sh.widths.enumerated() { x += "<col min=\"\(i + 1)\" max=\"\(i + 1)\" width=\"\(w)\" customWidth=\"1\"/>" }
            x += "</cols>"
        }
        x += "<sheetData>"
        for (ri, row) in sh.rows.enumerated() {
            x += "<row r=\"\(ri + 1)\">"
            for (ci, cell) in row.enumerated() {
                var v: Any? = cell
                var st = sh.defaultStyle
                if let c = cell as? XC { v = c.v; st = c.s }
                guard let val = v else { continue }
                let ref = col(ci) + String(ri + 1)
                if let i = val as? Int { x += "<c r=\"\(ref)\" s=\"\(st)\"><v>\(i)</v></c>" }
                else if let d = val as? Double {
                    if d.isNaN || d.isInfinite { x += "<c r=\"\(ref)\" s=\"\(st)\"/>" } else { x += "<c r=\"\(ref)\" s=\"\(st)\"><v>\(num(d))</v></c>" }
                } else { x += "<c r=\"\(ref)\" t=\"inlineStr\" s=\"\(st)\"><is><t xml:space=\"preserve\">\(esc("\(val)"))</t></is></c>" }
            }
            x += "</row>"
        }
        x += "</sheetData>"
        if !sh.merges.isEmpty { x += "<mergeCells count=\"\(sh.merges.count)\">" + sh.merges.map { "<mergeCell ref=\"\($0)\"/>" }.joined() + "</mergeCells>" }
        return x + "</worksheet>"
    }

    static func build(_ sheets: [XSheet]) -> Data {
        let styles = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
            "<numFmts count=\"1\"><numFmt numFmtId=\"164\" formatCode=\"dd\\-mm\\-yyyy\"/></numFmts><fonts count=\"3\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font><font><b/><sz val=\"11\"/><name val=\"Calibri\"/></font><font><b/><sz val=\"14\"/><name val=\"Calibri\"/></font></fonts>" +
            "<fills count=\"3\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill>" +
            "<fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFD7D7D7\"/><bgColor indexed=\"64\"/></patternFill></fill></fills>" +
            "<borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders>" +
            "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>" +
            "<cellXfs count=\"6\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>" +
            "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyAlignment=\"1\"><alignment horizontal=\"center\"/></xf>" +
            "<xf numFmtId=\"0\" fontId=\"1\" fillId=\"2\" borderId=\"0\" xfId=\"0\" applyFont=\"1\" applyFill=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\"/></xf>" +
            "<xf numFmtId=\"0\" fontId=\"2\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\"/></xf>" +
            "<xf numFmtId=\"0\" fontId=\"1\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\" applyAlignment=\"1\"><alignment horizontal=\"center\"/></xf><xf numFmtId=\"164\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyNumberFormat=\"1\"/></cellXfs></styleSheet>"
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        var ct = head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
            "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
            "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>" +
            "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>"
        for i in sheets.indices { ct += "<Override PartName=\"/xl/worksheets/sheet\(i + 1).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" }
        ct += "</Types>"
        let rels = head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
            "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
        var wb = head + "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets>"
        for (i, s) in sheets.enumerated() { wb += "<sheet name=\"\(esc(String(s.name.prefix(31))))\" sheetId=\"\(i + 1)\" r:id=\"rId\(i + 1)\"/>" }
        wb += "</sheets></workbook>"
        var wbRels = head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        for i in sheets.indices { wbRels += "<Relationship Id=\"rId\(i + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\(i + 1).xml\"/>" }
        wbRels += "<Relationship Id=\"rId\(sheets.count + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>"
        var files: [(String, Data)] = [
            ("[Content_Types].xml", Data(ct.utf8)), ("_rels/.rels", Data(rels.utf8)), ("xl/workbook.xml", Data(wb.utf8)),
            ("xl/_rels/workbook.xml.rels", Data(wbRels.utf8)), ("xl/styles.xml", Data(styles.utf8))]
        for (i, s) in sheets.enumerated() { files.append(("xl/worksheets/sheet\(i + 1).xml", Data(sheetXml(s).utf8))) }
        return Zip.stored(files)
    }

    /// Column order of the "Driving Details" sheet: header and the OBD PID behind it (0x0D speed and 0x0C rpm come from the track point itself).
    static let detailCols: [(String, Int)] = [
        ("Vehicle Speed Sensor", 0x0D), ("Engine RPM", 0x0C), ("Accelerator Pedal Position D", 0x49), ("Absolute Throttle Position", 0x11),
        ("Fuel Rail Pressure", 0x23), ("Air Flow Rate from Mass Air Flow Sensor", 0x10), ("Fuel Level Input", 0x2F), ("Engine Reference Torque", 0x63),
        ("Calculated Engine Load Value", 0x04), ("Intake Manifold Absolute Pressure", 0x0B), ("Engine Oil Temperature", 0x5C), ("Engine Coolant Temperature", 0x05),
        ("Short Term Fuel Trim - Bank1", 0x06), ("Short Term Fuel Trim - Bank2", 0x08), ("Long Term Fuel Trim - Bank1", 0x07), ("Long Term Fuel Trim - Bank2", 0x09),
        ("Ambient Air Temperature", 0x46), ("Barometric Pressure", 0x33), ("Hybrid/EV Battery Pack Remaining Charge", 0x5B),
        ("Particulate Filter (PF) Bank1 Delta Pressure", 0x7A), ("Particulate Filter (PF) Bank1 Inlet Temperature", 0x7C), ("Intake Air Temperature", 0x0F),
        ("Exhaust Gas Temperature - Bank1 Sensor1", 0x78), ("Exhaust Gas Temperature - Bank2 Sensor1", 0x79), ("Control Module Voltage", 0x42)
    ]
    private static let whole: Set<Int> = [0x0D, 0x0C, 0x23, 0x63, 0x0B, 0x5C, 0x05, 0x46, 0x33, 0x0F, 0x78, 0x79, 0x7C]

    /// Java's Math.round (half up).
    private static func rnd(_ v: Double) -> Int { v.isFinite && abs(v) < 1e9 ? Int((v + 0.5).rounded(.down)) : 0 }
    private static func r1(_ v: Double) -> Double { Double(rnd(v * 10)) / 10 }
    private static func r2(_ v: Double) -> Double { Double(rnd(v * 100)) / 100 }

    /// Economic score 0-100 (same as the Android app and the trip details page); `ref` is this car's average km/L.
    static func ecoScore(_ t: Trip, ref: Double?) -> Int {
        var eff = 24.0   // score when the drive has no fuel data
        // reference economy: the rated mileage when one is set, otherwise the average passed in
        let anchor: Double? = Rated.km > 0 ? Rated.km : ref
        if let k = t.kmpl, let r = anchor, r > 0 { eff = 40 * max(0, min(1, (k / r - 0.6) / 0.8)) }
        let idleShare = t.durationS > 0 ? max(0, min(1, t.idleS / t.durationS)) : 0
        let idle = 20 * (1 - max(0, min(1, idleShare / 0.25)))
        let revs = max(0, 15 - Double((t.overRev ?? 0) + (t.coldRev ?? 0)) * 2)
        let per10 = Double((t.rapidAcc ?? 0) + (t.hardBrake ?? 0) + (t.suddenBrake ?? 0)) * 10 / max(t.distanceKm, 5)
        let smooth = max(0, 25 - per10 * 5)
        return Int(max(0, min(100, eff + idle + revs + smooth)))
    }

    /// Whole-trip workbook laid out like a "Driving records" file: a summary sheet and a second-by-second "Driving Details" sheet
    /// with 28 columns. Readings the car did not report are written as 0.
    static func tripBook(_ t: Trip, _ track: [TrackPoint], dep: String, arr: String, ecoRef: Double?) -> [XSheet] {
        let us = Locale(identifier: "en_US")
        let fmt = DateFormatter(); fmt.locale = us; fmt.dateFormat = "MMM d, yyyy 'at' h:mm\u{202F}a"
        let tm = DateFormatter(); tm.locale = us; tm.dateFormat = "HH:mm:ss"
        let end = t.end.timeIntervalSince1970 > 0 ? t.end : t.start
        let mins = rnd(t.durationS / 60)
        let speeds = track.map { $0.speed }
        let rpms = track.map { $0.rpm }
        func h(_ s: String) -> XC { XC(s, 2) }
        let avgSp: Double = speeds.isEmpty ? t.avgSpeed : speeds.reduce(0, +) / Double(speeds.count)
        let avgRpm: Double = rpms.isEmpty ? 0 : rpms.reduce(0, +) / Double(rpms.count)
        let s1: [[Any?]] = [
            [XC("Driving records", 3)],
            [h("Dep."), " " + dep, h("Arr."), " " + arr],
            [h("Departure time"), fmt.string(from: t.start), h("Arrival time"), fmt.string(from: end)],
            [h("Time"), mins == 1 ? "1 minute" : "\(mins) minutes", h("Dist."), r2(t.distanceKm)],
            [],
            [XC("General data", 4)],
            [h("Safety score"), h("Economic score"), h("Fuel efficiency"), h("Fuel Consumed")],
            [t.driveScore, ecoScore(t, ref: ecoRef), t.kmpl.map { r2($0) } ?? 0.0, r2(t.fuelL)],
            [],
            [h("Rapid Decel."), h("Rapid Acc."), h("Speeding"), h("Max Coolant Temp")],
            [(t.hardBrake ?? 0) + (t.suddenBrake ?? 0), t.rapidAcc ?? 0, t.overspeed ?? 0, rnd(t.maxCoolant ?? 0)],
            [],
            [h("Avg. speed"), h("Max Speed"), h("Avg. RPM"), h("Max RPM")],
            [r2(avgSp), rnd(max(t.maxSpeed, speeds.max() ?? 0)), r2(avgRpm), rnd(max(t.maxRpm ?? 0, rpms.max() ?? 0))]
        ] + (Rated.km > 0 ? [   // extra block only when a rated mileage is set
            [],
            [XC("Rated mileage", 4)],
            [h("Rated km/L"), h("Achieved km/L"), h("Vs rated %"), h("Extra fuel (L)")],
            [r2(Rated.km), t.kmpl.map { r2($0) } ?? 0.0, Rated.pct(t).map { r1($0) } ?? 0.0, Rated.extraFuel(t).map { r2($0) } ?? 0.0],
            [h("Main causes"), Rated.causes(t).isEmpty ? "-" : Rated.causes(t).joined(separator: "; ")]
        ] as [[Any?]] : [])
        var hdr: [Any?] = [h("Time"), h("Lat."), h("Lon.")]
        for c in detailCols { hdr.append(h(c.0)) }
        var s2: [[Any?]] = [[XC("Driving Details", 3)], hdr]
        for p in track {
            var row: [Any?] = [tm.string(from: Date(timeIntervalSince1970: p.t)), p.lat, p.lon]
            for (_, pid) in detailCols {
                let v: Double = pid == 0x0D ? p.speed : pid == 0x0C ? p.rpm : (p.pids?[String(format: "%X", pid)] ?? 0)
                row.append(whole.contains(pid) ? rnd(v) as Any : r1(v) as Any)
            }
            s2.append(row)
        }
        return [
            XSheet(name: "Driving records", rows: s1, merges: ["A1:D1", "A6:D6"] + (Rated.km > 0 ? ["A16:D16"] : []), widths: [31, 34, 24, 34]),
            XSheet(name: "Driving Details", rows: s2, merges: ["A1:AB1"], widths: [12] + Array(repeating: 14, count: 27))
        ]
    }
}


/// The car's rated mileage (km per litre) and how one trip compares with it. Same wording and maths as the Android app.
enum Rated {
    /// The rated km/L saved in the vehicle; 0 means the feature is off.
    /// Store is main-actor isolated; every caller (trip page, Excel export, share) runs on the main thread, so read it with assumeIsolated.
    static var km: Double { MainActor.assumeIsolated { Store.shared.vehicle.ratedKmpl } }
    /// This drive's economy as a percentage of the rating (100 = exactly on the rating); nil without a rating or fuel data.
    static func pct(_ t: Trip) -> Double? {
        guard km > 0, let k = t.kmpl else { return nil }   // need both a rating and a measured economy
        return k / km * 100                                 // achieved ÷ rated, as a percentage
    }
    /// Litres burnt above what the rating would have used for the same distance (negative = fuel saved).
    static func extraFuel(_ t: Trip) -> Double? {
        guard km > 0, t.distanceKm >= 0.5, t.fuelL > 0 else { return nil }   // too short or no fuel data: no figure
        return t.fuelL - t.distanceKm / km                                  // used minus what 17 km/L would have used
    }
    /// Habits that cost fuel on this drive, taken from the counters the trip already stores.
    static func causes(_ t: Trip) -> [String] {
        var c: [String] = []
        let idleShare = t.durationS > 0 ? t.idleS / t.durationS : 0   // fraction of the drive spent idling
        if idleShare >= 0.08 {                                        // 8 % or more counts as a cause
            let f = (t.idleFuel ?? 0) > 0.005 ? String(format: " (%.2f L)", t.idleFuel ?? 0) : ""   // litres burnt idling, when known
            c.append(String(format: "idling %.0f %% of the drive", idleShare * 100) + f)
        }
        let acc = t.rapidAcc ?? 0                                      // rapid accelerations
        if acc > 0 { c.append("\(acc) rapid acceleration" + (acc == 1 ? "" : "s")) }
        let br = (t.hardBrake ?? 0) + (t.suddenBrake ?? 0)             // hard + sudden brakes together
        if br > 0 { c.append("\(br) hard brake" + (br == 1 ? "" : "s")) }
        let sp = t.overspeed ?? 0                                      // speeding events
        if sp > 0 { c.append("\(sp) speeding event" + (sp == 1 ? "" : "s")) }
        let rv = (t.overRev ?? 0) + (t.coldRev ?? 0)                   // over-rev and cold-rev moments
        if rv > 0 { c.append("\(rv) high-rev moments") }
        return c
    }
    /// "90 % of rated 17 km/L"
    static func line(_ t: Trip) -> String? {
        guard let p = pct(t) else { return nil }
        return String(format: "%.0f %% of rated %@ km/L", p, String(format: "%g", (km * 10).rounded() / 10))
    }
}
