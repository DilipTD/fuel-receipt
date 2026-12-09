// ═══════════════════════════════════════════════════════════
// FILE: RoadView.swift
// WHAT: Road page: round limit sign, current road info, manual limit picker.
// DEBUG: LimitSign draws the sign; data from RoadAssist.
// ═══════════════════════════════════════════════════════════

import SwiftUI
import UniformTypeIdentifiers

/// Round speed-limit sign (red ring, white face).
struct LimitSign: View {
    let limit: Int?
    var estimated = false
    var size: CGFloat = 92
}

struct RoadView: View {
    @StateObject var road = RoadAssist.shared
    @EnvironmentObject var rec: Recorder
    @EnvironmentObject var obd: OBDManager
    @State var fixSheet = false
    @State var fixValue = 50
    @State var confirmClear = false
    @AppStorage("vclass") var vclass = "Car"
    @State var shareMaps: PDFItem?
    @State var importing = false
    @State var mapNote = ""

    let kinds: [(String, String, String, Color)] = [
        ("bump", "Speed breaker", "arrow.up.right.and.arrow.down.left", Theme.warn),
        ("camera", "Speed camera", "camera.fill", Theme.bad),
        ("pothole", "Bad road", "exclamationmark.triangle.fill", Theme.orange),
        ("cross", "Crossing", "figure.walk", Theme.cyan),
        ("animal", "Animals", "pawprint.fill", Theme.good),
        ("work", "Road work", "cone.fill", Theme.warn),
        ("accident", "Accident", "car.side.rear.and.collision.and.car.side.front", Theme.bad),
        ("rail", "Level crossing", "tram.fill", Theme.violet)
    ]

    func icon(_ k: String) -> (String, Color) {
        if let x = kinds.first(where: { $0.0 == k }) { return (x.2, x.3) }
        switch k {
        case "school": return ("graduationcap.fill", Theme.warn)
        case "hospital": return ("cross.fill", Theme.bad)
        case "toll": return ("indianrupeesign.circle.fill", Theme.violet)
        case "curve": return ("arrow.turn.up.right", Theme.orange)
        default: return ("exclamationmark.triangle.fill", Theme.warn)
        }
    }

    /// One road, one limit: the matched map road and the stretch you just drove (last 400 m), like the Android app.
    func canRemoveHere() -> Bool {
        if let b = road.info?.basis, b == "Set by you" { return true }
        if road.lat == 0 { return false }
        return road.hasCorrection(road.lat, road.lon)
    }

    func saveHere(_ v: Int?) {
        var la = road.lat, lo = road.lon
        if la == 0, let l = Recorder.lastShared { la = l.coordinate.latitude; lo = l.coordinate.longitude }
        guard la != 0 else { road.say("No GPS position yet"); return }
        if let w = road.info, w.wayId != 0 { road.setFix(w.wayId, v) } else if let w = road.wayNear(la, lo) { road.setFix(w, v) }
        var pts: [(Double, Double)] = [(la, lo)]
        for e in DriveLog.entries.suffix(40).reversed() where RoadGeo.meters(e.lat, e.lon, la, lo) < 400 { pts.append((e.lat, e.lon)) }
        road.setSpan(pts, v)
        if let x = v { road.say(Lf("Speed limit %@ saved for this road", "\(x)")) } else { road.say("Correction removed") }
    }

}

/// "Real speed limit here": choose 20–120 or remove your correction (same list as the Android app).
struct LimitPicker: View {
    let current: Int?
    let canRemove: Bool
    var place = ""
    let pick: (Int?) -> Void
    @Environment(\.dismiss) var dismiss
    let opts = [20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120]
    func title() -> String {
        guard let c = current else { return "Real speed limit here" }
        let n: Int = Int(Units.speed(Double(c)).rounded())
        return "Real speed limit here (now \(n) " + Units.speedLabel + ")"
    }
}
