// ═══════════════════════════════════════════════════════════
// FILE: MoreView.swift
// WHAT: More tab: tools list, Settings hub (display & units, backup, MQTT), About.
// DEBUG: Add a new page link here.
// ═══════════════════════════════════════════════════════════

import SwiftUI
import UniformTypeIdentifiers

struct MoreView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var store: Store

    var body: some View {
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
                    ("signpost.right.and.left.fill", "Taught signs", Theme.cyan, AnyView(SignLibView())),
                    ("list.bullet.rectangle", "Drive log", Theme.acc, AnyView(DriveLogView()))])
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
                    ("steeringwheel", "Driving", Theme.cyan, AnyView(DrivingSettingsView())),
                    ("externaldrive.badge.checkmark", "Backup", Theme.violet, AnyView(BackupView())),
                    ("square.and.arrow.up.fill", "Export Data", Theme.cyan, AnyView(ExportDataView())),
                    ("lock.shield.fill", "Permissions", Theme.orange, AnyView(PermissionsView())),
                    ("questionmark.circle.fill", "Help", Theme.warn, AnyView(HelpView())),
                    ("hand.raised.fill", "Privacy & legal", Theme.good, AnyView(LegalView())),
                    ("info.circle.fill", "About", Theme.acc, AnyView(AboutView()))])
                Text("Dr. Vittu OBDII Pro\nSoftware developed by Dilip Kumar TD").font(.system(size: 12)).foregroundColor(Theme.dim)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 14)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("More").navigationBarTitleDisplayMode(.inline)
    }

    private func grid(_ items: [(String, String, Color, AnyView)]) -> some View {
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

    private func row3(_ a: (String, String, Color, AnyView), _ b: (String, String, Color, AnyView), _ c: (String, String, Color, AnyView)) -> some View {
        HStack(spacing: 10) {
            ForEach([a, b, c], id: \.1) { t in
                NavigationLink { t.3 } label: { TileLabel(icon: t.0, title: t.1, color: t.2) }
            }
        }
    }
}

struct Backup: Codable {
    var vehicle: Vehicle
    var trips: [Trip]
    var fuel: [FuelLog]
    var maint: [MaintItem]
    var records: [MaintRecord]
    var dtc: [DtcSeen]? = nil
    var tracks: [String: [TrackPoint]]? = nil
    var created: Date? = nil
}

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var rec: Recorder
    @State private var tank = ""
    @State private var price = ""
    @State private var disp = ""
    @State private var odo = ""
    @State private var gtank = ""
    @State private var gprice = ""
    @State private var corr = ""
    @State private var share: PDFItem?
    @State private var restoring = false
    @State private var clearing = false
    @State private var note = ""
    @State private var showNote = false
    @State private var autoCal = UserDefaults.standard.object(forKey: "autoCal") as? Bool ?? true
    @AppStorage("lightTheme") private var light = false
    @AppStorage("wakeWord") private var wake = true
    @AppStorage("speedSource") private var speedSource = "car"
    @AppStorage("speedCorrPct") private var speedCorr = 0.0
    @AppStorage("obdProtocol") private var proto = "0"
    @AppStorage("pollDelayMs") private var pollDelay = 0.0
    @AppStorage("autoTrip") private var autoTrip = true
    @AppStorage("gpsTrips") private var gpsTrips = false
    @AppStorage("tripMergeMin") private var mergeMin = 3.0
    @AppStorage("autoDtc") private var autoDtc = false
    @AppStorage("keepScreenOn") private var keepOn = false
    @AppStorage("autoConnect") private var autoConn = true
    @AppStorage("autoReconnect") private var autoRe = true
    @AppStorage("powerMode") private var powerMode = 1
    @AppStorage("alertNotify") private var alertNotify = true
    @AppStorage("voiceAlerts") private var voiceAlerts = true
    @AppStorage("chargeMinV") private var chMin = 13.2
    @AppStorage("chargeMaxV") private var chMax = 14.8
    @AppStorage("accelG") private var accelG = 0.22
    @AppStorage("brakeG") private var brakeG = 0.24
    @AppStorage("suddenG") private var suddenG = 0.40
    @AppStorage("cornerG") private var cornerG = 0.30
    @AppStorage("longIdleS") private var longIdle = 300.0
    @AppStorage("rpmLimit") private var rpmLimit = 4500.0
    @State private var clearAlerts = false
    @State private var unitTick = 0

    private let protos: [(String, String)] = [("0", "Auto"), ("6", "6 · CAN 11-bit 500k"), ("8", "8 · CAN 11-bit 250k"), ("7", "7 · CAN 29-bit 500k"), ("9", "9 · CAN 29-bit 250k"),
        ("5", "5 · KWP fast"), ("4", "4 · KWP 5-baud"), ("3", "3 · ISO 9141-2"), ("1", "1 · J1850 PWM"), ("2", "2 · J1850 VPW")]

    private func tile(_ icon: String, _ title: String, _ color: Color, @ViewBuilder _ c: @escaping () -> some View) -> some View {
        NavigationLink { page(title, c) } label: { TileLabel(icon: icon, title: title, color: color) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                tile("car.fill", "Vehicle", Theme.acc) {
                Section { 
                    TextField("Name", text: $store.vehicle.name)
                    field("Odometer (\(Units.distLabel))", $odo) { store.vehicle.odoKm = (Units.miles ? $0 / 0.621371 : $0) }
                    field("Tank size (litres)", $tank) { store.vehicle.tankL = $0 }
                    field("Engine size (litres)", $disp) { store.vehicle.dispL = $0 }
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
                tile("point.topleft.down.curvedto.point.bottomright.up", "Trip logging", Theme.good) {
                Section { 
                    Toggle("Auto start/stop trips with the engine", isOn: $autoTrip)
                } header: { Label("Trip logging", systemImage: "road.lanes") }
                Section {
                    Toggle("Record a trip from GPS when the adapter is not connected (moving 8 km/h or more)", isOn: $gpsTrips)
                        .onChange(of: gpsTrips) { _, _ in rec.applyGpsSetting() }
                    Text("Keeps GPS on while no adapter is connected, so it uses more battery. Off = zero power when the adapter is away.").font(.system(size: 12)).foregroundColor(Theme.dim)
                    Stepper(Lf("Merge stops shorter than %@ min", "\(Int(mergeMin))"), value: $mergeMin, in: 0...60, step: 1)
                } header: { Label("Automatic trip logging", systemImage: "location.fill") } footer: { Text("Like the Android app, a trip is recorded when the OBD adapter is connected and the engine runs; it is saved 90 s after the engine stops or 20 s after the adapter stops answering. Stops shorter than the merge time (fuel stop, traffic light) continue the same trip. GPS-only trips are off unless switched on here.") }
                }
                tile("bell.badge.fill", "Alerts & voice", Theme.bad) {
                Section {
                    Toggle("Show alert notifications (overheat, charging, low fuel, check-engine…)", isOn: $alertNotify)
                    Toggle("Voice alerts (text-to-speech)", isOn: $voiceAlerts)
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
                MqttSettingsSection()
                }
                tile("externaldrive.fill", "Backup & data", Theme.warn) {
                Section {
                    NavigationLink { BackupView() } label: { Label("Advanced backup", systemImage: "externaldrive.badge.checkmark") }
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
                HStack(spacing: 10) {
                    NavigationLink { AboutView() } label: { TileLabel(icon: "info.circle.fill", title: "About", color: Theme.acc) }
                    Color.clear.frame(maxWidth: .infinity)
                    Color.clear.frame(maxWidth: .infinity)
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
    }

    private func page<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        Form { c() }
        .scrollContentBackground(.hidden).background(Theme.bg.ignoresSafeArea())
        .keyboardDone()
        .navigationTitle(LocalizedStringKey(title)).navigationBarTitleDisplayMode(.inline)
        .onAppear {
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

    private func prefBinding(_ key: String, _ cur: String) -> Binding<String> {
        Binding(get: { _ = unitTick; return UserDefaults.standard.string(forKey: key) ?? cur }, set: { UserDefaults.standard.set($0, forKey: key); unitTick += 1 })
    }

    private func unitMenu(_ title: String, _ icon: String, _ sel: Binding<String>, _ opts: [(String, String)]) -> some View {
        HStack {
            Label(LocalizedStringKey(title), systemImage: icon)
            Spacer()
            Picker("", selection: sel) { ForEach(opts, id: \.0) { Text(LocalizedStringKey($0.1)).tag($0.0) } }.pickerStyle(.menu)
        }
    }

    private func makeBackup() {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = .prettyPrinted
        let b = Backup(vehicle: store.vehicle, trips: store.trips, fuel: store.fuel, maint: store.maint, records: store.records)
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("DrVittuOBD_backup_\(Date().text("yyyyMMdd_HHmm")).carobd")
        if let d = try? enc.encode(b), (try? d.write(to: u)) != nil { share = PDFItem(url: u) }
    }

    private func field(_ title: String, _ text: Binding<String>, _ apply: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(title.loc)
            Spacer()
            TextField("", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 110)
                .onChange(of: text.wrappedValue) { _, v in if let d = Double(v.replacingOccurrences(of: ",", with: ".")) { apply(d) } }
        }
    }
}

struct AboutView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                CardBox {
                    Text("Dr. Vittu OBDII Pro for iPhone").font(.system(size: 20, weight: .bold)).foregroundColor(.white)
                    Text("Version 1.1 · by Dilip Kumar TD").font(.system(size: 13)).foregroundColor(Theme.dim)
                }
                CardBox {
                    Text("Adapters").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                    Text("iPhone supports Bluetooth LE and WiFi ELM327 adapters. Classic Bluetooth adapters (the cheap blue ones) cannot be used on iOS because Apple does not allow it.").font(.system(size: 13)).foregroundColor(Theme.dim)
                }
                CardBox {
                    Text("Drive recording").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                    Text("Allow location access (choose \"Always\" to keep recording with the screen off). Drives start automatically above the start speed in Settings and end after the set time standing still.").font(.system(size: 13)).foregroundColor(Theme.dim)
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("About").navigationBarTitleDisplayMode(.inline)
    }
}

// ═══════════════════════════════════════════════════════════
// FILE PART: pages that exist in the Android app and were missing here:
//   Calculator · HUD · Parking · Permissions · Reports · Privacy & legal
// DEBUG: each page is a small self-contained view below; the menu entries are in MoreView ("Garage & tools").
// ═══════════════════════════════════════════════════════════

import CoreLocation
import MapKit
import AVFoundation
import Speech
import UserNotifications
import CoreBluetooth

// MARK: Calculator

struct CalcView: View {
    @EnvironmentObject var store: Store
    @State private var mode = 0
    @State private var f: [String] = ["100", "", "", ""]
    @State private var res: [(String, String)] = []
    private let modes = ["Trip cost", "Distance", "Consumption", "Required fuel"]

    private var econ: Double { store.avgEconomy() ?? 15 }   // km per litre
    private var cur: String { store.vehicle.currency }

    private func labels() -> [String] {
        let d = Units.distLabel
        switch mode {
        case 0: return ["Distance (\(d))", "Economy (\(d)/L)", "Fuel price (\(cur)/L)"]
        case 1: return ["Fuel (L)", "Economy (\(d)/L)"]
        case 2: return ["Distance (\(d))", "Fuel used (L)"]
        default: return ["Distance (\(d))", "Economy (\(d)/L)", "Fuel in tank now (L)", "Fuel price (\(cur)/L)"]
        }
    }

    private func defaults() {
        let e = String(format: "%.2f", Units.dist(econ))
        switch mode {
        case 0: f = ["100", e, String(format: "%.2f", store.vehicle.fuelPrice), ""]
        case 1: f = [String(format: "%.1f", store.vehicle.tankL), e, "", ""]
        case 2: f = ["100", String(format: "%.2f", 100 / econ), "", ""]
        default: f = ["100", e, "0", String(format: "%.2f", store.vehicle.fuelPrice)]
        }
        res = []
    }

    private func calc() {
        let x = f.map { Double($0.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        let d = Units.distLabel
        func km(_ v: Double) -> Double { Units.miles ? v / 0.621371 : v }
        res = []
        switch mode {
        case 0 where x[1] > 0:
            let fuel = x[0] / x[1]
            res = [(String(format: "%@%.2f", cur, fuel * x[2]), "Total trip cost"), (String(format: "%.2f L", fuel), "Fuel needed"),
                   (String(format: "%@%.2f / %@", cur, fuel * x[2] / max(x[0], 0.0001), d), "Cost per \(d)")]
        case 1 where x[0] > 0:
            res = [(String(format: "%.0f %@", x[0] * x[1], d), "Distance you can drive")]
        case 2 where x[0] > 0 && x[1] > 0:
            res = [(String(format: "%.2f %@/L", x[0] / x[1], d), "Economy"),
                   (String(format: "%.2f L / %@", x[1] / (x[0] / (Units.miles ? 62.1371 : 100)), Units.miles ? "100 mi" : "100 km"), "Consumption")]
        case 3 where x[1] > 0:
            let need = x[0] / x[1], add = max(0, need - x[2])
            res = [(String(format: "%.2f L", need), "Fuel required"), (String(format: "%.2f L", add), "To add"),
                   (String(format: "%@%.2f", cur, add * x[3]), "Estimated cost to add")]
        default: break
        }
        _ = km(0)
    }

    var body: some View {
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

// MARK: HUD

struct HudView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var rec: Recorder
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var mirrored = false
    @State private var now = Date()
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private func v(_ pid: UInt8, _ fmt: String = "%.0f") -> String { obd.values[pid].map { String(format: fmt, $0) } ?? "--" }

    private var cells: [(String, String, Color)] {
        let range = obd.rangeKm(store: store).map { Units.distText($0, 0) } ?? "--"
        let eco = store.avgEconomy().map { Units.econText($0) } ?? "--"
        let head = rec.loc.last.flatMap { $0.course >= 0 ? String(format: "%.0f°", $0.course) : nil } ?? "--"
        return [("RPM", v(0x0C), Color(red: 1, green: 0.69, blue: 0.13)), ("THROTTLE", v(0x11) + (obd.values[0x11] != nil ? "%" : ""), Theme.cyan),
                ("COOLANT", obd.values[0x05].map { String(format: "%.0f%@", Units.temp($0), Units.tempLabel) } ?? "--", Theme.orange),
                ("FUEL", v(0x2F) + (obd.values[0x2F] != nil ? "%" : ""), Theme.good), ("BATTERY", obd.batteryV.map { String(format: "%.1f V", $0) } ?? "--", .yellow),
                ("LOAD", v(0x04) + (obd.values[0x04] != nil ? "%" : ""), Theme.pink), ("RANGE", range, Theme.cyan), ("ECONOMY", eco, Theme.good), ("HEADING", head, Theme.cyan)]
    }

    var body: some View {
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

// MARK: Parking

enum ParkSpot {
    static var coord: CLLocationCoordinate2D? {
        let d = UserDefaults.standard
        guard d.object(forKey: "parkLat") != nil else { return nil }
        return CLLocationCoordinate2D(latitude: d.double(forKey: "parkLat"), longitude: d.double(forKey: "parkLon"))
    }
    static var date: Date? { UserDefaults.standard.object(forKey: "parkAt") as? Date }
    static func save(_ c: CLLocationCoordinate2D, auto: Bool = false) {
        let d = UserDefaults.standard
        d.set(c.latitude, forKey: "parkLat"); d.set(c.longitude, forKey: "parkLon"); d.set(Date(), forKey: "parkAt"); d.set(auto, forKey: "parkAuto")
    }
    static func clear() { let d = UserDefaults.standard; ["parkLat", "parkLon", "parkAt", "parkAuto"].forEach { d.removeObject(forKey: $0) } }
}

struct ParkingView: View {
    @State private var spot = ParkSpot.coord
    @State private var when = ParkSpot.date
    @State private var address = ""
    @State private var busy = false
    @State private var msg = ""
    private let one = OneShotLocation()

    private func refresh() {
        spot = ParkSpot.coord; when = ParkSpot.date; address = ""
        if let c = spot {
            CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: c.latitude, longitude: c.longitude)) { p, _ in
                let m = p?.first
                address = [m?.name, m?.locality].compactMap { $0 }.joined(separator: ", ")
            }
        }
    }

    var body: some View {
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

    private func big(_ t: String, _ icon: String, _ c: Color) -> some View {
        Label(t.loc, systemImage: icon).font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity).padding(.vertical, 13)
            .background(c).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: Permissions

struct PermissionsView: View {
    @State private var rows: [(String, String, String, Bool)] = []

    private func load() {
        var r: [(String, String, String, Bool)] = []
        let loc = CLLocationManager().authorizationStatus
        r.append(("location.fill", "Location", loc == .authorizedAlways ? "Always" : loc == .authorizedWhenInUse ? "While using" : loc == .notDetermined ? "Not asked yet" : "Off", loc == .authorizedAlways || loc == .authorizedWhenInUse))
        let bt = CBManager.authorization
        r.append(("dot.radiowaves.left.and.right", "Bluetooth", bt == .allowedAlways ? "Allowed" : bt == .notDetermined ? "Not asked yet" : "Off", bt == .allowedAlways))
        let cam = AVCaptureDevice.authorizationStatus(for: .video)
        r.append(("camera.fill", "Camera", cam == .authorized ? "Allowed" : cam == .notDetermined ? "Not asked yet" : "Off", cam == .authorized))
        let mic = AVAudioApplication.shared.recordPermission
        r.append(("mic.fill", "Microphone", mic == .granted ? "Allowed" : mic == .undetermined ? "Not asked yet" : "Off", mic == .granted))
        let sp = SFSpeechRecognizer.authorizationStatus()
        r.append(("waveform", "Speech recognition", sp == .authorized ? "Allowed" : sp == .notDetermined ? "Not asked yet" : "Off", sp == .authorized))
        rows = r
        UNUserNotificationCenter.current().getNotificationSettings { s in
            DispatchQueue.main.async {
                let ok = s.authorizationStatus == .authorized || s.authorizationStatus == .provisional
                rows.append(("bell.fill", "Notifications", ok ? "Allowed" : s.authorizationStatus == .notDetermined ? "Not asked yet" : "Off", ok))
            }
        }
    }

    var body: some View {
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

// MARK: Privacy & legal

struct LegalView: View {
    private let secs: [(String, String)] = [
        ("Your data", "All trips, fill-ups, service records, documents and photos stay on your iPhone. The developer collects nothing, shows no ads and sells no data. Backups and the web dashboard (MQTT) only go to a place you choose."),
        ("Location", "Your precise location is used for trip routes, speed, road speed-limit announcements and fuel-station positions. It is only active while the OBD adapter is connected or while you record a GPS drive."),
        ("Bluetooth / Wi-Fi", "Used only to find and talk to your OBD adapter."),
        ("Camera and microphone (optional)", "Drive vision reads road signs and traffic lights on the phone only. Pictures are not saved or sent. The microphone is used for voice commands such as \"report pothole\"."),
        ("Internet", "Map tiles and road data are fetched from OpenStreetMap / Overpass using your coordinates. Nothing else leaves the phone unless you turn on MQTT or a backup."),
        ("Safety", "Do not use the app while driving. Warnings and diagnostics are a guide only and not a safety system. A reading can be wrong; check the car with a qualified mechanic."),
        ("Contact", "Dr. Vittu OBDII Pro · software developed by Dilip Kumar TD")
    ]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(0..<secs.count, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(secs[i].0.uppercased().loc).font(.system(size: 13, weight: .bold)).foregroundColor(Theme.acc)
                        Text(secs[i].1.loc).font(.system(size: 14)).foregroundColor(.white)
                    }
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Privacy & legal").navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Reports

struct ReportsView: View {
    @EnvironmentObject var store: Store
    @State private var days = 30
    @State private var pdf: ShareFile?
    private let spans = [(7, "7 days"), (30, "30 days"), (90, "90 days"), (365, "1 year")]

    private var from: Date { Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date() }

    private var text: String {
        let v = store.vehicle, cur = v.currency
        let ts = store.trips.filter { $0.start >= from }
        let fl = store.fuel.filter { $0.date >= from && $0.gas != true }
        let sv = store.records.filter { $0.date >= from }
        let km = ts.reduce(0) { $0 + $1.distanceKm }, fuelT = ts.reduce(0) { $0 + $1.fuelL }
        let spend = fl.reduce(0) { $0 + $1.cost }, litres = fl.reduce(0) { $0 + $1.litres }
        let svc = sv.reduce(0) { $0 + $1.cost }
        var s = "Dr. Vittu OBDII Pro – report\n\(v.name) · last \(days) days\n\n"
        s += "DRIVES\nTrips: \(ts.count)\nDistance: \(Units.distText(km))\n"
        if fuelT > 0.5, km > 1 { s += "Fuel used (OBD): " + String(format: "%.1f L · ", fuelT) + Units.econText(km / fuelT) + "\n" }
        s += "Longest trip: " + Units.distText(ts.map { $0.distanceKm }.max() ?? 0) + "\n"
        let sc = ts.compactMap { $0.score }
        if !sc.isEmpty { s += "Average drive score: \(sc.reduce(0, +) / sc.count)\n" }
        s += "\nFUEL\nFill-ups: \(fl.count)\nFuel bought: " + String(format: "%.1f L", litres) + "\nSpent: " + String(format: "%@%.0f", cur, spend) + "\n"
        if litres > 0 { s += "Average price: " + String(format: "%@%.2f / L", cur, spend / litres) + "\n" }
        if km > 1 { s += "Fuel cost per " + Units.distLabel + ": " + String(format: "%@%.2f", cur, spend / Units.dist(km)) + "\n" }
        s += "\nSERVICE\nRecords: \(sv.count)\nSpent: " + String(format: "%@%.0f", cur, svc) + "\n"
        for r in sv.sorted(by: { $0.date > $1.date }).prefix(15) { s += "• \(r.date.formatted(date: .abbreviated, time: .omitted)) \(r.name) \(String(format: "%@%.0f", cur, r.cost))\n" }
        s += "\nTOTAL RUNNING COST: " + String(format: "%@%.0f", cur, spend + svc) + "\n\nSoftware developed by Dilip Kumar TD"
        return s
    }

    private func makePdf() {
        let r = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        let data = r.pdfData { ctx in
            ctx.beginPage()
            let para = NSMutableParagraphStyle(); para.lineSpacing = 3
            (text as NSString).draw(in: CGRect(x: 40, y: 40, width: 515, height: 760), withAttributes: [.font: UIFont.systemFont(ofSize: 12), .paragraphStyle: para])
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DrVittu-report.pdf")
        try? data.write(to: url)
        pdf = ShareFile(url: url)
    }

    var body: some View {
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

    private func rbtn(_ t: String, _ i: String, _ c: Color) -> some View {
        Label(t.loc, systemImage: i).font(.system(size: 14, weight: .bold)).frame(maxWidth: .infinity).padding(.vertical, 12)
            .background(c).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct ShareFile: Identifiable { let id = UUID(); let url: URL }

// MARK: - Driving settings (automatic start / end of trips, short-trip clean-up)

struct DrivingSettingsView: View {
    @EnvironmentObject var rec: Recorder
    @AppStorage("autoTrip") private var autoTrip = true
    @AppStorage("gpsTrips") private var gpsTrips = false
    @AppStorage("drvStartSpeed") private var startSpeed = 8.0
    @AppStorage("drvStartSecs") private var startSecs = 4.0
    @AppStorage("drvCooldownS") private var cooldown = 15.0
    @AppStorage("drvEndMin") private var endMin = 3.0
    @AppStorage("drvIgnoreEarlyMin") private var ignoreEarly = 0.0
    @AppStorage("drvOffSecs") private var offSecs = 90.0
    @AppStorage("tripMergeMin") private var merge = 3.0
    @AppStorage("drvMinLenMin") private var minLen = 0.0
    @AppStorage("drvMinDistKm") private var minDist = 0.0

    private func pick(_ title: String, _ sel: Binding<Double>, _ opts: [(Double, String)]) -> some View {
        Picker(LocalizedStringKey(title), selection: sel) {
            ForEach(opts, id: \.0) { Text($0.1).tag($0.0) }
        }
    }

    var body: some View {
        Form {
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
        .scrollContentBackground(.hidden)
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Driving").navigationBarTitleDisplayMode(.inline)
    }
}
