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
    @State var message = ""
    @State var confirmClear = false
    @State var open: Set<String> = []
    @State var pdf: PDFItem?
    @State var showCode = false
    @State var codeText = ""
    @State var showHistory = false
    @State var showFreeze = false
    @State var lookup: String?

    func run(_ ids: [String]) { Task { await obd.runSuite(ids, store: store) } }

    static func kindName(_ k: String) -> String { k == "Pending" ? "Temporary (pending)" : (k == "Permanent" ? "Permanent" : "Stored (confirmed)") }
    static func kindHelp(_ k: String) -> String {
        if k == "Pending" { return "Seen once or twice but not confirmed yet. Often disappears by itself if the fault does not come back; if it returns it becomes a stored code." }
        if k == "Permanent" { return "Kept by the car itself. A scanner cannot clear it: it goes only after the repair and after the car passes its own self-test during normal driving." }
        return "Confirmed fault. The check-engine lamp is usually on. Repair the cause, then clear the code and drive to confirm it does not return."
    }

    func solution(_ c: String, _ reps: [SmartAi.Report]) -> String {
        if let top = reps.first(where: { $0.code == c })?.causes.first {
            return "Solution: " + top.name + " – " + top.steps.prefix(2).joined(separator: "; ")
        }
        return "Solution: " + (DtcDb.hint(c) ?? "Have it checked at a workshop.")
    }

    func rawText() -> String {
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

    func makePdf() {
        let res = obd.suite.isEmpty ? [TestResult(id: "none", name: "No tests run yet", icon: "info.circle", status: -1, lines: ["Run the full AI scan first for a complete report."])] : obd.suite
        let t = DiagSuite.text(res, obd, store, obd.suiteTime)
        if let u = DiagSuite.pdf(t, name: "Diagnosis_\(Date().text("yyyyMMdd_HHmm")).pdf") { pdf = PDFItem(url: u) }
    }

    func sevMark(_ s: Int) -> String { s >= 2 ? "🔴 " : (s == 1 ? "🟠 " : "ℹ️ ") }

}

struct HealthView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var store: Store

    var list: [Finding] { Health.analyze(obd.values, engineOn: obd.engineOn) }

    var report: String {
        var s = "Dr. Vittu OBD – health report\n\(store.vehicle.name) · \(Units.distText(store.vehicle.odoKm, 0)) · \(Date().text("dd MMM yyyy HH:mm"))\n\nHealth score: \(Health.score(list)) / 100\n"
        for f in list { s += "\n• \(f.title)" + (f.detail.isEmpty ? "" : "\n   \(f.detail)") }
        if !obd.dtcs.isEmpty { s += "\n\nFault codes:\n" + obd.dtcs.map { "• \($0) – \(DtcDb.describe($0))" }.joined(separator: "\n") }
        if !obd.vin.isEmpty { s += "\n\nVIN: \(obd.vin)" }
        return s
    }

}
