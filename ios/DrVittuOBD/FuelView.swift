import SwiftUI
import PhotosUI
import Charts
import UniformTypeIdentifiers

struct FillInfo: Identifiable {
    var id: UUID { log.id }
    let log: FuelLog
    let sinceKm: Double
    let econ: Double?
}

enum FuelStats {
    /// Newest first. Economy is measured between consecutive full tanks.
    static func infos(_ logs: [FuelLog]) -> [FillInfo] {
        let asc = logs.sorted { ($0.date, $0.odo) < ($1.date, $1.odo) }
        var out: [FillInfo] = []
        var prevOdo: Double? = nil, lastFullOdo: Double? = nil, acc = 0.0
        for l in asc {
            let since = prevOdo.map { max(0, l.odo - $0) } ?? 0
            var econ: Double? = nil
            if l.full {
                if let fo = lastFullOdo {
                    let km = l.odo - fo, lit = acc + l.litres
                    if km > 0 && lit > 0 { econ = km / lit }
                }
                lastFullOdo = l.odo; acc = 0
            } else { acc += l.litres }
            prevOdo = l.odo
            out.append(FillInfo(log: l, sinceKm: since, econ: econ))
        }
        return out.reversed()
    }

    static func movingAvg(_ v: [Double], _ n: Int) -> [Double] {
        v.indices.map { i in let s = v[max(0, i - n + 1)...i]; return s.reduce(0, +) / Double(s.count) }
    }

    static func csv(_ logs: [FuelLog]) -> String {
        var s = "date,odometer_km,litres,cost,full,station\n"
        for l in logs.sorted(by: { $0.date < $1.date }) {
            s += "\(l.date.text("yyyy-MM-dd")),\(String(format: "%.0f", l.odo)),\(String(format: "%.2f", l.litres)),\(String(format: "%.2f", l.cost)),\(l.full ? 1 : 0),\"\(l.station.replacingOccurrences(of: "\"", with: ""))\"\n"
        }
        return s
    }

    /// Fuelio backup ("## Log" section) or any CSV with columns named Date, Odo (km), Fuel (l), Full, Price (total cost), City / Notes.
    static func parseNamed(_ text: String) -> [FuelLog]? {
        let lines = text.components(separatedBy: .newlines)
        guard let hi = lines.firstIndex(where: { $0.contains("Date") && $0.contains("Odo") && $0.contains("Fuel") }) else { return nil }
        func cells(_ l: String) -> [String] {
            var out: [String] = [], cur = "", q = false
            for ch in l { if ch == "\"" { q.toggle() } else if ch == "," && !q { out.append(cur); cur = "" } else { cur.append(ch) } }
            out.append(cur); return out.map { $0.trimmingCharacters(in: .whitespaces) }
        }
        let h = cells(lines[hi]).map { $0.lowercased() }
        func col(_ names: [String]) -> Int? { h.firstIndex { c in names.contains { c.hasPrefix($0) } } }
        guard let cD = col(["date"]), let cO = col(["odo"]), let cF = col(["fuel"]) else { return nil }
        let cP = col(["price (total", "price", "cost"]), cFull = col(["full"]), cCity = col(["city", "station"])
        let fmts = ["yyyy-MM-dd HH:mm", "yyyy-MM-dd", "dd-MM-yyyy", "dd/MM/yyyy"].map { f -> DateFormatter in let d = DateFormatter(); d.dateFormat = f; return d }
        var out: [FuelLog] = []
        for l in lines.dropFirst(hi + 1) {
            if l.hasPrefix("##") { break }
            let c = cells(l)
            guard c.count > max(cD, cO, cF), let d = fmts.compactMap({ $0.date(from: c[cD]) }).first, let lit = Double(c[cF]), lit > 0 else { continue }
            let full = cFull.map { c.count > $0 ? c[$0] != "0" : true } ?? true
            let cost = cP.flatMap { c.count > $0 ? Double(c[$0]) : nil } ?? 0
            out.append(FuelLog(date: d, odo: Double(c[cO]) ?? 0, litres: lit, cost: cost, full: full, station: cCity.flatMap { c.count > $0 ? c[$0] : nil } ?? ""))
        }
        return out
    }

    static func parse(_ text: String) -> [FuelLog] {
        if let named = parseNamed(text), !named.isEmpty { return named }
        var out: [FuelLog] = []
        let fmts = ["yyyy-MM-dd", "dd-MM-yyyy", "dd/MM/yyyy", "yyyy/MM/dd", "dd.MM.yyyy"].map { f -> DateFormatter in let d = DateFormatter(); d.dateFormat = f; return d }
        for (i, line) in text.components(separatedBy: .newlines).enumerated() where i > 0 && !line.trimmingCharacters(in: .whitespaces).isEmpty {
            let c = line.components(separatedBy: CharacterSet(charactersIn: ",;\t")).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"")) }
            guard c.count >= 4, let d = fmts.compactMap({ $0.date(from: c[0]) }).first else { continue }
            let n: (String) -> Double = { Double($0.replacingOccurrences(of: ",", with: ".")) ?? 0 }
            guard n(c[2]) > 0 else { continue }
            let full = c.count > 4 ? !["0", "no", "false", "n", "partial"].contains(c[4].lowercased()) : true
            out.append(FuelLog(date: d, odo: n(c[1]), litres: n(c[2]), cost: n(c[3]), full: full, station: c.count > 5 ? c[5] : ""))
        }
        return out
    }
}

struct FuelView: View {
    @EnvironmentObject var store: Store
    @State private var showAdd = false
    @State private var edit: FuelLog?
    @State private var mode = 0
    @State private var importing = false
    @State private var note = ""

    private func money(_ v: Double) -> String { store.vehicle.currency + String(format: "%.0f", v) }

    var body: some View {
        let info = FuelStats.infos(store.fuel)
        ScrollView {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Text("Fill-ups").font(.system(size: 30, weight: .bold)).foregroundColor(.white)
                    Spacer()
                    round("square.and.arrow.down") { importing = true }
                    ShareLink(item: FuelStats.csv(store.fuel)) { roundLabel("square.and.arrow.up") }
                    Button { showAdd = true } label: {
                        Image(systemName: "plus").font(.system(size: 20, weight: .bold)).frame(width: 46, height: 46).background(Theme.acc).foregroundColor(.white).clipShape(Circle())
                    }
                }
                HStack(spacing: 8) {
                    ForEach(Array(["List", "Stats", "Charts"].enumerated()), id: \.offset) { i, l in
                        Text(l).font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background(mode == i ? Theme.acc : Theme.card).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                            .onTapGesture { mode = i }
                    }
                }
                if !note.isEmpty { Text(note).font(.system(size: 12)).foregroundColor(Theme.warn).frame(maxWidth: .infinity, alignment: .leading) }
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
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Fuel").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showAdd) { NavigationStack { FuelAddView() } }
        .sheet(item: $edit) { f in NavigationStack { FuelAddView(editing: f) } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText, .text]) { r in
            guard case .success(let u) = r else { return }
            let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
            guard let t = try? String(contentsOf: u, encoding: .utf8) else { note = "Could not read that file."; return }
            let logs = FuelStats.parse(t)
            store.fuel.append(contentsOf: logs.filter { n in !store.fuel.contains { $0.date == n.date && $0.litres == n.litres } })
            note = logs.isEmpty ? "No fill-ups found. Columns: date, odometer, litres, cost, full, station." : "Imported \(logs.count) fill-ups."
        }
    }

    private func round(_ icon: String, _ a: @escaping () -> Void) -> some View { Button(action: a) { roundLabel(icon) } }
    private func roundLabel(_ icon: String) -> some View {
        Image(systemName: icon).font(.system(size: 17)).frame(width: 44, height: 44).background(Theme.card).foregroundColor(.white).clipShape(Circle())
    }

    // MARK: list
    @ViewBuilder private func list(_ info: [FillInfo]) -> some View {
        let avgs = info.compactMap { $0.econ }
        let avg = avgs.isEmpty ? nil : avgs.reduce(0, +) / Double(avgs.count)
        HStack(spacing: 10) {
            StatTile(icon: "creditcard.fill", label: "Total spent", value: money(info.reduce(0) { $0 + $1.log.cost }), color: Theme.orange)
            StatTile(icon: "leaf.fill", label: "Avg economy", value: avg.map { String(format: "%.1f", $0) } ?? "--", color: Theme.good)
            StatTile(icon: "calendar", label: "Last fill-up", value: info.first?.log.date.text("dd MMM") ?? "--", color: Theme.cyan)
        }
        let months = Dictionary(grouping: info) { $0.log.date.text("yyyy-MM") }
        let firstIds = Set(months.values.compactMap { $0.first?.id })
        ForEach(info) { f in
            let m = f.log.date.text("yyyy-MM")
            if firstIds.contains(f.id) {
                let g = months[m] ?? []
                HStack {
                    Text(f.log.date.text("MMMM yyyy")).font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                    Spacer()
                    Text(monthLine(g))
                        .font(.system(size: 12)).foregroundColor(Theme.dim)
                }.padding(.top, 10)
            }
            card(f, avg)
        }
    }

    private func card(_ f: FillInfo, _ avg: Double?) -> some View {
        let l = f.log
        let ppu = l.litres > 0 ? l.cost / l.litres : 0
        let econCol: Color = f.econ.map { e in avg != nil && e < avg! * 0.95 ? Theme.bad : Theme.good } ?? Theme.dim
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                IconBadge(icon: "fuelpump.fill", color: Theme.violet)
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.date.text("dd-MM-yyyy")).font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                    Text(money(l.cost)).font(.system(size: 19, weight: .bold)).foregroundColor(.white)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text(String(format: "%.0f %@", Units.dist(l.odo), Units.distLabel)).font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                    if f.sinceKm > 0 { Pill(text: Units.distText(f.sinceKm, 0), color: Theme.violet) }
                }
            }
            Divider().background(Color.white.opacity(0.12))
            Label(String(format: "%.2f L → %@%.2f/L", l.litres, store.vehicle.currency, ppu) + (l.full ? "" : "  (partial)"), systemImage: "drop.fill").font(.system(size: 14)).foregroundColor(.white)
            HStack(spacing: 16) {
                Label(f.econ.map { String(format: "%.2f km/L", $0) } ?? "-- km/L", systemImage: "chart.bar.fill").font(.system(size: 15, weight: .bold)).foregroundColor(econCol)
                Label(f.sinceKm > 0 && l.cost > 0 ? String(format: "%@%.3f/%@", store.vehicle.currency, l.cost / Units.dist(f.sinceKm), Units.distLabel) : "--", systemImage: "banknote").font(.system(size: 15)).foregroundColor(Theme.dim)
            }
            if !l.station.isEmpty { Label(l.station, systemImage: "mappin.and.ellipse").font(.system(size: 14)).foregroundColor(.white) }
            if l.receipt != nil { Label("Receipt attached", systemImage: "paperclip").font(.system(size: 12)).foregroundColor(Theme.dim) }
        }
        .padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture { edit = l }
        .contextMenu {
            Button { edit = l } label: { Label("Edit", systemImage: "pencil") }
            Button(role: .destructive) { store.fuel.removeAll { $0.id == l.id } } label: { Label("Delete", systemImage: "trash") }
        }
    }

    // MARK: stats
    /// Pump litres between the last two full tanks vs. what the app estimated for the drives in between.
    private func calibration(_ info: [FillInfo]) -> (app: Double, real: Double, factor: Double)? {
        guard let i = info.firstIndex(where: { $0.econ != nil }) else { return nil }
        let l = info[i].log
        guard let pf = info.dropFirst(i + 1).first(where: { $0.log.full })?.log else { return nil }
        let real = info.map { $0.log }.filter { $0.date > pf.date && $0.date <= l.date }.reduce(0) { $0 + $1.litres }
        let app = store.trips.filter { $0.start >= pf.date && $0.start < l.date }.reduce(0) { $0 + $1.fuelL }
        guard app > 0.5, real > 0 else { return nil }
        return (app, real, min(3, max(0.3, real / app * store.vehicle.fuelCorr)))
    }

    private func monthLine(_ g: [FillInfo]) -> String {
        let cost: Double = g.reduce(0) { $0 + $1.log.cost }
        let lit: Double = g.reduce(0) { $0 + $1.log.litres }
        let n = g.count
        return money(cost) + " · " + String(format: "%.1f L", lit) + " · \(n) fill-up" + (n == 1 ? "" : "s")
    }

    @ViewBuilder private func stats(_ info: [FillInfo]) -> some View {
        let econ = info.compactMap { $0.econ }
        let litres = info.reduce(0) { $0 + $1.log.litres }
        let spent = info.reduce(0) { $0 + $1.log.cost }
        let km = info.reduce(0) { $0 + $1.sinceKm }
        let withKm = info.filter { $0.sinceKm > 0 && $0.log.cost > 0 }
        let costKm = withKm.reduce(0) { $0 + $1.log.cost } / max(withKm.reduce(0) { $0 + $1.sinceKm }, 1)
        if let cal = calibration(info) {
            SectionTitle(text: "Calibration", icon: "slider.horizontal.3")
            CardBox {
                HStack { Text("App measured").foregroundColor(Theme.dim); Spacer(); Text(String(format: "%.2f L", cal.app)).bold().foregroundColor(.white) }
                HStack { Text("Real (pump)").foregroundColor(Theme.dim); Spacer(); Text(String(format: "%.2f L", cal.real)).bold().foregroundColor(.white) }
                HStack { Text("Suggested ×").foregroundColor(Theme.dim); Spacer(); Text(String(format: "%.3f", cal.factor)).bold().foregroundColor(Theme.good) }
                Button { store.vehicle.fuelCorr = cal.factor; note = "Calibration applied." } label: {
                    Text("Apply calibration").bold().frame(maxWidth: .infinity).padding(.vertical, 10).background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }.font(.system(size: 14))
        }
        HStack(spacing: 10) {
            StatTile(icon: "creditcard.fill", label: "Total spent", value: money(spent), color: Theme.orange)
            StatTile(icon: "drop.fill", label: "Total fuel", value: String(format: "%.0f L", litres), color: Theme.cyan)
            StatTile(icon: "point.topleft.down.curvedto.point.bottomright.up", label: "Distance", value: Units.distText(km, 0), color: Theme.acc)
        }
        HStack(spacing: 10) {
            StatTile(icon: "leaf.fill", label: "Avg economy", value: econ.isEmpty ? "--" : String(format: "%.1f km/L", econ.reduce(0, +) / Double(econ.count)), color: Theme.good)
            StatTile(icon: "arrow.up.right", label: "Best", value: econ.max().map { String(format: "%.1f km/L", $0) } ?? "--", color: Theme.good)
            StatTile(icon: "arrow.down.right", label: "Worst", value: econ.min().map { String(format: "%.1f km/L", $0) } ?? "--", color: Theme.bad)
        }
        HStack(spacing: 10) {
            StatTile(icon: "tag.fill", label: "Avg price / L", value: litres > 0 ? String(format: "%@%.1f", store.vehicle.currency, spent / litres) : "--", color: Theme.violet)
            StatTile(icon: "banknote", label: "Cost / " + Units.distLabel, value: withKm.isEmpty ? "--" : String(format: "%@%.2f", store.vehicle.currency, costKm * (Units.miles ? 1.609 : 1)), color: Theme.pink)
            StatTile(icon: "fuelpump.fill", label: "Avg fill-up", value: String(format: "%.1f L", litres / Double(max(info.count, 1))), color: Theme.warn)
        }
        if let a = info.last?.log.date, let b = info.first?.log.date, b > a {
            let days = max(1, b.timeIntervalSince(a) / 86400)
            HStack(spacing: 10) {
                StatTile(icon: "calendar", label: "Per month", value: money(spent / days * 30.4), color: Theme.orange)
                StatTile(icon: "clock.fill", label: "Days / fill-up", value: String(format: "%.1f", days / Double(max(info.count - 1, 1))), color: Theme.cyan)
                StatTile(icon: "list.number", label: "Fill-ups", value: "\(info.count)", color: Theme.acc)
            }
        }
        Text("Economy is measured between consecutive full-tank fill-ups.").font(.system(size: 12)).foregroundColor(Theme.dim).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
    }

    // MARK: charts
    private func lineCard(_ title: String, _ data: [Double], _ unit: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { Text(title).font(.system(size: 14, weight: .bold)).foregroundColor(.white); Spacer()
                if let l = data.last { Text(String(format: "%.2f", l) + unit).font(.system(size: 12)).foregroundColor(Theme.dim) } }
            Chart(Array(data.enumerated()), id: \.offset) { i, v in
                LineMark(x: .value("n", i), y: .value("v", v)).foregroundStyle(c).interpolationMethod(.monotone)
                PointMark(x: .value("n", i), y: .value("v", v)).foregroundStyle(c)
            }.chartXAxis(.hidden).frame(height: 140)
        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func barCard(_ title: String, _ labels: [String], _ vals: [Double], _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
            Chart(Array(vals.enumerated()), id: \.offset) { i, v in
                BarMark(x: .value("m", labels[i]), y: .value("v", v)).foregroundStyle(c).cornerRadius(3)
            }.frame(height: 140)
        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder private func charts(_ info: [FillInfo]) -> some View {
        let asc = Array(info.reversed())
        let econ = asc.compactMap { $0.econ }
        let price = asc.filter { $0.log.litres > 0 && $0.log.cost > 0 }.map { $0.log.cost / $0.log.litres }
        let ckm = asc.filter { $0.sinceKm > 0 && $0.log.cost > 0 }.map { $0.log.cost / $0.sinceKm }
        let sizes = asc.filter { $0.log.litres > 0 }.map { $0.log.litres }
        if econ.count >= 2 {
            SectionTitle(text: "Fuel economy", icon: "leaf.fill")
            lineCard("Economy per fill", econ, " km/L", Theme.good)
            lineCard("Trend (3-fill average)", FuelStats.movingAvg(econ, 3), " km/L", Theme.cyan)
        }
        if price.count >= 2 {
            SectionTitle(text: "Fuel price", icon: "drop.fill")
            lineCard("Price per litre", price, " " + store.vehicle.currency, Theme.warn)
        }
        if ckm.count >= 2 { lineCard("Cost per km", ckm, " " + store.vehicle.currency, Theme.pink) }
        if sizes.count >= 2 { lineCard("Fill-up size", sizes, " L", Theme.violet) }
        let cal = Calendar.current
        let months: [(String, Double, Double, Double, Double)] = (0..<12).reversed().map { back in
            let d = cal.date(byAdding: .month, value: -back, to: Date())!
            let k = d.text("yyyy-MM")
            let g = info.filter { $0.log.date.text("yyyy-MM") == k }
            return (d.text("MMM"), g.reduce(0) { $0 + $1.log.cost }, g.reduce(0) { $0 + $1.log.litres }, g.reduce(0) { $0 + $1.sinceKm }, Double(g.count))
        }
        if months.contains(where: { $0.1 > 0 }) {
            SectionTitle(text: "Last 12 months", icon: "calendar")
            barCard("Spend per month (\(store.vehicle.currency))", months.map { $0.0 }, months.map { $0.1 }, Theme.orange)
            barCard("Fuel per month (L)", months.map { $0.0 }, months.map { $0.2 }, Theme.cyan)
            if months.contains(where: { $0.3 > 0 }) { barCard("Distance per month (km)", months.map { $0.0 }, months.map { $0.3 }, Theme.acc) }
            barCard("Fill-ups per month", months.map { $0.0 }, months.map { $0.4 }, Theme.violet)
        }
        if econ.count < 2 && price.count < 2 {
            Text("Add two or more full-tank fill-ups to see charts.").font(.system(size: 13)).foregroundColor(Theme.dim).padding(.top, 12)
        }
    }
}

struct FuelAddView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    var editing: FuelLog? = nil
    @State private var date = Date()
    @State private var odo = ""
    @State private var litres = ""
    @State private var cost = ""
    @State private var full = true
    @State private var station = ""
    @State private var pick: PhotosPickerItem?
    @State private var receipt: UIImage?
    @State private var receiptName: String?
    @State private var camera = false

    private func num(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }

    var body: some View {
        Form {
            Section("Date") { DatePicker("Date", selection: $date, displayedComponents: .date) }
            Section("Fill-up") {
                TextField("Odometer (\(Units.distLabel))", text: $odo).keyboardType(.decimalPad)
                TextField("Litres", text: $litres).keyboardType(.decimalPad)
                TextField("Total cost (\(store.vehicle.currency))", text: $cost).keyboardType(.decimalPad)
                if let l = num(litres), l > 0, let c = num(cost), c > 0 {
                    Text(String(format: "%@%.2f per litre", store.vehicle.currency, c / l)).font(.footnote).foregroundColor(.secondary)
                }
                Toggle("Tank filled full", isOn: $full)
            }
            Section("Station") { TextField("Station (optional)", text: $station) }
            Section("Receipt") {
                if let r = receipt { Image(uiImage: r).resizable().scaledToFit().frame(maxHeight: 220).clipShape(RoundedRectangle(cornerRadius: 10)) }
                HStack {
                    Button { camera = true } label: { Label("Camera", systemImage: "camera.fill") }.buttonStyle(.borderless)
                    Spacer()
                    PhotosPicker(selection: $pick, matching: .images) { Label("Photo library", systemImage: "photo.fill") }.buttonStyle(.borderless)
                }
                if receipt != nil { Button("Remove receipt", role: .destructive) { receipt = nil; receiptName = nil } }
            }
            Section {
                Button(editing == nil ? "Save fill-up" : "Save changes") {
                    guard let l = num(litres), l > 0 else { return }
                    let o = num(odo) ?? Units.dist(store.vehicle.odoKm)
                    let c = num(cost) ?? (l * store.vehicle.fuelPrice)
                    var f = FuelLog(date: date, odo: Units.miles ? o / 0.621371 : o, litres: l, cost: c, full: full, station: station)
                    if let r = receipt { f.receipt = receiptName ?? Receipts.save(r) }
                    if editing == nil, let loc = Recorder.lastShared { f.lat = loc.coordinate.latitude; f.lon = loc.coordinate.longitude }
                    else if let e = editing { f.lat = e.lat; f.lon = e.lon }
                    if let e = editing, let i = store.fuel.firstIndex(where: { $0.id == e.id }) { f.id = e.id; store.fuel[i] = f }
                    else { store.fuel.append(f) }
                    if full { store.autoCalibrate() }
                    dismiss()
                }
                if let e = editing { Button("Delete", role: .destructive) { store.fuel.removeAll { $0.id == e.id }; dismiss() } }
            }
        }
        .onChange(of: pick) { it in
            Task { if let d = try? await it?.loadTransferable(type: Data.self), let img = UIImage(data: d) { receipt = img; receiptName = nil } }
        }
        .sheet(isPresented: $camera) { CameraPicker { img in receipt = img; receiptName = nil } }
        .navigationTitle(editing == nil ? "Add fill-up" : "Edit fill-up")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let e = editing {
                date = e.date; odo = String(format: "%.0f", Units.dist(e.odo)); litres = String(e.litres); cost = String(e.cost); full = e.full; station = e.station
                if let n = e.receipt { receiptName = n; receipt = Receipts.load(n) }
            } else { odo = String(format: "%.0f", Units.dist(store.vehicle.odoKm)) }
        }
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
