// FuelViewUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in FuelView.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in FuelView.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import PhotosUI
import Charts
import MapKit
import CoreLocation
import UniformTypeIdentifiers

// MARK: - FuelView: layout

extension FuelView {

    // Layout part: body
    @ViewBuilder var body: some View {
        let gasView = store.vehicle.isDual && fuelTab == 1
        let logs = store.vehicle.isDual ? store.fuel.filter { ($0.gas ?? false) == gasView } : store.fuel
        let info = FuelStats.infos(logs, gasView ? [] : store.trips, gasView ? store.vehicle.gasPrice : store.vehicle.fuelPrice, nowOdo: store.vehicle.odoKm)
        ScrollViewReader { proxy in
        ZStack(alignment: .bottomTrailing) {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                CollapsingTitle(title: "Fill-ups", tracker: scroll).id("top").trackScroll(scroll)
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
            ToolbarItem(placement: .principal) { BarTitle(title: "Fill-ups", tracker: scroll) }
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Menu {
                    Button { importing = true } label: { Label("Import fuel log", systemImage: "square.and.arrow.down") }
                    Button { exportChoice = true } label: { Label("Export fuel log", systemImage: "square.and.arrow.up") }
                    Button { showAdd = true } label: { Label("Add fill-up", systemImage: "plus") }
                } label: { GlassIcon(icon: "ellipsis.circle") }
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

    // Layout part: header
    var header: some View {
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

    // Layout part: modeBar
    var modeBar: some View {
        HStack(spacing: 8) {
            ForEach(Array(["List", "Stats", "Charts"].enumerated()), id: \.offset) { i, l in
                Text(LocalizedStringKey(l)).font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 10)
                    .background(mode == i ? Theme.acc : Theme.card).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                    .onTapGesture { mode = i }
            }
        }
    }

    // Layout part: roundLabel
    func roundLabel(_ icon: String) -> some View {
        Image(systemName: icon).font(.system(size: 17)).frame(width: 44, height: 44).background(Theme.card).foregroundColor(.white).clipShape(Circle())
    }

    // Layout part: list
    @ViewBuilder func list(_ info: [FillInfo]) -> some View {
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

    // Layout part: econColor
    func econColor(_ f: FillInfo, _ avg: Double?) -> Color {
        guard let e = f.econ else { return Theme.dim }
        if let a = avg, e < a * 0.95 { return Theme.bad }
        return Theme.good
    }

    // Layout part: infoRow
    func infoRow(_ icon: String, _ c: Color, _ text: String, _ tc: Color = .white) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 15)).foregroundColor(c).frame(width: 20)
            Text(text.loc).font(.system(size: 15)).foregroundColor(tc).lineLimit(2)
            Spacer(minLength: 0)
        }
    }

    // Layout part: card
    func card(_ f: FillInfo, _ avg: Double?) -> some View {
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
                // percentage of the rated mileage for this tank
                if let e = f.econ, store.vehicle.ratedKmpl > 0 { Text(String(format: " · %.0f%%", e / store.vehicle.ratedKmpl * 100)).font(.system(size: 13)).foregroundColor(Theme.dim) }
                Image(systemName: "banknote").font(.system(size: 15)).foregroundColor(Theme.violet).padding(.leading, 8)
                Text(ckmText(f)).font(.system(size: 15)).foregroundColor(Theme.dim)
                Spacer(minLength: 0)
            }
            if !l.station.isEmpty || l.lat != nil { infoRow("mappin.and.ellipse", Theme.orange, l.station.isEmpty ? "Location saved" : l.station) }
            if let n = l.note, !n.isEmpty { infoRow("note.text", Theme.dim, n, Theme.dim) }
            if l.receipt != nil { Pill(text: "📄 Receipt attached", color: Theme.good) }
            if !(l.gas ?? false) { infoRow("point.topleft.down.curvedto.point.bottomright.up", Theme.cyan, afterLine(f), f.afterN > 0 ? Theme.cyan : Theme.dim)
                if let g = gapLine(f) { infoRow("exclamationmark.triangle.fill", Theme.orange, g, Theme.orange) }
            }
        }
        .padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { edit = l }
        .contextMenu {
            Button { edit = l } label: { Label("Edit", systemImage: "pencil") }
            Button(role: .destructive) { confirmDelete = l } label: { Label("Delete", systemImage: "trash") }
        }
    }

    // Layout part: hero
    func hero(_ a: String, _ b: String) -> some View {
        HStack(spacing: 22) {
            Image(systemName: a).font(.system(size: 46, weight: .semibold)).foregroundColor(.white)
            Image(systemName: b).font(.system(size: 34, weight: .semibold)).foregroundColor(Color(red: 1, green: 0.85, blue: 0.88))
        }
        .frame(maxWidth: .infinity, minHeight: 110)
        .background(LinearGradient(colors: [Color(red: 0.61, green: 0.48, blue: 1), Color(red: 0.48, green: 0.33, blue: 0.91)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // Layout part: head
    func head(_ title: String, _ big: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(LocalizedStringKey(title)).font(.system(size: 14)).foregroundColor(Theme.dim)
            Text(big.loc).font(.system(size: 24, weight: .bold)).foregroundColor(.white).padding(.bottom, 6)
        }
    }

    // Layout part: cell
    func cell(_ icon: String?, _ value: String, _ caption: String, _ color: Color = Theme.violet, arrow: (String, Color)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if let i = icon { Image(systemName: i).font(.system(size: 15)).foregroundColor(color) }
                if let a = arrow { Text(a.0.loc).font(.system(size: 16, weight: .bold)).foregroundColor(a.1) }
                Text(value.loc).font(.system(size: 15, weight: .bold)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.7)
            }
            if !caption.isEmpty { Text(LocalizedStringKey(caption)).font(.system(size: 11)).foregroundColor(Theme.dim) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    // Layout part: periods
    func periods(_ p: FuelPeriod, _ f: @escaping (Double) -> String, _ icon: String?, trend: Bool = false) -> some View {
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

    // Layout part: divider
    func divider() -> some View { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1).padding(.vertical, 6) }

    // Layout part: small
    func small(_ t: String) -> some View { Text(t.uppercased()).font(.system(size: 11, weight: .bold)).foregroundColor(Theme.dim).frame(maxWidth: .infinity, alignment: .leading) }

    // Layout part: stats
    @ViewBuilder func stats(_ info: [FillInfo]) -> some View {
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

    // Layout part: statFills
    @ViewBuilder func statFills(_ r: FuelResult, _ info: [FillInfo]) -> some View {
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
            // compare the tank-to-tank average with the rated mileage
            if store.vehicle.ratedKmpl > 0, let ea = r.econAvg {
                let rt = store.vehicle.ratedKmpl   // rated km/L
                Text(String(format: "Rated %g km/L · your tanks average %.0f %% of it", rt, ea / rt * 100))
                    .font(.system(size: 12.5)).foregroundColor(ea >= rt ? Theme.good : (ea >= rt * 0.85 ? Theme.warn : Theme.bad))
            }
            HStack { cell("leaf.fill", ec(r.econBest), "Best fuel consumption", Theme.good); cell("exclamationmark.triangle.fill", ec(r.econWorst), "Worst fuel consumption", Theme.bad) }
        }
        calibrationCard(info)
    }

    // Layout part: statCosts
    @ViewBuilder func statCosts(_ r: FuelResult, _ info: [FillInfo]) -> some View {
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

    // Layout part: statDistance
    @ViewBuilder func statDistance(_ r: FuelResult) -> some View {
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

    // Layout part: calibrationCard
    @ViewBuilder func calibrationCard(_ info: [FillInfo]) -> some View {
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

    // Layout part: lineCard
    func lineCard(_ title: String, _ data: [Double], _ unit: String, _ c: Color) -> some View {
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

    // Layout part: barCard
    func barCard(_ title: String, _ labels: [String], _ vals: [Double], _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.loc).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
            Chart(Array(vals.enumerated()), id: \.offset) { i, v in
                BarMark(x: .value("m", "\(i)·" + labels[i]), y: .value("v", v)).foregroundStyle(c).cornerRadius(3)
            }
            .chartXAxis { AxisMarks { v in AxisValueLabel { if let s = v.as(String.self) { Text(s.components(separatedBy: "·").last ?? s).font(.system(size: 9)) } } } }
            .frame(height: 140)
        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // Layout part: donut
    func donut(_ trips: Double, _ spend: Double) -> some View {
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

    // Layout part: legend
    func legend(_ c: Color, _ t: String, _ v: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(c).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 1) {
                Text(LocalizedStringKey(t)).font(.system(size: 12)).foregroundColor(Theme.dim)
                Text(v.loc).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
            }
        }
    }

    // Layout part: charts
    @ViewBuilder func charts(_ info: [FillInfo]) -> some View {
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

// MARK: - FuelAddView: layout

extension FuelAddView {

    // Layout part: body
    @ViewBuilder var body: some View {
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

    // Layout part: btn
    func btn(_ t: String, _ c: Color) -> some View {
        Text(LocalizedStringKey(t)).font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity).padding(.vertical, 12).background(c).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 14))
    }

    // Layout part: field
    func field(_ ph: String, _ b: Binding<String>, keyboard: UIKeyboardType = .decimalPad) -> some View {
        TextField(ph, text: b).keyboardType(keyboard).font(.system(size: 17)).foregroundColor(.white)
            .padding(12).background(Color.white.opacity(0.06)).clipShape(RoundedRectangle(cornerRadius: 12))
    }

    // Layout part: labeled
    func labeled(_ t: String, _ b: Binding<String>, _ f: Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(t.loc).font(.system(size: 13)).foregroundColor(Theme.dim)
            field("0", b).focused($focus, equals: f)
        }
    }

    // Layout part: seg
    func seg(_ t: String, _ on: Bool, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Text(LocalizedStringKey(t)).font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 10)
                .background(on ? Theme.acc : Color.white.opacity(0.06)).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain)
    }

    // Layout part: amountCard
    var amountCard: some View {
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

    // Layout part: locationCard
    var locationCard: some View {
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

    // Layout part: receiptCard
    var receiptCard: some View {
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

    // Layout part: fullView
    var fullView: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let r = receipt { ScrollView([.vertical, .horizontal]) { Image(uiImage: r).resizable().scaledToFit().frame(width: UIScreen.main.bounds.width) } }
            Button { fullSize = false } label: { Text("Close").bold().padding(.horizontal, 16).padding(.vertical, 8).background(Theme.card).foregroundColor(.white).clipShape(Capsule()) }.padding()
        }
    }

}
