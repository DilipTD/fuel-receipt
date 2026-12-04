import SwiftUI
import MapKit
import CoreLocation

/// Android-style stat tile: small coloured icon + label, big value.
struct StatTile: View {
    let icon: String
    let label: String
    let value: String
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundColor(color)
                Text(LocalizedStringKey(label)).font(.system(size: 12)).foregroundColor(Theme.dim).lineLimit(1)
            }
            Text(value).font(.system(size: 18, weight: .bold)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.65)
        }
        .padding(12).frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct IconBadge: View {
    let icon: String
    let color: Color
    var size: CGFloat = 48
    var body: some View {
        Image(systemName: icon).font(.system(size: size * 0.46, weight: .semibold)).foregroundColor(color)
            .frame(width: size, height: size).background(color.opacity(0.16))
            .clipShape(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
    }
}

struct HomeView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var rec: Recorder
    @EnvironmentObject var store: Store
    @StateObject private var road = RoadAssist.shared
    @State private var showConnect = false

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening"
    }

    private var monthTrips: [Trip] {
        let c = Calendar.current
        return store.trips.filter { c.isDate($0.start, equalTo: Date(), toGranularity: .month) }
    }

    private func nextService() -> String {
        guard let d = store.dueList().first else { return "--" }
        if let k = d.kmLeft { return Units.distText(k, 0) }
        return d.daysLeft.map { "\($0) d" } ?? "--"
    }

    private func money(_ v: Double) -> String { store.vehicle.currency + String(format: "%.0f", v) }

    var body: some View {
        let trips = monthTrips
        let km = trips.reduce(0) { $0 + $1.distanceKm }
        let litres = trips.reduce(0) { $0 + $1.fuelL }
        let c = Calendar.current
        let spend = store.fuel.filter { c.isDate($0.date, equalTo: Date(), toGranularity: .month) }.reduce(0) { $0 + $1.cost }
        let hours = trips.reduce(0) { $0 + $1.durationS } / 3600
        let hs = CarHealth.score(CarHealth.items(obd, store))
        let score = hs

        ScrollView {
            VStack(spacing: 10) {
                Text(greeting + " · " + Date().text("EEE, dd MMM")).font(.system(size: 13)).foregroundColor(Theme.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)

                // vehicle header card
                Button { if obd.connected { obd.disconnect() } else { showConnect = true } } label: {
                    CarHeroView(state: obd.connected ? (obd.engineOn ? 2 : 3) : obd.state == .connecting ? 1 : 0,
                                title: store.vehicle.name,
                                subtitle: obd.connected ? (obd.engineOn ? "Connected · " + obd.adapterName : "Connected · ignition on, engine off") : obd.state == .connecting ? obd.status : "Offline · tap to connect to the adapter",
                                speed: obd.speed ?? rec.liveSpeed,
                                linkIcon: obd.connected ? "bolt.horizontal.fill" : "dot.radiowaves.left.and.right",
                                chips: [("speedometer", Units.distText(store.vehicle.odoKm, 0)), ("fuelpump.fill", store.vehicle.diesel ? "Diesel" : "Petrol")])
                }.buttonStyle(.plain)

                // live speed / rpm
                if obd.connected || rec.active {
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
                }

                NavigationLink { RoadView() } label: {
                    HStack(spacing: 10) {
                        LimitSign(limit: road.info?.limit, estimated: road.info?.estimated ?? false, size: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(road.roadName)
                                .font(.system(size: 14, weight: .bold)).foregroundColor(.white).lineLimit(1)
                            Text(road.ahead.first.map { "\($0.haz.label) in \(Int($0.dist)) m" } ?? "No warnings ahead").font(.system(size: 12)).foregroundColor(Theme.dim)
                        }
                        Spacer()
                        Pill(text: "Road AI", color: Theme.good)
                    }
                    .padding(.vertical, 6).padding(.horizontal, 10).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }.buttonStyle(.plain)

                SectionTitle(text: "Overview · this month", icon: "chart.bar.fill")
                HStack(spacing: 10) {
                    StatTile(icon: "point.topleft.down.curvedto.point.bottomright.up", label: "Distance", value: Units.distText(km, 0), color: Theme.acc)
                    StatTile(icon: "car.fill", label: "Drives", value: String(trips.count), color: Theme.cyan)
                    StatTile(icon: "leaf.fill", label: "Economy", value: litres > 0.1 ? String(format: "%.1f km/l", km / litres) : "--", color: Theme.good)
                }
                HStack(spacing: 10) {
                    StatTile(icon: "creditcard.fill", label: "Fuel spend", value: money(spend), color: Theme.violet)
                    StatTile(icon: "clock.fill", label: "Drive time", value: String(format: "%.1f h", hours), color: Theme.orange)
                    StatTile(icon: "shield.fill", label: "Avg score", value: trips.compactMap { $0.score }.isEmpty ? "--" : "\(trips.compactMap { $0.score }.reduce(0, +) / trips.compactMap { $0.score }.count)", color: Theme.pink)
                }

                SectionTitle(text: "Car status", icon: "shield.fill")
                HStack(spacing: 10) {
                    NavigationLink { HealthView() } label: { StatTile(icon: "shield.fill", label: "Health", value: score >= 0 ? "\(score) / 100" : "--", color: Theme.good) }
                    StatTile(icon: "fuelpump.fill", label: "Fuel", value: obd.fuelLevel.map { String(format: "%.0f %%", $0) } ?? "--", color: Theme.orange)
                    StatTile(icon: "arrow.triangle.swap", label: "Range", value: obd.rangeKm(store: store).map { Units.distText($0, 0) } ?? "--", color: Theme.cyan)
                }
                HStack(spacing: 10) {
                    NavigationLink { MaintView() } label: { StatTile(icon: "wrench.and.screwdriver.fill", label: "Next service", value: nextService(), color: Theme.warn) }
                    StatTile(icon: "bell.fill", label: "Alerts · 7d", value: String(obd.dtcs.count), color: Theme.pink)
                    StatTile(icon: "battery.100", label: "Battery", value: obd.connected ? (obd.batteryV.map { String(format: "%.1f V", $0) } ?? "--") : "--", color: Theme.acc)
                }

                SectionTitle(text: "Last drive", icon: "point.topleft.down.curvedto.point.bottomright.up")
                if let last = store.trips.first {
                    NavigationLink { TripDetailView(trip: last) } label: { lastDrive(last) }.buttonStyle(.plain)
                } else {
                    HStack(spacing: 12) {
                        IconBadge(icon: "point.topleft.down.curvedto.point.bottomright.up", color: Theme.acc, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No drives yet").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                            Text("Trips are recorded automatically").font(.system(size: 12)).foregroundColor(Theme.dim)
                        }
                        Spacer()
                    }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }

                SectionTitle(text: "Quick actions", icon: "square.grid.2x2.fill")
                HStack(spacing: 10) {
                    NavigationLink { LiveView() } label: { TileLabel(icon: "chart.xyaxis.line", title: "Live data", color: Theme.acc) }
                    NavigationLink { DriveModeView() } label: { TileLabel(icon: "gauge.with.dots.needle.67percent", title: "Drive mode", color: Theme.cyan) }
                    NavigationLink { FuelAddView() } label: { TileLabel(icon: "fuelpump.fill", title: "Add fill-up", color: Theme.orange) }
                }
                HStack(spacing: 10) {
                    NavigationLink { DiagView() } label: { TileLabel(icon: "waveform.path.ecg", title: "Diagnose", color: Theme.pink) }
                    Button { parking() } label: { TileLabel(icon: "parkingsign.circle.fill", title: "Parking", color: Theme.violet) }
                    NavigationLink { HealthView() } label: { TileLabel(icon: "shield.fill", title: "Car health", color: Theme.good) }
                }
                .buttonStyle(.plain)
                HStack(spacing: 10) {
                    NavigationLink { RoadView() } label: { TileLabel(icon: "signpost.right.fill", title: "Road assistant", color: Theme.good) }
                    NavigationLink { RoadView() } label: { TileLabel(icon: "exclamationmark.triangle.fill", title: "Report hazard", color: Theme.warn) }
                    NavigationLink { DriveVisionView() } label: { TileLabel(icon: "camera.viewfinder", title: "Drive vision", color: Theme.cyan) }
                }.buttonStyle(.plain)

                Text("Dr. Vittu OBDII Pro\nSoftware developed by Dilip Kumar TD").font(.system(size: 12)).foregroundColor(Theme.dim)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 14)
            }
            .padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Dr. Vittu OBD")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showConnect) { ConnectView() }
    }

    private func lastDrive(_ t: Trip) -> some View {
        let pts = store.track(t.id)
        return VStack(alignment: .leading, spacing: 8) {
            if pts.count > 1 {
                RouteMap(points: pts, interactive: false).frame(height: 150).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).allowsHitTesting(false)
            }
            HStack(alignment: .bottom) {
                Text(String(format: "%.2f", Units.dist(t.distanceKm))).font(.system(size: 26, weight: .bold)).foregroundColor(Theme.acc)
                Text(Units.distLabel).font(.system(size: 16, weight: .bold)).foregroundColor(Theme.dim).padding(.bottom, 2)
                Spacer()
                Text(t.start.text("EEE dd MMM · HH:mm") + " · \(Int(t.durationS / 60)) min").font(.system(size: 12.5)).foregroundColor(Theme.dim)
            }
        }
        .padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func parking() {
        var c: CLLocationCoordinate2D?
        if let p = UserDefaults.standard.array(forKey: "parkSpot") as? [Double], p.count == 3 { c = CLLocationCoordinate2D(latitude: p[0], longitude: p[1]) }
        else if let l = rec.loc.last { c = l.coordinate }
        guard let c else { return }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: c))
        item.name = "Parked car"
        item.openInMaps()
    }
}

struct ConnectView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var mode = 0
    @State private var host = ""
    @State private var classic: [ExternalAccessoryRef] = []
    @State private var port = ""

    var body: some View {
        NavigationStack {
            Form {
                Picker("Adapter type", selection: $mode) {
                    Text("Bluetooth LE").tag(0)
                    Text("Classic BT").tag(2)
                    Text("WiFi").tag(1)
                }.pickerStyle(.segmented)

                if mode == 2 {
                    Section {
                        Button("Pair a classic Bluetooth adapter") { ClassicBTTransport.showPicker { _ in classic = ClassicBTTransport.accessories().map { ExternalAccessoryRef(acc: $0) } } }
                        Button("Refresh") { classic = ClassicBTTransport.accessories().map { ExternalAccessoryRef(acc: $0) } }
                    } footer: {
                        Text("iOS allows classic Bluetooth only for MFi (Made for iPhone) adapters, for example OBDLink MX+ / LX / MX+ and some Kiwi models. Ordinary classic ELM327 clones never appear on an iPhone – no app can use them; use a Bluetooth LE or WiFi adapter instead.")
                    }
                    Section("Classic adapters connected") {
                        if classic.isEmpty { Text("None. Pair the adapter in iPhone Settings → Bluetooth (or with the button above), then tap Refresh.").foregroundColor(.secondary) }
                        ForEach(classic) { a in Button { obd.connectClassic(a); dismiss() } label: { Text(a.name) } }
                    }
                }

                if mode == 0 {
                    Section {
                        Text(obd.ble.btState).font(.footnote)
                        Button(obd.ble.scanning ? "Scanning…" : "Scan for adapters") { obd.ble.startScan() }
                    } footer: {
                        Text("iPhones can only use Bluetooth LE adapters (for example vLinker BLE, Veepeak OBDCheck BLE, Carista, OBDLink CX). Classic Bluetooth clones do not appear on iOS – use the Classic BT tab only for MFi adapters.")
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
                } else if mode == 1 {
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
            .onChange(of: mode) { m in if m == 0 { obd.ble.startScan() }; if m == 2 { classic = ClassicBTTransport.accessories().map { ExternalAccessoryRef(acc: $0) } } }
        }
    }
}
