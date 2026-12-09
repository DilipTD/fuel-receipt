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

    var related: [(String, UInt8)] {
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

    func meaning(_ sev: Int) -> String {
        let base = "The engine computer stored \(code): \(DtcDb.describe(code).lowercased())."
        switch sev {
        case 2: return base + " This can damage the engine, catalyst or safety systems. Drive gently and get it checked as soon as possible."
        case 1: return base + " The car is usually safe to drive, but economy, emissions or performance can suffer. Plan a repair soon."
        default: return base + " Usually not urgent. Re-check after a few drives; if it returns, inspect the related part."
        }
    }

    var causes: [String] {
        var o: [String] = []
        if let h = DtcDb.hint(code) { o += h.split(separator: ".").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        let d = DtcDb.describe(code).lowercased()
        if d.contains("circuit") || d.contains("signal") { o.append("Inspect the sensor connector and wiring for corrosion, loose pins or chafing") }
        if d.contains("sensor") { o.append("Compare the sensor reading with the live data below; replace the sensor only if wiring is good") }
        o.append("After the repair, clear the code and drive normally to confirm it does not return")
        return o
    }
}
