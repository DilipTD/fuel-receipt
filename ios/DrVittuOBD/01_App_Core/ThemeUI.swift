// ThemeUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in Theme.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in Theme.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI
import UIKit

// MARK: - CardBox: layout

extension CardBox {

    // Layout part: body
    @ViewBuilder var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

}

// MARK: - TileLabel: layout

extension TileLabel {

    // Layout part: body
    @ViewBuilder var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 24, weight: .semibold)).foregroundColor(color)
            Text(LocalizedStringKey(title)).font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
                .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 92)
        .padding(.horizontal, 6)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

}

// MARK: - SectionTitle: layout

extension SectionTitle {

    // Layout part: body
    @ViewBuilder var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundColor(Theme.acc)
            Text(LocalizedStringKey(text)).font(.system(size: 18, weight: .bold)).foregroundColor(.white)
            Spacer()
        }.padding(.top, 8)
    }

}

// MARK: - Pill: layout

extension Pill {

    // Layout part: body
    @ViewBuilder var body: some View {
        Text(text.loc).font(.system(size: 12, weight: .semibold)).foregroundColor(color)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(color.opacity(0.18)).clipShape(Capsule())
    }

}

// MARK: - ArcGauge: layout

extension ArcGauge {

    // Layout part: body
    @ViewBuilder var body: some View {
        let f = max(0, min(1, maxValue > 0 ? value / maxValue : 0))
        ZStack {
            Circle().trim(from: 0.125, to: 0.875).stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 12, lineCap: .round))
                .rotationEffect(.degrees(90))
            Circle().trim(from: 0.125, to: 0.125 + 0.75 * f).stroke(color, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                .rotationEffect(.degrees(90))
                .animation(.easeOut(duration: 0.25), value: f)
            VStack(spacing: 0) {
                Text(String(format: "%.\(decimals)f", value)).font(.system(size: 34, weight: .bold, design: .rounded)).foregroundColor(.white)
                Text(unit.loc).font(.system(size: 12, weight: .medium)).foregroundColor(Theme.dim)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

}

// MARK: - SwipeDelete: layout

extension SwipeDelete {

    // Layout part: body
    @ViewBuilder var body: some View {
        ZStack(alignment: .trailing) {
            if off < -4 {
                Button {
                    withAnimation(.spring()) { off = 0; base = 0 }
                    onDelete()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "trash.fill").font(.system(size: 18, weight: .semibold))
                        Text("Delete").font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundColor(.white).frame(width: 84).frame(maxHeight: .infinity)
                    .background(Theme.bad).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }.buttonStyle(.plain)
            }
            content.offset(x: off)
                .gesture(DragGesture(minimumDistance: 22).onChanged { g in
                    if abs(g.translation.width) > abs(g.translation.height) { off = min(0, max(-120, base + g.translation.width)) }
                }.onEnded { _ in
                    withAnimation(.spring()) { off = off < -46 ? -92 : 0 }
                    base = off < -46 ? -92 : 0
                })
        }
    }

}

// MARK: - FloatingActions: layout

extension FloatingActions {

    // Layout part: body
    @ViewBuilder var body: some View {
        VStack(spacing: 12) {
            Button { withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo("top", anchor: .top) } } label: {
                Image(systemName: "chevron.up").font(.system(size: 18, weight: .bold)).frame(width: 46, height: 46)
                    .background(Theme.card).foregroundColor(.white).clipShape(Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1)).shadow(color: .black.opacity(0.4), radius: 6, y: 3)
            }
            Button(action: add) {
                Image(systemName: "plus").font(.system(size: 24, weight: .bold)).frame(width: 58, height: 58)
                    .background(Theme.acc).foregroundColor(.white).clipShape(Circle()).shadow(color: .black.opacity(0.4), radius: 6, y: 3)
            }
        }.padding(.trailing, 18).padding(.bottom, 18)
    }

}

// MARK: - CollapsingTitle: layout

extension CollapsingTitle {

    // Layout part: body
    @ViewBuilder var body: some View {
        let p = min(1, max(0, (tracker.y - 6) / 40))
        Text(title.loc).font(.system(size: 34, weight: .bold)).foregroundColor(.white)
            .scaleEffect(1 - 0.18 * p, anchor: .leading).opacity(1 - p)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

}

// MARK: - BarTitle: layout

extension BarTitle {

    // Layout part: body
    @ViewBuilder var body: some View {
        Text(title.loc).font(.system(size: 17, weight: .semibold)).foregroundColor(.white)
            .opacity(min(1, max(0, (tracker.y - 24) / 24)))
    }

}

// MARK: - GlassIcon: layout

extension GlassIcon {

    // Layout part: body
    @ViewBuilder var body: some View {
        Image(systemName: icon).font(.system(size: 16, weight: .semibold))
            .foregroundColor(filled ? .white : tint)
            .frame(width: 36, height: 36)
            .background(filled ? AnyShapeStyle(LinearGradient(colors: [Theme.acc, Theme.violet], startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(Color.white.opacity(0.10)))
            .background(.ultraThinMaterial, in: Circle())
            .clipShape(Circle())
            .overlay(Circle().stroke(LinearGradient(colors: [Color.white.opacity(0.6), Color.white.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
            .shadow(color: (filled ? Theme.acc : Color.black).opacity(0.35), radius: 5, y: 2)
    }

}
