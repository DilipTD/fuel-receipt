// MqttUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in Mqtt.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in Mqtt.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import Foundation
import Network
import SwiftUI
import CoreLocation
import UIKit

// MARK: - MqttSettingsSection: layout

extension MqttSettingsSection {

    // Layout part: body
    @ViewBuilder var body: some View {
        Section {
            Toggle("Send data to web dashboard", isOn: $on).onChange(of: on) { _, _ in save() }
            TextField("Broker address", text: $host).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit { save() }
            HStack { Text("Port"); Spacer(); TextField("1883", text: $port).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(maxWidth: 90).onSubmit { save() } }
            Toggle("Use TLS", isOn: $tls).onChange(of: tls) { _, _ in save() }
            TextField("Username", text: $user).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit { save() }
            SecureField("Password", text: $pass).onSubmit { save() }
            TextField("Topic prefix", text: $base).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit { save() }
            Stepper("Update every \(sec) s", value: $sec, in: 1...60).onChange(of: sec) { _, _ in save() }
            Toggle("Home Assistant discovery", isOn: $ha).onChange(of: ha) { _, _ in save() }
            HStack { Text("Topic"); Spacer(); Text(m.root.loc).font(.system(size: 12)).foregroundColor(.secondary).textSelection(.enabled) }
            HStack { Text("Status"); Spacer(); Text(m.status.loc).font(.system(size: 13)).foregroundColor(.secondary).multilineTextAlignment(.trailing) }
            Button("Save & test connection") { save(); m.test { r in Task { @MainActor in result = r } } }
            if !result.isEmpty { Text(result.loc).font(.footnote).foregroundColor(.secondary) }
        } header: { Text("Web dashboard (MQTT)") } footer: { Text("Publishes live readings, drives, fill-ups, service and location to your MQTT broker, and applies settings changed from the dashboard. Free public brokers are shared by everyone, so keep the topic prefix secret.") }
    }

}
