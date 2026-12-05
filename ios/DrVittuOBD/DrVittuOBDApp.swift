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
        UITabBar.appearance().backgroundColor = UIColor(red: 0.075, green: 0.106, blue: 0.149, alpha: 1)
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
