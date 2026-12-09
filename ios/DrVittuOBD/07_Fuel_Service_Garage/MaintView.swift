// ═══════════════════════════════════════════════════════════
// FILE: MaintView.swift
// WHAT: Service reminders: items due by km or days, history of service done.
// DEBUG: Due logic is Maint.dueList in Models.swift.
// ═══════════════════════════════════════════════════════════

import SwiftUI

struct MaintView: View {
    @EnvironmentObject var store: Store
    @State var odo = ""
    @State var newName = ""
    @State var newKm = ""
    @State var newDays = ""
    @State var doneItem: MaintItem?
    @State var editItem: MaintItem?
    @State var menuItem: MaintItem?
    @State var delRecord: MaintRecord?

    func money(_ v: Double) -> String { store.vehicle.currency + String(format: "%.0f", v) }
    func num(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }

    func historyTitle(_ recs: [MaintRecord]) -> String {
        let total: Double = recs.reduce(0) { $0 + $1.cost }
        return "Service history · total " + money(total)
    }

    func recordLine(_ r: MaintRecord) -> String {
        let head: String = [r.date.text("dd MMM yyyy"), Units.distText(r.odo, 0), money(r.cost)].joined(separator: " · ")
        return r.note.isEmpty ? head : head + "\n" + r.note
    }

    func lastLine(_ d: DueInfo, _ interval: String) -> String {
        let when: String = d.item.lastDate.text("dd MMM yy")
        let km: String = Units.distText(d.item.lastKm, 0)
        return "\(interval) · last \(when) @ \(km)"
    }

    func csv(_ recs: [MaintRecord]) -> String {
        var s = "date,odometer_km,item,cost,note\n"
        for r in recs { s += "\(r.date.text("yyyy-MM-dd")),\(String(format: "%.0f", r.odo)),\"\(r.name)\",\(String(format: "%.2f", r.cost)),\"\(r.note.replacingOccurrences(of: "\"", with: "'"))\"\n" }
        return s
    }
}

struct DoneSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let item: MaintItem
    @State var odo = ""
    @State var cost = ""
    @State var note = ""
}

struct EditSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let item: MaintItem
    @State var name = ""
    @State var km = ""
    @State var days = ""
    @State var lastKm = ""
    @State var lastDate = Date()
}
