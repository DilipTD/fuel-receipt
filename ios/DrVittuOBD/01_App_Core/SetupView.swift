// ═══════════════════════════════════════════════════════════
// FILE: SetupView.swift
// WHAT: First-launch welcome and vehicle setup.
// DEBUG: Shown until a vehicle is saved.
// ═══════════════════════════════════════════════════════════

import SwiftUI

/// First-launch welcome and vehicle setup.
struct SetupView: View {
    @EnvironmentObject var store: Store
    @AppStorage("setupDone") private var done = false
    @State private var step = 0
    @State private var name = ""
    @State private var fuelType = "petrol"
    @State private var tank = "40"
    @State private var disp = "1.2"
    @State private var odo = ""
    @State private var price = "100"
    @State private var currency = "₹"
    @State private var miles = false
    @State private var service = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) { ForEach(0..<4) { i in Capsule().fill(i <= step ? Theme.acc : Theme.card).frame(height: 4) } }.padding(.horizontal, 20).padding(.top, 14)
            ScrollView {
                VStack(spacing: 16) {
                    switch step {
                    case 0: welcome
                    case 1: vehicle
                    case 2: fuel
                    default: finish
                    }
                }.padding(20)
            }
            HStack(spacing: 10) {
                if step > 0 { Button { step -= 1 } label: { Text("Back").frame(maxWidth: .infinity).padding(.vertical, 14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14)) } }
                Button { next() } label: { Text(step == 3 ? "Start" : "Next").bold().frame(maxWidth: .infinity).padding(.vertical, 14).background(Theme.acc).clipShape(RoundedRectangle(cornerRadius: 14)) }
            }.foregroundColor(.white).padding(20)
        }
        .background(Theme.bg.ignoresSafeArea()).preferredColorScheme(.dark)
        .onAppear { name = store.vehicle.name; odo = String(format: "%.0f", store.vehicle.odoKm) }
    }

    private func hero(_ icon: String, _ title: String, _ sub: String) -> some View {
        VStack(spacing: 10) {
            IconBadge(icon: icon, color: Theme.acc, size: 76)
            Text(title.loc).font(.system(size: 26, weight: .bold)).foregroundColor(.white).multilineTextAlignment(.center)
            Text(sub.loc).font(.system(size: 14)).foregroundColor(Theme.dim).multilineTextAlignment(.center)
        }.padding(.vertical, 12)
    }

    private func input(_ label: String, _ text: Binding<String>, decimal: Bool = true) -> some View {
        CardBox {
            Text(label.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
            TextField("", text: text).keyboardType(decimal ? .decimalPad : .default).font(.system(size: 18, weight: .semibold)).foregroundColor(.white)
        }
    }

    private var welcome: some View {
        VStack(spacing: 14) {
            hero(vehicleIcon, "Dr. Vittu OBDII Pro", "Live engine data, trip logging, fault codes, service reminders and fuel tracking for your car.")
            CardBox {
                Label("Plug in a Bluetooth LE or WiFi ELM327 adapter", systemImage: "cable.connector").foregroundColor(.white)
                Label("Allow location so drives are recorded", systemImage: "location.fill").foregroundColor(.white)
                Text("Classic Bluetooth adapters do not work on iPhone.").font(.system(size: 12)).foregroundColor(Theme.dim)
            }.font(.system(size: 14))
        }
    }

    private var vehicle: some View {
        VStack(spacing: 12) {
            hero("gearshape.fill", "Your car", "Used for range, fuel use and service reminders.")
            input("Car name", $name, decimal: false)
            CardBox {
                HStack {
                    Label("Fuel type", systemImage: "fuelpump.fill").foregroundColor(.white)
                    Spacer()
                    Picker("", selection: $fuelType) { ForEach(FuelType.all) { Text(LocalizedStringKey($0.name)).tag($0.id) } }.pickerStyle(.menu)
                }
            }
            input("Engine size (litres)", $disp)
            input("Odometer (\(Units.miles ? "mi" : "km"))", $odo)
        }
    }

    private var fuel: some View {
        VStack(spacing: 12) {
            hero("fuelpump.fill", "Fuel & units", "Used for cost and economy figures.")
            input("Tank size (litres)", $tank)
            input("Fuel price per litre", $price)
            input("Currency symbol", $currency, decimal: false)
            CardBox { Toggle("Miles and °F instead of km and °C", isOn: $miles).foregroundColor(.white) }
        }
    }

    private var finish: some View {
        VStack(spacing: 12) {
            hero("checkmark.seal.fill", "All set", "You can change any of this later in More → Settings.")
            CardBox { Toggle("Add the standard service schedule", isOn: $service).foregroundColor(.white) }
            Text("Connect your adapter from the Home screen to start reading live data.").font(.system(size: 13)).foregroundColor(Theme.dim).multilineTextAlignment(.center)
        }
    }

    private func num(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }

    private func next() {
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
