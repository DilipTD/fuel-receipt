// ═══════════════════════════════════════════════════════════
// FILE: FuelView.swift
// WHAT: Fuel page: fill-up cards, full-to-full economy, monthly stats, trips after each fill-
//        up, add/edit fill-up and map.
// DEBUG: FuelStats.infos is the brain (economy, missed fills, trips after fill-up). Wrong
//        economy: print FuelStats.infos. Gas (CNG/LPG) fills are flagged log.gas and kept out
//        of petrol economy.
// ═══════════════════════════════════════════════════════════

import SwiftUI
import PhotosUI
import Charts
import MapKit
import CoreLocation
import UniformTypeIdentifiers

/// Per-fill numbers used by the list, stats and charts (same as the Android FuelMath).
struct FillInfo: Identifiable {
    var id: UUID { log.id }
    let log: FuelLog
    let sinceKm: Double
    let econ: Double?
    let tripCost: Double
    let tripFuel: Double
    let tripN: Int
    /// trips driven after this fill-up (until the next fill-up, or now for the latest)
    var afterN = 0
    var afterKm = 0.0
    var afterFuel = 0.0
    var afterCost = 0.0
    /// odometer km driven after this fill-up (until the next fill-up, or now), to compare with the km the drives recorded
    var afterOdoKm = 0.0
}

struct FuelPeriod { var total = 0.0, thisYear = 0.0, prevYear = 0.0, thisMonth = 0.0, prevMonth = 0.0 }
struct FuelMonth { let label: String; let cost: Double; let qty: Double; let km: Double; let fills: Int }

struct FuelResult {
    var count = FuelPeriod(), qty = FuelPeriod(), cost = FuelPeriod(), dist = FuelPeriod()
    var minFill: Double?, maxFill: Double?
    var econAvg: Double?, econBest: Double?, econWorst: Double?
    var lowBill: Double?, highBill: Double?, bestPrice: Double?, worstPrice: Double?
    var ckmAvg: Double?, ckmBest: Double?, ckmWorst: Double?
    var costPerDay: Double?, costPerMonth: Double?
    var distTotal = 0.0, lastOdo = 0.0
    var kmPerDay: Double?, kmPerMonth: Double?
    var months: [FuelMonth] = []
}

enum FuelStats {
    /// Newest first. Economy between consecutive full tanks; a "missed previous fill-up" breaks the chain.
    static func infos(_ logs: [FuelLog], _ trips: [Trip], _ price: Double, nowOdo: Double = 0) -> [FillInfo] {
        let asc = logs.sorted { ($0.date, $0.odo) < ($1.date, $1.odo) }
        var out: [FillInfo] = []
        var prev: FuelLog? = nil
        var prevFull: FuelLog? = nil
        var qtySinceFull = 0.0
        for l in asc {
            var econ: Double? = nil
            let missed = l.missed ?? false
            if prevFull != nil { qtySinceFull += l.litres }
            if l.full {
                if let p = prevFull, !missed, l.odo > p.odo, qtySinceFull > 0 { econ = (l.odo - p.odo) / qtySinceFull }
                prevFull = l
                qtySinceFull = 0
            }
            if missed { prevFull = l.full ? l : nil; qtySinceFull = 0 }
            var tr: [Trip] = []
            if let p = prev { tr = trips.filter { $0.start >= p.date && $0.start < l.date } }
            let since: Double = prev.map { l.odo > $0.odo ? l.odo - $0.odo : 0 } ?? 0
            let tc: Double = tr.reduce(0.0) { $0 + $1.cost(price) }
            let tf: Double = tr.reduce(0.0) { $0 + $1.fuelL }
            out.append(FillInfo(log: l, sinceKm: since, econ: econ, tripCost: tc, tripFuel: tf, tripN: tr.count))
            prev = l
        }
        for i in out.indices {
            let from = out[i].log.date
            let to = i + 1 < out.count ? out[i + 1].log.date : Date.distantFuture
            let af = trips.filter { $0.start >= from && $0.start < to }
            out[i].afterN = af.count
            out[i].afterKm = af.reduce(0.0) { $0 + $1.distanceKm }
            out[i].afterFuel = af.reduce(0.0) { $0 + $1.fuelL }
            out[i].afterCost = af.reduce(0.0) { $0 + $1.cost(price) }
            let endOdo = i + 1 < out.count ? out[i + 1].log.odo : nowOdo
            out[i].afterOdoKm = endOdo > out[i].log.odo ? endOdo - out[i].log.odo : 0
        }
        return out.reversed()
    }

    static func movingAvg(_ v: [Double], _ n: Int) -> [Double] {
        v.indices.map { i in let s = v[max(0, i - n + 1)...i]; return s.reduce(0, +) / Double(s.count) }
    }

    static func ym(_ d: Date) -> Int { let c = Calendar.current.dateComponents([.year, .month], from: d); return (c.year ?? 0) * 12 + (c.month ?? 1) - 1 }

    static func per(_ info: [FillInfo], _ cur: Int, _ sel: (FillInfo) -> Double) -> FuelPeriod {
        var p = FuelPeriod()
        let year = cur / 12
        for i in info {
            let v = sel(i)
            let k = ym(i.log.date)
            p.total += v
            if k / 12 == year { p.thisYear += v }
            if k / 12 == year - 1 { p.prevYear += v }
            if k == cur { p.thisMonth += v }
            if k == cur - 1 { p.prevMonth += v }
        }
        return p
    }

    static func avg(_ a: [Double]) -> Double? { a.isEmpty ? nil : a.reduce(0, +) / Double(a.count) }

    static func compute(_ info: [FillInfo], now: Date = Date()) -> FuelResult {
        var r = FuelResult()
        let cur = ym(now)
        r.count = per(info, cur) { _ in 1 }
        r.qty = per(info, cur) { $0.log.litres }
        r.cost = per(info, cur) { $0.log.cost }
        r.dist = per(info, cur) { $0.sinceKm }
        let logs = info.map { $0.log }
        let asc = logs.sorted { $0.odo < $1.odo }
        let econs = info.compactMap { $0.econ }
        let bills = logs.filter { $0.cost > 0 }.map { $0.cost }
        let prices = logs.filter { $0.litres > 0 && $0.cost > 0 }.map { $0.cost / $0.litres }
        let ckm = info.filter { $0.sinceKm > 0 && $0.log.cost > 0 }.map { $0.log.cost / $0.sinceKm }
        r.minFill = logs.filter { $0.litres > 0 }.map { $0.litres }.min()
        r.maxFill = logs.map { $0.litres }.max()
        r.econAvg = avg(econs); r.econBest = econs.max(); r.econWorst = econs.min()
        r.lowBill = bills.min(); r.highBill = bills.max(); r.bestPrice = prices.min(); r.worstPrice = prices.max()
        r.ckmAvg = avg(ckm); r.ckmBest = ckm.min(); r.ckmWorst = ckm.max()
        var days = 0
        if let a = logs.map({ $0.date }).min(), let b = logs.map({ $0.date }).max() { days = max(1, Int(b.timeIntervalSince(a) / 86400)) }
        let spend: Double = logs.reduce(0.0) { $0 + $1.cost }
        r.distTotal = asc.count > 1 ? asc[asc.count - 1].odo - asc[0].odo : 0
        r.lastOdo = asc.last?.odo ?? 0
        let monthsF = Double(days) / 30.4375
        if days > 0 { r.costPerDay = spend / Double(days) }
        if monthsF >= 1 { r.costPerMonth = spend / monthsF } else if days > 0 { r.costPerMonth = spend }
        if days > 0 && r.distTotal > 0 { r.kmPerDay = r.distTotal / Double(days) }
        if monthsF >= 1 && r.distTotal > 0 { r.kmPerMonth = r.distTotal / monthsF } else if days > 0 && r.distTotal > 0 { r.kmPerMonth = r.distTotal }
        var months: [FuelMonth] = []
        for back in stride(from: 11, through: 0, by: -1) {
            let k = cur - back
            var dc = DateComponents(); dc.year = k / 12; dc.month = k % 12 + 1; dc.day = 1
            let d = Calendar.current.date(from: dc) ?? now
            let m = info.filter { ym($0.log.date) == k }
            let c: Double = m.reduce(0.0) { $0 + $1.log.cost }
            let q: Double = m.reduce(0.0) { $0 + $1.log.litres }
            let km: Double = m.reduce(0.0) { $0 + $1.sinceKm }
            months.append(FuelMonth(label: d.text("MMM"), cost: c, qty: q, km: km, fills: m.count))
        }
        r.months = months
        return r
    }
}

extension Store {
    /// Prices every drive with the fill-up made before it started (like the Android app).
    func repriceTrips() {
        let fills = fuel.filter { $0.gas != true && $0.litres > 0 && $0.cost > 0 }.sorted { $0.date < $1.date }
        guard let firstFill = fills.first else { return }
        var changed = false
        var ts = trips
        for i in ts.indices {
            let f = fills.last { $0.date <= ts[i].start } ?? firstFill
            let p = f.cost / f.litres
            if abs(p - (ts[i].fuelPrice ?? 0)) > 0.001 { ts[i].fuelPrice = p; changed = true }
        }
        if changed { trips = ts }
    }
}

// MARK: - Fill-ups page

struct FuelView: View {
    @EnvironmentObject var store: Store
    @State var showAdd = false
    @State var edit: FuelLog?
    @AppStorage("fuelMode") var mode = 0
    @AppStorage("fuelStatTab") var statTab = 0
    @AppStorage("fuelTab") var fuelTab = 0
    @State var importing = false
    @State var exportChoice = false
    @State var share: PDFItem?
    @State var pending: FuelImport.Parsed?
    @State var alertText: String?
    @State var confirmDelete: FuelLog?
    @State var scroll = ScrollTracker()

    var cur: String { store.vehicle.currency }
    func money(_ v: Double) -> String { cur + String(format: "%.0f", v) }
    func money2(_ v: Double?) -> String { v.map { cur + String(format: "%.2f", $0) } ?? "--" }

    var importTypes: [UTType] {
        var t: [UTType] = [.commaSeparatedText, .plainText, .text, .spreadsheet, .data]
        if let x = UTType("org.openxmlformats.spreadsheetml.sheet") { t.insert(x, at: 0) }
        return t
    }

    // MARK: header

    func exportFile(csv: Bool) {
        guard !store.fuel.isEmpty else { alertText = "No fill-ups to export"; return }
        let name = store.vehicle.name.isEmpty ? "My car" : store.vehicle.name
        let label = "fuel-log-" + Date().text("yyyy-MM-dd")
        if csv {
            let u = FileManager.default.temporaryDirectory.appendingPathComponent(label + ".csv")
            if (try? FuelImport.csv(name, store.fuel).write(to: u, atomically: true, encoding: .utf8)) != nil { share = PDFItem(url: u) } else { alertText = "Could not save the file" }
        } else if let u = FuelImport.xlsx(name, store.fuel, label) { share = PDFItem(url: u) } else { alertText = "Could not save the file" }
    }

    func picked(_ r: Result<URL, Error>) {
        guard case .success(let u) = r else { return }
        let ok = u.startAccessingSecurityScopedResource()
        defer { if ok { u.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: u) else { alertText = "Could not read that file"; return }
        pending = FuelImport.parse(FuelImport.decodeAny(d))
    }

    func importMessage() -> String {
        guard let p = pending else { return "" }
        if p.rows.isEmpty {
            var s = p.note.isEmpty ? "No fill-ups found in this file" : p.note
            if p.skipped > 0 { s += " (\(p.skipped) rows could not be read: check the date and number columns)" }
            return s
        }
        let first = p.rows.map { $0.t }.min() ?? Date()
        let last = p.rows.map { $0.t }.max() ?? Date()
        let q: Double = p.rows.reduce(0.0) { $0 + $1.qty }
        let c: Double = p.rows.reduce(0.0) { $0 + $1.cost }
        let dup = FuelImport.duplicates(p.rows, store.fuel)
        var s = "\(p.rows.count) fill-ups found (" + first.text("dd MMM yyyy") + " to " + last.text("dd MMM yyyy") + ")\n"
        s += String(format: "%.1f litres · ", q) + money(c) + "\n"
        if dup > 0 { s += "\(dup) already in your log will be skipped\n" }
        if p.skipped > 0 { s += "\(p.skipped) unreadable rows ignored\n" }
        if !p.note.isEmpty { s += p.note + "\n" }
        let v = store.vehicle.name.isEmpty ? "this vehicle" : store.vehicle.name
        return s + "\nImport into " + v + "?"
    }

    func doImport(_ p: FuelImport.Parsed) {
        let r = FuelImport.importRows(p.rows, into: store)
        pending = nil
        alertText = "Imported \(r.added) fill-ups" + (r.dup > 0 ? ", skipped \(r.dup) duplicates" : "")
    }

    func deleteFill(_ l: FuelLog) {
        if let r = l.receipt { Receipts.delete(r) }
        store.fuel.removeAll { $0.id == l.id }
        store.repriceTrips()
    }

    func deleteMessage() -> String {
        guard let l = confirmDelete else { return "" }
        return l.date.text("dd MMM yyyy") + " · " + money2(l.cost) + (l.receipt != nil ? " (the attached receipt is removed too)" : "")
    }

    // MARK: list

    func monthLine(_ g: [FillInfo]) -> String {
        let cost: Double = g.reduce(0) { $0 + $1.log.cost }
        let lit: Double = g.reduce(0) { $0 + $1.log.litres }
        let n = g.count
        return money(cost) + " · " + String(format: "%.1f L", lit) + " · \(n) fill-up" + (n == 1 ? "" : "s")
    }

    func qtyLine(_ l: FuelLog) -> String {
        let ppu: Double = l.litres > 0 ? l.cost / l.litres : 0
        return String(format: "%.2f L → %@%.2f/L", l.litres, cur, ppu) + (l.full ? "" : "  (partial)")
    }

    func ckmText(_ f: FillInfo) -> String {
        guard f.sinceKm > 0, f.log.cost > 0 else { return "--" }
        return String(format: "%@%.3f/%@", cur, f.log.cost / Units.dist(f.sinceKm), Units.distLabel)
    }

    func afterLine(_ f: FillInfo) -> String {
        if f.afterN == 0 { return "No trips after this fill-up" }
        let t = f.afterN == 1 ? "1 trip" : "\(f.afterN) trips"
        return t + " · " + Units.distText(f.afterKm, 1) + " · " + String(format: "%.1f L · %@%.0f", f.afterFuel, cur, f.afterCost)
    }

    /// Drives are matched to a fill-up by date and time (from this fill-up until the next). When the odometer moved
    /// clearly more than the drives recorded, say how much was not recorded, so the gap is visible instead of hidden.
    func gapLine(_ f: FillInfo) -> String? {
        guard f.afterOdoKm > 20, f.afterOdoKm - f.afterKm > max(10, f.afterOdoKm * 0.1) else { return nil }
        return Lf("%@ driven but not recorded", Units.distText(f.afterOdoKm - f.afterKm, 0))   // simple wording: only the missing distance
    }

    // MARK: stats (Fuelio style)

    func arrow(_ c: Double, _ p: Double, _ trend: Bool) -> (String, Color)? {
        guard trend, p > 0 else { return nil }
        let ch = (c - p) / p
        if ch < -0.05 { return ("↘", Theme.good) }
        if ch > 0.05 { return ("↗", Theme.bad) }
        return ("→", Theme.dim)
    }

    func lit(_ x: Double?) -> String { x.map { String(format: "%.2f L", $0) } ?? "--" }
    func lit1(_ x: Double) -> String { String(format: "%.1f L", x) }
    func ec(_ x: Double?) -> String { x.map { String(format: "%.2f %@/L", Units.dist($0), Units.distLabel) } ?? "--" }
    func perKm(_ x: Double?) -> String { x.map { String(format: "%@%.3f/%@", cur, Units.miles ? $0 * 1.609344 : $0, Units.distLabel) } ?? "--" }
    func dist0(_ x: Double?) -> String { x.map { Units.distText($0, 0) } ?? "--" }
    func dist1(_ x: Double?) -> String { x.map { Units.distText($0, 1) } ?? "--" }

    /// Pump litres between the last two full tanks vs. what the app measured for the drives in between.
    func calibration(_ info: [FillInfo]) -> (app: Double, real: Double, factor: Double)? {
        guard let i = info.firstIndex(where: { $0.econ != nil }) else { return nil }
        let l = info[i].log
        guard let pf = info.dropFirst(i + 1).first(where: { $0.log.full })?.log else { return nil }
        let real: Double = info.map { $0.log }.filter { $0.date > pf.date && $0.date <= l.date }.reduce(0) { $0 + $1.litres }
        let app: Double = store.trips.filter { $0.start >= pf.date && $0.start < l.date }.reduce(0) { $0 + $1.fuelL }
        guard app > 0.5, real > 0 else { return nil }
        return (app, real, min(3, max(0.3, real / app * store.vehicle.fuelCorr)))
    }

    // MARK: charts

}

// MARK: - One-shot location for the fill-up page

final class OneShotLocation: NSObject, CLLocationManagerDelegate {
    let mgr = CLLocationManager()
    var done: (@MainActor (CLLocation?) -> Void)?
    override init() { super.init(); mgr.delegate = self; mgr.desiredAccuracy = kCLLocationAccuracyBest }
    @MainActor func get(_ cb: @escaping @MainActor (CLLocation?) -> Void) {
        if let l = Recorder.lastShared, Date().timeIntervalSince(l.timestamp) < 120 { cb(l); return }
        done = cb
        if mgr.authorizationStatus == .notDetermined { mgr.requestWhenInUseAuthorization() }
        mgr.requestLocation()
    }
    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) { let d = done; done = nil; let l = locs.last; Task { @MainActor in d?(l) } }
    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) { let d = done; done = nil; Task { @MainActor in d?(nil) } }
    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        if done != nil && (m.authorizationStatus == .authorizedWhenInUse || m.authorizationStatus == .authorizedAlways) { m.requestLocation() }
    }

    /// Name of the nearest fuel station within about 250 m.
    static func stationNear(_ c: CLLocationCoordinate2D, _ cb: @escaping @MainActor (String?) -> Void) {
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = "petrol station"
        req.region = MKCoordinateRegion(center: c, latitudinalMeters: 600, longitudinalMeters: 600)
        if #available(iOS 17.0, *) { req.pointOfInterestFilter = MKPointOfInterestFilter(including: [.gasStation]) }
        MKLocalSearch(request: req).start { res, _ in
            let here = CLLocation(latitude: c.latitude, longitude: c.longitude)
            let best = res?.mapItems.min { a, b in
                (a.placemark.location?.distance(from: here) ?? 1e9) < (b.placemark.location?.distance(from: here) ?? 1e9)
            }
            let d = best?.placemark.location?.distance(from: here) ?? 1e9
            let name: String? = d < 250 ? best?.name : nil
            Task { @MainActor in cb(name) }
        }
    }
}

// MARK: - Add / edit fill-up

struct FuelAddView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    var editing: FuelLog? = nil

    enum Field { case qty, price, cost }
    @FocusState var focus: Field?
    @State var order: [Field] = []
    @State var guarding = false

    @State var tripMeter = false
    @State var date = Date()
    @State var odo = ""
    @State var qty = ""
    @State var price = ""
    @State var cost = ""
    @State var full = true
    @State var missed = false
    @State var gas = false
    @State var note = ""
    @State var station = ""
    @State var lat: Double?
    @State var lon: Double?
    @State var address = ""
    @State var pick: PhotosPickerItem?
    @State var receipt: UIImage?
    @State var receiptName: String?
    @State var camera = false
    @State var fullSize = false
    @State var confirmRemove = false
    @State var confirmDelete = false
    @State var msg: String?
    @State var locator = OneShotLocation()
    @State var loaded = false

    var cur: String { store.vehicle.currency }
    func num(_ s: String) -> Double? { FuelImport.num(s) }
    var lastOdo: Double {
        let others = store.fuel.filter { $0.id != editing?.id }
        return others.map { $0.odo }.max() ?? store.vehicle.odoKm
    }

    /// The field edited least recently is worked out from the other two.
    func calc(_ changed: Field) {
        if guarding { return }
        order.removeAll { $0 == changed }
        order.append(changed)
        if order.count < 2 { return }
        let last2 = Array(order.suffix(2))
        guard let target = [Field.qty, .price, .cost].first(where: { !last2.contains($0) }) else { return }
        let q = num(qty), p = num(price), c = num(cost)
        var res: Double? = nil
        switch target {
        case .cost: if let q = q, let p = p { res = q * p }
        case .price: if let q = q, let c = c, q > 0 { res = c / q }
        case .qty: if let c = c, let p = p, p > 0 { res = c / p }
        }
        guard let v = res else { return }
        guarding = true
        let s = String(format: "%.2f", v)
        switch target { case .cost: cost = s; case .price: price = s; case .qty: qty = s }
        DispatchQueue.main.async { guarding = false }
    }

    func useLocation(manual: Bool) {
        locator.get { l in
            guard let l = l else { if manual { msg = "No GPS fix yet – allow location and wait a few seconds outdoors" }; return }
            lat = l.coordinate.latitude; lon = l.coordinate.longitude
            Places.name(l.coordinate.latitude, l.coordinate.longitude) { address = $0 }
            if manual || station.isEmpty {
                OneShotLocation.stationNear(l.coordinate) { n in if let n = n, station.isEmpty || manual { station = n } }
            }
        }
    }

    func load() {
        if loaded { return }
        loaded = true
        if let e = editing {
            date = e.date
            odo = String(format: "%.0f", Units.dist(e.odo))
            qty = String(format: "%.2f", e.litres)
            cost = String(format: "%.2f", e.cost)
            price = e.litres > 0 ? String(format: "%.2f", e.cost / e.litres) : ""
            gas = e.gas ?? false; full = e.full; missed = e.missed ?? false; note = e.note ?? ""; station = e.station
            lat = e.lat; lon = e.lon
            if let la = e.lat, let lo = e.lon { Places.name(la, lo) { address = $0 } }
            if let n = e.receipt { receiptName = n; receipt = Receipts.load(n) }
            order = [.qty, .price]
        } else {
            price = String(format: "%.2f", store.vehicle.fuelPrice)
            order = [.price]
            useLocation(manual: false)
        }
    }

    func save() {
        guard let q = num(qty), q > 0 else { msg = "Enter fuel quantity and price or cost"; return }
        let p = num(price)
        guard let c = num(cost) ?? p.map({ q * $0 }) else { msg = "Enter fuel quantity and price or cost"; return }
        let entered: Double? = num(odo).map { Units.miles ? $0 / 0.621371 : $0 }
        let o: Double = tripMeter ? lastOdo + (entered ?? 0) : (entered ?? store.vehicle.odoKm)
        var f = FuelLog(date: date, odo: o, litres: q, cost: c, full: full, station: station.trimmingCharacters(in: .whitespaces))
        f.lat = lat; f.lon = lon; f.gas = (store.vehicle.isDual && gas) ? true : nil
        let n = note.trimmingCharacters(in: .whitespaces)
        f.note = n.isEmpty ? nil : n
        f.missed = missed ? true : nil
        if let r = receipt { f.receipt = receiptName ?? Receipts.save(r) }
        if let e = editing, let old = e.receipt, old != f.receipt { Receipts.delete(old) }
        if let e = editing, let i = store.fuel.firstIndex(where: { $0.id == e.id }) { f.id = e.id; store.fuel[i] = f } else { store.fuel.append(f) }
        if c > 0 { if f.gas == true { store.vehicle.gasPrice = c / q } else { store.vehicle.fuelPrice = c / q } }
        if o > store.vehicle.odoKm { store.vehicle.odoKm = o }
        store.repriceTrips()
        if full && f.gas != true { store.autoCalibrate() }
        dismiss()
    }
}

/// Receipt photos stored as JPEG files in Documents/receipts.
enum Receipts {
    static var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("receipts")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func save(_ img: UIImage) -> String? {
        let scale = min(1, 1600 / max(img.size.width, img.size.height))
        let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
        let small = UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        let name = UUID().uuidString + ".jpg"
        guard let d = small.jpegData(compressionQuality: 0.7), (try? d.write(to: dir.appendingPathComponent(name))) != nil else { return nil }
        return name
    }
    static func load(_ name: String) -> UIImage? { UIImage(contentsOfFile: dir.appendingPathComponent(name).path) }
    static func delete(_ name: String) { try? FileManager.default.removeItem(at: dir.appendingPathComponent(name)) }
}

struct CameraPicker: UIViewControllerRepresentable {
    let done: (UIImage) -> Void
    @Environment(\.dismiss) var dismiss
    func makeCoordinator() -> C { C(self) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    final class C: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ p: CameraPicker) { parent = p }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { parent.done(img) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
