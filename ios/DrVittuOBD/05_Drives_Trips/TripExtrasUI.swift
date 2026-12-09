// TripExtrasUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in TripExtras.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in TripExtras.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import MapKit
import CoreLocation

// MARK: - ReplayGraphView: layout

extension ReplayGraphView {

    // Layout part: body
    @ViewBuilder var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height - 18
            let n = sigs.first?.vals.count ?? 0
            let a = max(0, min(cursor - window / 2, max(0, n - window)))
            let b = min(n - 1, a + window - 1)
            ZStack(alignment: .topLeading) {
                ForEach(0..<4, id: \.self) { k in
                    Path { p in let y = h * CGFloat(k) / 3; p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: w, y: y)) }.stroke(Color.white.opacity(0.08), lineWidth: 1)
                }
                ForEach(Array(sigs.enumerated()), id: \.offset) { k, s in
                    let r = range(s)
                    Path { p in
                        var started = false
                        if b > a {
                            for i in a...b {
                                guard let v = s.vals[i] else { started = false; continue }
                                let x = w * CGFloat(i - a) / CGFloat(max(1, b - a))
                                let y = h * (1 - CGFloat((v - r.0) / (r.1 - r.0)))
                                if started { p.addLine(to: CGPoint(x: x, y: y)) } else { p.move(to: CGPoint(x: x, y: y)); started = true }
                            }
                        }
                    }.stroke(ReplaySig.colors[k % ReplaySig.colors.count], style: StrokeStyle(lineWidth: k == focus ? 2.6 : 1.6, lineCap: .round, lineJoin: .round))
                }
                if b > a {
                    let cx = w * CGFloat(cursor - a) / CGFloat(max(1, b - a))
                    Path { p in p.move(to: CGPoint(x: cx, y: 0)); p.addLine(to: CGPoint(x: cx, y: h)) }.stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                    if focus < sigs.count, cursor < sigs[focus].vals.count, let v = sigs[focus].vals[cursor] {
                        let r = range(sigs[focus])
                        let cy = h * (1 - CGFloat((v - r.0) / (r.1 - r.0)))
                        let cv = ReplaySig.conv(v, sigs[focus].unit, imperial)
                        Circle().fill(ReplaySig.colors[focus % ReplaySig.colors.count]).frame(width: 9, height: 9).position(x: cx, y: cy)
                        Text(ReplaySig.fmt(cv.0, sigs[focus].dec) + " " + cv.1).font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2).background(Color.black.opacity(0.6)).clipShape(Capsule())
                            .position(x: min(max(cx, 50), w - 50), y: max(10, cy - 16))
                    }
                    HStack {
                        Text(Date(timeIntervalSince1970: times[a]).text("HH:mm:ss"))
                        Spacer()
                        Text(Date(timeIntervalSince1970: times[b]).text("HH:mm:ss"))
                    }.font(.system(size: 11)).foregroundColor(Theme.dim).offset(y: h + 3)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4).onChanged { v in
                if dragStart == nil { dragStart = cursor }
                let span = max(1, b - a)
                let d = Int(-v.translation.width / w * CGFloat(span))
                seek(min(max(0, (dragStart ?? cursor) + d), max(0, n - 1)))
            }.onEnded { _ in dragStart = nil })
        }.frame(height: 190)
    }

}

// MARK: - TripReplayView: layout

extension TripReplayView {

    // Layout part: body
    @ViewBuilder var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(trip.start.text("EEE/MMM/dd · HH:mm")).font(.system(size: 20, weight: .bold)).foregroundColor(.white)
                if points.count < 2 {
                    HStack(spacing: 12) {
                        IconBadge(icon: "point.topleft.down.curvedto.point.bottomright.up", color: Theme.warn, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No GPS route").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                            Text("Allow location access to record routes").font(.system(size: 12)).foregroundColor(Theme.dim)
                        }
                        Spacer()
                    }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                } else {
                    mapFrame
                    dataPanel
                    legend
                    eventsList
                }
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Driving Replay").navigationBarTitleDisplayMode(.inline)
        .task {
            sigs = ReplaySig.build(points, nil)
            let l = await RoadAssist.shared.limits(for: points)
            limits = l
            sigs = ReplaySig.build(points, l)
        }
        .onReceive(tick) { _ in
            guard playing else { return }
            frac += 0.06 * Double(mul) / dur
            if frac >= 1 { frac = 1; playing = false }
        }
        .sheet(isPresented: $picking) { DataPicker(sigs: sigs, selRaw: $selRaw, imperial: $imperial) }
        .sheet(isPresented: $correcting) {
            let p = points[idx]
            LimitPicker(current: limitHere(), canRemove: road.hasCorrection(p.lat, p.lon), place: Date(timeIntervalSince1970: p.t).text("HH:mm:ss")) { v in correct(v) }
        }
    }

    // Layout part: mapFrame
    var mapFrame: some View {
        ZStack {
            RouteMap(points: points, marker: idx, follow: true, interactive: true, limits: limits, events: events, tilt: tilt) { i in
                playing = false
                frac = Double(i) / Double(max(1, points.count - 1))
            }
            VStack {
                HStack(alignment: .top) {
                    Button { tilt.toggle() } label: {
                        Text(tilt ? "2D" : "3D").font(.system(size: 13, weight: .bold)).foregroundColor(Color(red: 0.11, green: 0.14, blue: 0.19))
                            .padding(.horizontal, 10).padding(.vertical, 8).background(Color.white).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    Spacer()
                    Button { playing = false; correcting = true } label: { LimitSign(limit: limitHere(), size: 58) }.buttonStyle(.plain)
                }.padding(12)
                Spacer()
                VStack(spacing: 2) {
                    HStack {
                        Button { if playing { playing = false } else { if frac >= 1 { frac = 0 }; playing = true } } label: {
                            Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 22)).foregroundColor(.white).frame(width: 36, height: 32)
                        }
                        Text(Date(timeIntervalSince1970: points[idx].t).text("HH:mm:ss")).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                        Spacer()
                        Button { mul = speeds[((speeds.firstIndex(of: mul) ?? 0) + 1) % speeds.count] } label: {
                            Text("\(mul) x").font(.system(size: 15, weight: .bold)).foregroundColor(.white).padding(.horizontal, 10).padding(.vertical, 4)
                        }
                    }
                    Slider(value: $frac, in: 0...1) { e in if e { playing = false } }.tint(Theme.acc)
                }
                .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 6)
                .background(Color(red: 0.06, green: 0.09, blue: 0.14).opacity(0.6))
            }
        }
        .frame(height: 440).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // Layout part: dataPanel
    var dataPanel: some View {
        let sh = shown
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("Drive Data").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                Spacer()
                Text("Graph").font(.system(size: 14, weight: .bold)).foregroundColor(textMode ? Theme.dim : Theme.acc).onTapGesture { textMode = false }
                Text("|").foregroundColor(Theme.dim)
                Text("Text").font(.system(size: 14, weight: .bold)).foregroundColor(textMode ? Theme.acc : Theme.dim).onTapGesture { textMode = true }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Text("Select ▾").font(.system(size: 13)).foregroundColor(.white).padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Color(red: 0.15, green: 0.2, blue: 0.25)).clipShape(Capsule()).onTapGesture { picking = true }
                    ForEach(Array(sh.enumerated()), id: \.offset) { k, sg in
                        let col = ReplaySig.colors[k % ReplaySig.colors.count]
                        Text("● " + sg.name).font(.system(size: 13)).foregroundColor(.white).lineLimit(1)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Color(red: 0.12, green: 0.16, blue: 0.22)).clipShape(Capsule())
                            .overlay(Capsule().stroke(k == focus ? col : Color.white.opacity(0.15), lineWidth: k == focus ? 2 : 1))
                            .onTapGesture { focus = k }
                    }
                }
            }
            if textMode {
                ForEach(Array(sh.enumerated()), id: \.offset) { k, sg in
                    HStack {
                        Text(sg.name.loc).font(.system(size: 14)).foregroundColor(ReplaySig.colors[k % ReplaySig.colors.count])
                        Spacer()
                        Text(valueText(sg)).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                    }.padding(.vertical, 6)
                }
            } else {
                ReplayGraphView(sigs: sh, cursor: idx, focus: min(focus, max(0, sh.count - 1)), imperial: imperial, times: points.map { $0.t }) { i in
                    playing = false
                    frac = Double(i) / Double(max(1, points.count - 1))
                }
            }
        }
        .padding(14).background(Color(red: 0.08, green: 0.11, blue: 0.15)).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // Layout part: legend
    var legend: some View {
        HStack(spacing: 14) {
            legendDot(Color(uiColor: RouteMap.colors[0]), "Within the limit")
            legendDot(Color(uiColor: RouteMap.colors[1]), "Up to 10 % over")
            legendDot(Color(uiColor: RouteMap.colors[2]), "More over")
        }.frame(maxWidth: .infinity)
    }

    // Layout part: legendDot
    func legendDot(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 5) { Circle().fill(c).frame(width: 9, height: 9); Text(t.loc).font(.system(size: 11.5)).foregroundColor(Theme.dim) }
    }

    // Layout part: eventsList
    @ViewBuilder var eventsList: some View {
        let evs = events
        SectionTitle(text: Lf("Events on this drive (%@)", "\(evs.count)"), icon: "flag.fill")
        if evs.isEmpty {
            evRow("checkmark.circle.fill", Theme.good, "Smooth drive", "No over-speed, harsh braking or rapid acceleration events.")
        } else {
            Text("Tap an event to jump to it in the replay. Pins on the map mark them; tap a pin to see its name.").font(.system(size: 11.5)).foregroundColor(Theme.dim)
            ForEach(evs) { e in
                Button {
                    playing = false
                    frac = Double(e.idx) / Double(max(1, points.count - 1))
                } label: {
                    evRow(e.icon, e.color, e.title, Date(timeIntervalSince1970: e.t).text("HH:mm:ss") + " · " + String(format: "%.0f %@", Units.speed(points[min(e.idx, points.count - 1)].speed), Units.speedLabel))
                }.buttonStyle(.plain)
            }
        }
    }

    // Layout part: evRow
    func evRow(_ icon: String, _ c: Color, _ t: String, _ d: String) -> some View {
        HStack(spacing: 12) {
            IconBadge(icon: icon, color: c, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.loc).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                Text(d.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
            }
            Spacer()
        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

}

// MARK: - DataPicker: layout

extension DataPicker {

    // Layout part: body
    @ViewBuilder var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button { dismiss() } label: { Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold)).foregroundColor(.white) }
                Text("Data to display").font(.system(size: 16, weight: .bold)).foregroundColor(.white).padding(.leading, 8)
                Spacer()
                Text("change unit: " + (imperial ? "mph · °F · psi" : "km/h · °C · kPa")).font(.system(size: 13, weight: .bold)).foregroundColor(Theme.acc)
                    .padding(.horizontal, 12).padding(.vertical, 7).background(Color(red: 0.15, green: 0.2, blue: 0.25)).clipShape(Capsule())
                    .onTapGesture { imperial.toggle() }
            }
            TextField("Search", text: $q).padding(10).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 10)).foregroundColor(.white)
            Text(Lf("Selected %@ of %@ · sorted by most requests", "\(chosen.count)", "\(ReplaySig.MAX)") + (note.isEmpty ? "" : " · " + note)).font(.system(size: 12)).foregroundColor(Theme.dim)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(sigs.filter { q.isEmpty || $0.name.lowercased().contains(q.lowercased()) }) { sg in
                        Button { toggle(sg.key) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(sg.group.loc).font(.system(size: 12)).foregroundColor(Theme.acc)
                                    Text(sg.name.loc).font(.system(size: 16)).foregroundColor(.white)
                                    Text(Lf("Requests:%@", "\(sg.count)")).font(.system(size: 12)).foregroundColor(Theme.dim)
                                }
                                Spacer()
                                Image(systemName: chosen.contains(sg.key) ? "checkmark.square.fill" : "square").font(.system(size: 22)).foregroundColor(chosen.contains(sg.key) ? Theme.acc : Theme.dim)
                            }.padding(.vertical, 10).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Divider().background(Color.white.opacity(0.08))
                    }
                }
            }
            Button { selRaw = chosen.joined(separator: ","); dismiss() } label: {
                Text("Save").font(.system(size: 16, weight: .bold)).frame(maxWidth: .infinity).padding(.vertical, 13).background(Theme.acc).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(16).background(Color(red: 0.08, green: 0.11, blue: 0.15).ignoresSafeArea())
        .onAppear {
            let keys = selRaw.split(separator: ",").map(String.init).filter { k in sigs.contains { $0.key == k } }
            chosen = keys.isEmpty ? sigs.filter { $0.key == "spd" || $0.key == "rpm" }.map { $0.key } : keys
        }
    }

}
