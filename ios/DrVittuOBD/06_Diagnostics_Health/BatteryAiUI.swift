// BatteryAiUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in BatteryAi.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in BatteryAi.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI

// MARK: - BatteryView: layout

extension BatteryView {

    // Layout part: body
    @ViewBuilder var body: some View {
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

    // Layout part: scoreColor
    func scoreColor(_ s: Int) -> Color { s >= 75 ? Theme.good : (s >= 50 ? Theme.warn : Theme.bad) }

}

// MARK: - ChargingView: layout

extension ChargingView {

    // Layout part: body
    @ViewBuilder var body: some View {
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
