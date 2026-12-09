// HomeViewUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in HomeView.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in HomeView.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import MapKit
import CoreLocation

// MARK: - StatTile: layout

extension StatTile {

    // Layout part: body
    @ViewBuilder var body: some View {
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

// MARK: - IconBadge: layout

extension IconBadge {

    // Layout part: body
    @ViewBuilder var body: some View {
        Image(systemName: icon).font(.system(size: size * 0.46, weight: .semibold)).foregroundColor(color)
            .frame(width: size, height: size).background(color.opacity(0.16))
            .clipShape(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
    }

}

// MARK: - HomeView: layout

extension HomeView {

    // Layout part: body
    @ViewBuilder var body: some View {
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
                Button { showConnect = true } label: {
                    CarHeroView(state: obd.connected ? (obd.engineOn ? 2 : 3) : obd.state == .connecting ? 1 : 0,
                                title: store.vehicle.name,
                                subtitle: obd.connected ? (obd.engineOn ? "Connected · " + obd.adapterName : "Connected · ignition on, engine off") : obd.state == .connecting ? obd.status : "Offline · tap to connect to the adapter",
                                speed: obd.speed ?? rec.liveSpeed,
                                linkKind: obd.linkKind,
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
                    NavigationLink { BatteryView() } label: { StatTile(icon: "battery.100", label: "Battery", value: obd.shown[0x42].map { String(format: "%.1f V", $0) } ?? "--", color: Theme.acc) }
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

    // Layout part: page
    @ViewBuilder func page(_ p: String) -> some View {
        if p == "Battery" { BatteryView() } else if p == "Maint" { MaintView() } else if p == "Diag" { AiDiagnosisView() } else { HealthView() }
    }

    // Layout part: aiCard
    var aiCard: some View {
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

    // Layout part: zoneChip
    func zoneChip(_ z: String, _ sev: Int?) -> some View {
        let c: Color = sev == nil ? Theme.good : (sev! >= 2 ? Theme.bad : Theme.warn)
        return HStack(spacing: 3) {
            Circle().fill(c).frame(width: 6, height: 6)
            Text(LocalizedStringKey(z)).font(.system(size: 10, weight: .semibold)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.7)
        }.padding(.horizontal, 6).padding(.vertical, 4).frame(maxWidth: .infinity).background(c.opacity(0.14)).clipShape(Capsule())
    }

    // Layout part: alertRow
    func alertRow(_ al: HomeAi.Alert) -> some View {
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

}

// MARK: - ConnectView: layout

extension ConnectView {

    // Layout part: deviceRow
    func deviceRow(_ d: BLEManager.Found) -> some View {
        Button {
            obd.connectBLE(id: d.id, name: d.name.isEmpty ? "Unnamed device" : d.name); dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.name.isEmpty ? "Unnamed device" : d.name).foregroundColor(.primary)
                    Text(ObdNames.signal(d.rssi)).font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                Text("Connect").font(.caption.weight(.bold)).foregroundColor(Theme.acc)
                    .padding(.horizontal, 10).padding(.vertical, 5).background(Theme.acc.opacity(0.15)).clipShape(Capsule())
            }
        }
    }

    // Layout part: body
    @ViewBuilder var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 10) {
                        LinkGlyph(kind: obd.linkKind, size: 18)
                            .foregroundColor(obd.connected ? Theme.good : obd.state == .connecting ? Theme.orange : Theme.dim)
                        VStack(alignment: .leading, spacing: 2) {
                            Text((obd.connected ? "Connected" : obd.state == .connecting ? "Connecting…" : "Not connected").loc).font(.system(size: 15, weight: .bold))
                            let sub = obd.connected ? obd.adapterName : obd.status
                            if !sub.isEmpty && sub != "Not connected" { Text(sub).font(.caption).foregroundColor(.secondary).lineLimit(2) }
                        }
                    }
                    if obd.connected || obd.state == .connecting {
                        Button(role: .destructive) { obd.disconnect() } label: {
                            Label(obd.connected ? "Disconnect" : "Cancel connecting", systemImage: "xmark.circle.fill")
                        }
                    }
                } header: { Text("Adapter") }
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
                        ForEach(classic) { a in Button { obd.connectClassic(a); dismiss() } label: { HStack { Text(a.name.loc).foregroundColor(.primary); Spacer(); Text("Connect").font(.caption.weight(.bold)).foregroundColor(Theme.acc).padding(.horizontal, 10).padding(.vertical, 5).background(Theme.acc.opacity(0.15)).clipShape(Capsule()) } } }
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
                        Section { Button { obd.connectBLE(id: id, name: UserDefaults.standard.string(forKey: "lastName") ?? "OBD adapter"); dismiss() } label: { Label("Connect to the last adapter", systemImage: "bolt.horizontal.fill") } }
                    }
                } else if mode == 1 {
                    Section {
                        TextField("Adapter address", text: $host).keyboardType(.numbersAndPunctuation).autocorrectionDisabled()
                        TextField("Port", text: $port).keyboardType(.numberPad)
                        Button {
                            store.vehicle.wifiHost = host.trimmingCharacters(in: .whitespaces)
                            store.vehicle.wifiPort = Int(port) ?? 35000
                            obd.connectWiFi(host: store.vehicle.wifiHost, port: store.vehicle.wifiPort); dismiss()
                        } label: { Label("Connect", systemImage: "bolt.horizontal.fill") }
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

// MARK: - AdapterInfoView: layout

extension AdapterInfoView {

    // Layout part: body
    @ViewBuilder var body: some View {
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
