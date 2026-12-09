// ═══════════════════════════════════════════════════════════
// FILE: DrivingStyle.swift
// WHAT: Driving style score, radar and donut charts, per-trip behaviour (harsh braking,
//        acceleration, speeding).
// DEBUG: DrivingStyleView aggregates trips; TripBehaviourCard shows one trip. Thresholds are in
//        this file.
// ═══════════════════════════════════════════════════════════

import SwiftUI
import Charts
import UIKit

/// Six-axis driving profile (Smooth, Braking, Cornering, Speed, Idle, Engine), 0–100 each, like the Android RadarView.
struct RadarChart: View {
    let labels: [String]
    let values: [Double]
    var color: Color = Theme.violet
    var height: CGFloat = 240
    static func pt(_ c: CGPoint, _ r: CGFloat, _ i: Int, _ n: Int, _ f: Double) -> CGPoint {
        let a = -Double.pi / 2 + 2 * Double.pi * Double(i) / Double(n)
        return CGPoint(x: c.x + r * CGFloat(f * cos(a)), y: c.y + r * CGFloat(f * sin(a)))
    }
}

/// Driving counters of a set of trips.
struct StyleTotals {
    var ra = 0, hb = 0, sb = 0, co = 0, os = 0, orv = 0, cr = 0, li = 0
    var osS = 0.0, km = 0.0, hours = 0.0, idleH = 0.0
    init(_ trips: [Trip]) {
        for t in trips {
            ra += t.rapidAcc ?? 0; hb += t.hardBrake ?? 0; sb += t.suddenBrake ?? 0; co += t.corner ?? 0
            os += t.overspeed ?? 0; orv += t.overRev ?? 0; cr += t.coldRev ?? 0; li += t.longIdle ?? 0
            osS += t.overspeedS ?? 0; km += t.distanceKm; hours += t.durationS / 3600; idleH += t.idleS / 3600
        }
    }
    var p100: Double { 100 / max(km, 1) }
    func cl(_ x: Double) -> Double { max(0, min(100, x)) }
    /// Same formulas as the Android "Driving profile" radar.
    var radar: [Double] {
        [cl(100 - Double(ra) * p100 * 8), cl(100 - Double(hb + sb * 2) * p100 * 8), cl(100 - Double(co) * p100 * 10),
         cl(100 - osS / max(hours * 3600, 1) * 500), cl(100 - idleH / max(hours, 0.01) * 300), cl(100 - Double(orv + cr) * p100 * 10)]
    }
    static let axes = ["Smooth", "Braking", "Cornering", "Speed", "Idle", "Engine"]
    var donut: [(String, Double, Color)] {
        [("Rapid acc", Double(ra), Theme.orange), ("Hard brake", Double(hb), Theme.warn), ("Sudden brake", Double(sb), Theme.bad),
         ("Cornering", Double(co), Theme.violet), ("Overspeed", Double(os), Theme.pink), ("Over-rev", Double(orv + cr), Theme.cyan), ("Long idle", Double(li), Theme.dim)]
    }
    var events: Int { ra + hb + sb + co + os + orv + cr + li }
}

/// One row of the behaviour table: icon, name, count and the rate per 100 km.
struct BehaviourRow: View {
    let icon: String
    let color: Color
    let name: String
    let count: String
    let rate: String?
}

/// "Driving behaviour" for one drive on the Trip details page (counters, profile, tips, link to Driving style).
struct TripBehaviourCard: View {
    let trip: Trip
}

/// Driving style / analysis page (same content as the Android AnalysisPage, laid out compactly).
struct DrivingStyleView: View {
    @EnvironmentObject var store: Store
    @AppStorage("styleDays") var days = 30
    @State var share: PDFItem?
    @State var chart = 0

    var cur: String { store.vehicle.currency }
    let grid3 = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]
    let grid2 = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    func trips() -> [Trip] {
        let since: Date = days == 0 ? .distantPast : Date().addingTimeInterval(-Double(days) * 86400)
        return store.statTrips.filter { $0.start >= since }.sorted { $0.start < $1.start }
    }

    // MARK: compact pieces

    func dayRows() -> [(String, Double)] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return (0..<14).reversed().map { i in
            let st = cal.date(byAdding: .day, value: -i, to: today) ?? today
            let e = st.addingTimeInterval(86400)
            let km: Double = store.statTrips.filter { $0.start >= st && $0.start < e }.reduce(0.0) { $0 + $1.distanceKm }
            return (st.text("d"), km)
        }
    }

    func per(_ n: Int, _ p: Double) -> String { String(format: "%.1f/100km", Double(n) * p) }

    func heatCells() -> ([Double], Int) {
        let cal = Calendar.current
        let start = cal.date(byAdding: .day, value: -83, to: cal.startOfDay(for: Date())) ?? Date()
        var arr = [Double](repeating: 0, count: 84)
        for t in store.statTrips where t.start >= start {
            let i = Int(t.start.timeIntervalSince(start) / 86400)
            if i >= 0 && i < 84 { arr[i] += t.distanceKm }
        }
        let wd = (cal.component(.weekday, from: start) + 5) % 7
        return (arr, wd)
    }

    func chips(_ ts: [Trip], _ s: StyleTotals, _ arr: [Double]) -> [(String, String, Color)] {
        var streak = 0
        var i = arr[83] > 0 ? 83 : 82
        while i >= 0 && arr[i] > 0 { streak += 1; i -= 1 }
        let active = arr.filter { $0 > 0 }.count
        let wsum: Double = ts.reduce(0.0) { $0 + Double($1.driveScore) * $1.distanceKm }
        let score = wsum / max(s.km, 0.1)
        var out: [(String, String, Color)] = [("\(streak)-day streak", "flag.fill", streak >= 3 ? Theme.orange : Theme.dim), ("\(active) active days", "calendar", Theme.acc)]
        if score >= 85 && s.km > 50 { out.append(("Smooth operator", "shield.fill", Theme.good)) }
        if s.idleH / max(s.hours, 0.01) < 0.10 && s.km > 50 { out.append(("Idle-free", "leaf.fill", Theme.cyan)) }
        if Double(s.hb + s.sb) * s.p100 < 1 && s.km > 50 { out.append(("Calm braker", "checkmark.circle.fill", Theme.violet)) }
        if s.km >= 1000 { out.append(("1000 km club", "road.lanes", Theme.pink)) }
        return out
    }

    func tips(_ ts: [Trip], _ s: StyleTotals) -> [String] {
        var out: [String] = []
        let idleFuel: Double = ts.reduce(0.0) { $0 + ($1.idleFuel ?? 0) }
        let idleShare = s.idleH / max(s.hours, 0.01)
        if idleShare > 0.15 { out.append(String(format: "Idle time is %.0f%% of driving – switch off during long waits (saved ≈ %.1f L).", idleShare * 100, idleFuel)) }
        if Double(s.hb + s.sb) * s.p100 > 3 { out.append("Frequent hard braking – keep a larger following distance and anticipate signals.") }
        if Double(s.ra) * s.p100 > 3 { out.append("Frequent rapid acceleration – smoother throttle can improve economy 10–20 %.") }
        if s.osS > 600 { out.append("Spent " + hms(s.osS) + " above \(store.vehicle.speedAlert) km/h – fuel use rises sharply above ~90 km/h.") }
        if s.cr > 0 { out.append("High RPM with a cold engine \(s.cr) time(s) – let the engine warm up gently.") }
        if Double(s.co) * s.p100 > 2 { out.append("Harsh cornering – slow down before bends.") }
        let due = store.dueList().filter { $0.overdue }
        if !due.isEmpty { out.append("Overdue service: " + due.map { $0.item.name }.joined(separator: ", ")) }
        if out.isEmpty { out.append("Great driving – no issues found in this period. 👍") }
        return out
    }

    // MARK: PDF

    func report(_ ts: [Trip], _ s: StyleTotals) {
        let W: CGFloat = 595, H: CGFloat = 842, m: CGFloat = 40
        let km: Double = s.km
        let fuel: Double = ts.reduce(0.0) { $0 + $1.fuelL }
        let cost: Double = ts.reduce(0.0) { $0 + $1.cost(store.vehicle.fuelPrice) }
        var lines: [String] = []
        lines.append("Trips: \(ts.count)")
        lines.append("Distance: " + Units.distText(km, 1))
        lines.append(String(format: "Driving time: %.1f h", s.hours))
        lines.append(String(format: "Fuel used: %.1f L · economy %@", fuel, fuel > 0 ? Units.econText(km / fuel) : "--"))
        lines.append("Fuel cost: " + cur + String(format: "%.0f", cost))
        lines.append("")
        lines.append("Driving behaviour (count · per 100 km)")
        lines.append(String(format: "Rapid acceleration %d · %.1f", s.ra, Double(s.ra) * s.p100))
        lines.append(String(format: "Hard braking %d · %.1f", s.hb, Double(s.hb) * s.p100))
        lines.append(String(format: "Sudden braking %d · %.1f", s.sb, Double(s.sb) * s.p100))
        lines.append(String(format: "Harsh cornering %d · %.1f", s.co, Double(s.co) * s.p100))
        lines.append("Overspeed \(s.os) · " + hms(s.osS) + " total")
        lines.append("Over-rev \(s.orv) · cold high-RPM \(s.cr) · long idle \(s.li)")
        lines.append("")
        let ax = StyleTotals.axes, rv = s.radar
        lines.append("Driving profile: " + ax.indices.map { ax[$0] + String(format: " %.0f", rv[$0]) }.joined(separator: " · "))
        lines.append("")
        lines.append("Suggestions")
        for t in tips(ts, s) { lines.append("• " + t) }
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: W, height: H)).pdfData { ctx in
            ctx.beginPage()
            var y: CGFloat = m
            let title = "Driving report – " + store.vehicle.name
            (title as NSString).draw(at: CGPoint(x: m, y: y), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 20)])
            y += 30
            let sub = (days == 0 ? "All time" : "Last \(days) days") + " · " + Date().text("dd MMM yyyy")
            (sub as NSString).draw(at: CGPoint(x: m, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.darkGray])
            y += 26
            for l in lines {
                let r = CGRect(x: m, y: y, width: W - 2 * m, height: 200)
                let h = (l as NSString).boundingRect(with: r.size, options: .usesLineFragmentOrigin, attributes: [.font: UIFont.systemFont(ofSize: 12)], context: nil).height
                if y + h > H - m { ctx.beginPage(); y = m }
                (l as NSString).draw(in: CGRect(x: m, y: y, width: W - 2 * m, height: h + 2), withAttributes: [.font: UIFont.systemFont(ofSize: 12)])
                y += max(h, 14) + 3
            }
            ("Dr. Vittu OBDII Pro – software developed by Dilip Kumar TD" as NSString).draw(at: CGPoint(x: m, y: H - m), withAttributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.gray])
        }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("Driving_report_" + Date().text("yyyyMMdd") + ".pdf")
        if (try? data.write(to: u)) != nil { share = PDFItem(url: u) }
    }
}
