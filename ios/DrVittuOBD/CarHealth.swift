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

    @MainActor static func items(_ obd: OBDManager, _ store: Store) -> [HealthItem] {
        let v = obd.values
        func t(_ c: Double) -> String { Units.tempF ? String(format: "%.0f °F", c * 1.8 + 32) : String(format: "%.0f °C", c) }
        var o: [HealthItem] = []
        if let c = v[0x05] {
            o.append(c >= store.vehicle.coolantMax + 9 ? HealthItem(name: "Cooling", icon: "thermometer.high", status: 2, detail: t(c) + " – overheating")
                   : c >= store.vehicle.coolantMax ? HealthItem(name: "Cooling", icon: "thermometer.high", status: 1, detail: t(c) + " – running hot")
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
        if obd.lastScan == nil { o.append(HealthItem(name: "Fault codes", icon: "exclamationmark.triangle.fill", status: -1, detail: "Not scanned yet")) }
        else if obd.milOn { o.append(HealthItem(name: "Fault codes", icon: "exclamationmark.triangle.fill", status: 2, detail: "Check-engine light on · \(obd.dtcs.count) code(s)")) }
        else if !obd.dtcs.isEmpty { o.append(HealthItem(name: "Fault codes", icon: "exclamationmark.triangle.fill", status: 1, detail: "\(obd.dtcs.count) stored code(s)")) }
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
        o.append(HealthItem(name: "Driving", icon: "speedometer", status: store.trips.isEmpty ? -1 : 0, detail: store.trips.isEmpty ? "No drives yet" : "\(store.trips.count) drives logged"))
        return o
    }

    static func score(_ i: [HealthItem]) -> Int {
        guard i.contains(where: { $0.status >= 0 }) else { return -1 }
        let pen = i.reduce(0) { $0 + ($1.status == 2 ? 22 : $1.status == 1 ? 9 : 0) }
        return max(0, 100 - pen)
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
        GeometryReader { g in
            let w = g.size.width
            let h = g.size.height
            ZStack {
                Image("car_xray").resizable().scaledToFill().frame(width: w, height: h).clipped()
                Color.black.opacity(0.24)
                TimelineView(.animation(minimumInterval: 0.05)) { tl in
                    Canvas { ctx, size in draw(ctx, size, tl.date.timeIntervalSinceReferenceDate) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color(red: 0.24, green: 0.86, blue: 0.59).opacity(0.35), lineWidth: 1))
        }
        .aspectRatio(1 / 1.55, contentMode: .fit)
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ time: Double) {
        let w = size.width, h = size.height
        let cx = w / 2, cw = w * 0.33
        let top = h * 0.06, bot = h * 0.94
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
