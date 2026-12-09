// RoadViewUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in RoadView.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in RoadView.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import UniformTypeIdentifiers

// MARK: - LimitSign: layout

extension LimitSign {

    // Layout part: body
    @ViewBuilder var body: some View {
        ZStack {
            Circle().fill(Color.white)
            Circle().stroke(Color(red: 0.86, green: 0.1, blue: 0.1), lineWidth: size * 0.12)
            if let l = limit {
                Text("\(Int(Units.speed(Double(l)).rounded()))").font(.system(size: size * (l >= 100 ? 0.34 : 0.42), weight: .heavy, design: .rounded)).foregroundColor(.black)
            } else {
                Text("--").font(.system(size: size * 0.36, weight: .bold)).foregroundColor(.gray)
            }
            if estimated && limit != nil {
                Text("est.").font(.system(size: size * 0.13, weight: .bold)).foregroundColor(.gray).offset(y: size * 0.3)
            }
        }.frame(width: size, height: size)
    }

}

// MARK: - RoadView: layout

extension RoadView {

    // Layout part: body
    @ViewBuilder var body: some View {
        let spd = rec.liveSpeed > 0 ? rec.liveSpeed : (obd.speed ?? road.speed)
        let lim = road.effectiveLimit
        let over = lim != nil && spd > Double(lim!) * 1.05 + 2
        ScrollView {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    LimitSign(limit: lim, estimated: road.info?.estimated ?? false).onTapGesture { fixValue = lim ?? 50; fixSheet = true }
                    VStack(spacing: 0) {
                        Text(String(format: "%.0f", Units.speed(spd))).font(.system(size: 44, weight: .bold, design: .rounded)).foregroundColor(over ? Theme.bad : .white)
                        Text(Units.speedLabel.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
                    }.frame(maxWidth: .infinity)
                    VStack(spacing: 4) {
                        Image(systemName: "location.north.fill").font(.system(size: 30)).foregroundColor(Theme.cyan).rotationEffect(.degrees(road.heading))
                        Text(road.compass() + String(format: " %.0f°", road.heading)).font(.system(size: 13, weight: .bold)).foregroundColor(Theme.cyan)
                    }.frame(width: 70)
                }
                .padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(over ? Theme.bad : .clear, lineWidth: 2))

                if let l = lim {
                    let f = max(0, min(1.3, spd / Double(l)))
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.08))
                            Capsule().fill(f <= 1.0 ? Theme.good : f <= 1.1 ? Theme.warn : Theme.bad).frame(width: g.size.width * CGFloat(f / 1.3))
                            Rectangle().fill(Color.white.opacity(0.6)).frame(width: 2).offset(x: g.size.width / 1.3 - 1)
                        }
                    }.frame(height: 12)
                }

                HStack(spacing: 12) {
                    IconBadge(icon: "point.topleft.down.curvedto.point.bottomright.up", color: Theme.acc, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(road.roadName.loc)
                            .font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                        Text(road.info.map { $0.hw.replacingOccurrences(of: "_", with: " ").capitalized } ?? road.status).font(.system(size: 12)).foregroundColor(Theme.dim)
                        if let b = road.info?.basis { Text(b + " · tap the sign to correct it").font(.system(size: 11.5)).foregroundColor(Theme.dim) }
                    }
                    Spacer()
                }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                Button { fixValue = lim ?? 50; fixSheet = true } label: {
                    Label("Correct this limit", systemImage: "pencil").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Theme.card).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                }
                TrafficCard()
                SectionTitle(text: "Ahead", icon: "exclamationmark.triangle.fill")
                if road.ahead.isEmpty {
                    row("checkmark.circle.fill", Theme.good, "Road is clear", "No speed breakers, cameras or crossings in the next 700 m")
                }
                ForEach(road.ahead) { a in
                    let (ic, c) = icon(a.haz.kind)
                    row(ic, c, a.haz.label, String(format: "%.0f m", a.dist) + (a.haz.mine ? " · reported by you" : ""))
                }

                NavigationLink { DriveVisionView() } label: {
                    HStack(spacing: 12) {
                        IconBadge(icon: "camera.viewfinder", color: Theme.cyan, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Drive vision (camera)").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                            Text("Reads speed-limit signs, traffic lights and people ahead; hazard photos").font(.system(size: 12)).foregroundColor(Theme.dim)
                        }
                        Spacer(); Image(systemName: "chevron.right").foregroundColor(Theme.dim)
                    }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }.buttonStyle(.plain)
                SectionTitle(text: "Report a hazard here", icon: "megaphone.fill")
                VoiceButton()
                let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(kinds, id: \.0) { k in
                        Button { road.report(k.0, k.1) } label: {
                            VStack(spacing: 6) {
                                Image(systemName: k.2).font(.system(size: 20)).foregroundColor(k.3)
                                Text(k.1.loc).font(.system(size: 10.5, weight: .semibold)).foregroundColor(.white).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
                            }.frame(maxWidth: .infinity, minHeight: 70).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }.buttonStyle(.plain)
                    }
                }
                if !road.mine.isEmpty {
                    ForEach(road.mine.suffix(5).reversed()) { h in
                        HStack {
                            Text(h.label.loc).font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
                            Spacer()
                            Button("Remove") { road.deleteMine(h.id) }.font(.system(size: 12)).foregroundColor(Theme.bad)
                        }.padding(10).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }

                SectionTitle(text: "This drive", icon: "chart.bar.fill")
                HStack(spacing: 10) {
                    StatTile(icon: "clock.fill", label: "Over the limit", value: String(format: "%.0f%%", road.driveSec > 0 ? road.overSec / road.driveSec * 100 : 0), color: Theme.warn)
                    StatTile(icon: "bell.fill", label: "Alerts", value: "\(road.alerts)", color: Theme.pink)
                    StatTile(icon: "map.fill", label: "Map areas", value: "\(road.tileCount)", color: Theme.cyan)
                }

                SectionTitle(text: "Settings", icon: "gearshape.fill")
                VStack(spacing: 0) {
                    Toggle("Road assistant", isOn: Binding(get: { road.enabled }, set: { road.enabled = $0 })).padding(12)
                    Divider().background(Color.white.opacity(0.1))
                    Toggle("Spoken alerts", isOn: Binding(get: { road.voice }, set: { road.voice = $0 })).padding(12)
                    Divider().background(Color.white.opacity(0.1))
                    Toggle("Sharp curve warnings", isOn: Binding(get: { road.curvesOn }, set: { road.curvesOn = $0 })).padding(12)
                    Divider().background(Color.white.opacity(0.1))
                    Picker("Vehicle type", selection: $vclass) { Text("Car").tag("Car"); Text("Truck").tag("Truck"); Text("Bus").tag("Bus") }.pickerStyle(.segmented).padding(12)
                }.background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).foregroundColor(.white).tint(Theme.acc)
                HStack(spacing: 10) {
                    Button { road.downloadHere() } label: { small(road.fetching ? "Downloading…" : "Download this area", Theme.acc) }.disabled(road.fetching)
                    Button { confirmClear = true } label: { small("Clear road data", Theme.card) }
                }
                HStack(spacing: 10) {
                    Button { if let u = road.exportMaps() { shareMaps = PDFItem(url: u) } } label: { small("Export offline maps", Theme.card) }.disabled(road.tileCount == 0)
                    Button { importing = true } label: { small("Import offline maps", Theme.card) }
                }
                Text(road.status + ". Speed limits and warnings come from OpenStreetMap, so they can be missing or old – always follow the signs on the road.")
                    .font(.system(size: 11)).foregroundColor(Theme.dim).frame(maxWidth: .infinity, alignment: .leading)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Road assistant").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $shareMaps) { ShareSheet(items: [$0.url]) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { r in
            guard case .success(let u) = r else { return }
            let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
            let n = (try? Data(contentsOf: u)).map { road.importMaps($0) } ?? -1
            mapNote = n < 0 ? "That file is not a road-data export." : "Imported \(n) map areas."
            road.say(mapNote)
        }
        .confirmationDialog("Delete the downloaded road data?", isPresented: $confirmClear, titleVisibility: .visible) { Button("Delete", role: .destructive) { road.clearMaps() } }
        .sheet(isPresented: $fixSheet) {
            LimitPicker(current: road.info?.limit, canRemove: canRemoveHere(), place: road.roadName) { v in
                saveHere(v)
                fixSheet = false
            }
        }
    }

    // Layout part: small
    func small(_ t: String, _ c: Color) -> some View {
        Text(t.loc).font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12).background(c).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
    }

    // Layout part: row
    func row(_ icon: String, _ c: Color, _ t: String, _ d: String) -> some View {
        HStack(spacing: 12) {
            IconBadge(icon: icon, color: c, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.loc).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                Text(d.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
            }
            Spacer()
        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

}

// MARK: - LimitPicker: layout

extension LimitPicker {

    // Layout part: bg
    func bg(_ o: Int) -> Color { current == o ? Theme.acc.opacity(0.3) : Theme.card }

    // Layout part: body
    @ViewBuilder var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title()).font(.system(size: 18, weight: .bold)).foregroundColor(.white)
            if !place.isEmpty { Text(place.loc).font(.system(size: 13)).foregroundColor(Theme.dim) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(opts, id: \.self) { o in
                    Button { pick(o); dismiss() } label: {
                        LimitSign(limit: o, size: 64).frame(maxWidth: .infinity).padding(.vertical, 6)
                            .background(bg(o)).clipShape(RoundedRectangle(cornerRadius: 14))
                    }.buttonStyle(.plain)
                }
            }
            if canRemove {
                Button { pick(nil); dismiss() } label: {
                    Text("Remove my correction").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12).background(Theme.bad).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            Text("Saved for this whole road on every drive.").font(.system(size: 11.5)).foregroundColor(Theme.dim)
            Spacer()
        }.padding(20).background(Theme.bg.ignoresSafeArea()).presentationDetents([.medium, .large])
    }

}
