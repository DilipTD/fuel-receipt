import SwiftUI

struct LiveView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var rec: Recorder

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if !obd.connected {
                    CardBox {
                        Label("Not connected – values appear when the adapter is linked.", systemImage: "antenna.radiowaves.left.and.right.slash").foregroundColor(Theme.warn).font(.system(size: 14))
                    }
                }
                HStack(spacing: 14) {
                    ArcGauge(value: Units.speed(obd.speed ?? rec.liveSpeed), maxValue: Units.miles ? 120 : 200, unit: Units.speedLabel, color: Theme.acc)
                    ArcGauge(value: obd.values[0x0C] ?? 0, maxValue: 7000, unit: "rpm", color: Theme.cyan)
                }
                let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(Pids.all.filter { $0.id != 0x0D && $0.id != 0x0C && (obd.supported.isEmpty || obd.supported.contains($0.id)) }, id: \.id) { p in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) { Image(systemName: p.icon).foregroundColor(Theme.acc); Text(p.name).foregroundColor(Theme.dim).lineLimit(1) }.font(.system(size: 12))
                            if let v = obd.values[p.id] {
                                Text(String(format: "%.\(p.decimals)f", v) + " " + p.unit).font(.system(size: 20, weight: .bold)).foregroundColor(.white)
                            } else {
                                Text("--").font(.system(size: 20, weight: .bold)).foregroundColor(Theme.dim)
                            }
                        }
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
                if let r = FuelMath.rateLph(obd.values, Store.shared.vehicle) {
                    let sp = obd.speed ?? 0
                    CardBox {
                        HStack {
                            Image(systemName: "leaf.fill").foregroundColor(Theme.good)
                            VStack(alignment: .leading) {
                                Text("Fuel use now").font(.system(size: 12)).foregroundColor(Theme.dim)
                                Text(String(format: "%.1f L/h", r) + (sp > 5 ? String(format: "  ·  %.1f km/L", sp / max(r, 0.01)) : ""))
                                    .font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                            }
                        }
                    }
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Live data")
    }
}
