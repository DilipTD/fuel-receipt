// TripListUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in TripList.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in TripList.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import CoreLocation
import UniformTypeIdentifiers

// MARK: - TripFilterSheet: layout

extension TripFilterSheet {

    // Layout part: body
    @ViewBuilder var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    head("Sort By", "arrow.up.arrow.down")
                    VStack(spacing: 0) {
                        ForEach(TripSort.allCases) { s in
                            Button { q.sort = s } label: {
                                HStack { Image(systemName: s.icon).foregroundColor(Theme.acc).frame(width: 26); Text(s.title.loc).foregroundColor(Theme.acc); Spacer(); if q.sort == s { Image(systemName: "checkmark").foregroundColor(Theme.acc) } }.padding(.vertical, 12).padding(.horizontal, 14)
                            }
                            if s != TripSort.allCases.last { Divider().background(Color.white.opacity(0.08)) }
                        }
                    }.background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    toggleRow("Favorites Only", "star.fill", Theme.acc, $q.favOnly)
                    Text("Show only the trips you starred.".loc).font(.system(size: 11.5)).foregroundColor(Theme.dim).padding(.leading, 6)

                    head("Date Range", "calendar.badge.clock")
                    HStack {
                        Image(systemName: "calendar").foregroundColor(Theme.acc)
                        Text("Period".loc).foregroundColor(.white); Spacer()
                        Menu {
                            ForEach(Array(TripFilter.names.enumerated()), id: \.offset) { i, n in Button { period = i } label: { if i == period { Label(n.loc, systemImage: "checkmark") } else { Text(n.loc) } } }
                        } label: { Text(TripFilter.names[min(period, TripFilter.names.count - 1)].loc + " ⇅").foregroundColor(Theme.acc) }
                    }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    if !tags.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack { Image(systemName: "tag.fill").foregroundColor(Theme.acc); Text("Tags".loc).foregroundColor(.white); Spacer() }
                            FlowTags(all: tags, sel: $q.tags)
                        }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }

                    rangeRow("Distance", "road.lanes", Units.distLabel, $q.dist, 100)
                    rangeRow("Max Speed", "speedometer", Units.speedLabel, $q.maxSpd, 200)
                    rangeRow("Duration", "clock", "min", $q.dur, 180)
                    rangeRow("Elevation Gain", "mountain.2", "m", $q.elev, 500)
                    rangeRow("Max Engine RPM", "gauge.with.dots.needle.67percent", "rpm", $q.rpm, 7000)
                    rangeRow("Max Engine Load", "bolt.fill", "%", $q.load, 100)
                    rangeRow("Max Absolute Load", "bolt.circle.fill", "%", $q.absLoad, 100)
                    rangeRow("Max Throttle", "pedal.accelerator", "%", $q.thr, 100)
                }.padding(16)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("Filter & Sort".loc).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("Reset".loc) { q = TripQuery(); period = 0 }.foregroundColor(Theme.acc) }
                ToolbarItem(placement: .navigationBarTrailing) { Button("Done".loc) { dismiss() }.fontWeight(.bold).foregroundColor(Theme.acc) }
            }
        }
        .presentationDetents([.large])
    }

    // Layout part: head
    func head(_ t: String, _ icon: String) -> some View {
        HStack(spacing: 6) { Image(systemName: icon).foregroundColor(Theme.dim); Text(t.loc).font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.dim) }.padding(.top, 6)
    }

    // Layout part: toggleRow
    func toggleRow(_ t: String, _ icon: String, _ c: Color, _ b: Binding<Bool>) -> some View {
        HStack { Image(systemName: icon).foregroundColor(c).frame(width: 26); Text(t.loc).foregroundColor(.white); Spacer(); Toggle("", isOn: b).labelsHidden().tint(Theme.acc) }
            .padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // Layout part: rangeRow
    func rangeRow(_ t: String, _ icon: String, _ unit: String, _ r: Binding<RangeF>, _ top: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Image(systemName: icon).foregroundColor(Theme.acc).frame(width: 26); Text(t.loc).foregroundColor(.white); Spacer(); Toggle("", isOn: r.on).labelsHidden().tint(Theme.acc) }
            if r.wrappedValue.on {
                HStack(spacing: 10) {
                    num("Min", r.lo); num("Max (0 = any)", r.hi)
                    Text(unit.loc).font(.system(size: 12)).foregroundColor(Theme.dim)
                }
            }
        }.padding(14).background(Theme.card).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // Layout part: num
    func num(_ ph: String, _ v: Binding<Double>) -> some View {
        TextField(ph.loc, value: v, format: .number).keyboardType(.decimalPad).padding(8).background(Color.white.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius: 10)).foregroundColor(.white)
    }

}

// MARK: - FlowTags: layout

extension FlowTags {

    // Layout part: body
    @ViewBuilder var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(all, id: \.self) { t in
                    let on = sel.contains(t)
                    Button { if on { sel.removeAll { $0 == t } } else { sel.append(t) } } label: {
                        Text("#" + t).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 6)
                            .background(on ? Theme.acc : Color.white.opacity(0.1)).foregroundColor(on ? .black : .white).clipShape(Capsule())
                    }
                }
            }
        }
    }

}

// MARK: - FilterChip: layout

extension FilterChip {

    // Layout part: body
    @ViewBuilder var body: some View {
        HStack(spacing: 5) { Image(systemName: icon).font(.system(size: 10)); Text(text.loc).font(.system(size: 11.5, weight: .semibold)) }
            .foregroundColor(Theme.acc).padding(.horizontal, 9).padding(.vertical, 5).background(Theme.acc.opacity(0.15)).clipShape(RoundedRectangle(cornerRadius: 8))
    }

}
