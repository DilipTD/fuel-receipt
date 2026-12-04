import SwiftUI
import AVFoundation
import Vision
import UIKit

/// Camera driver-assist: reads speed-limit signs, traffic-light colour and people ahead.
/// WARNINGS ONLY – estimates from one phone camera; the driver stays in control.
final class VisionEngine: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    @Published var running = false
    @Published var error = ""
    @Published var sign: Int?
    @Published var light: String?          // "red", "amber", "green"
    @Published var people: [CGRect] = []   // normalized, top-left origin
    @Published var signBox: CGRect?
    @Published var imageSize = CGSize(width: 1080, height: 1920)
    @Published var fps = 0.0

    private let queue = DispatchQueue(label: "vision", qos: .userInitiated)
    private var busy = false
    private var lastRun = Date.distantPast
    private var candidate: (Int, Int) = (0, 0)   // value, hits
    private var lastLight: String?
    private var lightHits = 0
    private var lastBuffer: CVPixelBuffer?
    private let ctx = CIContext()

    static let allowed: Set<Int> = [5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 60, 70, 80, 90, 100, 110, 120]

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { ok in
            DispatchQueue.main.async {
                guard ok else { self.error = "Allow the camera in Settings to use drive vision"; return }
                self.queue.async { self.configure() }
            }
        }
    }

    func stop() { queue.async { self.session.stopRunning(); DispatchQueue.main.async { self.running = false } } }

    private func configure() {
        if session.inputs.isEmpty {
            session.beginConfiguration()
            session.sessionPreset = .hd1280x720
            guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back), let inp = try? AVCaptureDeviceInput(device: dev), session.canAddInput(inp) else {
                session.commitConfiguration(); DispatchQueue.main.async { self.error = "No camera available" }; return
            }
            session.addInput(inp)
            let out = AVCaptureVideoDataOutput()
            out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            out.alwaysDiscardsLateVideoFrames = true
            out.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(out) { session.addOutput(out) }
            if let c = out.connection(with: .video), c.isVideoOrientationSupported { c.videoOrientation = .portrait }
            session.commitConfiguration()
        }
        session.startRunning()
        DispatchQueue.main.async { self.running = true }
    }

    /// Current frame as a JPEG (for hazard photos).
    func snapshot() -> UIImage? {
        var buf: CVPixelBuffer?
        queue.sync { buf = lastBuffer }
        guard let b = buf, let cg = ctx.createCGImage(CIImage(cvPixelBuffer: b), from: CIImage(cvPixelBuffer: b).extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { return }
        lastBuffer = pb
        let now = Date()
        guard now.timeIntervalSince(lastRun) > 0.35 else { return }
        let dt = now.timeIntervalSince(lastRun); lastRun = now
        analyse(pb, dt)
    }

    private func analyse(_ pb: CVPixelBuffer, _ dt: Double) {
        let W = CVPixelBufferGetWidth(pb), H = CVPixelBufferGetHeight(pb)
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.usesLanguageCorrection = false
        text.minimumTextHeight = 0.02
        text.regionOfInterest = CGRect(x: 0, y: 0.3, width: 1, height: 0.7)   // upper 70 % of the picture
        let human = VNDetectHumanRectanglesRequest()
        let h = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up)
        try? h.perform([text, human])

        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        let row = CVPixelBufferGetBytesPerRow(pb)
        let px = base.assumingMemoryBound(to: UInt8.self)
        func rgb(_ x: Int, _ y: Int) -> (Double, Double, Double) {
            let xx = min(max(x, 0), W - 1), yy = min(max(y, 0), H - 1)
            let o = yy * row + xx * 4
            return (Double(px[o + 2]), Double(px[o + 1]), Double(px[o]))
        }
        func isRed(_ c: (Double, Double, Double)) -> Bool { c.0 > 110 && c.0 > c.1 * 1.6 && c.0 > c.2 * 1.5 }

        // speed-limit sign: a number from the allowed set with a red ring around it
        var found: (Int, CGRect)?
        let allWords = (text.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        if !allWords.isEmpty { DispatchQueue.main.async { SignLib.onWords(allWords) } }
        for obs in text.results ?? [] {
            guard let cand = obs.topCandidates(1).first else { continue }
            let digits = cand.string.filter { $0.isNumber }
            guard digits.count == cand.string.filter({ !$0.isWhitespace }).count, let v = Int(digits), VisionEngine.allowed.contains(v) else { continue }
            let bb = obs.boundingBox
            let cx = bb.midX * Double(W), cy = (1 - bb.midY) * Double(H)
            let r = max(bb.width * Double(W), bb.height * Double(H)) * 0.5
            guard r > 6 else { continue }
            var red = 0, n = 0
            for k in 0..<48 {
                let a = Double(k) / 48 * 2 * .pi
                for f in [1.25, 1.45, 1.65] {
                    n += 1
                    if isRed(rgb(Int(cx + cos(a) * r * f), Int(cy + sin(a) * r * f))) { red += 1 }
                }
            }
            if Double(red) / Double(n) > 0.28 {
                let side = r * 3.4
                found = (v, CGRect(x: (cx - side / 2) / Double(W), y: (cy - side / 2) / Double(H), width: side / Double(W), height: side / Double(H)))
                break
            }
        }
        var newSign: Int?
        if let f = found {
            candidate = candidate.0 == f.0 ? (f.0, candidate.1 + 1) : (f.0, 1)
            if candidate.1 >= 2 { newSign = f.0 }
        }

        // traffic light: small bright saturated blob with a dark surround in the upper 45 %
        let gw = 48, gh = 40
        var best: (String, Double)? = nil
        for gy in 1..<(gh - 1) {
            for gx in 1..<(gw - 1) {
                let x = gx * W / gw, y = gy * Int(Double(H) * 0.45) / gh
                let c = rgb(x, y)
                let mx = max(c.0, c.1, c.2), mn = min(c.0, c.1, c.2)
                guard mx > 200, mx - mn > 90 else { continue }
                var kind: String?
                if c.0 > 200 && c.1 < 110 && c.2 < 110 { kind = "red" }
                else if c.0 > 200 && c.1 > 120 && c.1 < 200 && c.2 < 90 { kind = "amber" }
                else if c.1 > 190 && c.0 < 150 && c.2 > 120 { kind = "green" }
                guard let k = kind else { continue }
                let step = W / gw * 2
                var dark = 0
                for (dx, dy) in [(-step, 0), (step, 0), (0, -step), (0, step), (-step, -step), (step, step)] {
                    let d = rgb(x + dx, y + dy); if max(d.0, d.1, d.2) < 90 { dark += 1 }
                }
                if dark >= 3 { let sc = mx - mn + Double(dark) * 10; if sc > (best?.1 ?? 0) { best = (k, sc) } }
            }
        }
        let lt = best?.0
        if lt == lastLight { lightHits += 1 } else { lastLight = lt; lightHits = 1 }
        let stableLight: String? = lightHits >= 2 ? lt : nil

        let ppl = (human.results ?? []).filter { $0.confidence > 0.5 }.map { o -> CGRect in
            let b = o.boundingBox; return CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
        }
        let size = CGSize(width: W, height: H)
        let hits = lightHits, foundBox = found?.1, gotSign = found != nil
        DispatchQueue.main.async {
            self.imageSize = size
            self.fps = 1 / max(dt, 0.01)
            if let s = newSign { self.sign = s; self.signBox = foundBox; RoadAssist.shared.setSignLimit(s) } else if !gotSign { self.signBox = nil }
            if hits >= 2 || lt == nil { self.light = stableLight }
            self.people = ppl
        }
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    final class V: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var pl: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
    func makeUIView(context: Context) -> V { let v = V(); v.pl.session = session; v.pl.videoGravity = .resizeAspectFill; return v }
    func updateUIView(_ v: V, context: Context) {}
}

struct DriveVisionView: View {
    @StateObject private var eng = VisionEngine()
    @StateObject private var road = RoadAssist.shared
    @EnvironmentObject var rec: Recorder
    @EnvironmentObject var obd: OBDManager
    @Environment(\.dismiss) var dismiss
    @State private var prevLight: String?
    @State private var lastWarn = Date.distantPast
    @State private var note = ""

    private let hazards: [(String, String)] = [("pothole", "Pothole"), ("bump", "Speed breaker"), ("accident", "Accident"), ("work", "Road work"), ("animal", "Animals"), ("flood", "Water logging")]

    var body: some View {
        let speed = obd.speed ?? rec.liveSpeed
        let limit = road.effectiveLimit
        let over = limit.map { speed > Double($0) + 3 } ?? false
        GeometryReader { geo in
            ZStack {
                CameraPreview(session: eng.session).ignoresSafeArea()
                // boxes (aspect-fill mapping)
                ForEach(Array(eng.people.enumerated()), id: \.offset) { _, r in
                    Rectangle().stroke(Theme.warn, lineWidth: 3).frame(width: mapRect(r, geo.size).width, height: mapRect(r, geo.size).height).position(x: mapRect(r, geo.size).midX, y: mapRect(r, geo.size).midY)
                }
                if let b = eng.signBox { Circle().stroke(Theme.bad, lineWidth: 3).frame(width: mapRect(b, geo.size).width, height: mapRect(b, geo.size).height).position(x: mapRect(b, geo.size).midX, y: mapRect(b, geo.size).midY) }

                VStack(spacing: 10) {
                    HStack(alignment: .top) {
                        Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 16, weight: .bold)).frame(width: 40, height: 40).background(.black.opacity(0.6)).clipShape(Circle()) }
                        Spacer()
                        if let l = limit { LimitSign(limit: l, size: 74) }
                    }
                    HStack(spacing: 8) {
                        chip(eng.running ? "Camera on" : "Starting camera…", "camera.fill", Theme.acc)
                        if let l = eng.light { chip(l == "red" ? "Red light" : l == "amber" ? "Amber light" : "Green light", "light.beacon.max.fill", l == "red" ? Theme.bad : l == "amber" ? Theme.warn : Theme.good) }
                        if !eng.people.isEmpty { chip("\(eng.people.count) person\(eng.people.count == 1 ? "" : "s")", "figure.walk", Theme.warn) }
                        Spacer()
                    }
                    if !eng.error.isEmpty { Text(eng.error).font(.system(size: 14, weight: .bold)).padding(10).background(Theme.bad.opacity(0.85)).clipShape(RoundedRectangle(cornerRadius: 10)) }
                    Spacer()
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(String(format: "%.0f", Units.speed(speed))).font(.system(size: 64, weight: .heavy, design: .rounded)).foregroundColor(over ? Theme.bad : .white)
                            Text(speedCaption(limit)).font(.system(size: 12)).foregroundColor(.white.opacity(0.8))
                        }
                        Spacer()
                        VoiceButton(compact: true)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(hazards.enumerated()), id: \.offset) { _, k in
                                Button { saveHazard(k.0, k.1) } label: {
                                    Label(k.1, systemImage: "camera.badge.ellipsis").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 9)
                                        .background(.black.opacity(0.65)).clipShape(Capsule())
                                }
                            }
                        }
                    }
                    if !note.isEmpty { Text(note).font(.system(size: 12)).foregroundColor(.white).padding(6).background(.black.opacity(0.6)).clipShape(RoundedRectangle(cornerRadius: 8)) }
                    Text("Warnings only – estimates from one phone camera. Keep your eyes on the road.").font(.system(size: 10.5)).foregroundColor(.white.opacity(0.75))
                }
                .foregroundColor(.white).padding(16)
            }
        }
        .background(Color.black)
        .navigationBarHidden(true)
        .onAppear { VoiceCmd.shared.startWake(); eng.start(); UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { VoiceCmd.shared.stopWake(); eng.stop(); UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: eng.light) { l in
            if prevLight == "red" && l == "green" && speed < 5 { road.say("Green light, go") }
            if l == "red" && speed > 30 && Date().timeIntervalSince(lastWarn) > 8 { lastWarn = Date(); road.say("Red light ahead") }
            prevLight = l
        }
        .onChange(of: eng.people.count) { n in
            let centre = eng.people.contains { $0.midX > 0.3 && $0.midX < 0.7 && $0.height > 0.25 }
            if n > 0, centre, speed > 15, Date().timeIntervalSince(lastWarn) > 6 { lastWarn = Date(); road.say("Person ahead") }
        }
    }

    private func speedCaption(_ limit: Int?) -> String {
        if eng.sign != nil { return Units.speedLabel + " · sign read by camera" }
        if limit != nil { return Units.speedLabel + " · map limit" }
        return Units.speedLabel
    }

    /// Normalized image rect → view rect for an aspect-fill camera preview.
    private func mapRect(_ r: CGRect, _ size: CGSize) -> CGRect {
        let iw = eng.imageSize.width, ih = eng.imageSize.height
        let s = max(size.width / iw, size.height / ih)
        let ox = (size.width - iw * s) / 2, oy = (size.height - ih * s) / 2
        return CGRect(x: ox + r.minX * iw * s, y: oy + r.minY * ih * s, width: r.width * iw * s, height: r.height * ih * s)
    }

    private func chip(_ t: String, _ icon: String, _ c: Color) -> some View {
        Label(t, systemImage: icon).font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10).padding(.vertical, 6).background(c.opacity(0.85)).clipShape(Capsule())
    }

    private func saveHazard(_ kind: String, _ label: String) {
        guard road.hasFix else { note = "No GPS position yet"; return }
        let name = eng.snapshot().flatMap { Receipts.save($0) }
        road.report(kind, label, photo: name)
        note = "\(label) saved here" + (name != nil ? " with photo" : "")
        road.say("\(label) saved")
    }
}
