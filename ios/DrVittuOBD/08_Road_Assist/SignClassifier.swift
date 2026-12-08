// ═══════════════════════════════════════════════════════════
// FILE: SignClassifier.swift
// WHAT: Classifies detected road signs (speed limit values, other signs).
// DEBUG: Used by DriveVision. SignSeen counts repeats so one wrong read is ignored.
// ═══════════════════════════════════════════════════════════

import Foundation
import Vision
import CoreImage
import SwiftUI

/// One sign found in a camera frame. Box is normalised with the origin at the top-left.
struct SignDet: Identifiable {
    let id = UUID()
    let box: CGRect
    let label: String
    let kind: String      // "limit", "stop", "giveway", "noentry", "prohibit", "warning", "mandatory", "info", "noparking", "taught", "unknown"
    let state: Int        // 0 recognised, 1 taught by you, 2 not known yet (tap to teach)
    let say: String?
    var color: Color {
        switch kind {
        case "taught": return Theme.violet
        case "unknown": return Theme.warn
        case "mandatory", "info", "noparking": return Theme.acc
        case "warning": return Theme.orange
        default: return Theme.bad
        }
    }
}

/// A sign you taught by tapping it: what it looks like (Vision feature print) and what to call it.
struct VisualSign: Codable, Identifiable {
    var id = UUID()
    var name: String
    var speak: Bool
    var print: Data
}

/// Finds and names road signs of every family (Indian IRC-67 layout): mandatory / prohibitory red rings, stop,
/// give way, no entry, cautionary red triangles, blue mandatory circles, blue information boards, yellow warnings,
/// no-parking signs, text on boards, and any sign you taught. Warnings only – the driver stays in control.
final class SignClassifier: @unchecked Sendable {
    static let shared = SignClassifier()
    private let lock = NSLock()
    private var taught: [(VisualSign, VNFeaturePrintObservation)] = []

    init() { reload() }

    func reload() {
        let list: [VisualSign] = Store.loadRoot("signprints") ?? []
        var out: [(VisualSign, VNFeaturePrintObservation)] = []
        for v in list {
            if let o = try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: v.print) { out.append((v, o)) }
        }
        lock.lock(); taught = out; lock.unlock()
    }

    static func list() -> [VisualSign] { Store.loadRoot("signprints") ?? [] }
    static func save(_ l: [VisualSign]) { Store.saveRoot("signprints", l); SignClassifier.shared.reload() }

    // MARK: candidates by colour and shape

    struct Cand {
        var box: CGRect          // normalised, top-left origin
        var color: Int           // 1 red, 2 blue, 3 yellow
        var fill: Double         // share of the box that is the colour
        var brightIn: Double     // share of the inner half that is white / bright
        var topW: Double         // width of the colour in the top 15 % rows / box width
        var botW: Double         // same in the bottom 15 % rows
        var midBar: Double       // white share of the middle band (no-entry bar)
        var blueIn: Double       // blue share of the inner half (no parking)
        var area: Int
    }

    static func colorOf(_ c: (Double, Double, Double)) -> Int {
        let r = c.0, g = c.1, b = c.2
        if r > 95 && r > g * 1.5 && r > b * 1.35 { return 1 }
        if b > 80 && b > r * 1.5 && b > g * 1.1 { return 2 }
        if r > 150 && g > 115 && b < 100 && r > b * 1.9 && g > b * 1.5 && abs(r - g) < 90 { return 3 }
        return 0
    }

    static func candidates(_ rgb: (Int, Int) -> (Double, Double, Double), _ W: Int, _ H: Int) -> [Cand] {
        let w = 180, h = max(1, 180 * H / max(W, 1))
        var mask = [UInt8](repeating: 0, count: w * h)
        var bright = [Bool](repeating: false, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let c = rgb(x * W / w, y * H / h)
                mask[y * w + x] = UInt8(colorOf(c))
                bright[y * w + x] = (c.0 * 0.299 + c.1 * 0.587 + c.2 * 0.114) > 125 && max(c.0, c.1, c.2) - min(c.0, c.1, c.2) < 70
            }
        }
        var seen = [Bool](repeating: false, count: w * h)
        var stack: [Int] = []
        var out: [Cand] = []
        for s0 in 0..<(w * h) where mask[s0] != 0 && !seen[s0] {
            let m = mask[s0]
            stack.removeAll(keepingCapacity: true)
            stack.append(s0); seen[s0] = true
            var minX = w, maxX = 0, minY = h, maxY = 0, n = 0
            while let p = stack.popLast() {
                let x = p % w, y = p / w
                n += 1
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                if x > 0, mask[p - 1] == m, !seen[p - 1] { seen[p - 1] = true; stack.append(p - 1) }
                if x < w - 1, mask[p + 1] == m, !seen[p + 1] { seen[p + 1] = true; stack.append(p + 1) }
                if y > 0, mask[p - w] == m, !seen[p - w] { seen[p - w] = true; stack.append(p - w) }
                if y < h - 1, mask[p + w] == m, !seen[p + w] { seen[p + w] = true; stack.append(p + w) }
            }
            let bw = maxX - minX + 1, bh = maxY - minY + 1
            if n < 24 || bw < 8 || bh < 8 || bw > w * 2 / 3 || bh > h / 2 { continue }
            let asp = Double(bw) / Double(bh)
            if asp < 0.6 || asp > (m == 2 ? 2.6 : 1.6) { continue }
            func span(_ y0: Int, _ y1: Int) -> Double {
                var lo = maxX, hi = minX
                for y in y0...y1 { for x in minX...maxX where mask[y * w + x] == m { lo = min(lo, x); hi = max(hi, x) } }
                return hi >= lo ? Double(hi - lo + 1) / Double(bw) : 0
            }
            let band = max(1, bh * 15 / 100)
            let topW = span(minY, minY + band - 1), botW = span(maxY - band + 1, maxY)
            var b = 0, bl = 0, t = 0
            for yy in (minY + bh / 4)...max(minY + bh / 4, maxY - bh / 4) {
                for xx in (minX + bw / 4)...max(minX + bw / 4, maxX - bw / 4) {
                    t += 1
                    if mask[yy * w + xx] == 0 && bright[yy * w + xx] { b += 1 }
                    if mask[yy * w + xx] == 2 { bl += 1 }
                }
            }
            var mb = 0, mt = 0
            for yy in (minY + bh * 42 / 100)...max(minY + bh * 42 / 100, minY + bh * 58 / 100) {
                for xx in (minX + bw / 5)...max(minX + bw / 5, maxX - bw / 5) { mt += 1; if bright[yy * w + xx] { mb += 1 } }
            }
            let tt = Double(max(t, 1))
            out.append(Cand(box: CGRect(x: Double(minX) / Double(w), y: Double(minY) / Double(h), width: Double(bw) / Double(w), height: Double(bh) / Double(h)),
                            color: Int(m), fill: Double(n) / Double(bw * bh), brightIn: Double(b) / tt, topW: topW, botW: botW,
                            midBar: Double(mb) / Double(max(mt, 1)), blueIn: Double(bl) / tt, area: bw * bh))
        }
        return Array(out.sorted { $0.area > $1.area }.prefix(5))
    }

    // MARK: naming

    /// Words seen on signs and what they mean.
    static let words: [(String, String, String)] = [
        ("STOP", "stop", "Stop"), ("NO ENTRY", "noentry", "No entry"), ("SCHOOL", "warning", "School ahead"), ("HUMP", "warning", "Speed breaker"),
        ("SPEED BREAKER", "warning", "Speed breaker"), ("BREAKER", "warning", "Speed breaker"), ("NO PARKING", "noparking", "No parking"),
        ("NO HORN", "prohibit", "No horn"), ("HORN", "prohibit", "No horn"), ("NO OVERTAKING", "prohibit", "No overtaking"), ("OVERTAKING", "prohibit", "No overtaking"),
        ("ONE WAY", "mandatory", "One way"), ("TOLL", "info", "Toll plaza"), ("HOSPITAL", "info", "Hospital"), ("PETROL", "info", "Petrol pump"),
        ("U TURN", "prohibit", "No U-turn"), ("U-TURN", "prohibit", "No U-turn"), ("GIVE WAY", "giveway", "Give way"), ("YIELD", "giveway", "Give way"),
        ("SLOW", "warning", "Slow down"), ("DIVERSION", "warning", "Diversion"), ("WORK", "warning", "Men at work"), ("ACCIDENT", "warning", "Accident-prone area"),
        ("CURVE", "warning", "Curve ahead"), ("BRIDGE", "warning", "Narrow bridge"), ("RAILWAY", "warning", "Railway crossing"), ("CROSSING", "warning", "Pedestrian crossing"),
        ("PARKING", "info", "Parking"), ("REST", "info", "Rest area"), ("FUEL", "info", "Fuel station"),
    ]

    private func crop(_ pb: CVPixelBuffer, _ ctx: CIContext, _ r: CGRect, _ W: Int, _ H: Int) -> CGImage? {
        let pad = 0.08
        let x = max(0, r.minX - r.width * pad) * Double(W), w = min(1, r.width * (1 + 2 * pad)) * Double(W)
        let yTop = max(0, r.minY - r.height * pad) * Double(H), hh = min(1, r.height * (1 + 2 * pad)) * Double(H)
        let ci = CIImage(cvPixelBuffer: pb)
        let rect = CGRect(x: x, y: Double(H) - yTop - hh, width: w, height: hh).intersection(ci.extent)
        guard rect.width > 8, rect.height > 8 else { return nil }
        return ctx.createCGImage(ci.cropped(to: rect), from: rect)
    }

    private func featurePrint(_ img: CGImage) -> VNFeaturePrintObservation? {
        let rq = VNGenerateImageFeaturePrintRequest()
        try? VNImageRequestHandler(cgImage: img, options: [:]).perform([rq])
        return rq.results?.first
    }

    private func text(_ img: CGImage) -> [String] {
        let rq = VNRecognizeTextRequest()
        rq.recognitionLevel = .accurate
        rq.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: img, options: [:]).perform([rq])
        return (rq.results ?? []).compactMap { $0.topCandidates(1).first?.string.uppercased() }
    }

    /// Feature print of a sign crop, for teaching it.
    func printData(_ pb: CVPixelBuffer, _ ctx: CIContext, _ box: CGRect) -> Data? {
        let W = CVPixelBufferGetWidth(pb), H = CVPixelBufferGetHeight(pb)
        guard let img = crop(pb, ctx, box, W, H), let fp = featurePrint(img) else { return nil }
        return try? NSKeyedArchiver.archivedData(withRootObject: fp, requiringSecureCoding: true)
    }

    /// Names every candidate: taught look first, then words on it, then its colour and shape family.
    func classify(_ pb: CVPixelBuffer, _ ctx: CIContext, _ cands: [Cand], limit: (Int, CGRect)?) -> [SignDet] {
        let W = CVPixelBufferGetWidth(pb), H = CVPixelBufferGetHeight(pb)
        lock.lock(); let known = taught; lock.unlock()
        var out: [SignDet] = []
        if let l = limit { out.append(SignDet(box: l.1, label: "Speed limit \(l.0)", kind: "limit", state: 0, say: nil)) }
        for c in cands {
            if let l = limit, l.1.intersects(c.box) { continue }
            guard let img = crop(pb, ctx, c.box, W, H) else { continue }
            // 1) a sign you taught (closest look wins)
            if !known.isEmpty, let fp = featurePrint(img) {
                var best: (VisualSign, Float)? = nil
                for (v, o) in known {
                    var d: Float = 0
                    if (try? fp.computeDistance(&d, to: o)) != nil, d < (best?.1 ?? .greatestFiniteMagnitude) { best = (v, d) }
                }
                if let b = best, b.1 < 0.62 {
                    out.append(SignDet(box: c.box, label: b.0.name, kind: "taught", state: 1, say: b.0.speak ? b.0.name : nil)); continue
                }
            }
            // 2) words on the sign
            let words = text(img).joined(separator: " ")
            if let w = SignClassifier.words.first(where: { words.contains($0.0) }) {
                out.append(SignDet(box: c.box, label: w.2, kind: w.1, state: 0, say: w.2)); continue
            }
            // 3) colour and shape family
            if let (kind, label) = SignClassifier.family(c, words) {
                out.append(SignDet(box: c.box, label: label, kind: kind, state: 0, say: label))
            } else {
                out.append(SignDet(box: c.box, label: "? tap to teach", kind: "unknown", state: 2, say: nil))
            }
        }
        return out
    }

    /// Shape and colour rules for the sign families.
    static func family(_ c: Cand, _ words: String) -> (String, String)? {
        let triUp = c.topW < 0.4 && c.botW > 0.7
        let triDown = c.topW > 0.7 && c.botW < 0.4
        let round = c.topW >= 0.25 && c.topW <= 0.8 && c.botW >= 0.25 && c.botW <= 0.8
        switch c.color {
        case 1:
            if triDown { return ("giveway", "Give way") }
            if triUp && c.brightIn > 0.2 { return ("warning", "Warning sign ahead") }
            if c.fill > 0.6 && c.midBar > 0.55 && round { return ("noentry", "No entry") }
            if c.fill > 0.6 && c.brightIn > 0.05 && c.brightIn < 0.5 { return ("stop", "Stop") }
            if c.fill < 0.65 && c.blueIn > 0.3 { return ("noparking", "No parking or stopping") }
            if c.fill < 0.65 && c.brightIn > 0.3 && round { return ("prohibit", words.isEmpty ? "Prohibitory sign" : "Prohibitory sign: " + String(words.prefix(24))) }
            return nil
        case 2:
            if round && c.fill > 0.5 && c.fill < 0.9 { return ("mandatory", "Mandatory sign") }
            if c.fill > 0.75 { return ("info", words.isEmpty ? "Information sign" : String(words.prefix(28)).capitalized) }
            return nil
        case 3:
            return ("warning", "Warning sign ahead")
        default: return nil
        }
    }
}

/// Signs this drive, for the ADAS page list.
struct SignSeen: Identifiable { let id = UUID(); let t: Date; let label: String; let kind: String }
