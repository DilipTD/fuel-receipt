// CarHeroUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in CarHero.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in CarHero.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI

// MARK: - CarHeroView: layout

extension CarHeroView {

    // Layout part: hex
    func hex(_ h: UInt32, _ a: Double = 1) -> Color { Color(red: Double((h >> 16) & 255) / 255, green: Double((h >> 8) & 255) / 255, blue: Double(h & 255) / 255, opacity: a) }

    // Layout part: accent
    var accent: Color {
        switch state { case 2: return hex(0x00E5FF); case 1: return hex(0xFFB300); case 3: return hex(0x26C6B0); default: return hex(0x8E9BAA) }
    }

    // Layout part: body
    @ViewBuilder var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !(state == 1 || state == 2))) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            ZStack(alignment: .topLeading) {
                Canvas { c, size in draw(&c, size, t) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title.loc).font(.system(size: 21, weight: .bold)).foregroundColor(.white).lineLimit(1)
                    Text(subtitle.loc).font(.system(size: 12.5)).foregroundColor(accent).lineLimit(3)
                    Spacer()
                    HStack(spacing: 6) {
                        ForEach(Array(chips.prefix(2).enumerated()), id: \.offset) { _, ch in
                            Label(ch.1.loc, systemImage: ch.0).font(.system(size: 11)).foregroundColor(.white)
                                .padding(.horizontal, 9).padding(.vertical, 5).background(Color.white.opacity(0.24)).clipShape(Capsule())
                        }
                    }.padding(.bottom, 36)
                }.padding(16).frame(maxWidth: 210, alignment: .leading)
                // link badge
                ZStack {
                    Circle().fill(accent.opacity(0.27)).frame(width: 38 + (state == 1 ? (t * 2).truncatingRemainder(dividingBy: 1) * 12 : 0))
                    Circle().fill(hex(0x0E161E)).frame(width: 38)
                    Circle().stroke(accent, lineWidth: 2).frame(width: 38)
                    LinkGlyph(kind: linkKind, size: 20).foregroundColor(accent)
                }.frame(maxWidth: .infinity, alignment: .topTrailing).padding(16)
            }
        }
        .frame(height: 150)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

}

// MARK: - LinkGlyph: layout

extension LinkGlyph {

    // Layout part: body
    @ViewBuilder var body: some View {
        switch kind {
        case "wifi": Image(systemName: "wifi").font(.system(size: size * 0.85, weight: .semibold))
        case "ble", "classic":
            BluetoothShape(dots: kind == "ble").stroke(style: StrokeStyle(lineWidth: max(1.6, size / 11), lineCap: .round, lineJoin: .round))
                .frame(width: size, height: size)
        default: Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: size * 0.85, weight: .semibold))
        }
    }

}
