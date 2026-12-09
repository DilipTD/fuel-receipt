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
}

struct IconBadge: View {
    let icon: String
    let color: Color
    var size: CGFloat = 48
}

struct HomeView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var rec: Recorder
    @EnvironmentObject var store: Store
    @StateObject var road = RoadAssist.shared
    @State var showConnect = false

    var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening"
    }

    var monthTrips: [Trip] {
        let c = Calendar.current
        return store.trips.filter { c.isDate($0.start, equalTo: Date(), toGranularity: .month) }
    }

    func nextService() -> String {
        guard let d = store.dueList().first else { return "--" }
        if let k = d.kmLeft { return Units.distText(k, 0) }
        return d.daysLeft.map { "\($0) d" } ?? "--"
    }

    func money(_ v: Double) -> String { store.vehicle.currency + String(format: "%.0f", v) }

    func alerts7d() -> Int {
        let since = Date().addingTimeInterval(-7 * 86400)
        return AlertCenter.shared.log.filter { $0.t > since }.count
    }

}

struct ConnectView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State var mode = 0
    @State var host = ""
    @State var classic: [ExternalAccessoryRef] = []
    @State var port = ""
    @AppStorage("skipVin") var skipVin = false
    @AppStorage("warmStart") var warmStart = false

}

/// Live AI status for the Home page (same rules as the Android SmartAi.status / insights).
enum HomeAi {
    struct Alert: Identifiable { let id = UUID(); let sev: Int; let icon: String; let zone: String; let title: String; let detail: String; let page: String }
    struct Status { let overall: Int; let headline: String; let alerts: [Alert]; let zones: [String: Int] }
    static let zoneNames = ["Engine", "Cooling", "Battery", "Fuel", "Service", "Codes"]

    static func action(_ name: String, _ store: Store) -> String {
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

    static func zonePage(_ name: String) -> (String, String)? {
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
}
