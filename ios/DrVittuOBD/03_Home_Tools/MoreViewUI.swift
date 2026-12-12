// MoreViewUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in MoreView.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in MoreView.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import UniformTypeIdentifiers
import CoreLocation
import MapKit
import AVFoundation
import Speech
import UserNotifications
import CoreBluetooth

// MARK: - MoreView: layout

extension MoreView {

    // Layout part: body
    @ViewBuilder var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                SectionTitle(text: "Drive", icon: "steeringwheel")
                grid([
                    ("chart.xyaxis.line", "Live data", Theme.acc, AnyView(LiveView())),
                    ("gauge.with.dots.needle.67percent", "Drive mode", Theme.cyan, AnyView(DriveModeView())),
                    ("gauge.open.with.lines.needle.33percent", "Smart gauges", Theme.cyan, AnyView(SmartGaugesView())),
                    ("signpost.right.fill", "Road assistant", Theme.good, AnyView(RoadView())),
                    ("speedometer", "HUD", Theme.acc, AnyView(HudView())),
                    ("camera.viewfinder", "Drive vision", Theme.cyan, AnyView(DriveVisionView())),
                    ("flag.checkered", "Performance", Theme.pink, AnyView(PerformanceView())),
                    ("signpost.right.and.left.fill", "Taught signs", Theme.cyan, AnyView(SignLibView()))])
                SectionTitle(text: "Trips & statistics", icon: "chart.bar.xaxis")
                grid([
                    ("point.topleft.down.curvedto.point.bottomright.up", "Drives", Theme.cyan, AnyView(TripsView())),
                    ("chart.bar.xaxis", "Statistics", Theme.cyan, AnyView(StatsHubView())),
                    ("chart.pie.fill", "Driving style", Theme.violet, AnyView(DrivingStyleView())),
                    ("map.fill", "Map review", Theme.good, AnyView(MapReviewView())),
                    ("chart.bar.doc.horizontal.fill", "Reports", Theme.violet, AnyView(ReportsView()))])
                SectionTitle(text: "Health & diagnosis", icon: "waveform.path.ecg")
                grid([
                    ("waveform.path.ecg", "Diagnose", Theme.pink, AnyView(DiagView())),
                    ("brain.head.profile", "AI diagnosis", Theme.violet, AnyView(AiDiagnosisView())),
                    ("shield.fill", "Car health", Theme.good, AnyView(HealthView())),
                    ("battery.100.bolt", "Battery AI", Theme.good, AnyView(BatteryView())),
                    ("bolt.car.fill", "Alternator", Theme.warn, AnyView(ChargingView())),
                    ("leaf.fill", "Emission test", Theme.good, AnyView(EmissionView())),
                    ("bell.badge.fill", "Alerts", Theme.bad, AnyView(AlertsView())),
                    ("tablecells", "OBD data", Theme.cyan, AnyView(ObdDataView())),
                    ("terminal.fill", "Terminal", Theme.dim, AnyView(TerminalView()))])
                SectionTitle(text: "Ownership", icon: "car.2.fill")
                grid([
                    ("fuelpump.fill", "Fill-ups", Theme.orange, AnyView(FuelView())),
                    ("wrench.and.screwdriver.fill", "Service", Theme.warn, AnyView(MaintView())),
                    ("doc.text.fill", "Documents", Theme.violet, AnyView(DocsView())),
                    ("car.2.fill", "Garage", Theme.acc, AnyView(GarageView())),
                    ("parkingsign.circle.fill", "Parking", Theme.orange, AnyView(ParkingView())),
                    ("function", "Calculator", Theme.good, AnyView(CalcView()))])
                SectionTitle(text: "Settings & help", icon: "gearshape.fill")
                grid([
                    ("gearshape.fill", "Settings", Theme.violet, AnyView(SettingsView())),
                    ("lock.shield.fill", "Permissions", Theme.orange, AnyView(PermissionsView())),
                    ("questionmark.circle.fill", "Help & about", Theme.warn, AnyView(HelpAboutView()))])
                Text("Dr. Vittu OBDII Pro\nSoftware developed by Dilip Kumar TD").font(.system(size: 12)).foregroundColor(Theme.dim)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 14)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("More").navigationBarTitleDisplayMode(.inline)
    }

    // Layout part: grid
    func grid(_ items: [(String, String, Color, AnyView)]) -> some View {
        VStack(spacing: 10) {
            ForEach(Array(stride(from: 0, to: items.count, by: 3)), id: \.self) { start in
                HStack(spacing: 10) {
                    ForEach(0..<3, id: \.self) { k in
                        if start + k < items.count {
                            let t = items[start + k]
                            NavigationLink { t.3 } label: { TileLabel(icon: t.0, title: t.1, color: t.2) }
                        } else {
                            Color.clear.frame(maxWidth: .infinity, minHeight: 1)
                        }
                    }
                }
            }
        }
    }

}

// MARK: - SettingsView: layout

extension SettingsView {

    // Layout part: tile
    func tile(_ icon: String, _ title: String, _ color: Color, @ViewBuilder _ c: @escaping () -> some View) -> some View {
        NavigationLink { page(title, c) } label: { TileLabel(icon: icon, title: title, color: color) }
    }

    // Layout part: body
    @ViewBuilder var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                tile("car.fill", "Vehicle", Theme.acc) {
                Section { 
                    TextField("Name", text: $store.vehicle.name)
                    field("Odometer (\(Units.distLabel))", $odo) { store.vehicle.odoKm = (Units.miles ? $0 / 0.621371 : $0) }
                    field("Tank size (litres)", $tank) { store.vehicle.tankL = $0 }
                    field("Engine size (litres)", $disp) { store.vehicle.dispL = $0 }
                    // rated km per litre; trips, eco score, range and the fuel log are compared with it (0 switches it off)
                    field("Rated mileage (km/L)", $rated) { store.vehicle.ratedKmpl = min(100, max(0, $0)) }
                    HStack {
                        Label("Fuel type", systemImage: store.vehicle.fuelInfo.icon)
                        Spacer()
                        Picker("", selection: $store.vehicle.fuelType) { ForEach(FuelType.all) { Text(LocalizedStringKey($0.name)).tag($0.id) } }.pickerStyle(.menu)
                    }
                    if store.vehicle.isDual {
                        field("\(store.vehicle.gasName) tank size (\(store.vehicle.gasName == "CNG" ? "kg" : "litres"))", $gtank) { store.vehicle.gasTank = $0 }
                        field("\(store.vehicle.gasName) price per \(store.vehicle.gasName == "CNG" ? "kg" : "litre")", $gprice) { store.vehicle.gasPrice = $0 }
                    }
                } header: { Label("Vehicle", systemImage: "car.fill") }
                }
                tile("paintbrush.fill", "Display & units", Theme.violet) {
                Section {
                    Toggle("Light appearance", isOn: $light)
                    Toggle("Hands-free “Hi Vittu” in Drive mode and ADAS", isOn: $wake)
                } header: { Label("Appearance & voice", systemImage: "paintbrush.fill") } footer: { Text("Language follows the iPhone setting (Settings → Dr. Vittu OBD → Language). “Hi Vittu” listens only while Drive mode or Drive vision is open on screen – iOS does not allow always-on listening.") }
                Section {
                    unitMenu("Distance", "ruler", Binding(get: { store.vehicle.miles ? "mi" : "km" }, set: { store.vehicle.miles = ($0 == "mi"); unitTick += 1 }), [("km", "Kilometres (km)"), ("mi", "Miles (mi)")])
                unitMenu("Speed", "speedometer", prefBinding("u_speed", Units.speedMph ? "mph" : "kmh"), [("kmh", "km/h"), ("mph", "mph")])
                unitMenu("Temperature", "thermometer.medium", prefBinding("u_temp", Units.tempF ? "f" : "c"), [("c", "Celsius (°C)"), ("f", "Fahrenheit (°F)")])
                unitMenu("Fuel economy", "leaf.fill", prefBinding("u_econ", Units.econ), [("kmpl", "km/L"), ("l100", "L/100 km"), ("mpgus", "mpg (US)"), ("mpguk", "mpg (UK)")])
                unitMenu("Pressure", "gauge", prefBinding("u_press", Units.press), [("kpa", "kPa"), ("psi", "psi"), ("bar", "bar")])
                Button { let imp = !store.vehicle.miles; store.vehicle.miles = imp
                    for (k, v) in [("u_speed", imp ? "mph" : "kmh"), ("u_temp", imp ? "f" : "c"), ("u_econ", imp ? "mpgus" : "kmpl"), ("u_press", imp ? "psi" : "kpa")] { UserDefaults.standard.set(v, forKey: k) }
                    unitTick += 1 } label: { Label("Switch all: Metric ⇄ Imperial", systemImage: "arrow.left.arrow.right") }
                field("Fuel price per litre", $price) { store.vehicle.fuelPrice = $0 }
                    TextField("Currency symbol", text: $store.vehicle.currency)
                } header: { Label("Units", systemImage: "ruler") } footer: { Text("Pick each unit from its list. Fuel price stays per litre.") }
                }
                tile("antenna.radiowaves.left.and.right", "Connection", Theme.cyan) {
                Section {
                    Picker("OBD protocol", selection: $proto) { ForEach(protos, id: \.0) { Text($0.1).tag($0.0) } }
                    Stepper(Lf("Extra poll delay: %@ ms", "\(Int(pollDelay))"), value: $pollDelay, in: 0...2000, step: 50)
                    Toggle("Auto-connect to the last adapter when the app opens", isOn: $autoConn)
                    // keeps the app waiting for the adapter in the background and records drives while the app is closed
                    Toggle("Log drives in the background (Bluetooth LE adapter)", isOn: $bgLog)
                    Text("Needs Location set to Always (Settings › Dr. Vittu OBD). The app then connects when the car starts and logs the drive even if the app was closed. Swiping the app away in the app switcher can stop this until you open it once; WiFi and classic adapters cannot wake the app.").font(.system(size: 12)).foregroundColor(Theme.dim)
                    Picker("Power saving", selection: $powerMode) { Text("Full speed").tag(0); Text("Balanced").tag(1); Text("Eco").tag(2) }
                    Text("Balanced and Eco slow the adapter polling while the car is parked and the app is in the background.").font(.system(size: 12)).foregroundColor(Theme.dim)
                    Toggle("Auto-reconnect if the link drops", isOn: $autoRe)
                    Toggle("Keep screen on while connected", isOn: $keepOn)
                    Toggle("Scan fault codes automatically on connect", isOn: $autoDtc)
                } header: { Label("Protocol & speed", systemImage: "antenna.radiowaves.left.and.right") } footer: { Text("Auto works for nearly every car. A poll delay helps slow clone adapters. Protocol changes apply the next time you connect.") }
                Section { 
                    TextField("Address", text: $store.vehicle.wifiHost).autocorrectionDisabled().keyboardType(.numbersAndPunctuation)
                    Stepper(Lf("Port: %@", "\(store.vehicle.wifiPort)"), value: $store.vehicle.wifiPort, in: 1...65535)
                } header: { Label("WiFi adapter address", systemImage: "wifi") }
                }
                }
                HStack(spacing: 10) {
                tile("speedometer", "Speed & fuel", Theme.orange) {
                Section {
                    Picker("Vehicle speed from", selection: $speedSource) { Text("Car (OBD)").tag("car"); Text("GPS").tag("gps"); Text("Auto (car, else GPS)").tag("auto") }
                    Stepper(String(format: "Speed correction: %+.1f %%", speedCorr), value: $speedCorr, in: -30...30, step: 0.5)
                } header: { Label("Speed", systemImage: "speedometer") } footer: { Text("Car uses the speed the car reports over OBD, GPS uses the phone's GPS speed. Use a positive correction if the car shows less than the true (GPS) speed, e.g. with larger tyres.") }
                Section {
                    field("Fuel correction ×", $corr) { if $0 > 0.3 && $0 < 3 { store.vehicle.fuelCorr = $0 } }
                    Toggle("Learn it automatically from full-tank fill-ups", isOn: $autoCal).onChange(of: autoCal) { _, v in UserDefaults.standard.set(v, forKey: "autoCal") }
                } header: { Label("Corrections", systemImage: "slider.horizontal.3") } footer: { Text("Multiplies the fuel the app estimates, so trip economy matches the pump. 1.00 = no correction.") }
                }
                tile("point.topleft.down.curvedto.point.bottomright.up", "Trips & driving", Theme.good) {
                DrivingSettingsSections()
                }
                tile("bell.badge.fill", "Alerts & voice", Theme.bad) {
                Section {
                    Toggle("Show alert notifications (overheat, charging, low fuel, check-engine…)", isOn: $alertNotify)
                    Toggle("Voice alerts (text-to-speech)", isOn: $voiceAlerts)
                    Picker("Voice gender", selection: $voiceGender) {                      // male or female voice
                        Text("Any").tag("any"); Text("Female").tag("female"); Text("Male").tag("male")
                    }
                    Picker("English accent", selection: $voiceAccent) {                    // UK, US or India English
                        Text("Automatic").tag("auto"); Text("UK English").tag("en-GB"); Text("US English").tag("en-US"); Text("India English").tag("en-IN")
                    }
                    Button("Test voice alert") { voiceTest = RoadAssist.shared.testVoice() }   // speaks a short phrase the way real alerts are spoken
                    if !voiceTest.isEmpty { Text(voiceTest).font(.system(size: 12)).foregroundColor(Theme.dim) }   // what happened, in words
                    Stepper(String(format: "Charging min: %.1f V", chMin), value: $chMin, in: 11.5...14.5, step: 0.1)
                    Stepper(String(format: "Charging max: %.1f V", chMax), value: $chMax, in: 14.0...16.5, step: 0.1)
                    Button("Test notification") { Notify.ask(); Notify.post(title: "Test alert", body: "Notifications are working. Dr. Vittu OBDII Pro – software developed by Dilip Kumar TD", id: "test\(Date().timeIntervalSince1970)") }
                } header: { Label("Notifications & voice", systemImage: "bell.badge.fill") } footer: { Text("Lead-acid defaults 13.2 / 14.8 V. For an LFP starter battery try 13.4 / 14.8 V.") }
                Section { 
                    Stepper(Lf("Speed alert: %@ %@", "\(Int(Units.speed(Double(store.vehicle.speedAlert))))", "\(Units.speedLabel)"), value: $store.vehicle.speedAlert, in: 40...250, step: 5)
                    Stepper(Lf("Coolant warning: %@ %@", "\(Int(Units.temp(store.vehicle.coolantMax)))", "\(Units.tempLabel)"), value: $store.vehicle.coolantMax, in: 90...125, step: 1)
                    Stepper(Lf("Low fuel: %@ %%", "\(Int(store.vehicle.lowFuelPct))"), value: $store.vehicle.lowFuelPct, in: 5...30, step: 1)
                } header: { Label("Alert limits", systemImage: "exclamationmark.triangle.fill") }
                }
                }
                HStack(spacing: 10) {
                tile("gauge.with.dots.needle.67percent", "Driving events", Theme.pink) {
                Section {
                    Stepper(String(format: "Rapid acceleration: %.2f g", accelG), value: $accelG, in: 0.1...1.0, step: 0.01)
                    Stepper(String(format: "Hard braking: %.2f g", brakeG), value: $brakeG, in: 0.1...1.0, step: 0.01)
                    Stepper(String(format: "Sudden braking: %.2f g", suddenG), value: $suddenG, in: 0.2...1.2, step: 0.01)
                    Stepper(String(format: "Harsh cornering: %.2f g", cornerG), value: $cornerG, in: 0.1...1.0, step: 0.01)
                    Stepper(Lf("Long idle: %@ s", "\(Int(longIdle))"), value: $longIdle, in: 30...1800, step: 30)
                    Stepper(Lf("Over-rev above: %@ rpm", "\(Int(rpmLimit))"), value: $rpmLimit, in: 2000...9000, step: 250)
                } header: { Label("Driving-event thresholds", systemImage: "gauge.with.dots.needle.67percent") } footer: { Text("Defaults 0.22 g and 0.24 g follow published telematics calibration (about 7.8 and 8.5 km/h per second).") }
                }
                tile("network", "Web dashboard", Theme.cyan) {
                SyncSettingsSection()
                MqttSettingsSection()
                }
                tile("externaldrive.fill", "Backup & data", Theme.warn) {
                Section {
                    NavigationLink { BackupView() } label: { Label("Backup & Export", systemImage: "externaldrive.badge.checkmark") }
                } footer: { Text("Choose what to include, protect with a password, schedule automatic copies, keep several versions and merge or replace on restore.") }
                Section {
                    Button("Create backup") { makeBackup() }
                    Button("Restore from backup (iPhone or Android .carobd)") { restoring = true }
                    if !note.isEmpty { Text(note.loc).font(.footnote).foregroundColor(.secondary) }
                } header: { Label("Backup & restore", systemImage: "externaldrive.fill") } footer: { Text("The backup holds your vehicle, drives, fill-ups and service records (not the GPS tracks). To move your Android history: in the Android app use Settings → Backup, send the .carobd file to the iPhone (AirDrop, Files, WhatsApp, Drive), then tap Restore above and choose it.") }
                Section { 
                    Button("Clear alert log", role: .destructive) { clearAlerts = true }
                    Button("Delete all drives, fill-ups and service data", role: .destructive) { clearing = true }
                } header: { Label("Clear", systemImage: "trash.fill") }
                }
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
    }

    // Layout part: page
    func page<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        Form { c() }
        .scrollContentBackground(.hidden).background(Theme.bg.ignoresSafeArea())
        .keyboardDone()
        .navigationTitle(LocalizedStringKey(title)).navigationBarTitleDisplayMode(.inline)
        .onAppear {
            rated = String(format: "%g", store.vehicle.ratedKmpl)   // show the saved rated mileage when the page opens
            tank = String(format: "%g", store.vehicle.tankL); price = String(format: "%g", store.vehicle.fuelPrice)
            disp = String(format: "%g", store.vehicle.dispL); odo = String(format: "%.0f", Units.dist(store.vehicle.odoKm))
            corr = String(format: "%.2f", store.vehicle.fuelCorr)
            gtank = String(format: "%g", store.vehicle.gasTank); gprice = String(format: "%g", store.vehicle.gasPrice)
        }
        .sheet(item: $share) { ShareSheet(items: [$0.url]) }
        .fileImporter(isPresented: $restoring, allowedContentTypes: [.json, .zip, .data, .item]) { r in
            switch r {
            case .failure(let e): note = "Could not open the file: \(e.localizedDescription)"
            case .success(let u):
                let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
                guard let d = try? Data(contentsOf: u), !d.isEmpty else { note = "Could not read that file."; showNote = true; return }
                let head = [UInt8](d.prefix(16))
                if head.starts(with: [0x50, 0x4B]) || head.starts(with: Array("SQLite format 3".utf8)) {
                    switch AndroidImport.run(d) {
                    case .success(let res):
                        note = "Imported from the Android app: \(res.vehicles) vehicle(s), \(res.trips) drives, \(res.fuel) fill-ups, \(res.service) service records, \(res.codes) fault codes, \(res.docs) documents and \(res.hazards) hazards."
                    case .failure(let e): note = e.message
                    }
                } else {
                    let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
                    if let b = try? dec.decode(Backup.self, from: d) {
                        store.vehicle = b.vehicle; store.trips = b.trips; store.fuel = b.fuel; store.maint = b.maint; store.records = b.records
                        note = "Backup restored."
                    } else { note = "That file is not a backup from this app or the Android app." }
                }
            }
            showNote = true
        }
        .alert("Backup", isPresented: $showNote) { Button("OK", role: .cancel) {} } message: { Text(note.loc) }
        .confirmationDialog("Clear the alert log?", isPresented: $clearAlerts, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { AlertCenter.shared.clear(); note = "Alert log cleared"; showNote = true }
        }
        .confirmationDialog("Delete all drives, fill-ups and service data? This cannot be undone.", isPresented: $clearing, titleVisibility: .visible) {
            Button("Delete everything", role: .destructive) { store.trips = []; store.fuel = []; store.maint = []; store.records = []; store.dtcLog = []; note = "Data cleared." }
        }
    }

    // Layout part: unitMenu
    func unitMenu(_ title: String, _ icon: String, _ sel: Binding<String>, _ opts: [(String, String)]) -> some View {
        HStack {
            Label(LocalizedStringKey(title), systemImage: icon)
            Spacer()
            Picker("", selection: sel) { ForEach(opts, id: \.0) { Text(LocalizedStringKey($0.1)).tag($0.0) } }.pickerStyle(.menu)
        }
    }

    // Layout part: field
    func field(_ title: String, _ text: Binding<String>, _ apply: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(title.loc)
            Spacer()
            TextField("", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 110)
                .onChange(of: text.wrappedValue) { _, v in if let d = Double(v.replacingOccurrences(of: ",", with: ".")) { apply(d) } }
        }
    }

}

// MARK: - AboutContent: layout

extension AboutContent {

    // Layout part: body
    @ViewBuilder var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                CardBox {
                    Text("Dr. Vittu OBDII Pro for iPhone").font(.system(size: 20, weight: .bold)).foregroundColor(.white)
                    Text(version + " · by Dilip Kumar TD").font(.system(size: 13)).foregroundColor(Theme.dim)
                    Text("Do not operate the app while driving. Diagnostics are a guide only – confirm faults with a qualified mechanic.").font(.system(size: 12)).foregroundColor(Theme.dim)
                }
            }
    }

}

// MARK: - CalcView: layout

extension CalcView {

    // Layout part: body
    @ViewBuilder var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(0..<modes.count, id: \.self) { i in
                            Button { mode = i; defaults() } label: {
                                Text(modes[i].loc).font(.system(size: 13, weight: i == mode ? .bold : .regular)).foregroundColor(i == mode ? .white : Theme.dim)
                                    .padding(.horizontal, 14).padding(.vertical, 8)
                                    .background(i == mode ? Theme.acc.opacity(0.35) : Theme.card).clipShape(Capsule())
                            }
                        }
                    }
                }
                let ls = labels()
                ForEach(0..<ls.count, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ls[i]).font(.system(size: 13)).foregroundColor(Theme.dim)
                        TextField("0", text: $f[i]).keyboardType(.decimalPad).font(.system(size: 17)).foregroundColor(.white)
                            .padding(12).background(Color.white.opacity(0.06)).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                Button { calc() } label: {
                    Text("Calculate").font(.system(size: 16, weight: .bold)).frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(Theme.good).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 14))
                }
                ForEach(0..<res.count, id: \.self) { i in
                    CardBox {
                        Text(res[i].0).font(.system(size: 22, weight: .bold)).foregroundColor(.white)
                        Text(res[i].1.loc).font(.system(size: 13)).foregroundColor(Theme.dim)
                    }
                }
                Text("Defaults come from your car's logged economy, fuel price and tank size.").font(.system(size: 12)).foregroundColor(Theme.dim)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Calculator").navigationBarTitleDisplayMode(.inline)
        .keyboardDone()
        .onAppear { defaults() }
    }

}

// MARK: - HudView: layout

extension HudView {

    // Layout part: body
    @ViewBuilder var body: some View {
        let spd = obd.speed ?? (rec.loc.speedKmh)
        VStack(spacing: 10) {
            HStack {
                Text(now, style: .time).font(.system(size: 20, weight: .bold)).foregroundColor(.gray)
                Spacer()
                Text(obd.connected ? "OBD" : "Not connected").font(.system(size: 13)).foregroundColor(obd.connected ? Theme.good : Theme.warn)
            }
            Spacer(minLength: 0)
            Text(String(format: "%.0f", Units.speed(spd))).font(.system(size: 130, weight: .bold, design: .rounded)).foregroundColor(Theme.cyan).minimumScaleFactor(0.5).lineLimit(1)
            Text(Units.speedLabel).font(.system(size: 16)).foregroundColor(.gray)
            Spacer(minLength: 0)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 8) {
                ForEach(0..<cells.count, id: \.self) { i in
                    VStack(spacing: 2) {
                        Text(cells[i].1).font(.system(size: 22, weight: .bold)).foregroundColor(cells[i].2).lineLimit(1).minimumScaleFactor(0.6)
                        Text(cells[i].0).font(.system(size: 10)).foregroundColor(.gray)
                    }
                }
            }
            Text("tap: mirror for windscreen · long-press: exit\nSoftware developed by Dilip Kumar TD").font(.system(size: 11)).foregroundColor(Color(white: 0.35)).multilineTextAlignment(.center)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .scaleEffect(x: mirrored ? -1 : 1, y: 1)
        .contentShape(Rectangle())
        .onTapGesture { mirrored.toggle() }
        .onLongPressGesture { dismiss() }
        .navigationBarHidden(true).statusBarHidden(true)
        .onReceive(tick) { now = $0 }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = Prefs.keepScreenOn && obd.connected }
    }

}

// MARK: - ParkingView: layout

extension ParkingView {

    // Layout part: body
    @ViewBuilder var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let c = spot {
                    Map(initialPosition: .region(MKCoordinateRegion(center: c, latitudinalMeters: 400, longitudinalMeters: 400))) {
                        Marker("Car", coordinate: c).tint(.orange)
                    }.id("\(c.latitude),\(c.longitude)").frame(height: 220).clipShape(RoundedRectangle(cornerRadius: 16)).allowsHitTesting(false)
                    CardBox {
                        Text("Your car is parked here").font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                        if !address.isEmpty { Text(address).font(.system(size: 13)).foregroundColor(.white) }
                        Text(String(format: "%.5f, %.5f", c.latitude, c.longitude)).font(.system(size: 12)).foregroundColor(Theme.dim)
                        if let w = when { Text(w.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 12)).foregroundColor(Theme.dim) }
                    }
                    Button {
                        let it = MKMapItem(placemark: MKPlacemark(coordinate: c)); it.name = "My car"
                        it.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
                    } label: { big("Walk to my car", "figure.walk", Theme.acc) }
                    Button { ParkSpot.clear(); refresh() } label: { big("Clear", "xmark", Color.white.opacity(0.1)) }
                } else {
                    CardBox { Text("No parking spot saved yet.").foregroundColor(.white); Text("The app also saves it by itself when the OBD adapter disconnects after a drive.").font(.system(size: 12)).foregroundColor(Theme.dim) }
                }
                Button {
                    busy = true; msg = ""
                    one.get { l in
                        busy = false
                        if let l = l { ParkSpot.save(l.coordinate); refresh() } else { msg = "Location not available. Allow location access in Settings." }
                    }
                } label: { big(busy ? "Getting location…" : "Save my parking spot here", "mappin.and.ellipse", Theme.good) }.disabled(busy)
                if !msg.isEmpty { Text(msg.loc).font(.system(size: 12)).foregroundColor(Theme.warn) }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Parking").navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
    }

    // Layout part: big
    func big(_ t: String, _ icon: String, _ c: Color) -> some View {
        Label(t.loc, systemImage: icon).font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity).padding(.vertical, 13)
            .background(c).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 14))
    }

}

// MARK: - PermissionsView: layout

extension PermissionsView {

    // Layout part: body
    @ViewBuilder var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                ForEach(0..<rows.count, id: \.self) { i in
                    HStack(spacing: 12) {
                        Image(systemName: rows[i].0).foregroundColor(rows[i].3 ? Theme.good : Theme.warn).frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rows[i].1.loc).font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                            Text(rows[i].2.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
                        }
                        Spacer()
                        Image(systemName: rows[i].3 ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundColor(rows[i].3 ? Theme.good : Theme.warn)
                    }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                Button { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } label: {
                    Text("Open iPhone Settings").font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 14))
                }.padding(.top, 6)
                Text("Choose \"Always\" for Location to keep recording drives with the screen off.").font(.system(size: 12)).foregroundColor(Theme.dim).multilineTextAlignment(.center)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Permissions").navigationBarTitleDisplayMode(.inline)
        .onAppear { load() }
    }

}

// MARK: - LegalContent: layout

extension LegalContent {

    // Layout part: body
    @ViewBuilder var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(0..<secs.count, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(secs[i].0.uppercased().loc).font(.system(size: 13, weight: .bold)).foregroundColor(Theme.acc)
                        Text(secs[i].1.loc).font(.system(size: 14)).foregroundColor(.white)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
    }

}

// MARK: - HelpAboutView: layout

extension HelpAboutView {

    // Layout part: body
    @ViewBuilder var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                AboutContent()
                SectionTitle(text: "Help", icon: "questionmark.circle.fill")
                HelpContent()
                SectionTitle(text: "Privacy & legal", icon: "hand.raised.fill")
                LegalContent()
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Help & about").navigationBarTitleDisplayMode(.inline)
    }

}

// MARK: - ReportsView: layout

extension ReportsView {

    // Layout part: body
    @ViewBuilder var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Picker("", selection: $days) { ForEach(spans, id: \.0) { Text($0.1.loc).tag($0.0) } }.pickerStyle(.segmented)
                CardBox { Text(text).font(.system(size: 13, design: .monospaced)).foregroundColor(.white).frame(maxWidth: .infinity, alignment: .leading) }
                HStack(spacing: 10) {
                    ShareLink(item: text) { rbtn("Share text", "square.and.arrow.up", Theme.acc) }
                    Button { makePdf() } label: { rbtn("Share PDF", "doc.richtext", Theme.violet) }
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Reports").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $pdf) { ShareSheet(items: [$0.url]) }
    }

    // Layout part: rbtn
    func rbtn(_ t: String, _ i: String, _ c: Color) -> some View {
        Label(t.loc, systemImage: i).font(.system(size: 14, weight: .bold)).frame(maxWidth: .infinity).padding(.vertical, 12)
            .background(c).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 14))
    }

}

// MARK: - DrivingSettingsSections: layout

extension DrivingSettingsSections {

    // Layout part: pick
    func pick(_ title: String, _ sel: Binding<Double>, _ opts: [(Double, String)]) -> some View {
        Picker(LocalizedStringKey(title), selection: sel) {
            ForEach(opts, id: \.0) { Text($0.1).tag($0.0) }
        }
    }

    // Layout part: body
    @ViewBuilder var body: some View {
        Group {
            Section {
                Toggle("Auto-start trips with the engine", isOn: $autoTrip)
                Toggle("Record a trip from GPS without the adapter", isOn: $gpsTrips)
                    .onChange(of: gpsTrips) { _, _ in rec.applyGpsSetting() }
                pick("GPS start speed", $startSpeed, [(5, "5 km/h"), (8, "8 km/h"), (12, "12 km/h"), (15, "15 km/h"), (20, "20 km/h"), (30, "30 km/h")])
                pick("Sustained for", $startSecs, [(2, "2 s"), (3, "3 s"), (4, "4 s"), (5, "5 s"), (8, "8 s"), (10, "10 s")])
                pick("Restart cooldown", $cooldown, [(0, "Off"), (15, "15 s"), (30, "30 s"), (60, "1 min"), (120, "2 min")])
            } header: { Text("Auto-start") } footer: {
                Text("GPS trips begin when the speed stays at or above the start speed for the sustained time. Restart cooldown is a short wait after a trip ends before another can begin on its own.")
            }
            Section {
                pick("GPS trip ends after standing still", $endMin, [(1, "1 min"), (2, "2 min"), (3, "3 min"), (5, "5 min"), (10, "10 min"), (15, "15 min")])
                pick("Ignore stops in the first", $ignoreEarly, [(0, "Off"), (2, "2 min"), (5, "5 min"), (10, "10 min")])
                pick("Adapter trip ends after engine off", $offSecs, [(30, "30 s"), (60, "1 min"), (90, "90 s"), (180, "3 min"), (300, "5 min")])
                pick("Merge stops shorter than", $merge, [(0, "Off"), (1, "1 min"), (3, "3 min"), (5, "5 min"), (10, "10 min"), (15, "15 min")])
            } header: { Text("Auto-end") } footer: {
                Text("Stops shorter than the merge time (fuel stop, traffic light) continue the same trip. Ignore early stops keeps a trip alive during stops right after it begins.")
            }
            Section {
                pick("Minimum trip length", $minLen, [(0, "Off"), (1, "1 min"), (2, "2 min"), (5, "5 min"), (10, "10 min")])
                pick("Minimum trip distance", $minDist, [(0, "Off"), (0.1, "0.1 km"), (0.25, "0.25 km"), (0.5, "0.5 km"), (1, "1 km"), (2, "2 km"), (5, "5 km")])
            } header: { Text("Auto-delete short trips") } footer: {
                Text("Trips shorter than the duration or distance limit are discarded automatically when they end, including manual stops. Each limit works independently. Off by default.")
            }
        }
    }

}
