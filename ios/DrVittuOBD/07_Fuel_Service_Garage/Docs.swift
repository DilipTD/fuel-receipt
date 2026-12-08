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
    @State private var docs = Docs.load()
    @State private var editing: VDoc?
    @State private var adding = false
    @State private var viewing: UIImage?

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                if docs.isEmpty { CardBox { Text("Keep your registration, insurance, emission certificate and licence here with a photo. You get a reminder 30 and 7 days before each expiry date.").font(.system(size: 13)).foregroundColor(Theme.dim) } }
                ForEach(docs.sorted { ($0.expiry ?? .distantFuture) < ($1.expiry ?? .distantFuture) }) { d in
                    let days = d.expiry.map { Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: $0).day ?? 0 }
                    HStack(spacing: 12) {
                        if let p = d.photo, let img = Receipts.load(p) {
                            Image(uiImage: img).resizable().scaledToFill().frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 10)).onTapGesture { viewing = img }
                        } else { IconBadge(icon: Docs.icon(d.kind), color: Theme.violet, size: 52) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.title.isEmpty ? d.kind : d.title).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                            Text(d.kind + (d.number.isEmpty ? "" : " · " + d.number)).font(.system(size: 12)).foregroundColor(Theme.dim)
                            if let e = d.expiry { Text("Expires " + e.text("dd MMM yyyy")).font(.system(size: 12)).foregroundColor(Theme.dim) }
                        }
                        Spacer()
                        if let n = days {
                            Text(n < 0 ? "Expired" : "\(n) d").font(.system(size: 13, weight: .bold)).padding(.horizontal, 9).padding(.vertical, 5)
                                .background((n < 0 ? Theme.bad : n <= 30 ? Theme.warn : Theme.good).opacity(0.85)).foregroundColor(.white).clipShape(Capsule())
                        }
                    }
                    .padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .onTapGesture { editing = d }
                }
                Button { adding = true } label: {
                    Label("Add document", systemImage: "plus.circle.fill").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Documents").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $adding) { NavigationStack { DocEditView(doc: nil) { save($0) } delete: { _ in } } }
        .sheet(item: $editing) { d in NavigationStack { DocEditView(doc: d) { save($0) } delete: { id in docs.removeAll { $0.id == id }; Docs.save(docs); Notify.refreshReminders(store) } } }
        .sheet(item: Binding(get: { viewing.map { ImgBox(img: $0) } }, set: { if $0 == nil { viewing = nil } })) { b in
            Image(uiImage: b.img).resizable().scaledToFit().background(Color.black.ignoresSafeArea())
        }
        .onAppear { docs = Docs.load() }
    }

    private struct ImgBox: Identifiable { let id = UUID(); let img: UIImage }

    private func save(_ d: VDoc) {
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
    @State private var kind = Docs.kinds[1]
    @State private var title = ""
    @State private var number = ""
    @State private var hasExpiry = true
    @State private var expiry = Date().addingTimeInterval(365 * 86400)
    @State private var note = ""
    @State private var pick: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var photoName: String?
    @State private var camera = false

    init(doc: VDoc?, onSave: @escaping (VDoc) -> Void, delete: @escaping (UUID) -> Void) { self.doc = doc; self.onSave = onSave; self.delete = delete }

    var body: some View {
        Form {
            Section("Document") {
                Picker("Type", selection: $kind) { ForEach(Docs.kinds, id: \.self) { Text($0).tag($0) } }
                TextField("Title (e.g. company or office)", text: $title)
                TextField("Number", text: $number).textInputAutocapitalization(.characters)
                Toggle("Has an expiry date", isOn: $hasExpiry)
                if hasExpiry { DatePicker("Expires on", selection: $expiry, displayedComponents: .date) }
                TextField("Note", text: $note)
            }
            Section("Photo") {
                if let p = photo { Image(uiImage: p).resizable().scaledToFit().frame(maxHeight: 220) }
                HStack {
                    Button { camera = true } label: { Label("Camera", systemImage: "camera.fill") }.buttonStyle(.borderless)
                    Spacer()
                    PhotosPicker(selection: $pick, matching: .images) { Label("Photo library", systemImage: "photo.fill") }.buttonStyle(.borderless)
                }
            }
            Section {
                Button("Save") {
                    var d = doc ?? VDoc(kind: kind, title: "", number: "", expiry: nil, photo: nil, note: "")
                    d.kind = kind; d.title = title; d.number = number; d.expiry = hasExpiry ? expiry : nil; d.note = note
                    if let p = photo, photoName == nil { d.photo = Receipts.save(p) } else { d.photo = photoName }
                    onSave(d); dismiss()
                }.bold()
                if let d = doc { Button("Delete", role: .destructive) { delete(d.id); dismiss() } }
            }
        }
        .navigationTitle(doc == nil ? "Add document" : "Edit document").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .onAppear {
            if let d = doc { kind = d.kind; title = d.title; number = d.number; hasExpiry = d.expiry != nil; expiry = d.expiry ?? expiry; note = d.note; photoName = d.photo; photo = d.photo.flatMap { Receipts.load($0) } }
        }
        .onChange(of: pick) { _, it in Task { if let data = try? await it?.loadTransferable(type: Data.self), let img = UIImage(data: data) { photo = img; photoName = nil } } }
        .sheet(isPresented: $camera) { CameraPicker { img in photo = img; photoName = nil } }
    }
}
