import SwiftUI

struct MoreView: View {
    @EnvironmentObject var obd: OBDManager

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                link("Diagnose", "waveform.path.ecg", Theme.pink, "Fault codes, VIN, clear codes") { DiagView() }
                link("Car health", "checkmark.shield.fill", Theme.good, "Score and findings from live data") { HealthView() }
                link("Settings", "gearshape.fill", Theme.violet, "Vehicle, units, adapter, alerts") { SettingsView() }
                link("About", "info.circle.fill", Theme.cyan, "Version and tips") { AboutView() }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("More")
    }

    private func link<D: View>(_ t: String, _ icon: String, _ c: Color, _ sub: String, @ViewBuilder _ dest: @escaping () -> D) -> some View {
        NavigationLink(destination: dest()) {
            CardBox {
                HStack(spacing: 14) {
                    Image(systemName: icon).font(.system(size: 22)).foregroundColor(c).frame(width: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t).font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                        Text(sub).font(.system(size: 12)).foregroundColor(Theme.dim)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundColor(Theme.dim)
                }
            }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @State private var tank = ""
    @State private var price = ""
    @State private var disp = ""
    @State private var odo = ""

    var body: some View {
        Form {
            Section("Vehicle") {
                TextField("Name", text: $store.vehicle.name)
                field("Odometer (\(Units.distLabel))", $odo) { store.vehicle.odoKm = (Units.miles ? $0 / 0.621371 : $0) }
                field("Tank size (litres)", $tank) { store.vehicle.tankL = $0 }
                field("Engine size (litres)", $disp) { store.vehicle.dispL = $0 }
                field("Fuel price per litre", $price) { store.vehicle.fuelPrice = $0 }
                TextField("Currency symbol", text: $store.vehicle.currency)
                Toggle("Diesel engine", isOn: $store.vehicle.diesel)
            }
            Section("Units and alerts") {
                Toggle("Miles instead of kilometres", isOn: $store.vehicle.miles)
                Stepper("Speed alert: \(store.vehicle.speedAlert) km/h", value: $store.vehicle.speedAlert, in: 40...250, step: 5)
            }
            Section("WiFi adapter") {
                TextField("Address", text: $store.vehicle.wifiHost).autocorrectionDisabled().keyboardType(.numbersAndPunctuation)
                Stepper("Port: \(store.vehicle.wifiPort)", value: $store.vehicle.wifiPort, in: 1...65535)
            }
        }
        .navigationTitle("Settings")
        .onAppear {
            tank = String(format: "%g", store.vehicle.tankL); price = String(format: "%g", store.vehicle.fuelPrice)
            disp = String(format: "%g", store.vehicle.dispL); odo = String(format: "%.0f", Units.dist(store.vehicle.odoKm))
        }
    }

    private func field(_ title: String, _ text: Binding<String>, _ apply: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 110)
                .onChange(of: text.wrappedValue) { v in if let d = Double(v.replacingOccurrences(of: ",", with: ".")) { apply(d) } }
        }
    }
}

struct AboutView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                CardBox {
                    Text("Dr. Vittu OBDII Pro for iPhone").font(.system(size: 20, weight: .bold)).foregroundColor(.white)
                    Text("Version 1.0 · by Dilip Kumar TD").font(.system(size: 13)).foregroundColor(Theme.dim)
                }
                CardBox {
                    Text("Adapters").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                    Text("iPhone supports Bluetooth LE and WiFi ELM327 adapters. Classic Bluetooth adapters (the cheap blue ones) cannot be used on iOS because Apple does not allow it.").font(.system(size: 13)).foregroundColor(Theme.dim)
                }
                CardBox {
                    Text("Drive recording").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                    Text("Allow location access (choose \"Always\" to keep recording with the screen off). Drives start automatically above 8 km/h and end after 3 minutes standing still.").font(.system(size: 13)).foregroundColor(Theme.dim)
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("About")
    }
}
