import Foundation
import CoreBluetooth
import Combine

enum PrintFailure: LocalizedError {
    case message(String)
    case partial(String)     // part of the ticket was never sent
    case uncertain(String)   // all of it was sent, then the printer dropped out
    var errorDescription: String? {
        switch self { case .message(let t), .partial(let t), .uncertain(let t): return t }
    }
}

/// Keeps one X6h connected. If it drops out, iOS is asked to reconnect and keeps trying until it is back in range.
@MainActor
final class Printer: NSObject, ObservableObject {
    static let shared = Printer()
    private let serviceID = CBUUID(string: "AE30")
    private let writeID = CBUUID(string: "AE01")
    private let notifyID = CBUUID(string: "AE02")
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var paused = false
    private var parser = StatusParser()
    private var writeAwaiting = false
    private var writeError: Error?
    private var link = 0              // changes on every drop, so a send can't carry on over a new connection
    private var sending = false
    private var lastTraffic = Date()

    @Published private(set) var status = "Bluetooth starting"
    @Published private(set) var connected = false
    @Published private(set) var bluetoothOff = false
    @Published private(set) var name: String?
    @Published private(set) var devices: [CBPeripheral] = []
    @Published private(set) var lostSince: Date? = Date()
    @Published private(set) var drops = 0
    var hasSavedPrinter: Bool { preferredID != nil }

    private var preferredID: UUID? {
        get { UserDefaults.standard.string(forKey: "printerID").flatMap(UUID.init(uuidString:)) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: "printerID") }
    }
    private override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    // MARK: Connecting
    func search() {
        guard central.state == .poweredOn, peripheral == nil else { return }
        devices = []
        if let id = preferredID, let saved = central.retrievePeripherals(withIdentifiers: [id]).first { attach(saved); return }
        status = "Searching for your X6h"
        // The X6h may advertise AF30 rather than its real AE30 service, so search by name.
        central.scanForPeripherals(withServices: nil)
    }
    func choose(_ candidate: CBPeripheral) {
        guard peripheral == nil else { return }
        attach(candidate)
    }
    /// Forget the saved printer and look for another.
    func forget() {
        let old = peripheral
        dropLink()
        peripheral = nil; preferredID = nil; name = nil
        if let old { central.cancelPeripheralConnection(old) }
        search()
    }
    private func attach(_ candidate: CBPeripheral) {
        central.stopScan()
        peripheral = candidate
        candidate.delegate = self
        name = candidate.name
        status = "Connecting to \(candidate.name ?? "X6h")"
        central.connect(candidate)    // stays pending until the printer is in range
    }
    private func dropLink() {
        if connected { drops += 1 }
        link += 1
        connected = false; writeCharacteristic = nil
        paused = false; parser = StatusParser(); writeAwaiting = false
        if lostSince == nil { lostSince = Date() }
    }
    private func reconnect(_ p: CBPeripheral, after seconds: Double = 0) {
        status = "Reconnecting to \(p.name ?? "X6h")"
        Task { @MainActor in
            if seconds > 0 { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
            guard peripheral === p, !connected, central.state == .poweredOn, p.state == .disconnected else { return }
            central.connect(p)
        }
    }
    /// If the printer accepts a connection but never becomes ready, start again.
    private func watch(_ p: CBPeripheral) {
        let current = link
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard peripheral === p, link == current, !connected, p.state == .connected else { return }
            central.cancelPeripheralConnection(p)
        }
    }

    // MARK: Sending
    private func waitUntil(_ seconds: Double, _ current: Int, _ ready: @escaping () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !ready() {
            guard link == current else { throw PrintFailure.partial("Printer dropped out") }
            guard Date() < deadline else { throw PrintFailure.partial("Printer stopped responding") }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }
    func waitForPrinter(seconds: Double) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !connected {
            guard Date() < deadline else { throw PrintFailure.message(bluetoothOff ? "Turn Bluetooth on" : "Printer not connected. Check it's switched on.") }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }
    func send(_ frames: [Data]) async throws {
        guard !sending else { throw PrintFailure.message("The printer is busy") }
        guard connected, let p = peripheral, let c = writeCharacteristic else { throw PrintFailure.partial("Printer not connected") }
        sending = true
        defer { sending = false; lastTraffic = Date() }
        let current = link
        do {
            try await transmit(frames, p, c, current)
        } catch {
            // A half-sent ticket can leave the printer confused. A fresh connection clears it.
            if link == current, p.state == .connected { central.cancelPeripheralConnection(p) }
            throw error
        }
        // The X6h never confirms that paper came out. Give the last rows time to print.
        try? await Task.sleep(nanoseconds: 900_000_000)
        guard link == current else { throw PrintFailure.uncertain("Printer dropped out at the end") }
    }
    private func transmit(_ frames: [Data], _ p: CBPeripheral, _ c: CBCharacteristic, _ current: Int) async throws {
        let type: CBCharacteristicWriteType = c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        let size = p.maximumWriteValueLength(for: type)
        guard size > 0 else { throw PrintFailure.partial("Bluetooth isn't ready") }
        for frame in frames {
            try await waitUntil(15, current) { !self.paused }
            var offset = 0
            while offset < frame.count {
                guard link == current, p.state == .connected else { throw PrintFailure.partial("Printer dropped out") }
                let end = min(offset + size, frame.count)
                let chunk = frame.subdata(in: offset..<end)
                if type == .withoutResponse {
                    try await waitUntil(8, current) { p.canSendWriteWithoutResponse }
                    p.writeValue(chunk, for: c, type: type)
                } else {
                    writeError = nil; writeAwaiting = true
                    p.writeValue(chunk, for: c, type: type)
                    try await waitUntil(8, current) { !self.writeAwaiting }
                    if let writeError { throw PrintFailure.partial(writeError.localizedDescription) }
                }
                offset = end
                try? await Task.sleep(nanoseconds: 12_000_000)
            }
        }
        try await waitUntil(15, current) { !self.paused }
    }
    /// Optional: a tiny message now and then, in case the printer switches off when it's quiet.
    func nudge() {
        guard connected, !sending, !paused, Date().timeIntervalSince(lastTraffic) > 30, let p = peripheral, let c = writeCharacteristic else { return }
        lastTraffic = Date()
        p.writeValue(X6Protocol.askState, for: c, type: c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse)
    }
}

extension Printer: CBCentralManagerDelegate, CBPeripheralDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        bluetoothOff = central.state == .poweredOff
        guard central.state == .poweredOn else {
            dropLink(); peripheral = nil
            switch central.state {
            case .poweredOff: status = "Bluetooth is off"
            case .unauthorized: status = "Allow Bluetooth for Lot Ticket in Settings"
            case .unsupported: status = "This device has no Bluetooth"
            default: status = "Bluetooth starting"
            }
            return
        }
        search()
    }
    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? p.name ?? ""
        guard name.lowercased().hasPrefix("x6h") else { return }
        if !devices.contains(where: { $0.identifier == p.identifier }) { devices.append(p) }
        guard peripheral == nil else { return }
        if preferredID == p.identifier || (preferredID == nil && name.lowercased() == "x6h-0000") { attach(p) }
        else { status = "Choose your printer" }
    }
    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        guard peripheral === p else { central.cancelPeripheralConnection(p); return }
        watch(p)
        p.discoverServices([serviceID])
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard peripheral === p else { return }
        reconnect(p, after: 2)
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard peripheral === p else { return }
        dropLink()
        reconnect(p, after: 0.5)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === p else { return }
        guard error == nil, let service = p.services?.first(where: { $0.uuid == serviceID }) else { central.cancelPeripheralConnection(p); return }
        p.discoverCharacteristics([writeID, notifyID], for: service)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === p else { return }
        guard error == nil, let list = service.characteristics,
              let write = list.first(where: { $0.uuid == writeID && ($0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse)) }),
              let notify = list.first(where: { $0.uuid == notifyID && ($0.properties.contains(.notify) || $0.properties.contains(.indicate)) }) else {
            central.cancelPeripheralConnection(p); return
        }
        writeCharacteristic = write
        p.setNotifyValue(true, for: notify)
    }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === p, characteristic.uuid == notifyID else { return }
        guard error == nil, characteristic.isNotifying else { central.cancelPeripheralConnection(p); return }
        preferredID = p.identifier
        name = p.name
        lostSince = nil
        lastTraffic = Date()
        connected = true
        status = "\(p.name ?? "X6h") ready"
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === p, characteristic.uuid == notifyID, error == nil, let data = characteristic.value else { return }
        for full in parser.consume(data) { paused = full }
    }
    func peripheral(_ p: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === p, characteristic.uuid == writeID else { return }
        writeError = error; writeAwaiting = false
    }
}
