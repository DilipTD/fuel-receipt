// ExportDataUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in ExportData.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in ExportData.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import UniformTypeIdentifiers

// MARK: - ExportSections: layout

extension ExportSections {

    // Layout part: body
    @ViewBuilder var body: some View {
        Group {
            Section {
                Button { if let u = store.backupCar(Garage.activeId, tracks: true) { share = PDFItem(url: u) } else { say("Could not create the backup.") } } label: { Label("Full Backup", systemImage: "doc.fill") }
                Button { pickCars = true } label: { Label("Vehicle Backup", systemImage: "car.fill") }
            } header: { Label("Quick backup", systemImage: "externaldrive.fill") } footer: { Text("Full Backup saves all trips, GPS data, fuel, maintenance and expenses. Vehicle Backup lets you pick vehicles.".loc) }

            Section {
                NavigationLink { AutoExportView() } label: {
                    HStack { Label("Export When a Trip Ends", systemImage: "arrow.triangle.2.circlepath"); Spacer(); Text((AutoExport.on ? "On" : "Off").loc).foregroundColor(.secondary) }
                }
            } header: { Label("Automatic Export", systemImage: "clock.arrow.circlepath") } footer: { Text("Save a copy of every trip to a folder the moment it ends.".loc) }

            ForEach(ExportKind.allCases) { k in
                Section {
                    Button { go(k, pdf: false) } label: { Label("Export as CSV", systemImage: "tablecells") }
                    Button { go(k, pdf: true) } label: { Label("Export as PDF", systemImage: "doc.richtext") }
                } header: { Label(k.title.loc, systemImage: k.icon) } footer: { if k == .obd { Text("Per-trip engine data from your OBD adapter. Only trips recorded with an adapter are included.".loc) } }
            }
        }
        .sheet(item: $share) { ShareSheet(items: [$0.url]) }
        .sheet(isPresented: $pickCars) { NavigationStack { CarBackupPicker { urls in pickCars = false; if let u = urls.first { share = PDFItem(url: u); if urls.count > 1 { say("Share each file in turn: \(urls.count) backups were created.") } } } } }
        .alert("Export", isPresented: $showMsg) { Button("OK", role: .cancel) {} } message: { Text(msg.loc) }
    }

}

// MARK: - CarBackupPicker: layout

extension CarBackupPicker {

    // Layout part: body
    @ViewBuilder var body: some View {
        List {
            Section {
                ForEach(Garage.list()) { c in
                    Button { if sel.contains(c.id) { sel.remove(c.id) } else { sel.insert(c.id) } } label: {
                        HStack { Image(systemName: sel.contains(c.id) ? "checkmark.circle.fill" : "circle").foregroundColor(Theme.acc); Text(c.name).foregroundColor(.primary); Spacer() }
                    }
                }
            } header: { Text("Choose vehicles".loc) }
            Section { Toggle("Include GPS tracks (bigger file)".loc, isOn: $tracks) }
        }
        .navigationTitle("Vehicle Backup".loc).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) { Button("Cancel".loc) { done([]) } }
            ToolbarItem(placement: .navigationBarTrailing) { Button("Back up".loc) { done(sel.compactMap { store.backupCar($0, tracks: tracks) }) }.disabled(sel.isEmpty) }
        }
    }

}

// MARK: - AutoExportView: layout

extension AutoExportView {

    // Layout part: body
    @ViewBuilder var body: some View {
        Form {
            Section {
                Toggle("Export When a Trip Ends".loc, isOn: $on)
            } footer: { Text("Every trip is saved to the folder below as soon as it ends – after a normal stop, a manual stop or a lost connection.".loc) }
            Section {
                Toggle("CSV (summary)".loc, isOn: $csv).onChange(of: csv) { _, _ in save() }
                Toggle("GPX (route)".loc, isOn: $gpx).onChange(of: gpx) { _, _ in save() }
                Toggle("PDF (summary)".loc, isOn: $pdf).onChange(of: pdf) { _, _ in save() }
            } header: { Text("Files".loc) }
            Section {
                Button { picking = true } label: { HStack { Text("Folder".loc); Spacer(); Text(folder).foregroundColor(.secondary).lineLimit(1) } }
                if AutoExport.bookmark != nil { Button("Use the app folder instead".loc) { UserDefaults.standard.removeObject(forKey: "autoExportFolder"); folder = AutoExport.folderName } }
            } header: { Text("Where".loc) } footer: { Text("Choose any folder in Files, iCloud Drive or another cloud app. Without a choice, files go to the app's own AutoExport folder.".loc) }
        }
        .navigationTitle("Export When a Trip Ends".loc).navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { r in
            if case .success(let u) = r {
                let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
                if let b = try? u.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) { UserDefaults.standard.set(b, forKey: "autoExportFolder"); folder = u.lastPathComponent }
            }
        }
    }

}
