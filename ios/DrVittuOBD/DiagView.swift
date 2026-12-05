// ═══════════════════════════════════════════════════════════
// FILE: DiagView.swift
// WHAT: Diagnosis screen (read/clear codes, freeze frame, readiness monitors), PDF share
//        helpers and the Health view.
// DEBUG: ShareSheet and PDFItem are used by many screens to share a file. Read/clear codes call
//        OBDManager.
// ═══════════════════════════════════════════════════════════

import SwiftUI

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

struct PDFItem: Identifiable { let id = UUID(); let url: URL }

struct DiagView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var store: Store
    @State private var message = ""
    @State private var confirmClear = false
    @State private var open: Set<String> = []
    @State private var pdf: PDFItem?
    @State private var showCode = false
    @State private var codeText = ""
    @State private var showHistory = false
    @State private var showFreeze = false
    @State private var lookup: String?

    private func run(_ ids: [String]) { Task { await obd.runSuite(ids, store: store) } }

    var body: some View {
        let res = obd.suite
        let (verdict, vs) = DiagSuite.verdict(res)
        ScrollView {
            VStack(spacing: 10) {
                if !obd.connected {
                    HStack(spacing: 12) {
                        IconBadge(icon: "exclamationmark.triangle.fill", color: Theme.warn, size: 40)
                        Text("Connect to the adapter first (Home › tap the car card).").font(.system(size: 13)).foregroundColor(.white)
                        Spacer()
                    }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                Button { run(DiagSuite.tests.map { $0.id }) } label: { big("Full AI scan · all tests", "sparkles", Theme.violet) }.disabled(!obd.connected || obd.busy)
                Button { makePdf() } label: { big("Generate full report (PDF)", "doc.richtext", Theme.card) }
                if !obd.suiteProgress.isEmpty {
                    HStack { ProgressView().tint(Theme.acc); Text(obd.suiteProgress.loc).font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.acc); Spacer() }
                }
                Text("Best result: engine warm and idling, car stationary.").font(.system(size: 11.5)).foregroundColor(Theme.dim).frame(maxWidth: .infinity, alignment: .leading)

                if !res.isEmpty { summary(res, verdict, vs) }

                SectionTitle(text: "Run a single test", icon: "viewfinder")
                let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(DiagSuite.tests) { t in
                        Button { run([t.id]) } label: { TileLabel(icon: t.icon, title: t.name, color: t.color) }.buttonStyle(.plain).disabled(!obd.connected || obd.busy)
                    }
                }

                if !res.isEmpty {
                    SectionTitle(text: "Test results", icon: "chart.bar.fill")
                    ForEach(res) { t in result(t) }
                }

                SectionTitle(text: "More tools", icon: "wrench.and.screwdriver.fill")
                HStack(spacing: 10) {
                    Button { showCode = true } label: { small("Analyze a code", Theme.card) }
                    Button { showHistory = true } label: { small("Code history", Theme.card) }
                }
                HStack(spacing: 10) {
                    Button { Task { await obd.deepScan() } } label: { small("Deep scan (UDS)", Theme.violet) }.disabled(!obd.connected || obd.busy)
                    Button { Task { await obd.readFreezeFrame(); showFreeze = true } } label: { small("Freeze frame", Theme.acc) }.disabled(!obd.connected || obd.busy)
                }
                HStack(spacing: 10) {
                    NavigationLink { HealthView() } label: { small("Health analysis", Theme.good) }
                    NavigationLink { AiDiagnosisView() } label: { small("AI diagnosis", Theme.violet) }
                }
                HStack(spacing: 10) {
                    NavigationLink { BatteryView() } label: { small("Battery AI", Theme.good) }
                    NavigationLink { EmissionView() } label: { small("Emission readiness", Theme.cyan) }
                }
                if !obd.suiteProgress.isEmpty && obd.busy { Text(obd.suiteProgress.loc).font(.system(size: 13)).foregroundColor(Theme.dim).frame(maxWidth: .infinity, alignment: .leading) }
                if !obd.uds.isEmpty {
                    SectionTitle(text: "Deep scan – modules", icon: "cpu.fill")
                    ForEach(obd.uds) { m in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                IconBadge(icon: m.codes.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill", color: m.codes.isEmpty ? (m.status.hasPrefix("0") ? Theme.good : Theme.dim) : Theme.warn, size: 36)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(m.module) (\(m.header))").font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                                    Text(m.status.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
                                }
                                Spacer()
                            }
                            ForEach(Array(m.codes.enumerated()), id: \.offset) { _, c in
                                NavigationLink { CodeDetailView(code: c.code) } label: {
                                    HStack { Text(c.code.loc).font(.system(size: 14, weight: .bold, design: .monospaced)).foregroundColor(Theme.warn); Text(DtcDb.describe(c.code)).font(.system(size: 12)).foregroundColor(.white).lineLimit(2); Spacer(); Image(systemName: "chevron.right").foregroundColor(Theme.dim) }
                                }.buttonStyle(.plain)
                                Text(c.status.loc).font(.system(size: 11)).foregroundColor(Theme.dim)
                            }
                        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    Text("FTB = failure-type byte. 'history' = stored but not failing now. ABS, airbag and body modules on many cars use other addresses.").font(.system(size: 11)).foregroundColor(Theme.dim)
                }
                HStack(spacing: 10) {
                    Button { Task { await obd.scanCodes() } } label: { small("Read DTCs", Theme.acc) }.disabled(!obd.connected || obd.busy)
                    Button { confirmClear = true } label: { small("Clear DTCs", Theme.bad) }.disabled(!obd.connected || obd.busy)
                }
                if !message.isEmpty { Text(message.loc).font(.system(size: 13)).foregroundColor(Theme.warn).frame(maxWidth: .infinity, alignment: .leading) }

                SectionTitle(text: "Fault code root-cause analysis", icon: "shield.fill")
                rootCause

                if obd.lastScan != nil {
                    SectionTitle(text: "Fault codes", icon: "exclamationmark.octagon.fill")
                    if obd.dtcs.isEmpty && obd.pending.isEmpty { row("checkmark.circle.fill", Theme.good, "No stored fault codes", "Scanned " + (obd.lastScan?.text("HH:mm:ss") ?? "")) }
                    ForEach(obd.dtcs, id: \.self) { c in NavigationLink { CodeDetailView(code: c) } label: { row("exclamationmark.octagon.fill", Theme.bad, c, DtcDb.describe(c)) }.buttonStyle(.plain) }
                    ForEach(obd.pending, id: \.self) { c in NavigationLink { CodeDetailView(code: c) } label: { row("clock.badge.exclamationmark", Theme.warn, "Pending " + c, DtcDb.describe(c)) }.buttonStyle(.plain) }
                    ForEach(obd.permanent, id: \.self) { c in NavigationLink { CodeDetailView(code: c) } label: { row("lock.fill", Theme.bad, "Permanent " + c, DtcDb.describe(c)) }.buttonStyle(.plain) }
                }
                SectionTitle(text: "Raw output", icon: "terminal.fill")
                Text(rawText()).font(.system(size: 12.5, design: .monospaced)).foregroundColor(.white).textSelection(.enabled)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14))
                ShareLink(item: rawText() + "\n\nDr. Vittu OBDII Pro – software developed by Dilip Kumar TD") { small("Share raw output", Theme.card) }
                if !obd.vin.isEmpty {
                    CardBox {
                        Text("VIN").font(.system(size: 12)).foregroundColor(Theme.dim)
                        Text(obd.vin.loc).font(.system(size: 16, weight: .bold, design: .monospaced)).foregroundColor(.white).textSelection(.enabled)
                    }
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Diagnose").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Clear all fault codes and switch off the check-engine lamp?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear codes", role: .destructive) {
                Task { let ok = await obd.clearCodes(); message = ok ? "Codes cleared. If the fault is still there they will return." : "The car did not confirm – try again with the ignition on." }
            }
            Button("Clear OBD + engine & gearbox modules (UDS)", role: .destructive) { Task { message = await obd.clearModules(); obd.uds = [] } }
        }
        .sheet(item: $pdf) { ShareSheet(items: [$0.url]) }
        .alert("Analyze a code", isPresented: $showCode) {
            TextField("e.g. P0420", text: $codeText).textInputAutocapitalization(.characters)
            Button("Analyze") { let c = codeText.trimmingCharacters(in: .whitespaces).uppercased(); if c.count == 5 { lookup = c } else { message = "Enter a 5-character code like P0420." } }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showHistory) { history }
        .navigationDestination(isPresented: Binding(get: { lookup != nil }, set: { if !$0 { lookup = nil } })) { CodeDetailView(code: lookup ?? "P0000") }
        .sheet(isPresented: $showFreeze) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Freeze frame").font(.system(size: 20, weight: .bold)).foregroundColor(.white)
                ForEach(obd.freeze, id: \.self) { Text($0).font(.system(size: 14)).foregroundColor(.white) }
                Spacer()
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(Theme.bg.ignoresSafeArea()).presentationDetents([.medium])
        }
    }

    private static func kindName(_ k: String) -> String { k == "Pending" ? "Temporary (pending)" : (k == "Permanent" ? "Permanent" : "Stored (confirmed)") }
    private static func kindHelp(_ k: String) -> String {
        if k == "Pending" { return "Seen once or twice but not confirmed yet. Often disappears by itself if the fault does not come back; if it returns it becomes a stored code." }
        if k == "Permanent" { return "Kept by the car itself. A scanner cannot clear it: it goes only after the repair and after the car passes its own self-test during normal driving." }
        return "Confirmed fault. The check-engine lamp is usually on. Repair the cause, then clear the code and drive to confirm it does not return."
    }

    private func solution(_ c: String, _ reps: [SmartAi.Report]) -> String {
        if let top = reps.first(where: { $0.code == c })?.causes.first {
            return "Solution: " + top.name + " – " + top.steps.prefix(2).joined(separator: "; ")
        }
        return "Solution: " + (DtcDb.hint(c) ?? "Have it checked at a workshop.")
    }

    private func kindCard(_ k: String, _ cs: [String], _ reps: [SmartAi.Report]) -> some View {
        let kc: Color = k == "Pending" ? Theme.warn : (k == "Permanent" ? Theme.bad : Theme.orange)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(DiagView.kindName(k)).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                Spacer()
                Pill(text: cs.isEmpty ? "none" : "\(cs.count)", color: cs.isEmpty ? Theme.good : kc)
            }
            Text(DiagView.kindHelp(k)).font(.system(size: 11.5)).foregroundColor(Theme.dim)
            ForEach(cs, id: \.self) { c in
                NavigationLink { CodeDetailView(code: c) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c + "  ·  " + DtcDb.describe(c)).font(.system(size: 14, weight: .bold)).foregroundColor(kc).multilineTextAlignment(.leading)
                        Text(solution(c, reps)).font(.system(size: 12.5)).foregroundColor(Color(white: 0.84)).multilineTextAlignment(.leading)
                    }.padding(.top, 6)
                }.buttonStyle(.plain)
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder private var rootCause: some View {
        let all: [String] = obd.dtcs + obd.pending + obd.permanent
        let recent: [String] = Array(Set(store.dtcLog.filter { Date().timeIntervalSince($0.date) < 30 * 86400 }.map { $0.code })).sorted()
        let codes: [String] = all.isEmpty ? recent : all
        let reps = SmartAi.analyze(codes, obd: obd, store: store)
        if codes.isEmpty {
            row("shield.fill", Theme.good, "No fault codes", "Tap Read DTCs or the full AI scan to check the car, or analyze a code you already have.")
        } else {
            if obd.lastScan != nil {
                kindCard("Stored", obd.dtcs, reps)
                kindCard("Pending", obd.pending, reps)
                kindCard("Permanent", obd.permanent, reps)
            }
            if let rc = SmartAi.rootCause(reps) { row("checkmark.seal.fill", Theme.violet, "Most likely common cause", rc) }
            NavigationLink { AiDiagnosisView() } label: { small("Open AI root-cause analysis (\(reps.count))", Theme.violet) }
        }
    }

    private func rawText() -> String {
        var s = obd.milOn ? "Check-engine lamp: ON\n" : "Check-engine lamp: off\n"
        if obd.lastScan == nil { s += "\nNo scan yet – tap Read DTCs." }
        else {
            let groups: [(String, [String])] = [("Stored", obd.dtcs), ("Pending", obd.pending), ("Permanent", obd.permanent)]
            var total = 0
            for (k, l) in groups {
                total += l.count
                s += "\n■ " + DiagView.kindName(k) + " codes: \(l.count)\n"
                for c in l {
                    s += "  " + c + "  " + DtcDb.describe(c) + "\n"
                    if let h = DtcDb.hint(c) { s += "     💡 Solution: " + h + "\n" }
                }
            }
            if total == 0 { s += "\nNo OBD fault codes stored. 👍\n" }
        }
        for m in obd.uds {
            s += "\n■ " + m.module + " (" + m.header + "): " + m.status + "\n"
            for c in m.codes { s += "  " + c.code + "  " + DtcDb.describe(c.code) + " · " + c.status + "\n" }
        }
        if !obd.freeze.isEmpty { s += "\nFreeze frame:\n" + obd.freeze.joined(separator: "\n") + "\n" }
        if !obd.vin.isEmpty { s += "\nVIN: " + obd.vin }
        s += "\n\nTip: 'Deep scan (UDS)' reads manufacturer codes inside engine, gearbox and other modules."
        return s
    }

    private var history: some View {
        let g = Dictionary(grouping: store.dtcLog, by: { $0.code })
        return ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Code history").font(.system(size: 20, weight: .bold)).foregroundColor(.white)
                if g.isEmpty { Text("No fault codes have been recorded yet.").font(.system(size: 14)).foregroundColor(Theme.dim) }
                ForEach(g.keys.sorted(), id: \.self) { c in
                    row("exclamationmark.triangle.fill", Theme.warn, c + " · seen \(g[c]!.count)×", DtcDb.describe(c) + " · last " + (g[c]!.map { $0.date }.max()?.text("dd MMM yyyy") ?? ""))
                }
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }.background(Theme.bg.ignoresSafeArea()).presentationDetents([.medium, .large])
    }

    private func makePdf() {
        let res = obd.suite.isEmpty ? [TestResult(id: "none", name: "No tests run yet", icon: "info.circle", status: -1, lines: ["Run the full AI scan first for a complete report."])] : obd.suite
        let t = DiagSuite.text(res, obd, store, obd.suiteTime)
        if let u = DiagSuite.pdf(t, name: "Diagnosis_\(Date().text("yyyyMMdd_HHmm")).pdf") { pdf = PDFItem(url: u) }
    }

    private func big(_ t: String, _ icon: String, _ c: Color) -> some View {
        Label(t.loc, systemImage: icon).font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 14)
            .background(c).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 14))
    }
    private func small(_ t: String, _ c: Color) -> some View {
        Text(t.loc).font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12).background(c).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
    }
    private func row(_ icon: String, _ c: Color, _ t: String, _ d: String) -> some View {
        HStack(spacing: 12) {
            IconBadge(icon: icon, color: c, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.loc).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                Text(d.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
            }
            Spacer()
        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func summary(_ res: [TestResult], _ verdict: String, _ vs: Int) -> some View {
        let c = DiagSuite.statusColor(vs)
        let acts = DiagSuite.actions(res)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Pill(text: "AI", color: Theme.violet)
                Text(verdict.loc).font(.system(size: 17, weight: .bold)).foregroundColor(c)
                Spacer()
            }
            Text(Lf("%@ of %@ tests ran · %@ OK · %@ attention · %@ problem · ", "\(res.filter { $0.status >= 0 }.count)", "\(res.count)", "\(res.filter { $0.status == 0 }.count)", "\(res.filter { $0.status == 1 }.count)", "\(res.filter { $0.status == 2 }.count)") + (obd.suiteTime?.text("dd MMM HH:mm") ?? ""))
                .font(.system(size: 11.5)).foregroundColor(Theme.dim)
            if !acts.isEmpty {
                Text("What to do").font(.system(size: 13, weight: .bold)).foregroundColor(.white).padding(.top, 6)
                ForEach(Array(acts.enumerated()), id: \.offset) { i, a in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) { Pill(text: a.sev >= 2 ? "NOW" : "SOON", color: a.sev >= 2 ? Theme.bad : Theme.warn); Text("\(i + 1). \(a.title)").font(.system(size: 13, weight: .bold)).foregroundColor(.white) }
                        Text("Solution: " + a.fix).font(.system(size: 12.5)).foregroundColor(Color(white: 0.84))
                    }.padding(.top, 4)
                }
            }
            HStack(spacing: 10) {
                ShareLink(item: DiagSuite.text(res, obd, store, obd.suiteTime)) { small("Share report", Theme.violet) }
                Button { makePdf() } label: { small("Save PDF", Theme.card) }
            }.padding(.top, 8)
            Text("On-device rules on live ECU data. A guide – confirm with tests before replacing parts.").font(.system(size: 11)).foregroundColor(Theme.dim)
        }
        .padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(c.opacity(0.5), lineWidth: 1))
    }

    private func sevMark(_ s: Int) -> String { s >= 2 ? "🔴 " : (s == 1 ? "🟠 " : "ℹ️ ") }

    private func result(_ t: TestResult) -> some View {
        let c = DiagSuite.statusColor(t.status)
        let expanded = open.contains(t.id) || t.status >= 1
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                IconBadge(icon: t.icon, color: c, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.name.loc).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                    Text(t.status == 2 ? "Problem" : t.status == 1 ? "Needs attention" : t.status == 0 ? "OK" : "No data").font(.system(size: 12, weight: .semibold)).foregroundColor(c)
                }
                Spacer()
                Image(systemName: expanded ? "chevron.up" : "chevron.down").foregroundColor(Theme.dim)
            }
            if expanded {
                ForEach(t.lines, id: \.self) { Text($0).font(.system(size: 12)).foregroundColor(Theme.dim) }
                ForEach(t.findings) { f in
                    Text(sevMark(f.sev) + f.title).font(.system(size: 13, weight: .bold)).foregroundColor(.white).padding(.top, 4)
                    if !f.fix.isEmpty && f.sev >= 1 { Text(f.fix.loc).font(.system(size: 12)).foregroundColor(Theme.dim) }
                }
            }
        }
        .padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture { if open.contains(t.id) { open.remove(t.id) } else { open.insert(t.id) } }
    }
}

struct HealthView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var store: Store

    private var list: [Finding] { Health.analyze(obd.values, engineOn: obd.engineOn) }

    private var report: String {
        var s = "Dr. Vittu OBD – health report\n\(store.vehicle.name) · \(Units.distText(store.vehicle.odoKm, 0)) · \(Date().text("dd MMM yyyy HH:mm"))\n\nHealth score: \(Health.score(list)) / 100\n"
        for f in list { s += "\n• \(f.title)" + (f.detail.isEmpty ? "" : "\n   \(f.detail)") }
        if !obd.dtcs.isEmpty { s += "\n\nFault codes:\n" + obd.dtcs.map { "• \($0) – \(DtcDb.describe($0))" }.joined(separator: "\n") }
        if !obd.vin.isEmpty { s += "\n\nVIN: \(obd.vin)" }
        return s
    }

    private func row(_ it: HealthItem) -> some View {
        let c = CarHealth.color(it.status)
        return HStack(spacing: 12) {
            IconBadge(icon: it.icon, color: c, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(it.name.loc).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                Text(it.detail.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
            }
            Spacer()
        }
        .padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    var body: some View {
        let items = CarHealth.items(obd, store)
        let score = CarHealth.score(items)
        let worst = items.filter { $0.status >= 1 }.sorted { $0.status > $1.status }
        ScrollView {
            VStack(spacing: 10) {
                SectionTitle(text: "Car health", icon: "shield.fill")
                CarHealthView(items: items, score: score)
                if worst.isEmpty && score >= 0 {
                    row(HealthItem(name: "Everything looks healthy", icon: "checkmark.circle.fill", status: 0, detail: "No warnings from live data or fault codes."))
                }
                ForEach(worst) { row($0) }
                if score < 0 {
                    CardBox { Text("Connect to the car to fill in live readings.").font(.system(size: 13)).foregroundColor(Theme.dim) }
                }
                SectionTitle(text: "All systems", icon: "square.grid.2x2.fill")
                ForEach(items) { row($0) }
                if !list.filter({ $0.level > 0 }).isEmpty {
                    SectionTitle(text: "What to check", icon: "wrench.and.screwdriver.fill")
                    ForEach(list.filter { $0.level > 0 }) { f in
                        CardBox {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(f.title.loc).font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                                if !f.detail.isEmpty { Text(f.detail.loc).font(.system(size: 13)).foregroundColor(Theme.dim) }
                            }
                        }
                    }
                }
                ShareLink(item: report) {
                    Label("Share report", systemImage: "square.and.arrow.up").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Car health")
        .navigationBarTitleDisplayMode(.inline)
    }
}
