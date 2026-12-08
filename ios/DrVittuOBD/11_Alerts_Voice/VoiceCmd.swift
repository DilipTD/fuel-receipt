// ═══════════════════════════════════════════════════════════
// FILE: VoiceCmd.swift
// WHAT: Hands-free voice commands ("Hi Vittu") with speech recognition.
// DEBUG: Needs microphone and speech permission; the wake word match is in VoiceCmd.
// ═══════════════════════════════════════════════════════════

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
    /// True while a microphone session really runs (hands-free listening or a voice command): spoken alerts must then leave the audio session as it is.
    var micInUse: Bool { engine.isRunning || wakeEngine.isRunning }
    private var wakeTimer: Timer?
    private var awaiting = false
    private var awaitBase = ""
    static let wakeWords = ["hi vittu", "hey vittu", "hi vitu", "hey vitu", "hi vitta", "high vittu", "hi with you", "hi bittu", "hey bittu"]
    /// Words the recogniser should expect, so "Hi Vittu" and the commands are heard correctly.
    static var hints: [String] { ["Hi Vittu", "Hey Vittu", "Vittu", "speed report", "report pothole", "speed breaker"] + words.map { $0.1 } }

    /// Finds the wake phrase in a transcript, also when the recogniser spells "Vittu" differently
    /// (vitu, vitthu, vito, bittu, with you, video…). Returns what was said after it.
    static func afterWake(_ t: String) -> String? {
        if let w = wakeWords.first(where: { t.contains($0) }), let r = t.range(of: w, options: .backwards) {
            return String(t[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let toks = t.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        let greet: Set<String> = ["hi", "hey", "high", "hai", "hay", "a", "hello", "ok", "okay"]
        for i in stride(from: toks.count - 1, through: 0, by: -1) {
            let w = toks[i]
            let looks = (w.hasPrefix("vit") || w.hasPrefix("vid") || w.hasPrefix("bit") || w.hasPrefix("wit") || w.hasPrefix("vet")) && w.count <= 7
            let prevGreet = i > 0 && greet.contains(toks[i - 1])
            if looks && (prevGreet || w.hasPrefix("vit")) {
                if w == "with", i + 1 < toks.count, toks[i + 1] == "you" { return toks.dropFirst(i + 2).joined(separator: " ") }
                return toks.dropFirst(i + 1).joined(separator: " ")
            }
            if w == "with", i + 1 < toks.count, toks[i + 1] == "you", prevGreet { return toks.dropFirst(i + 2).joined(separator: " ") }
        }
        return nil
    }

    /// Hands-free is on unless you switch it off in Settings.
    static var handsFree: Bool { UserDefaults.standard.object(forKey: "wakeWord") as? Bool ?? true }

    func startWake() {
        guard VoiceCmd.handsFree, !wakeOn else { return }
        SFSpeechRecognizer.requestAuthorization { st in
            Task { @MainActor in
                guard st == .authorized else { return }
                AVAudioApplication.requestRecordPermission { ok in Task { @MainActor in if ok { self.wakeOn = true; self.wakeRound() } } }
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
            // mode .default, not .measurement: measurement mode switches off the speaker's output processing, which makes spoken alerts very quiet
            try s.setCategory(.playAndRecord, mode: .default, options: [.duckOthers, .defaultToSpeaker, .mixWithOthers])
            try s.setActive(true)
            let r = SFSpeechAudioBufferRecognitionRequest(); r.shouldReportPartialResults = true
            r.contextualStrings = VoiceCmd.hints
            r.taskHint = .confirmation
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
        if wakeOn { DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.wakeRound() } }
    }

    private func onWakeText(_ t: String, final: Bool) {
        // "Hi Vittu" alone: say "Yes", then the next words are the command
        if awaiting, VoiceCmd.afterWake(t) == nil || (VoiceCmd.afterWake(t) ?? "").isEmpty {
            let cmd = t.replacingOccurrences(of: awaitBase, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if final || cmd.count > 6 && !cmd.isEmpty { awaiting = false; restartWake(); heard = cmd; done(handle(cmd)); return }
        }
        guard let rest = VoiceCmd.afterWake(t) else { return }
        if rest.split(separator: " ").count >= 1 && (final || rest.count > 6) {
            restartWake()
            heard = rest; done(handle(rest))
        } else if !awaiting && rest.isEmpty {
            awaiting = true
            awaitBase = t
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            reply = "Yes? Say a command"
            RoadAssist.shared.say("Yes", force: true)   // an answer to your voice is always spoken
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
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
                AVAudioApplication.requestRecordPermission { ok in
                    Task { @MainActor in if ok { self.begin() } else { self.done("Allow the microphone in Settings to use voice commands") } }
                }
            }
        }
    }

    private var resumeWake = false

    private func begin() {
        guard let rec = SFSpeechRecognizer(), rec.isAvailable else { done("Speech recognition is not available right now"); return }
        if wakeOn { resumeWake = true; stopWake() }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try s.setActive(true, options: .notifyOthersOnDeactivation)
            let r = SFSpeechAudioBufferRecognitionRequest()
            r.shouldReportPartialResults = true
            r.contextualStrings = VoiceCmd.hints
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
        if !resumeWake { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        done(heard.isEmpty ? "I did not hear a command" : handle(heard))
        if resumeWake { resumeWake = false; DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { VoiceCmd.shared.startWake() } }
    }

    private func done(_ msg: String) {
        reply = msg
        RoadAssist.shared.say(msg, force: true)   // an answer to your voice is always spoken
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
