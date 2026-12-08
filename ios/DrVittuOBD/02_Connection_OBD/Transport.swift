// ═══════════════════════════════════════════════════════════
// FILE: Transport.swift
// WHAT: Adapter links: Wi-Fi (TCP) and Bluetooth LE.
// DEBUG: Both feed text into ELMLink. BLE not found: check Bluetooth permission and the service
//        UUIDs here. Connects only sometimes: every Bluetooth attempt has a number (attemptId) and
//        every timer / callback checks it, so a late answer of an old attempt cannot spoil a new
//        one. Wi-Fi: failReason says why the last attempt failed.
// ═══════════════════════════════════════════════════════════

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
    private var conn: NWConnection?                  // the TCP connection
    private var finished = false                     // open() has already reported its result
    private var closedByUs = false                   // close() was called: everything the old connection still reports is ignored
    private var giveUp: DispatchWorkItem?            // timer that ends an attempt that neither connects nor fails
    /// Why the last attempt failed, in words for the user (empty when unknown).
    private(set) var failReason = ""
    /// True when the attempt ended because nothing answered in time (a second try would only wait again).
    private(set) var timedOut = false

    /// Opens the TCP link. completion(true) when connected; completion(false) when refused, unreachable or silent for `wait` seconds.
    func open(host: String, port: Int, wait: Double = 8, completion: @escaping (Bool) -> Void) {
        // TCP options: send the tiny ELM327 commands at once (no Nagle delay) and let iOS stop a dead attempt by itself
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = max(1, Int(wait)) + 2         // a little longer than our own timer below, which ends the attempt first
        // parameters: TCP with those options, never over the mobile network (the adapter is on WiFi)
        let params = NWParameters(tls: nil, tcp: tcp)
        params.prohibitedInterfaceTypes = [.cellular]
        // the connection to host:port (35000 when the port number is not valid)
        let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: UInt16(clamping: port)) ?? 35000, using: params)
        conn = c
        // own timer: "waiting" (no route yet, e.g. the phone is still joining the adapter's WiFi) is not ended by the TCP timeout
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, !self.finished, !self.closedByUs else { return }   // already connected, failed or closed
            self.finished = true                                                      // report only once
            self.timedOut = true                                                      // nothing answered in time
            completion(false)                                                         // tell the caller it did not connect
            self.close()                                                              // and drop the half-open connection
        }
        giveUp = item                                                                 // keep it so a success can cancel it
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: item)         // start the timer
        // follow the connection state
        c.stateUpdateHandler = { [weak self] st in
            guard let self = self, !self.closedByUs else { return }                   // closed by us: nothing to report
            switch st {
            case .ready:
                // connected: report it once, stop the timer and start reading
                if !self.finished { self.finished = true; self.giveUp?.cancel(); completion(true); self.receive() }
            case .failed(let err):
                // refused / reset: a failed attempt, or a link that died while in use
                if !self.finished { self.finished = true; self.giveUp?.cancel(); self.failReason = WiFiTransport.describe(err); completion(false) } else { self.onClosed?() }
            case .waiting(let err):
                // no route yet: keep waiting (the timer above ends it) and remember the reason for the message
                self.failReason = WiFiTransport.describe(err)
            default: break
            }
        }
        c.start(queue: .main)                                                         // begin connecting
    }

    /// Plain words for a network error (empty when there is nothing useful to say).
    private static func describe(_ e: NWError) -> String {
        // iOS never lets the connection out while "Local Network" is switched off for this app
        if case .dns(let code) = e, code == -65570 { return "Local Network access is off for this app (iPhone Settings › Dr. Vittu OBD › Local Network)" }
        return ""
    }

    /// Reads whatever the adapter sends and passes it on; stops when the link closes.
    private func receive() {
        conn?.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] data, _, complete, err in
            guard let self = self, !self.closedByUs else { return }                   // closed by us: nothing more to do
            if let d = data, !d.isEmpty {
                let s = String(data: d, encoding: .utf8) ?? String(decoding: d, as: UTF8.self)
                self.onData?(s)
            }
            if err != nil || complete { self.onClosed?() } else { self.receive() }
        }
    }

    func write(_ s: String) { conn?.send(content: s.data(using: .utf8), completion: .contentProcessed { _ in }) }

    func close() {
        closedByUs = true                            // ignore every callback of this connection from now on
        giveUp?.cancel(); giveUp = nil               // stop the timer
        conn?.stateUpdateHandler = nil               // no more state callbacks
        conn?.cancel(); conn = nil                   // drop the connection
        onData = nil; onClosed = nil                 // nobody listens any more
    }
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
    /// Number of the running connect attempt; timers and callbacks of older attempts see another number and do nothing.
    private var attemptId = 0
    /// The adapter the running attempt is for.
    private var wantId: UUID?
    /// True for a "waiting" attempt (no time limit while its request is pending).
    private var wantWaiting = false
    /// The running attempt waits for Bluetooth to finish starting.
    private var waitingForPower = false
    /// The running attempt is scanning because iOS does not know the saved adapter.
    private var findingWanted = false
    /// We asked iOS to drop a link and its didDisconnect has not come yet (that disconnect is not a "lost link").
    private var closing = false
    /// Numbers the scans, so the stop timer of an old scan cannot stop a newer scan.
    private var scanToken = 0
    /// Bluetooth is on and ready (the app uses it to decide whether a quick retry makes sense).
    var isOn: Bool { central.state == .poweredOn }

    override init() {
        super.init()
        // restore identifier: lets iOS relaunch the app in the background when the adapter appears, and hand back the pending connection
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionRestoreIdentifierKey: "com.dilip.carobd.central"])
    }

    var lastId: UUID? {
        get { UserDefaults.standard.string(forKey: "lastBLE").flatMap { UUID(uuidString: $0) } }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: "lastBLE") }
    }

    /// iOS relaunched the app for this Bluetooth manager: take back the adapter it was connected to / waiting for.
    func centralManager(_ c: CBCentralManager, willRestoreState dict: [String: Any]) {
        // list of peripherals iOS kept alive for us
        let ps = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        for p in ps {
            peripherals[p.identifier] = p        // remember it so connect(id:) finds it
            p.delegate = self                    // receive its callbacks again
            if lastId == nil { lastId = p.identifier }
        }
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn:
            btState = "Bluetooth ready"
            if pendingScan { startScan() }                                          // a scan was asked for before Bluetooth was ready
            if waitingForPower { waitingForPower = false; proceed(attemptId) }      // so was a connect attempt: go on with it
        case .poweredOff:
            btState = "Bluetooth is off – turn it on in Settings"; bluetoothLost()
        case .unauthorized:
            btState = "Bluetooth permission denied – allow it in Settings › Dr. Vittu OBD"; bluetoothLost()
        case .unsupported:
            btState = "Bluetooth LE is not supported on this device"; bluetoothLost()
        case .resetting:
            btState = "Starting Bluetooth…"; bluetoothLost()
        default:
            btState = "Starting Bluetooth…"
        }
    }

    /// Bluetooth went away (switched off, reset, permission removed): the cached adapters are invalid and the link is gone.
    private func bluetoothLost() {
        let wasReady = ready                                // was a link in use?
        peripherals.removeAll(); closing = false            // adapter objects are void after Bluetooth went away
        stopScan()                                          // no scan is running any more
        if readyCB != nil { failAttempt() }                 // an attempt was running: it failed
        else if wasReady { ready = false; onClosed?() }     // the link in use is gone
        current = nil                                       // forget the adapter object
    }

    func startScan() {
        found = []
        guard central.state == .poweredOn else { pendingScan = true; return }      // Bluetooth not ready yet: scan as soon as it is
        pendingScan = false
        scanning = true
        scanToken += 1                                                             // number of this scan
        let token = scanToken
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self = self, token == self.scanToken else { return }         // a newer scan or a stop replaced this timer
            self.stopScan()
        }
    }

    func stopScan() {
        scanToken += 1                                                             // the pending stop timer (if any) is void now
        pendingScan = false                                                        // a scan that waited for Bluetooth is cancelled too
        if scanning {
            if central.state == .poweredOn { central.stopScan() }                  // only while Bluetooth is on (else iOS logs a misuse)
            scanning = false
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = p.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? ""
        peripherals[p.identifier] = p
        if let i = found.firstIndex(where: { $0.id == p.identifier }) { found[i].rssi = RSSI.intValue }
        else { found.append(Found(id: p.identifier, name: name, rssi: RSSI.intValue)) }
        found.sort { $0.rssi > $1.rssi }
        // a connect attempt was searching for exactly this adapter: stop searching and connect to it
        if findingWanted, readyCB != nil, p.identifier == wantId {
            findingWanted = false
            stopScan()
            startLink(p, token: attemptId, tries: 0)
        }
    }

    /// Connects and prepares the serial characteristics; completion(true) when the adapter can be used, completion(false) once when it cannot.
    /// `waiting`: do not give up after 15 s; the connection request stays pending and iOS completes it (even in the background)
    /// as soon as the adapter is powered, i.e. when the ignition goes on.
    func connect(id: UUID, waiting: Bool = false, completion: @escaping (Bool) -> Void) {
        stopScan()                                            // scanning and connecting at the same time only slows both down
        attemptId += 1                                        // new attempt: every timer and callback of older attempts is void now
        let token = attemptId                                 // the number of this attempt
        readyCB = completion                                  // who is told about the result
        ready = false; writeChar = nil; notifyChar = nil      // nothing is set up yet
        discovered = []; servicesLeft = 0                     // no services read yet
        findingWanted = false; waitingForPower = false        // no search, no wait for Bluetooth yet
        wantId = id; wantWaiting = waiting                    // what this attempt is for
        if !waiting {
            // normal attempt: give up after 15 s (waiting mode keeps its request open on purpose)
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
                guard let self = self, token == self.attemptId, !self.ready, self.readyCB != nil else { return }   // stale timer or already done
                if self.current?.state == .connected { return }   // linked: the 10 s setup watch decides from here
                self.failAttempt()
            }
        }
        proceed(token)                                        // first step
    }

    /// Next step of attempt `token`: Bluetooth must be on, then the adapter object is found and connected.
    private func proceed(_ token: Int) {
        guard token == attemptId, readyCB != nil, let id = wantId else { return }   // the attempt is over
        switch central.state {
        case .poweredOn:
            break                                             // go on below
        case .unknown, .resetting:
            // Bluetooth is still starting: centralManagerDidUpdateState calls proceed again; give up after 10 s
            waitingForPower = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                guard let self = self, token == self.attemptId, self.waitingForPower else { return }
                self.failAttempt()
            }
            return
        default:
            failAttempt()                                     // Bluetooth is off, not allowed or not supported
            return
        }
        waitingForPower = false
        // the adapter object: from an earlier scan or restore, else ask iOS for the saved identifier
        let known = peripherals[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first
        guard let per = known else {
            // iOS does not know this adapter (cache cleared): look for it by scanning; not possible in the background
            if wantWaiting { failAttempt(); return }
            findingWanted = true
            startScan()
            return
        }
        peripherals[id] = per                                 // remember it for next time
        startLink(per, token: token, tries: 0)                // connect
    }

    /// Starts the link to `per` once the previous link of this adapter (if any) is really gone.
    private func startLink(_ per: CBPeripheral, token: Int, tries: Int) {
        guard token == attemptId, readyCB != nil else { return }                    // the attempt is over
        current = per; per.delegate = self                                          // this is the adapter we talk to
        if (closing || per.state == .disconnecting) && tries < 10 {
            // the old link is still going down: look again in 0.2 s (at most 2 s), else its late didDisconnect would fail this attempt
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.startLink(per, token: token, tries: tries + 1) }
            return
        }
        closing = false                                                             // do not wait for that answer any longer
        if per.state == .connected {
            watchSetup(token)                                                       // already linked (restored by iOS): read its services, within 10 s
            per.discoverServices(nil)
        } else {
            central.connect(per, options: nil)                                      // ask iOS to connect; it waits until the adapter is there
        }
    }

    /// The link is up: the serial characteristics must be ready within 10 s, else the attempt fails (a half-working link would block every later attempt).
    private func watchSetup(_ token: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self = self, token == self.attemptId, !self.ready, self.readyCB != nil else { return }   // stale timer or already done
            self.failAttempt()
        }
    }

    /// Ends the running attempt as failed: drops any half-open link and reports `false` exactly once.
    private func failAttempt() {
        attemptId += 1                                       // timers and callbacks of this attempt are void from now on
        waitingForPower = false; findingWanted = false       // nothing is waited for any more
        stopScan()                                           // a search for the adapter ends here
        let cb = readyCB; readyCB = nil                      // take the callback out first: it may start the next attempt
        dropLink()                                           // cancel the connection (if there is one)
        cb?(false)                                           // tell the caller
    }

    /// Asks iOS to drop the link (or the pending request) to the current adapter.
    private func dropLink() {
        ready = false                                        // not usable any more
        writeChar = nil; notifyChar = nil
        guard central.state == .poweredOn, let p = current, p.state == .connected || p.state == .connecting else { return }   // nothing to drop
        if p.state == .connected { closing = true }          // iOS answers with didDisconnect: that is not a "lost" link
        central.cancelPeripheralConnection(p)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        guard readyCB != nil, p === current else { return }  // not for the running attempt
        watchSetup(attemptId)                                // the services must be ready within 10 s
        p.discoverServices(nil)                              // read the adapter's services
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard readyCB != nil, p === current else { return }  // not for the running attempt
        failAttempt()
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        // the disconnect we asked for (close / cancel): not a lost link, and not a failure of the next attempt
        if closing { closing = false; return }
        // late answer of an older link while a new attempt already asked iOS to connect again: ignore
        guard p === current, p.state != .connecting else { return }
        let wasReady = ready                                 // was the link in use?
        ready = false
        if readyCB != nil { failAttempt() }                  // dropped while connecting / being set up
        else if wasReady { onClosed?() }                     // dropped while in use
    }

    /// Known serial services of BLE OBD adapters, best first (vLinker / Veepeak / OBDLink CX / generic HM-10 clones).
    static let serialServices = ["FFF0", "FFE0", "18F0", "E7810A71-73AE-499D-8C15-FAA9AEF0C3F2", "49535343-FE7D-4AE5-8FA9-9FAFD205E455", "0000FFF0-0000-1000-8000-00805F9B34FB"]
    private static let skip: Set<String> = ["1800", "1801", "180A", "180F", "1805", "FE59"]
    private var discovered: [CBService] = []

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard readyCB != nil, p === current else { return }  // late answer of an old attempt
        let s = (p.services ?? []).filter { !BLEManager.skip.contains($0.uuid.uuidString.uppercased()) }
        servicesLeft = s.count; discovered = []
        if s.isEmpty { failAttempt(); return }               // no usable service
        for x in s { p.discoverCharacteristics(nil, for: x) }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard readyCB != nil, p === current else { return }  // late answer of an old attempt
        discovered.append(service)
        servicesLeft -= 1
        guard servicesLeft <= 0 else { return }
        // choose notify + write from the SAME service, known serial services first
        func rank(_ sv: CBService) -> Int {
            let u = sv.uuid.uuidString.uppercased()
            if let i = BLEManager.serialServices.firstIndex(where: { u == $0 || u.hasPrefix("0000" + $0) }) { return i }
            return 100
        }
        for sv in discovered.sorted(by: { rank($0) < rank($1) }) {
            let chars = sv.characteristics ?? []
            let n = chars.first { $0.properties.contains(.notify) || $0.properties.contains(.indicate) }
            let w = chars.first { ($0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse)) && ($0.properties.contains(.notify) || $0.properties.contains(.indicate)) }
                ?? chars.first { $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse) }
            if let n, let w { notifyChar = n; writeChar = w; p.setNotifyValue(true, for: n); return }
        }
        failAttempt()                                        // no service has both a notify and a write characteristic
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        guard readyCB != nil, p === current, !ready else { return }   // only the running attempt cares
        if error != nil { failAttempt(); return }            // the adapter refused notifications: fail now instead of waiting for a timeout
        guard ch.isNotifying else { return }                 // not switched on yet
        ready = true                                         // the adapter can be used
        lastId = p.identifier                                // remember it for the automatic reconnect
        let cb = readyCB; readyCB = nil
        cb?(true)
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard let d = ch.value, !d.isEmpty else { return }
        onData?(String(decoding: d, as: UTF8.self))
    }

    func write(_ s: String) {
        guard let p = current, let w = writeChar, let data = s.data(using: .utf8) else { return }
        let type: CBCharacteristicWriteType = w.properties.contains(.write) ? .withResponse : .withoutResponse
        let step = max(20, p.maximumWriteValueLength(for: type))
        var i = 0
        while i < data.count {
            p.writeValue(data.subdata(in: i..<min(i + step, data.count)), for: w, type: type)
            i += step
        }
    }

    func close() {
        attemptId += 1                                       // any running attempt is over
        readyCB = nil                                        // nobody is told: the caller asked for the close
        waitingForPower = false                              // no wait for Bluetooth any more
        if findingWanted { findingWanted = false; stopScan() }   // no search for the adapter any more
        dropLink()                                           // drop the link or the pending request
    }
}
