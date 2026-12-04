import SwiftUI

struct HomeView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var rec: Recorder
    @EnvironmentObject var store: Store
    @State private var showConnect = false

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Text(greeting + " · " + Date().text("EEE, dd MMM")).font(.system(size: 13)).foregroundColor(Theme.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)

                CardBox {
                    HStack {
                        Image(systemName: "car.fill").font(.system(size: 28)).foregroundColor(Theme.acc)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.vehicle.name).font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                            Text(Units.distText(store.vehicle.odoKm, 0)).font(.system(size: 13)).foregroundColor(Theme.dim)
                        }
                        Spacer()
                        Pill(text: obd.connected ? "Connected" : obd.state == .connecting ? "Linking" : "Offline",
                             color: obd.connected ? Theme.good : obd.state == .connecting ? Theme.warn : Theme.dim)
                    }
                    Text(obd.status).font(.system(size: 12)).foregroundColor(Theme.dim).lineLimit(2)
                    Button {
                        if obd.connected { obd.disconnect() } else { showConnect = true }
                    } label: {
                        Text(obd.connected ? "Disconnect" : "Connect to adapter")
                            .font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background(obd.connected ? Theme.card.opacity(0.0) : Theme.acc)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(obd.connected ? Theme.dim : Color.clear))
                            .foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }

                HStack(spacing: 12) {
                    stat("Fuel", obd.fuelLevel.map { String(format: "%.0f %%", $0) } ?? "--", "fuelpump.fill", Theme.orange)
                    stat("Range", obd.rangeKm(store: store).map { Units.distText($0, 0) } ?? "--", "arrow.triangle.swap", Theme.cyan)
                    stat("Battery", obd.connected ? (obd.batteryV.map { String(format: "%.1f V", $0) } ?? "--") : "--", "battery.100", Theme.good)
                }

                CardBox {
                    HStack(spacing: 18) {
                        ArcGauge(value: Units.speed(rec.liveSpeed > 0 ? rec.liveSpeed : (obd.speed ?? 0)), maxValue: Units.miles ? 120 : 200, unit: Units.speedLabel, color: Theme.acc)
                        ArcGauge(value: obd.values[0x0C] ?? 0, maxValue: 7000, unit: "rpm", color: Theme.cyan)
                    }
                    if rec.active {
                        HStack {
                            Circle().fill(Theme.bad).frame(width: 8, height: 8)
                            Text("Recording drive · " + Units.distText(rec.liveKm, 2)).font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
                            Spacer()
                        }
                    }
                }

                SectionTitle(text: "Quick actions", icon: "square.grid.2x2")
                let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
                LazyVGrid(columns: cols, spacing: 10) {
                    NavigationLink { LiveView() } label: { TileLabel(icon: "chart.xyaxis.line", title: "Live data", color: Theme.acc) }
                    NavigationLink { DiagView() } label: { TileLabel(icon: "waveform.path.ecg", title: "Diagnose", color: Theme.pink) }
                    NavigationLink { HealthView() } label: { TileLabel(icon: "checkmark.shield.fill", title: "Car health", color: Theme.good) }
                    NavigationLink { FuelAddView() } label: { TileLabel(icon: "plus.circle.fill", title: "Add fill-up", color: Theme.orange) }
                    NavigationLink { TripsView() } label: { TileLabel(icon: "map.fill", title: "Drives", color: Theme.cyan) }
                    NavigationLink { SettingsView() } label: { TileLabel(icon: "gearshape.fill", title: "Settings", color: Theme.violet) }
                }
            }
            .padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Dr. Vittu OBD")
        .sheet(isPresented: $showConnect) { ConnectView() }
    }

    private func stat(_ t: String, _ v: String, _ icon: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) { Image(systemName: icon).foregroundColor(c); Text(t).foregroundColor(Theme.dim) }.font(.system(size: 12))
            Text(v).font(.system(size: 18, weight: .bold)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct ConnectView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var mode = 0
    @State private var host = ""
    @State private var port = ""

    var body: some View {
        NavigationStack {
            Form {
                Picker("Adapter type", selection: $mode) {
                    Text("Bluetooth LE").tag(0)
                    Text("WiFi").tag(1)
                }.pickerStyle(.segmented)

                if mode == 0 {
                    Section {
                        Text(obd.ble.btState).font(.footnote)
                        Button(obd.ble.scanning ? "Scanning…" : "Scan for adapters") { obd.ble.startScan() }
                    } footer: {
                        Text("iPhones can only use Bluetooth LE adapters (for example vLinker BLE, Veepeak OBDCheck BLE, Carista, OBDLink CX). Classic Bluetooth ELM327 clones do not appear on iOS – use a BLE or WiFi adapter.")
                    }
                    Section("Adapters nearby") {
                        if obd.ble.found.isEmpty { Text("Plug the adapter in, switch the ignition on, then scan.").foregroundColor(.secondary) }
                        ForEach(obd.ble.found) { d in
                            Button {
                                obd.connectBLE(id: d.id, name: d.name); dismiss()
                            } label: {
                                HStack { Text(d.name); Spacer(); Text("\(d.rssi) dBm").font(.caption).foregroundColor(.secondary) }
                            }
                        }
                    }
                    if let id = obd.ble.lastId {
                        Section { Button("Reconnect to the last adapter") { obd.connectBLE(id: id, name: "last adapter"); dismiss() } }
                    }
                } else {
                    Section {
                        TextField("Adapter address", text: $host).keyboardType(.numbersAndPunctuation).autocorrectionDisabled()
                        TextField("Port", text: $port).keyboardType(.numberPad)
                        Button("Connect") {
                            store.vehicle.wifiHost = host.trimmingCharacters(in: .whitespaces)
                            store.vehicle.wifiPort = Int(port) ?? 35000
                            obd.connectWiFi(host: store.vehicle.wifiHost, port: store.vehicle.wifiPort); dismiss()
                        }
                    } footer: {
                        Text("First join the adapter's WiFi network in iPhone Settings (usually named OBDII or WiFi_OBDII, no internet). Typical address 192.168.0.10, port 35000.")
                    }
                }
            }
            .navigationTitle("Connect")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .onAppear { host = store.vehicle.wifiHost; port = String(store.vehicle.wifiPort); if mode == 0 { obd.ble.startScan() } }
            .onChange(of: mode) { m in if m == 0 { obd.ble.startScan() } }
        }
    }
}
