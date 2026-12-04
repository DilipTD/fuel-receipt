import Foundation
import SwiftUI

@MainActor
final class OBDManager: ObservableObject {
    enum State { case disconnected, connecting, connected }

    @Published var state: State = .disconnected
    @Published var status = "Not connected"
    @Published var values: [UInt8: Double] = [:]
    @Published var vin = ""
    @Published var supported: Set<UInt8> = []
    @Published var dtcs: [String] = []
    @Published var pending: [String] = []
    @Published var milOn = false
    @Published var busy = false
    @Published var lastScan: Date?
    @Published var adapterName = ""

    let ble = BLEManager()
    private var link: ELMLink?
    private var transport: Transport?
    private var pollTask: Task<Void, Never>?

    var connected: Bool { state == .connected }
    var engineOn: Bool { connected && (values[0x0C] ?? 0) > 300 }
    var speed: Double? { values[0x0D] }
    var batteryV: Double? { values[0x42] }
    var fuelLevel: Double? { values[0x2F] }

    /// Distance left in the tank from the fuel level and the average economy.
    func rangeKm(store: Store) -> Double? {
        guard let f = fuelLevel, let e = store.avgEconomy() else { return nil }
        return f / 100 * store.vehicle.tankL * e
    }

    func connectWiFi(host: String, port: Int) {
        guard state == .disconnected else { return }
        state = .connecting; status = "Connecting to \(host)…"; adapterName = "WiFi adapter"
        let t = WiFiTransport()
        t.open(host: host, port: port) { [weak self] ok in
            Task { @MainActor in
                guard let self = self else { return }
                if ok { self.begin(t) } else { self.fail("Could not reach \(host):\(port). Join the adapter's WiFi network first.") }
            }
        }
    }

    func connectBLE(id: UUID, name: String) {
        guard state == .disconnected else { return }
        state = .connecting; status = "Connecting to \(name)…"; adapterName = name
        ble.connect(id: id) { [weak self] ok in
            Task { @MainActor in
                guard let self = self else { return }
                if ok { self.begin(self.ble) } else { self.fail("Bluetooth connect failed – is the adapter plugged in and the ignition on?") }
            }
        }
    }

    func disconnect() {
        pollTask?.cancel(); pollTask = nil
        transport?.close(); transport = nil; link = nil
        state = .disconnected; status = "Not connected"; values = [:]
    }

    private func fail(_ msg: String) {
        pollTask?.cancel(); pollTask = nil
        transport?.close(); transport = nil; link = nil
        state = .disconnected; status = msg; values = [:]
    }

    private func lost() {
        if state == .disconnected { return }
        fail("Connection lost")
    }

    private func begin(_ t: Transport) {
        transport = t
        let l = ELMLink(t)
        link = l
        t.onClosed = { [weak self] in Task { @MainActor in self?.lost() } }
        status = "Initialising adapter…"
        pollTask = Task { [weak self] in
            guard let self = self else { return }
            let ok = await l.initialise()
            if Task.isCancelled { return }
            if !ok { self.fail("The adapter answered but the car did not – switch the ignition on and retry."); return }
            let sup = await l.allSupported()
            let vin = await l.vin()
            if Task.isCancelled { return }
            self.supported = sup; self.vin = vin
            self.state = .connected; self.status = "Connected · \(self.adapterName)"
            await self.pollLoop(l)
        }
    }

    private func pollLoop(_ l: ELMLink) async {
        let fast: [UInt8] = [0x0D, 0x0C]
        let slow: [UInt8] = [0x05, 0x04, 0x11, 0x2F, 0x42, 0x10, 0x0F, 0x0B, 0x06, 0x07, 0x5C, 0x0E, 0x46, 0x33].filter { supported.contains($0) }
        var i = 0
        var fails = 0
        var round = 0
        while !Task.isCancelled && state == .connected {
            var batch = fast.filter { supported.contains($0) }
            for _ in 0..<min(2, slow.count) { batch.append(slow[i % slow.count]); i += 1 }
            for p in batch {
                if Task.isCancelled || busy { break }
                if let b = await l.pid(p), let v = Pids.decode(p, b) { values[p] = v; fails = 0 } else { fails += 1 }
            }
            round += 1
            if !supported.contains(0x42) && round % 8 == 0, !busy, let v = await l.batteryVolts() { values[0x42] = v }
            if busy { try? await Task.sleep(nanoseconds: 300_000_000) }
            if fails >= 12 { lost(); return }
        }
    }

    // MARK: diagnostics (pause polling while the scan runs)

    func scanCodes() async {
        guard let l = link, !busy else { return }
        busy = true
        defer { busy = false }
        try? await Task.sleep(nanoseconds: 600_000_000)
        dtcs = await l.dtcs(mode: "03")
        pending = await l.dtcs(mode: "07")
        if let m = await l.milStatus() { milOn = m.0 }
        lastScan = Date()
    }

    func clearCodes() async -> Bool {
        guard let l = link, !busy else { return false }
        busy = true
        defer { busy = false }
        try? await Task.sleep(nanoseconds: 600_000_000)
        let ok = await l.clearCodes()
        if ok { dtcs = []; pending = []; milOn = false }
        return ok
    }
}
