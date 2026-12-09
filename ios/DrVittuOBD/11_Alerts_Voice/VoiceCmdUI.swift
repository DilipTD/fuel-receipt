// VoiceCmdUI.swift
//
// SCREEN LAYOUT (graphics) for the pages defined in VoiceCmd.swift.
// Everything in this file is only about how the page LOOKS: stacks, spacing, colours, fonts, icons, text.
// The data and logic (state, button actions, calculations) stay in VoiceCmd.swift – change the look here safely.
// Each section below is one page / view; the helper views it uses are listed under it.

import Foundation
import UIKit
import Speech
import AVFoundation
import SwiftUI

// MARK: - VoiceButton: layout

extension VoiceButton {

    // Layout part: body
    @ViewBuilder var body: some View {
        Button { v.toggle() } label: {
            HStack(spacing: 10) {
                Image(systemName: v.listening ? "waveform" : "mic.fill").font(.system(size: 18, weight: .bold))
                    .frame(width: 40, height: 40).background(v.listening ? Theme.bad : Theme.acc).foregroundColor(.white).clipShape(Circle())
                if !compact {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(v.listening ? (v.heard.isEmpty ? "Listening…" : v.heard) : "Voice command").font(.system(size: 14, weight: .bold)).foregroundColor(.white).lineLimit(1)
                        Text(v.reply.isEmpty ? "“Report pothole”, “speed breaker”, “speed report”" : v.reply).font(.system(size: 12)).foregroundColor(Theme.dim).lineLimit(2)
                    }
                    Spacer()
                }
            }.padding(compact ? 0 : 10).background(compact ? Color.clear : Theme.card).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }.buttonStyle(.plain)
    }

}
