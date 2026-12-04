import Foundation
import CoreBluetooth
import Network

protocol Transport: AnyObject {
    var onData: ((String) -> Void)? { get set }
    var onClosed: (() -> Void)? { get set }
    func write(_ s: String)
    func close()
}

/// TCP link to a WiFi ELM327 adapter (usually 192.168.0.10, port 35000).
final class WiFiTransport: Transport {
    var onData: ((String) -> Void)?
    var onClosed: (() -> Void)?
    private var conn: NWConnection?
    private var finished = false

    func open(host: String, port: Int, completion: @escaping (Bool) -> Void) {
        let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: UInt16(clamping: port)) ?? 35000, using: .tcp)
        conn = c
        c.stateUpdateHandler = { [weak self] st in
            guard let self = self else { return }
            switch st {
            case .ready:
                if !self.finished { self.finished = true; completion(true); self.receive() }
            case .failed, .cancelled:
                if !self.finished { self.finished = true; completion(false) } else { self.onClosed?() }
            case .waiting:
                if !self.finished { self.finished = true; completion(false); c.cancel() }
            default: break
            }
        }
        c.start(queue: .main)
    }

    private func receive() {
        conn?.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] data, _, complete, err in
            guard let self = self else { return }
            if let d = data, !d.isEmpty {
                let s = String(data: d, encoding: .utf8) ?? String(decoding: d, as: UTF8.self)
                self.onData?(s)
            }
            if err != nil || complete { self.onClosed?() } else { self.receive() }
        }
    }

    func write(_ s: String) { conn?.send(content: s.data(using: .utf8), completion: .contentProcessed { _ in }) }
    func close() { conn?.cancel(); conn = nil }
}

/// Bluetooth LE link to an ELM327 adapter. (iPhones cannot use classic Bluetooth ELM327 adapters.)
final class BLEManager: NSObject, ObservableObject, Transport, CBCentralManagerDelegate, CBPeripheralDelegate {
    struct Found: Identifiable { let id: UUID; var name: String; var rssi: Int }

    @Published var found: [Found] = []
    @Published var scanning = false
    @Published var btState = "Starting Bluetooth…"

    var onData: ((String) -> Void)?
    var onClosed: (() -> Void)?

    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var current: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyChar: CBCharacteristic?
    private var readyCB: ((Bool) -> Void)?
    private var pendingScan = false
    private var servicesLeft = 0
    private var ready = false

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    var lastId: UUID? {
        get { UserDefaults.standard.string(forKey: "lastBLE").flatMap { UUID(uuidString: $0) } }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: "lastBLE") }
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn: btState = "Bluetooth ready"; if pendingScan { startScan() }
        case .poweredOff: btState = "Bluetooth is off – turn it on in Settings"
        case .unauthorized: btState = "Bluetooth permission denied – allow it in Settings › Dr. Vittu OBD"
        case .unsupported: btState = "Bluetooth LE is not supported on this device"
        default: btState = "Starting Bluetooth…"
        }
    }

    func startScan() {
        found = []
        guard central.state == .poweredOn else { pendingScan = true; return }
        pendingScan = false
        scanning = true
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.stopScan() }
    }

    func stopScan() {
        if scanning { central.stopScan(); scanning = false }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = p.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? ""
        if name.isEmpty { return }
        peripherals[p.identifier] = p
        if let i = found.firstIndex(where: { $0.id == p.identifier }) { found[i].rssi = RSSI.intValue }
        else { found.append(Found(id: p.identifier, name: name, rssi: RSSI.intValue)) }
        found.sort { $0.rssi > $1.rssi }
    }

    /// Connects and prepares the serial characteristics; completion(true) when the adapter can be used.
    func connect(id: UUID, completion: @escaping (Bool) -> Void) {
        stopScan()
        var p = peripherals[id]
        if p == nil { p = central.retrievePeripherals(withIdentifiers: [id]).first; if let q = p { peripherals[id] = q } }
        guard let per = p else { completion(false); return }
        current = per; readyCB = completion; ready = false; writeChar = nil; notifyChar = nil
        per.delegate = self
        central.connect(per, options: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self = self, !self.ready, let cb = self.readyCB else { return }
            self.readyCB = nil; self.close(); cb(false)
        }
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) { p.discoverServices(nil) }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        let cb = readyCB; readyCB = nil; cb?(false)
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        let wasReady = ready
        ready = false
        if let cb = readyCB { readyCB = nil; cb(false) } else if wasReady { onClosed?() }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        let s = p.services ?? []
        servicesLeft = s.count
        if s.isEmpty { let cb = readyCB; readyCB = nil; cb?(false) }
        for x in s { p.discoverCharacteristics(nil, for: x) }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for ch in service.characteristics ?? [] {
            if notifyChar == nil && (ch.properties.contains(.notify) || ch.properties.contains(.indicate)) { notifyChar = ch }
            if ch.properties.contains(.write) || ch.properties.contains(.writeWithoutResponse) {
                // prefer a characteristic that can also notify (single serial characteristic, e.g. FFE1)
                if writeChar == nil || ch.properties.contains(.notify) { writeChar = ch }
            }
        }
        servicesLeft -= 1
        if servicesLeft <= 0 {
            if let n = notifyChar, writeChar != nil { p.setNotifyValue(true, for: n) }
            else { let cb = readyCB; readyCB = nil; cb?(false) }
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        if error == nil, ch.isNotifying, !ready {
            ready = true
            lastId = p.identifier
            let cb = readyCB; readyCB = nil; cb?(true)
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard let d = ch.value, !d.isEmpty else { return }
        onData?(String(decoding: d, as: UTF8.self))
    }

    func write(_ s: String) {
        guard let p = current, let w = writeChar, let data = s.data(using: .utf8) else { return }
        let type: CBCharacteristicWriteType = w.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        let step = max(20, p.maximumWriteValueLength(for: type))
        var i = 0
        while i < data.count {
            p.writeValue(data.subdata(in: i..<min(i + step, data.count)), for: w, type: type)
            i += step
        }
    }

    func close() {
        ready = false
        if let p = current { central.cancelPeripheralConnection(p) }
    }
}
