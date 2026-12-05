// ═══════════════════════════════════════════════════════════
// FILE: TripReport.swift
// WHAT: One-page PDF drive report.
// DEBUG: Called from TripDetailView share button.
// ═══════════════════════════════════════════════════════════

import UIKit

/// One-page PDF drive report: summary, route coloured by speed, speed graph and events.
enum TripReport {
    static func pdf(trip: Trip, points: [TrackPoint], events: [DriveEvent], score: Int, vehicle v: Vehicle) -> URL? {
        let W: CGFloat = 595, H: CGFloat = 842, m: CGFloat = 36
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Drive_\(trip.start.text("yyyyMMdd_HHmm")).pdf")
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: W, height: H)).pdfData { ctx in
            ctx.beginPage()
            let c = ctx.cgContext
            func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat = 11, bold: Bool = false, color: UIColor = .black, w: CGFloat = W - 2 * m) {
                (s as NSString).draw(in: CGRect(x: x, y: y, width: w, height: size * 1.4),
                                     withAttributes: [.font: bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size), .foregroundColor: color])
            }
            c.setFillColor(UIColor(red: 0.07, green: 0.1, blue: 0.15, alpha: 1).cgColor); c.fill(CGRect(x: 0, y: 0, width: W, height: 78))
            text("Drive report", m, 18, 24, bold: true, color: .white)
            text("\(v.name) · \(trip.start.text("EEE, dd MMM yyyy, HH:mm")) – \(trip.end.text("HH:mm"))", m, 50, 11, color: UIColor(white: 0.8, alpha: 1))

            // stats grid
            let stats: [(String, String)] = [
                ("Distance", Units.distText(trip.distanceKm, 2)), ("Time", "\(Int(trip.durationS / 60)) min"), ("Drive score", "\(score) / 100"),
                ("Avg speed", String(format: "%.0f %@", Units.speed(trip.avgSpeed), Units.speedLabel)), ("Top speed", String(format: "%.0f %@", Units.speed(trip.maxSpeed), Units.speedLabel)),
                ("Economy", trip.kmpl.map { Units.econText($0) } ?? "--"), ("Idle time", "\(Int(trip.idleS / 60)) min"),
                ("Fuel (est.)", trip.fuelL > 0 ? String(format: "%.2f L", trip.fuelL) : "--"), ("Cost (est.)", trip.fuelL > 0 ? String(format: "%@%.0f", v.currency, trip.fuelL * v.fuelPrice) : "--")]
            let cw = (W - 2 * m - 20) / 3
            for (i, s) in stats.enumerated() {
                let x = m + CGFloat(i % 3) * (cw + 10), y = 92 + CGFloat(i / 3) * 52
                c.setFillColor(UIColor(white: 0.95, alpha: 1).cgColor); UIBezierPath(roundedRect: CGRect(x: x, y: y, width: cw, height: 44), cornerRadius: 8).fill()
                text(s.0, x + 10, y + 5, 9, color: .darkGray, w: cw - 20); text(s.1, x + 10, y + 20, 15, bold: true, w: cw - 20)
            }

            // route
            var y: CGFloat = 262
            text("Route (coloured by speed)", m, y, 12, bold: true); y += 20
            let box = CGRect(x: m, y: y, width: W - 2 * m, height: 270)
            c.setFillColor(UIColor(white: 0.96, alpha: 1).cgColor); c.fill(box)
            if points.count >= 2 {
                let lats = points.map { $0.lat }, lons = points.map { $0.lon }
                let la0 = lats.min()!, la1 = lats.max()!, lo0 = lons.min()!, lo1 = lons.max()!
                let kx = cos((la0 + la1) / 2 * .pi / 180)
                let spanX = max((lo1 - lo0) * kx, 1e-5), spanY = max(la1 - la0, 1e-5)
                let sc = min((box.width - 24) / spanX, (box.height - 24) / spanY)
                let ox = box.minX + (box.width - spanX * sc) / 2, oy = box.minY + (box.height - spanY * sc) / 2
                func pt(_ p: TrackPoint) -> CGPoint { CGPoint(x: ox + (p.lon - lo0) * kx * sc, y: oy + (la1 - p.lat) * sc) }
                c.setLineWidth(3); c.setLineCap(.round); c.setLineJoin(.round)
                for i in 1..<points.count {
                    let s = points[i].speed, lim = Double(v.speedAlert)
                    c.setStrokeColor((s > lim ? UIColor.red : s > lim * 0.8 ? UIColor.orange : UIColor(red: 0.1, green: 0.7, blue: 0.4, alpha: 1)).cgColor)
                    c.move(to: pt(points[i - 1])); c.addLine(to: pt(points[i])); c.strokePath()
                }
                for (p, col) in [(points.first!, UIColor.blue), (points.last!, UIColor.black)] {
                    let q = pt(p); c.setFillColor(col.cgColor); c.fillEllipse(in: CGRect(x: q.x - 5, y: q.y - 5, width: 10, height: 10))
                }
            }
            y = box.maxY + 18

            // speed graph
            text("Speed (\(Units.speedLabel))", m, y, 12, bold: true); y += 20
            let g = CGRect(x: m, y: y, width: W - 2 * m, height: 110)
            c.setFillColor(UIColor(white: 0.96, alpha: 1).cgColor); c.fill(g)
            if points.count >= 2 {
                let t0 = points.first!.t, t1 = max(points.last!.t, t0 + 1), top = max(Units.speed(trip.maxSpeed), 10) * 1.1
                c.setStrokeColor(UIColor(red: 0.1, green: 0.4, blue: 0.9, alpha: 1).cgColor); c.setLineWidth(1.4)
                let step = max(1, points.count / 400)
                for (n, i) in stride(from: 0, to: points.count, by: step).enumerated() {
                    let p = points[i]
                    let q = CGPoint(x: g.minX + (p.t - t0) / (t1 - t0) * g.width, y: g.maxY - CGFloat(Units.speed(p.speed) / top) * g.height)
                    n == 0 ? c.move(to: q) : c.addLine(to: q)
                }
                c.strokePath()
                let lim = CGFloat(Units.speed(Double(v.speedAlert)) / top)
                if lim < 1 { c.setStrokeColor(UIColor.red.cgColor); c.setLineDash(phase: 0, lengths: [4, 3]); c.move(to: CGPoint(x: g.minX, y: g.maxY - lim * g.height)); c.addLine(to: CGPoint(x: g.maxX, y: g.maxY - lim * g.height)); c.strokePath(); c.setLineDash(phase: 0, lengths: []) }
            }
            y = g.maxY + 18

            // events
            text("Events (\(events.count))", m, y, 12, bold: true); y += 18
            if events.isEmpty { text("Smooth drive: no over-speed, harsh braking or rapid acceleration.", m, y, 10.5) }
            for e in events.prefix(14) {
                let val = e.kind == 0 ? String(format: "%.0f %@", Units.speed(e.value), Units.speedLabel) : String(format: "%.0f %@/s", Units.speed(e.value), Units.speedLabel)
                text("\(Date(timeIntervalSince1970: e.t).text("HH:mm:ss"))   \(e.title)   \(val)", m, y, 10.5); y += 15
            }
            text("Dr. Vittu OBDII Pro · software developed by Dilip Kumar TD", m, H - 30, 8.5, color: .gray)
        }
        return (try? data.write(to: url)) != nil ? url : nil
    }
}
