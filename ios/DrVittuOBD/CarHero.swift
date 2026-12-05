// ═══════════════════════════════════════════════════════════
// FILE: CarHero.swift
// WHAT: Illustrated compact SUV on Home showing link state (offline, connecting, connected, ignition
//        off).
// DEBUG: State is passed in from HomeView; only drawing code lives here.
// ═══════════════════════════════════════════════════════════

import SwiftUI

/// Illustrated compact SUV with a live link status, ported from the Android CarHeroView.
/// state 0 offline (grey), 1 connecting (amber, radio waves), 2 connected (blue, lights on, wheels turn), 3 ignition off (teal).
struct CarHeroView: View {
    let state: Int
    let title: String
    let subtitle: String
    var speed: Double = 0
    var linkIcon = "dot.radiowaves.left.and.right"
    var chips: [(String, String)] = []

    private func hex(_ h: UInt32, _ a: Double = 1) -> Color { Color(red: Double((h >> 16) & 255) / 255, green: Double((h >> 8) & 255) / 255, blue: Double(h & 255) / 255, opacity: a) }
    private var colors: (Color, Color) {
        switch state { case 2: return (hex(0x3D8BFF), hex(0x14366B)); case 1: return (hex(0xFFB74D), hex(0x7A4A00)); case 3: return (hex(0x26C6B0), hex(0x0B4A44)); default: return (hex(0x6B7886), hex(0x262F38)) }
    }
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
                    Image(systemName: linkIcon).font(.system(size: 16, weight: .semibold)).foregroundColor(accent)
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

        if true { return }   // car illustration intentionally hidden
        let carW = w * 0.66, sc = carW / 100
        var g = c
        g.translateBy(x: w - carW - w * 0.05, y: roadTop - 29 * sc + 5 * sc)
        g.scaleBy(x: sc, y: sc)
        func P(_ pts: [(Double, Double)]) -> Path { var p = Path(); p.move(to: CGPoint(x: pts[0].0, y: pts[0].1)); for q in pts.dropFirst() { p.addLine(to: CGPoint(x: q.0, y: q.1)) }; p.closeSubpath(); return p }
        func line(_ a: (Double, Double), _ b: (Double, Double), _ col: Color, _ lw: Double) { var p = Path(); p.move(to: CGPoint(x: a.0, y: a.1)); p.addLine(to: CGPoint(x: b.0, y: b.1)); g.stroke(p, with: .color(col), lineWidth: lw) }
        func circle(_ x: Double, _ y: Double, _ r: Double) -> Path { Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }

        let on = state == 2
        if on { g.fill(P([(96, 20), (130, 12), (130, 34), (96, 25)]), with: .linearGradient(Gradient(colors: [Color(red: 1, green: 0.95, blue: 0.63, opacity: 0.47), .clear]), startPoint: CGPoint(x: 96, y: 22), endPoint: CGPoint(x: 125, y: 22))) }
        g.fill(Path(ellipseIn: CGRect(x: 0, y: 29.5, width: 100, height: 12)), with: .radialGradient(Gradient(colors: [Color.black.opacity(0.6), .clear]), center: CGPoint(x: 50, y: 35.5), startRadius: 0, endRadius: 50))

        let (c1, c2) = colors
        let dark = Color(red: 12 / 255, green: 15 / 255, blue: 19 / 255)
        var body = Path()
        // Compact SUV body: short raked bonnet, upright cabin, gently sloping roof and tailgate
        body.move(to: CGPoint(x: 3, y: 31)); body.addLine(to: CGPoint(x: 3, y: 21))
        body.addCurve(to: CGPoint(x: 6, y: 15), control1: CGPoint(x: 3, y: 18), control2: CGPoint(x: 4, y: 16)); body.addLine(to: CGPoint(x: 16, y: 8.2))
        body.addCurve(to: CGPoint(x: 28, y: 5.6), control1: CGPoint(x: 20, y: 6.6), control2: CGPoint(x: 24, y: 5.6)); body.addLine(to: CGPoint(x: 62, y: 5.4))
        body.addCurve(to: CGPoint(x: 80, y: 14.4), control1: CGPoint(x: 70, y: 5.6), control2: CGPoint(x: 76, y: 10)); body.addLine(to: CGPoint(x: 90, y: 17.2))
        body.addCurve(to: CGPoint(x: 97.6, y: 22.5), control1: CGPoint(x: 94.5, y: 18), control2: CGPoint(x: 97.6, y: 19.6)); body.addLine(to: CGPoint(x: 97.6, y: 31)); body.closeSubpath()
        g.fill(body, with: .linearGradient(Gradient(stops: [.init(color: c1.opacity(0.85), location: 0), .init(color: c1, location: 0.25), .init(color: c2.opacity(0.75), location: 0.62), .init(color: c2, location: 1)]), startPoint: CGPoint(x: 0, y: 6), endPoint: CGPoint(x: 0, y: 31)))
        var clip = g; clip.clip(to: body)
        let gl = state == 0 ? 0.16 : 0.35
        clip.fill(Path(CGRect(x: 3, y: 17, width: 95, height: 4.5)), with: .linearGradient(Gradient(colors: [.white.opacity(0), .white.opacity(gl)]), startPoint: CGPoint(x: 0, y: 17), endPoint: CGPoint(x: 0, y: 21.5)))
        clip.fill(Path(CGRect(x: 3, y: 21.5, width: 95, height: 2.5)), with: .linearGradient(Gradient(colors: [.white.opacity(gl), .white.opacity(0)]), startPoint: CGPoint(x: 0, y: 21.5), endPoint: CGPoint(x: 0, y: 24)))
        clip.fill(P([(3, 27.6), (97.6, 27.2), (97.6, 31), (3, 31)]), with: .linearGradient(Gradient(colors: [hex(0x2A3037), dark]), startPoint: CGPoint(x: 0, y: 27.2), endPoint: CGPoint(x: 0, y: 31)))

        let glass = GraphicsContext.Shading.linearGradient(Gradient(colors: [hex(0xE3F6FF, state == 0 ? 0.47 : 0.92), hex(0x2F5D86, state == 0 ? 0.47 : 0.92)]), startPoint: CGPoint(x: 0, y: 7.8), endPoint: CGPoint(x: 0, y: 16))
        let w1 = P([(14.5, 15.6), (19.6, 9.4), (22, 8.4), (45.6, 8.4), (45.6, 15.6)])
        var w2 = Path(); w2.move(to: CGPoint(x: 49.2, y: 8.4)); w2.addLine(to: CGPoint(x: 63, y: 8.4)); w2.addCurve(to: CGPoint(x: 77.5, y: 15.6), control1: CGPoint(x: 69, y: 8.8), control2: CGPoint(x: 74, y: 12)); w2.addLine(to: CGPoint(x: 49.2, y: 15.6)); w2.closeSubpath()
        g.fill(w1, with: glass); g.fill(w2, with: glass)
        line((52, 14.8), (60, 9.2), .white.opacity(0.27), 0.9); line((27, 14.8), (33, 9.2), .white.opacity(0.27), 0.9)
        g.fill(Path(CGRect(x: 45.6, y: 7.4, width: 3.6, height: 8.6)), with: .color(dark))
        line((17, 6.6), (66, 6.0), dark, 1.5)                                                    // dark roof band
        line((22, 4.6), (62, 4.4), Color(red: 0.75, green: 0.78, blue: 0.82, opacity: 0.95), 0.9) // roof rail
        line((10, 16.4), (79, 16.4), Color(red: 0.84, green: 0.88, blue: 0.92, opacity: 0.55), 0.5)
        for (a, b) in [((24.0, 16.0), (24.0, 27.4)), ((47.4, 16.0), (47.4, 27.5)), ((72.5, 16.8), (72.5, 27.4))] { line(a, b, .black.opacity(0.65), 0.5) }
        line((37, 19.4), (42, 19.4), Color(white: 0.93), 0.9); line((60, 19.6), (65, 19.6), Color(white: 0.93), 0.9)
        line((8, 22.4), (91, 20.6), .white.opacity(0.32), 0.5); line((8, 24), (91, 22.2), .black.opacity(0.43), 0.5)
        // split headlamp: slim daytime strip above, lamp below
        g.fill(P([(90.6, 18.4), (96.8, 19.8), (96.8, 21.8), (91.4, 20.6)]), with: .color(on ? hex(0xFFF9C4) : hex(0xB8C4CC)))
        g.fill(Path(roundedRect: CGRect(x: 93.4, y: 23.6, width: 4, height: 2), cornerRadius: 0.8), with: .color(on ? hex(0xFFE082) : hex(0x55616B)))
        g.fill(Path(roundedRect: CGRect(x: 91.5, y: 27.6, width: 6.1, height: 2.6), cornerRadius: 0.8), with: .color(hex(0x4A5560)))   // skid plate
        // tail light
        g.fill(P([(3.1, 17.8), (5.2, 15.8), (6.6, 17.6), (3.2, 21.4)]), with: .color(on ? hex(0xFF3030) : hex(0x7A3C3C)))

        let ang = on ? (t * speed * 9).truncatingRemainder(dividingBy: 360) : 0
        for wx in [22.0, 77.0] {
            g.fill(circle(wx, 29, 11.2), with: .color(hex(0x07090B)))   // wheel arch
            g.stroke(circle(wx, 29, 11.2), with: .color(hex(0x2A3037)), lineWidth: 0.8)
            g.fill(circle(wx, 29, 9.4), with: .color(hex(0x06080A)))
            g.fill(circle(wx, 29, 8.0), with: .color(hex(0x14181C)))
            g.stroke(circle(wx, 29, 7.2), with: .color(hex(0x2A3037)), lineWidth: 0.7)
            g.fill(circle(wx, 29, 5.4), with: .linearGradient(Gradient(colors: [hex(0xE8EEF3), hex(0x6D7A86)]), startPoint: CGPoint(x: wx - 5, y: 24), endPoint: CGPoint(x: wx + 5, y: 34)))
            g.fill(circle(wx, 29, 4.2), with: .color(hex(0x2B333A)))
            g.fill(circle(wx, 29, 3.2), with: .color(hex(0xB73A3A)))
            g.fill(circle(wx, 29, 2.9), with: .color(hex(0x59646E)))
            for k in 0..<5 {
                for d in [-7.0, 7.0] {
                    let a = (ang + Double(k) * 72 + d) * .pi / 180
                    line((wx, 29), (wx + 5.2 * cos(a), 29 + 5.2 * sin(a)), hex(0xE1E8EE), 1.05)
                }
            }
            g.fill(circle(wx, 29, 1.1), with: .color(hex(0xC5CED6)))
        }
        if state == 1 || state == 2 {
            for k in 0..<3 {
                let ph = (t * (state == 1 ? 0.9 : 0.5) + Double(k) / 3).truncatingRemainder(dividingBy: 1)
                var arc = Path(); let r = 6 + ph * 32
                arc.addArc(center: CGPoint(x: 44, y: 17), radius: r, startAngle: .degrees(250), endAngle: .degrees(350), clockwise: false)
                g.stroke(arc, with: .color(acc.opacity((1 - ph) * 0.8)), lineWidth: 1.2)
            }
            g.fill(circle(44, 17, 1.8), with: .color(acc))
        }
    }
}
