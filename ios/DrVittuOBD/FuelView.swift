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
    static func infos(_ logs: [FuelLog], _ trips: [Trip], _ price: Double) -> [FillInfo] {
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
        }
        return out.reversed()
    }

    static func movingAvg(_ v: [Double], _ n: Int) -> [Double] {
        v.indices.map { i in let s = v[max(0, i - n + 1)...i]; return s.reduce(0, +) / Double(s.count) }
    }

    private static func ym(_ d: Date) -> Int { let c = Calendar.current.dateComponents([.year, .month], from: d); return (c.year ?? 0) * 12 + (c.month ?? 1) - 1 }

    private static func per(_ info: [FillInfo], _ cur: Int, _ sel: (FillInfo) -> Double) -> FuelPeriod {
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

    private static func avg(_ a: [Double]) -> Double? { a.isEmpty ? nil : a.reduce(0, +) / Double(a.count) }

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
    @State private var showAdd = false
    @State private var edit: FuelLog?
    @AppStorage("fuelMode") private var mode = 0
    @AppStorage("fuelStatTab") private var statTab = 0
    @AppStorage("fuelTab") private var fuelTab = 0
    @State private var importing = false
    @State private var exportChoice = false
    @State private var share: PDFItem?
    @State private var pending: FuelImport.Parsed?
    @State private var alertText: String?
    @State private var confirmDelete: FuelLog?
    @State private var scrollY: CGFloat = 0

    private var cur: String { store.vehicle.currency }
    private func money(_ v: Double) -> String { cur + String(format: "%.0f", v) }
    private func money2(_ v: Double?) -> String { v.map { cur + String(format: "%.2f", $0) } ?? "--" }

    var body: some View {
        let gasView = store.vehicle.isDual && fuelTab == 1
        let logs = store.vehicle.isDual ? store.fuel.filter { ($0.gas ?? false) == gasView } : store.fuel
        let info = FuelStats.infos(logs, gasView ? [] : store.trips, gasView ? store.vehicle.gasPrice : store.vehicle.fuelPrice)
        ScrollViewReader { proxy in
        ZStack(alignment: .bottomTrailing) {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                CollapsingTitle(title: "Fill-ups", y: scrollY).id("top").trackScroll($scrollY)
                if store.vehicle.isDual {
                    HStack(spacing: 8) {
                        ForEach(Array([("Petrol", "fuelpump.fill"), (store.vehicle.gasName, "leaf.fill")].enumerated()), id: \.offset) { i, o in
                            Label(LocalizedStringKey(i == 0 ? (store.vehicle.diesel ? "Diesel" : "Petrol") : o.0), systemImage: o.1).font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 10)
                                .background(fuelTab == i ? Theme.orange : Theme.card).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                                .onTapGesture { fuelTab = i }
                        }
                    }
                    if gasView { Text("Gas fill-ups are counted separately: kg for CNG, litres for LPG.").font(.system(size: 12)).foregroundColor(Theme.dim) }
                }
                modeBar
                if info.isEmpty {
                    Button { showAdd = true } label: {
                        HStack(spacing: 12) {
                            IconBadge(icon: "fuelpump.fill", color: Theme.orange, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("No fill-ups yet").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                                Text("Tap + to add your first one").font(.system(size: 12)).foregroundColor(Theme.dim)
                            }
                            Spacer()
                        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }.buttonStyle(.plain).padding(.top, 8)
                } else if mode == 0 { list(info) } else if mode == 1 { stats(info) } else { charts(info) }
            }.padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 120)
        }.coordinateSpace(name: "scrollSpace")
        FloatingActions(proxy: proxy) { showAdd = true }
        }
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { BarTitle(title: "Fill-ups", y: scrollY) }
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button { importing = true } label: { GlassIcon(icon: "square.and.arrow.down", tint: Theme.cyan) }
                Button { exportChoice = true } label: { GlassIcon(icon: "square.and.arrow.up", tint: Theme.orange) }
                Button { showAdd = true } label: { GlassIcon(icon: "plus", filled: true) }
            }
        }
        .sheet(isPresented: $showAdd) { NavigationStack { FuelAddView() } }
        .sheet(item: $edit) { f in NavigationStack { FuelAddView(editing: f) } }
        .sheet(item: $share) { ShareSheet(items: [$0.url]) }
        .confirmationDialog("Export fuel log", isPresented: $exportChoice, titleVisibility: .visible) {
            Button("Excel (.xlsx)") { exportFile(csv: false) }
            Button("CSV (.csv)") { exportFile(csv: true) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Both formats can be imported back (also into Fuelio).") }
        .fileImporter(isPresented: $importing, allowedContentTypes: importTypes) { r in picked(r) }
        .alert("Import fuel log", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            if let p = pending, !p.rows.isEmpty {
                Button("Import") { doImport(p) }
                Button("Cancel", role: .cancel) { pending = nil }
            } else { Button("OK", role: .cancel) { pending = nil } }
        } message: { Text(importMessage()) }
        .alert(alertText ?? "", isPresented: Binding(get: { alertText != nil }, set: { if !$0 { alertText = nil } })) { Button("OK", role: .cancel) {} }
        .confirmationDialog("Delete this fill-up?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let l = confirmDelete { deleteFill(l) }; confirmDelete = nil }
        } message: { Text(deleteMessage()) }
    }

    private var importTypes: [UTType] {
        var t: [UTType] = [.commaSeparatedText, .plainText, .text, .spreadsheet, .data]
        if let x = UTType("org.openxmlformats.spreadsheetml.sheet") { t.insert(x, at: 0) }
        return t
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 8) {
            Text("Fill-ups").font(.system(size: 30, weight: .bold)).foregroundColor(.white)
            Spacer()
            Button { importing = true } label: { roundLabel("square.and.arrow.down") }
            Button { exportChoice = true } label: { roundLabel("square.and.arrow.up") }
            Button { showAdd = true } label: {
                Image(systemName: "plus").font(.system(size: 20, weight: .bold)).frame(width: 48, height: 48).background(Theme.acc).foregroundColor(.white).clipShape(Circle())
            }
        }
    }

    private var modeBar: some View {
        HStack(spacing: 8) {
            ForEach(Array(["List", "Stats", "Charts"].enumerated()), id: \.offset) { i, l in
                Text(LocalizedStringKey(l)).font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 10)
                    .background(mode == i ? Theme.acc : Theme.card).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                    .onTapGesture { mode = i }
            }
        }
    }

    private func roundLabel(_ icon: String) -> some View {
        Image(systemName: icon).font(.system(size: 17)).frame(width: 44, height: 44).background(Theme.card).foregroundColor(.white).clipShape(Circle())
    }

    private func exportFile(csv: Bool) {
        guard !store.fuel.isEmpty else { alertText = "No fill-ups to export"; return }
        let name = store.vehicle.name.isEmpty ? "My car" : store.vehicle.name
        let label = "fuel-log-" + Date().text("yyyy-MM-dd")
        if csv {
            let u = FileManager.default.temporaryDirectory.appendingPathComponent(label + ".csv")
            if (try? FuelImport.csv(name, store.fuel).write(to: u, atomically: true, encoding: .utf8)) != nil { share = PDFItem(url: u) } else { alertText = "Could not save the file" }
        } else if let u = FuelImport.xlsx(name, store.fuel, label) { share = PDFItem(url: u) } else { alertText = "Could not save the file" }
    }

    private func picked(_ r: Result<URL, Error>) {
        guard case .success(let u) = r else { return }
        let ok = u.startAccessingSecurityScopedResource()
        defer { if ok { u.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: u) else { alertText = "Could not read that file"; return }
        pending = FuelImport.parse(FuelImport.decodeAny(d))
    }

    private func importMessage() -> String {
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

    private func doImport(_ p: FuelImport.Parsed) {
        let r = FuelImport.importRows(p.rows, into: store)
        pending = nil
        alertText = "Imported \(r.added) fill-ups" + (r.dup > 0 ? ", skipped \(r.dup) duplicates" : "")
    }

    private func deleteFill(_ l: FuelLog) {
        if let r = l.receipt { Receipts.delete(r) }
        store.fuel.removeAll { $0.id == l.id }
        store.repriceTrips()
    }

    private func deleteMessage() -> String {
        guard let l = confirmDelete else { return "" }
        return l.date.text("dd MMM yyyy") + " · " + money2(l.cost) + (l.receipt != nil ? " (the attached receipt is removed too)" : "")
    }

    // MARK: list

    @ViewBuilder private func list(_ info: [FillInfo]) -> some View {
        let avgs = info.compactMap { $0.econ }
        let avg: Double? = avgs.isEmpty ? nil : avgs.reduce(0, +) / Double(avgs.count)
        let spent: Double = info.reduce(0.0) { $0 + $1.log.cost }
        HStack(spacing: 10) {
            StatTile(icon: "creditcard.fill", label: "Total spent", value: money(spent), color: Theme.orange)
            StatTile(icon: "leaf.fill", label: "Avg economy", value: avg.map { String(format: "%.1f", $0) } ?? "--", color: Theme.good)
            StatTile(icon: "calendar", label: "Last fill-up", value: info.map { $0.log.date }.max()?.text("dd MMM") ?? "--", color: Theme.cyan)
        }
        Text("Swipe a fill-up to the left to delete it").font(.system(size: 11.5)).foregroundColor(Theme.dim)
        let months = Dictionary(grouping: info) { $0.log.date.text("yyyy-MM") }
        let firstIds = Set(months.values.compactMap { $0.first?.id })
        ForEach(info) { f in
            if firstIds.contains(f.id) {
                HStack {
                    Text(f.log.date.text("MMMM yyyy")).font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                    Spacer()
                    Text(monthLine(months[f.log.date.text("yyyy-MM")] ?? [])).font(.system(size: 12)).foregroundColor(Theme.dim)
                }.padding(.top, 12)
            }
            SwipeDelete(onDelete: { confirmDelete = f.log }) { card(f, avg) }
        }
    }

    private func monthLine(_ g: [FillInfo]) -> String {
        let cost: Double = g.reduce(0) { $0 + $1.log.cost }
        let lit: Double = g.reduce(0) { $0 + $1.log.litres }
        let n = g.count
        return money(cost) + " · " + String(format: "%.1f L", lit) + " · \(n) fill-up" + (n == 1 ? "" : "s")
    }

    private func econColor(_ f: FillInfo, _ avg: Double?) -> Color {
        guard let e = f.econ else { return Theme.dim }
        if let a = avg, e < a * 0.95 { return Theme.bad }
        return Theme.good
    }

    private func qtyLine(_ l: FuelLog) -> String {
        let ppu: Double = l.litres > 0 ? l.cost / l.litres : 0
        return String(format: "%.2f L → %@%.2f/L", l.litres, cur, ppu) + (l.full ? "" : "  (partial)")
    }

    private func ckmText(_ f: FillInfo) -> String {
        guard f.sinceKm > 0, f.log.cost > 0 else { return "--" }
        return String(format: "%@%.3f/%@", cur, f.log.cost / Units.dist(f.sinceKm), Units.distLabel)
    }

    private func afterLine(_ f: FillInfo) -> String {
        if f.afterN == 0 { return "No trips after this fill-up" }
        let t = f.afterN == 1 ? "1 trip" : "\(f.afterN) trips"
        return t + " · " + Units.distText(f.afterKm, 1) + " · " + String(format: "%.1f L · %@%.0f", f.afterFuel, cur, f.afterCost)
    }

    private func infoRow(_ icon: String, _ c: Color, _ text: String, _ tc: Color = .white) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 15)).foregroundColor(c).frame(width: 20)
            Text(text.loc).font(.system(size: 15)).foregroundColor(tc).lineLimit(2)
            Spacer(minLength: 0)
        }
    }

    private func card(_ f: FillInfo, _ avg: Double?) -> some View {
        let l = f.log
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                IconBadge(icon: "fuelpump.fill", color: Theme.violet)
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.date.text("dd-MM-yyyy")).font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                    Text(money2(l.cost)).font(.system(size: 19, weight: .bold)).foregroundColor(.white)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text(String(format: "%.0f %@", Units.dist(l.odo), Units.distLabel)).font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                    if f.sinceKm > 0 { Pill(text: Units.distText(f.sinceKm, 1), color: Theme.violet) }
                }
            }
            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1).padding(.vertical, 2)
            infoRow("drop.fill", Theme.violet, qtyLine(l))
            HStack(spacing: 10) {
                Image(systemName: "chart.bar.fill").font(.system(size: 15)).foregroundColor(Theme.violet).frame(width: 20)
                Text(f.econ.map { Units.econText($0, 2) } ?? "--").font(.system(size: 15, weight: .bold)).foregroundColor(econColor(f, avg))
                Image(systemName: "banknote").font(.system(size: 15)).foregroundColor(Theme.violet).padding(.leading, 8)
                Text(ckmText(f)).font(.system(size: 15)).foregroundColor(Theme.dim)
                Spacer(minLength: 0)
            }
            if !l.station.isEmpty || l.lat != nil { infoRow("mappin.and.ellipse", Theme.orange, l.station.isEmpty ? "Location saved" : l.station) }
            if let n = l.note, !n.isEmpty { infoRow("note.text", Theme.dim, n, Theme.dim) }
            if l.receipt != nil { Pill(text: "📄 Receipt attached", color: Theme.good) }
            if !(l.gas ?? false) { infoRow("point.topleft.down.curvedto.point.bottomright.up", Theme.cyan, afterLine(f), f.afterN > 0 ? Theme.cyan : Theme.dim) }
        }
        .padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { edit = l }
        .contextMenu {
            Button { edit = l } label: { Label("Edit", systemImage: "pencil") }
            Button(role: .destructive) { confirmDelete = l } label: { Label("Delete", systemImage: "trash") }
        }
    }

    // MARK: stats (Fuelio style)

    private func hero(_ a: String, _ b: String) -> some View {
        HStack(spacing: 22) {
            Image(systemName: a).font(.system(size: 46, weight: .semibold)).foregroundColor(.white)
            Image(systemName: b).font(.system(size: 34, weight: .semibold)).foregroundColor(Color(red: 1, green: 0.85, blue: 0.88))
        }
        .frame(maxWidth: .infinity, minHeight: 110)
        .background(LinearGradient(colors: [Color(red: 0.61, green: 0.48, blue: 1), Color(red: 0.48, green: 0.33, blue: 0.91)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func head(_ title: String, _ big: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(LocalizedStringKey(title)).font(.system(size: 14)).foregroundColor(Theme.dim)
            Text(big.loc).font(.system(size: 24, weight: .bold)).foregroundColor(.white).padding(.bottom, 6)
        }
    }

    private func cell(_ icon: String?, _ value: String, _ caption: String, _ color: Color = Theme.violet, arrow: (String, Color)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if let i = icon { Image(systemName: i).font(.system(size: 15)).foregroundColor(color) }
                if let a = arrow { Text(a.0.loc).font(.system(size: 16, weight: .bold)).foregroundColor(a.1) }
                Text(value.loc).font(.system(size: 15, weight: .bold)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.7)
            }
            if !caption.isEmpty { Text(LocalizedStringKey(caption)).font(.system(size: 11)).foregroundColor(Theme.dim) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func arrow(_ c: Double, _ p: Double, _ trend: Bool) -> (String, Color)? {
        guard trend, p > 0 else { return nil }
        let ch = (c - p) / p
        if ch < -0.05 { return ("↘", Theme.good) }
        if ch > 0.05 { return ("↗", Theme.bad) }
        return ("→", Theme.dim)
    }

    private func periods(_ p: FuelPeriod, _ f: @escaping (Double) -> String, _ icon: String?, trend: Bool = false) -> some View {
        VStack(spacing: 12) {
            HStack {
                cell(trend ? nil : icon, f(p.thisYear), "This year", arrow: arrow(p.thisYear, p.prevYear, trend))
                cell(trend ? nil : icon, f(p.thisMonth), "This month", arrow: arrow(p.thisMonth, p.prevMonth, trend))
            }
            HStack {
                cell(nil, f(p.prevYear), "Previous year")
                cell(nil, f(p.prevMonth), "Previous month")
            }
        }
    }

    private func divider() -> some View { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1).padding(.vertical, 6) }
    private func small(_ t: String) -> some View { Text(t.uppercased()).font(.system(size: 11, weight: .bold)).foregroundColor(Theme.dim).frame(maxWidth: .infinity, alignment: .leading) }

    private func lit(_ x: Double?) -> String { x.map { String(format: "%.2f L", $0) } ?? "--" }
    private func lit1(_ x: Double) -> String { String(format: "%.1f L", x) }
    private func ec(_ x: Double?) -> String { x.map { String(format: "%.2f %@/L", Units.dist($0), Units.distLabel) } ?? "--" }
    private func perKm(_ x: Double?) -> String { x.map { String(format: "%@%.3f/%@", cur, Units.miles ? $0 * 1.609344 : $0, Units.distLabel) } ?? "--" }
    private func dist0(_ x: Double?) -> String { x.map { Units.distText($0, 0) } ?? "--" }
    private func dist1(_ x: Double?) -> String { x.map { Units.distText($0, 1) } ?? "--" }

    @ViewBuilder private func stats(_ info: [FillInfo]) -> some View {
        let r = FuelStats.compute(info)
        HStack(spacing: 8) {
            ForEach(Array(["Fill-ups", "Costs", "Distance"].enumerated()), id: \.offset) { i, t in
                Text(LocalizedStringKey(t)).font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 10)
                    .background(statTab == i ? Theme.acc : Theme.card).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                    .onTapGesture { statTab = i }
            }
        }
        if statTab == 0 { statFills(r, info) } else if statTab == 1 { statCosts(r, info) } else { statDistance(r) }
    }

    @ViewBuilder private func statFills(_ r: FuelResult, _ info: [FillInfo]) -> some View {
        hero("fuelpump.fill", "drop.fill").padding(.top, 4)
        CardBox {
            head("Fill-ups", String(format: "%.0f", r.count.total))
            periods(r.count, { String(format: "%.0f", $0) }, "fuelpump.fill")
        }
        CardBox {
            head("Fuel", lit(r.qty.total))
            periods(r.qty, { lit1($0) }, "drop.fill")
            divider()
            HStack { cell("arrow.down.circle", lit(r.minFill), "Min fill-up"); cell("arrow.up.circle", lit(r.maxFill), "Max fill-up") }
        }
        CardBox {
            head("Average fuel consumption", ec(r.econAvg))
            HStack { cell("leaf.fill", ec(r.econBest), "Best fuel consumption", Theme.good); cell("exclamationmark.triangle.fill", ec(r.econWorst), "Worst fuel consumption", Theme.bad) }
        }
        calibrationCard(info)
    }

    @ViewBuilder private func statCosts(_ r: FuelResult, _ info: [FillInfo]) -> some View {
        let trips: Double = info.reduce(0.0) { $0 + $1.tripCost }
        hero("fuelpump.fill", "cylinder.split.1x2.fill").padding(.top, 4)
        CardBox {
            head("Costs", money2(r.cost.total))
            periods(r.cost, { cur + String(format: "%.2f", $0) }, nil, trend: true)
        }
        CardBox {
            HStack { small("Bills"); small("Fuel price") }
            HStack { cell("doc.text.fill", money2(r.lowBill), "Lowest bill", Theme.good); cell("fuelpump.fill", money2(r.bestPrice), "Best price", Theme.good) }.padding(.top, 8)
            HStack { cell("doc.text.fill", money2(r.highBill), "Highest bill", Theme.bad); cell("fuelpump.fill", money2(r.worstPrice), "Worst price", Theme.bad) }.padding(.top, 8)
        }
        CardBox {
            head("Average cost per kilometre", perKm(r.ckmAvg))
            HStack { cell("banknote", perKm(r.ckmBest), "Best cost per kilometre", Theme.good); cell("banknote", perKm(r.ckmWorst), "Worst cost per kilometre", Theme.bad) }
        }
        CardBox {
            HStack { small("Average cost per day"); small("Average cost per month") }
            HStack { cell("calendar", money2(r.costPerDay), "", Theme.bad); cell("calendar", money2(r.costPerMonth), "", Theme.bad) }.padding(.top, 8)
        }
        if trips > 0 { CardBox { head("Cost of OBD-recorded trips", money2(trips)) } }
    }

    @ViewBuilder private func statDistance(_ r: FuelResult) -> some View {
        hero(vehicleIcon, "gauge.medium").padding(.top, 4)
        CardBox { head("Distance driven (first to last fill-up)", dist0(r.distTotal)) }
        CardBox {
            head("Last odo counter value", dist0(r.lastOdo))
            periods(r.dist, { Units.distText($0, 0) }, "gauge.medium")
        }
        CardBox {
            HStack { small("Avg mileage per day"); small("Avg mileage per month") }
            HStack { cell(vehicleIcon, dist1(r.kmPerDay), ""); cell(vehicleIcon, dist1(r.kmPerMonth), "") }.padding(.top, 8)
        }
    }

    /// Pump litres between the last two full tanks vs. what the app measured for the drives in between.
    private func calibration(_ info: [FillInfo]) -> (app: Double, real: Double, factor: Double)? {
        guard let i = info.firstIndex(where: { $0.econ != nil }) else { return nil }
        let l = info[i].log
        guard let pf = info.dropFirst(i + 1).first(where: { $0.log.full })?.log else { return nil }
        let real: Double = info.map { $0.log }.filter { $0.date > pf.date && $0.date <= l.date }.reduce(0) { $0 + $1.litres }
        let app: Double = store.trips.filter { $0.start >= pf.date && $0.start < l.date }.reduce(0) { $0 + $1.fuelL }
        guard app > 0.5, real > 0 else { return nil }
        return (app, real, min(3, max(0.3, real / app * store.vehicle.fuelCorr)))
    }

    @ViewBuilder private func calibrationCard(_ info: [FillInfo]) -> some View {
        if let c = calibration(info) {
            SectionTitle(text: "Calibration", icon: "slider.horizontal.3")
            CardBox {
                HStack { Text("App measured").foregroundColor(Theme.dim); Spacer(); Text(String(format: "%.2f L", c.app)).bold().foregroundColor(.white) }
                HStack { Text("Real (pump)").foregroundColor(Theme.dim); Spacer(); Text(String(format: "%.2f L", c.real)).bold().foregroundColor(.white) }
                HStack { Text("Suggested ×").foregroundColor(Theme.dim); Spacer(); Text(String(format: "%.3f", c.factor)).bold().foregroundColor(Theme.good) }
                Button { store.vehicle.fuelCorr = c.factor; alertText = "Applied" } label: {
                    Text("Apply calibration").bold().frame(maxWidth: .infinity).padding(.vertical, 10).background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }.font(.system(size: 14))
        }
    }

    // MARK: charts

    private func lineCard(_ title: String, _ data: [Double], _ unit: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title.loc).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                Spacer()
                if let l = data.last { Text(String(format: "%.2f", l) + unit).font(.system(size: 12)).foregroundColor(Theme.dim) }
            }
            Chart(Array(data.enumerated()), id: \.offset) { i, v in
                LineMark(x: .value("n", i), y: .value("v", v)).foregroundStyle(c).interpolationMethod(.monotone)
                PointMark(x: .value("n", i), y: .value("v", v)).foregroundStyle(c)
            }.chartXAxis(.hidden).frame(height: 140)
        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func barCard(_ title: String, _ labels: [String], _ vals: [Double], _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.loc).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
            Chart(Array(vals.enumerated()), id: \.offset) { i, v in
                BarMark(x: .value("m", "\(i)·" + labels[i]), y: .value("v", v)).foregroundStyle(c).cornerRadius(3)
            }
            .chartXAxis { AxisMarks { v in AxisValueLabel { if let s = v.as(String.self) { Text(s.components(separatedBy: "·").last ?? s).font(.system(size: 9)) } } } }
            .frame(height: 140)
        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func donut(_ trips: Double, _ spend: Double) -> some View {
        let other: Double = max(0, spend - trips)
        let f: Double = spend > 0 ? min(1, trips / spend) : 0
        return HStack(spacing: 20) {
            ZStack {
                Circle().stroke(Theme.violet, lineWidth: 22)
                Circle().trim(from: 0, to: f).stroke(Theme.cyan, lineWidth: 22).rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text(money(spend)).font(.system(size: 17, weight: .bold)).foregroundColor(.white).minimumScaleFactor(0.6)
                    Text("spent").font(.system(size: 11)).foregroundColor(Theme.dim)
                }.padding(24)
            }.frame(width: 150, height: 150)
            VStack(alignment: .leading, spacing: 10) {
                legend(Theme.cyan, "OBD trips", money(trips))
                legend(Theme.violet, "Other", money(other))
            }
            Spacer(minLength: 0)
        }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func legend(_ c: Color, _ t: String, _ v: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(c).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 1) {
                Text(LocalizedStringKey(t)).font(.system(size: 12)).foregroundColor(Theme.dim)
                Text(v.loc).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
            }
        }
    }

    @ViewBuilder private func charts(_ info: [FillInfo]) -> some View {
        let r = FuelStats.compute(info)
        let asc = Array(info.reversed())
        let econ = asc.compactMap { $0.econ }
        let price = asc.filter { $0.log.litres > 0 && $0.log.cost > 0 }.map { $0.log.cost / $0.log.litres }
        let ckm = asc.filter { $0.sinceKm > 0 && $0.log.cost > 0 }.map { $0.log.cost / $0.sinceKm }
        let sizes = asc.filter { $0.log.litres > 0 }.map { $0.log.litres }
        let labels = r.months.map { $0.label }
        let spendTrips: Double = info.reduce(0.0) { $0 + $1.tripCost }
        let spend: Double = info.reduce(0.0) { $0 + $1.log.cost }
        if econ.count >= 2 {
            SectionTitle(text: "Fuel economy", icon: "leaf.fill")
            lineCard("Economy per fill", econ.map { Units.econVal($0) }, " " + Units.econLabel, Theme.good)
            lineCard("Trend (3-fill average)", FuelStats.movingAvg(econ, 3).map { Units.econVal($0) }, " " + Units.econLabel, Theme.cyan)
        }
        if price.count >= 2 {
            SectionTitle(text: "Fuel price", icon: "drop.fill")
            lineCard("Price per litre", price, " " + cur, Theme.warn)
        }
        if ckm.count >= 2 { lineCard("Cost per km", ckm, " " + cur, Theme.pink) }
        if sizes.count >= 2 { lineCard("Fill-up size", sizes, " L", Theme.violet) }
        if r.months.contains(where: { $0.cost > 0 }) {
            SectionTitle(text: "Last 12 months", icon: "calendar")
            barCard("Spend per month (" + cur + ")", labels, r.months.map { $0.cost }, Theme.orange)
            barCard("Fuel per month (L)", labels, r.months.map { $0.qty }, Theme.cyan)
            if r.months.contains(where: { $0.km > 0 }) { barCard("Distance per month (km)", labels, r.months.map { $0.km }, Theme.acc) }
            barCard("Fill-ups per month", labels, r.months.map { Double($0.fills) }, Theme.violet)
        }
        SectionTitle(text: "Spending split", icon: "chart.pie.fill")
        donut(spendTrips, spend)
        if econ.count < 2 && price.count < 2 {
            Text("Add two or more full-tank fill-ups to see more charts.").font(.system(size: 13)).foregroundColor(Theme.dim).padding(.top, 12)
        }
    }
}

// MARK: - One-shot location for the fill-up page

final class OneShotLocation: NSObject, CLLocationManagerDelegate {
    private let mgr = CLLocationManager()
    private var done: (@MainActor (CLLocation?) -> Void)?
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

struct MapPin: Identifiable { let id = 0; let c: CLLocationCoordinate2D }

// MARK: - Add / edit fill-up

struct FuelAddView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    var editing: FuelLog? = nil

    enum Field { case qty, price, cost }
    @FocusState private var focus: Field?
    @State private var order: [Field] = []
    @State private var guarding = false

    @State private var tripMeter = false
    @State private var date = Date()
    @State private var odo = ""
    @State private var qty = ""
    @State private var price = ""
    @State private var cost = ""
    @State private var full = true
    @State private var missed = false
    @State private var gas = false
    @State private var note = ""
    @State private var station = ""
    @State private var lat: Double?
    @State private var lon: Double?
    @State private var address = ""
    @State private var pick: PhotosPickerItem?
    @State private var receipt: UIImage?
    @State private var receiptName: String?
    @State private var camera = false
    @State private var fullSize = false
    @State private var confirmRemove = false
    @State private var confirmDelete = false
    @State private var msg: String?
    @State private var locator = OneShotLocation()
    @State private var loaded = false

    private var cur: String { store.vehicle.currency }
    private func num(_ s: String) -> Double? { FuelImport.num(s) }
    private var lastOdo: Double {
        let others = store.fuel.filter { $0.id != editing?.id }
        return others.map { $0.odo }.max() ?? store.vehicle.odoKm
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Button { dismiss() } label: { btn("Cancel", Theme.card) }
                    Button { save() } label: { btn(editing == nil ? "Save" : "Update", Theme.good) }
                }
                Text(editing == nil ? "New fill-up" : "Edit fill-up").font(.system(size: 26, weight: .bold)).foregroundColor(.white).padding(.top, 4)
                if store.vehicle.isDual {
                    Picker("Tank", selection: $gas) {
                        Text(store.vehicle.diesel ? "Diesel" : "Petrol").tag(false)
                        Text(LocalizedStringKey(store.vehicle.gasName)).tag(true)
                    }.pickerStyle(.segmented)
                    if gas { Text("Enter kg for CNG, litres for LPG.").font(.system(size: 12)).foregroundColor(Theme.dim) }
                }
                amountCard
                SectionTitle(text: "Date", icon: "calendar")
                HStack {
                    DatePicker("", selection: $date, displayedComponents: .date).labelsHidden()
                    Spacer()
                    DatePicker("", selection: $date, displayedComponents: .hourAndMinute).labelsHidden()
                }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Full tank", isOn: $full)
                    Toggle("Missed previous fill-up", isOn: $missed)
                    field("Note", $note, keyboard: .default)
                }.foregroundColor(.white).padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                SectionTitle(text: "Location", icon: "mappin.and.ellipse")
                locationCard
                SectionTitle(text: "Receipt", icon: "doc.text.fill")
                receiptCard
                if editing != nil {
                    Button { confirmDelete = true } label: { btn("Delete fill-up", Theme.bad) }.padding(.top, 6)
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .keyboardDone()
        .navigationTitle(editing == nil ? "Add fill-up" : "Edit fill-up").navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        .onChange(of: qty) { _, _ in if focus == .qty { calc(.qty) } }
        .onChange(of: price) { _, _ in if focus == .price { calc(.price) } }
        .onChange(of: cost) { _, _ in if focus == .cost { calc(.cost) } }
        .onChange(of: pick) { _, it in
            Task { if let d = try? await it?.loadTransferable(type: Data.self), let img = UIImage(data: d) { receipt = img; receiptName = nil } }
        }
        .sheet(isPresented: $camera) { CameraPicker { img in receipt = img; receiptName = nil } }
        .fullScreenCover(isPresented: $fullSize) { fullView }
        .confirmationDialog("Remove this receipt?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { receipt = nil; receiptName = nil }
        }
        .confirmationDialog("Delete this fill-up?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let e = editing {
                    if let r = e.receipt { Receipts.delete(r) }
                    store.fuel.removeAll { $0.id == e.id }
                    store.repriceTrips()
                }
                dismiss()
            }
        }
        .alert(msg ?? "", isPresented: Binding(get: { msg != nil }, set: { if !$0 { msg = nil } })) { Button("OK", role: .cancel) {} }
    }

    private func btn(_ t: String, _ c: Color) -> some View {
        Text(LocalizedStringKey(t)).font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity).padding(.vertical, 12).background(c).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func field(_ ph: String, _ b: Binding<String>, keyboard: UIKeyboardType = .decimalPad) -> some View {
        TextField(ph, text: b).keyboardType(keyboard).font(.system(size: 17)).foregroundColor(.white)
            .padding(12).background(Color.white.opacity(0.06)).clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func labeled(_ t: String, _ b: Binding<String>, _ f: Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(t.loc).font(.system(size: 13)).foregroundColor(Theme.dim)
            field("0", b).focused($focus, equals: f)
        }
    }

    private func seg(_ t: String, _ on: Bool, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(LocalizedStringKey(t)).font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 10)
                .background(on ? Theme.acc : Color.white.opacity(0.06)).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain)
    }

    private var amountCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                seg("Odo counter", !tripMeter) { tripMeter = false }
                seg("Trip meter", tripMeter) { tripMeter = true }
            }
            Text(tripMeter ? "Trip meter (" + Units.distLabel + " since last fill-up)" : "Odo counter (" + Units.distLabel + ")").font(.system(size: 14)).foregroundColor(.white).padding(.top, 4)
            field("0", $odo)
            Text("Last value: " + String(format: "%.0f %@", Units.dist(lastOdo), Units.distLabel)).font(.system(size: 12)).foregroundColor(Theme.dim)
            HStack(spacing: 10) {
                labeled("Fuel (L)", $qty, .qty)
                labeled("Fuel price (" + cur + "/L)", $price, .price)
            }.padding(.top, 4)
            labeled("Total cost (" + cur + ")", $cost, .cost)
            Pill(text: "⚡ Auto-calculates any 2 → 3rd", color: Theme.cyan).padding(.top, 2)
        }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// The field edited least recently is worked out from the other two.
    private func calc(_ changed: Field) {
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

    private var locationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                IconBadge(icon: "mappin.and.ellipse", color: Theme.orange, size: 32)
                Text("Petrol station").font(.system(size: 16, weight: .bold)).foregroundColor(.white)
            }
            field("Petrol station name", $station, keyboard: .default)
            HStack(spacing: 10) {
                Button { useLocation(manual: true) } label: { btn("Use my location", Theme.orange) }
                Button { lat = nil; lon = nil; address = "" } label: { btn("Clear", Color.white.opacity(0.08)) }
            }
            if let la = lat, let lo = lon {
                let c = CLLocationCoordinate2D(latitude: la, longitude: lo)
                Map(initialPosition: .region(MKCoordinateRegion(center: c, latitudinalMeters: 500, longitudinalMeters: 500))) {
                    Marker("", coordinate: c).tint(.orange)
                }.id("\(la),\(lo)").frame(height: 140).clipShape(RoundedRectangle(cornerRadius: 14)).allowsHitTesting(false)
                Text(address.isEmpty ? String(format: "%.5f, %.5f", la, lo) : address).font(.system(size: 12.5)).foregroundColor(.white)
            } else {
                Text("No location attached – tap \"Use my location\" while at the station.").font(.system(size: 12)).foregroundColor(Theme.dim)
            }
        }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func useLocation(manual: Bool) {
        locator.get { l in
            guard let l = l else { if manual { msg = "No GPS fix yet – allow location and wait a few seconds outdoors" }; return }
            lat = l.coordinate.latitude; lon = l.coordinate.longitude
            Places.name(l.coordinate.latitude, l.coordinate.longitude) { address = $0 }
            if manual || station.isEmpty {
                OneShotLocation.stationNear(l.coordinate) { n in if let n = n, station.isEmpty || manual { station = n } }
            }
        }
    }

    private var receiptCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                IconBadge(icon: "doc.text.fill", color: Theme.good, size: 32)
                Text("Receipt").font(.system(size: 16, weight: .bold)).foregroundColor(.white)
            }
            HStack(spacing: 10) {
                Button { camera = true } label: { btn("Take photo", Theme.good) }
                PhotosPicker(selection: $pick, matching: .images) { btn("Choose image", Color.white.opacity(0.08)) }
            }
            if let r = receipt {
                Image(uiImage: r).resizable().scaledToFill().frame(height: 190).frame(maxWidth: .infinity).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 14)).onTapGesture { fullSize = true }
                HStack(spacing: 10) {
                    Button { fullSize = true } label: { btn("View full size", Color.white.opacity(0.08)) }
                    Button { confirmRemove = true } label: { btn("Remove", Theme.bad) }
                }
            } else {
                Text("No receipt attached.").font(.system(size: 12)).foregroundColor(Theme.dim)
            }
        }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var fullView: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let r = receipt { ScrollView([.vertical, .horizontal]) { Image(uiImage: r).resizable().scaledToFit().frame(width: UIScreen.main.bounds.width) } }
            Button { fullSize = false } label: { Text("Close").bold().padding(.horizontal, 16).padding(.vertical, 8).background(Theme.card).foregroundColor(.white).clipShape(Capsule()) }.padding()
        }
    }

    private func load() {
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

    private func save() {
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

// MARK: - Nearby petrol stations (Home card)
// WHAT: Finds petrol stations near you (Apple Maps search). The price shown is what you last paid at that station
//       (from your fill-up log), because no free live price feed exists.
// DEBUG: NearbyStations.refresh does the search; NearbyStationsCard draws the Home card.

struct NearbyStation: Identifiable {
    let id = UUID()
    let name: String
    let meters: Double
    let item: MKMapItem
    var price: Double?
    var exact = false
}

@MainActor
final class NearbyStations: ObservableObject {
    @Published var list: [NearbyStation] = []
    @Published var state = 0            // 0 searching, 1 done, 2 no location
    private let one = OneShotLocation()
    private var lastAt = Date.distantPast

    func refresh(_ fuel: [FuelLog]) {
        guard Date().timeIntervalSince(lastAt) > 300 || list.isEmpty else { return }
        one.get { [weak self] loc in
            guard let self else { return }
            guard let loc else { self.state = 2; return }
            self.lastAt = Date()
            let req = MKLocalSearch.Request()
            req.naturalLanguageQuery = "petrol station"
            req.region = MKCoordinateRegion(center: loc.coordinate, latitudinalMeters: 15000, longitudinalMeters: 15000)
            if #available(iOS 17.0, *) { req.pointOfInterestFilter = MKPointOfInterestFilter(including: [.gasStation]) }
            MKLocalSearch(request: req).start { res, _ in
                let out: [NearbyStation] = (res?.mapItems ?? []).compactMap { it in
                    guard let l = it.placemark.location else { return nil }
                    let name = it.name ?? "Petrol station"
                    let key = name.lowercased().trimmingCharacters(in: .whitespaces)
                    let hit = fuel.filter { !($0.gas ?? false) && $0.litres > 0 && $0.cost > 0 }.sorted { $0.date > $1.date }.first { f in
                        if let la = f.lat, let lo = f.lon, CLLocation(latitude: la, longitude: lo).distance(from: l) < 250 { return true }
                        return !f.station.isEmpty && f.station.lowercased().trimmingCharacters(in: .whitespaces) == key
                    }
                    return NearbyStation(name: name, meters: l.distance(from: loc), item: it, price: hit.map { $0.cost / $0.litres })
                }.sorted { $0.meters < $1.meters }
                let latest = fuel.filter { !($0.gas ?? false) && $0.litres > 0 && $0.cost > 0 }.max { $0.date < $1.date }.map { $0.cost / $0.litres }
                let filled = out.map { s -> NearbyStation in var x = s; x.exact = s.price != nil; if x.price == nil { x.price = latest }; return x }
                Task { @MainActor in self.list = Array(filled.prefix(12)); self.state = 1 }
            }
        }
    }
}

struct NearbyStationsCard: View {
    @EnvironmentObject var store: Store
    @StateObject private var model = NearbyStations()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "fuelpump.fill").font(.system(size: 20)).foregroundColor(Theme.violet)
                if model.state == 1 && !model.list.isEmpty {
                    Text("\(model.list.count)").font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                    Text("Nearby petrol stations").font(.system(size: 16)).foregroundColor(.white)
                } else {
                    Text(model.state == 1 ? "No petrol stations found nearby" : model.state == 2 ? "Turn on location to find petrol stations" : "Searching petrol stations…")
                        .font(.system(size: 16)).foregroundColor(.white)
                }
                Spacer()
            }
            if model.state == 1 && !model.list.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 22) {
                        ForEach(model.list) { s in
                            Button { s.item.openInMaps() } label: {
                                VStack(spacing: 4) {
                                    HStack(spacing: 10) {
                                        Image(systemName: "fuelpump.fill").font(.system(size: 22)).foregroundColor(Color(red: 0.42, green: 0.31, blue: 0.84))
                                            .frame(width: 52, height: 52).background(Color.white).clipShape(Circle())
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(s.name).font(.system(size: 14, weight: .bold)).foregroundColor(.white).lineLimit(1).frame(maxWidth: 110, alignment: .leading)
                                            Text(s.price.map { String(format: "%@%.2f/%@", store.vehicle.currency, $0, store.vehicle.fuelType == "cng" ? "kg" : "L") } ?? "—")
                                                .font(.system(size: 13, weight: s.price == nil ? .regular : .bold)).foregroundColor(s.price == nil ? Theme.dim : Theme.good)
                                            Text(Units.distText(s.meters / 1000, 1)).font(.system(size: 12.5)).foregroundColor(Theme.dim)
                                        }
                                    }
                                    Text(s.price == nil ? "NEARBY" : (s.exact ? "PAID HERE LAST" : "YOUR LAST FILL-UP")).font(.system(size: 10.5)).foregroundColor(Theme.dim)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onAppear { model.refresh(store.fuel) }
    }
}
