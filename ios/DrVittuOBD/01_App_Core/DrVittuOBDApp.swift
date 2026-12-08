// ═══════════════════════════════════════════════════════════
// FILE: DrVittuOBDApp.swift
// WHAT: App entry point: tab bar, first-launch setup, glass navigation/tab bar appearance.
// DEBUG: Start here when the app does not launch or a tab is missing: RootView holds the tabs;
//        glassBars() sets bar transparency.
// ═══════════════════════════════════════════════════════════

import SwiftUI
import UIKit

@main
struct DrVittuOBDApp: App {
    @StateObject private var obd: OBDManager
    @StateObject private var rec: Recorder
    @StateObject private var store = Store.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let o = OBDManager()
        _obd = StateObject(wrappedValue: o)
        // create the Recorder now (not lazily): a background launch never builds the screens, but trips must still be logged
        let r = Recorder(obd: o)
        _rec = StateObject(wrappedValue: r)
        r.loc.armWake()   // wake the app when the phone moves, if "Always" location is already allowed
        r.begin()         // GPS stays off unless the adapter is connected or "Record a trip from GPS" is on
        Self.glassBars()
        #if targetEnvironment(simulator)
        DemoSeed.run()
        #endif
    }

    /// See-through bars for every page: content scrolls visibly under the top bar and the tab bar.
    private static func glassBars() {
        let tint = UIColor(red: 0.075, green: 0.106, blue: 0.149, alpha: 0.18)
        let hair = UIColor.white.withAlphaComponent(0.08)
        let nav = UINavigationBarAppearance()
        nav.configureWithTransparentBackground()
        nav.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        nav.backgroundColor = tint
        nav.shadowColor = hair
        nav.titleTextAttributes = [.foregroundColor: UIColor.white]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        let edge = UINavigationBarAppearance()
        edge.configureWithTransparentBackground()
        edge.titleTextAttributes = [.foregroundColor: UIColor.white]
        edge.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        let n = UINavigationBar.appearance()
        n.standardAppearance = nav; n.compactAppearance = nav; n.scrollEdgeAppearance = edge; n.compactScrollEdgeAppearance = edge
        let tab = UITabBarAppearance()
        tab.configureWithTransparentBackground()
        tab.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        tab.backgroundColor = tint
        tab.shadowColor = hair
        let t = UITabBar.appearance()
        t.standardAppearance = tab; t.scrollEdgeAppearance = tab
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(obd)
                .environmentObject(rec)
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .modifier(LightAppearance())
                .onChange(of: scenePhase) { _, p in
                    obd.appActive = (p == .active)   // true only while the app is in front
                    // only a real move to the background drops a half-open connection attempt; .inactive (a system question such as the
                    // Bluetooth / Local Network permission, Control Center, the app switcher) must not cancel it
                    if p == .active { obd.autoConnect() } else if p == .background, !obd.connected { obd.suspendSearch() }
                }
                .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { KeyboardDismisser.shared.install() }; rec.begin(); MqttBridge.shared.attach(obd: obd, store: store, rec: rec); Notify.ask(); Notify.refreshReminders(store); BackupCenter.autoIfDue(store) }
        }
    }
}

struct RootView: View {
    @AppStorage("setupDone") private var setupDone = false
    @EnvironmentObject var store: Store
    @EnvironmentObject var obd: OBDManager   // needed to react to a VIN mismatch
    var body: some View {
        TabView {
            NavigationStack { HomeView() }.tabItem { Label("Home", systemImage: "house.fill") }
            NavigationStack { TripsView() }.tabItem { Label("Drives", systemImage: "point.topleft.down.curvedto.point.bottomright.up") }
            NavigationStack { FuelView() }.tabItem { Label("Fuel", systemImage: "fuelpump.fill") }
            NavigationStack { MoreView() }.tabItem { Label("More", systemImage: "square.grid.2x2.fill") }
        }
        .tint(Theme.acc)
        // "Lock to this car": shown when the connected car's VIN is not the saved one of the active vehicle
        .alert("Different car connected", isPresented: Binding(get: { obd.vinMismatch != nil }, set: { if !$0 { obd.vinMismatch = nil } }), presenting: obd.vinMismatch) { m in
            // only offered when another saved vehicle has this VIN
            if let id = m.matchId, let n = m.matchName { Button("Switch to \(n)") { Garage.switchTo(id) } }
            Button("Same car – update VIN") { Garage.updateVin(m.found) }          // the saved VIN was wrong or the ECU changed
            Button("Keep \(m.activeName)", role: .cancel) { Garage.keptVin = m.found }   // stop asking until the app restarts
        } message: { m in
            Text("This car's VIN is \(m.found).\n\"\(m.activeName)\" is saved with VIN \(m.saved).\n" + (m.matchName != nil ? "It matches your saved vehicle \"\(m.matchName ?? "")\". " : "No saved vehicle has this VIN (add it in Garage). ") + "Trips, fuel and battery history are recorded under the active vehicle.")
        }
        .fullScreenCover(isPresented: Binding(get: { !setupDone && store.trips.isEmpty && store.fuel.isEmpty }, set: { _ in })) { SetupView() }
    }
}


/// Light appearance: hue-preserving colour inversion of the dark design (same approach as the Android app).
struct LightAppearance: ViewModifier {
    @AppStorage("lightTheme") private var light = false
    func body(content: Content) -> some View {
        if light { content.colorInvert().hueRotation(.degrees(180)) } else { content }
    }
}
#if targetEnvironment(simulator)


@MainActor
enum DemoSeed {
    static func run() {
        let s = Store.shared
        guard s.trips.isEmpty, s.fuel.isEmpty else { return }
        let now = Date()
        func day(_ d: Double, _ h: Double = 0) -> Date { now.addingTimeInterval(-d * 86400 + h * 3600) }
        s.vehicle.name = "Nexon"; s.vehicle.odoKm = 18420; s.vehicle.tankL = 44; s.vehicle.fuelPrice = 104.5
        var t: [Trip] = []
        let dist: [Double] = [12.4, 28.9, 6.2, 54.1, 18.7, 9.3, 41.5, 22.0, 15.8, 63.2]
        for (i, d) in dist.enumerated() {
            let st = day(Double(i) * 1.3 + 0.2, -9)
            let mov = d / 32 * 3600
            var tr = Trip(start: st, end: st.addingTimeInterval(mov * 1.25), distanceKm: d, fuelL: d / 14.5,
                          maxSpeed: 58 + Double(i * 6 % 45), idleS: mov * 0.25, movingS: mov, odoStart: 18420 - d * Double(i + 1) * 3)
            tr.score = 70 + (i * 7) % 28; tr.rapidAcc = i % 4; tr.hardBrake = i % 3; tr.suddenBrake = i % 2
            tr.corner = i % 3; tr.overspeed = i % 2; tr.maxRpm = 3100 + Double(i * 130); tr.maxCoolant = 92
            tr.avgRpm = 1900; tr.best0100 = 11.8 + Double(i % 3) * 0.4
            t.append(tr)
        }
        s.trips = t
        var f: [FuelLog] = []
        let st = ["Indian Oil, MG Road", "HP Petrol Pump", "Shell, Ring Road", "BP Highway", "Indian Oil, MG Road", "HP Petrol Pump"]
        for i in 0..<6 {
            f.append(FuelLog(date: day(Double(i) * 9 + 2), odo: 18400 - Double(i) * 520, litres: 31 + Double(i % 3) * 4,
                             cost: (31 + Double(i % 3) * 4) * (102 + Double(i % 4)), full: true, station: st[i]))
        }
        s.fuel = f
        s.maint = [
            MaintItem(name: "Engine oil", intervalKm: 10000, intervalDays: 365, lastKm: 12000, lastDate: day(150)),
            MaintItem(name: "Air filter", intervalKm: 15000, intervalDays: 365, lastKm: 8000, lastDate: day(300)),
            MaintItem(name: "Brake fluid", intervalKm: 40000, intervalDays: 730, lastKm: 0, lastDate: day(500))]
        s.records = [MaintRecord(name: "Engine oil", date: day(150), odo: 12000, cost: 3200, note: "Synthetic 5W-30")]
    }
}
#endif
