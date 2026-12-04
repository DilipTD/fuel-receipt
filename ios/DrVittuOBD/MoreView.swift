import SwiftUI
import UniformTypeIdentifiers

struct MoreView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var store: Store

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                SectionTitle(text: "Car", icon: "car.fill")
                row3(
                    ("chart.xyaxis.line", "Live data", Theme.acc, AnyView(LiveView())),
                    ("gauge.with.dots.needle.67percent", "Drive mode", Theme.cyan, AnyView(DriveModeView())),
                    ("waveform.path.ecg", "Diagnose", Theme.pink, AnyView(DiagView())))
                row3(
                    ("shield.fill", "Car health", Theme.good, AnyView(HealthView())),
                    ("wrench.and.screwdriver.fill", "Service", Theme.warn, AnyView(MaintView())),
                    ("fuelpump.fill", "Fill-ups", Theme.orange, AnyView(FuelView())))
                row3(
                    ("signpost.right.fill", "Road assistant", Theme.good, AnyView(RoadView())),
                    ("point.topleft.down.curvedto.point.bottomright.up", "Drives", Theme.cyan, AnyView(TripsView())),
                    ("gearshape.fill", "Settings", Theme.violet, AnyView(SettingsView())))
                SectionTitle(text: "AI & analysis", icon: "brain.head.profile")
                row3(
                    ("brain.head.profile", "AI diagnosis", Theme.violet, AnyView(AiDiagnosisView())),
                    ("battery.100.bolt", "Battery AI", Theme.good, AnyView(BatteryView())),
                    ("leaf.fill", "Emission test", Theme.good, AnyView(EmissionView())))
                row3(
                    ("gauge.open.with.lines.needle.33percent", "Smart gauges", Theme.cyan, AnyView(SmartGaugesView())),
                    ("flag.checkered", "Performance", Theme.pink, AnyView(PerformanceView())),
                    ("bell.badge.fill", "Alerts", Theme.bad, AnyView(AlertsView())))
                row3(
                    ("bolt.car.fill", "Alternator", Theme.warn, AnyView(ChargingView())),
                    ("list.bullet.rectangle", "Drive log", Theme.acc, AnyView(DriveLogView())),
                    ("signpost.right.and.left.fill", "Taught signs", Theme.cyan, AnyView(SignLibView())))
                SectionTitle(text: "Garage & tools", icon: "car.2.fill")
                row3(
                    ("car.2.fill", "Garage", Theme.acc, AnyView(GarageView())),
                    ("doc.text.fill", "Documents", Theme.violet, AnyView(DocsView())),
                    ("map.fill", "Map review", Theme.good, AnyView(MapReviewView())))
                row3(
                    ("tablecells", "OBD data", Theme.cyan, AnyView(ObdDataView())),
                    ("terminal.fill", "Terminal", Theme.dim, AnyView(TerminalView())),
                    ("camera.viewfinder", "Drive vision", Theme.cyan, AnyView(DriveVisionView())))
                row3(
                    ("questionmark.circle.fill", "Help", Theme.warn, AnyView(HelpView())),
                    ("info.circle.fill", "About", Theme.acc, AnyView(AboutView())),
                    ("square.and.arrow.down.fill", "Import fuel CSV", Theme.orange, AnyView(FuelView())))
                Text("Dr. Vittu OBDII Pro\nSoftware developed by Dilip Kumar TD").font(.system(size: 12)).foregroundColor(Theme.dim)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 14)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("More").navigationBarTitleDisplayMode(.inline)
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
}

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @State private var tank = ""
    @State private var price = ""
    @State private var disp = ""
    @State private var odo = ""
    @State private var corr = ""
    @State private var share: PDFItem?
    @State private var restoring = false
    @State private var clearing = false
    @State private var note = ""
    @State private var showNote = false
    @State private var autoCal = UserDefaults.standard.object(forKey: "autoCal") as? Bool ?? true
    @AppStorage("lightTheme") private var light = false
    @AppStorage("wakeWord") private var wake = false

    var body: some View {
        Form {
            Section("Vehicle") {
                TextField("Name", text: $store.vehicle.name)
                field("Odometer (\(Units.distLabel))", $odo) { store.vehicle.odoKm = (Units.miles ? $0 / 0.621371 : $0) }
                field("Tank size (litres)", $tank) { store.vehicle.tankL = $0 }
                field("Engine size (litres)", $disp) { store.vehicle.dispL = $0 }
                Toggle("Diesel engine", isOn: $store.vehicle.diesel)
            }
            Section {
                Toggle("Light appearance", isOn: $light)
                Toggle("Hands-free “Hi Vittu” in Drive mode", isOn: $wake)
            } header: { Text("Appearance & voice") } footer: { Text("Language follows the iPhone setting (Settings → Dr. Vittu OBD → Language): English or Hindi. “Hi Vittu” listens only while Drive mode or Drive vision is open on screen – iOS does not allow always-on listening.") }
            Section("Units") {
                Toggle("Miles, °F instead of km, °C", isOn: $store.vehicle.miles)
                field("Fuel price per litre", $price) { store.vehicle.fuelPrice = $0 }
                TextField("Currency symbol", text: $store.vehicle.currency)
            }
            Section {
                field("Fuel correction ×", $corr) { if $0 > 0.3 && $0 < 3 { store.vehicle.fuelCorr = $0 } }
                Toggle("Learn it automatically from full-tank fill-ups", isOn: $autoCal).onChange(of: autoCal) { UserDefaults.standard.set($0, forKey: "autoCal") }
            } header: { Text("Corrections") } footer: { Text("Multiplies the fuel the app estimates, so trip economy matches the pump. 1.00 = no correction.") }
            Section("Alert limits") {
                Stepper("Speed alert: \(Int(Units.speed(Double(store.vehicle.speedAlert)))) \(Units.speedLabel)", value: $store.vehicle.speedAlert, in: 40...250, step: 5)
                Stepper("Coolant warning: \(Int(Units.temp(store.vehicle.coolantMax))) \(Units.tempLabel)", value: $store.vehicle.coolantMax, in: 90...125, step: 1)
                Stepper("Low fuel: \(Int(store.vehicle.lowFuelPct)) %", value: $store.vehicle.lowFuelPct, in: 5...30, step: 1)
            }
            Section("Automatic trip logging") {
                Stepper("Start above \(Int(Units.speed(store.vehicle.autoStartKmh))) \(Units.speedLabel)", value: $store.vehicle.autoStartKmh, in: 3...30, step: 1)
                Stepper("End after \(Int(store.vehicle.autoEndMin)) min standing still", value: $store.vehicle.autoEndMin, in: 1...15, step: 1)
            }
            Section("WiFi adapter address") {
                TextField("Address", text: $store.vehicle.wifiHost).autocorrectionDisabled().keyboardType(.numbersAndPunctuation)
                Stepper("Port: \(store.vehicle.wifiPort)", value: $store.vehicle.wifiPort, in: 1...65535)
            }
            MqttSettingsSection()
            Section {
                Button("Create backup") { makeBackup() }
                Button("Restore from backup (iPhone or Android .carobd)") { restoring = true }
                if !note.isEmpty { Text(note).font(.footnote).foregroundColor(.secondary) }
            } header: { Text("Backup & restore") } footer: { Text("The backup holds your vehicle, drives, fill-ups and service records (not the GPS tracks). To move your Android history: in the Android app use Settings → Backup, send the .carobd file to the iPhone (AirDrop, Files, WhatsApp, Drive), then tap Restore above and choose it.") }
            Section("Clear") {
                Button("Delete all drives, fill-ups and service data", role: .destructive) { clearing = true }
            }
        }
        .scrollContentBackground(.hidden).background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            tank = String(format: "%g", store.vehicle.tankL); price = String(format: "%g", store.vehicle.fuelPrice)
            disp = String(format: "%g", store.vehicle.dispL); odo = String(format: "%.0f", Units.dist(store.vehicle.odoKm))
            corr = String(format: "%.2f", store.vehicle.fuelCorr)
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
        .alert("Backup", isPresented: $showNote) { Button("OK", role: .cancel) {} } message: { Text(note) }
        .confirmationDialog("Delete all drives, fill-ups and service data? This cannot be undone.", isPresented: $clearing, titleVisibility: .visible) {
            Button("Delete everything", role: .destructive) { store.trips = []; store.fuel = []; store.maint = []; store.records = []; store.dtcLog = []; note = "Data cleared." }
        }
    }

    private func makeBackup() {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = .prettyPrinted
        let b = Backup(vehicle: store.vehicle, trips: store.trips, fuel: store.fuel, maint: store.maint, records: store.records)
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("DrVittuOBD_backup_\(Date().text("yyyyMMdd_HHmm")).json")
        if let d = try? enc.encode(b), (try? d.write(to: u)) != nil { share = PDFItem(url: u) }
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
