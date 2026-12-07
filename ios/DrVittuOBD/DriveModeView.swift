// ═══════════════════════════════════════════════════════════
// FILE: DriveModeView.swift
// WHAT: Full-screen dark driving dashboard (speed, rpm, economy).
// DEBUG: Values come from OBDManager.values; economy text uses Units.econText.
// ═══════════════════════════════════════════════════════════

import SwiftUI

/// Full-screen dark dashboard (same widgets as the Android Drive mode page).
struct DriveModeView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var rec: Recorder
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss

    private func ring(_ title: String, _ icon: String, _ v: Double?, _ lo: Double, _ hi: Double, _ unit: String, _ level: (Double) -> Int) -> some View {
        let f = v.map { max(0, min(1, ($0 - lo) / (hi - lo))) } ?? 0
        let c = v.map { levelColor(level($0)) } ?? Theme.dim
        return ZStack {
            Circle().stroke(Color.white.opacity(0.08), lineWidth: 9)
            Circle().trim(from: 0, to: f).stroke(c, style: StrokeStyle(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(-90))
            VStack(spacing: 1) {
                Image(systemName: icon).font(.system(size: 13)).foregroundColor(c)
                Text(v.map { String(format: "%.0f", $0) } ?? "--").font(.system(size: 20, weight: .bold, design: .rounded)).foregroundColor(.white)
                Text(title + " " + unit).font(.system(size: 9.5)).foregroundColor(Theme.dim)
            }
        }.aspectRatio(1, contentMode: .fit)
    }

    private var scoreText: String { rec.liveScore.map { String($0) } ?? "--" }
    private var scoreColor: Color {
        let s: Int = rec.liveScore ?? 100
        return s >= 80 ? Theme.good : (s >= 55 ? Theme.warn : Theme.bad)
    }

    private func block(_ icon: String, _ cap: String, _ val: String, _ col: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 15)).foregroundColor(col).frame(width: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(val.loc).font(.system(size: 15, weight: .bold)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.6)
                Text(cap.loc).font(.system(size: 9.5)).foregroundColor(Theme.dim).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 6).frame(maxWidth: .infinity)
        .background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    var body: some View {
        let v = obd.values
        let spd = v[0x0D] ?? (rec.liveSpeed > 0 ? rec.liveSpeed : nil)
        let rpm = v[0x0C] ?? 0
        let limit = store.vehicle.diesel ? 4500.0 : 6500.0
        let maxRpm = store.vehicle.diesel ? 6000.0 : 8000.0
        let over = (spd ?? 0) > Double(store.vehicle.speedAlert)
        let rate = FuelMath.rateLph(v, store.vehicle)
        let now = (spd ?? 0) > 5 && rate != nil ? (spd ?? 0) / max(rate!, 0.01) : nil
        let tripKm = rec.active ? rec.liveKm : 0
        let secs = rec.active ? Date().timeIntervalSince(rec.start) : 0
        let avg = rec.active && rec.movingS > 10 ? tripKm / (rec.movingS / 3600) : nil

        let sv = obd.shown
        VStack(spacing: 10) {
            HStack {
                TimelineView(.periodic(from: .now, by: 20)) { t in Text(t.date.text("HH:mm")).font(.system(size: 16, weight: .bold)).foregroundColor(Theme.dim) }
                Spacer()
                Text(obd.connected ? "Connected" : "Not connected · last known").font(.system(size: 13, weight: .semibold)).foregroundColor(obd.connected ? Theme.cyan : Theme.warn)
                Spacer()
                VoiceButton(compact: true)
                Button("Exit") { dismiss() }.font(.system(size: 14, weight: .bold)).padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Theme.card).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 10))
            }
            // LED shift bar
            HStack(spacing: 3) {
                let f = max(0, (rpm / limit - 0.45) / 0.55)
                ForEach(0..<20, id: \.self) { i in
                    let on = Double(i) < f * 20
                    RoundedRectangle(cornerRadius: 2).fill(on ? (i < 12 ? Theme.good : i < 17 ? Theme.warn : Theme.bad) : Color.white.opacity(0.08)).frame(height: 8)
                }
            }
            Spacer(minLength: 0)
            // big speed
            VStack(spacing: 0) {
                Text(spd.map { String(format: "%.0f", Units.speed($0)) } ?? "--").font(.system(size: 120, weight: .bold, design: .rounded))
                    .foregroundColor(over ? Theme.bad : .white).minimumScaleFactor(0.4).lineLimit(1)
                Text(Units.speedLabel.loc).font(.system(size: 16)).foregroundColor(Theme.dim)
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                ArcGauge(value: rpm, maxValue: maxRpm, unit: "rpm", color: rpm > limit ? Theme.bad : Theme.cyan)
                ring("Coolant", "thermometer.medium", sv[0x05].map { Units.temp($0) }, Units.temp(40), Units.temp(120), Units.tempLabel) { x in
                    let c = Units.tempF ? (x - 32) / 1.8 : x; return c >= 106 ? 2 : c >= 100 ? 1 : 0 }
                ring("Fuel", "fuelpump.fill", sv[0x2F], 0, 100, "%") { $0 <= 10 ? 2 : $0 <= 25 ? 1 : 0 }
            }.frame(height: 120)
            let g = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]
            LazyVGrid(columns: g, spacing: 6) {
                block("arrow.triangle.swap", "Range", obd.rangeKm(store: store).map { Units.distText($0, 0) } ?? "--", Theme.good)
                block("leaf.fill", "Economy now", now.map { Units.econText($0, 1) } ?? "--", Theme.good)
                block("gauge", "Trip economy", store.avgEconomy().map { Units.econText($0, 1) } ?? "--", Theme.good)
                block("fuelpump.fill", "Fuel rate", rate.map { String(format: "%.1f L/h", $0) } ?? "--", Theme.orange)
                block("point.topleft.down.curvedto.point.bottomright.up", "Trip dist", Units.distText(tripKm, 1), Theme.acc)
                block("timer", "Trip time", String(format: "%d:%02d", Int(secs) / 3600, Int(secs) / 60 % 60), Theme.acc)
                block("speedometer", "Avg speed", avg.map { String(format: "%.0f %@", Units.speed($0), Units.speedLabel) } ?? "--", Theme.cyan)
                block("bolt.fill", "Max speed", rec.active ? String(format: "%.0f %@", Units.speed(rec.maxSpeed), Units.speedLabel) : "--", Theme.cyan)
                block("battery.100", "12 V", sv[0x42].map { String(format: "%.1f V", $0) } ?? "--", Theme.warn)
                block("gearshape.2", "Engine load", v[0x04].map { String(format: "%.0f %%", $0) } ?? "--", Theme.violet)
                block("wind", "Intake air", sv[0x0F].map { String(format: "%.0f %@", Units.temp($0), Units.tempLabel) } ?? "--", Theme.violet)
                block("person.fill", "Drive score", scoreText, scoreColor)
            }
        }
        .padding(12)
        .background(Color(red: 0.024, green: 0.035, blue: 0.05).ignoresSafeArea())
        .navigationBarHidden(true)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true; VoiceCmd.shared.startWake() }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; VoiceCmd.shared.stopWake() }
    }
}
