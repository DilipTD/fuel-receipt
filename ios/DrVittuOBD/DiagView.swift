import SwiftUI

struct DiagView: View {
    @EnvironmentObject var obd: OBDManager
    @State private var message = ""
    @State private var confirmClear = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if !obd.connected {
                    CardBox { Label("Connect to the adapter first (Home › Connect).", systemImage: "exclamationmark.triangle.fill").foregroundColor(Theme.warn).font(.system(size: 14)) }
                }
                CardBox {
                    HStack {
                        Image(systemName: "wrench.and.screwdriver.fill").font(.system(size: 26)).foregroundColor(obd.milOn ? Theme.bad : Theme.good)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Check-engine lamp: " + (obd.lastScan == nil ? "not read yet" : obd.milOn ? "ON" : "off")).font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                            Text(obd.lastScan.map { "Last scan " + $0.text("HH:mm:ss") } ?? "Tap Scan to read the fault codes").font(.system(size: 12)).foregroundColor(Theme.dim)
                        }
                        Spacer()
                        if obd.busy { ProgressView() }
                    }
                    HStack(spacing: 10) {
                        Button { Task { await obd.scanCodes() } } label: { action("Scan codes", "magnifyingglass", Theme.acc) }.disabled(!obd.connected || obd.busy)
                        Button { confirmClear = true } label: { action("Clear codes", "trash", Theme.bad) }.disabled(!obd.connected || obd.busy)
                    }
                    if !message.isEmpty { Text(message).font(.system(size: 13)).foregroundColor(Theme.warn) }
                }

                if obd.lastScan != nil {
                    SectionTitle(text: "Stored codes", icon: "exclamationmark.octagon")
                    if obd.dtcs.isEmpty { CardBox { Label("No stored fault codes", systemImage: "checkmark.circle.fill").foregroundColor(Theme.good) } }
                    ForEach(obd.dtcs, id: \.self) { c in code(c, Theme.bad) }
                    if !obd.pending.isEmpty {
                        SectionTitle(text: "Pending codes", icon: "clock.badge.exclamationmark")
                        ForEach(obd.pending, id: \.self) { c in code(c, Theme.warn) }
                    }
                }

                if !obd.vin.isEmpty {
                    CardBox {
                        Text("VIN").font(.system(size: 12)).foregroundColor(Theme.dim)
                        Text(obd.vin).font(.system(size: 16, weight: .bold, design: .monospaced)).foregroundColor(.white).textSelection(.enabled)
                    }
                }
                NavigationLink { HealthView() } label: {
                    CardBox { HStack { Label("Car health analysis", systemImage: "checkmark.shield.fill").foregroundColor(.white); Spacer(); Image(systemName: "chevron.right").foregroundColor(Theme.dim) } }
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Diagnose")
        .confirmationDialog("Clear all fault codes and switch off the check-engine lamp?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear codes", role: .destructive) {
                Task { let ok = await obd.clearCodes(); message = ok ? "Codes cleared. If the fault is still there they will return." : "The car did not confirm – try again with the ignition on." }
            }
        }
    }

    private func action(_ t: String, _ icon: String, _ c: Color) -> some View {
        Label(t, systemImage: icon).font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(c).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func code(_ c: String, _ col: Color) -> some View {
        CardBox {
            HStack(alignment: .top) {
                Text(c).font(.system(size: 18, weight: .bold, design: .monospaced)).foregroundColor(col)
                Text(DtcDb.describe(c)).font(.system(size: 14)).foregroundColor(.white)
                Spacer()
            }
        }
    }
}

struct HealthView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var store: Store

    private var list: [Finding] { Health.analyze(obd.values, engineOn: obd.engineOn) }

    private var report: String {
        var s = "Dr. Vittu OBD – health report\n\(store.vehicle.name) · \(Units.distText(store.vehicle.odoKm, 0)) · \(Date().text("dd MMM yyyy HH:mm"))\n\nHealth score: \(Health.score(list)) / 100\n"
        for f in list { s += "\n• \(f.title)" + (f.detail.isEmpty ? "" : "\n   \(f.detail)") }
        if !obd.dtcs.isEmpty { s += "\n\nFault codes:\n" + obd.dtcs.map { "• \($0) – \(DtcDb.describe($0))" }.joined(separator: "\n") }
        if !obd.vin.isEmpty { s += "\n\nVIN: \(obd.vin)" }
        return s
    }

    var body: some View {
        let score = Health.score(list)
        ScrollView {
            VStack(spacing: 12) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.08), lineWidth: 14)
                    Circle().trim(from: 0, to: CGFloat(score) / 100).stroke(score >= 80 ? Theme.good : score >= 50 ? Theme.warn : Theme.bad, style: StrokeStyle(lineWidth: 14, lineCap: .round)).rotationEffect(.degrees(-90))
                    VStack { Text("\(score)").font(.system(size: 48, weight: .bold, design: .rounded)).foregroundColor(.white); Text("health score").font(.system(size: 12)).foregroundColor(Theme.dim) }
                }.frame(width: 170, height: 170).padding(.top, 8)
                ForEach(list) { f in
                    CardBox {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: f.level == 2 ? "xmark.octagon.fill" : f.level == 1 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundColor(f.level == 2 ? Theme.bad : f.level == 1 ? Theme.warn : Theme.good)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(f.title).font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                                if !f.detail.isEmpty { Text(f.detail).font(.system(size: 13)).foregroundColor(Theme.dim) }
                            }
                        }
                    }
                }
                ShareLink(item: report) {
                    Label("Share report", systemImage: "square.and.arrow.up").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Car health")
    }
}
