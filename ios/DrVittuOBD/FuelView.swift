import SwiftUI

struct FuelView: View {
    @EnvironmentObject var store: Store
    @State private var showAdd = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                CardBox {
                    HStack {
                        sum("Avg economy", store.fuelEconomy().map { String(format: "%.1f km/L", $0) } ?? "--")
                        sum("Total spent", store.vehicle.currency + String(format: "%.0f", store.fuel.reduce(0) { $0 + $1.cost }))
                        sum("Fill-ups", "\(store.fuel.count)")
                    }
                    Text("Economy needs two full-tank fill-ups with the odometer entered.").font(.system(size: 12)).foregroundColor(Theme.dim)
                }
                Button { showAdd = true } label: {
                    Label("Add fill-up", systemImage: "plus.circle.fill").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                }
                ForEach(store.fuel.sorted { $0.date > $1.date }) { f in
                    CardBox {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(f.date.text("dd MMM yyyy")).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                                Text(String(format: "%.2f L · %@%.0f · %@ %.0f", f.litres, store.vehicle.currency, f.cost, "odo", Units.dist(f.odo)) + (f.full ? " · full" : ""))
                                    .font(.system(size: 12.5)).foregroundColor(Theme.dim)
                                if !f.station.isEmpty { Text(f.station).font(.system(size: 12)).foregroundColor(Theme.dim) }
                            }
                            Spacer()
                            if f.litres > 0 { Text(String(format: "%@%.1f/L", store.vehicle.currency, f.cost / f.litres)).font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.orange) }
                        }
                    }
                    .contextMenu { Button(role: .destructive) { store.fuel.removeAll { $0.id == f.id } } label: { Label("Delete", systemImage: "trash") } }
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Fuel")
        .sheet(isPresented: $showAdd) { NavigationStack { FuelAddView() } }
    }

    private func sum(_ t: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t).font(.system(size: 12)).foregroundColor(Theme.dim)
            Text(v).font(.system(size: 17, weight: .bold)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct FuelAddView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var date = Date()
    @State private var odo = ""
    @State private var litres = ""
    @State private var cost = ""
    @State private var full = true
    @State private var station = ""

    var body: some View {
        Form {
            DatePicker("Date", selection: $date, displayedComponents: .date)
            TextField("Odometer (\(Units.distLabel))", text: $odo).keyboardType(.decimalPad)
            TextField("Litres", text: $litres).keyboardType(.decimalPad)
            TextField("Total cost (\(store.vehicle.currency))", text: $cost).keyboardType(.decimalPad)
            Toggle("Tank filled full", isOn: $full)
            TextField("Station (optional)", text: $station)
            Button("Save fill-up") {
                let l = Double(litres.replacingOccurrences(of: ",", with: ".")) ?? 0
                guard l > 0 else { return }
                let o = Double(odo.replacingOccurrences(of: ",", with: ".")) ?? store.vehicle.odoKm
                let c = Double(cost.replacingOccurrences(of: ",", with: ".")) ?? (l * store.vehicle.fuelPrice)
                store.fuel.append(FuelLog(date: date, odo: Units.miles ? o / 0.621371 : o, litres: l, cost: c, full: full, station: station))
                dismiss()
            }
        }
        .navigationTitle("Add fill-up")
        .onAppear { odo = String(format: "%.0f", Units.dist(store.vehicle.odoKm)) }
    }
}
