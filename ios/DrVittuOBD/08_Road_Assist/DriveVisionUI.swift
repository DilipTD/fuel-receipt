// DriveVisionUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in DriveVision.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in DriveVision.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import AVFoundation
import Vision
import UIKit

// MARK: - DriveVisionView: layout

extension DriveVisionView {

    // Layout part: body
    @ViewBuilder var body: some View {
        let speed = obd.speed ?? rec.liveSpeed
        let limit = road.effectiveLimit
        let over = limit.map { speed > Double($0) + 3 } ?? false
        GeometryReader { geo in
            ZStack {
                CameraPreview(session: eng.session).ignoresSafeArea()
                // boxes (aspect-fill mapping)
                ForEach(Array(eng.people.enumerated()), id: \.offset) { _, r in
                    Rectangle().stroke(Theme.warn, lineWidth: 3).frame(width: mapRect(r, geo.size).width, height: mapRect(r, geo.size).height).position(x: mapRect(r, geo.size).midX, y: mapRect(r, geo.size).midY)
                }
                ForEach(eng.signs) { d in signBox(d, geo.size) }

                VStack(spacing: 10) {
                    HStack(alignment: .top) {
                        Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 16, weight: .bold)).frame(width: 40, height: 40).background(.black.opacity(0.6)).clipShape(Circle()) }
                        Spacer()
                        if let l = limit { LimitSign(limit: l, size: 74) }
                    }
                    HStack(spacing: 8) {
                        chip(eng.running ? "Camera on" : "Starting camera…", "camera.fill", Theme.acc)
                        if let l = eng.light { chip(l == "red" ? "Red light" : l == "amber" ? "Amber light" : "Green light", "light.beacon.max.fill", l == "red" ? Theme.bad : l == "amber" ? Theme.warn : Theme.good) }
                        if !eng.people.isEmpty { chip("\(eng.people.count) person\(eng.people.count == 1 ? "" : "s")", "figure.walk", Theme.warn) }
                        Spacer()
                    }
                    if !eng.seen.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(eng.seen.prefix(6)) { s in chip(s.label, "exclamationmark.triangle.fill", Theme.violet) }
                            }
                        }
                    }
                    if !eng.error.isEmpty { Text(eng.error.loc).font(.system(size: 14, weight: .bold)).padding(10).background(Theme.bad.opacity(0.85)).clipShape(RoundedRectangle(cornerRadius: 10)) }
                    Spacer()
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(String(format: "%.0f", Units.speed(speed))).font(.system(size: 64, weight: .heavy, design: .rounded)).foregroundColor(over ? Theme.bad : .white)
                            Text(speedCaption(limit)).font(.system(size: 12)).foregroundColor(.white.opacity(0.8))
                        }
                        Spacer()
                        VoiceButton(compact: true)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(hazards.enumerated()), id: \.offset) { _, k in
                                Button { saveHazard(k.0, k.1) } label: {
                                    Label(k.1.loc, systemImage: "camera.badge.ellipsis").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 9)
                                        .background(.black.opacity(0.65)).clipShape(Capsule())
                                }
                            }
                        }
                    }
                    if !note.isEmpty { Text(note.loc).font(.system(size: 12)).foregroundColor(.white).padding(6).background(.black.opacity(0.6)).clipShape(RoundedRectangle(cornerRadius: 8)) }
                    Text("Warnings only – estimates from one phone camera. Keep your eyes on the road.").font(.system(size: 10.5)).foregroundColor(.white.opacity(0.75))
                }
                .foregroundColor(.white).padding(16)
            }
        }
        .background(Color.black)
        .navigationBarHidden(true)
        .sheet(item: $teachDet) { d in
            VStack(alignment: .leading, spacing: 14) {
                Text(d.state == 2 ? "Teach this sign" : "Rename this sign").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                Text("The camera remembers how this sign looks and names it every time it sees it again.").font(.system(size: 12)).foregroundColor(Theme.dim)
                TextField("Name, e.g. No horn, School ahead, Hospital", text: $teachName).padding(10).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 10)).foregroundColor(.white)
                Toggle("Say it aloud when seen", isOn: $teachSpeak).foregroundColor(.white)
                Button {
                    let n = teachName.trimmingCharacters(in: .whitespaces)
                    guard !n.isEmpty else { return }
                    eng.teach(d, name: n, speak: teachSpeak) { ok in note = ok ? "Learned: " + n : "Could not read the sign – try again when it is larger" }
                    teachDet = nil
                } label: { Text("Save").font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity).padding(.vertical, 12).background(Theme.good).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12)) }
                Spacer()
            }.padding(20).background(Theme.bg.ignoresSafeArea()).presentationDetents([.medium])
        }
        .onAppear { VoiceCmd.shared.startWake(); eng.start(); UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { VoiceCmd.shared.stopWake(); eng.stop(); UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: eng.light) { _, l in
            if prevLight == "red" && l == "green" && speed < 5 { road.say("Green light, go") }
            if l == "red" && speed > 30 && Date().timeIntervalSince(lastWarn) > 8 { lastWarn = Date(); road.say("Red light ahead") }
            prevLight = l
        }
        .onChange(of: eng.people.count) { _, n in
            let centre = eng.people.contains { $0.midX > 0.3 && $0.midX < 0.7 && $0.height > 0.25 }
            if n > 0, centre, speed > 15, Date().timeIntervalSince(lastWarn) > 6 { lastWarn = Date(); road.say("Person ahead") }
        }
    }

    // Layout part: signBox
    func signBox(_ d: SignDet, _ size: CGSize) -> some View {
        let r = mapRect(d.box, size)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6).stroke(d.color, lineWidth: 3).frame(width: r.width, height: r.height)
            Text(d.label.loc).font(.system(size: 12, weight: .bold)).foregroundColor(.white).lineLimit(1)
                .padding(.horizontal, 6).padding(.vertical, 3).background(d.color.opacity(0.85)).clipShape(Capsule())
                .offset(y: -24)
        }
        .frame(width: r.width, height: r.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .position(x: r.midX, y: r.midY)
        .onTapGesture { teachDet = d; teachName = d.state == 2 ? "" : d.label }
    }

    // Layout part: chip
    func chip(_ t: String, _ icon: String, _ c: Color) -> some View {
        Label(t.loc, systemImage: icon).font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10).padding(.vertical, 6).background(c.opacity(0.85)).clipShape(Capsule())
    }

}
