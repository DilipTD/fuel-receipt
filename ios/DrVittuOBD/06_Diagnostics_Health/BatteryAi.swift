// ═══════════════════════════════════════════════════════════
// FILE: BatteryAi.swift
// WHAT: Battery AI (CCA estimate, health, state of charge, advice) and the Charging system /
//        alternator test.
// DEBUG: Data comes from OBDManager.battHist, altSamples and restV (see OBDManager.pollLoop).
//        Wrong numbers: print those arrays. BatteryAi.recordCrank stores each engine-start
//        voltage dip.
// ═══════════════════════════════════════════════════════════

import SwiftUI

/// On-device battery analysis: estimated CCA, health, state of charge, charging system and advice.
enum BatteryAi {
    static let types = ["Lead-acid (flooded)", "AGM", "EFB", "Gel", "LFP (LiFePO4)"]
    struct Crank: Codable { let t: Date; let min: Double; let rest: Double }
    struct Finding: Identifiable { let id = UUID(); let icon: String; let title: String; let text: String; let level: Int }
    struct Report {
        let estCca: Int?, resMohm: Double?, soh: Int?, soc: Int?, socNote: String
        let crankN: Int, avgMin: Double?, avgRest: Double?, avgDip: Double?, trend: Double?
        let runAvg: Double?, ageMonths: Int?, rated: Int, findings: [Finding], score: Int
    }

    private static let d = UserDefaults.standard
    static var type: String { get { d.string(forKey: "battType") ?? types[0] } set { d.set(newValue, forKey: "battType") } }
    static var ratedCca: Int { get { d.integer(forKey: "battCca") } set { d.set(newValue, forKey: "battCca") } }
    static var since: Date? { get { d.object(forKey: "battSince") as? Date } set { d.set(newValue, forKey: "battSince") } }
    static var crankLowV: Double { get { d.object(forKey: "crankLowV") as? Double ?? 9.6 } set { d.set(newValue, forKey: "crankLowV") } }
    static let parkLow = 12.2
    /// Charging limits come from the "Charging min / max" steppers in More > Alerts & voice (same keys and defaults), so changing them changes the alerts.
    static var chargeMin: Double { d.object(forKey: "chargeMinV") as? Double ?? 13.2 }
    static var chargeMax: Double { d.object(forKey: "chargeMaxV") as? Double ?? 14.8 }

    static var cranks: [Crank] { Store.load("cranks") ?? [] }
    static func recordCrank(min: Double, rest: Double) {
        var c = cranks
        c.append(Crank(t: Date(), min: min, rest: rest))
        if c.count > 60 { c.removeFirst(c.count - 60) }
        Store.save("cranks", c)
    }

    static func crankAmps(_ v: Vehicle) -> Double { (140 + 110 * v.dispL) * (v.diesel ? 1.5 : 1) }

    static func soc(_ v: Double, _ type: String) -> (Int?, String) {
        if type.hasPrefix("LFP") { return (nil, "LFP voltage is almost flat between 20 % and 90 %, so charge cannot be read from voltage alone.") }
        let t: [(Double, Int)] = (type == "AGM" || type == "Gel") ? [(12.9, 100), (12.8, 90), (12.6, 75), (12.4, 55), (12.2, 40), (12.0, 25), (11.8, 10)]
            : [(12.7, 100), (12.5, 80), (12.3, 60), (12.15, 40), (12.0, 25), (11.8, 10)]
        if v >= t[0].0 { return (100, "Rested reading") }
        if v <= t[t.count - 1].0 { return (t[t.count - 1].1, "Rested reading") }
        for i in 0..<(t.count - 1) where v <= t[i].0 && v >= t[i + 1].0 {
            let frac = (v - t[i + 1].0) / (t[i].0 - t[i + 1].0)
            return (t[i + 1].1 + Int(frac * Double(t[i].1 - t[i + 1].1)), "Rested reading")
        }
        return (nil, "")
    }

    private static func avg(_ a: [Double]) -> Double? { a.isEmpty ? nil : a.reduce(0, +) / Double(a.count) }

    @MainActor static func analyze(_ obd: OBDManager, _ veh: Vehicle) -> Report {
        let ty = type, lfp = ty.hasPrefix("LFP")
        let list = cranks.sorted { $0.t < $1.t }
        let recent = Array(list.suffix(5))
        let avgMin = avg(recent.map { $0.min }), avgRest = avg(recent.map { $0.rest })
        var avgDip: Double? = nil
        if let a = avgMin, let b = avgRest { avgDip = b - a }
        let rated = ratedCca
        var res: Double? = nil, est: Int? = nil, soh: Int? = nil
        if let dip = avgDip, dip > 0.15 {
            let r = dip / crankAmps(veh)
            res = r * 1000
            est = min(1500, max(50, Int((lfp ? 4.8 : 5.4) / r)))
            if rated > 0, let e = est { soh = min(100, max(0, e * 100 / rated)) }
        }
        let charging = obd.battHist.filter { $0 > 13.0 }
        let runAvg = charging.count >= 10 ? avg(charging) : nil
        var trend: Double? = nil
        if list.count >= 6, let a = avg(list.suffix(3).map { $0.min }), let b = avg(list.dropLast(3).suffix(3).map { $0.min }) { trend = a - b }
        let live = obd.shown[0x42]
        let running = obd.engineOn && (obd.values[0x0C] ?? 0) > 450
        let restNow = running ? avgRest : (live ?? avgRest)
        let (socV, socNote) = restNow.map { soc($0, ty) } ?? (nil, "Connect with the engine off for a rested reading.")
        var ageM: Int? = nil
        if let s = since { ageM = Int(Date().timeIntervalSince(s) / (30.4 * 86400)) }

        var f: [Finding] = []
        if list.isEmpty {
            f.append(Finding(icon: "info.circle.fill", title: "No cranking data yet", text: "Connect with the ignition ON and the engine OFF, then start the engine. The app records the lowest voltage while cranking and works out the battery's strength.", level: 0))
        } else {
            if let a = avgMin {
                let low = crankLowV
                if a < low { f.append(Finding(icon: "exclamationmark.triangle.fill", title: "Weak cranking", text: String(format: "Average minimum %.2f V is below your %.1f V limit. The battery, terminals or earth cable may be weak – load-test it.", a, low), level: 2)) }
                else if a < low + 0.6 { f.append(Finding(icon: "battery.25", title: "Cranking is borderline", text: String(format: "Average minimum %.2f V is close to the %.1f V limit.", a, low), level: 1)) }
                else { f.append(Finding(icon: "checkmark.circle.fill", title: "Cranking is strong", text: String(format: "Average minimum %.2f V while starting (dip %.2f V).", a, avgDip ?? 0), level: 0)) }
            }
            if let e = est {
                let t = rated > 0 ? String(format: "Estimated %d CCA vs %d rated – about %d %% of new.", e, rated, soh ?? 0) : String(format: "Estimated about %d CCA. Enter the rated CCA below to see the health percentage.", e)
                let lv = (soh ?? 100) < 60 ? 2 : (soh ?? 100) < 75 ? 1 : 0
                f.append(Finding(icon: "bolt.fill", title: "AI cold-cranking estimate", text: t + String(format: " Based on %.1f mΩ internal resistance at an assumed %.0f A start; accuracy is roughly ±25 %%.", res ?? 0, crankAmps(veh)), level: lv))
            }
            if let tr = trend {
                if tr < -0.35 { f.append(Finding(icon: "chart.line.downtrend.xyaxis", title: "Cranking voltage is falling", text: String(format: "Last starts are %.2f V lower than the ones before – the battery is ageing or a connection is getting worse.", -tr), level: 1)) }
                else if tr > 0.35 { f.append(Finding(icon: "chart.line.uptrend.xyaxis", title: "Cranking voltage improved", text: String(format: "Recent starts are %.2f V higher.", tr), level: 0)) }
                else { f.append(Finding(icon: "chart.xyaxis.line", title: "Cranking is stable", text: "No meaningful change over the last starts.", level: 0)) }
            }
        }
        if let r = runAvg {
            if r > chargeMax { f.append(Finding(icon: "exclamationmark.triangle.fill", title: "Over-charging", text: String(format: "Average running voltage %.2f V is above %.1f V.", r, chargeMax), level: 2)) }
            else if r < chargeMin { f.append(Finding(icon: "exclamationmark.triangle.fill", title: "Charging is low", text: String(format: "Average running voltage %.2f V is below %.1f V. Check the alternator, belt and earth.", r, chargeMin), level: 2)) }
            else { f.append(Finding(icon: "checkmark.circle.fill", title: "Charging system OK", text: String(format: "Average running voltage %.2f V (smart alternators vary this on purpose).", r), level: 0)) }
        }
        if !running, let l = live, l < parkLow, !lfp { f.append(Finding(icon: "battery.25", title: "Rest voltage is low", text: String(format: "%.2f V with the engine off. Drive 30 min or use a charger; if it keeps falling overnight there may be a drain.", l), level: 1)) }
        if lfp { f.append(Finding(icon: "info.circle.fill", title: "LFP starter battery", text: "Keep the alternator current limited so the LFP is not over-charged; cranking should stay above ~11.5 V. Cold weather below 0 °C reduces cranking power.", level: 0)) }
        if let a = ageM {
            let life = lfp ? 96 : 54
            f.append(Finding(icon: "calendar", title: Lf("Battery age: %@ y %@ m", "\(a / 12)", "\(a % 12)"), text: Double(a) > Double(life) * 0.85 ? Lf("Near the typical life (~%@ years) – plan a replacement soon.", "\(life / 12)") : Lf("Typical life is about %@ years.", "\(life / 12)"), level: Double(a) > Double(life) * 0.85 ? 1 : 0))
        }
        var score = 100
        for x in f { score -= x.level == 2 ? 25 : x.level == 1 ? 10 : 0 }
        if let s = soh { score = min(score, s + 15) }
        return Report(estCca: est, resMohm: res, soh: soh, soc: socV, socNote: socNote, crankN: list.count, avgMin: avgMin, avgRest: avgRest, avgDip: avgDip,
                      trend: trend, runAvg: runAvg, ageMonths: ageM, rated: rated, findings: f, score: max(0, min(100, score)))
    }
}

struct BatteryView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var store: Store
    @State private var type = BatteryAi.type
    @State private var cca = BatteryAi.ratedCca > 0 ? String(BatteryAi.ratedCca) : ""
    @State private var since = BatteryAi.since ?? Date()
    @State private var hasSince = BatteryAi.since != nil

    var body: some View {
        let r = BatteryAi.analyze(obd, store.vehicle)
        ScrollView {
            VStack(spacing: 10) {
                HStack(spacing: 14) {
                    ZStack {
                        Circle().stroke(Color.white.opacity(0.1), lineWidth: 10)
                        Circle().trim(from: 0, to: CGFloat(r.score) / 100).stroke(scoreColor(r.score), style: StrokeStyle(lineWidth: 10, lineCap: .round)).rotationEffect(.degrees(-90))
                        VStack(spacing: 0) { Text("\(r.score)").font(.system(size: 30, weight: .heavy)).foregroundColor(.white); Text("health").font(.system(size: 11)).foregroundColor(Theme.dim) }
                    }.frame(width: 104, height: 104)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Battery AI").font(.system(size: 20, weight: .bold)).foregroundColor(.white)
                        Text(obd.shown[0x42].map { String(format: obd.batteryV == nil ? "%.2f V · last reading" : "%.2f V now", $0) } ?? "Connect to read the voltage").font(.system(size: 14)).foregroundColor(Theme.acc)
                        Text(Lf("%@ start(s) recorded", "\(r.crankN)")).font(.system(size: 12)).foregroundColor(Theme.dim)
                    }
                    Spacer()
                }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                HStack(spacing: 10) {
                    StatTile(icon: "bolt.fill", label: "Est. CCA", value: r.estCca.map { "\($0)" } ?? "--", color: Theme.warn)
                    StatTile(icon: "heart.fill", label: "State of health", value: r.soh.map { "\($0) %" } ?? "--", color: Theme.good)
                    StatTile(icon: "battery.75", label: "Charge", value: r.soc.map { "\($0) %" } ?? "--", color: Theme.cyan)
                }
                HStack(spacing: 10) {
                    StatTile(icon: "arrow.down.to.line", label: "Crank min", value: r.avgMin.map { String(format: "%.2f V", $0) } ?? "--", color: Theme.orange)
                    StatTile(icon: "powerplug.fill", label: "Charging", value: r.runAvg.map { String(format: "%.2f V", $0) } ?? "--", color: Theme.acc)
                    StatTile(icon: "waveform.path", label: "Resistance", value: r.resMohm.map { String(format: "%.1f mΩ", $0) } ?? "--", color: Theme.violet)
                }
                if !r.socNote.isEmpty { Text(r.socNote.loc).font(.system(size: 11)).foregroundColor(Theme.dim).frame(maxWidth: .infinity, alignment: .leading) }
                SectionTitle(text: "Findings", icon: "brain.head.profile")
                ForEach(r.findings) { f in
                    HStack(alignment: .top, spacing: 12) {
                        IconBadge(icon: f.icon, color: f.level == 2 ? Theme.bad : f.level == 1 ? Theme.warn : Theme.good, size: 38)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(f.title.loc).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                            Text(f.text.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
                        }
                        Spacer()
                    }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                SectionTitle(text: "Battery details", icon: "slider.horizontal.3")
                VStack(spacing: 8) {
                    Picker("Type", selection: $type) { ForEach(BatteryAi.types, id: \.self) { Text($0).tag($0) } }.pickerStyle(.menu)
                        .onChange(of: type) { _, v in BatteryAi.type = v }
                    HStack { Text("Rated CCA").foregroundColor(Theme.dim); Spacer(); TextField("e.g. 480", text: $cca).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 100)
                        .onChange(of: cca) { _, v in BatteryAi.ratedCca = Int(v) ?? 0 } }
                    Toggle("I know when it was fitted", isOn: $hasSince).onChange(of: hasSince) { _, v in BatteryAi.since = v ? since : nil }
                    if hasSince { DatePicker("Fitted on", selection: $since, displayedComponents: .date).onChange(of: since) { _, v in BatteryAi.since = v } }
                }.foregroundColor(.white).padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).tint(Theme.acc)
                Text("Estimates from the voltage the adapter sees. Use a proper load tester before replacing a battery.").font(.system(size: 11)).foregroundColor(Theme.dim)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Battery").navigationBarTitleDisplayMode(.inline)
    }

    private func scoreColor(_ s: Int) -> Color { s >= 75 ? Theme.good : (s >= 50 ? Theme.warn : Theme.bad) }
}

// MARK: - Alternator & charging circuit

enum ChargingAi {
    struct Result { let n: Int; let avg: Double; let minV: Double; let maxV: Double; let sd: Double; let idle: Double?; let revved: Double?; let heavy: Double?; let findings: [BatteryAi.Finding]; let score: Int }

    static func analyze(_ s: [(Double, Double, Double)]) -> Result? {
        guard s.count >= 20 else { return nil }
        let v = s.map { $0.0 }
        let avg = v.reduce(0, +) / Double(v.count)
        let sd = (v.map { ($0 - avg) * ($0 - avg) }.reduce(0, +) / Double(v.count)).squareRoot()
        func mean(_ a: [Double]) -> Double? { a.count >= 5 ? a.reduce(0, +) / Double(a.count) : nil }
        let idle = mean(s.filter { $0.1 < 1100 }.map { $0.0 })
        let rev = mean(s.filter { $0.1 >= 1800 }.map { $0.0 })
        let heavy = mean(s.filter { $0.2 >= 60 }.map { $0.0 })
        var f: [BatteryAi.Finding] = []
        if avg < 13.2 { f.append(.init(icon: "exclamationmark.triangle.fill", title: "Low charging voltage", text: String(format: "Average %.2f V while running. Check the alternator, drive belt tension and the battery/earth connections.", avg), level: 2)) }
        else if avg > 15.0 { f.append(.init(icon: "exclamationmark.triangle.fill", title: "Over-charging", text: String(format: "Average %.2f V – the voltage regulator may be faulty. This shortens battery life.", avg), level: 2)) }
        else { f.append(.init(icon: "checkmark.circle.fill", title: "Charging voltage OK", text: String(format: "Average %.2f V (13.2–15.0 V is normal; smart alternators vary it on purpose).", avg), level: 0)) }
        if let i = idle, let r = rev {
            if r - i > 0.6 { f.append(.init(icon: "speedometer", title: "Voltage rises with rpm", text: String(format: "%.2f V at idle vs %.2f V revved – a weak alternator or slipping belt struggles at idle.", i, r), level: 1)) }
            else { f.append(.init(icon: "speedometer", title: "Steady across engine speed", text: String(format: "Idle %.2f V, revved %.2f V.", i, r), level: 0)) }
        }
        if let h = heavy, h < avg - 0.4 { f.append(.init(icon: "bolt.slash.fill", title: "Drops under load", text: String(format: "%.2f V at high load vs %.2f V average – check the belt and wiring.", h, avg), level: 1)) }
        if sd > 0.35 { f.append(.init(icon: "waveform.path", title: "Unsteady voltage", text: String(format: "Ripple ±%.2f V – possible worn brushes, a bad diode or a loose connection.", sd), level: 1)) }
        var score = 100
        for x in f { score -= x.level == 2 ? 35 : x.level == 1 ? 12 : 0 }
        return Result(n: s.count, avg: avg, minV: v.min() ?? avg, maxV: v.max() ?? avg, sd: sd, idle: idle, revved: rev, heavy: heavy, findings: f, score: max(0, score))
    }
}

struct ChargingView: View {
    @EnvironmentObject var obd: OBDManager
    @State private var tick = 0
    var body: some View {
        let r = ChargingAi.analyze(obd.altSamples)
        ScrollView {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    StatTile(icon: "battery.100", label: "Voltage now", value: obd.shown[0x42].map { String(format: "%.2f V", $0) } ?? "--", color: Theme.warn)
                    StatTile(icon: "gauge.with.dots.needle.67percent", label: "Engine", value: obd.values[0x0C].map { String(format: "%.0f rpm", $0) } ?? "--", color: Theme.cyan)
                    StatTile(icon: "gauge.with.needle", label: "Load", value: obd.values[0x04].map { String(format: "%.0f %%", $0) } ?? "--", color: Theme.orange)
                }
                if let r {
                    CardBox {
                        Text(Lf("Charging score %@ / 100", "\(r.score)")).font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                        Text(Lf("Based on %@ readings with the engine running.", "\(r.n)")).font(.system(size: 12)).foregroundColor(Theme.dim)
                    }
                    HStack(spacing: 10) {
                        StatTile(icon: "bolt.fill", label: "Average", value: String(format: "%.2f V", r.avg), color: Theme.good)
                        StatTile(icon: "arrow.up.and.down", label: "Range", value: String(format: "%.1f–%.1f", r.minV, r.maxV), color: Theme.orange)
                        StatTile(icon: "waveform.path", label: "Ripple ±", value: String(format: "%.2f V", r.sd), color: Theme.violet)
                    }
                    HStack(spacing: 10) {
                        StatTile(icon: "timer", label: "At idle", value: r.idle.map { String(format: "%.2f V", $0) } ?? "--", color: Theme.cyan)
                        StatTile(icon: "speedometer", label: "Revved", value: r.revved.map { String(format: "%.2f V", $0) } ?? "--", color: Theme.cyan)
                        StatTile(icon: "scalemass.fill", label: "Heavy load", value: r.heavy.map { String(format: "%.2f V", $0) } ?? "--", color: Theme.orange)
                    }
                    ForEach(r.findings) { f in
                        HStack(alignment: .top, spacing: 12) {
                            IconBadge(icon: f.icon, color: f.level == 2 ? Theme.bad : f.level == 1 ? Theme.warn : Theme.good, size: 38)
                            VStack(alignment: .leading, spacing: 3) { Text(f.title.loc).font(.system(size: 14, weight: .bold)).foregroundColor(.white); Text(f.text.loc).font(.system(size: 12)).foregroundColor(Theme.dim) }
                            Spacer()
                        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                } else {
                    CardBox { Text("Collecting data. Needs about a minute with the engine running: idle first, then rev gently to 2000 rpm and switch on the headlights and fan for the best check.").font(.system(size: 13)).foregroundColor(Theme.dim) }
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Alternator & charging").navigationBarTitleDisplayMode(.inline)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in tick += 1 }
    }
}
