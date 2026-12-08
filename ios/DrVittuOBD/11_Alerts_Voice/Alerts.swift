// ═══════════════════════════════════════════════════════════
// FILE: Alerts.swift
// WHAT: Alert log, notifications and rules (overheat, low battery, speed…), plus the Emission
//        test screen.
// DEBUG: AlertCenter.check(obd) runs every poll round; AlertRec is one log entry (level 0 info,
//        1 warning, 2 critical). Alert not firing? Breakpoint in AlertCenter.check. Emission
//        page: EmissionAi / EmissionView.
// ═══════════════════════════════════════════════════════════

import SwiftUI
@preconcurrency import UserNotifications

/// One entry in the alert log. level: 0 info, 1 warning, 2 critical.
struct AlertRec: Codable, Identifiable {
    var id = UUID()
    let t: Date
    let level: Int
    let key: String
    let title: String
    let text: String
}

/// Rule-based vehicle alerts, checked every poll cycle; each alert fires once and re-arms when the value recovers.
@MainActor
final class AlertCenter: ObservableObject {
    static let shared = AlertCenter()
    @Published var log: [AlertRec] = Store.load("alerts") ?? []
    private var armed: [String: Bool] = [:]
    private var lastAt: [String: Date] = [:]
    private var lastCheck = Date.distantPast
    private var runningSince: Date?

    var enabled: Bool { get { UserDefaults.standard.object(forKey: "alertsOn") as? Bool ?? true } set { UserDefaults.standard.set(newValue, forKey: "alertsOn"); objectWillChange.send() } }

    /// true once when `bad` becomes true; re-arms when `ok` is true.
    private func edge(_ key: String, _ bad: Bool, _ ok: Bool) -> Bool {
        if ok { armed[key] = true; return false }
        if bad && (armed[key] ?? true) { armed[key] = false; return true }
        return false
    }

    func raise(_ key: String, _ level: Int, _ title: String, _ text: String, minGap: Double = 600, speak: String? = nil) {
        let now = Date()
        if let l = lastAt[key], now.timeIntervalSince(l) < minGap { return }
        lastAt[key] = now
        log.insert(AlertRec(t: now, level: level, key: key, title: title, text: text), at: 0)
        if log.count > 300 { log = Array(log.prefix(300)) }
        Store.save("alerts", log)
        if level >= 1 && Prefs.voiceAlerts { RoadAssist.shared.say(speak ?? title.replacingOccurrences(of: "–", with: ","), force: true) }   // car alerts follow the Voice alerts switch, not the road one
        if Prefs.alertNotify { Notify.post(title: (level == 2 ? "🔴 " : level == 1 ? "🟠 " : "ℹ️ ") + title, body: text, id: key) }
    }

    func clear() { log = []; Store.save("alerts", log) }

    func check(_ m: OBDManager) {
        guard enabled else { return }
        let now = Date()
        if now.timeIntervalSince(lastCheck) < 2 { return }
        lastCheck = now
        let v = m.values, veh = Store.shared.vehicle
        let rpm = v[0x0C] ?? 0
        let running = m.engineOn && rpm > 450
        if running { if runningSince == nil { runningSince = now } } else { runningSince = nil }
        let runS = runningSince.map { now.timeIntervalSince($0) } ?? 0

        if let c = v[0x05], edge("cool", c >= veh.coolantMax, c < veh.coolantMax - 5) {
            raise("cool", 2, "Engine overheating – \(Int(Units.temp(c))) \(Units.tempLabel)", "Coolant is above the limit. Stop safely, let the engine idle briefly, then switch off. When cool, check coolant level, radiator fan and leaks.", minGap: 300, speak: "Warning. Engine overheating.")
        }
        if let o = v[0x5C], edge("oil", o >= 130, o < 120) {
            raise("oil", 2, "Engine oil hot – \(Int(Units.temp(o))) \(Units.tempLabel)", "Oil temperature is very high. Reduce load and speed; check oil level.", minGap: 300, speak: "Engine oil hot")
        }
        if let i = v[0x0F], edge("iat", i >= 70, i < 60) {
            raise("iat", 0, "High intake air temperature – \(Int(Units.temp(i))) \(Units.tempLabel)", "Heat-soak reduces power and economy. Common after idling in traffic.", minGap: 1800)
        }
        if let cat = v[0x3C], edge("cat", cat >= 900, cat < 850) {
            raise("cat", 1, "Catalyst temperature high – \(Int(cat)) °C", "Possible misfire or rich running. Avoid heavy load; scan for fault codes.", minGap: 900, speak: "Catalyst temperature high")
        }
        if let bv = m.batteryV {
            if running && runS > 30 {
                if edge("chgLow", bv < BatteryAi.chargeMin, bv > BatteryAi.chargeMin + 0.3) {
                    raise("chgLow", 1, String(format: "Battery not charging – %.1f V", bv), "With the engine running the voltage should be about 13.5–14.8 V. Check alternator, drive belt and battery terminals.", minGap: 900, speak: "Battery not charging")
                }
                if edge("chgHigh", bv > BatteryAi.chargeMax, bv < BatteryAi.chargeMax - 0.3) {
                    raise("chgHigh", 2, String(format: "Charging over-voltage – %.1f V", bv), "Charging voltage is too high – possible regulator fault. This can damage the battery and electronics.", minGap: 900, speak: "Charging over-voltage")
                }
            } else if !m.engineOn, edge("park", bv < BatteryAi.parkLow, bv > BatteryAi.parkLow + 0.3) {
                raise("park", 1, String(format: "Battery low while parked – %.1f V", bv), "Resting voltage is low. Start the engine or charge the battery. Unplug the adapter if the car will stand for days.", minGap: 3600, speak: "Battery low while parked")
            }
        }
        if let f = v[0x2F], running, edge("fuel", f <= veh.lowFuelPct, f > veh.lowFuelPct + 5) {
            let rng = m.rangeKm(store: Store.shared).map { Units.distText($0, 0) } ?? "--"
            raise("fuel", 1, "Low fuel – \(Int(f)) %", "Estimated range \(rng). Refuel soon.", minGap: 1800, speak: "Low fuel")
        }
        if let d = m.monitorRaw, !d.isEmpty {
            let mil = d[0] & 0x80 != 0
            if edge("mil", mil, !mil) { raise("mil", 2, "Check-engine light is ON", "\(Int(d[0] & 0x7F)) fault code(s) stored. Open Diagnose → Read DTCs for details and fix hints.", minGap: 1800, speak: "Check-engine light is on") }
        }
        if let s = v[0x0D], edge("speed", s > Double(veh.speedAlert) + 2, s < Double(veh.speedAlert) - 3) {
            raise("speed", 1, "Over your speed alert – \(Int(Units.speed(s))) \(Units.speedLabel)", "Slow down.", minGap: 60, speak: "Over your speed alert")
        }
    }
}

/// Local notifications for alerts, service and document reminders.
/// Lets notification banners and sound show while the app is open (iOS hides them in the foreground unless the app asks).
final class NotifyShow: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotifyShow()                                       // one delegate for the whole app
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])                        // show it even though the app is in front
    }
}

enum Notify {
    static func ask() { UNUserNotificationCenter.current().delegate = NotifyShow.shared; UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in } }

    static func post(title: String, body: String, id: String) {
        let c = UNMutableNotificationContent(); c.title = title; c.body = body; c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "alert-\(id)-\(Int(Date().timeIntervalSince1970))", content: c, trigger: nil))
    }

    /// Schedules a reminder at 9:00 on the given day (replaces any earlier one with the same id).
    static func schedule(id: String, title: String, body: String, at day: Date) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard day > Date() else { return }
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: day); comps.hour = 9
        let c = UNMutableNotificationContent(); c.title = title; c.body = body; c.sound = .default
        center.add(UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
    }

    /// Service items (7 days before due by date) and documents (30 and 7 days before expiry).
    @MainActor static func refreshReminders(_ store: Store) {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { reqs in
            let old = reqs.map { $0.identifier }.filter { $0.hasPrefix("svc-") || $0.hasPrefix("doc-") }
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: old)
            Task { @MainActor in
                for d in store.dueList() {
                    guard d.item.intervalDays > 0, let due = Calendar.current.date(byAdding: .day, value: d.item.intervalDays, to: d.item.lastDate) else { continue }
                    schedule(id: "svc-\(d.item.id)", title: Lf("Service due soon: %@", d.item.name), body: Lf("Due on %@.", due.text("dd MMM yyyy")), at: due.addingTimeInterval(-7 * 86400))
                }
                for doc in Docs.load() {
                    guard let exp = doc.expiry else { continue }
                    schedule(id: "doc-\(doc.id)-30", title: Lf("%@ renews in 30 days", doc.kind), body: Lf("%@ expires on %@.", doc.title, exp.text("dd MMM yyyy")), at: exp.addingTimeInterval(-30 * 86400))
                    schedule(id: "doc-\(doc.id)-7", title: Lf("%@ renews in 7 days", doc.kind), body: Lf("%@ expires on %@.", doc.title, exp.text("dd MMM yyyy")), at: exp.addingTimeInterval(-7 * 86400))
                }
            }
        }
    }
}

struct AlertsView: View {
    @ObservedObject private var ac = AlertCenter.shared
    @State private var confirm = false

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    StatTile(icon: "exclamationmark.octagon.fill", label: "Critical", value: "\(ac.log.filter { $0.level == 2 }.count)", color: Theme.bad)
                    StatTile(icon: "exclamationmark.triangle.fill", label: "Warnings", value: "\(ac.log.filter { $0.level == 1 }.count)", color: Theme.warn)
                    StatTile(icon: "info.circle.fill", label: "Info", value: "\(ac.log.filter { $0.level == 0 }.count)", color: Theme.acc)
                }
                Toggle("Car alerts (voice + notification)", isOn: Binding(get: { ac.enabled }, set: { ac.enabled = $0; if $0 { Notify.ask() } }))
                    .padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16)).foregroundColor(.white).tint(Theme.acc)
                if ac.log.isEmpty {
                    CardBox { Text("No alerts yet. Overheating, charging, low fuel, check-engine light and similar problems are logged here while the adapter is connected.").font(.system(size: 13)).foregroundColor(Theme.dim) }
                }
                ForEach(ac.log) { a in
                    HStack(alignment: .top, spacing: 12) {
                        IconBadge(icon: a.level == 2 ? "exclamationmark.octagon.fill" : a.level == 1 ? "exclamationmark.triangle.fill" : "info.circle.fill",
                                  color: a.level == 2 ? Theme.bad : a.level == 1 ? Theme.warn : Theme.acc, size: 38)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(a.title.loc).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                            Text(a.text.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
                            Text(a.t.text("dd MMM yyyy, HH:mm")).font(.system(size: 11)).foregroundColor(Theme.dim)
                        }
                        Spacer()
                    }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                if !ac.log.isEmpty { Button("Clear alert log", role: .destructive) { confirm = true }.padding(.top, 6) }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Alerts").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Clear all alerts?", isPresented: $confirm, titleVisibility: .visible) { Button("Clear", role: .destructive) { ac.clear() } }
    }
}

// MARK: - Emission readiness

enum EmissionAi {
    struct Mon: Identifiable { let id = UUID(); let name: String; let ready: Bool }
    struct Report { let known: Bool; let mil: Bool; let dtc: Int; let monitors: [Mon]; let level: Int; let headline: String; let detail: String; let tips: [String]; let extra: [String] }
    static let spark = ["Catalyst", "Heated catalyst", "Evaporative system", "Secondary air", "A/C refrigerant", "Oxygen sensor", "O2 sensor heater", "EGR / VVT"]
    static let diesel = ["NMHC catalyst", "NOx / SCR (AdBlue)", "", "Boost pressure", "", "Exhaust gas sensor", "Particulate filter (DPF)", "EGR / VVT"]

    @MainActor static func analyse(_ m: OBDManager, _ veh: Vehicle) -> Report {
        let v = m.values
        guard let d = m.monitorRaw, d.count >= 4 else {
            return Report(known: false, mil: false, dtc: 0, monitors: [], level: -1, headline: "Emission readiness unknown", detail: "Connect to the car and let it read the monitor status.", tips: tips(veh, [], warm: true), extra: [])
        }
        let mil = d[0] & 0x80 != 0, n = Int(d[0] & 0x7F), compression = d[1] & 0x08 != 0
        var mons: [Mon] = []
        func add(_ name: String, _ sup: Bool, _ inc: Bool) { if sup && !name.isEmpty { mons.append(Mon(name: name, ready: !inc)) } }
        add("Misfire", d[1] & 0x01 != 0, d[1] & 0x10 != 0)
        add("Fuel system", d[1] & 0x02 != 0, d[1] & 0x20 != 0)
        add("Components", d[1] & 0x04 != 0, d[1] & 0x40 != 0)
        let names = compression ? diesel : spark
        for i in 0..<8 { add(names[i], d[2] & UInt8(1 << i) != 0, d[3] & UInt8(1 << i) != 0) }
        let inc = mons.filter { !$0.ready }
        var extra: [String] = []
        if let x = v[0x30] { extra.append("Warm-ups since codes cleared: \(Int(x))") }
        if let x = v[0x31] { extra.append("Distance since codes cleared: " + Units.distText(x, 0)) }
        if let x = v[0x4E] { extra.append("Time since codes cleared: \(Int(x)) min") }
        if let x = v[0x21], x > 0 { extra.append("Driven with check-engine light on: " + Units.distText(x, 0)) }
        let warm = (v[0x05] ?? 0) >= 70
        let recentClear = (v[0x31].map { $0 < 60 } ?? false) || (v[0x30].map { $0 < 4 } ?? false)
        let level: Int, head: String, detail: String
        if mil { level = 2; head = "Not ready – check-engine light is ON"; detail = "\(n) confirmed code(s). An emission (PUC) test fails while the light is on. Fix the codes first, then drive to let the monitors complete." }
        else if inc.isEmpty { level = 0; head = "Ready for emission test"; detail = "All \(mons.count) supported monitors are complete and the check-engine light is off. A test should pass if the tailpipe readings are good." }
        else if inc.count == 1 && !compression { level = 1; head = "Almost ready – 1 monitor pending"; detail = "Most test centres accept one incomplete monitor, but \(inc[0].name.lowercased()) should be completed first to be safe." }
        else { level = 1; head = "Not ready – \(inc.count) monitors pending"; detail = (recentClear ? "Codes or the battery were cleared recently, which resets every monitor. " : "") + "Pending: " + inc.map { $0.name }.joined(separator: ", ") + ". A drive cycle is needed before the test." }
        return Report(known: true, mil: mil, dtc: n, monitors: mons, level: level, headline: head, detail: detail, tips: level == 0 ? [] : tips(veh, inc, warm: warm), extra: extra)
    }

    static func tips(_ veh: Vehicle, _ inc: [Mon], warm: Bool) -> [String] {
        var o: [String] = []
        func has(_ s: String) -> Bool { inc.contains { $0.name.lowercased().contains(s.lowercased()) } }
        if !warm { o.append("Warm the engine fully first (coolant above ~80 °C); most monitors only run when hot.") }
        if veh.diesel {
            if inc.isEmpty || has("particulate") { o.append("DPF: drive 20+ minutes at a steady 60–90 km/h on open road so the filter can regenerate.") }
            if inc.isEmpty || has("NOx") { o.append("SCR: check the AdBlue/DEF level and keep it topped up; the system tests itself on a warm, steady drive.") }
            if has("boost") { o.append("Boost: a few firm (not flat-out) accelerations on a warm engine complete the boost check.") }
            o.append("Avoid only short, cold trips – diesel after-treatment needs sustained heat.")
        } else {
            if inc.isEmpty || has("catalyst") { o.append("Catalyst: after a cold start, drive 10–15 minutes at a steady 60–80 km/h, then let it idle 2 minutes.") }
            if has("evaporative") { o.append("EVAP: needs the fuel tank between 1/4 and 3/4 and the car parked overnight (cold soak) before the next drive.") }
            if has("oxygen") || has("o2") { o.append("O2 sensor: a 10-minute steady cruise followed by a gentle slow-down without braking completes it.") }
            if has("egr") { o.append("EGR / VVT: a few gentle decelerations from 70 to 40 km/h on a warm engine.") }
            o.append("Combined drive cycle: cold start, 2 min idle, 5 min city, 10 min steady 60–80 km/h, coast down, 2 min idle.")
        }
        return o
    }
}

struct EmissionView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var store: Store
    var body: some View {
        let r = EmissionAi.analyse(obd, store.vehicle)
        let col = r.level == 0 ? Theme.good : r.level == 1 ? Theme.warn : r.level == 2 ? Theme.bad : Theme.dim
        ScrollView {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    IconBadge(icon: r.level == 0 ? "leaf.fill" : "smoke.fill", color: col, size: 54)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(r.headline.loc).font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                        Text(r.detail.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
                    }
                    Spacer()
                }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                if !r.monitors.isEmpty {
                    SectionTitle(text: Lf("Readiness monitors (%@/%@ ready)", "\(r.monitors.filter { $0.ready }.count)", "\(r.monitors.count)"), icon: "checklist")
                    ForEach(r.monitors) { m in
                        HStack {
                            Image(systemName: m.ready ? "checkmark.circle.fill" : "clock.fill").foregroundColor(m.ready ? Theme.good : Theme.warn)
                            Text(m.name.loc).foregroundColor(.white)
                            Spacer()
                            Text(m.ready ? "Complete" : "Not ready").foregroundColor(m.ready ? Theme.good : Theme.warn).bold()
                        }.font(.system(size: 14)).padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
                if !r.extra.isEmpty { CardBox { ForEach(r.extra, id: \.self) { Text($0).font(.system(size: 13)).foregroundColor(.white) } } }
                if !r.tips.isEmpty {
                    SectionTitle(text: "How to get ready", icon: "lightbulb.fill")
                    CardBox { ForEach(r.tips, id: \.self) { t in HStack(alignment: .top, spacing: 8) { Image(systemName: "arrow.right.circle.fill").foregroundColor(Theme.acc); Text(t.loc).foregroundColor(.white) }.font(.system(size: 13)) } }
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Emission readiness").navigationBarTitleDisplayMode(.inline)
    }
}
