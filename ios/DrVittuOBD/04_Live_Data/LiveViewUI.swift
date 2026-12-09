// LiveViewUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in LiveView.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in LiveView.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import Charts
import UIKit

// MARK: - SparkLine: layout

extension SparkLine {

    // Layout part: body
    @ViewBuilder var body: some View {
        GeometryReader { g in
            Path { p in
                let lo = data.min() ?? 0
                let span = max((data.max() ?? 1) - lo, 0.0001)
                for (i, v) in data.enumerated() {
                    let x = g.size.width * CGFloat(i) / CGFloat(max(data.count - 1, 1))
                    let y = g.size.height * (1 - CGFloat((v - lo) / span))
                    if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                }
            }.stroke(color, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }.frame(height: 22)
    }

}

// MARK: - LSpecBar: layout

extension LSpecBar {

    // Layout part: body
    @ViewBuilder var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Rectangle().fill(Theme.warn.opacity(0.25)).frame(width: max(px(spec.wHi, g.size.width) - px(spec.wLo, g.size.width), 2)).offset(x: px(spec.wLo, g.size.width))
                Rectangle().fill(Theme.good.opacity(0.45)).frame(width: max(px(spec.hi, g.size.width) - px(spec.lo, g.size.width), 2)).offset(x: px(spec.lo, g.size.width))
                if let v = value {
                    Circle().fill(levelColor(level)).frame(width: tall ? 14 : 9, height: tall ? 14 : 9).offset(x: px(v, g.size.width) - (tall ? 7 : 4.5))
                }
            }.clipShape(Capsule())
        }.frame(height: tall ? 14 : 9)
    }

}

// MARK: - DialGauge: layout

extension DialGauge {

    /// One piece of the ring; 0 is the left end, 1 the right end of the half circle.
    func piece(_ from: Double, _ to: Double, _ col: Color, rad: CGFloat, stroke: CGFloat, cx: CGFloat, cy: CGFloat) -> some View {
        Circle().trim(from: 0.5 + 0.5 * from, to: 0.5 + 0.5 * to)
            .stroke(col, style: StrokeStyle(lineWidth: stroke, lineCap: .butt))
            .frame(width: rad * 2, height: rad * 2)
            .position(x: cx, y: cy)
    }

    // Layout part: body
    @ViewBuilder var body: some View {
        GeometryReader { g in
            let stroke: CGFloat = 9
            let cx = g.size.width / 2
            let cy = g.size.height - 20                      // centre of the half circle; the value text sits just above it
            let r = min(g.size.width / 2 - 6, cy - 4)
            let rad = r - stroke / 2                         // radius of the ring's centre line
            let (mn, mx, zones, v) = layout()
            let f: (Double) -> Double = { min(max(($0 - mn) / (mx - mn), 0), 1) }
            let fv: Double? = v.map { f($0) }
            // zones as 0...1 positions on the half circle; a "must be 0" normal band has no width, so it gets a small tick
            let fz: [(Double, Double, Color)] = zones.map { z in
                var a = f(z.0), b = f(z.1)
                if z.2 == Theme.good && b - a < 0.01 { a = max(0, a - 0.0083); b = min(1, b + 0.0083) }
                return (a, b, z.2)
            }
            ZStack {
                ForEach(0..<fz.count, id: \.self) { i in
                    let z = fz[i]
                    if z.1 > z.0 {
                        piece(z.0, z.1, z.2.opacity(0.28), rad: rad, stroke: stroke, cx: cx, cy: cy)                                  // dim track: the whole zone
                        if let fv = fv, fv > z.0 { piece(z.0, min(z.1, fv), z.2.opacity(0.92), rad: rad, stroke: stroke, cx: cx, cy: cy) }   // bright: up to the value
                    }
                }
                if let fv = fv {                              // marker on the ring, same look as the range bar
                    let ang = Double.pi * (1 + fv)
                    let mp = CGPoint(x: cx + rad * CGFloat(cos(ang)), y: cy + rad * CGFloat(sin(ang)))
                    Circle().fill(Color.white).frame(width: 12.4, height: 12.4).position(mp)
                    Circle().fill(spec == nil ? accent : levelColor(level)).frame(width: 7.2, height: 7.2).position(mp)
                }
                Text(text).font(.system(size: 21, weight: .bold)).foregroundColor(valueColor).lineLimit(1).minimumScaleFactor(0.45)
                    .frame(width: r * 1.45).position(x: cx, y: cy - 12)
                Text(unit).font(.system(size: 11)).foregroundColor(Theme.dim).lineLimit(1).position(x: cx, y: cy + 8)
            }
        }.frame(height: 86)
    }

}

// MARK: - LiveView: layout

extension LiveView {

    /// A collapsed section: one tappable row, content only when opened.
    @ViewBuilder func fold<C: View>(_ k: String, _ title: String, _ icon: String, @ViewBuilder _ content: () -> C) -> some View {
        let on = open.contains(k)
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.easeInOut(duration: 0.2)) { if on { open.remove(k) } else { open.insert(k) } } } label: {
                HStack(spacing: 10) {
                    Image(systemName: icon).foregroundColor(Theme.acc).frame(width: 22)
                    Text(title.loc).font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                    Spacer()
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold)).foregroundColor(Theme.dim).rotationEffect(.degrees(on ? 180 : 0))
                }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }.buttonStyle(.plain)
            if on { content() }
        }
    }

    // Layout part: catColor
    func catColor(_ c: String) -> Color {
        switch c {
        case "Fuel": return Theme.orange; case "Air": return Theme.cyan; case "Temp": return Theme.bad; case "Electrical": return Theme.warn
        case "Emission": return Theme.good; case "Diesel": return Theme.warn; case "Custom": return Theme.pink; default: return Theme.acc
        }
    }

    // Layout part: body
    @ViewBuilder var body: some View {
        let c = SpecEngine.ctx(obd)
        let list = shown(c)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                summary(c)
                catBar(c)
                styleBar
                readings(list, c)
                fold("suggest", "AI suggestions", "shield.fill") { suggestionsView(c) }
                fold("graph", "Graph", "chart.xyaxis.line") { graphs }
                fold("more", "More analysis", "waveform.path.ecg") { insightsView }
                fold("log", "Out-of-spec log", "flag.fill") { eventLog }
                fold("rec", "Record & share", "square.and.arrow.down") { recordButtons }
                Text(Lf("%@ signals · %@ ms cycle · ranges are typical values, not factory data", "\(obd.supported.filter { !Pids.isBitmap($0) }.count)", "\(obd.cycleMs)")).font(.system(size: 11)).foregroundColor(Theme.dim).padding(.top, 4)
            }.padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Live data").navigationBarTitleDisplayMode(.inline)
        .onReceive(obd.$values) { _ in addHistory() }
        .sheet(item: $info) { e in infoSheet(e) }
        .sheet(item: $share) { ShareSheet(items: [$0.url]) }
        .alert(msg ?? "", isPresented: Binding(get: { msg != nil }, set: { if !$0 { msg = nil } })) { Button("OK", role: .cancel) {} }
    }

    // Layout part: summary
    @ViewBuilder func summary(_ c: SpecCtx) -> some View {
        if !obd.connected || c.v.isEmpty {
            HStack(spacing: 12) {
                IconBadge(icon: "powerplug.fill", color: Theme.dim, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Waiting for live data").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                    Text("Connect to the car to see readings checked against their normal range").font(.system(size: 12)).foregroundColor(Theme.dim)
                }
                Spacer()
            }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        } else {
            let h = SpecEngine.health(c)
            let lvl = h.out > 0 ? 2 : (h.watch > 0 ? 1 : 0)
            let col = levelColor(lvl)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    IconBadge(icon: lvl == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill", color: col, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(healthTitle(h)).font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                        Text(contextLabel(c).loc + " · " + Lf("%@ readings checked", "\(h.total)")).font(.system(size: 12)).foregroundColor(Theme.dim)
                    }
                    Spacer()
                }
                if h.total > 0 {
                    GeometryReader { g in
                        HStack(spacing: 0) {
                            Rectangle().fill(Theme.good).frame(width: g.size.width * CGFloat(h.ok) / CGFloat(h.total))
                            Rectangle().fill(Theme.warn).frame(width: g.size.width * CGFloat(h.watch) / CGFloat(h.total))
                            Rectangle().fill(Theme.bad).frame(width: g.size.width * CGFloat(h.out) / CGFloat(h.total))
                        }
                    }.frame(height: 5).clipShape(Capsule())
                }
            }
            .padding(14).background(Theme.card)
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(col.opacity(0.6), lineWidth: 2))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onTapGesture { if h.out + h.watch > 0 { cat = "Issues" } }
        }
    }

    // Layout part: suggestionsView
    @ViewBuilder func suggestionsView(_ c: SpecCtx) -> some View {
        if obd.connected && !c.v.isEmpty {
            let sg = SpecEngine.suggestions(c, obd)
            if sg.isEmpty {
                sugCard("checkmark.circle.fill", Theme.good, "Nothing to fix", "Every reading is inside its normal range for what the car is doing.", nil)
            } else {
                ForEach(Array(sg.prefix(5))) { s in
                    let ent = s.pids.compactMap { p in allEntries().first { $0.specPid == p } }.first
                    sugCard(s.sev >= 2 ? "exclamationmark.triangle.fill" : "info.circle.fill", levelColor(s.sev >= 2 ? 2 : 1), s.title, s.why + "\nWhat to do: " + s.fix, ent)
                }
            }
        } else {
            Text("Suggestions appear once the engine is running.").font(.system(size: 12)).foregroundColor(Theme.dim)
        }
    }

    // Layout part: sugCard
    func sugCard(_ icon: String, _ col: Color, _ title: String, _ body: String, _ e: LiveEntry?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            IconBadge(icon: icon, color: col, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(title.loc).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                Text(body.loc).font(.system(size: 12)).foregroundColor(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture { if let e = e { info = e } }
    }

    // Layout part: catBar
    func catBar(_ c: SpecCtx) -> some View {
        let n = c.v.isEmpty ? 0 : SpecEngine.findings(c).count
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(cats, id: \.self) { cn in
                    let on = cn == cat
                    let col: Color = cn == "Issues" && n > 0 ? Theme.bad : Theme.acc
                    Text(cn == "Issues" && n > 0 ? Lf("Issues %@", "\(n)") : cn.loc).font(.system(size: 13, weight: on ? .bold : .regular))
                        .foregroundColor(on ? .white : Theme.dim).padding(.horizontal, 14).padding(.vertical, 8)
                        .background(on ? col : Theme.card).clipShape(Capsule())
                        .onTapGesture { cat = cn }
                }
                Text(sortIssues ? "Sort: issues first" : "Sort: default").font(.system(size: 12)).foregroundColor(Theme.dim)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .overlay(Capsule().stroke(Color.white.opacity(0.15), lineWidth: 1))
                    .onTapGesture { sortIssues.toggle() }
            }
        }
    }

    // Layout part: readings
    @ViewBuilder func readings(_ list: [LiveEntry], _ c: SpecCtx) -> some View {
        if list.isEmpty {
            Text(emptyText()).font(.system(size: 13)).foregroundColor(Theme.dim).padding(.vertical, 8)
        } else if cat == "All" {
            let pn = pins
            let pinned = list.filter { pn.contains($0.key) }
            if !pinned.isEmpty { group("Pinned", pinned, c) }
            ForEach(groups, id: \.self) { g in
                let l = list.filter { $0.cat == g && !pn.contains($0.key) }
                if !l.isEmpty { group(g, l, c) }
            }
        } else {
            LazyVGrid(columns: gridCols, spacing: style == "list" || style == "words" ? 6 : 10) { ForEach(list) { e in anyCell(e, c) } }
        }
    }

    // Layout part: group
    func group(_ name: String, _ l: [LiveEntry], _ c: SpecCtx) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: catIcon(name)).font(.system(size: 14)).foregroundColor(catColor(name))
                Text(name + "  ·  \(l.count)").font(.system(size: 13, weight: .bold)).foregroundColor(Theme.dim)
                Spacer()
                Circle().fill(levelColor(groupLevel(l, c))).frame(width: 10, height: 10)
            }.padding(.top, 8)
            LazyVGrid(columns: gridCols, spacing: style == "list" || style == "words" ? 6 : 10) { ForEach(l) { e in anyCell(e, c) } }
        }
    }

    // Layout part: border
    func border(_ e: LiveEntry, _ s: LStatus?) -> Color {
        if e.key == pid1 { return Theme.cyan }
        if e.key == pid2 { return Theme.pink }
        if let s = s, s.level >= 1, s.label != "Warming up" { return levelColor(s.level).opacity(0.8) }
        return .clear
    }

    // Layout part: cell
    func cell(_ e: LiveEntry, _ c: SpecCtx) -> some View {
        let s = st(e, c)
        let data = series(e)
        let tr = trend(data)
        let spec: LSpec? = e.specPid.flatMap { SpecEngine.specFor($0, c) }
        let bad = s != nil && s!.level >= 1 && s!.label != "Warming up"
        let selected = e.key == pid1 || e.key == pid2
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(e.name.loc).font(.system(size: 11.5)).foregroundColor(Theme.dim).lineLimit(1)
                Spacer(minLength: 2)
                if pins.contains(e.key) { Text("★").font(.system(size: 12, weight: .bold)).foregroundColor(Theme.warn) }
                Image(systemName: "info.circle").font(.system(size: 14)).foregroundColor(Theme.dim).onTapGesture { info = e }
            }
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(text(e)).font(.system(size: 21, weight: .bold)).foregroundColor(bad ? levelColor(s!.level) : .white).lineLimit(1).minimumScaleFactor(0.5)
                Text(unitLabel(e)).font(.system(size: 11.5)).foregroundColor(Theme.dim)
                Spacer(minLength: 0)
                Text(tr.0.loc).font(.system(size: 14, weight: .bold)).foregroundColor(tr.1)
            }
            if let sp = spec { LSpecBar(spec: sp, value: raw(e), level: s?.level ?? 0).padding(.top, 2) }
            if let s = s { Text(s.label.loc).font(.system(size: 10.5, weight: .bold)).foregroundColor(s.label == "Warming up" ? Theme.cyan : levelColor(s.level)) }
            SparkLine(data: data, color: catColor(e.cat)).padding(.top, 2)
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
        .background(selected ? Color.white.opacity(0.07) : Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(border(e, s), lineWidth: 2))
        .onTapGesture { pid1 = e.key; if pid2 == e.key { pid2 = nil } }
        .onLongPressGesture { info = e }
    }

    /// "View: Cards · Dials · List · Tiles · Words": the same readings drawn in a different way.
    var styleBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("View".loc).font(.system(size: 12)).foregroundColor(Theme.dim).padding(.trailing, 4)
                ForEach(Self.styles, id: \.0) { k, label in
                    let on = style == k
                    Text(label.loc).font(.system(size: 12.5, weight: on ? .bold : .regular)).foregroundColor(on ? .white : Theme.dim)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(on ? Theme.violet : Theme.card).clipShape(Capsule())
                        .onTapGesture { style = k }
                }
            }
        }
    }

    /// Picks the drawing for the chosen style; tap = graph it, long-press = info sheet in every style.
    @ViewBuilder func anyCell(_ e: LiveEntry, _ c: SpecCtx) -> some View {
        switch style {
        case "dials": dialCell(e, c)
        case "list": listRow(e, c)
        case "tiles": tileCell(e, c)
        case "words": wordsRow(e, c)
        default: cell(e, c)
        }
    }

    /// The frame every style shares: background (optionally tinted), selection or out-of-range border, tap and long-press.
    func chrome<V: View>(_ v: V, _ e: LiveEntry, _ s: LStatus?, radius: CGFloat = 16, tint: Color? = nil) -> some View {
        let selected = e.key == pid1 || e.key == pid2
        return v
            .background(tint ?? Color.clear)
            .background(selected ? Color.white.opacity(0.07) : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(border(e, s), lineWidth: 2))
            .onTapGesture { pid1 = e.key; if pid2 == e.key { pid2 = nil } }
            .onLongPressGesture { info = e }
    }

    /// Name, pin star, optional trend arrow and the info button.
    func headRow(_ e: LiveEntry, _ tr: (String, Color)? = nil, size: CGFloat = 11.5) -> some View {
        HStack(spacing: 4) {
            Text(e.name.loc).font(.system(size: size)).foregroundColor(Theme.dim).lineLimit(1)
            Spacer(minLength: 2)
            if pins.contains(e.key) { Text("★").font(.system(size: 12, weight: .bold)).foregroundColor(Theme.warn) }
            if let t = tr { Text(t.0.loc).font(.system(size: 13, weight: .bold)).foregroundColor(t.1) }
            Image(systemName: "info.circle").font(.system(size: 14)).foregroundColor(Theme.dim).onTapGesture { info = e }
        }
    }

    // Layout part: statusColor
    func statusColor(_ s: LStatus?) -> Color {
        guard let s = s else { return Theme.dim }
        return s.label == "Warming up" ? Theme.cyan : levelColor(s.level)
    }

    /// Dials: a half-circle gauge in the reading's own zones, value inside the ring.
    func dialCell(_ e: LiveEntry, _ c: SpecCtx) -> some View {
        let s = st(e, c)
        let data = series(e)
        let spec: LSpec? = e.specPid.flatMap { SpecEngine.specFor($0, c) }
        return chrome(VStack(spacing: 2) {
            headRow(e, trend(data))
            DialGauge(spec: spec, value: raw(e), level: s?.level ?? 0, data: data, accent: catColor(e.cat),
                      text: text(e), unit: unitLabel(e), valueColor: isBad(s) ? levelColor(s!.level) : .white)
            if let s = s { Text(s.label.loc).font(.system(size: 10.5, weight: .bold)).foregroundColor(statusColor(s)) }
        }.padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 8), e, s)
    }

    /// List: one compact line per reading (status dot, name, range bar, value).
    func listRow(_ e: LiveEntry, _ c: SpecCtx) -> some View {
        let s = st(e, c)
        let tr = trend(series(e))
        let spec: LSpec? = e.specPid.flatMap { SpecEngine.specFor($0, c) }
        return chrome(HStack(spacing: 8) {
            Circle().fill(s == nil ? Theme.dim.opacity(0.5) : statusColor(s)).frame(width: 9, height: 9)
            Text(e.name.loc).font(.system(size: 13)).foregroundColor(.white).lineLimit(1)
            if pins.contains(e.key) { Text("★").font(.system(size: 12, weight: .bold)).foregroundColor(Theme.warn) }
            Spacer(minLength: 4)
            if let sp = spec { LSpecBar(spec: sp, value: raw(e), level: s?.level ?? 0).frame(width: 66) }
            HStack(alignment: .lastTextBaseline, spacing: 3) {
                Text(text(e)).font(.system(size: 15, weight: .bold)).foregroundColor(isBad(s) ? levelColor(s!.level) : .white).lineLimit(1).minimumScaleFactor(0.5)
                Text(unitLabel(e)).font(.system(size: 10.5)).foregroundColor(Theme.dim).lineLimit(1)
            }.frame(minWidth: 76, alignment: .trailing).layoutPriority(1)       // one box of a minimum width, so the range bars of all rows line up
            Text(tr.0 == "▬" ? "" : tr.0.loc).font(.system(size: 13, weight: .bold)).foregroundColor(tr.1).frame(width: 14)   // a short row only shows rising or falling
            Image(systemName: "info.circle").font(.system(size: 14)).foregroundColor(Theme.dim).onTapGesture { info = e }
        }.padding(.horizontal, 12).padding(.vertical, 9), e, s, radius: 12)
    }

    /// Tiles: a colour-coded board (green fine, amber watch, red out of range) for a quick look at many readings.
    func tileCell(_ e: LiveEntry, _ c: SpecCtx) -> some View {
        let s = st(e, c)
        let tint: Color? = {
            guard let s = s else { return nil }
            if s.label == "Warming up" { return Theme.cyan.opacity(0.20) }
            return levelColor(s.level).opacity(s.level == 0 ? 0.17 : (s.level == 1 ? 0.32 : 0.42))
        }()
        return chrome(VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 3) {
                Text(e.name.loc).font(.system(size: 10.5)).foregroundColor(Theme.dim).lineLimit(1)
                Spacer(minLength: 2)
                if pins.contains(e.key) { Text("★").font(.system(size: 11, weight: .bold)).foregroundColor(Theme.warn) }
            }
            HStack(alignment: .lastTextBaseline, spacing: 3) {
                Text(text(e)).font(.system(size: 17, weight: .bold)).foregroundColor(isBad(s) ? levelColor(s!.level) : .white).lineLimit(1).minimumScaleFactor(0.45)
                Text(unitLabel(e)).font(.system(size: 10)).foregroundColor(Theme.dim).lineLimit(1)
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 66, alignment: .topLeading), e, s, radius: 14, tint: tint)
    }

    /// Words: the value, a plain-language verdict and the usual range, e.g. "92 °C · normal".
    func wordsRow(_ e: LiveEntry, _ c: SpecCtx) -> some View {
        let s = st(e, c)
        let spec: LSpec? = e.specPid.flatMap { SpecEngine.specFor($0, c) }
        let v = verdict(s)
        return chrome(VStack(alignment: .leading, spacing: 3) {
            headRow(e)
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text((text(e) + " " + unitLabel(e)).trimmingCharacters(in: .whitespaces)).font(.system(size: 17, weight: .bold))
                    .foregroundColor(isBad(s) ? levelColor(s!.level) : .white).lineLimit(1).minimumScaleFactor(0.6)
                if !v.isEmpty { Text("· " + v.loc).font(.system(size: 13, weight: .bold)).foregroundColor(statusColor(s)).lineLimit(1) }
            }
            if let sp = spec, let p = e.specPid { Text(Lf("Usual: %@", SpecEngine.rangeText(p, sp))).font(.system(size: 11.5)).foregroundColor(Theme.dim) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 10), e, s)
    }

    // Layout part: chart
    func chart(_ d: [Double], _ c: Color, _ h: CGFloat) -> some View {
        Chart(Array(d.enumerated()), id: \.offset) { i, v in
            LineMark(x: .value("t", i), y: .value("v", v)).foregroundStyle(c).interpolationMethod(.monotone)
            AreaMark(x: .value("t", i), y: .value("v", v)).foregroundStyle(c.opacity(0.15)).interpolationMethod(.monotone)
        }.chartXAxis(.hidden).frame(height: h)
    }

    // Layout part: graphs
    @ViewBuilder var graphs: some View {
        if let e1 = entry(pid1) {
            let d1 = series(e1)
            if !d1.isEmpty {
                HStack(spacing: 8) {
                    StatTile(icon: "arrow.down", label: "Min", value: String(format: "%.1f", d1.min() ?? 0), color: Theme.cyan)
                    StatTile(icon: "gauge.medium", label: "Avg", value: String(format: "%.1f", d1.reduce(0, +) / Double(d1.count)), color: Theme.acc)
                    StatTile(icon: "bolt.fill", label: "Max", value: String(format: "%.1f", d1.max() ?? 0), color: Theme.orange)
                    StatTile(icon: "waveform.path.ecg", label: "σ", value: String(format: "%.1f", sd(d1)), color: Theme.violet)
                }
            }
            graphCard(e1, d1, Color(red: 0.31, green: 0.76, blue: 0.97), 150)
        }
        if let k = pid2, let e2 = entry(k) {
            graphCard(e2, series(e2), Color(red: 1, green: 0.5, blue: 0.67), 120)
        }
    }

    // Layout part: graphCard
    func graphCard(_ e: LiveEntry, _ d: [Double], _ c: Color, _ h: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(e.name.loc).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                Spacer()
                if let l = d.last { Text(String(format: "%.2f ", l) + unitLabel(e)).font(.system(size: 12)).foregroundColor(Theme.dim) }
            }
            if d.count > 1 { chart(d, c, h) } else { Text("Waiting for data…").font(.system(size: 13)).foregroundColor(Theme.dim).frame(height: 60) }
        }.padding(12).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // Layout part: insightsView
    @ViewBuilder var insightsView: some View {
        let ins = insights()
        if ins.isEmpty { Text("No extra analysis yet.").font(.system(size: 12)).foregroundColor(Theme.dim) }
        ForEach(ins) { i in sugCard(i.icon, levelColor(i.status), i.title, i.body, nil) }
    }

    // Layout part: eventLog
    @ViewBuilder var eventLog: some View {
        let evs = Array(SpecEngine.events.suffix(15).reversed())
        if evs.isEmpty { Text("Nothing outside the range this drive.").font(.system(size: 12)).foregroundColor(Theme.dim) }
        ForEach(evs) { ev in
            Text(ev.t.text("HH:mm:ss") + "  " + ev.name + ": " + ev.text).font(.system(size: 12)).foregroundColor(ev.level >= 2 ? Theme.bad : Theme.warn).padding(.vertical, 2)
        }
    }

    // Layout part: wideBtn
    func wideBtn(_ t: String, _ c: Color) -> some View {
        Text(t.loc).font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 12).background(c).foregroundColor(.white).clipShape(RoundedRectangle(cornerRadius: 12))
    }

    // Layout part: recordButtons
    var recordButtons: some View {
        VStack(spacing: 8) {
            Button { toggleRecord() } label: { wideBtn(SpecEngine.recording ? Lf("Stop & save (%@ s)", "\(SpecEngine.recordingSeconds())") : "Record session".loc, Theme.bad) }
            HStack(spacing: 8) {
                Button { snapshot() } label: { wideBtn("Snapshot CSV", Theme.card) }
                Button { report() } label: { wideBtn("Report PDF", Theme.card) }
            }
            Button { SpecEngine.resetBaseline(); msg = "Your car's norms will be learned again" } label: { wideBtn("Reset learned norms", Theme.card) }
        }
    }

    // Layout part: infoSheet
    func infoSheet(_ e: LiveEntry) -> some View {
        let c = SpecEngine.ctx(obd)
        let s = st(e, c)
        let sp = e.specPid
        let spec: LSpec? = sp.flatMap { SpecEngine.specFor($0, c) }
        let inf: LInfo? = sp.flatMap { SpecEngine.infoFor($0) }
        let data = series(e)
        let pinned = pins.contains(e.key)
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(e.name.loc).font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                    Spacer()
                    if let s = s { Pill(text: s.label, color: levelColor(s.level)) }
                }
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    Text(text(e)).font(.system(size: 32, weight: .bold)).foregroundColor(.white)
                    Text(unitLabel(e)).font(.system(size: 14)).foregroundColor(Theme.dim)
                }
                if let spec = spec, let p = sp {
                    LSpecBar(spec: spec, value: raw(e), level: s?.level ?? 0, tall: true)
                    Text("Normal range: " + SpecEngine.rangeText(p, spec)).font(.system(size: 12.5)).foregroundColor(Color(white: 0.85))
                } else if sp != nil {
                    Text("No fixed range applies in the current situation (for example the engine is off or not warm).").font(.system(size: 12)).foregroundColor(Theme.dim)
                } else {
                    Text("No specification for this signal.").font(.system(size: 12)).foregroundColor(Theme.dim)
                }
                driveStats(e, data)
                if data.count >= 3 { chart(data, catColor(e.cat), 110) }
                if let p = e.pid, SpecEngine.learnable(p) {
                    Text("YOUR CAR").font(.system(size: 11)).foregroundColor(Theme.dim).padding(.top, 8)
                    Text(baseText(p, c)).font(.system(size: 12.5)).foregroundColor(Color(white: 0.85))
                }
                Text("WHAT IS THIS?").font(.system(size: 11)).foregroundColor(Theme.dim).padding(.top, 8)
                if let i = inf {
                    Text(i.what.loc).font(.system(size: 12.5)).foregroundColor(Color(white: 0.85))
                    if !i.low.isEmpty { Text("Low: " + i.low).font(.system(size: 12.5)).foregroundColor(Color(white: 0.85)) }
                    if !i.high.isEmpty { Text("High: " + i.high).font(.system(size: 12.5)).foregroundColor(Color(white: 0.85)) }
                    if !i.check.isEmpty { Text("What to check: " + i.check).font(.system(size: 12.5)).foregroundColor(Theme.violet) }
                } else {
                    Text(e.pid != nil ? "Standard OBD-II reading reported by the engine computer." : "Value calculated by the app from other readings.").font(.system(size: 12.5)).foregroundColor(Color(white: 0.85))
                }
                Text(sourceLine(e)).font(.system(size: 11)).foregroundColor(Theme.dim).padding(.top, 6)
                HStack(spacing: 8) {
                    Button { setPin(e.key, !pinned); info = nil } label: { wideBtn(pinned ? "Unpin" : "Pin", Theme.card) }
                    Button { pid1 = e.key; if pid2 == e.key { pid2 = nil }; info = nil } label: { wideBtn("Graph", Theme.card) }
                    Button { pid2 = e.key; info = nil } label: { wideBtn("Compare", Theme.card) }
                }.padding(.top, 8)
            }.padding(18)
        }
        .background(Theme.bg.ignoresSafeArea())
        .presentationDetents([.medium, .large])
    }

    // Layout part: driveStats
    @ViewBuilder func driveStats(_ e: LiveEntry, _ data: [Double]) -> some View {
        let dec = e.pid.flatMap { Pids.byId[UInt8($0)]?.decimals } ?? 1
        let tri: (Double, Double, Double)? = statTriple(e, data)
        if let t = tri {
            Text("THIS DRIVE").font(.system(size: 11)).foregroundColor(Theme.dim).padding(.top, 8)
            HStack(spacing: 8) {
                StatTile(icon: "arrow.down", label: "Min", value: String(format: "%.\(dec)f", t.0), color: Theme.cyan)
                StatTile(icon: "gauge.medium", label: "Average", value: String(format: "%.\(dec)f", t.1), color: Theme.acc)
                StatTile(icon: "bolt.fill", label: "Max", value: String(format: "%.\(dec)f", t.2), color: Theme.orange)
            }
        }
    }

}
