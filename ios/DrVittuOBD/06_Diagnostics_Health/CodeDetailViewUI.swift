// CodeDetailViewUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in CodeDetailView.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in CodeDetailView.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI

// MARK: - CodeDetailView: layout

extension CodeDetailView {

    // Layout part: body
    @ViewBuilder var body: some View {
        let sev = DtcDb.severity(code)
        let sevC = sev == 2 ? Theme.bad : sev == 1 ? Theme.warn : Theme.good
        let seen = store.dtcLog.filter { $0.code == code }.map { $0.date }.sorted(by: >)
        ScrollView {
            VStack(spacing: 10) {
                CardBox {
                    HStack(spacing: 12) {
                        IconBadge(icon: "exclamationmark.octagon.fill", color: sevC, size: 54)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(code.loc).font(.system(size: 28, weight: .heavy, design: .monospaced)).foregroundColor(.white)
                            Text(DtcDb.describe(code)).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                        }
                        Spacer()
                    }
                }
                HStack(spacing: 10) {
                    StatTile(icon: "square.stack.3d.up.fill", label: "System", value: String(DtcDb.category(code).prefix(28)), color: Theme.acc)
                    StatTile(icon: "gauge.with.needle", label: "Urgency", value: sev == 2 ? "Stop soon" : sev == 1 ? "Fix soon" : "Monitor", color: sevC)
                }
                SectionTitle(text: "What it means", icon: "info.circle.fill")
                CardBox { Text(meaning(sev)).font(.system(size: 14)).foregroundColor(.white) }
                if let rep = SmartAi.analyze([code], obd: obd, store: store).first {
                    SectionTitle(text: "AI ranked causes", icon: "brain.head.profile")
                    ForEach(rep.causes.prefix(4)) { c in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack { Text(c.name.loc).font(.system(size: 14, weight: .semibold)).foregroundColor(.white); Spacer(); Text("\(c.prob) %").bold().foregroundColor(Theme.acc) }
                            if let w = c.why { Text("Why: " + w).font(.system(size: 11)).foregroundColor(Theme.warn) }
                            ForEach(Array(c.steps.enumerated()), id: \.offset) { i, st in Text("\(i + 1). \(st)").font(.system(size: 12)).foregroundColor(Theme.dim) }
                            if !c.parts.isEmpty { Text(Lf("Parts: %@ · %@", "\(c.parts)", (c.diy ? "DIY possible" : "workshop").loc)).font(.system(size: 11)).foregroundColor(Theme.dim) }
                        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
                SectionTitle(text: "Likely causes & checks", icon: "wrench.and.screwdriver.fill")
                CardBox {
                    ForEach(causes, id: \.self) { s in
                        HStack(alignment: .top, spacing: 8) { Image(systemName: "checkmark.circle").foregroundColor(Theme.acc); Text(s.loc).foregroundColor(.white) }.font(.system(size: 14))
                    }
                }
                SectionTitle(text: "Related live data", icon: "waveform.path.ecg")
                if !obd.connected { CardBox { Text("Connect the adapter with the engine running to see the readings that relate to this code.").font(.system(size: 13)).foregroundColor(Theme.dim) } }
                else {
                    ForEach(related, id: \.1) { name, pid in
                        HStack {
                            Text(name.loc).foregroundColor(Theme.dim); Spacer()
                            Text(obd.values[pid].map { String(format: "%.1f %@", $0, Pids.byId[pid]?.unit ?? "") } ?? "not supported").foregroundColor(.white).bold()
                        }.font(.system(size: 14)).padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
                SectionTitle(text: "History", icon: "clock.arrow.circlepath")
                CardBox {
                    if seen.isEmpty { Text("Not seen on this car before.").font(.system(size: 13)).foregroundColor(Theme.dim) }
                    else {
                        Text(Lf("Seen on %@ day(s) · first %@ · last %@", "\(seen.count)", "\(seen.last!.text("dd MMM yyyy"))", "\(seen.first!.text("dd MMM yyyy"))")).font(.system(size: 13)).foregroundColor(.white)
                        if seen.count >= 3 { Text("Keeps coming back: clearing it will not fix it – repair the cause.").font(.system(size: 12)).foregroundColor(Theme.warn) }
                    }
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(code).navigationBarTitleDisplayMode(.inline)
    }

}
