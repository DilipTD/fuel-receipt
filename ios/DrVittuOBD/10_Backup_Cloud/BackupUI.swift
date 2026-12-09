// BackupUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in Backup.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in Backup.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import CryptoKit
import CommonCrypto
import UniformTypeIdentifiers

// MARK: - BackupView: layout

extension BackupView {

    // Layout part: body
    @ViewBuilder var body: some View {
        Form {
            ExportSections()
            Section {
                Toggle(isOn: $parts.drives) { Label("Drives", systemImage: "point.topleft.down.curvedto.point.bottomright.up") }
                Toggle(isOn: $parts.tracks) { Label("GPS tracks (bigger file)", systemImage: "map") }.disabled(!parts.drives)
                Toggle(isOn: $parts.fuel) { Label("Fill-ups", systemImage: "fuelpump.fill") }
                Toggle(isOn: $parts.service) { Label("Service and records", systemImage: "wrench.and.screwdriver.fill") }
                Toggle(isOn: $parts.codes) { Label("Fault code history", systemImage: "exclamationmark.triangle.fill") }
                SecureField("Password (optional)", text: $password)
                Button { run(share: false) } label: { Label("Back up now", systemImage: "externaldrive.fill.badge.plus") }
                Button { run(share: true) } label: { Label("Back up and share / save to Files", systemImage: "square.and.arrow.up") }
            } header: { Label("Create backup", systemImage: "externaldrive.fill") } footer: { Text("Your vehicle settings are always included. A password encrypts the file (AES-256). Keep it safe – a lost password cannot be recovered.") }

            Section {
                Picker(selection: $auto) {
                    Text("Off").tag("off"); Text("Daily").tag("daily"); Text("Weekly").tag("weekly")
                } label: { Label("Automatic backup", systemImage: "clock.arrow.circlepath") }
                Stepper(Lf("Keep last %@ copies", "\(keep)"), value: $keep, in: 3...30)
            } header: { Label("Schedule", systemImage: "calendar") } footer: { Text("Automatic copies are made when the app opens and are not password protected. They stay on this iPhone; share one to Files or iCloud Drive to keep it off the phone.") }

            Section {
                if entries.isEmpty { Text("No saved backups yet.").foregroundColor(.secondary) }
                ForEach(entries) { e in
                    HStack {
                        Image(systemName: e.encrypted ? "lock.fill" : "doc.fill").foregroundColor(e.encrypted ? Theme.warn : Theme.acc)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.date.text("d MMM yyyy, HH:mm")).font(.system(size: 15, weight: .semibold))
                            Text(ByteCountFormatter.string(fromByteCount: Int64(e.size), countStyle: .file) + (e.url.lastPathComponent.contains("_auto_") ? " · auto" : "")).font(.footnote).foregroundColor(.secondary)
                        }
                        Spacer()
                        Menu {
                            Button { open(e) } label: { Label("Restore", systemImage: "arrow.uturn.backward") }
                            Button { share = PDFItem(url: e.url) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                            Button(role: .destructive) { try? FileManager.default.removeItem(at: e.url); refresh() } label: { Label("Delete", systemImage: "trash") }
                        } label: { Image(systemName: "ellipsis.circle").font(.system(size: 20)) }
                    }
                }
            } header: { Label("Saved backups", systemImage: "tray.full.fill") }

            Section {
                Picker("When restoring", selection: $merge) { Text("Merge (keep current data)").tag(true); Text("Replace everything").tag(false) }
                Button { importing = true } label: { Label("Restore from a file", systemImage: "square.and.arrow.down") }
            } header: { Label("Restore", systemImage: "arrow.uturn.backward.circle") } footer: { Text("Merge adds only what is missing, so nothing is duplicated. Replace swaps all drives, fill-ups and service data for the backup. Works with iPhone backups and Android .carobd files.") }
        }
        .scrollContentBackground(.hidden).background(Theme.bg.ignoresSafeArea())
        .keyboardDone()
        .navigationTitle("Backup & Export").navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
        .sheet(item: $share) { ShareSheet(items: [$0.url]) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .zip, .data, .item]) { r in
            if case .success(let u) = r {
                let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
                if let d = try? Data(contentsOf: u), !d.isEmpty { handle(d) } else { say("Could not read that file.") }
            }
        }
        .alert("Password", isPresented: $askPw) {
            SecureField("Password", text: $pw2)
            Button("Restore") { if let d = pending { handle(d, pw: pw2) }; pw2 = "" }
            Button("Cancel", role: .cancel) { pending = nil; pw2 = "" }
        } message: { Text("This backup is protected. Enter its password.") }
        .alert("Backup", isPresented: $showMsg) { Button("OK", role: .cancel) {} } message: { Text(msg.loc) }
    }

}
