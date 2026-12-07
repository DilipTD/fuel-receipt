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
                        NavigationLink { TripReplayView(trip: t, points: points) } label: { RouteMap(points: points, interactive: false, limits: limits, events: TripEvents.analyze(points, limit: Double(store.vehicle.speedAlert))).allowsHitTesting(false) }
                        VStack {
                            HStack { Spacer(); Button { shareText() } label: { Image(systemName: "square.and.arrow.up").font(.system(size: 16, weight: .semibold)).foregroundColor(.white).frame(width: 40, height: 40).background(Color(red: 0.06, green: 0.09, blue: 0.12).opacity(0.8)).clipShape(Circle()) } }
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
                    exportBtn("Excel") { TripExport.xlsx(t, points, dep: dep, arr: arr, vehicle: store.vehicle) }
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

    /// Economic score 0-100, built from what saves fuel in this car:
    ///  40  fuel economy of the drive against this car's own average (equal = 20, 40 % better = 40; no fuel data = 24)
    ///  20  idling (none = 20, a quarter of the drive or more = 0)
    ///  15  engine revs (each over-rev or cold-rev takes 2)
    ///  25  smoothness: rapid acceleration and hard braking per 10 km
    private func ecoScore(_ t: Trip, _ accs: Int, _ brakes: Int) -> Double {
        var eff = 24.0
        if let k = t.kmpl, let ref = store.avgEconomy(), ref > 0 { eff = 40 * max(0, min(1, (k / ref - 0.6) / 0.8)) }
        let idleShare: Double = t.durationS > 0 ? t.idleS / t.durationS : 0
        let idle = 20 * (1 - max(0, min(1, idleShare / 0.25)))
        let revs = max(0, 15 - Double((t.overRev ?? 0) + (t.coldRev ?? 0)) * 2)
        let per10 = Double(accs + brakes) * 10 / max(t.distanceKm, 5)
        let smooth = max(0, 25 - per10 * 5)
        return max(0, min(100, eff + idle + revs + smooth))
    }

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

    /// Minimal Excel workbook: a "Summary" sheet and a "Track" sheet (stored zip, no compression).
    static func xlsx(_ t: Trip, _ p: [TrackPoint], dep: String, arr: String, vehicle v: Vehicle) -> URL? {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
        func col(_ i: Int) -> String { var n = i, s = ""; repeat { s = String(UnicodeScalar(65 + n % 26)!) + s; n = n / 26 - 1 } while n >= 0; return s }
        func sheet(_ rows: [[Any]]) -> String {
            var x = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>"
            for (r, row) in rows.enumerated() {
                x += "<row r=\"\(r + 1)\">"
                for (c, v) in row.enumerated() {
                    let ref = "\(col(c))\(r + 1)"
                    if let d = v as? Double { x += "<c r=\"\(ref)\"><v>\(d)</v></c>" } else if let i = v as? Int { x += "<c r=\"\(ref)\"><v>\(i)</v></c>" }
                    else { x += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t>\(esc("\(v)"))</t></is></c>" }
                }
                x += "</row>"
            }
            return x + "</sheetData></worksheet>"
        }
        var summary: [[Any]] = []
        func add(_ k: String, _ v: Any) { summary.append([k, v]) }
        add("Drive", t.start.text("yyyy-MM-dd HH:mm")); add("Vehicle", v.name); add("Departure", dep); add("Arrival", arr)
        add("Duration (min)", (t.durationS / 60).rounded()); add("Distance (km)", t.distanceKm); add("Fuel (L)", t.fuelL)
        add("Economy (km/L)", t.kmpl ?? 0); add("Cost", t.cost(v.fuelPrice)); add("CO2 (kg)", t.co2Kg); add("Avg speed (km/h)", t.avgSpeed)
        add("Max speed (km/h)", t.maxSpeed); add("Max RPM", t.maxRpm ?? 0); add("Idle (min)", t.idleS / 60); add("Score", t.driveScore)
        let brakes: Int = (t.hardBrake ?? 0) + (t.suddenBrake ?? 0)
        add("Rapid acc.", t.rapidAcc ?? 0); add("Rapid decel.", brakes); add("Speeding", t.overspeed ?? 0); add("Harsh cornering", t.corner ?? 0)
        add("Odometer on dep. (km)", t.odoStart)
        var track: [[Any]] = [["Time", "Latitude", "Longitude", "Speed (km/h)", "RPM"]]
        for x in p { track.append([Date(timeIntervalSince1970: x.t).text("yyyy-MM-dd HH:mm:ss"), x.lat, x.lon, x.speed, x.rpm]) }
        let files: [(String, String)] = [
            ("[Content_Types].xml", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>"),
            ("_rels/.rels", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"),
            ("xl/workbook.xml", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Summary\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Track\" sheetId=\"2\" r:id=\"rId2\"/></sheets></workbook>"),
            ("xl/_rels/workbook.xml.rels", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/></Relationships>"),
            ("xl/worksheets/sheet1.xml", sheet(summary)),
            ("xl/worksheets/sheet2.xml", sheet(track))]
        return save("carobd_trip_\(t.start.text("yyyyMMdd_HHmm")).xlsx", Zip.stored(files.map { ($0.0, Data($0.1.utf8)) }))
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
