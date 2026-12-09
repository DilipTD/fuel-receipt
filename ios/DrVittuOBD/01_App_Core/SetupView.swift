// ═══════════════════════════════════════════════════════════
// FILE: SetupView.swift
// WHAT: First-launch welcome and vehicle setup.
// DEBUG: Shown until a vehicle is saved.
// ═══════════════════════════════════════════════════════════

import SwiftUI

/// First-launch welcome and vehicle setup.
struct SetupView: View {
    @EnvironmentObject var store: Store
    @AppStorage("setupDone") var done = false
    @State var step = 0
    @State var name = ""
    @State var fuelType = "petrol"
    @State var tank = "40"
    @State var disp = "1.2"
    @State var odo = ""
    @State var price = "100"
    @State var currency = "₹"
    @State var miles = false
    @State var service = true

    func num(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }

    func next() {
        if step < 3 { step += 1; return }
        var v = store.vehicle
        if !name.trimmingCharacters(in: .whitespaces).isEmpty { v.name = name }
        v.fuelType = fuelType; v.miles = miles; v.currency = currency.isEmpty ? "₹" : String(currency.prefix(4))
        if let x = num(tank), x > 5 { v.tankL = x }
        if let x = num(disp), x > 0 { v.dispL = x }
        if let x = num(price), x >= 0 { v.fuelPrice = x }
        if let x = num(odo), x >= 0 { v.odoKm = miles ? x / 0.621371 : x }
        store.vehicle = v
        if service && store.maint.isEmpty { store.loadDefaultService() }
        done = true
    }
}
