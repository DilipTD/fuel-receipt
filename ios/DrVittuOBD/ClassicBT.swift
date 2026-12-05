// ═══════════════════════════════════════════════════════════
// FILE: ClassicBT.swift
// WHAT: Classic Bluetooth adapters through Apple's External Accessory framework (MFi adapters
//        only).
// DEBUG: iPhone cannot open ordinary classic-BT ELM327 clones; use BLE or Wi-Fi adapters. Needs
//        the accessory protocol strings in Info.plist.
// ═══════════════════════════════════════════════════════════

import Foundation
import ExternalAccessory

/// Classic Bluetooth link through Apple's External Accessory framework.
/// iOS only allows this for adapters made under Apple's MFi programme (they declare a protocol string such as
/// "com.obdlink"). Ordinary classic-Bluetooth ELM327 clones are not MFi and iOS never shows them to any app.
final class ClassicBTTransport: NSObject, Transport, StreamDelegate {
    var onData: ((String) -> Void)?
    var onClosed: (() -> Void)?
    private var session: EASession?
    private var pending = Data()

    /// Protocol strings of known MFi OBD adapters (also listed in Info.plist under UISupportedExternalAccessoryProtocols).
    static let protocols = ["com.obdlink", "com.scantool.obdlink", "com.kiwi.obd", "com.plxdevices.kiwi", "com.innova.obd", "com.bluedriver.obd", "com.foxwell.obd", "com.vgate.obd"]

    static func accessories() -> [EAAccessory] {
        EAAccessoryManager.shared().connectedAccessories.filter { a in a.protocolStrings.contains { p in protocols.contains(p) || p.lowercased().contains("obd") } }
    }

    /// Lets the user pick an MFi accessory that is paired in iPhone Settings → Bluetooth.
    static func showPicker(_ done: @escaping (Bool) -> Void) {
        EAAccessoryManager.shared().showBluetoothAccessoryPicker(withNameFilter: nil) { err in done(err == nil) }
    }

    func open(_ acc: EAAccessory) -> Bool {
        guard let proto = acc.protocolStrings.first(where: { ClassicBTTransport.protocols.contains($0) || $0.lowercased().contains("obd") }),
              let s = EASession(accessory: acc, forProtocol: proto) else { return false }
        session = s
        for st in [s.inputStream as Stream?, s.outputStream as Stream?].compactMap({ $0 }) {
            st.delegate = self; st.schedule(in: .main, forMode: .default); st.open()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(gone), name: .EAAccessoryDidDisconnect, object: nil)
        EAAccessoryManager.shared().registerForLocalNotifications()
        return true
    }

    @objc private func gone(_ n: Notification) { onClosed?() }

    func stream(_ st: Stream, handle ev: Stream.Event) {
        switch ev {
        case .hasBytesAvailable:
            guard let ins = st as? InputStream else { return }
            var buf = [UInt8](repeating: 0, count: 1024)
            while ins.hasBytesAvailable {
                let n = ins.read(&buf, maxLength: buf.count)
                if n <= 0 { break }
                onData?(String(decoding: buf[0..<n], as: UTF8.self))
            }
        case .hasSpaceAvailable: flush()
        case .errorOccurred, .endEncountered: onClosed?()
        default: break
        }
    }

    func write(_ s: String) { pending.append(Data(s.utf8)); flush() }

    private func flush() {
        guard let out = session?.outputStream, out.hasSpaceAvailable, !pending.isEmpty else { return }
        let n = pending.withUnsafeBytes { p in out.write(p.bindMemory(to: UInt8.self).baseAddress!, maxLength: pending.count) }
        if n > 0 { pending.removeFirst(n) }
    }

    func close() {
        for st in [session?.inputStream as Stream?, session?.outputStream as Stream?].compactMap({ $0 }) { st.close(); st.remove(from: .main, forMode: .default) }
        session = nil
        NotificationCenter.default.removeObserver(self)
    }
}

/// Hashable wrapper used by the connect screen.
struct ExternalAccessoryRef: Identifiable {
    let acc: EAAccessory
    var id: Int { acc.connectionID }
    var name: String { acc.name.isEmpty ? acc.manufacturer : acc.name }
}
