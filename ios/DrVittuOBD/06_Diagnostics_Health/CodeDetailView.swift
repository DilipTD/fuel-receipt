// ═══════════════════════════════════════════════════════════
// FILE: CodeDetailView.swift
// WHAT: Detail page of one fault code: meaning, system, urgency, causes, related live data,
//        history.
// DEBUG: Text comes from DtcDb (PidDB.swift) and SmartAi.swift.
// ═══════════════════════════════════════════════════════════

import SwiftUI

/// Per-code analysis: meaning, system, urgency, likely causes, related live data and history.
struct CodeDetailView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var store: Store
    let code: String

    private var related: [(String, UInt8)] {
        let c = code
        if c.hasPrefix("P017") || c.hasPrefix("P010") || c.hasPrefix("P0171") || c.hasPrefix("P0172") { return [("Short fuel trim", 0x06), ("Long fuel trim", 0x07), ("Air flow (MAF)", 0x10), ("Intake pressure", 0x0B)] }
        let tempCodes = ["P0115", "P0116", "P0117", "P0118", "P0119", "P0125", "P0126", "P0128", "P0217", "P0218"]
        if tempCodes.contains(c) || c.hasPrefix("P011") { return [("Coolant temperature", 0x05), ("Intake air temp", 0x0F)] }
        if c.hasPrefix("P012") || c.hasPrefix("P022") { return [("Throttle", 0x11), ("Engine load", 0x04)] }
        if c.hasPrefix("P013") || c.hasPrefix("P014") || c.hasPrefix("P015") { return [("O2 sensor B1S1", 0x14), ("Short fuel trim", 0x06)] }
        if c.hasPrefix("P03") { return [("Engine speed", 0x0C), ("Engine load", 0x04), ("Short fuel trim", 0x06)] }
        if c.hasPrefix("P042") || c.hasPrefix("P043") { return [("Catalyst temperature", 0x3C), ("O2 sensor B1S1", 0x14)] }
        if c.hasPrefix("P056") || c.hasPrefix("U") { return [("Battery voltage", 0x42)] }
        if c.hasPrefix("P050") { return [("Engine speed", 0x0C), ("Throttle", 0x11)] }
        return [("Engine speed", 0x0C), ("Coolant temperature", 0x05), ("Battery voltage", 0x42)]
    }

    var body: some View {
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

    private func meaning(_ sev: Int) -> String {
        let base = "The engine computer stored \(code): \(DtcDb.describe(code).lowercased())."
        switch sev {
        case 2: return base + " This can damage the engine, catalyst or safety systems. Drive gently and get it checked as soon as possible."
        case 1: return base + " The car is usually safe to drive, but economy, emissions or performance can suffer. Plan a repair soon."
        default: return base + " Usually not urgent. Re-check after a few drives; if it returns, inspect the related part."
        }
    }

    private var causes: [String] {
        var o: [String] = []
        if let h = DtcDb.hint(code) { o += h.split(separator: ".").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        let d = DtcDb.describe(code).lowercased()
        if d.contains("circuit") || d.contains("signal") { o.append("Inspect the sensor connector and wiring for corrosion, loose pins or chafing") }
        if d.contains("sensor") { o.append("Compare the sensor reading with the live data below; replace the sensor only if wiring is good") }
        o.append("After the repair, clear the code and drive normally to confirm it does not return")
        return o
    }
}
