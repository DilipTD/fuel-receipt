// ═══════════════════════════════════════════════════════════
// FILE: HomeView.swift
// WHAT: Home screen (stat tiles, car hero, quick links) and the Connect screen.
// DEBUG: ConnectView starts the adapter connection through OBDManager. HomeAi writes the short
//        advice lines.
// ═══════════════════════════════════════════════════════════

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
            Text(value.loc).font(.system(size: 18, weight: .bold)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.65)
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
    @State private var dep = "…"
    @State private var arr = "…"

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
        let spend: Double = trips.reduce(0.0) { $0 + $1.cost(store.vehicle.fuelPrice) }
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
                                chips: [("speedometer", Units.distText(store.vehicle.odoKm, 0)), (store.vehicle.fuelInfo.icon, store.vehicle.fuelInfo.name)])
                }.buttonStyle(.plain)

                aiCard

                // live speed / rpm
                if obd.connected || rec.active {
                    CardBox {
                        HStack(spacing: 18) {
                            ArcGauge(value: Units.speed(rec.liveSpeed > 0 ? rec.liveSpeed : (obd.speed ?? 0)), maxValue: Units.speedMph ? 120 : 200, unit: Units.speedLabel, color: Theme.acc)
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
                            Text(road.roadName.loc)
                                .font(.system(size: 14, weight: .bold)).foregroundColor(.white).lineLimit(1)
                            Text(road.ahead.first.map { "\($0.haz.label) in \(Int($0.dist)) m" } ?? "No warnings ahead").font(.system(size: 12)).foregroundColor(Theme.dim)
                        }
                        Spacer()
                        Pill(text: "Road AI", color: Theme.good)
                    }
                    .padding(.vertical, 6).padding(.horizontal, 10).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }.buttonStyle(.plain)

                NearbyStationsCard()

                SectionTitle(text: "Overview · this month", icon: "chart.bar.fill")
                HStack(spacing: 10) {
                    StatTile(icon: "point.topleft.down.curvedto.point.bottomright.up", label: "Distance", value: Units.distText(km, 0), color: Theme.acc)
                    StatTile(icon: vehicleIcon, label: "Drives", value: String(trips.count), color: Theme.cyan)
                    StatTile(icon: "leaf.fill", label: "Economy", value: litres > 0.1 ? Units.econText(km / litres, 1) : "--", color: Theme.good)
                }
                HStack(spacing: 10) {
                    StatTile(icon: "creditcard.fill", label: "Fuel spend", value: money(spend), color: Theme.violet)
                    StatTile(icon: "clock.fill", label: "Drive time", value: String(format: "%.1f h", hours), color: Theme.orange)
                    StatTile(icon: "shield.fill", label: "Avg score", value: trips.isEmpty ? "--" : "\(trips.map { $0.driveScore }.reduce(0, +) / trips.count)", color: Theme.pink)
                }

                SectionTitle(text: "Car status", icon: "shield.fill")
                HStack(spacing: 10) {
                    NavigationLink { HealthView() } label: { StatTile(icon: "shield.fill", label: "Health", value: score >= 0 ? "\(score) / 100" : "--", color: Theme.good) }
                    StatTile(icon: "fuelpump.fill", label: "Fuel", value: obd.fuelLevel.map { String(format: "%.0f %%", $0) } ?? "--", color: Theme.orange)
                    StatTile(icon: "arrow.triangle.swap", label: "Range", value: obd.rangeKm(store: store).map { Units.distText($0, 0) } ?? "--", color: Theme.cyan)
                }
                HStack(spacing: 10) {
                    NavigationLink { MaintView() } label: { StatTile(icon: "wrench.and.screwdriver.fill", label: "Next service", value: nextService(), color: Theme.warn) }
                    NavigationLink { AlertsView() } label: { StatTile(icon: "bell.fill", label: "Alerts · 7d", value: String(alerts7d()), color: Theme.pink) }
                    NavigationLink { BatteryView() } label: { StatTile(icon: "battery.100", label: "Battery", value: obd.connected ? (obd.batteryV.map { String(format: "%.1f V", $0) } ?? "--") : "--", color: Theme.acc) }
                }.buttonStyle(.plain)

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
                    Button { VoiceCmd.shared.start() } label: { TileLabel(icon: "mic.fill", title: "Voice report", color: Theme.cyan) }
                }.buttonStyle(.plain)
                HStack(spacing: 10) {
                    NavigationLink { DriveVisionView() } label: { TileLabel(icon: "camera.viewfinder", title: "ADAS", color: Theme.violet) }
                    NavigationLink { SignLibView() } label: { TileLabel(icon: "exclamationmark.octagon.fill", title: "Taught signs", color: Theme.orange) }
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
                Text(Units.distLabel.loc).font(.system(size: 16, weight: .bold)).foregroundColor(Theme.dim).padding(.bottom, 2)
                Spacer()
                Text(t.start.text("EEE dd MMM · HH:mm") + " · " + Lf("%@ min", "\(Int(t.durationS / 60))")).font(.system(size: 12.5)).foregroundColor(Theme.dim)
            }
            HStack(spacing: 10) {
                HStack(spacing: 6) { Image(systemName: "flag.fill").font(.system(size: 13)).foregroundColor(Theme.acc); Text(dep.loc).font(.system(size: 13)).foregroundColor(.white).lineLimit(1) }.frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) { Image(systemName: "flag.checkered").font(.system(size: 13)).foregroundColor(Theme.bad); Text(arr.loc).font(.system(size: 13)).foregroundColor(.white).lineLimit(1) }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear {
            if let a = pts.first, let b = pts.last { Places.name(a.lat, a.lon) { dep = $0 }; Places.name(b.lat, b.lon) { arr = $0 } } else { dep = "No GPS"; arr = "No GPS" }
        }
        .padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func alerts7d() -> Int {
        let since = Date().addingTimeInterval(-7 * 86400)
        return AlertCenter.shared.log.filter { $0.t > since }.count
    }

    @ViewBuilder private func page(_ p: String) -> some View {
        if p == "Battery" { BatteryView() } else if p == "Maint" { MaintView() } else if p == "Diag" { AiDiagnosisView() } else { HealthView() }
    }

    private var aiCard: some View {
        let st = HomeAi.status(obd, store)
        let col: Color = st.overall >= 2 ? Theme.bad : (st.overall == 1 ? Theme.warn : Theme.good)
        let ins = HomeAi.insights(store)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Pill(text: "🛡 AI", color: Theme.violet)
                Text(st.headline.loc).font(.system(size: 14.5, weight: .bold)).foregroundColor(.white).lineLimit(2)
                Spacer()
                Circle().fill(col).frame(width: 10, height: 10)
            }
            HStack(spacing: 6) {
                ForEach(HomeAi.zoneNames, id: \.self) { z in zoneChip(z, st.zones[z]) }
            }
            if st.alerts.isEmpty {
                Text("Engine, battery, cooling, fuel and service are all being watched by the on-device AI.").font(.system(size: 12)).foregroundColor(Theme.dim)
            } else {
                ForEach(st.alerts.prefix(3)) { al in
                    NavigationLink { page(al.page) } label: { alertRow(al) }.buttonStyle(.plain)
                }
                if st.alerts.count > 3 {
                    NavigationLink { DiagView() } label: { Text(Lf("+ %@ more · open Diagnose", "\(st.alerts.count - 3)")).font(.system(size: 12)).foregroundColor(Theme.dim) }.buttonStyle(.plain)
                }
            }
            ForEach(Array(ins.prefix(2).enumerated()), id: \.offset) { _, x in
                HStack(spacing: 8) {
                    Image(systemName: x.0).font(.system(size: 13)).foregroundColor(Theme.violet)
                    Text(x.1.loc).font(.system(size: 12)).foregroundColor(Color(red: 0.78, green: 0.83, blue: 0.87))
                }
            }
            NavigationLink { AiDiagnosisView() } label: {
                Text("AI diagnosis").font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity).padding(.vertical, 11).background(Theme.violet).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain)
        }
        .padding(12).background(Theme.card)
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(col.opacity(0.5), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func zoneChip(_ z: String, _ sev: Int?) -> some View {
        let c: Color = sev == nil ? Theme.good : (sev! >= 2 ? Theme.bad : Theme.warn)
        return HStack(spacing: 3) {
            Circle().fill(c).frame(width: 6, height: 6)
            Text(LocalizedStringKey(z)).font(.system(size: 10, weight: .semibold)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.7)
        }.padding(.horizontal, 6).padding(.vertical, 4).frame(maxWidth: .infinity).background(c.opacity(0.14)).clipShape(Capsule())
    }

    private func alertRow(_ al: HomeAi.Alert) -> some View {
        let c: Color = al.sev >= 2 ? Theme.bad : Theme.warn
        return HStack(spacing: 10) {
            IconBadge(icon: al.icon, color: c, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(al.title.loc).font(.system(size: 13.5, weight: .bold)).foregroundColor(.white).lineLimit(2)
                Text(al.detail.loc).font(.system(size: 11.5)).foregroundColor(Theme.dim).lineLimit(2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 12)).foregroundColor(Theme.dim)
        }.padding(10).background(Color.white.opacity(0.05)).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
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
    @AppStorage("skipVin") private var skipVin = false
    @AppStorage("warmStart") private var warmStart = false

    private func deviceRow(_ d: BLEManager.Found) -> some View {
        Button {
            obd.connectBLE(id: d.id, name: d.name.isEmpty ? "Unnamed device" : d.name); dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.name.isEmpty ? "Unnamed device" : d.name).foregroundColor(.primary)
                    Text(ObdNames.signal(d.rssi)).font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
            }
        }
    }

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
                        ForEach(classic) { a in Button { obd.connectClassic(a); dismiss() } label: { Text(a.name.loc) } }
                    }
                }

                if mode == 0 {
                    Section {
                        Text(obd.ble.btState.loc).font(.footnote)
                        Button(obd.ble.scanning ? "Scanning…" : "Scan for adapters") { obd.ble.startScan() }
                    } footer: {
                        Text("iPhones can only use Bluetooth LE adapters (for example vLinker BLE, Veepeak OBDCheck BLE, Carista, OBDLink CX). Classic Bluetooth clones do not appear on iOS – use the Classic BT tab only for MFi adapters.")
                    }
                    let likely = obd.ble.found.filter { ObdNames.looksObd($0.name) }
                    let others = Array(obd.ble.found.filter { !ObdNames.looksObd($0.name) }.prefix(15))
                    Section("Likely OBD adapters") {
                        if likely.isEmpty {
                            if obd.ble.scanning {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Searching for adapters…").font(.system(size: 14, weight: .semibold))
                                    Text("Make sure:").font(.caption).foregroundColor(.secondary)
                                    Text("• The adapter is plugged into the OBD-II port\n• The ignition is ON (engine running is best)\n• You are within Bluetooth range").font(.caption).foregroundColor(.secondary)
                                }
                            } else { Text("No OBD adapters found. Plug the adapter in, switch the ignition on, then scan again.").foregroundColor(.secondary) }
                        }
                        ForEach(likely) { d in deviceRow(d) }
                    }
                    if !others.isEmpty {
                        Section {
                            ForEach(others) { d in deviceRow(d) }
                        } header: { Text("Other Bluetooth devices") } footer: {
                            Text("These are nearby Bluetooth devices that do not look like OBD adapters. Only tap one if you are certain it is your adapter.")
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
                    } header: { Text("Adapter address") } footer: {
                        Text("Most adapters use 192.168.0.10, port 35000, so just tap Connect. If your adapter joins your own WiFi network instead, enter the address it was given.")
                    }
                    Section("Before you connect") {
                        Text("1. Plug the adapter into the OBD-II port (engine on or key in accessory).\n2. Open iPhone Settings → Wi-Fi and join the adapter's network (often WiFi_OBDII, V-LINK or OBDLink_xxxx). Most are open; a few use 12345678 as the password.\n3. Come back here and tap Connect.").font(.footnote).foregroundColor(.secondary)
                        Button("Open iPhone Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
                    }
                }
                Section {
                    NavigationLink { AdapterInfoView() } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("About & compatibility").font(.system(size: 15, weight: .semibold))
                            Text("Setup, supported adapters, troubleshooting").font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
                Section {
                    Toggle("Skip VIN request (Mode 09)", isOn: $skipVin)
                    Toggle("Warm-start init (skip ATZ)", isOn: $warmStart)
                } header: { Text("Lab") } footer: {
                    Text("Experimental. Skipping the VIN request helps some aftermarket ECUs that do not answer Mode 09 (the app then shows no VIN). Warm-start sends a quick reset instead of a full one, which connects faster on adapters that stay powered. Reconnect after changing. Leave both off for normal use.")
                }
            }
            .navigationTitle("Connect")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .onAppear { host = store.vehicle.wifiHost; port = String(store.vehicle.wifiPort); if mode == 0 { obd.ble.startScan() } }
            .onChange(of: mode) { _, m in if m == 0 { obd.ble.startScan() }; if m == 2 { classic = ClassicBTTransport.accessories().map { ExternalAccessoryRef(acc: $0) } } }
        }
    }
}


/// Live AI status for the Home page (same rules as the Android SmartAi.status / insights).
enum HomeAi {
    struct Alert: Identifiable { let id = UUID(); let sev: Int; let icon: String; let zone: String; let title: String; let detail: String; let page: String }
    struct Status { let overall: Int; let headline: String; let alerts: [Alert]; let zones: [String: Int] }
    static let zoneNames = ["Engine", "Cooling", "Battery", "Fuel", "Service", "Codes"]

    private static func action(_ name: String, _ store: Store) -> String {
        switch name {
        case "Cooling": return "Stop safely and let the engine cool; check coolant level."
        case "Battery": return "Open Battery for a test and trend."
        case "Fuel": return "Refuel soon."
        case "Service": return "Open Maintenance to log or schedule."
        case "Fault codes": return "Run AI diagnosis for root causes."
        case "Emissions": return "Open Diagnose → Readiness."
        default: return "Check Car health."
        }
    }

    private static func zonePage(_ name: String) -> (String, String)? {
        switch name {
        case "Cooling": return ("Cooling", "Health")
        case "Battery": return ("Battery", "Battery")
        case "Fuel": return ("Fuel", "Health")
        case "Catalyst", "Intake air": return ("Engine", "Health")
        case "Emissions": return ("Engine", "Diag")
        case "Service": return ("Service", "Maint")
        case "Fault codes": return ("Codes", "Diag")
        default: return nil
        }
    }

    @MainActor static func status(_ obd: OBDManager, _ store: Store) -> Status {
        var alerts: [Alert] = []
        for it in CarHealth.items(obd, store) where it.status >= 1 {
            guard let zp = zonePage(it.name) else { continue }
            alerts.append(Alert(sev: it.status, icon: it.icon, zone: zp.0, title: it.name + ": " + it.detail, detail: action(it.name, store), page: zp.1))
        }
        let trims: [Double] = [obd.values[0x07], obd.values[0x09]].compactMap { $0 }
        if obd.connected, !trims.isEmpty {
            let lt: Double = trims.reduce(0, +) / Double(trims.count)
            if abs(lt) > 10 {
                let d = lt > 0 ? "Engine adds extra fuel – likely an air leak or weak fuel delivery. Run AI diagnosis." : "Engine is cutting fuel – possible leaking injector or dirty air filter."
                alerts.append(Alert(sev: abs(lt) > 20 ? 2 : 1, icon: "engine.combustion.fill", zone: "Engine", title: String(format: "Long-term fuel trim %+.0f %%", lt), detail: d, page: "Diag"))
            }
        }
        let since = Date().addingTimeInterval(-7 * 86400)
        var codes: [String] = []
        for d in store.dtcLog where d.date > since && !codes.contains(d.code) { codes.append(d.code) }
        for cd in codes.prefix(3) {
            alerts.append(Alert(sev: 2, icon: "exclamationmark.triangle.fill", zone: "Codes", title: cd + " – " + DtcDb.describe(cd), detail: "Tap for AI root-cause analysis and repair steps.", page: "Diag"))
        }
        if codes.count > 3 { alerts.append(Alert(sev: 2, icon: "exclamationmark.triangle.fill", zone: "Codes", title: Lf("%@ more fault codes", "\(codes.count - 3)"), detail: "Open Diagnose for the full AI analysis.", page: "Diag")) }
        var seen = Set<String>()
        let sorted = alerts.filter { seen.insert($0.title).inserted }.sorted { $0.sev > $1.sev }
        var zones: [String: Int] = [:]
        for a in sorted where !a.zone.isEmpty { zones[a.zone] = max(zones[a.zone] ?? 0, a.sev) }
        let worst = sorted.map { $0.sev }.max() ?? 0
        let headline: String
        if worst >= 2 { headline = Lf("%@ alert(s) need attention", "\(sorted.filter { $0.sev >= 2 }.count)") }
        else if worst == 1 { headline = "\(sorted.count) thing(s) to watch" }
        else if !obd.connected { headline = "AI watching · connect for live checks" }
        else { headline = "All systems healthy" }
        return Status(overall: worst, headline: headline, alerts: sorted, zones: zones)
    }

    @MainActor static func insights(_ store: Store) -> [(String, String)] {
        var out: [(String, String)] = []
        let now = Date()
        let wk = store.trips.filter { $0.start > now.addingTimeInterval(-7 * 86400) }
        let mo = store.trips.filter { $0.start > now.addingTimeInterval(-30 * 86400) }
        func eco(_ l: [Trip]) -> Double? {
            let f: Double = l.reduce(0.0) { $0 + $1.fuelL }
            let k: Double = l.reduce(0.0) { $0 + $1.distanceKm }
            return f > 1 ? k / f : nil
        }
        if let a = eco(wk), let b = eco(mo), b > 0 {
            let d: Double = (a / b - 1) * 100
            if abs(d) >= 4 { out.append((d > 0 ? "leaf.fill" : "fuelpump.fill", String(format: "This week's economy is %.0f %% %@ than your 30-day average.", abs(d), d > 0 ? "better" : "worse"))) }
        }
        let idle: Double = wk.reduce(0.0) { $0 + $1.idleS }
        let dur: Double = wk.reduce(0.0) { $0 + $1.durationS }
        if dur > 3600 && idle / dur > 0.2 { out.append(("timer", String(format: "You idled %.0f %% of drive time this week – switching off at long stops saves fuel.", idle / dur * 100))) }
        var harsh = 0
        for t in wk { harsh += (t.hardBrake ?? 0) + (t.suddenBrake ?? 0) + (t.rapidAcc ?? 0) }
        let km: Double = wk.reduce(0.0) { $0 + $1.distanceKm }
        if !wk.isEmpty && Double(harsh) / max(1, km) * 100 > 6 { out.append(("person.fill", "Harsh braking/acceleration is high this week – smoother driving saves fuel and brakes.")) }
        return out
    }
}

/// Name rules shared by the connect page: which Bluetooth names look like OBD adapters, and a plain signal label.
enum ObdNames {
    static let keys = ["OBD", "ELM", "V-LINK", "VLINK", "VGATE", "ICAR", "KONNWEI", "VEEPEAK", "CARISTA", "LELINK", "VIECAR", "KIWI", "WICAN", "MEATPI", "OBDLINK", "STN", "UNICARSCAN", "FIXD", "BAFX"]
    static func looksObd(_ name: String) -> Bool {
        let u = name.uppercased()
        return keys.contains { u.contains($0) }
    }
    static func signal(_ rssi: Int) -> String {
        let q = rssi >= -60 ? "Strong" : (rssi >= -80 ? "Fair" : "Weak")
        return "\(q) · \(rssi) dBm"
    }
}

struct AdapterInfoView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Supported adapters").font(.system(size: 17, weight: .bold))
                Text("Dr. Vittu OBDII Pro works with ELM327-compatible adapters: Bluetooth LE (for example vLinker BLE, Veepeak OBDCheck BLE, Carista, OBDLink CX), WiFi adapters, and MFi classic Bluetooth adapters such as OBDLink MX+.").foregroundColor(Theme.dim)
                Text("Not every adapter or vehicle is supported").font(.system(size: 17, weight: .bold))
                Text("Readings can occasionally differ from your dashboard. Some popular adapters (BlueDriver, OBDeleven) use proprietary protocols that only work with their maker's own app, so they will not connect here.").foregroundColor(Theme.dim)
                Text("If it will not connect").font(.system(size: 17, weight: .bold))
                Text("• Plug the adapter in firmly and switch the ignition on.\n• Stay within Bluetooth range and close other OBD apps.\n• Try another protocol in Settings → Connection.\n• Classic Bluetooth ELM327 clones never appear on an iPhone; use a Bluetooth LE or WiFi adapter.\n• For ECUs that do not answer Mode 09, try Skip VIN request in the Lab section.").foregroundColor(Theme.dim)
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("About & compatibility").navigationBarTitleDisplayMode(.inline)
    }
}
