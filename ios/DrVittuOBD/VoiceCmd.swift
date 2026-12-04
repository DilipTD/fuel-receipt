import Foundation
import UIKit
import Speech
import AVFoundation

/// Voice commands: "report pothole", "speed breaker", "speed report"… using Apple's speech recogniser (on-device when available).
@MainActor
final class VoiceCmd: ObservableObject {
    static let shared = VoiceCmd()
    @Published var listening = false
    @Published var heard = ""
    @Published var reply = ""

    private let engine = AVAudioEngine()
    private var req: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var stopTimer: Timer?

    static let words: [(String, String, [String])] = [
        ("pothole", "Pothole", ["pothole", "pot hole", "hole"]),
        ("bump", "Speed breaker", ["speed breaker", "breaker", "bump", "hump", "speed bump"]),
        ("curve", "Sharp curve", ["curve", "sharp turn", "bend"]),
        ("camera", "Speed camera", ["camera", "speed camera"]),
        ("school", "School zone", ["school"]),
        ("rail", "Level crossing", ["rail", "railway", "level crossing"]),
        ("accident", "Accident", ["accident", "crash"]),
        ("flood", "Water logging", ["flood", "water", "waterlogging", "waterlogged"]),
        ("work", "Road work", ["road work", "roadwork", "construction", "work"]),
        ("animal", "Animals", ["animal", "cattle", "cow", "dog", "animals"]),
        ("police", "Police check", ["police", "checking", "checkpost"]),
        ("fog", "Fog", ["fog", "mist"]),
        ("narrow", "Narrow road", ["narrow", "bridge"]),
        ("hospital", "Hospital", ["hospital"]),
        ("toll", "Toll plaza", ["toll"]),
    ]

    /// Spoken reply for a recognised phrase (also performs the action).
    func handle(_ text: String) -> String {
        let t = text.lowercased().trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return "I did not hear anything" }
        let askSpeed = ["speed report", "my speed", "how fast", "speed limit", "what is the speed", "what's the speed", "report speed", "current speed", "limit"].contains { t.contains($0) } || t == "speed"
        let kind = VoiceCmd.words.first { $0.2.contains { t.contains($0) } }
        let wantsReport = ["report", "mark", "there is", "there's", "save", "hazard"].contains { t.contains($0) }
        let road = RoadAssist.shared
        if let k = kind, wantsReport || !askSpeed {
            guard road.hasFix else { return "No GPS position yet, cannot save the \(k.1.lowercased())" }
            road.report(k.0, k.1); return "\(k.1) saved here"
        }
        if askSpeed {
            let sp = Int(Units.speed(road.speed).rounded())
            if let l = road.effectiveLimit {
                let over = road.speed > Double(l) + 5
                return "Speed \(sp). Limit \(Int(Units.speed(Double(l)).rounded()))" + (over ? ". You are over the limit" : "")
            }
            return "Speed \(sp). No limit known here"
        }
        if t.contains("hazard") { return "Say the hazard, for example pothole or speed breaker" }
        return "I did not understand: \(text)"
    }

    func toggle() { listening ? finish() : start() }

    // MARK: hands-free "Hi Vittu" (only while Drive mode / Drive vision is on screen)
    @Published var wakeOn = false
    private var wakeTask: SFSpeechRecognitionTask?
    private var wakeReq: SFSpeechAudioBufferRecognitionRequest?
    private let wakeEngine = AVAudioEngine()
    private var wakeTimer: Timer?
    private var awaiting = false
    static let wakeWords = ["hi vittu", "hey vittu", "hi vitu", "hey vitu", "hi vitta", "high vittu", "hi with you", "hi bittu", "hey bittu"]

    func startWake() {
        guard UserDefaults.standard.bool(forKey: "wakeWord"), !wakeOn else { return }
        SFSpeechRecognizer.requestAuthorization { st in
            Task { @MainActor in
                guard st == .authorized else { return }
                AVAudioSession.sharedInstance().requestRecordPermission { ok in Task { @MainActor in if ok { self.wakeOn = true; self.wakeRound() } } }
            }
        }
    }

    func stopWake() {
        wakeOn = false; wakeTimer?.invalidate()
        wakeEngine.stop(); wakeEngine.inputNode.removeTap(onBus: 0)
        wakeReq?.endAudio(); wakeTask?.cancel(); wakeReq = nil; wakeTask = nil
    }

    private func wakeRound() {
        guard wakeOn, !listening, let rec = SFSpeechRecognizer(), rec.isAvailable else { return }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker, .mixWithOthers])
            try s.setActive(true)
            let r = SFSpeechAudioBufferRecognitionRequest(); r.shouldReportPartialResults = true
            if rec.supportsOnDeviceRecognition { r.requiresOnDeviceRecognition = true }
            wakeReq = r
            let input = wakeEngine.inputNode
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { [weak r] b, _ in r?.append(b) }
            wakeEngine.prepare(); try wakeEngine.start()
            wakeTask = rec.recognitionTask(with: r) { [weak self] res, err in
                Task { @MainActor in
                    guard let self, self.wakeOn else { return }
                    if let t = res?.bestTranscription.formattedString.lowercased() { self.onWakeText(t, final: res?.isFinal ?? false) }
                    if err != nil { self.restartWake() }
                }
            }
            wakeTimer?.invalidate()
            wakeTimer = Timer.scheduledTimer(withTimeInterval: 50, repeats: false) { _ in Task { @MainActor in VoiceCmd.shared.restartWake() } }
        } catch { wakeOn = false }
    }

    private func restartWake() {
        wakeEngine.stop(); wakeEngine.inputNode.removeTap(onBus: 0)
        wakeReq?.endAudio(); wakeTask?.cancel(); wakeReq = nil; wakeTask = nil
        if wakeOn { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.wakeRound() } }
    }

    private func onWakeText(_ t: String, final: Bool) {
        guard let w = VoiceCmd.wakeWords.first(where: { t.contains($0) }), let r = t.range(of: w, options: .backwards) else { return }
        let rest = String(t[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if rest.split(separator: " ").count >= 1 && (final || rest.count > 6) {
            restartWake()
            heard = rest; done(handle(rest))
        } else if !awaiting {
            awaiting = true
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                guard let self else { return }
                self.awaiting = false
            }
        }
    }

    func start() {
        guard !listening else { return }
        SFSpeechRecognizer.requestAuthorization { st in
            Task { @MainActor in
                guard st == .authorized else { self.done("Allow speech recognition in Settings to use voice commands"); return }
                AVAudioSession.sharedInstance().requestRecordPermission { ok in
                    Task { @MainActor in if ok { self.begin() } else { self.done("Allow the microphone in Settings to use voice commands") } }
                }
            }
        }
    }

    private func begin() {
        guard let rec = SFSpeechRecognizer(), rec.isAvailable else { done("Speech recognition is not available right now"); return }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try s.setActive(true, options: .notifyOthersOnDeactivation)
            let r = SFSpeechAudioBufferRecognitionRequest()
            r.shouldReportPartialResults = true
            if rec.supportsOnDeviceRecognition { r.requiresOnDeviceRecognition = true }
            req = r
            let input = engine.inputNode
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { [weak r] b, _ in r?.append(b) }
            engine.prepare(); try engine.start()
            heard = ""; reply = "Listening… say “report pothole” or “speed report”"; listening = true
            task = rec.recognitionTask(with: r) { [weak self] res, err in
                Task { @MainActor in
                    guard let self else { return }
                    if let res { self.heard = res.bestTranscription.formattedString; if res.isFinal { self.finish() } }
                    else if err != nil, self.listening { self.finish() }
                }
            }
            stopTimer?.invalidate()
            stopTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { _ in Task { @MainActor in VoiceCmd.shared.finish() } }
        } catch { done("Voice command failed: \(error.localizedDescription)") }
    }

    func finish() {
        guard listening else { return }
        listening = false
        stopTimer?.invalidate()
        engine.stop(); engine.inputNode.removeTap(onBus: 0)
        req?.endAudio(); task?.cancel(); req = nil; task = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        done(heard.isEmpty ? "I did not hear a command" : handle(heard))
    }

    private func done(_ msg: String) {
        reply = msg
        RoadAssist.shared.say(msg)
    }
}

import SwiftUI

/// Microphone button with the last heard phrase and reply.
struct VoiceButton: View {
    @ObservedObject private var v = VoiceCmd.shared
    var compact = false
    var body: some View {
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
