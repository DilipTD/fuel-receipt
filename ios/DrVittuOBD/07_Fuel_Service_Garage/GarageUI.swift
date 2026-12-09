// GarageUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in Garage.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in Garage.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import PhotosUI

// MARK: - GarageView: layout

extension GarageView {

    // Layout part: body
    @ViewBuilder var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                ForEach(cars) { c in
                    HStack(spacing: 12) {
                        if let p = c.photo, let img = Receipts.load(p) {
                            Image(uiImage: img).resizable().scaledToFill().frame(width: 64, height: 48).clipShape(RoundedRectangle(cornerRadius: 10))
                        } else { IconBadge(icon: vehicleIcon, color: c.id == active ? Theme.acc : Theme.dim, size: 48) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.id == active ? store.vehicle.name : c.name).font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                            Text(c.detail.isEmpty ? (c.id == active ? "Active vehicle" : "Tap to switch") : c.detail).font(.system(size: 12)).foregroundColor(Theme.dim)
                        }
                        Spacer()
                        if c.id == active { Image(systemName: "checkmark.circle.fill").foregroundColor(Theme.good).font(.system(size: 22)) }
                    }
                    .padding(12).background(c.id == active ? Theme.acc.opacity(0.15) : Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .onTapGesture { switchTo(c) }
                    .contextMenu { if c.id != "main" && c.id != active { Button(role: .destructive) { confirmDelete = c } label: { Label("Remove vehicle", systemImage: "trash") } } }
                }
                Button { adding = true } label: {
                    Label("Add vehicle", systemImage: "plus.circle.fill").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                }
                Text("Each vehicle keeps its own drives, fill-ups, service schedule and fault-code history. Long-press a vehicle to remove it.").font(.system(size: 11)).foregroundColor(Theme.dim)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Garage").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $adding) { NavigationStack { AddVehicleView { car in cars.append(car); Garage.save(cars); switchTo(car) } } }
        .confirmationDialog("Remove this vehicle and all its data?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            Button("Remove", role: .destructive) { if let c = confirmDelete { cars.removeAll { $0.id == c.id }; Garage.save(cars); try? FileManager.default.removeItem(at: Garage.dir(c.id)) }; confirmDelete = nil }
        }
        .onAppear { syncActiveName() }
    }

}

// MARK: - AddVehicleView: layout

extension AddVehicleView {

    // Layout part: body
    @ViewBuilder var body: some View {
        Form {
            switch step {
            case 0:
                Section("Step 1 of 3 · Manufacturer") {
                    TextField("Search", text: $q)
                    ForEach(VehicleCatalog.makes.filter { q.isEmpty || $0.name.lowercased().contains(q.lowercased()) }) { m in
                        Button { make = m; q = ""; step = 1 } label: { HStack { Text(m.name.loc).foregroundColor(.primary); Spacer(); if m.vclass != "Car" { Text(m.vclass.loc).font(.caption).foregroundColor(.secondary) } } }
                    }
                }
                Section("Not listed") {
                    TextField("Manufacturer", text: $manualMake)
                    Button("Continue with this name") { make = CatalogMake(name: manualMake, vclass: "Car", models: []); step = 1 }.disabled(manualMake.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            case 1:
                Section(Lf("Step 2 of 3 · %@ model", "\(make?.name ?? "")")) {
                    TextField("Search", text: $q)
                    ForEach((make?.models ?? []).filter { q.isEmpty || $0.name.lowercased().contains(q.lowercased()) }) { m in
                        Button { choose(m) } label: { Text(m.name.loc).foregroundColor(.primary) }
                    }
                }
                Section("Not listed") {
                    TextField("Model", text: $manualModel)
                    Button("Continue with this name") { choose(CatalogModel(name: manualModel, fuels: ["Petrol", "Diesel", "CNG", "Hybrid (petrol)", "Electric (EV)"], dispL: 1.2, tankL: 40, kwh: 0)) }
                        .disabled(manualModel.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Section { Button("Back") { step = 0; q = "" } }
            default:
                Section("Step 3 of 3 · Specification") {
                    Picker("Fuel", selection: $fuel) { ForEach(fuelOptions, id: \.self) { Text(LocalizedStringKey($0)).tag($0) } }
                    Stepper(Lf("Year: %@", "\(String(year))"), value: $year, in: 1980...2030)
                    if !fuel.hasPrefix("Electric") { HStack { Text("Engine (litres)"); Spacer(); TextField("1.2", text: $disp).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90) } }
                    HStack { Text(fuel.hasPrefix("Electric") ? "Battery (kWh)" : "Tank (litres)"); Spacer(); TextField("40", text: $tank).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90) }
                    if let g = chosenType?.gas { HStack { Text(LocalizedStringKey(Lf("%@ tank (%@)", "\(g)", "\(g == "CNG" ? "kg" : "litres")"))); Spacer(); TextField("0", text: $gtank).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90) } }
                    HStack { Text("Odometer (km)"); Spacer(); TextField("0", text: $odo).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 110) }
                    TextField("Nickname (optional)", text: $nick)
                }
                Section("Photo (optional)") {
                    if let p = photo { Image(uiImage: p).resizable().scaledToFit().frame(maxHeight: 160) }
                    PhotosPicker(selection: $pick, matching: .images) { Label("Choose a photo of the car", systemImage: "photo") }
                }
                Section {
                    Button("Add vehicle") { add() }.bold()
                    Button("Back") { step = 1 }
                }
            }
        }
        .navigationTitle("Add vehicle").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .onChange(of: pick) { _, it in Task { if let d = try? await it?.loadTransferable(type: Data.self), let img = UIImage(data: d) { photo = img } } }
    }

}
