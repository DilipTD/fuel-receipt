// MaintViewUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in MaintView.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in MaintView.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI

// MARK: - MaintView: layout

extension MaintView {

    // Layout part: body
    @ViewBuilder var body: some View {
        let due = store.dueList()
        ScrollView {
            VStack(spacing: 10) {
                SectionTitle(text: "Maintenance – " + store.vehicle.name, icon: "wrench.and.screwdriver.fill")
                HStack(spacing: 10) {
                    TextField(Lf("Odometer (%@)", "\(Units.distLabel)"), text: $odo).keyboardType(.decimalPad).padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 12)).foregroundColor(.white)
                    Button("Update") { if let v = num(odo) { store.vehicle.odoKm = Units.miles ? v / 0.621371 : v } }
                        .font(.system(size: 14, weight: .semibold)).padding(.horizontal, 16).padding(.vertical, 12).background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                }
                if due.isEmpty {
                    Text("No service items.").font(.system(size: 13)).foregroundColor(Theme.dim).frame(maxWidth: .infinity, alignment: .leading)
                    Button { store.loadDefaultService() } label: {
                        Text("Load default service schedule").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                } else {
                    Text("Tap an item: mark done / edit interval / delete.").font(.system(size: 12)).foregroundColor(Theme.dim).frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(due) { d in
                    let (ic, col) = Maint.icon(d.item.name)
                    let interval = [d.item.intervalKm > 0 ? Lf("every %@", Units.distText(d.item.intervalKm, 0)) : nil, d.item.intervalDays > 0 ? Lf("every %@ days", "\(d.item.intervalDays)") : nil].compactMap { $0 }.joined(separator: " / ")
                    HStack(spacing: 12) {
                        IconBadge(icon: ic, color: d.overdue ? .white : col, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.item.name.loc).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                            Text(d.text.loc).font(.system(size: 12.5, weight: .semibold)).foregroundColor(d.overdue ? .white : d.soon ? Theme.warn : Theme.good)
                            Text(lastLine(d, interval)).font(.system(size: 11.5)).foregroundColor(d.overdue ? Color.white.opacity(0.85) : Theme.dim)
                        }
                        Spacer()
                    }
                    .padding(12).background(d.overdue ? Theme.bad : d.soon ? Color(red: 0.36, green: 0.28, blue: 0.0) : Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .onTapGesture { menuItem = d.item }
                }

                SectionTitle(text: "Add custom item", icon: "plus.circle.fill")
                VStack(spacing: 8) {
                    TextField("e.g. Clutch oil, FASTag recharge", text: $newName).padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 12))
                    HStack(spacing: 8) {
                        TextField("km (0 = none)", text: $newKm).keyboardType(.numberPad).padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 12))
                        TextField("days (0 = none)", text: $newDays).keyboardType(.numberPad).padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    Button {
                        let n = newName.trimmingCharacters(in: .whitespaces); guard !n.isEmpty else { return }
                        store.maint.append(MaintItem(name: n, intervalKm: num(newKm) ?? 0, intervalDays: Int(num(newDays) ?? 0), lastKm: store.vehicle.odoKm, lastDate: Date()))
                        newName = ""; newKm = ""; newDays = ""
                    } label: { Text("Add item").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12).background(Theme.good).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12)) }
                }

                let recs = store.records.sorted { $0.date > $1.date }
                SectionTitle(text: historyTitle(recs), icon: "clock.arrow.circlepath")
                if !recs.isEmpty { Text("Swipe a record to the left to delete it").font(.system(size: 11.5)).foregroundColor(Theme.dim).frame(maxWidth: .infinity, alignment: .leading) }
                if recs.isEmpty { Text("No service records yet.").font(.system(size: 13)).foregroundColor(Theme.dim).frame(maxWidth: .infinity, alignment: .leading) }
                ForEach(recs) { r in
                    let (ic, col) = Maint.icon(r.name)
                    SwipeDelete(onDelete: { delRecord = r }) {
                    HStack(spacing: 12) {
                        IconBadge(icon: ic, color: col, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.name.loc).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                            Text(recordLine(r)).font(.system(size: 12)).foregroundColor(Theme.dim)
                        }
                        Spacer()
                    }
                    .padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .contextMenu { Button(role: .destructive) { delRecord = r } label: { Label("Delete record", systemImage: "trash") } }
                    }
                }
                if !recs.isEmpty {
                    ShareLink(item: csv(recs)) {
                        Label("Export service history", systemImage: "square.and.arrow.up").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(Theme.card).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .keyboardDone()
        .navigationTitle("Service").navigationBarTitleDisplayMode(.inline)
        .onAppear { odo = String(format: "%.0f", Units.dist(store.vehicle.odoKm)) }
        .confirmationDialog(menuItem?.name ?? "", isPresented: Binding(get: { menuItem != nil }, set: { if !$0 { menuItem = nil } }), titleVisibility: .visible) {
            Button("Mark as done") { doneItem = menuItem }
            Button("Edit interval") { editItem = menuItem }
            Button("Delete item", role: .destructive) { if let m = menuItem { store.maint.removeAll { $0.id == m.id } } }
        }
        .confirmationDialog("Delete this service record?", isPresented: Binding(get: { delRecord != nil }, set: { if !$0 { delRecord = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let r = delRecord { store.records.removeAll { $0.id == r.id } }; delRecord = nil }
        } message: { Text(delRecord?.name ?? "") }
        .sheet(item: $doneItem) { it in NavigationStack { DoneSheet(item: it) } }
        .sheet(item: $editItem) { it in NavigationStack { EditSheet(item: it) } }
    }

}

// MARK: - DoneSheet: layout

extension DoneSheet {

    // Layout part: body
    @ViewBuilder var body: some View {
        Form {
            TextField(Lf("Odometer (%@)", "\(Units.distLabel)"), text: $odo).keyboardType(.decimalPad)
            TextField(Lf("Cost (%@)", "\(store.vehicle.currency)"), text: $cost).keyboardType(.decimalPad)
            TextField("Workshop / parts / note", text: $note)
            Button("Save") {
                let o0 = Double(odo.replacingOccurrences(of: ",", with: ".")) ?? Units.dist(store.vehicle.odoKm)
                let o = Units.miles ? o0 / 0.621371 : o0
                if let i = store.maint.firstIndex(where: { $0.id == item.id }) { store.maint[i].lastKm = o; store.maint[i].lastDate = Date() }
                store.records.append(MaintRecord(name: item.name, date: Date(), odo: o, cost: Double(cost.replacingOccurrences(of: ",", with: ".")) ?? 0, note: note))
                if o > store.vehicle.odoKm { store.vehicle.odoKm = o }
                dismiss()
            }
        }
        .navigationTitle("Done: " + item.name).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .onAppear { odo = String(format: "%.0f", Units.dist(store.vehicle.odoKm)) }
    }

}

// MARK: - EditSheet: layout

extension EditSheet {

    // Layout part: body
    @ViewBuilder var body: some View {
        Form {
            TextField("Name", text: $name)
            TextField("Interval km (0 = none)", text: $km).keyboardType(.numberPad)
            TextField("Interval days (0 = none)", text: $days).keyboardType(.numberPad)
            TextField("Last done at km", text: $lastKm).keyboardType(.numberPad)
            DatePicker("Last done on", selection: $lastDate, displayedComponents: .date)
            Button("Save") {
                guard let i = store.maint.firstIndex(where: { $0.id == item.id }) else { return }
                if !name.trimmingCharacters(in: .whitespaces).isEmpty { store.maint[i].name = name }
                store.maint[i].intervalKm = Double(km) ?? store.maint[i].intervalKm
                store.maint[i].intervalDays = Int(days) ?? store.maint[i].intervalDays
                store.maint[i].lastKm = Double(lastKm) ?? store.maint[i].lastKm
                store.maint[i].lastDate = lastDate
                dismiss()
            }
        }
        .navigationTitle("Edit " + item.name).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .onAppear { name = item.name; km = String(format: "%.0f", item.intervalKm); days = String(item.intervalDays); lastKm = String(format: "%.0f", item.lastKm); lastDate = item.lastDate }
    }

}
