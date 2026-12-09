// DrVittuOBDAppUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in DrVittuOBDApp.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in DrVittuOBDApp.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import UIKit

// MARK: - RootView: layout

extension RootView {

    // Layout part: body
    @ViewBuilder var body: some View {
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
