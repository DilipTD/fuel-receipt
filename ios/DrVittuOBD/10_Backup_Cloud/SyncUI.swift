// SyncUI.swift
//
// SCREEN LAYOUT (graphics) for the "Phone sync" section defined in Sync.swift.
// Everything in this file is only about how the section LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (key creation, broker settings, the sync engine) stay in Sync.swift – change the look here safely.

import Foundation
import SwiftUI
import UIKit

// MARK: - SyncSettingsSection: layout

extension SyncSettingsSection {

    // Layout part: body
    @ViewBuilder var body: some View {
        Section {
            // status line
            HStack { Text("Status"); Spacer(); Text(e.status.loc).font(.system(size: 13)).foregroundColor(.secondary).multilineTextAlignment(.trailing) }
            if SyncCrypto.norm(key).isEmpty {
                // no key yet: create one here, or join with the key shown on the other phone
                Button("Create sync key (first phone)") { create() }
                TextField("XXXX-XXXX-XXXX-XXXX", text: $join).textInputAutocapitalization(.characters).autocorrectionDisabled()
                Button("Join with this key") { joinNow() }.disabled(SyncCrypto.norm(join).count < 12)
            } else {
                // key is set: show it, let the user copy / share it, switch sync on or off
                HStack { Text("Sync key"); Spacer(); Text(SyncCrypto.pretty(key)).font(.system(size: 14, design: .monospaced)).textSelection(.enabled) }
                Button(copied ? "Copied ✓" : "Copy key") { UIPasteboard.general.string = SyncCrypto.pretty(key); copied = true }
                ShareLink(item: "Dr. Vittu OBDII sync key: " + SyncCrypto.pretty(key)) { Label("Share key", systemImage: "square.and.arrow.up") }
                Toggle("Phone sync is on", isOn: $on).onChange(of: on) { _, v in SyncPrefs.on = v; SyncEngine.shared.apply() }
                Button("Sync now") { SyncEngine.shared.apply() }
                Button("Resend everything") { SyncEngine.shared.resendAll() }   // send every record again
                Button("Use another key", role: .destructive) { forget() }
            }
            // broker settings (the free public broker works with no sign-up)
            TextField("Broker address", text: $host).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit { saveBroker() }
            HStack { Text("Port"); Spacer(); TextField("8883", text: $port).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(maxWidth: 90).onSubmit { saveBroker() } }
            TextField("Username (optional)", text: $user).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit { saveBroker() }
            SecureField("Password (optional)", text: $pass).onSubmit { saveBroker() }
            Button("Save broker settings") { saveBroker() }
        } header: { Text("Phone sync (iPhone ⇄ Android)") } footer: { Text("Keeps drives with routes, fill-ups, service records and your car's settings the same on your iPhone and Android phone. Enter the same key on both. Data is encrypted with the key before it leaves the phone. It syncs the car that is open on each phone.") }
    }

}
