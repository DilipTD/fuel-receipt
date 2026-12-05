// ═══════════════════════════════════════════════════════════
// FILE: Backup.swift
// WHAT: Advanced backup and restore of all app data to a .carobd file, and the Backup screen.
// DEBUG: BackupCenter makes and reads the file; BackupView is the UI. Restore problems: check
//        the decode step in BackupCenter.
// ═══════════════════════════════════════════════════════════

import SwiftUI
import CryptoKit
import CommonCrypto
import UniformTypeIdentifiers

/// Backup engine: build, encrypt, save versions, auto-schedule, restore (replace or merge).
@MainActor
enum BackupCenter {
    struct Parts: Equatable { var drives = true, fuel = true, service = true, codes = true, tracks = false }
    struct Entry: Identifiable { let id = UUID(); let url: URL; let date: Date; let size: Int; let encrypted: Bool }

    static let magic = Data("DVOBDENC1".utf8)
    static var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    // MARK: build
    static func make(_ store: Store, _ p: Parts) -> Backup {
        var b = Backup(vehicle: store.vehicle, trips: p.drives ? store.trips : [], fuel: p.fuel ? store.fuel : [],
                       maint: p.service ? store.maint : [], records: p.service ? store.records : [])
        if p.codes { b.dtc = store.dtcLog }
        if p.tracks && p.drives {
            var t: [String: [TrackPoint]] = [:]
            for tr in store.trips { let pts = store.track(tr.id); if !pts.isEmpty { t[tr.id.uuidString] = pts } }
            b.tracks = t
        }
        b.created = Date()
        return b
    }

    static func encode(_ b: Backup, password: String) throws -> Data {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let json = try enc.encode(b)
        guard !password.isEmpty else { return json }
        var salt = Data(count: 16); _ = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        let key = derive(password, salt)
        let box = try AES.GCM.seal(json, using: key)
        return magic + salt + box.combined!
    }

    static func isEncrypted(_ d: Data) -> Bool { d.starts(with: magic) }

    static func decode(_ d: Data, password: String) throws -> Backup {
        var json = d
        if isEncrypted(d) {
            let salt = d.subdata(in: magic.count..<(magic.count + 16))
            let body = d.suffix(from: magic.count + 16)
            do { json = try AES.GCM.open(try AES.GCM.SealedBox(combined: body), using: derive(password, salt)) }
            catch { throw NSError(domain: "backup", code: 1, userInfo: [NSLocalizedDescriptionKey: "Wrong password or damaged file."]) }
        }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try dec.decode(Backup.self, from: json)
    }

    private static func derive(_ pw: String, _ salt: Data) -> SymmetricKey {
        var out = [UInt8](repeating: 0, count: 32)
        let pwd = Array(pw.utf8)
        _ = salt.withUnsafeBytes { s in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pwd.map { Int8(bitPattern: $0) }, pwd.count, s.bindMemory(to: UInt8.self).baseAddress!, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 150_000, &out, 32)
        }
        return SymmetricKey(data: out)
    }

    // MARK: saved versions
    @discardableResult
    static func save(_ store: Store, _ p: Parts, password: String, auto: Bool = false) -> URL? {
        guard let d = try? encode(make(store, p), password: password) else { return nil }
        let name = "DrVittuOBD_\(auto ? "auto_" : "")\(Date().text("yyyyMMdd_HHmmss")).carobd"
        let u = dir.appendingPathComponent(name)
        do { try d.write(to: u, options: .atomic) } catch { return nil }
        prune()
        return u
    }

    static func list() -> [Entry] {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        return urls.compactMap { u in
            guard u.pathExtension == "carobd" || u.pathExtension == "json" || u.pathExtension == "dvbak", u.lastPathComponent.hasPrefix("DrVittuOBD_") else { return nil }
            let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return Entry(url: u, date: v?.contentModificationDate ?? Date(), size: v?.fileSize ?? 0, encrypted: (try? FileHandle(forReadingFrom: u).read(upToCount: 9)) == magic)
        }.sorted { $0.date > $1.date }
    }

    static func prune() {
        let keep = max(3, UserDefaults.standard.object(forKey: "backupKeep") as? Int ?? 10)
        for e in list().dropFirst(keep) { try? FileManager.default.removeItem(at: e.url) }
    }

    /// Called when the app opens: writes an unencrypted automatic copy if one is due.
    static func autoIfDue(_ store: Store) {
        let mode = UserDefaults.standard.string(forKey: "autoBackup") ?? "off"
        guard mode != "off" else { return }
        let gap: TimeInterval = mode == "weekly" ? 7 * 86400 : 86400
        let last = UserDefaults.standard.double(forKey: "autoBackupLast")
        guard Date().timeIntervalSince1970 - last > gap else { return }
        if save(store, Parts(drives: true, fuel: true, service: true, codes: true, tracks: false), password: "", auto: true) != nil {
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "autoBackupLast")
        }
    }

    // MARK: restore
    static func apply(_ b: Backup, to store: Store, merge: Bool) -> String {
        func mix<T: Identifiable>(_ cur: [T], _ add: [T]) -> ([T], Int) where T.ID == UUID {
            let have = Set(cur.map { $0.id }); let new = add.filter { !have.contains($0.id) }
            return (cur + new, new.count)
        }
        if merge {
            let (t, nt) = mix(store.trips, b.trips); store.trips = t
            let (f, nf) = mix(store.fuel, b.fuel); store.fuel = f
            let (m, nm) = mix(store.maint, b.maint); store.maint = m
            let (r, nr) = mix(store.records, b.records); store.records = r
            var nc = 0
            if let d = b.dtc { let (x, n) = mix(store.dtcLog, d); store.dtcLog = x; nc = n }
            saveTracks(b)
            return "Merged: \(nt) drives, \(nf) fill-ups, \(nm + nr) service records, \(nc) fault codes added."
        }
        store.vehicle = b.vehicle; store.trips = b.trips; store.fuel = b.fuel; store.maint = b.maint; store.records = b.records
        if let d = b.dtc { store.dtcLog = d }
        saveTracks(b)
        return "Backup restored: \(b.trips.count) drives, \(b.fuel.count) fill-ups, \(b.maint.count + b.records.count) service records."
    }

    private static func saveTracks(_ b: Backup) {
        for (k, v) in b.tracks ?? [:] { Store.save("track_" + k, v) }
    }
}

struct BackupView: View {
    @EnvironmentObject var store: Store
    @State private var parts = BackupCenter.Parts()
    @State private var password = ""
    @State private var entries: [BackupCenter.Entry] = []
    @State private var share: PDFItem?
    @State private var msg = ""
    @State private var showMsg = false
    @State private var importing = false
    @State private var pending: Data?
    @State private var askPw = false
    @State private var pw2 = ""
    @State private var merge = true
    @State private var confirm: BackupCenter.Entry?
    @AppStorage("autoBackup") private var auto = "off"
    @AppStorage("backupKeep") private var keep = 10

    var body: some View {
        Form {
            ExportSections()
            Section {
                Toggle(isOn: $parts.drives) { Label("Drives", systemImage: "point.topleft.down.curvedto.point.bottomright.up") }
                Toggle(isOn: $parts.tracks) { Label("GPS tracks (bigger file)", systemImage: "map") }.disabled(!parts.drives)
                Toggle(isOn: $parts.fuel) { Label("Fill-ups", systemImage: "fuelpump.fill") }
                Toggle(isOn: $parts.service) { Label("Service and records", systemImage: "wrench.and.screwdriver.fill") }
                Toggle(isOn: $parts.codes) { Label("Fault code history", systemImage: "exclamationmark.triangle.fill") }
                SecureField("Password (optional)", text: $password)
                Button { run(share: false) } label: { Label("Back up now", systemImage: "externaldrive.fill.badge.plus") }
                Button { run(share: true) } label: { Label("Back up and share / save to Files", systemImage: "square.and.arrow.up") }
            } header: { Label("Create backup", systemImage: "externaldrive.fill") } footer: { Text("Your vehicle settings are always included. A password encrypts the file (AES-256). Keep it safe – a lost password cannot be recovered.") }

            Section {
                Picker(selection: $auto) {
                    Text("Off").tag("off"); Text("Daily").tag("daily"); Text("Weekly").tag("weekly")
                } label: { Label("Automatic backup", systemImage: "clock.arrow.circlepath") }
                Stepper(Lf("Keep last %@ copies", "\(keep)"), value: $keep, in: 3...30)
            } header: { Label("Schedule", systemImage: "calendar") } footer: { Text("Automatic copies are made when the app opens and are not password protected. They stay on this iPhone; share one to Files or iCloud Drive to keep it off the phone.") }

            Section {
                if entries.isEmpty { Text("No saved backups yet.").foregroundColor(.secondary) }
                ForEach(entries) { e in
                    HStack {
                        Image(systemName: e.encrypted ? "lock.fill" : "doc.fill").foregroundColor(e.encrypted ? Theme.warn : Theme.acc)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.date.text("d MMM yyyy, HH:mm")).font(.system(size: 15, weight: .semibold))
                            Text(ByteCountFormatter.string(fromByteCount: Int64(e.size), countStyle: .file) + (e.url.lastPathComponent.contains("_auto_") ? " · auto" : "")).font(.footnote).foregroundColor(.secondary)
                        }
                        Spacer()
                        Menu {
                            Button { open(e) } label: { Label("Restore", systemImage: "arrow.uturn.backward") }
                            Button { share = PDFItem(url: e.url) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                            Button(role: .destructive) { try? FileManager.default.removeItem(at: e.url); refresh() } label: { Label("Delete", systemImage: "trash") }
                        } label: { Image(systemName: "ellipsis.circle").font(.system(size: 20)) }
                    }
                }
            } header: { Label("Saved backups", systemImage: "tray.full.fill") }

            Section {
                Picker("When restoring", selection: $merge) { Text("Merge (keep current data)").tag(true); Text("Replace everything").tag(false) }
                Button { importing = true } label: { Label("Restore from a file", systemImage: "square.and.arrow.down") }
            } header: { Label("Restore", systemImage: "arrow.uturn.backward.circle") } footer: { Text("Merge adds only what is missing, so nothing is duplicated. Replace swaps all drives, fill-ups and service data for the backup. Works with iPhone backups and Android .carobd files.") }
        }
        .scrollContentBackground(.hidden).background(Theme.bg.ignoresSafeArea())
        .keyboardDone()
        .navigationTitle("Backup & Export").navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
        .sheet(item: $share) { ShareSheet(items: [$0.url]) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .zip, .data, .item]) { r in
            if case .success(let u) = r {
                let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
                if let d = try? Data(contentsOf: u), !d.isEmpty { handle(d) } else { say("Could not read that file.") }
            }
        }
        .alert("Password", isPresented: $askPw) {
            SecureField("Password", text: $pw2)
            Button("Restore") { if let d = pending { handle(d, pw: pw2) }; pw2 = "" }
            Button("Cancel", role: .cancel) { pending = nil; pw2 = "" }
        } message: { Text("This backup is protected. Enter its password.") }
        .alert("Backup", isPresented: $showMsg) { Button("OK", role: .cancel) {} } message: { Text(msg.loc) }
    }

    private func refresh() { entries = BackupCenter.list() }
    private func say(_ s: String) { msg = s; showMsg = true }

    private func run(share doShare: Bool) {
        guard let u = BackupCenter.save(store, parts, password: password) else { say("Could not write the backup."); return }
        refresh()
        if doShare { share = PDFItem(url: u) } else { say("Backup saved on this iPhone.") }
    }

    private func open(_ e: BackupCenter.Entry) {
        guard let d = try? Data(contentsOf: e.url) else { say("Could not read that file."); return }
        handle(d)
    }

    private func handle(_ d: Data, pw: String = "") {
        let head = [UInt8](d.prefix(16))
        if head.starts(with: [0x50, 0x4B]) || head.starts(with: Array("SQLite format 3".utf8)) {
            switch AndroidImport.run(d) {
            case .success(let r): say("Imported from the Android app: \(r.vehicles) vehicle(s), \(r.trips) drives, \(r.fuel) fill-ups, \(r.service) service records.")
            case .failure(let e): say(e.message)
            }
            return
        }
        if BackupCenter.isEncrypted(d) && pw.isEmpty { pending = d; askPw = true; return }
        do {
            let b = try BackupCenter.decode(d, password: pw)
            say(BackupCenter.apply(b, to: store, merge: merge)); pending = nil
        } catch { say(error.localizedDescription.isEmpty ? "That file is not a backup from this app or the Android app." : error.localizedDescription) }
    }
}
