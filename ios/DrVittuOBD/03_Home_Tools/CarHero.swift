// ═══════════════════════════════════════════════════════════
// FILE: CarHero.swift
// WHAT: Home vehicle card showing link state (offline, connecting, connected, ignition off); no car drawing.
// DEBUG: State is passed in from HomeView; only drawing code lives here.
// ═══════════════════════════════════════════════════════════

import SwiftUI

/// Home vehicle card with a live link status (same as the Android CarHeroView).
/// state 0 offline, 1 connecting, 2 connected (road lines move with speed), 3 ignition off.
struct CarHeroView: View {
    let state: Int
    let title: String
    let subtitle: String
    var speed: Double = 0
    var linkKind = ""
    var chips: [(String, String)] = []

    private func hex(_ h: UInt32, _ a: Double = 1) -> Color { Color(red: Double((h >> 16) & 255) / 255, green: Double((h >> 8) & 255) / 255, blue: Double(h & 255) / 255, opacity: a) }
    private var accent: Color {
        switch state { case 2: return hex(0x00E5FF); case 1: return hex(0xFFB300); case 3: return hex(0x26C6B0); default: return hex(0x8E9BAA) }
    }

    var body: some View {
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

    private func draw(_ c: inout GraphicsContext, _ s: CGSize, _ t: Double) {
        let w = s.width, h = s.height, acc = accent
        c.fill(Path(CGRect(origin: .zero, size: s)), with: .linearGradient(Gradient(colors: [hex(0x17324F), hex(0x0A1016)]), startPoint: .zero, endPoint: CGPoint(x: w, y: h)))
        c.fill(Path(CGRect(origin: .zero, size: s)), with: .radialGradient(Gradient(colors: [acc.opacity(state == 0 ? 0.12 : 0.33), .clear]), center: CGPoint(x: w * 0.62, y: h * 0.62), startRadius: 0, endRadius: w * 0.5))
        let roadTop = h * 0.80
        c.fill(Path(CGRect(x: 0, y: roadTop, width: w, height: h - roadTop)), with: .color(hex(0x0C1116)))
        var top = Path(); top.move(to: CGPoint(x: 0, y: roadTop)); top.addLine(to: CGPoint(x: w, y: roadTop))
        c.stroke(top, with: .color(hex(0x33414F)), lineWidth: 2)
        let dash = 26.0
        let off = state == 2 ? (t * (30 + speed * 2.2)).truncatingRemainder(dividingBy: 2 * dash) : 0
        var lane = Path(); let ly = roadTop + (h - roadTop) * 0.55
        lane.move(to: CGPoint(x: -off, y: ly)); lane.addLine(to: CGPoint(x: w + 2 * dash, y: ly))
        c.stroke(lane, with: .color(hex(0x55657A)), style: StrokeStyle(lineWidth: 2.5, dash: [dash, dash]))
    }
}

/// Bluetooth rune (SF Symbols has none). `dots` adds the two Low-Energy dots, like the Android BLE icon.
struct BluetoothShape: Shape {
    var dots = false
    func path(in r: CGRect) -> Path {
        var p = Path()
        let w = r.width, h = r.height
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + w * x, y: r.minY + h * y) }
        p.move(to: pt(0.26, 0.30)); p.addLine(to: pt(0.74, 0.70)); p.addLine(to: pt(0.50, 0.92)); p.addLine(to: pt(0.50, 0.08))
        p.addLine(to: pt(0.74, 0.30)); p.addLine(to: pt(0.26, 0.70))
        if dots {
            p.addEllipse(in: CGRect(x: r.minX + w * 0.02, y: r.minY + h * 0.46, width: w * 0.08, height: h * 0.08))
            p.addEllipse(in: CGRect(x: r.minX + w * 0.90, y: r.minY + h * 0.46, width: w * 0.08, height: h * 0.08))
        }
        return p
    }
}

/// Symbol of the adapter link: WiFi, Bluetooth LE or classic Bluetooth. Unknown (never connected) shows the radio waves.
struct LinkGlyph: View {
    let kind: String
    var size: CGFloat = 18
    var body: some View {
        switch kind {
        case "wifi": Image(systemName: "wifi").font(.system(size: size * 0.85, weight: .semibold))
        case "ble", "classic":
            BluetoothShape(dots: kind == "ble").stroke(style: StrokeStyle(lineWidth: max(1.6, size / 11), lineCap: .round, lineJoin: .round))
                .frame(width: size, height: size)
        default: Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: size * 0.85, weight: .semibold))
        }
    }
}
