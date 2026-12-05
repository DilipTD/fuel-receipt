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

    init() {
        let o = OBDManager()
        _obd = StateObject(wrappedValue: o)
        _rec = StateObject(wrappedValue: Recorder(obd: o))
        Self.glassBars()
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
                .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { KeyboardDismisser.shared.install() }; rec.begin(); MqttBridge.shared.attach(obd: obd, store: store, rec: rec); Notify.ask(); Notify.refreshReminders(store); BackupCenter.autoIfDue(store) }
        }
    }
}

struct RootView: View {
    @AppStorage("setupDone") private var setupDone = false
    @EnvironmentObject var store: Store
    var body: some View {
        TabView {
            NavigationStack { HomeView() }.tabItem { Label("Home", systemImage: "house.fill") }
            NavigationStack { TripsView() }.tabItem { Label("Drives", systemImage: "point.topleft.down.curvedto.point.bottomright.up") }
            NavigationStack { FuelView() }.tabItem { Label("Fuel", systemImage: "fuelpump.fill") }
            NavigationStack { MoreView() }.tabItem { Label("More", systemImage: "square.grid.2x2.fill") }
        }
        .tint(Theme.acc)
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
