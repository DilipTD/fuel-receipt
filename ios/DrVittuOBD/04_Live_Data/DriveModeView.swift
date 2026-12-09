// ═══════════════════════════════════════════════════════════
// FILE: DriveModeView.swift
// WHAT: Full-screen dark driving dashboard (speed, rpm, economy).
// DEBUG: Values come from OBDManager.values; economy text uses Units.econText.
// ═══════════════════════════════════════════════════════════

import SwiftUI

/// Full-screen dark dashboard (same widgets as the Android Drive mode page).
struct DriveModeView: View {
    @EnvironmentObject var obd: OBDManager
    @EnvironmentObject var rec: Recorder
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss

    var scoreText: String { rec.liveScore.map { String($0) } ?? "--" }

}
