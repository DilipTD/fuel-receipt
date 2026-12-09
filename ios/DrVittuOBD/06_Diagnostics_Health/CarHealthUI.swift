// CarHealthUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in CarHealth.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in CarHealth.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import SwiftUI

// MARK: - CarHealthView: layout

extension CarHealthView {

    // Layout part: body
    @ViewBuilder var body: some View {
        GeometryReader { _ in
            ZStack {
                LinearGradient(colors: [Color(red: 0.05, green: 0.12, blue: 0.16), Color(red: 0.02, green: 0.04, blue: 0.07)], startPoint: .top, endPoint: .bottom)
                TimelineView(.animation(minimumInterval: 0.05)) { tl in
                    Canvas { ctx, size in draw(ctx, size, tl.date.timeIntervalSinceReferenceDate) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color(red: 0.24, green: 0.86, blue: 0.59).opacity(0.35), lineWidth: 1))
        }
        .aspectRatio(1 / 1.55, contentMode: .fit)
    }

}
