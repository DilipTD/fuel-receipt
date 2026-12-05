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
    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// Square-ish icon tile used for the quick actions (every tile has the same size).
struct TileLabel: View {
    let icon: String
    let title: String
    let color: Color
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 24, weight: .semibold)).foregroundColor(color)
            Text(LocalizedStringKey(title)).font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
                .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 92)
        .padding(.horizontal, 6)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct SectionTitle: View {
    let text: String
    let icon: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundColor(Theme.acc)
            Text(LocalizedStringKey(text)).font(.system(size: 18, weight: .bold)).foregroundColor(.white)
            Spacer()
        }.padding(.top, 8)
    }
}

struct Pill: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text.loc).font(.system(size: 12, weight: .semibold)).foregroundColor(color)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(color.opacity(0.18)).clipShape(Capsule())
    }
}

/// Arc gauge (speed / rpm).
struct ArcGauge: View {
    let value: Double
    let maxValue: Double
    let unit: String
    let color: Color
    var decimals = 0
    var body: some View {
        let f = max(0, min(1, maxValue > 0 ? value / maxValue : 0))
        ZStack {
            Circle().trim(from: 0.125, to: 0.875).stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 12, lineCap: .round))
                .rotationEffect(.degrees(90))
            Circle().trim(from: 0.125, to: 0.125 + 0.75 * f).stroke(color, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                .rotationEffect(.degrees(90))
                .animation(.easeOut(duration: 0.25), value: f)
            VStack(spacing: 0) {
                Text(String(format: "%.\(decimals)f", value)).font(.system(size: 34, weight: .bold, design: .rounded)).foregroundColor(.white)
                Text(unit.loc).font(.system(size: 12, weight: .medium)).foregroundColor(Theme.dim)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

enum Units {
    static var miles = false
    static var distLabel: String { miles ? "mi" : "km" }
    static var speedLabel: String { miles ? "mph" : "km/h" }
    static var tempLabel: String { miles ? "°F" : "°C" }
    static func temp(_ c: Double) -> Double { miles ? c * 1.8 + 32 : c }
    static func dist(_ km: Double) -> Double { miles ? km * 0.621371 : km }
    static func speed(_ kmh: Double) -> Double { miles ? kmh * 0.621371 : kmh }
    static func distText(_ km: Double, _ dec: Int = 1) -> String { String(format: "%.\(dec)f %@", dist(km), distLabel) }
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
    @State private var off: CGFloat = 0
    @State private var base: CGFloat = 0
    init(onDelete: @escaping () -> Void, @ViewBuilder _ c: () -> Content) { self.onDelete = onDelete; content = c() }
    var body: some View {
        ZStack(alignment: .trailing) {
            if off < -4 {
                Button {
                    withAnimation(.spring()) { off = 0; base = 0 }
                    onDelete()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "trash.fill").font(.system(size: 18, weight: .semibold))
                        Text("Delete").font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundColor(.white).frame(width: 84).frame(maxHeight: .infinity)
                    .background(Theme.bad).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }.buttonStyle(.plain)
            }
            content.offset(x: off)
                .gesture(DragGesture(minimumDistance: 22).onChanged { g in
                    if abs(g.translation.width) > abs(g.translation.height) { off = min(0, max(-120, base + g.translation.width)) }
                }.onEnded { _ in
                    withAnimation(.spring()) { off = off < -46 ? -92 : 0 }
                    base = off < -46 ? -92 : 0
                })
        }
    }
}

/// App settings shared by the Settings page and the engine code (same options as the Android app).
enum Prefs {
    private static var u: UserDefaults { .standard }
    private static func d(_ k: String, _ def: Double) -> Double { u.object(forKey: k) as? Double ?? def }
    private static func b(_ k: String, _ def: Bool) -> Bool { u.object(forKey: k) as? Bool ?? def }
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
    static var autoDtc: Bool { b("autoDtc", false) }
    static var keepScreenOn: Bool { b("keepScreenOn", false) }
    static var autoConnect: Bool { b("autoConnect", true) }
    static var autoReconnect: Bool { b("autoReconnect", true) }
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
    @objc private func tap(_ g: UITapGestureRecognizer) { g.view?.endEditing(true) }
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
