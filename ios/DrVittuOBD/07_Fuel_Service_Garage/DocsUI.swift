// DocsUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in Docs.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in Docs.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import PhotosUI

// MARK: - DocsView: layout

extension DocsView {

    // Layout part: body
    @ViewBuilder var body: some View {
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

}

// MARK: - DocEditView: layout

extension DocEditView {

    // Layout part: body
    @ViewBuilder var body: some View {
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
