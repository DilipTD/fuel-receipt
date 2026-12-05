// ═══════════════════════════════════════════════════════════
// FILE: DiagSuite.swift
// WHAT: Test suite for guided diagnostics (Fnd = finding, TestDef = one test, TestResult =
//        outcome).
// DEBUG: Add or change a test in DiagSuite; results are shown by DiagView.
// ═══════════════════════════════════════════════════════════

import Foundation
import SwiftUI
import UIKit
import CoreText

struct Fnd: Identifiable { let id = UUID(); let sev: Int; let title: String; let fix: String }   // sev 0 info, 1 warn, 2 bad

struct TestResult: Identifiable {
    var id: String
    var name: String
    var icon: String
    var status: Int          // -1 skipped / no data, 0 OK, 1 attention, 2 problem
    var lines: [String] = []
    var findings: [Fnd] = []
}

struct TestDef: Identifiable { let id: String; let name: String; let icon: String; let color: Color }

enum DiagSuite {
    static let tests: [TestDef] = [
        TestDef(id: "codes", name: "Fault codes", icon: "exclamationmark.triangle.fill", color: Theme.warn),
        TestDef(id: "ready", name: "Emission readiness", icon: "leaf.fill", color: Theme.good),
        TestDef(id: "fuel", name: "Fuel trims", icon: "fuelpump.fill", color: Theme.orange),
        TestDef(id: "cool", name: "Cooling system", icon: "thermometer.medium", color: Theme.cyan),
        TestDef(id: "air", name: "Air & ignition", icon: "wind", color: Theme.acc),
        TestDef(id: "o2", name: "O2 & catalyst", icon: "waveform.path.ecg", color: Theme.violet),
        TestDef(id: "batt", name: "Battery & charging", icon: "battery.100", color: Theme.good),
        TestDef(id: "idle", name: "Idle quality", icon: "gauge.with.dots.needle.67percent", color: Theme.pink),
        TestDef(id: "stab", name: "Live stability", icon: "chart.xyaxis.line", color: Theme.orange),
        TestDef(id: "trend", name: "History & trends", icon: "externaldrive.fill", color: Theme.cyan),
        TestDef(id: "info", name: "Vehicle info", icon: "info.circle.fill", color: Theme.acc),
    ]

    static func statusColor(_ s: Int) -> Color { s == 2 ? Theme.bad : s == 1 ? Theme.warn : s == 0 ? Theme.good : Theme.dim }

    private static func sample(_ l: ELMLink, _ pids: [UInt8], n: Int, gapMs: UInt64 = 250) async -> [UInt8: [Double]] {
        var out: [UInt8: [Double]] = [:]
        for _ in 0..<n {
            for p in pids { if let b = await l.pid(p, timeout: 1.5), let v = Pids.decode(p, b) { out[p, default: []].append(v) } }
            try? await Task.sleep(nanoseconds: gapMs * 1_000_000)
        }
        return out
    }
    private static func mean(_ a: [Double]) -> Double { a.isEmpty ? 0 : a.reduce(0, +) / Double(a.count) }
    private static func sd(_ a: [Double]) -> Double { let m = mean(a); return a.count < 2 ? 0 : (a.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(a.count)).squareRoot() }

    @MainActor static func run(_ id: String, _ l: ELMLink, _ obd: OBDManager, _ store: Store) async -> TestResult {
        let def = tests.first { $0.id == id }!
        var r = TestResult(id: id, name: def.name, icon: def.icon, status: -1)
        func f(_ sev: Int, _ t: String, _ fix: String = "") { r.findings.append(Fnd(sev: sev, title: t, fix: fix)); r.status = max(r.status, sev == 0 ? 0 : sev) }
        let sup = obd.supported

        switch id {
        case "codes":
            let st = await l.dtcs(mode: "03"), pe = await l.dtcs(mode: "07"), pm = await l.dtcs(mode: "0A")
            let mil = await l.milStatus()
            obd.dtcs = st; obd.pending = pe; if let m = mil { obd.milOn = m.0 }; obd.lastScan = Date(); store.logCodes(st + pe)
            r.status = 0
            r.lines = ["Stored: \(st.count) · Pending: \(pe.count) · Permanent: \(pm.count)", "Check-engine lamp: " + (mil.map { $0.0 ? "ON" : "off" } ?? "unknown")]
            for c in st { f(2, "\(c) – \(DtcDb.describe(c))", "Look up the code for your car, check the related sensor, wiring and connector, then clear and re-test.") }
            for c in pe { f(1, "Pending \(c) – \(DtcDb.describe(c))", "Seen once but not confirmed. Re-scan after a few drives.") }
            for c in pm { f(1, "Permanent \(c) – \(DtcDb.describe(c))", "Only goes away after the repair and a completed drive cycle.") }
            if mil?.0 == true && st.isEmpty { f(1, "Check-engine lamp is on but no code was stored", "Scan again with the engine running.") }
            if st.isEmpty && pe.isEmpty && pm.isEmpty { r.lines.append("No fault codes.") }

        case "ready":
            guard let b = await l.pid(0x01), b.count >= 4 else { r.lines = ["The car did not report readiness."]; return r }
            r.status = 0
            let names = ["Misfire", "Fuel system", "Components"]
            var incomplete: [String] = []
            for i in 0..<3 where b[1] & (1 << UInt8(i)) != 0 && b[1] & (1 << UInt8(4 + i)) != 0 { incomplete.append(names[i]) }
            let ext = ["Catalyst", "Heated catalyst", "Evap system", "Secondary air", "A/C", "O2 sensor", "O2 heater", "EGR"]
            for i in 0..<8 where b[2] & (1 << UInt8(i)) != 0 && b[3] & (1 << UInt8(i)) != 0 { incomplete.append(ext[i]) }
            r.lines = ["Monitors not ready: \(incomplete.count)"] + incomplete.map { "• \($0)" }
            if b[0] & 0x80 != 0 { f(2, "Check-engine lamp is on", "Read the fault codes first.") }
            else if !incomplete.isEmpty { f(1, "\(incomplete.count) emission monitor(s) not ready", "Drive normally for a few days (cold start, steady cruise, idle) before an emission test.") }
            else { f(0, "All emission monitors ready") }

        case "fuel":
            let s = await sample(l, [0x06, 0x07], n: 8)
            guard let st = s[0x06], let lt = s[0x07] else { r.lines = ["Fuel trims not available on this car."]; return r }
            r.status = 0
            r.lines = [String(format: "Short-term %.1f %% (swing %.1f)", mean(st), (st.max() ?? 0) - (st.min() ?? 0)), String(format: "Long-term %.1f %%", mean(lt))]
            let L = mean(lt)
            if abs(L) > 20 { f(2, String(format: "Long-term trim %+.0f %%", L), L > 0 ? "Running lean: check intake air leaks, MAF sensor, fuel pressure and injectors." : "Running rich: check injectors, air filter, O2 sensors and fuel pressure regulator.") }
            else if abs(L) > 10 { f(1, String(format: "Long-term trim %+.0f %%", L), L > 0 ? "Slightly lean – look for a vacuum leak or dirty MAF sensor." : "Slightly rich – check air filter and injectors.") }
            else { f(0, "Fuel trims normal") }
            if abs(mean(st)) > 15 { f(1, String(format: "Short-term trim %+.0f %%", mean(st)), "The computer is correcting hard – see the long-term trim advice.") }

        case "cool":
            guard let t = (await sample(l, [0x05], n: 3))[0x05].map(mean) else { r.lines = ["Coolant temperature not available."]; return r }
            r.status = 0; r.lines = [String(format: "Coolant %.0f °C", t)]
            if t >= 115 { f(2, "Engine overheating (\(Int(t)) °C)", "Stop safely. Check coolant level, radiator fan, thermostat and water pump.") }
            else if t >= 106 { f(1, "Coolant running hot (\(Int(t)) °C)", "Check the coolant level and that the radiator fan switches on.") }
            else if obd.engineOn && t < 70 { f(1, "Engine not at working temperature (\(Int(t)) °C)", "Run the test again after a 10 minute drive. If it never warms up, the thermostat may be stuck open.") }
            else { f(0, "Cooling normal") }

        case "air":
            let s = await sample(l, [0x04, 0x11, 0x0F, 0x0B, 0x0C, 0x0E], n: 4)
            guard !s.isEmpty else { r.lines = ["No air/ignition data available."]; return r }
            r.status = 0
            let rpm = mean(s[0x0C] ?? [])
            if let x = s[0x04] { r.lines.append(String(format: "Engine load %.0f %%", mean(x))) }
            if let x = s[0x11] { r.lines.append(String(format: "Throttle %.0f %%", mean(x))) }
            if let x = s[0x0F] { r.lines.append(String(format: "Intake air %.0f °C", mean(x))) }
            if let x = s[0x0B] { r.lines.append(String(format: "Intake pressure %.0f kPa", mean(x))) }
            if let x = s[0x0E] { r.lines.append(String(format: "Ignition advance %.1f°", mean(x))) }
            let idle = rpm > 300 && rpm < 1200
            if idle, let x = s[0x04], mean(x) > 45 { f(1, String(format: "High load at idle (%.0f %%)", mean(x)), "Check for an intake leak, dirty throttle body or an extra electrical load.") }
            if idle, let x = s[0x0B], mean(x) > 60 { f(1, String(format: "Intake pressure high at idle (%.0f kPa)", mean(x)), "A vacuum leak or worn engine can raise it. Inspect hoses and the PCV valve.") }
            if let x = s[0x0F], mean(x) > 65 { f(1, String(format: "Hot intake air (%.0f °C)", mean(x)), "Heat soak lowers power and economy. Check the air intake duct.") }
            if r.findings.isEmpty { f(0, "Air and ignition readings normal") }

        case "o2":
            let s = await sample(l, [0x14, 0x3C], n: 10, gapMs: 200)
            if s.isEmpty { r.lines = ["O2 / catalyst data not available."]; return r }
            r.status = 0
            if let o = s[0x14], o.count >= 5 {
                let swing = (o.max() ?? 0) - (o.min() ?? 0)
                r.lines.append(String(format: "O2 sensor %.2f–%.2f V (swing %.2f)", o.min() ?? 0, o.max() ?? 0, swing))
                if obd.engineOn && swing < 0.25 && (o.max() ?? 0) < 0.8 { f(1, "O2 sensor is slow or stuck", "A lazy upstream sensor hurts economy. Test or replace the sensor if codes agree.") }
            }
            if let c = s[0x3C] { r.lines.append(String(format: "Catalyst temperature %.0f °C", mean(c)))
                if mean(c) > 950 { f(2, "Catalyst too hot", "Misfire or very rich mixture – stop driving hard and check the codes.") }
                else if mean(c) > 850 { f(1, "Catalyst hot", "Avoid prolonged full-throttle driving and check for misfires.") } }
            if r.findings.isEmpty { f(0, "No O2 / catalyst problems seen") }

        case "batt":
            var v = obd.values[0x42]
            if v == nil { v = await l.batteryVolts() }
            guard let volts = v else { r.lines = ["Battery voltage not available."]; return r }
            r.status = 0; r.lines = [String(format: "%.2f V · engine %@", volts, obd.engineOn ? "running" : "off")]
            if obd.engineOn {
                if volts < 13.2 { f(2, String(format: "Charging weak (%.1f V)", volts), "Test the alternator output, belt tension and battery terminals.") }
                else if volts > 15.0 { f(2, String(format: "Overcharging (%.1f V)", volts), "Possible regulator fault – it can damage the battery.") }
                else { f(0, "Charging system normal") }
            } else {
                if volts < 11.8 { f(2, String(format: "Battery very low (%.1f V)", volts), "Charge or replace the battery.") }
                else if volts < 12.3 { f(1, String(format: "Battery low (%.1f V)", volts), "Charge the battery and recheck after resting.") }
                else { f(0, "Battery level good") }
            }

        case "idle":
            let s = await sample(l, [0x0C], n: 12, gapMs: 150)
            guard let rp = s[0x0C], rp.count >= 6 else { r.lines = ["Engine speed not available."]; return r }
            let m = mean(rp), d = sd(rp)
            r.status = 0; r.lines = [String(format: "Idle %.0f rpm, variation ±%.0f", m, d)]
            if m < 300 { r.lines.append("Engine is off – start it and re-run."); r.status = -1 }
            else if m > 1400 { r.lines.append("Not idling – re-run with the car stationary."); r.status = -1 }
            else if d > 80 { f(2, "Very rough idle (±\(Int(d)) rpm)", "Check spark plugs, coils, injectors and vacuum leaks.") }
            else if d > 40 { f(1, "Slightly unsteady idle (±\(Int(d)) rpm)", "Inspect spark plugs, throttle body and air leaks.") }
            else { f(0, "Idle is steady") }

        case "stab":
            let s = await sample(l, [0x06, 0x07, 0x42, 0x0C, 0x05], n: 14, gapMs: 100)
            if s.isEmpty { r.lines = ["No data."]; return r }
            r.status = 0
            if let x = s[0x06] { r.lines.append(String(format: "Short trim swing %.1f %%", (x.max() ?? 0) - (x.min() ?? 0)))
                if (x.max() ?? 0) - (x.min() ?? 0) > 12 { f(1, "Fuel trim swings widely", "Unstable mixture: check the MAF sensor, vacuum leaks and O2 sensor.") } }
            if let x = s[0x42] { r.lines.append(String(format: "Voltage %.1f–%.1f V", x.min() ?? 0, x.max() ?? 0))
                if (x.max() ?? 0) - (x.min() ?? 0) > 1.0 { f(1, "Voltage is unstable", "Check the alternator, belt and battery terminals.") } }
            if let x = s[0x0C], mean(x) > 300 && mean(x) < 1300 { r.lines.append(String(format: "Idle %.0f rpm ±%.0f", mean(x), sd(x)))
                if sd(x) > 60 { f(1, "Idle speed hunting", "Clean the throttle body and check for air leaks.") } }
            if r.findings.isEmpty { f(0, "Readings are stable") }

        case "trend":
            let t = store.trips
            guard t.count >= 3 else { r.lines = ["Needs at least 3 recorded drives."]; return r }
            r.status = 0
            let km = t.reduce(0) { $0 + $1.distanceKm }
            let short = t.filter { $0.distanceKm < 3 }.count
            let idle = t.reduce(0) { $0 + $1.idleS } / max(t.reduce(0) { $0 + $1.durationS }, 1)
            r.lines = ["\(t.count) drives · " + Units.distText(km, 0), String(format: "Idle share %.0f %%", idle * 100), "Short trips: \(short)"]
            let ec = t.compactMap { $0.kmpl }
            if ec.count >= 8 {
                let a = mean(Array(ec.prefix(ec.count / 2))), b = mean(Array(ec.suffix(ec.count / 2)))
                if a < b * 0.85 { f(1, String(format: "Economy fell %.0f %% recently", (1 - a / b) * 100), "Check tyre pressure, air filter, spark plugs and driving style.") }
            }
            if Double(short) / Double(t.count) > 0.5 { f(1, "Mostly short trips", "Short trips don't warm the engine fully. Take a longer drive weekly.") }
            if idle > 0.35 { f(1, String(format: "%.0f %% of the time is spent idling", idle * 100), "Switch off the engine at long stops to save fuel.") }
            let recur = Dictionary(grouping: store.dtcLog, by: { $0.code }).filter { $0.value.count >= 3 }
            for (c, _) in recur { f(2, "\(c) keeps coming back", "A repeating code means the fault was not fixed – investigate the root cause.") }
            if r.findings.isEmpty { f(0, "No worrying trends") }

        case "info":
            r.status = 0
            let ver = await l.send("ATI", timeout: 2).replacingOccurrences(of: ">", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            let proto = await l.send("ATDPN", timeout: 2).replacingOccurrences(of: ">", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            r.lines = ["VIN: " + (obd.vin.isEmpty ? "not reported" : obd.vin), "Adapter: " + obd.adapterName, "Adapter firmware: " + ver, "Protocol: " + proto, "Supported readings: \(sup.count)"]
            f(0, "Vehicle information read")
        default: break
        }
        if r.status < 0 && r.findings.isEmpty { r.status = -1 }
        return r
    }

    // MARK: report text and PDF
    static func verdict(_ res: [TestResult]) -> (String, Int) {
        if res.contains(where: { $0.status == 2 }) { return ("Problems found", 2) }
        if res.contains(where: { $0.status == 1 }) { return ("Needs attention", 1) }
        if res.contains(where: { $0.status == 0 }) { return ("All tests passed", 0) }
        return ("No results yet", -1)
    }

    static func actions(_ res: [TestResult]) -> [Fnd] { res.flatMap { $0.findings }.filter { $0.sev >= 1 && !$0.fix.isEmpty }.sorted { $0.sev > $1.sev } }

    @MainActor static func text(_ res: [TestResult], _ obd: OBDManager, _ store: Store, _ time: Date?) -> String {
        var s = "Dr. Vittu OBDII Pro – diagnostic report\n\(store.vehicle.name) · \(Units.distText(store.vehicle.odoKm, 0)) · \((time ?? Date()).text("dd MMM yyyy HH:mm"))\n"
        if !obd.vin.isEmpty { s += "VIN: \(obd.vin)\n" }
        s += "\nVerdict: \(verdict(res).0)\n"
        for t in res {
            s += "\n[\(t.status == 2 ? "PROBLEM" : t.status == 1 ? "ATTENTION" : t.status == 0 ? "OK" : "n/a")] \(t.name)\n"
            for l in t.lines { s += "   \(l)\n" }
            for f in t.findings where f.sev >= 1 { s += "   ! \(f.title)\n     Solution: \(f.fix)\n" }
        }
        let hist = Dictionary(grouping: store.dtcLog, by: { $0.code })
        if !hist.isEmpty { s += "\nFault code history:\n" + hist.map { "• \($0.key) – \(DtcDb.describe($0.key)) (seen \($0.value.count)×)" }.sorted().joined(separator: "\n") + "\n" }
        s += "\nA guide only – confirm with tests before replacing parts.\nSoftware developed by Dilip Kumar TD"
        return s
    }

    static func pdf(_ text: String, name: String) -> URL? {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 10.5), .foregroundColor: UIColor.black]
        let str = NSAttributedString(string: text, attributes: attrs)
        let fs = CTFramesetterCreateWithAttributedString(str)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let r = UIGraphicsPDFRenderer(bounds: page)
        let data = r.pdfData { ctx in
            var idx = 0
            while idx < str.length {
                ctx.beginPage()
                let c = ctx.cgContext
                c.saveGState(); c.translateBy(x: 0, y: page.height); c.scaleBy(x: 1, y: -1)
                let path = CGPath(rect: page.insetBy(dx: 40, dy: 44), transform: nil)
                let frame = CTFramesetterCreateFrame(fs, CFRange(location: idx, length: 0), path, nil)
                CTFrameDraw(frame, c)
                let vis = CTFrameGetVisibleStringRange(frame)
                c.restoreGState()
                idx += max(vis.length, 1)
            }
        }
        return (try? data.write(to: url)) != nil ? url : nil
    }
}
