// FILE: ExportData.swift
// WHAT: Export Data screen — full and per-vehicle backup, automatic export when a trip ends, and CSV / PDF export of
//       trips, fuel logs, maintenance logs, expense logs and OBD data.
// DEBUG: DataExport.table(kind) builds the rows; csv()/pdf() write the file; AutoExport.run is called from Recorder.endTrip.

import SwiftUI
import UniformTypeIdentifiers

// MARK: - Tables

enum ExportKind: String, CaseIterable, Identifiable {
    case trips, fuel, maint, expense, obd
    var id: String { rawValue }
    var title: String { switch self { case .trips: return "Trips"; case .fuel: return "Fuel Logs"; case .maint: return "Maintenance Logs"; case .expense: return "Expense Logs"; case .obd: return "OBD Data" } }
    var icon: String { switch self { case .trips: return "point.topleft.down.curvedto.point.bottomright.up"; case .fuel: return "fuelpump.fill"; case .maint: return "wrench.and.screwdriver.fill"; case .expense: return "dollarsign.circle.fill"; case .obd: return "engine.combustion.fill" } }
}

struct ExportTable { var title: String; var headers: [String]; var rows: [[String]] }

enum DataExport {
    private static func f(_ v: Double, _ d: Int = 1) -> String { String(format: "%.\(d)f", v) }

    @MainActor static func table(_ k: ExportKind, _ store: Store) -> ExportTable {
        let veh = store.vehicle.name
        switch k {
        case .trips:
            let p = store.vehicle.fuelPrice
            return ExportTable(title: "Trips – " + veh,
                headers: ["Start", "End", "Min", "km", "Fuel L", "km/L", "Cost", "Avg km/h", "Max km/h", "Max RPM", "Idle min", "CO2 kg", "Score"],
                rows: store.trips.sorted { $0.start > $1.start }.map { t in
                    [t.start.text("yyyy-MM-dd HH:mm"), t.end.text("yyyy-MM-dd HH:mm"), f(t.durationS / 60), f(t.distanceKm, 2), f(t.fuelL, 2), t.kmpl.map { f($0, 1) } ?? "",
                     f(t.cost(p), 2), f(t.avgSpeed, 0), f(t.maxSpeed, 0), f(t.maxRpm ?? 0, 0), f(t.idleS / 60), f(t.co2Kg, 2), "\(t.driveScore)"]
                })
        case .fuel:
            return ExportTable(title: "Fuel Logs – " + veh,
                headers: ["Date", "Odometer", "Litres", "Cost", "Price/L", "Full tank", "Station", "Note"],
                rows: store.fuel.sorted { $0.date > $1.date }.map { l in
                    [l.date.text("yyyy-MM-dd HH:mm"), f(l.odo, 0), f(l.litres, 2), f(l.cost, 2), l.litres > 0 ? f(l.cost / l.litres, 2) : "", l.full ? "yes" : "no", l.station, l.note ?? ""]
                })
        case .maint:
            return ExportTable(title: "Maintenance Logs – " + veh,
                headers: ["Date", "Service", "Odometer", "Cost", "Note"],
                rows: store.records.sorted { $0.date > $1.date }.map { r in [r.date.text("yyyy-MM-dd"), r.name, f(r.odo, 0), f(r.cost, 2), r.note] })
        case .expense:
            var rows: [(Date, [String])] = []
            for l in store.fuel { rows.append((l.date, [l.date.text("yyyy-MM-dd"), "Fuel", l.station.isEmpty ? "Fill-up \(f(l.litres, 1)) L" : l.station, f(l.cost, 2), f(l.odo, 0)])) }
            for r in store.records { rows.append((r.date, [r.date.text("yyyy-MM-dd"), "Maintenance", r.name, f(r.cost, 2), f(r.odo, 0)])) }
            let sorted = rows.sorted { $0.0 > $1.0 }.map { $0.1 }
            let total = sorted.reduce(0.0) { $0 + (Double($1[3]) ?? 0) }
            return ExportTable(title: "Expense Logs – " + veh, headers: ["Date", "Category", "Description", "Amount", "Odometer"], rows: sorted + [["", "", "Total", f(total, 2), ""]])
        case .obd:
            var rows: [[String]] = []
            for t in store.trips.sorted(by: { $0.start > $1.start }) {
                let p = store.track(t.id)
                func vals(_ key: String) -> [Double] { p.compactMap { $0.pids?[key] } }
                let load = vals("4"), cool = vals("5"), thr = vals("11"), maf = vals("10"), iat = vals("F"), volt = vals("42")
                let rpm = p.map { $0.rpm }.filter { $0 > 300 }
                guard !(load.isEmpty && cool.isEmpty && rpm.isEmpty) else { continue }
                func avg(_ a: [Double]) -> String { a.isEmpty ? "" : f(a.reduce(0, +) / Double(a.count), 1) }
                func mx(_ a: [Double]) -> String { a.max().map { f($0, 1) } ?? "" }
                rows.append([t.start.text("yyyy-MM-dd HH:mm"), "\(p.count)", avg(rpm), mx(rpm), avg(load), mx(load), avg(cool), mx(cool), avg(thr), mx(thr), avg(maf), mx(iat), avg(volt),
                             f(t.fuelL, 2), "\(store.dtcLog.filter { Calendar.current.isDate($0.date, inSameDayAs: t.start) }.count)"])
            }
            return ExportTable(title: "OBD Data – " + veh,
                headers: ["Start", "Samples", "Avg RPM", "Max RPM", "Avg load %", "Max load %", "Avg coolant C", "Max coolant C", "Avg throttle %", "Max throttle %", "Avg MAF g/s", "Max IAT C", "Avg volts", "Fuel L", "Fault codes"],
                rows: rows)
        }
    }

    static func csv(_ t: ExportTable, name: String) -> URL? {
        func esc(_ s: String) -> String { s.contains(",") || s.contains("\"") || s.contains("\n") ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s }
        var s = "\u{FEFF}" + t.headers.map(esc).joined(separator: ",") + "\n"
        for r in t.rows { s += r.map(esc).joined(separator: ",") + "\n" }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".csv")
        return (try? s.write(to: u, atomically: true, encoding: .utf8)) != nil ? u : nil
    }

    /// Landscape A4 table, split over as many pages as needed.
    static func pdf(_ t: ExportTable, name: String) -> URL? {
        let W: CGFloat = 842, H: CGFloat = 595, m: CGFloat = 28
        let cols = max(1, t.headers.count)
        let cw = (W - 2 * m) / CGFloat(cols)
        let rowH: CGFloat = 16
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: W, height: H)).pdfData { ctx in
            var y: CGFloat = 0
            var page = 0
            func newPage() {
                ctx.beginPage(); page += 1
                (page == 1 ? t.title : t.title + " (cont.)").draw(at: CGPoint(x: m, y: m), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 16)])
                ("Generated " + Date().text("d MMM yyyy HH:mm") + " · Dr. Vittu OBDII Pro").draw(at: CGPoint(x: m, y: m + 20), withAttributes: [.font: UIFont.systemFont(ofSize: 8), .foregroundColor: UIColor.gray])
                y = m + 40
                UIColor(white: 0.9, alpha: 1).setFill(); UIRectFill(CGRect(x: m, y: y, width: W - 2 * m, height: rowH))
                for (i, h) in t.headers.enumerated() { h.draw(in: CGRect(x: m + CGFloat(i) * cw + 2, y: y + 3, width: cw - 4, height: rowH), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 7.5)]) }
                y += rowH
            }
            newPage()
            if t.rows.isEmpty { "No data to show.".draw(at: CGPoint(x: m, y: y + 8), withAttributes: [.font: UIFont.systemFont(ofSize: 10)]) }
            for (n, r) in t.rows.enumerated() {
                if y + rowH > H - m { newPage() }
                if n % 2 == 1 { UIColor(white: 0.96, alpha: 1).setFill(); UIRectFill(CGRect(x: m, y: y, width: W - 2 * m, height: rowH)) }
                for (i, c) in r.enumerated() { c.draw(in: CGRect(x: m + CGFloat(i) * cw + 2, y: y + 3, width: cw - 4, height: rowH), withAttributes: [.font: UIFont.systemFont(ofSize: 7.5)]) }
                y += rowH
            }
        }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".pdf")
        return (try? data.write(to: u)) != nil ? u : nil
    }
}

// MARK: - Backup of one vehicle

extension Store {
    nonisolated static func loadFrom<T: Decodable>(_ dir: URL, _ name: String) -> T? {
        guard let d = try? Data(contentsOf: dir.appendingPathComponent(name + ".json")) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    /// A backup file of the chosen garage car (works for cars that are not the active one).
    @MainActor func backupCar(_ id: String, tracks: Bool) -> URL? {
        var b: Backup
        if id == Garage.activeId {
            b = BackupCenter.make(self, BackupCenter.Parts(drives: true, fuel: true, service: true, codes: true, tracks: tracks))
        } else {
            let d = Garage.dir(id)
            let v: Vehicle = Store.loadFrom(d, "vehicle") ?? Vehicle()
            let trips: [Trip] = Store.loadFrom(d, "trips") ?? []
            b = Backup(vehicle: v, trips: trips, fuel: Store.loadFrom(d, "fuel") ?? [], maint: Store.loadFrom(d, "maint") ?? [] as [MaintItem], records: Store.loadFrom(d, "records") ?? [])
            b.dtc = Store.loadFrom(d, "dtclog")
            if tracks { var m: [String: [TrackPoint]] = [:]; for t in trips { if let p: [TrackPoint] = Store.loadFrom(d, "track_" + t.id.uuidString), !p.isEmpty { m[t.id.uuidString] = p } }; b.tracks = m }
            b.created = Date()
        }
        guard let data = try? BackupCenter.encode(b, password: "") else { return nil }
        let nm = b.vehicle.name.replacingOccurrences(of: " ", with: "_").filter { $0.isLetter || $0.isNumber || $0 == "_" }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("DrVittuOBD_\(nm)_\(Date().text("yyyyMMdd_HHmmss")).carobd")
        return (try? data.write(to: u, options: .atomic)) != nil ? u : nil
    }
}

// MARK: - Automatic export when a trip ends

enum AutoExport {
    static var on: Bool { UserDefaults.standard.bool(forKey: "autoExportOn") }
    static var bookmark: Data? { UserDefaults.standard.data(forKey: "autoExportFolder") }
    static var folderName: String {
        guard let b = bookmark else { return "App folder (Files > Dr. Vittu OBD > AutoExport)" }
        var stale = false
        return (try? URL(resolvingBookmarkData: b, options: [], relativeTo: nil, bookmarkDataIsStale: &stale))?.lastPathComponent ?? "Chosen folder"
    }
    static var formats: Set<String> {
        get { Set((UserDefaults.standard.string(forKey: "autoExportFormats") ?? "csv,gpx").split(separator: ",").map(String.init)) }
        set { UserDefaults.standard.set(newValue.sorted().joined(separator: ","), forKey: "autoExportFormats") }
    }

    @MainActor static func run(_ t: Trip, _ points: [TrackPoint], _ store: Store) {
        guard on else { return }
        var files: [URL] = []
        let base = "trip_" + t.start.text("yyyyMMdd_HHmm")
        if formats.contains("csv") {
            let tb = ExportTable(title: "Trip", headers: ["Start", "End", "Min", "km", "Fuel L", "Max km/h", "Score"],
                                 rows: [[t.start.text("yyyy-MM-dd HH:mm"), t.end.text("yyyy-MM-dd HH:mm"), String(format: "%.1f", t.durationS / 60), String(format: "%.2f", t.distanceKm), String(format: "%.2f", t.fuelL), String(format: "%.0f", t.maxSpeed), "\(t.driveScore)"]])
            if let u = DataExport.csv(tb, name: base) { files.append(u) }
        }
        if formats.contains("gpx"), points.count > 1, let u = TripExport.gpx(t, points) { files.append(u) }
        if formats.contains("pdf") {
            let tb = ExportTable(title: "Trip " + t.start.text("d MMM yyyy HH:mm"), headers: ["Start", "End", "Min", "km", "Fuel L", "Max km/h", "Score"],
                                 rows: [[t.start.text("yyyy-MM-dd HH:mm"), t.end.text("yyyy-MM-dd HH:mm"), String(format: "%.1f", t.durationS / 60), String(format: "%.2f", t.distanceKm), String(format: "%.2f", t.fuelL), String(format: "%.0f", t.maxSpeed), "\(t.driveScore)"]])
            if let u = DataExport.pdf(tb, name: base) { files.append(u) }
        }
        guard !files.isEmpty else { return }
        var dest: URL
        var scoped: URL?
        if let b = bookmark {
            var stale = false
            if let u = try? URL(resolvingBookmarkData: b, options: [], relativeTo: nil, bookmarkDataIsStale: &stale), u.startAccessingSecurityScopedResource() { dest = u; scoped = u }
            else { dest = fallback() }
        } else { dest = fallback() }
        defer { scoped?.stopAccessingSecurityScopedResource() }
        for f in files { try? FileManager.default.removeItem(at: dest.appendingPathComponent(f.lastPathComponent)); try? FileManager.default.copyItem(at: f, to: dest.appendingPathComponent(f.lastPathComponent)) }
    }

    private static func fallback() -> URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("AutoExport", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
}

// MARK: - Screens

struct ExportDataView: View {
    @EnvironmentObject var store: Store
    @State private var share: PDFItem?
    @State private var msg = ""
    @State private var showMsg = false
    @State private var pickCars = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                head("Backup", "externaldrive.fill")
                VStack(spacing: 0) {
                    row("doc.fill", "Full Backup", "All trips, GPS data, fuel, maintenance & expenses") {
                        if let u = store.backupCar(Garage.activeId, tracks: true) { share = PDFItem(url: u) } else { say("Could not create the backup.") }
                    }
                    Divider().background(Color.white.opacity(0.08))
                    row("car.fill", "Vehicle Backup", "Back up selected vehicles and their data") { pickCars = true }
                }.card()
                Text("Save all your data to a file you can restore later or move to another device. Restore it from Backup in More.".loc).font(.system(size: 12)).foregroundColor(Theme.dim).padding(.horizontal, 6)

                head("Automatic Export", "clock.arrow.circlepath")
                NavigationLink { AutoExportView() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.triangle.2.circlepath").foregroundColor(Theme.acc).frame(width: 26)
                        VStack(alignment: .leading, spacing: 2) { Text("Export When a Trip Ends".loc).foregroundColor(.white); Text((AutoExport.on ? "On" : "Off").loc).font(.system(size: 12)).foregroundColor(Theme.dim) }
                        Spacer(); Image(systemName: "chevron.right").foregroundColor(Theme.dim)
                    }.padding(14).card()
                }.buttonStyle(.plain)
                Text("Save a copy of every trip to a folder the moment it ends, however it ended.".loc).font(.system(size: 12)).foregroundColor(Theme.dim).padding(.horizontal, 6)

                ForEach(ExportKind.allCases) { k in
                    head(k.title, k.icon)
                    VStack(spacing: 0) {
                        row("tablecells", "Export as CSV", nil) { go(k, pdf: false) }
                        Divider().background(Color.white.opacity(0.08))
                        row("doc.richtext", "Export as PDF", nil) { go(k, pdf: true) }
                    }.card()
                    if k == .obd { Text("Per-trip engine data from your OBD adapter (RPM, load, temps, fuel & fault codes). Only trips recorded with an adapter are included.".loc).font(.system(size: 12)).foregroundColor(Theme.dim).padding(.horizontal, 6) }
                }
            }.padding(16).padding(.bottom, 40)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Export Data".loc).navigationBarTitleDisplayMode(.inline)
        .sheet(item: $share) { ShareSheet(items: [$0.url]) }
        .sheet(isPresented: $pickCars) { NavigationStack { CarBackupPicker { urls in pickCars = false; if let u = urls.first, urls.count == 1 { share = PDFItem(url: u) } else if !urls.isEmpty { zipShare(urls) } } } }
        .alert("Export", isPresented: $showMsg) { Button("OK", role: .cancel) {} } message: { Text(msg.loc) }
    }

    private func go(_ k: ExportKind, pdf: Bool) {
        let t = DataExport.table(k, store)
        let name = "DrVittuOBD_\(k.rawValue)_\(Date().text("yyyyMMdd_HHmm"))"
        if let u = pdf ? DataExport.pdf(t, name: name) : DataExport.csv(t, name: name) { share = PDFItem(url: u) } else { say("Could not create the file.") }
    }
    private func zipShare(_ urls: [URL]) { share = PDFItem(url: urls[0]); say("Share each file in turn: \(urls.count) backups were created.") }
    private func say(_ s: String) { msg = s; showMsg = true }

    private func head(_ t: String, _ icon: String) -> some View {
        HStack(spacing: 6) { Image(systemName: icon).foregroundColor(Theme.dim); Text(t.loc).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.dim) }.padding(.top, 14)
    }
    private func row(_ icon: String, _ title: String, _ sub: String?, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundColor(Theme.acc).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) { Text(title.loc).foregroundColor(Theme.acc); if let s = sub { Text(s.loc).font(.system(size: 11.5)).foregroundColor(Theme.dim) } }
                Spacer()
            }.padding(14)
        }
    }
}

private extension View {
    func card() -> some View { self.background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)) }
}

struct CarBackupPicker: View {
    @EnvironmentObject var store: Store
    let done: ([URL]) -> Void
    @State private var sel: Set<String> = []
    @State private var tracks = true
    var body: some View {
        List {
            Section {
                ForEach(Garage.list()) { c in
                    Button { if sel.contains(c.id) { sel.remove(c.id) } else { sel.insert(c.id) } } label: {
                        HStack { Image(systemName: sel.contains(c.id) ? "checkmark.circle.fill" : "circle").foregroundColor(Theme.acc); Text(c.name).foregroundColor(.primary); Spacer() }
                    }
                }
            } header: { Text("Choose vehicles".loc) }
            Section { Toggle("Include GPS tracks (bigger file)".loc, isOn: $tracks) }
        }
        .navigationTitle("Vehicle Backup".loc).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) { Button("Cancel".loc) { done([]) } }
            ToolbarItem(placement: .navigationBarTrailing) { Button("Back up".loc) { done(sel.compactMap { store.backupCar($0, tracks: tracks) }) }.disabled(sel.isEmpty) }
        }
    }
}

struct AutoExportView: View {
    @AppStorage("autoExportOn") private var on = false
    @State private var csv = AutoExport.formats.contains("csv")
    @State private var gpx = AutoExport.formats.contains("gpx")
    @State private var pdf = AutoExport.formats.contains("pdf")
    @State private var picking = false
    @State private var folder = AutoExport.folderName

    var body: some View {
        Form {
            Section {
                Toggle("Export When a Trip Ends".loc, isOn: $on)
            } footer: { Text("Every trip is saved to the folder below as soon as it ends – after a normal stop, a manual stop or a lost connection.".loc) }
            Section {
                Toggle("CSV (summary)".loc, isOn: $csv).onChange(of: csv) { _, _ in save() }
                Toggle("GPX (route)".loc, isOn: $gpx).onChange(of: gpx) { _, _ in save() }
                Toggle("PDF (summary)".loc, isOn: $pdf).onChange(of: pdf) { _, _ in save() }
            } header: { Text("Files".loc) }
            Section {
                Button { picking = true } label: { HStack { Text("Folder".loc); Spacer(); Text(folder).foregroundColor(.secondary).lineLimit(1) } }
                if AutoExport.bookmark != nil { Button("Use the app folder instead".loc) { UserDefaults.standard.removeObject(forKey: "autoExportFolder"); folder = AutoExport.folderName } }
            } header: { Text("Where".loc) } footer: { Text("Choose any folder in Files, iCloud Drive or another cloud app. Without a choice, files go to the app's own AutoExport folder.".loc) }
        }
        .navigationTitle("Export When a Trip Ends".loc).navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { r in
            if case .success(let u) = r {
                let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
                if let b = try? u.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) { UserDefaults.standard.set(b, forKey: "autoExportFolder"); folder = u.lastPathComponent }
            }
        }
    }
    private func save() { var s = Set<String>(); if csv { s.insert("csv") }; if gpx { s.insert("gpx") }; if pdf { s.insert("pdf") }; AutoExport.formats = s }
}
