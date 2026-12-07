// ═══════════════════════════════════════════════════════════
// FILE: CarHealth.swift
// WHAT: Car health overview: service, battery, codes and fuel combined into one score with a
//        drawing.
// DEBUG: HealthItem is one row; CarHealth builds the list from Store and OBDManager. Wrong
//        score: look in CarHealth.items.
// ═══════════════════════════════════════════════════════════

import SwiftUI

struct HealthItem: Identifiable {
    let id = UUID()
    let name: String
    let icon: String
    let status: Int   // -1 unknown, 0 ok, 1 warn, 2 bad
    let detail: String
}

enum CarHealth {
    static func color(_ s: Int) -> Color {
        switch s {
        case 0: return Color(red: 0.24, green: 0.86, blue: 0.59)
        case 1: return Color(red: 1.0, green: 0.76, blue: 0.28)
        case 2: return Color(red: 1.0, green: 0.30, blue: 0.30)
        default: return Color(red: 0.36, green: 0.42, blue: 0.48)
        }
    }

    /// Live result merged with the last known readings (same rule as Android): a reading that is missing now shows its last value
    /// until a new reading clears the problem, so the AI watch survives disconnects and restarts.
    @MainActor static func items(_ obd: OBDManager, _ store: Store) -> [HealthItem] {
        let live = liveItems(obd, store)
        var snap: [String: [String: Any]] = [:]
        if let d = UserDefaults.standard.string(forKey: "healthSnap")?.data(using: .utf8),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: [String: Any]] { snap = o }
        var out: [HealthItem] = []
        var nsnap: [String: [String: Any]] = [:]
        for i in live {
            if i.status >= 0 {
                out.append(i)
                nsnap[i.name] = ["s": i.status, "d": i.detail]
            } else if let o = snap[i.name], let st = o["s"] as? Int, let d = o["d"] as? String {
                out.append(HealthItem(name: i.name, icon: i.icon, status: st, detail: d + " · last reading"))
                nsnap[i.name] = o
            } else { out.append(i) }
        }
        if let d = try? JSONSerialization.data(withJSONObject: nsnap, options: [.sortedKeys]), let str = String(data: d, encoding: .utf8),
           str != UserDefaults.standard.string(forKey: "healthSnap") { UserDefaults.standard.set(str, forKey: "healthSnap") }
        return out
    }

    @MainActor private static func liveItems(_ obd: OBDManager, _ store: Store) -> [HealthItem] {
        let v = obd.values
        func t(_ c: Double) -> String { Units.tempF ? String(format: "%.0f °F", c * 1.8 + 32) : String(format: "%.0f °C", c) }
        var o: [HealthItem] = []
        if let c = v[0x05] {
            o.append(c >= store.vehicle.coolantMax ? HealthItem(name: "Cooling", icon: "thermometer.high", status: 2, detail: t(c) + " – overheating")
                   : c >= store.vehicle.coolantMax - 8 ? HealthItem(name: "Cooling", icon: "thermometer.high", status: 1, detail: t(c) + " – running hot")
                   : HealthItem(name: "Cooling", icon: "thermometer.medium", status: 0, detail: t(c)))
        } else { o.append(HealthItem(name: "Cooling", icon: "thermometer.medium", status: -1, detail: "No live data")) }
        if let b = v[0x42] {
            let on = obd.engineOn
            let s = String(format: "%.1f V", b)
            o.append(on && b < 13.2 ? HealthItem(name: "Battery", icon: "battery.25", status: 2, detail: s + " – not charging")
                   : on && b > 15.0 ? HealthItem(name: "Battery", icon: "battery.100", status: 2, detail: s + " – overcharging")
                   : !on && b < 11.8 ? HealthItem(name: "Battery", icon: "battery.25", status: 2, detail: s + " – very low")
                   : !on && b < 12.3 ? HealthItem(name: "Battery", icon: "battery.50", status: 1, detail: s + " – low")
                   : HealthItem(name: "Battery", icon: "battery.100", status: 0, detail: s))
        } else { o.append(HealthItem(name: "Battery", icon: "battery.100", status: -1, detail: "No live data")) }
        if let f = v[0x2F] {
            let s = String(format: "%.0f %%", f)
            o.append(f <= store.vehicle.lowFuelPct ? HealthItem(name: "Fuel", icon: "fuelpump.fill", status: 2, detail: s + " – refuel now")
                   : f <= 25 ? HealthItem(name: "Fuel", icon: "fuelpump.fill", status: 1, detail: s + " – getting low")
                   : HealthItem(name: "Fuel", icon: "fuelpump.fill", status: 0, detail: s))
        } else { o.append(HealthItem(name: "Fuel", icon: "fuelpump.fill", status: -1, detail: "No live data")) }
        if let c = v[0x3C] {
            o.append(c > 950 ? HealthItem(name: "Catalyst", icon: "wind", status: 2, detail: t(c) + " – too hot")
                   : c > 850 ? HealthItem(name: "Catalyst", icon: "wind", status: 1, detail: t(c) + " – hot")
                   : HealthItem(name: "Catalyst", icon: "wind", status: 0, detail: t(c)))
        } else { o.append(HealthItem(name: "Catalyst", icon: "wind", status: -1, detail: "No live data")) }
        let recent30: Int = Set(store.dtcLog.filter { $0.date > Date().addingTimeInterval(-30 * 86400) }.map { $0.code }).count
        if obd.milOn { o.append(HealthItem(name: "Fault codes", icon: "exclamationmark.triangle.fill", status: 2, detail: "Check-engine light on · \(obd.dtcs.count) code(s)")) }
        else if recent30 > 0 { o.append(HealthItem(name: "Fault codes", icon: "exclamationmark.triangle.fill", status: 1, detail: "\(recent30) code(s) seen in last 30 days")) }
        else if obd.lastScan == nil { o.append(HealthItem(name: "Fault codes", icon: "exclamationmark.triangle.fill", status: -1, detail: "Not scanned yet")) }
        else { o.append(HealthItem(name: "Fault codes", icon: "exclamationmark.triangle.fill", status: 0, detail: "No active codes")) }
        let due = store.dueList()
        let over = due.filter { $0.overdue }.count, soon = due.filter { $0.soon }.count
        o.append(due.isEmpty ? HealthItem(name: "Service", icon: "wrench.and.screwdriver.fill", status: -1, detail: "No schedule yet")
               : over > 0 ? HealthItem(name: "Service", icon: "wrench.and.screwdriver.fill", status: 2, detail: "\(over) overdue")
               : soon > 0 ? HealthItem(name: "Service", icon: "wrench.and.screwdriver.fill", status: 1, detail: "\(soon) due soon")
               : HealthItem(name: "Service", icon: "wrench.and.screwdriver.fill", status: 0, detail: "All up to date"))
        if let a = v[0x0F] {
            o.append(a > 65 ? HealthItem(name: "Intake air", icon: "wind", status: 1, detail: t(a) + " – heat soak")
                   : HealthItem(name: "Intake air", icon: "wind", status: 0, detail: t(a)))
        } else { o.append(HealthItem(name: "Intake air", icon: "wind", status: -1, detail: "No live data")) }
        let week = store.trips.filter { $0.start > Date().addingTimeInterval(-7 * 86400) }
        let wkm: Double = week.reduce(0.0) { $0 + $1.distanceKm }
        if wkm > 1 {
            let sc: Double = week.reduce(0.0) { $0 + Double($1.driveScore) * $1.distanceKm } / wkm
            o.append(sc < 55 ? HealthItem(name: "Driving", icon: "speedometer", status: 2, detail: String(format: "Score %.0f – rough", sc))
                   : sc < 75 ? HealthItem(name: "Driving", icon: "speedometer", status: 1, detail: String(format: "Score %.0f", sc))
                   : HealthItem(name: "Driving", icon: "speedometer", status: 0, detail: String(format: "Score %.0f – smooth", sc)))
        } else { o.append(HealthItem(name: "Driving", icon: "speedometer", status: -1, detail: "No trips this week")) }
        return o
    }

    static func score(_ i: [HealthItem]) -> Int {
        guard i.contains(where: { $0.status >= 0 }) else { return -1 }
        let pen = i.reduce(0) { $0 + ($1.status == 2 ? 22 : $1.status == 1 ? 9 : 0) }
        return max(5, min(100, 100 - pen))
    }
}

/// X-ray top view of the car with live component call-outs (same layout as the Android page).
struct CarHealthView: View {
    let items: [HealthItem]
    let score: Int

    private let places: [(String, CGFloat, CGFloat, Bool)] = [
        ("Cooling", -0.50, 0.135, true), ("Battery", 0.50, 0.135, false), ("Intake air", -0.25, 0.20, true),
        ("Fuel", 0.0, 0.89, false), ("Catalyst", -0.35, 0.80, true), ("Fault codes", 0.30, 0.36, false),
        ("Service", -0.55, 0.55, true), ("Driving", 0.55, 0.66, false)
    ]

    var body: some View {
        GeometryReader { _ in
            ZStack {
                LinearGradient(colors: [Color(red: 0.05, green: 0.12, blue: 0.16), Color(red: 0.02, green: 0.04, blue: 0.07)], startPoint: .top, endPoint: .bottom)
                TimelineView(.animation(minimumInterval: 0.05)) { tl in
                    Canvas { ctx, size in draw(ctx, size, tl.date.timeIntervalSinceReferenceDate) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color(red: 0.24, green: 0.86, blue: 0.59).opacity(0.35), lineWidth: 1))
        }
        .aspectRatio(1 / 1.55, contentMode: .fit)
    }

    /// Original top-view "scan" drawing of a car (body, glass, wheels, engine, battery, exhaust, fuel tank).
    private func drawCar(_ ctx: GraphicsContext, _ size: CGSize, _ time: Double) {
        let w = size.width, h = size.height
        let cx = w / 2, hw = w * 0.235
        let top = h * 0.04, bot = h * 0.96
        let teal = Color(red: 0.24, green: 0.86, blue: 0.59)
        func y(_ f: CGFloat) -> CGFloat { top + (bot - top) * f }
        // faint grid
        var grid = Path()
        var gy = CGFloat(0); while gy < h { grid.move(to: CGPoint(x: 0, y: gy)); grid.addLine(to: CGPoint(x: w, y: gy)); gy += 28 }
        var gx = CGFloat(0); while gx < w { grid.move(to: CGPoint(x: gx, y: 0)); grid.addLine(to: CGPoint(x: gx, y: h)); gx += 28 }
        ctx.stroke(grid, with: .color(teal.opacity(0.05)), lineWidth: 0.5)
        // ground glow
        ctx.fill(Path(ellipseIn: CGRect(x: cx - hw * 1.5, y: h * 0.25, width: hw * 3, height: h * 0.55)), with: .radialGradient(Gradient(colors: [teal.opacity(0.16), .clear]), center: CGPoint(x: cx, y: h * 0.5), startRadius: 0, endRadius: hw * 1.6))
        // wheels
        for (fx, fy) in [(-1.0, 0.17), (1.0, 0.17), (-1.0, 0.80), (1.0, 0.80)] {
            let r = CGRect(x: cx + CGFloat(fx) * hw - (fx < 0 ? 15 : -1), y: y(CGFloat(fy)) - 26, width: 14, height: 52)
            ctx.fill(Path(roundedRect: r, cornerRadius: 5), with: .color(Color(red: 0.05, green: 0.09, blue: 0.11)))
            ctx.stroke(Path(roundedRect: r, cornerRadius: 5), with: .color(teal.opacity(0.5)), lineWidth: 1)
        }
        // body outline
        var b = Path()
        b.move(to: CGPoint(x: cx - hw * 0.70, y: top))
        b.addQuadCurve(to: CGPoint(x: cx - hw, y: y(0.10)), control: CGPoint(x: cx - hw * 0.98, y: top + 2))
        b.addLine(to: CGPoint(x: cx - hw, y: y(0.90)))
        b.addQuadCurve(to: CGPoint(x: cx - hw * 0.70, y: bot), control: CGPoint(x: cx - hw * 0.98, y: bot - 2))
        b.addLine(to: CGPoint(x: cx + hw * 0.70, y: bot))
        b.addQuadCurve(to: CGPoint(x: cx + hw, y: y(0.90)), control: CGPoint(x: cx + hw * 0.98, y: bot - 2))
        b.addLine(to: CGPoint(x: cx + hw, y: y(0.10)))
        b.addQuadCurve(to: CGPoint(x: cx + hw * 0.70, y: top), control: CGPoint(x: cx + hw * 0.98, y: top + 2))
        b.closeSubpath()
        ctx.fill(b, with: .linearGradient(Gradient(colors: [teal.opacity(0.16), teal.opacity(0.04)]), startPoint: CGPoint(x: cx, y: top), endPoint: CGPoint(x: cx, y: bot)))
        ctx.stroke(b, with: .color(teal.opacity(0.8)), lineWidth: 1.6)
        // hood + boot creases
        for (a, c) in [(0.30, 0.30), (0.86, 0.86)] {
            var l = Path(); l.move(to: CGPoint(x: cx - hw * 0.86, y: y(CGFloat(a)))); l.addLine(to: CGPoint(x: cx + hw * 0.86, y: y(CGFloat(c))))
            ctx.stroke(l, with: .color(teal.opacity(0.3)), lineWidth: 1)
        }
        // glass
        var ws = Path(); ws.move(to: CGPoint(x: cx - hw * 0.78, y: y(0.34))); ws.addLine(to: CGPoint(x: cx + hw * 0.78, y: y(0.34)))
        ws.addLine(to: CGPoint(x: cx + hw * 0.64, y: y(0.43))); ws.addLine(to: CGPoint(x: cx - hw * 0.64, y: y(0.43))); ws.closeSubpath()
        var rg = Path(); rg.move(to: CGPoint(x: cx - hw * 0.64, y: y(0.72))); rg.addLine(to: CGPoint(x: cx + hw * 0.64, y: y(0.72)))
        rg.addLine(to: CGPoint(x: cx + hw * 0.74, y: y(0.80))); rg.addLine(to: CGPoint(x: cx - hw * 0.74, y: y(0.80))); rg.closeSubpath()
        for g in [ws, rg] { ctx.fill(g, with: .color(Color(red: 0.3, green: 0.7, blue: 0.9).opacity(0.18))); ctx.stroke(g, with: .color(Color(red: 0.4, green: 0.8, blue: 1).opacity(0.6)), lineWidth: 1) }
        // cabin
        let cab = CGRect(x: cx - hw * 0.62, y: y(0.43), width: hw * 1.24, height: y(0.72) - y(0.43))
        ctx.stroke(Path(roundedRect: cab, cornerRadius: 10), with: .color(teal.opacity(0.35)), lineWidth: 1)
        // seats
        for (sx, sy) in [(-0.34, 0.47), (0.34, 0.47), (-0.34, 0.64), (0.34, 0.64)] {
            ctx.stroke(Path(roundedRect: CGRect(x: cx + CGFloat(sx) * hw - 9, y: y(CGFloat(sy)) - 9, width: 18, height: 16), cornerRadius: 4), with: .color(teal.opacity(0.28)), lineWidth: 1)
        }
        // engine block with four cylinders
        let eng = CGRect(x: cx - hw * 0.46, y: y(0.14), width: hw * 0.92, height: y(0.27) - y(0.14))
        ctx.fill(Path(roundedRect: eng, cornerRadius: 6), with: .color(Color(red: 0.05, green: 0.12, blue: 0.14)))
        ctx.stroke(Path(roundedRect: eng, cornerRadius: 6), with: .color(teal.opacity(0.7)), lineWidth: 1.2)
        for i in 0..<4 {
            let ex = eng.minX + eng.width * (0.14 + 0.24 * CGFloat(i))
            ctx.stroke(Path(ellipseIn: CGRect(x: ex - 6, y: eng.midY - 6, width: 12, height: 12)), with: .color(teal.opacity(0.6)), lineWidth: 1)
        }
        // radiator + fan (front, left)
        let rad = CGRect(x: cx - hw * 0.78, y: y(0.06), width: hw * 0.9, height: 12)
        ctx.stroke(Path(roundedRect: rad, cornerRadius: 3), with: .color(teal.opacity(0.6)), lineWidth: 1)
        for i in 1..<7 { var l = Path(); let lx = rad.minX + rad.width * CGFloat(i) / 7; l.move(to: CGPoint(x: lx, y: rad.minY)); l.addLine(to: CGPoint(x: lx, y: rad.maxY)); ctx.stroke(l, with: .color(teal.opacity(0.3)), lineWidth: 0.8) }
        // battery (front right) with + and -
        let bat = CGRect(x: cx + hw * 0.34, y: y(0.095), width: hw * 0.52, height: 22)
        ctx.fill(Path(roundedRect: bat, cornerRadius: 3), with: .color(Color(red: 0.05, green: 0.12, blue: 0.14)))
        ctx.stroke(Path(roundedRect: bat, cornerRadius: 3), with: .color(teal.opacity(0.8)), lineWidth: 1.2)
        ctx.draw(Text("+").font(.system(size: 10, weight: .bold)).foregroundColor(.red.opacity(0.8)), at: CGPoint(x: bat.minX + 8, y: bat.midY))
        ctx.draw(Text("–").font(.system(size: 10, weight: .bold)).foregroundColor(Color(white: 0.7)), at: CGPoint(x: bat.maxX - 8, y: bat.midY))
        // drive line and exhaust with catalyst
        var dl = Path(); dl.move(to: CGPoint(x: cx, y: y(0.27))); dl.addLine(to: CGPoint(x: cx, y: y(0.84)))
        ctx.stroke(dl, with: .color(teal.opacity(0.18)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        var ex = Path(); ex.move(to: CGPoint(x: cx - hw * 0.30, y: y(0.27))); ex.addLine(to: CGPoint(x: cx - hw * 0.35, y: y(0.78)))
        ex.addLine(to: CGPoint(x: cx - hw * 0.22, y: y(0.86))); ex.addLine(to: CGPoint(x: cx - hw * 0.22, y: bot - 2))
        ctx.stroke(ex, with: .color(Color(red: 1, green: 0.7, blue: 0.2).opacity(0.5)), lineWidth: 3)
        ctx.fill(Path(roundedRect: CGRect(x: cx - hw * 0.35 - 8, y: y(0.74), width: 16, height: 34), cornerRadius: 6), with: .color(Color(red: 1, green: 0.7, blue: 0.2).opacity(0.35)))
        // fuel tank (rear centre)
        let tank = CGRect(x: cx - hw * 0.34, y: y(0.85), width: hw * 0.68, height: y(0.93) - y(0.85))
        ctx.fill(Path(roundedRect: tank, cornerRadius: 8), with: .color(Color(red: 0.05, green: 0.12, blue: 0.14)))
        ctx.stroke(Path(roundedRect: tank, cornerRadius: 8), with: .color(teal.opacity(0.7)), lineWidth: 1.2)
        // moving scan line
        let sy = top + (bot - top) * CGFloat((time / 4).truncatingRemainder(dividingBy: 1))
        ctx.fill(Path(CGRect(x: cx - hw - 6, y: sy - 1, width: 2 * hw + 12, height: 2)), with: .color(teal.opacity(0.35)))
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ time: Double) {
        let w = size.width, h = size.height
        let cx = w / 2, cw = w * 0.33
        let top = h * 0.06, bot = h * 0.94
        drawCar(ctx, size, time)
        // roof ring with the score
        let ry = top + (bot - top) * 0.57, rr = cw * 0.36
        ctx.fill(Path(ellipseIn: CGRect(x: cx - rr - 10, y: ry - rr - 10, width: 2 * rr + 20, height: 2 * rr + 20)), with: .color(Color(red: 0.02, green: 0.05, blue: 0.05).opacity(0.6)))
        ctx.stroke(Path(ellipseIn: CGRect(x: cx - rr, y: ry - rr, width: 2 * rr, height: 2 * rr)), with: .color(Color(red: 0.11, green: 0.17, blue: 0.23)), lineWidth: 7)
        if score >= 0 {
            var p = Path(); p.addArc(center: CGPoint(x: cx, y: ry), radius: rr, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * Double(score) / 100), clockwise: false)
            ctx.stroke(p, with: .color(CarHealth.color(score >= 80 ? 0 : score >= 55 ? 1 : 2)), style: StrokeStyle(lineWidth: 7, lineCap: .round))
        }
        ctx.draw(Text(score >= 0 ? "\(score)" : "--").font(.system(size: 24, weight: .bold)).foregroundColor(.white), at: CGPoint(x: cx, y: ry - 2))
        ctx.draw(Text("HEALTH").font(.system(size: 10)).foregroundColor(Color(white: 0.5)), at: CGPoint(x: cx, y: ry + 14))

        for (name, fx, fy, left) in places {
            guard let it = items.first(where: { $0.name == name }) else { continue }
            let x = cx + fx * cw, y = top + (bot - top) * fy
            let col = CarHealth.color(it.status)
            let det = String(it.detail.prefix(26))
            let tw = max(Double(it.name.count) * 6.4, Double(det.count) * 5.6) + 4
            let ex = left ? 10 + tw : w - 10 - tw
            var ln = Path(); ln.move(to: CGPoint(x: ex, y: y)); ln.addLine(to: CGPoint(x: x, y: y))
            ctx.stroke(ln, with: .color(col.opacity(0.47)), lineWidth: 1)
            let anchor: UnitPoint = left ? .leading : .trailing
            let tx = left ? 10.0 : w - 10
            ctx.draw(Text(it.name.loc).font(.system(size: 11)).foregroundColor(Color(red: 0.78, green: 0.83, blue: 0.87)), at: CGPoint(x: tx, y: y - 8), anchor: anchor)
            ctx.draw(Text(det.loc).font(.system(size: 10)).foregroundColor(Color(red: 0.5, green: 0.55, blue: 0.61)), at: CGPoint(x: tx, y: y + 8), anchor: anchor)
            let pulse = it.status >= 1 ? 0.5 + 0.5 * sin(time / (it.status == 2 ? 0.18 : 0.35) * 1.0) : 0
            let r = 10 + 4 * pulse
            ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(col.opacity(0.27 + 0.35 * pulse)))
            ctx.fill(Path(ellipseIn: CGRect(x: x - 6, y: y - 6, width: 12, height: 12)), with: .color(col))
            ctx.fill(Path(ellipseIn: CGRect(x: x - 2, y: y - 2, width: 4, height: 4)), with: .color(.white))
        }
    }
}
