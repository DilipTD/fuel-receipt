// ═══════════════════════════════════════════════════════════
// FILE: Theme.swift
// WHAT: Look and feel: colours, cards, pills, gauges, Units (km/mi, °C/°F, economy), floating
//        buttons, collapsing title.
// DEBUG: Change colours in Theme. Units.econText/econVal convert economy; always use them
//        instead of hard-coded km/L.
// ═══════════════════════════════════════════════════════════

import SwiftUI
import UIKit

enum Theme {
    static let bg = Color(red: 0.043, green: 0.067, blue: 0.094)
    static let card = Color(red: 0.075, green: 0.106, blue: 0.149)
    static let acc = Color(red: 0.184, green: 0.482, blue: 1.0)
    static let good = Color(red: 0.18, green: 0.74, blue: 0.52)
    static let warn = Color(red: 1.0, green: 0.70, blue: 0.0)
    static let bad = Color(red: 0.90, green: 0.22, blue: 0.23)
    static let violet = Color(red: 0.60, green: 0.45, blue: 1.0)
    static let cyan = Color(red: 0.20, green: 0.80, blue: 0.90)
    static let orange = Color(red: 1.0, green: 0.55, blue: 0.20)
    static let pink = Color(red: 1.0, green: 0.40, blue: 0.60)
    static let dim = Color(white: 0.62)
}

struct CardBox<Content: View>: View {
    let content: Content
    init(@ViewBuilder _ c: () -> Content) { content = c() }
}

/// Square-ish icon tile used for the quick actions (every tile has the same size).
struct TileLabel: View {
    let icon: String
    let title: String
    let color: Color
}

struct SectionTitle: View {
    let text: String
    let icon: String
}

struct Pill: View {
    let text: String
    let color: Color
}

/// Arc gauge (speed / rpm).
struct ArcGauge: View {
    let value: Double
    let maxValue: Double
    let unit: String
    let color: Color
    var decimals = 0
}

enum Units {
    /// Distance unit (miles when true). Set from the vehicle record.
    static var miles = false
    static func pref(_ k: String) -> String? { UserDefaults.standard.string(forKey: k) }
    static var speedMph: Bool { switch pref("u_speed") { case "mph": return true; case "kmh": return false; default: return miles } }
    static var tempF: Bool { switch pref("u_temp") { case "f": return true; case "c": return false; default: return miles } }
    static var press: String { pref("u_press") ?? (miles ? "psi" : "kpa") }
    static var econ: String { pref("u_econ") ?? (miles ? "mpgus" : "kmpl") }
    static var distLabel: String { miles ? "mi" : "km" }
    static var speedLabel: String { speedMph ? "mph" : "km/h" }
    static var tempLabel: String { tempF ? "°F" : "°C" }
    static func temp(_ c: Double) -> Double { tempF ? c * 1.8 + 32 : c }
    static func dist(_ km: Double) -> Double { miles ? km * 0.621371 : km }
    static func speed(_ kmh: Double) -> Double { speedMph ? kmh * 0.621371 : kmh }
    static func distText(_ km: Double, _ dec: Int = 1) -> String { String(format: "%.\(dec)f %@", dist(km), distLabel) }
    /// Fuel economy from km per litre, in the chosen unit.
    static func econText(_ kmpl: Double, _ dec: Int = 1) -> String {
        guard kmpl > 0 else { return "--" }
        switch econ {
        case "l100": return String(format: "%.\(dec)f L/100 km", 100 / kmpl)
        case "mpgus": return String(format: "%.\(dec)f mpg", kmpl * 2.352146)
        case "mpguk": return String(format: "%.\(dec)f mpg (UK)", kmpl * 2.824809)
        case "kmpl": return String(format: "%.\(dec)f km/L", kmpl)
        default: return String(format: "%.\(dec)f km/L", kmpl)
        }
    }
    static func econVal(_ kmpl: Double) -> Double {
        guard kmpl > 0 else { return 0 }
        switch econ { case "l100": return 100 / kmpl; case "mpgus": return kmpl * 2.352146; case "mpguk": return kmpl * 2.824809; default: return kmpl }
    }
    static var econLabel: String { econText(1).components(separatedBy: " ").dropFirst().joined(separator: " ") }
    static func pressure(_ kpa: Double) -> (Double, String) {
        switch press { case "psi": return (kpa * 0.145038, "psi"); case "bar": return (kpa / 100, "bar"); default: return (kpa, "kPa") }
    }
}

extension String {
    /// UI text in the iPhone's language (falls back to the English text itself).
    var loc: String { NSLocalizedString(self, comment: "") }
}

extension Date {
    func text(_ f: String) -> String {
        let d = DateFormatter(); d.dateFormat = f; return d.string(from: self)
    }
}

/// Swipe a card to the left to show a red Delete button (works inside a ScrollView, unlike swipeActions).
struct SwipeDelete<Content: View>: View {
    let onDelete: () -> Void
    let content: Content
    @State var off: CGFloat = 0
    @State var base: CGFloat = 0
    init(onDelete: @escaping () -> Void, @ViewBuilder _ c: () -> Content) { self.onDelete = onDelete; content = c() }
}

/// App settings shared by the Settings page and the engine code (same options as the Android app).
enum Prefs {
    static var u: UserDefaults { .standard }
    static func d(_ k: String, _ def: Double) -> Double { u.object(forKey: k) as? Double ?? def }
    static func b(_ k: String, _ def: Bool) -> Bool { u.object(forKey: k) as? Bool ?? def }
    static var accelG: Double { d("accelG", 0.22) }
    static var brakeG: Double { d("brakeG", 0.24) }
    static var suddenG: Double { d("suddenG", 0.40) }
    static var cornerG: Double { d("cornerG", 0.30) }
    static var longIdleS: Double { d("longIdleS", 300) }
    /// Over-rev limit of the vehicle (Android Vehicle.rpmLimit, default 4500).
    static var rpmLimit: Double { d("rpmLimit", 4500) }
    static var speedCorrPct: Double { d("speedCorrPct", 0) }
    static var speedSource: String { u.string(forKey: "speedSource") ?? "car" }
    static var protocolCode: String { u.string(forKey: "obdProtocol") ?? "0" }
    static var pollDelayMs: Double { d("pollDelayMs", 0) }
    static var autoTrip: Bool { b("autoTrip", true) }
    static var gpsTrips: Bool { b("gpsTrips", false) }
    static var tripMergeMin: Double { d("tripMergeMin", 3) }
    static var drvStartSpeed: Double { d("drvStartSpeed", 8) }
    static var drvStartSecs: Double { d("drvStartSecs", 4) }
    static var drvCooldownS: Double { d("drvCooldownS", 15) }
    static var drvEndMin: Double { d("drvEndMin", 3) }
    static var drvIgnoreEarlyMin: Double { d("drvIgnoreEarlyMin", 0) }
    static var drvOffSecs: Double { d("drvOffSecs", 90) }
    static var drvMinLenMin: Double { d("drvMinLenMin", 0) }
    static var drvMinDistKm: Double { d("drvMinDistKm", 0) }
    static var skipVin: Bool { b("skipVin", false) }
    static var warmStart: Bool { b("warmStart", false) }
    static var autoDtc: Bool { b("autoDtc", true) }   // same default as the Android app
    static var keepScreenOn: Bool { b("keepScreenOn", true) }   // same default as the Android app
    static var autoConnect: Bool { b("autoConnect", true) }
    static var autoReconnect: Bool { b("autoReconnect", true) }
    /// Background logging: keep waiting for the adapter and record drives while the app is in the background or was closed by iOS.
    static var bgLog: Bool { b("bgLog", true) }
    /// 0 = full speed, 1 = balanced (default), 2 = eco: how much the app slows down while the car is parked or the app is in the background.
    static var powerMode: Int { UserDefaults.standard.object(forKey: "powerMode") as? Int ?? 1 }
    static var alertNotify: Bool { b("alertNotify", true) }
    static var voiceAlerts: Bool { b("voiceAlerts", true) }
}

/// Closes the keyboard when you tap anywhere outside a text field (number pads have no return key).
final class KeyboardDismisser: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardDismisser()
    func install() {
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            for w in ws.windows where !(w.gestureRecognizers ?? []).contains(where: { $0.name == "kbDismiss" }) {
                let t = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
                t.name = "kbDismiss"; t.cancelsTouchesInView = false; t.delegate = self
                w.addGestureRecognizer(t)
            }
        }
    }
    @objc func tap(_ g: UITapGestureRecognizer) { g.view?.endEditing(true) }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var v: UIView? = touch.view
        while let x = v { if x is UITextField || x is UITextView { return false }; v = x.superview }
        return true
    }
}

func hideKeyboard() { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }

extension View {
    /// "Done" above the keyboard plus swipe-down to close it.
    func keyboardDone() -> some View {
        self.scrollDismissesKeyboard(.interactively)
            .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { hideKeyboard() }.font(.system(size: 16, weight: .bold)) } }
    }
}

/// Floating "page up" and "+" buttons shown at the bottom-right of long lists (Drives, Fill-ups).
struct FloatingActions: View {
    let proxy: ScrollViewProxy
    let add: () -> Void
}

// MARK: - Collapsing large title (like the iOS large-title bar)

struct ScrollYKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

extension View {
    /// Reports how far the scroll view has moved. Put on the first row of the content, and put `.coordinateSpace(name: "scrollSpace")` on the ScrollView.
    func trackScroll(_ t: ScrollTracker) -> some View {
        background(GeometryReader { g in
            Color.clear.preference(key: ScrollYKey.self, value: -g.frame(in: .named("scrollSpace")).minY)
        })
        .onPreferenceChange(ScrollYKey.self) { y in
            // only the page titles listen, so the page itself is not rebuilt on every scroll frame
            let c = min(80, max(0, y))
            if abs(c - t.y) > 0.5 { t.y = c }
        }
    }
}

/// Big title that shrinks and fades away while the page scrolls.
/// Scroll position of a page. Held in @State (not observed by the page) so scrolling does not rebuild the page content.
final class ScrollTracker: ObservableObject { @Published var y: CGFloat = 0 }

struct CollapsingTitle: View {
    let title: String
    @ObservedObject var tracker: ScrollTracker
}

/// Small centred title shown in the top bar once the big one has gone.
struct BarTitle: View {
    let title: String
    @ObservedObject var tracker: ScrollTracker
}

/// Round glass icon button for the top bar.
struct GlassIcon: View {
    let icon: String
    var tint: Color = .white
    var filled = false
}

/// Localised string with values: the key is the English text with %@ where each value goes (a literal % is written %%).
/// Translators may reorder values with %1$@, %2$@ …
func Lf(_ key: String, _ args: String...) -> String {
    String(format: NSLocalizedString(key, comment: ""), arguments: args)
}

/// Vehicle icon used across the app (SUV silhouette; iOS 16 falls back to the car-side symbol).
var vehicleIcon: String { if #available(iOS 17.0, *) { return "suv.side.fill" } else { return "car.side.fill" } }
