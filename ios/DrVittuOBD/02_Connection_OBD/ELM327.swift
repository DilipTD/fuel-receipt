// ═══════════════════════════════════════════════════════════
// FILE: ELM327.swift
// WHAT: Low level ELM327 commands: sends AT/OBD text and waits for the '>' prompt, returns
//        bytes of a PID.
// DEBUG: Connection fine but no data? print the raw text in ELMLink.send. canProtocol tells
//        whether CAN is used.
// ═══════════════════════════════════════════════════════════

import Foundation

/// Sends AT / OBD commands to an ELM327 and waits for the '>' prompt.
final class ELMLink: @unchecked Sendable {
    let transport: Transport
    private let lock = NSLock()
    private var buffer = ""
    private var waiter: CheckedContinuation<String, Never>?
    private var seq = 0
    var canProtocol = true

    init(_ t: Transport) {
        transport = t
        t.onData = { [weak self] s in self?.incoming(s) }
    }

    private func incoming(_ s: String) {
        lock.lock()
        buffer += s
        var out: CheckedContinuation<String, Never>?
        var text = ""
        if buffer.contains(">"), let w = waiter { out = w; waiter = nil; text = buffer; buffer = "" }
        lock.unlock()
        out?.resume(returning: text)
    }

    func send(_ cmd: String, timeout: Double = 3.0) async -> String {
        await withCheckedContinuation { (cont: CheckedContinuation<String, Never>) in
            lock.lock()
            buffer = ""; waiter = cont; seq += 1
            let my = seq
            lock.unlock()
            transport.write(cmd + "\r")
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self else { return }
                self.lock.lock()
                var out: CheckedContinuation<String, Never>?
                var text = ""
                if self.seq == my, let w = self.waiter { out = w; self.waiter = nil; text = self.buffer; self.buffer = "" }
                self.lock.unlock()
                out?.resume(returning: text)
            }
        }
    }

    func initialise() async -> Bool {
        if Prefs.warmStart { _ = await send("ATWS", timeout: 3) } else { _ = await send("ATZ", timeout: 5) }
        for c in ["ATE0", "ATL0", "ATS0", "ATH0", "ATAT2", "ATSP" + Prefs.protocolCode] { _ = await send(c) }
        let ok = await supported(0x00, timeout: 12) != nil
        let proto = lines(await send("ATDPN")).last ?? ""
        // protocols 6–9 are ISO 15765 CAN ("A" prefix = chosen automatically)
        if let ch = proto.replacingOccurrences(of: "A", with: "").last, let n = Int(String(ch), radix: 16) { canProtocol = (6...9).contains(n) } else { canProtocol = true }
        return ok
    }

    private func lines(_ r: String) -> [String] {
        r.replacingOccurrences(of: ">", with: "")
            .components(separatedBy: CharacterSet(charactersIn: "\r\n"))
            .map { $0.replacingOccurrences(of: " ", with: "").uppercased() }
            .filter { !$0.isEmpty }
    }

    static func bytes(_ hex: String) -> [UInt8] {
        var out: [UInt8] = []
        var i = hex.startIndex
        while i < hex.endIndex {
            guard let j = hex.index(i, offsetBy: 2, limitedBy: hex.endIndex), let b = UInt8(hex[i..<j], radix: 16) else { break }
            out.append(b); i = j
        }
        return out
    }

    /// Data bytes of a mode 01 answer (after "41 <pid>"), or nil when the car does not answer.
    func pid(_ p: UInt8, timeout: Double = 2.5) async -> [UInt8]? {
        let r = await send(String(format: "01%02X", p), timeout: timeout)
        let key = String(format: "41%02X", p)
        for l in lines(r) where l.hasPrefix(key) {
            let b = ELMLink.bytes(String(l.dropFirst(4)))
            if !b.isEmpty { return b }
        }
        return nil
    }

    func supported(_ base: UInt8, timeout: Double = 4) async -> Set<UInt8>? {
        guard let b = await pid(base, timeout: timeout), b.count >= 4 else { return nil }
        var s = Set<UInt8>()
        for k in 0..<32 where b[k / 8] & (0x80 >> UInt8(k % 8)) != 0 { s.insert(base &+ UInt8(k + 1)) }
        return s
    }

    func allSupported() async -> Set<UInt8> {
        var all = Set<UInt8>()
        var base: UInt8 = 0x00
        while let s = await supported(base) {
            all.formUnion(s)
            let next = base &+ 0x20
            if !s.contains(next) || next > 0x60 { break }
            base = next
        }
        return all
    }

    func vin() async -> String {
        let r = await send("0902", timeout: 4)
        var hex = ""
        for l in lines(r) {
            var t = l
            if let c = t.firstIndex(of: ":") { t = String(t[t.index(after: c)...]) }
            if t.hasPrefix("490201") { t = String(t.dropFirst(6)) }
            else if t.count <= 3 && !t.contains(":") && ELMLink.bytes(t).count <= 1 { continue }
            hex += t.filter { $0.isHexDigit }
        }
        let chars = ELMLink.bytes(hex).filter { $0 >= 0x30 && $0 <= 0x5A }.map { Character(UnicodeScalar($0)) }
        let s = String(chars)
        return s.count >= 11 ? String(s.suffix(17)) : ""
    }

    /// Stored fault codes (mode 03 / 07 / 0A). Handles single-frame, multi-frame (ISO-TP "0:" lines) and older protocols.
    func dtcs(mode: String = "03") async -> [String] {
        let r = await send(mode, timeout: 6)
        let head = UInt8((Int(mode, radix: 16) ?? 3) + 0x40)
        var out: [String] = []
        func take(_ b: [UInt8], countByte: Bool) {
            var b = b
            guard let i = b.firstIndex(of: head) else { return }
            b = Array(b[(i + 1)...])
            if countByte && !b.isEmpty { b.removeFirst() }
            var k = 0
            while k + 1 < b.count {
                if b[k] != 0 || b[k + 1] != 0 { out.append(ELMLink.dtcText(b[k], b[k + 1])) }
                k += 2
            }
        }
        var multi: [UInt8] = []
        for l in lines(r) {
            if l.contains("NODATA") || l.contains("SEARCHING") || l.contains("ERROR") || l.contains("?") { continue }
            if let c = l.firstIndex(of: ":") { multi += ELMLink.bytes(String(l[l.index(after: c)...])); continue }
            if l.count == 3, ELMLink.bytes(l).count <= 1 { continue }   // ISO-TP length line
            let b = ELMLink.bytes(l)
            if b.first == head { take(b, countByte: canProtocol) }
        }
        if !multi.isEmpty { take(multi, countByte: true) }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    static func dtcText(_ a: UInt8, _ b: UInt8) -> String {
        let letter = ["P", "C", "B", "U"][Int(a >> 6)]
        return String(format: "%@%d%X%X%X", letter, Int((a >> 4) & 3), Int(a & 0xF), Int(b >> 4), Int(b & 0xF))
    }

    /// Physical request to one module (11-bit CAN). Returns the assembled response bytes of the first answer.
    func request(_ cmd: String, header: String, timeout: Double = 4) async -> [UInt8] {
        _ = await send("ATSH" + header)
        let r = await send(cmd, timeout: timeout)
        _ = await send("ATSH7DF")
        var out: [UInt8] = []
        var multi = false
        for l in lines(r) {
            if l.contains("NODATA") || l.contains("ERROR") || l.contains("?") || l.contains("STOPPED") { continue }
            if let c = l.firstIndex(of: ":") { multi = true; out += ELMLink.bytes(String(l[l.index(after: c)...])); continue }
            if !multi && l.count == 3 { multi = true; continue }      // ISO-TP length line
            if !multi && out.isEmpty { out = ELMLink.bytes(l) }
        }
        return out
    }

    struct UdsCode { let code: String; let status: String }

    /// UDS ReadDTCInformation 19 02 FF: manufacturer codes stored inside one module.
    func udsDtcs(header: String) async -> ([UdsCode], String) {
        guard canProtocol else { return ([], "needs a CAN bus") }
        let d = await request("1902FF", header: header)
        guard let f = d.first else { return ([], "no reply") }
        if f == 0x7F { return ([], String(format: "not supported (NRC %02X)", d.count > 2 ? d[2] : 0)) }
        guard f == 0x59 else { return ([], "no reply") }
        var out: [UdsCode] = [], i = 3
        while i + 3 < d.count {
            let a = d[i], b = d[i + 1], ftb = d[i + 2], st = d[i + 3]; i += 4
            if a == 0 && b == 0 { continue }
            var s: [String] = []
            if st & 0x01 != 0 { s.append("active") }; if st & 0x04 != 0 { s.append("pending") }
            if st & 0x08 != 0 { s.append("confirmed") }; if st & 0x80 != 0 { s.append("MIL") }
            out.append(UdsCode(code: ELMLink.dtcText(a, b), status: String(format: "FTB %02X · ", ftb) + (s.isEmpty ? "history" : s.joined(separator: ", "))))
        }
        return (out, "ok")
    }

    func udsClear(header: String) async -> Bool { (await request("14FFFFFF", header: header)).first == 0x54 }

    func clearCodes() async -> Bool {
        let r = await send("04", timeout: 5)
        return r.uppercased().contains("44")
    }

    /// Check-engine lamp and number of stored codes.
    func milStatus() async -> (Bool, Int)? {
        guard let b = await pid(0x01), b.count >= 1 else { return nil }
        return (b[0] & 0x80 != 0, Int(b[0] & 0x7F))
    }

    func batteryVolts() async -> Double? {
        let r = await send("ATRV", timeout: 2)
        for l in lines(r) {
            let t = l.replacingOccurrences(of: "V", with: "")
            if let v = Double(t), v > 5, v < 40 { return v }
        }
        return nil
    }
}
