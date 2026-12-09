// ToolsUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in Tools.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in Tools.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import CoreMotion
import MapKit

// MARK: - AiDiagnosisView: layout

extension AiDiagnosisView {

    // Layout part: body
    @ViewBuilder var body: some View {
        let reps = SmartAi.analyze(codes, obd: obd, store: store)
        ScrollView {
            VStack(spacing: 10) {
                CardBox {
                    Text("AI root-cause analysis").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                    Text("Ranks the likely causes of each fault code using live data, your service history and the other codes present. Runs on the phone.").font(.system(size: 12)).foregroundColor(Theme.dim)
                    TextField("Add codes, e.g. P0171 P0300", text: $extra).textInputAutocapitalization(.characters).padding(10).background(Theme.bg).clipShape(RoundedRectangle(cornerRadius: 10)).foregroundColor(.white)
                }
                if reps.isEmpty { CardBox { Text("No fault codes. Read DTCs in Diagnose first, or type codes above.").font(.system(size: 13)).foregroundColor(Theme.dim) } }
                if let rc = SmartAi.rootCause(reps) {
                    HStack(spacing: 10) { IconBadge(icon: "target", color: Theme.violet, size: 40); Text("Most likely common root cause: " + rc).font(.system(size: 13, weight: .semibold)).foregroundColor(.white); Spacer() }
                        .padding(12).background(Theme.violet.opacity(0.18)).clipShape(RoundedRectangle(cornerRadius: 16))
                }
                ForEach(reps) { r in report(r) }
                if !reps.isEmpty {
                    Button { if let u = DiagSuite.pdf(SmartAi.text(reps, vehicle: store.vehicle.name), name: "AI_diagnosis_\(Date().text("yyyyMMdd_HHmm")).pdf") { share = PDFItem(url: u) } } label: {
                        Label("Share AI report (PDF)", systemImage: "square.and.arrow.up").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                Text("A guide, not a guarantee – confirm with tests before replacing parts.").font(.system(size: 11)).foregroundColor(Theme.dim)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("AI diagnosis").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $share) { ShareSheet(items: [$0.url]) }
    }

    // Layout part: report
    func report(_ r: SmartAi.Report) -> some View {
        let col = r.urgency >= 2 ? Theme.bad : (r.urgency == 1 ? Theme.warn : Theme.acc)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(r.code.loc).font(.system(size: 18, weight: .heavy, design: .monospaced)).foregroundColor(.white)
                Text(r.urgencyText.loc).font(.system(size: 11, weight: .bold)).padding(.horizontal, 8).padding(.vertical, 3).background(col).foregroundColor(.white).clipShape(Capsule())
                Spacer()
                if r.repeats >= 2 { Text(Lf("seen %@×", "\(r.repeats)")).font(.system(size: 11)).foregroundColor(Theme.warn) }
            }
            Text(r.desc.loc).font(.system(size: 13)).foregroundColor(Theme.dim)
            ForEach(r.causes.prefix(4)) { c in cause(c) }
        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // Layout part: cause
    func cause(_ c: SmartAi.Cause) -> some View {
        let isOpen = open.contains(c.rc)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(c.name.loc).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                Spacer()
                Text("\(c.prob) %").font(.system(size: 13, weight: .bold)).foregroundColor(Theme.acc)
                Image(systemName: isOpen ? "chevron.up" : "chevron.down").foregroundColor(Theme.dim).font(.system(size: 11))
            }
            GeometryReader { g in Capsule().fill(Theme.acc).frame(width: g.size.width * CGFloat(c.prob) / 100) }.frame(height: 4)
            if let w = c.why { Text("Why: " + w).font(.system(size: 11)).foregroundColor(Theme.warn) }
            if isOpen {
                ForEach(Array(c.steps.enumerated()), id: \.offset) { i, s in Text("\(i + 1). \(s)").font(.system(size: 12)).foregroundColor(.white) }
                if !c.parts.isEmpty { Text(Lf("Parts: %@ · %@", "\(c.parts)", (c.diy ? "DIY possible" : "workshop").loc)).font(.system(size: 11)).foregroundColor(Theme.dim) }
                Text(c.rc.loc).font(.system(size: 10, design: .monospaced)).foregroundColor(Theme.dim)
            }
        }
        .padding(10).background(Theme.bg.opacity(0.6)).clipShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture { if isOpen { open.remove(c.rc) } else { open.insert(c.rc) } }
    }

}

// MARK: - ObdDataView: layout

extension ObdDataView {

    // Layout part: body
    @ViewBuilder var body: some View {
        List {
            Section {
                if let v = obd.batteryV { row("ATRV", "Adapter voltage", String(format: "%.2f", v), "V") }
                ForEach(Pids.all.filter { obd.values[$0.id] != nil }, id: \.id) { p in
                    row(String(format: "01 %02X", p.id), p.name, String(format: "%.\(p.decimals)f", obd.values[p.id] ?? 0), p.unit)
                }
            } header: { Text(obd.connected ? Lf("%@ live readings", "\(obd.values.count)") : "Not connected".loc) }
            if !obd.supported.isEmpty {
                Section(Lf("Supported PIDs (%@)", "\(obd.supported.count)")) {
                    Text(obd.supported.sorted().map { String(format: "%02X", $0) }.joined(separator: " ")).font(.system(size: 12, design: .monospaced))
                }
            }
            if !obd.vin.isEmpty { Section("VIN") { Text(obd.vin.loc).font(.system(size: 14, design: .monospaced)).textSelection(.enabled) } }
        }
        .navigationTitle("OBD data").navigationBarTitleDisplayMode(.inline)
    }

    // Layout part: row
    func row(_ a: String, _ n: String, _ v: String, _ u: String) -> some View {
        HStack {
            Text(a.loc).font(.system(size: 11, design: .monospaced)).foregroundColor(.secondary).frame(width: 44, alignment: .leading)
            Text(n.loc).font(.system(size: 14))
            Spacer()
            Text(v.loc).font(.system(size: 14, weight: .bold)); Text(u.loc).font(.system(size: 12)).foregroundColor(.secondary)
        }
    }

}

// MARK: - TerminalView: layout

extension TerminalView {

    // Layout part: body
    @ViewBuilder var body: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) { ForEach(quick, id: \.self) { q in Button(q) { send(q) }.font(.system(size: 12, weight: .semibold, design: .monospaced)).padding(.horizontal, 10).padding(.vertical, 6).background(Theme.card).clipShape(Capsule()) } }
            }
            ScrollViewReader { sp in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                            Text(l.loc).font(.system(size: 12, design: .monospaced)).foregroundColor(l.hasPrefix(">") ? Theme.acc : .white).textSelection(.enabled).id(i)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
                .background(Color.black).clipShape(RoundedRectangle(cornerRadius: 12))
                .onChange(of: lines.count) { _, n in sp.scrollTo(n - 1) }
            }
            HStack {
                TextField("e.g. ATRV or 010C", text: $cmd).textInputAutocapitalization(.characters).autocorrectionDisabled().font(.system(size: 15, design: .monospaced))
                    .padding(10).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 10)).onSubmit { send(cmd) }
                Button { send(cmd) } label: { Image(systemName: "paperplane.fill").padding(12).background(Theme.acc).clipShape(RoundedRectangle(cornerRadius: 10)) }.disabled(running || cmd.isEmpty)
            }
            Text(obd.connected ? "Live polling pauses while a command runs." : "Connect the adapter first.").font(.system(size: 11)).foregroundColor(Theme.dim)
        }
        .foregroundColor(.white).padding(16).background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Terminal").navigationBarTitleDisplayMode(.inline)
    }

}

// MARK: - PerformanceView: layout

extension PerformanceView {

    // Layout part: body
    @ViewBuilder var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                // --- big timer card: time, speed, distance, progress to the next target and the status sentence ---
                VStack(spacing: 6) {
                    Text(String(format: "%.2f s", pm.liveT)).font(.system(size: 54, weight: .heavy, design: .rounded)).foregroundColor(.white)    // running time
                    Text(String(format: "%.0f %@ · %.0f m", Units.speed(obd.speed ?? 0), Units.speedLabel, pm.liveDist)).font(.system(size: 15)).foregroundColor(Theme.acc)   // speed and distance
                    if let target = pm.nextTarget {                                                                                                  // bar towards the next speed target
                        ProgressView(value: min(1, max(0, (obd.speed ?? 0) / target))).tint(Theme.acc)
                    }
                    Text(pm.status.loc).font(.system(size: 13, weight: .semibold)).foregroundColor(pm.mode == .idle ? Theme.dim : Theme.warn).multilineTextAlignment(.center)   // what to do now
                }.frame(maxWidth: .infinity).padding(18).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                // --- test buttons: acceleration, rolling start, braking ---
                HStack(spacing: 10) {
                    Button { pm.armLaunch(obd) } label: { big("Acceleration", "flag.checkered", Theme.acc) }
                    Button { pm.armRoll(obd) } label: { big("Rolling", "speedometer", Theme.violet) }
                    Button { pm.armBrake(obd) } label: { big("Braking", "exclamationmark.octagon.fill", Theme.bad) }
                }.disabled(!obd.connected || pm.mode != .idle)
                if !obd.connected { Text("Connect the OBD adapter to measure speed.".loc).font(.system(size: 12)).foregroundColor(Theme.warn) }   // tests need the adapter
                if pm.mode != .idle { Button("Cancel") { pm.cancel(obd) }.foregroundColor(Theme.warn) }                                           // stop a running test
                // --- results of the last run, with the personal best next to each ---
                if !pm.splits.isEmpty {
                    SectionTitle(text: "Results", icon: "stopwatch.fill")
                    ForEach(Array(pm.splits.enumerated()), id: \.offset) { _, s in
                        HStack {
                            Text(s.0.loc).foregroundColor(.white)                                                                                     // result name
                            if pm.newBest.contains(s.0) { Text("NEW BEST".loc).font(.system(size: 10, weight: .heavy)).padding(.horizontal, 6).padding(.vertical, 2).background(Theme.good).foregroundColor(.black).clipShape(Capsule()) }   // record badge
                            Spacer()
                            Text(String(format: "%.2f s", s.1)).bold().foregroundColor(Theme.acc)                                                     // time
                        }.font(.system(size: 14)).padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    ForEach(pm.notes, id: \.self) { Text($0).font(.system(size: 13)).foregroundColor(.white) }                                          // stopping distance, average g
                    ShareLink(item: pm.summary) { Label("Share results".loc, systemImage: "square.and.arrow.up").font(.system(size: 14, weight: .semibold)) }.foregroundColor(Theme.acc)   // send the run
                }
                // --- personal bests ---
                if !pm.bests.isEmpty {
                    SectionTitle(text: "Personal bests", icon: "trophy.fill")
                    CardBox {
                        ForEach(pm.bests.keys.sorted(), id: \.self) { k in
                            HStack { Text(k.loc).foregroundColor(.white); Spacer(); Text(String(format: "%.2f s", pm.bests[k] ?? 0)).bold().foregroundColor(Theme.good) }.font(.system(size: 13))   // best time per result
                        }
                        Button("Clear bests".loc) { pm.clearBests() }.font(.system(size: 12)).foregroundColor(Theme.warn)                         // forget the records
                    }
                }
                // --- earlier runs ---
                if !pm.history.isEmpty {
                    SectionTitle(text: "Earlier runs", icon: "clock.arrow.circlepath")
                    CardBox {
                        ForEach(pm.history, id: \.self) { Text($0).font(.system(size: 12)).foregroundColor(.white) }
                        Button("Clear history".loc) { pm.clearHistory() }.font(.system(size: 12)).foregroundColor(Theme.warn)                     // delete the list
                    }
                }
                Text("Only on a closed road or track, where it is safe and legal. Timing uses OBD speed (about 5–10 readings a second), so expect ±0.2 s.").font(.system(size: 11)).foregroundColor(Theme.dim)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Performance").navigationBarTitleDisplayMode(.inline)
        .onReceive(obd.$values) { v in if pm.mode != .idle, let s = v[0x0D] { pm.onSpeed(s, obd) } }   // every new speed reading feeds the meter
        .onDisappear { pm.cancel(obd) }
    }

    // Layout part: big (one test button: icon over a short title)
    func big(_ t: String, _ i: String, _ c: Color) -> some View {
        VStack(spacing: 6) { Image(systemName: i).font(.system(size: 22)); Text(t.loc).font(.system(size: 13, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7) }.frame(maxWidth: .infinity).padding(.vertical, 16).background(c).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 16))
    }

}

// MARK: - SmartGaugesView: layout

extension SmartGaugesView {

    // Layout part: body
    @ViewBuilder var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 18) {
                    ArcGauge(value: Units.speed(obd.speed ?? 0), maxValue: Units.speedMph ? 120 : 200, unit: Units.speedLabel, color: Theme.acc)
                    ArcGauge(value: obd.values[0x0C] ?? 0, maxValue: 7000, unit: "rpm", color: Theme.cyan)
                }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                HStack(spacing: 10) {
                    StatTile(icon: "gearshape.fill", label: "Gear (learned)", value: gear.map { "\($0)" } ?? "--", color: Theme.violet)
                    StatTile(icon: "leaf.fill", label: "Eco score", value: obd.connected ? "\(eco)" : "--", color: eco >= 70 ? Theme.good : Theme.warn)
                    StatTile(icon: "gauge.with.needle", label: "Load", value: obd.values[0x04].map { String(format: "%.0f %%", $0) } ?? "--", color: Theme.orange)
                }
                HStack(spacing: 10) {
                    IconBadge(icon: "lightbulb.fill", color: Theme.warn, size: 40)
                    Text(tip.loc).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                    Spacer()
                }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16))
                SectionTitle(text: "G-meter", icon: "scope")
                ZStack {
                    ForEach([0.2, 0.4, 0.6], id: \.self) { r in Circle().stroke(Color.white.opacity(0.12)).frame(width: CGFloat(r) * 400, height: CGFloat(r) * 400) }
                    Path { p in p.move(to: CGPoint(x: 0, y: 120)); p.addLine(to: CGPoint(x: 240, y: 120)); p.move(to: CGPoint(x: 120, y: 0)); p.addLine(to: CGPoint(x: 120, y: 240)) }
                        .stroke(Color.white.opacity(0.12)).frame(width: 240, height: 240)
                    Circle().fill(Theme.acc).frame(width: 18, height: 18).offset(x: CGFloat(max(-0.6, min(0.6, g.x))) * 200, y: CGFloat(max(-0.6, min(0.6, -g.y))) * 200)
                }.frame(width: 240, height: 240).frame(maxWidth: .infinity).padding(10).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                Text(g.learned ? String(format: "Now %.2f g · peak %.2f g  (mounting learned)", (g.x * g.x + g.y * g.y).squareRoot(), g.peak) : "Learning how the phone is mounted – accelerate and brake a few times while driving.").font(.system(size: 11)).foregroundColor(Theme.dim)
                Button("Learn gears from this drive") { learnGear() }.font(.system(size: 14, weight: .semibold)).foregroundColor(Theme.acc)
                Text(Lf("Drive a short while in each gear at a steady speed and tap the button once per gear (1st first). Learned: %@ gear(s).", "\(ratios.count)")).font(.system(size: 11)).foregroundColor(Theme.dim)
                if !ratios.isEmpty { Button("Forget learned gears") { ratios = []; UserDefaults.standard.set(ratios, forKey: "gearRatios") }.font(.system(size: 12)).foregroundColor(Theme.dim) }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Smart gauges").navigationBarTitleDisplayMode(.inline)
        .onAppear { g.speed = { obd.speed ?? rec.loc.speedKmh }; g.start(); UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { g.stop(); UIApplication.shared.isIdleTimerDisabled = false }
    }

}

// MARK: - MapReviewView: layout

extension MapReviewView {

    // Layout part: body
    @ViewBuilder var body: some View {
        let all = stretches()
        let st = showSaved ? all : all.filter { !reviewed.contains($0.id) }
        let allHz = road.myHazards
        let hz = showSaved ? allHz : allHz.filter { !reviewed.contains("h" + $0.id) }
        let savedN = all.filter { reviewed.contains($0.id) }.count + allHz.filter { reviewed.contains("h" + $0.id) }.count
        VStack(spacing: 0) {
            MapReader { proxy in
                Map(position: $cam) {
                    ForEach(st) { s in
                        Annotation("", coordinate: CLLocationCoordinate2D(latitude: s.la, longitude: s.lo)) {
                            Text("\(Int(Units.speed(Double(s.limit)).rounded()))").font(.system(size: 13, weight: .heavy)).foregroundColor(.black)
                                .frame(width: 30, height: 30).background(Color.white).clipShape(Circle()).overlay(Circle().stroke(Color.red, lineWidth: 3))
                        }
                    }
                    ForEach(hz) { h in
                        Annotation("", coordinate: CLLocationCoordinate2D(latitude: h.lat, longitude: h.lon)) {
                            Image(systemName: hIcon(h.kind)).foregroundColor(.yellow).padding(5).background(Color.black.opacity(0.7)).clipShape(Circle())
                        }
                    }
                    if let c = pending { Marker("", coordinate: c).tint(.blue) }
                }
                .gesture(LongPressGesture(minimumDuration: 0.6).sequenced(before: DragGesture(minimumDistance: 0)).onEnded { v in
                    if case .second(true, let d?) = v, let c = proxy.convert(d.location, from: .local) { pending = c; dropSheet = true }
                })
            }.frame(height: 300)
            List {
                Section {
                    Text("Long-press the map to drop a pin, then set the speed limit or report a hazard. Tap a row to find it on the map.").font(.caption).foregroundColor(.secondary)
                    Text(Lf("%@ road limits · %@ hazards", "\(st.count)", "\(hz.count)")).font(.system(size: 13, weight: .semibold))
                    if !note.isEmpty { Text(note).font(.caption).foregroundColor(Theme.good) }
                    if st.isEmpty && hz.isEmpty {
                        Text(savedN > 0 ? "Nothing to review – all your corrections are saved and stay in force. Use Show saved to see them again." : "Road limits you correct and hazards you report appear here.").foregroundColor(.secondary)
                    }
                    if !showSaved && (!st.isEmpty || !hz.isEmpty) {
                        Button("Save corrections") {
                            saveReviewed(reviewed.union(st.map { $0.id }).union(hz.map { "h" + $0.id }))
                            note = "Saved – they stay in force and are removed from this list"
                        }
                    }
                    if savedN > 0 || showSaved { Button(showSaved ? "Hide saved corrections" : Lf("Show saved (%@)", "\(savedN)")) { showSaved.toggle() } }
                }
                if !st.isEmpty {
                    Section("Road speed limits") {
                        ForEach(st) { s in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.pts.count > 1 ? "Stretch of road" : "Spot on the road").font(.system(size: 15, weight: .semibold))
                                    Text("Limit \(Int(Units.speed(Double(s.limit)).rounded())) \(Units.speedLabel) · set by you").font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Button("Correct") { editStretch = s; limitSheet = true }.buttonStyle(.borderless)
                                Button("Remove") { road.setSpan(s.pts, nil); note = "Correction removed" }.buttonStyle(.borderless).foregroundColor(.red)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { look(s.la, s.lo) }
                        }
                    }
                }
                if !hz.isEmpty {
                    Section("Hazard reports") {
                        ForEach(hz) { h in
                            HStack {
                                if let p = h.photo, let img = Receipts.load(p) { Image(uiImage: img).resizable().scaledToFill().frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 8)) }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(h.label.loc).font(.system(size: 15, weight: .semibold))
                                    Text(String(format: "%.5f, %.5f", h.lat, h.lon)).font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                Button("Delete") { road.deleteMine(h.id); note = "Hazard deleted" }.buttonStyle(.borderless).foregroundColor(.red)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { look(h.lat, h.lon) }
                        }
                    }
                }
                if road.fixCount > 0 || !all.isEmpty || !allHz.isEmpty {
                    Section { Button("Remove all corrections and hazards", role: .destructive) { removeAll = true } }
                }
            }
        }
        .navigationTitle("Map review").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let s = all.first { look(s.la, s.lo, 0.2) }
            else if let h = allHz.first { look(h.lat, h.lon, 0.2) }
            else if road.lat != 0 { look(road.lat, road.lon, 0.05) }
        }
        .confirmationDialog("Drop pin here", isPresented: $dropSheet, titleVisibility: .visible) {
            Button("Set speed limit here") { editStretch = nil; limitSheet = true }
            ForEach(Self.kinds, id: \.0) { k in
                Button("Report: " + k.1) {
                    if let c = pending { road.report(k.0, k.1, at: c.latitude, c.longitude); note = "Hazard added" }
                    pending = nil
                }
            }
            Button("Cancel", role: .cancel) { pending = nil }
        }
        .sheet(isPresented: $limitSheet) {
            LimitPicker(current: editStretch?.limit, canRemove: editStretch != nil, place: "") { v in
                if let e = editStretch { road.setSpan(e.pts, v) }
                else if let c = pending {
                    if let w = road.wayNear(c.latitude, c.longitude) { road.setFix(w, v) }
                    road.setSpan([(c.latitude, c.longitude)], v)
                }
                pending = nil; editStretch = nil; limitSheet = false; note = "Saved"
            }
        }
        .alert("Remove everything listed?", isPresented: $removeAll) {
            Button("Remove all", role: .destructive) {
                road.setSpan(road.spans.map { ($0.la, $0.lo) }, nil)
                road.clearFixes()
                for h in road.myHazards { road.deleteMine(h.id) }
                saveReviewed([])
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Roads go back to the saved map limit and all your hazard reports are deleted. This cannot be undone.") }
    }

}

// MARK: - HelpContent: layout

extension HelpContent {

    // Layout part: body
    @ViewBuilder var body: some View {
            VStack(spacing: 10) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, i in
                    HStack(alignment: .top, spacing: 12) {
                        IconBadge(icon: i.0, color: Theme.acc, size: 40)
                        VStack(alignment: .leading, spacing: 3) { Text(i.1.loc).font(.system(size: 15, weight: .bold)).foregroundColor(.white); Text(i.2.loc).font(.system(size: 13)).foregroundColor(Theme.dim) }
                        Spacer()
                    }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
    }

}
