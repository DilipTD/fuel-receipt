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
    @State var tank = ""
    @State var rated = ""   // text of the "Rated mileage" box
    @State var price = ""
    @State var disp = ""
    @State var odo = ""
    @State var gtank = ""
    @State var gprice = ""
    @State var corr = ""
    @State var share: PDFItem?
    @State var restoring = false
    @State var clearing = false
    @State var note = ""
    @State var showNote = false
    @State var autoCal = UserDefaults.standard.object(forKey: "autoCal") as? Bool ?? true
    @AppStorage("lightTheme") var light = false
    @AppStorage("wakeWord") var wake = true
    @AppStorage("speedSource") var speedSource = "car"
    @AppStorage("speedCorrPct") var speedCorr = 0.0
    @AppStorage("obdProtocol") var proto = "0"
    @AppStorage("pollDelayMs") var pollDelay = 0.0
    @AppStorage("autoTrip") var autoTrip = true
    @AppStorage("gpsTrips") var gpsTrips = false
    @AppStorage("autoDtc") var autoDtc = true   // default must match Prefs.autoDtc
    @AppStorage("keepScreenOn") var keepOn = true   // default must match Prefs.keepScreenOn
    @AppStorage("autoConnect") var autoConn = true
    @AppStorage("bgLog") var bgLog = true   // background logging switch
    @AppStorage("autoReconnect") var autoRe = true
    @AppStorage("powerMode") var powerMode = 1
    @AppStorage("alertNotify") var alertNotify = true
    @AppStorage("voiceAlerts") var voiceAlerts = true
    @AppStorage("chargeMinV") var chMin = 13.2
    @AppStorage("chargeMaxV") var chMax = 14.8
    @AppStorage("accelG") var accelG = 0.22
    @AppStorage("brakeG") var brakeG = 0.24
    @AppStorage("suddenG") var suddenG = 0.40
    @AppStorage("cornerG") var cornerG = 0.30
    @AppStorage("longIdleS") var longIdle = 300.0
    @AppStorage("rpmLimit") var rpmLimit = 4500.0
    @State var clearAlerts = false
    @State var unitTick = 0
    @AppStorage("voiceGender") var voiceGender = "any"      // spoken voice: any / female / male
    @AppStorage("voiceAccent") var voiceAccent = "auto"     // English accent: auto / en-GB / en-US / en-IN
    @State var voiceTest = ""   // result line of the "Test voice alert" button

    let protos: [(String, String)] = [("0", "Auto"), ("6", "6 · CAN 11-bit 500k"), ("8", "8 · CAN 11-bit 250k"), ("7", "7 · CAN 29-bit 500k"), ("9", "9 · CAN 29-bit 250k"),
        ("5", "5 · KWP fast"), ("4", "4 · KWP 5-baud"), ("3", "3 · ISO 9141-2"), ("1", "1 · J1850 PWM"), ("2", "2 · J1850 VPW")]

    func prefBinding(_ key: String, _ cur: String) -> Binding<String> {
        Binding(get: { _ = unitTick; return UserDefaults.standard.string(forKey: key) ?? cur }, set: { UserDefaults.standard.set($0, forKey: key); unitTick += 1 })
    }

    func makeBackup() {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = .prettyPrinted
        let b = Backup(vehicle: store.vehicle, trips: store.trips, fuel: store.fuel, maint: store.maint, records: store.records)
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("DrVittuOBD_backup_\(Date().text("yyyyMMdd_HHmm")).carobd")
        if let d = try? enc.encode(b), (try? d.write(to: u)) != nil { share = PDFItem(url: u) }
    }

}

struct AboutContent: View {
    var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
        return "Version \(v) (build \(b))"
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
    @State var mode = 0
    @State var f: [String] = ["100", "", "", ""]
    @State var res: [(String, String)] = []
    let modes = ["Trip cost", "Distance", "Consumption", "Required fuel"]

    var econ: Double { store.avgEconomy() ?? store.vehicle.ratedKmpl }   // km per litre; no history yet -> the rated mileage saved in Garage
    var cur: String { store.vehicle.currency }

    func labels() -> [String] {
        let d = Units.distLabel
        switch mode {
        case 0: return ["Distance (\(d))", "Economy (\(d)/L)", "Fuel price (\(cur)/L)"]
        case 1: return ["Fuel (L)", "Economy (\(d)/L)"]
        case 2: return ["Distance (\(d))", "Fuel used (L)"]
        default: return ["Distance (\(d))", "Economy (\(d)/L)", "Fuel in tank now (L)", "Fuel price (\(cur)/L)"]
        }
    }

    func defaults() {
        let e = String(format: "%.2f", Units.dist(econ))
        switch mode {
        case 0: f = ["100", e, String(format: "%.2f", store.vehicle.fuelPrice), ""]
        case 1: f = [String(format: "%.1f", store.vehicle.tankL), e, "", ""]
        case 2: f = ["100", String(format: "%.2f", 100 / econ), "", ""]
        default: f = ["100", e, "0", String(format: "%.2f", store.vehicle.fuelPrice)]
        }
        res = []
    }

    func calc() {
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

}

// MARK: HUD

struct HudView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var rec: Recorder
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State var mirrored = false
    @State var now = Date()
    let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    func v(_ pid: UInt8, _ fmt: String = "%.0f") -> String { obd.values[pid].map { String(format: fmt, $0) } ?? "--" }

    var cells: [(String, String, Color)] {
        let range = obd.rangeKm(store: store).map { Units.distText($0, 0) } ?? "--"
        let eco = store.avgEconomy().map { Units.econText($0) } ?? "--"
        let head = rec.loc.last.flatMap { $0.course >= 0 ? String(format: "%.0f°", $0.course) : nil } ?? "--"
        return [("RPM", v(0x0C), Color(red: 1, green: 0.69, blue: 0.13)), ("THROTTLE", v(0x11) + (obd.values[0x11] != nil ? "%" : ""), Theme.cyan),
                ("COOLANT", obd.values[0x05].map { String(format: "%.0f%@", Units.temp($0), Units.tempLabel) } ?? "--", Theme.orange),
                ("FUEL", obd.fuelLevel.map { String(format: "%.0f%%", $0) } ?? "--", Theme.good), ("BATTERY", obd.batteryV.map { String(format: "%.1f V", $0) } ?? "--", .yellow),
                ("LOAD", v(0x04) + (obd.values[0x04] != nil ? "%" : ""), Theme.pink), ("RANGE", range, Theme.cyan), ("ECONOMY", eco, Theme.good), ("HEADING", head, Theme.cyan)]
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
    @State var spot = ParkSpot.coord
    @State var when = ParkSpot.date
    @State var address = ""
    @State var busy = false
    @State var msg = ""
    let one = OneShotLocation()

    func refresh() {
        spot = ParkSpot.coord; when = ParkSpot.date; address = ""
        if let c = spot {
            CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: c.latitude, longitude: c.longitude)) { p, _ in
                let m = p?.first
                address = [m?.name, m?.locality].compactMap { $0 }.joined(separator: ", ")
            }
        }
    }

}

// MARK: Permissions

struct PermissionsView: View {
    @State var rows: [(String, String, String, Bool)] = []

    func load() {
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

}

// MARK: Privacy & legal

struct LegalContent: View {
    let secs: [(String, String)] = [
        ("Your data", "All trips, fill-ups, service records, documents and photos stay on your iPhone. The developer collects nothing, shows no ads and sells no data. Backups and the web dashboard (MQTT) only go to a place you choose."),
        ("Location", "Your precise location is used for trip routes, speed, road speed-limit announcements and fuel-station positions. It is only active while the OBD adapter is connected or while you record a GPS drive."),
        ("Bluetooth / Wi-Fi", "Used only to find and talk to your OBD adapter."),
        ("Camera and microphone (optional)", "Drive vision reads road signs and traffic lights on the phone only. Pictures are not saved or sent. The microphone is used for voice commands such as \"report pothole\"."),
        ("Internet", "Map tiles and road data are fetched from OpenStreetMap / Overpass using your coordinates. Nothing else leaves the phone unless you turn on MQTT or a backup."),
        ("Safety", "Do not use the app while driving. Warnings and diagnostics are a guide only and not a safety system. A reading can be wrong; check the car with a qualified mechanic."),
        ("Contact", "Dr. Vittu OBDII Pro · software developed by Dilip Kumar TD")
    ]
}

/// One page for About, Help and Privacy & legal.
struct HelpAboutView: View {
}

// MARK: Reports

struct ReportsView: View {
    @EnvironmentObject var store: Store
    @State var days = 30
    @State var pdf: ShareFile?
    let spans = [(7, "7 days"), (30, "30 days"), (90, "90 days"), (365, "1 year")]

    var from: Date { Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date() }

    var text: String {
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

    func makePdf() {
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

}

struct ShareFile: Identifiable { let id = UUID(); let url: URL }

// MARK: - Driving settings (automatic start / end of trips, short-trip clean-up)

struct DrivingSettingsSections: View {
    @EnvironmentObject var rec: Recorder
    @AppStorage("autoTrip") var autoTrip = true
    @AppStorage("gpsTrips") var gpsTrips = false
    @AppStorage("drvStartSpeed") var startSpeed = 8.0
    @AppStorage("drvStartSecs") var startSecs = 4.0
    @AppStorage("drvCooldownS") var cooldown = 15.0
    @AppStorage("drvEndMin") var endMin = 3.0
    @AppStorage("drvIgnoreEarlyMin") var ignoreEarly = 0.0
    @AppStorage("drvOffSecs") var offSecs = 90.0
    @AppStorage("tripMergeMin") var merge = 3.0
    @AppStorage("drvMinLenMin") var minLen = 0.0
    @AppStorage("drvMinDistKm") var minDist = 0.0

}

