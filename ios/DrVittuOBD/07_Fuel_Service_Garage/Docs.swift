// ═══════════════════════════════════════════════════════════
// FILE: Docs.swift
// WHAT: Vehicle documents (registration, insurance, emission certificate) with photo and
//        expiry reminders.
// DEBUG: VDoc is stored through Store; DocsView lists, DocEditView edits.
// ═══════════════════════════════════════════════════════════

import SwiftUI
import PhotosUI

/// A vehicle document (registration, insurance policy, emission certificate …) with an optional photo and expiry date.
struct VDoc: Codable, Identifiable {
    var id = UUID()
    var kind: String
    var title: String
    var number: String
    var expiry: Date?
    var photo: String?
    var note: String
}

enum Docs {
    static let kinds = ["Registration (RC)", "Insurance", "Emission certificate (PUC)", "Driving licence", "Fitness certificate", "Road tax", "Permit", "FASTag / toll", "Warranty", "Other"]
    static func load() -> [VDoc] { Store.load("docs") ?? [] }
    static func save(_ d: [VDoc]) { Store.save("docs", d) }
    static func icon(_ k: String) -> String {
        if k.hasPrefix("Insurance") { return "shield.lefthalf.filled" }
        if k.hasPrefix("Emission") { return "leaf.fill" }
        if k.hasPrefix("Driving") { return "person.text.rectangle.fill" }
        if k.hasPrefix("Registration") { return "doc.text.fill" }
        if k.hasPrefix("Road tax") || k.hasPrefix("FASTag") { return "indianrupeesign.circle.fill" }
        return "folder.fill"
    }
}

struct DocsView: View {
    @EnvironmentObject var store: Store
    @State var docs = Docs.load()
    @State var editing: VDoc?
    @State var adding = false
    @State var viewing: UIImage?

    struct ImgBox: Identifiable { let id = UUID(); let img: UIImage }

    func save(_ d: VDoc) {
        if let i = docs.firstIndex(where: { $0.id == d.id }) { docs[i] = d } else { docs.append(d) }
        Docs.save(docs)
        Notify.ask(); Notify.refreshReminders(store)
    }
}

struct DocEditView: View {
    @Environment(\.dismiss) var dismiss
    let doc: VDoc?
    let onSave: (VDoc) -> Void
    let delete: (UUID) -> Void
    @State var kind = Docs.kinds[1]
    @State var title = ""
    @State var number = ""
    @State var hasExpiry = true
    @State var expiry = Date().addingTimeInterval(365 * 86400)
    @State var note = ""
    @State var pick: PhotosPickerItem?
    @State var photo: UIImage?
    @State var photoName: String?
    @State var camera = false

    init(doc: VDoc?, onSave: @escaping (VDoc) -> Void, delete: @escaping (UUID) -> Void) { self.doc = doc; self.onSave = onSave; self.delete = delete }

}
