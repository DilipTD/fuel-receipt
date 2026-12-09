// AlertsUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in Alerts.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in Alerts.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI

// MARK: - AlertsView: layout

extension AlertsView {

    // Layout part: body
    @ViewBuilder var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    StatTile(icon: "exclamationmark.octagon.fill", label: "Critical", value: "\(ac.log.filter { $0.level == 2 }.count)", color: Theme.bad)
                    StatTile(icon: "exclamationmark.triangle.fill", label: "Warnings", value: "\(ac.log.filter { $0.level == 1 }.count)", color: Theme.warn)
                    StatTile(icon: "info.circle.fill", label: "Info", value: "\(ac.log.filter { $0.level == 0 }.count)", color: Theme.acc)
                }
                Toggle("Car alerts (voice + notification)", isOn: Binding(get: { ac.enabled }, set: { ac.enabled = $0; if $0 { Notify.ask() } }))
                    .padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16)).foregroundColor(.white).tint(Theme.acc)
                if ac.log.isEmpty {
                    CardBox { Text("No alerts yet. Overheating, charging, low fuel, check-engine light and similar problems are logged here while the adapter is connected.").font(.system(size: 13)).foregroundColor(Theme.dim) }
                }
                ForEach(ac.log) { a in
                    HStack(alignment: .top, spacing: 12) {
                        IconBadge(icon: a.level == 2 ? "exclamationmark.octagon.fill" : a.level == 1 ? "exclamationmark.triangle.fill" : "info.circle.fill",
                                  color: a.level == 2 ? Theme.bad : a.level == 1 ? Theme.warn : Theme.acc, size: 38)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(a.title.loc).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                            Text(a.text.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
                            Text(a.t.text("dd MMM yyyy, HH:mm")).font(.system(size: 11)).foregroundColor(Theme.dim)
                        }
                        Spacer()
                    }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                if !ac.log.isEmpty { Button("Clear alert log", role: .destructive) { confirm = true }.padding(.top, 6) }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Alerts").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Clear all alerts?", isPresented: $confirm, titleVisibility: .visible) { Button("Clear", role: .destructive) { ac.clear() } }
    }

}

// MARK: - EmissionView: layout

extension EmissionView {

    // Layout part: body
    @ViewBuilder var body: some View {
        let r = EmissionAi.analyse(obd, store.vehicle)
        let col = r.level == 0 ? Theme.good : r.level == 1 ? Theme.warn : r.level == 2 ? Theme.bad : Theme.dim
        ScrollView {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    IconBadge(icon: r.level == 0 ? "leaf.fill" : "smoke.fill", color: col, size: 54)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(r.headline.loc).font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                        Text(r.detail.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
                    }
                    Spacer()
                }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                if !r.monitors.isEmpty {
                    SectionTitle(text: Lf("Readiness monitors (%@/%@ ready)", "\(r.monitors.filter { $0.ready }.count)", "\(r.monitors.count)"), icon: "checklist")
                    ForEach(r.monitors) { m in
                        HStack {
                            Image(systemName: m.ready ? "checkmark.circle.fill" : "clock.fill").foregroundColor(m.ready ? Theme.good : Theme.warn)
                            Text(m.name.loc).foregroundColor(.white)
                            Spacer()
                            Text(m.ready ? "Complete" : "Not ready").foregroundColor(m.ready ? Theme.good : Theme.warn).bold()
                        }.font(.system(size: 14)).padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
                if !r.extra.isEmpty { CardBox { ForEach(r.extra, id: \.self) { Text($0).font(.system(size: 13)).foregroundColor(.white) } } }
                if !r.tips.isEmpty {
                    SectionTitle(text: "How to get ready", icon: "lightbulb.fill")
                    CardBox { ForEach(r.tips, id: \.self) { t in HStack(alignment: .top, spacing: 8) { Image(systemName: "arrow.right.circle.fill").foregroundColor(Theme.acc); Text(t.loc).foregroundColor(.white) }.font(.system(size: 13)) } }
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Emission readiness").navigationBarTitleDisplayMode(.inline)
    }

}
