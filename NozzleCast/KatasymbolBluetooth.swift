@preconcurrency import CoreBluetooth
import Foundation
import KatasymbolLabel
import NiimbotLabel

/// A KATASYMBOL / Supvan printer seen while scanning.
nonisolated struct KatasymbolDiscoveredPrinter: Identifiable, Equatable, Sendable {
    /// CoreBluetooth's per-device identifier. Stable on this phone, not the printer's MAC address.
    let id: UUID
    let name: String
    let rssi: Int
}

nonisolated enum KatasymbolBluetoothError: Error, Equatable, LocalizedError {
    case unsupported
    case unauthorized
    case poweredOff
    case printerNotFound
    case connectionTimedOut
    case noDataCharacteristic
    case disconnected
    case busy

    var errorDescription: String? {
        switch self {
        case .unsupported: return "This device doesn't support Bluetooth Low Energy."
        case .unauthorized: return "Bluetooth access is turned off for NozzleCast. Allow it in Settings."
        case .poweredOff: return "Bluetooth is turned off."
        case .printerNotFound: return "The label printer wasn't found. Turn it on and bring it closer."
        case .connectionTimedOut:
            return "The label printer didn't respond in time. If the Katasymbol or SUPRINT app is open, close it: the printer only connects to one app at a time."
        case .noDataCharacteristic: return "This Bluetooth device doesn't look like a supported label printer. The Debug Log lists what it offers."
        case .disconnected: return "The label printer disconnected."
        case .busy: return "The label printer is busy."
        }
    }
}

/// CoreBluetooth transport for a KATASYMBOL / Supvan label printer: scans, connects, and acts as the
/// `KatasymbolLink` that `KatasymbolSession` (in the shared package) talks through. Structured like
/// `NiimbotBluetoothClient`: queue-confined state, `async` methods bridged with continuations.
///
/// Every step is reported to the `trace` sink, including each GATT service and characteristic the
/// printer offers, because which of the known services an E11/E13 uses has not been confirmed on
/// hardware.
nonisolated final class KatasymbolBluetoothClient: NSObject, KatasymbolLink, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.victormanuel.NozzleCast.katasymbol-ble")
    private var central: CBCentralManager!

    // Everything below: `queue` only.
    private var stateWaiters: [CheckedContinuation<Void, Error>] = []
    private var discovered: [UUID: DiscoveredEntry] = [:]
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var notifyCharacteristic: CBCharacteristic?
    private var writeType: CBCharacteristicWriteType = .withoutResponse
    private var isLinkUp = false
    private var connectWaiter: CheckedContinuation<Void, Error>?
    private var connectTimeout: DispatchWorkItem?
    private var servicesPending = 0
    private var inbox: [[UInt8]] = []
    private var receiveWaiter: ReceiveWaiter?
    private var receiveCounter: UInt64 = 0
    private var writeJob: WriteJob?
    private var traceSink: (@Sendable (String) -> Void)?
    private var stage = "idle"
    private var showAllDevices = false
    private var otherDevices = Set<UUID>()

    private struct DiscoveredEntry {
        let peripheral: CBPeripheral
        let name: String
        let rssi: Int
    }

    private struct ReceiveWaiter {
        let id: UInt64
        let continuation: CheckedContinuation<[UInt8], Error>
    }

    private final class WriteJob {
        let chunks: [[UInt8]]
        var next: Int = 0
        let continuation: CheckedContinuation<Void, Error>

        init(chunks: [[UInt8]], continuation: CheckedContinuation<Void, Error>) {
            self.chunks = chunks
            self.continuation = continuation
        }
    }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: queue, options: [CBCentralManagerOptionShowPowerAlertKey: true])
    }

    // MARK: - Tracing

    func setTrace(_ sink: (@Sendable (String) -> Void)?) {
        queue.async { self.traceSink = sink }
    }

    private func note(_ text: String) {
        traceSink?("ble: " + text)
    }

    // MARK: - Scanning and connecting

    /// Scans for `duration` seconds and returns the printers seen, strongest signal first. With
    /// `includeAll` every named device is listed, for a printer that advertises an unexpected name.
    func scan(duration: TimeInterval = 6, includeAll: Bool = false) async throws -> [KatasymbolDiscoveredPrinter] {
        try await waitUntilPoweredOn()
        await onQueue {
            self.discovered.removeAll()
            self.otherDevices.removeAll()
            self.showAllDevices = includeAll
            self.note("scan started (\(includeAll ? "all named devices" : "Katasymbol / Supvan names only"))")
            self.central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        }
        try? await Task.sleep(for: .seconds(duration))
        return await onQueue {
            self.central.stopScan()
            self.note("scan finished: \(self.discovered.count) listed, \(self.otherDevices.count) other devices ignored")
            return self.discovered
                .map { KatasymbolDiscoveredPrinter(id: $0.key, name: $0.value.name, rssi: $0.value.rssi) }
                .sorted { $0.rssi > $1.rssi }
        }
    }

    func connect(to id: UUID, timeout: TimeInterval = 15) async throws {
        try await waitUntilPoweredOn()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard self.connectWaiter == nil else {
                    continuation.resume(throwing: KatasymbolBluetoothError.busy)
                    return
                }
                let known: CBPeripheral? = self.discovered[id]?.peripheral
                    ?? self.central.retrievePeripherals(withIdentifiers: [id]).first
                self.note("connect, central state \(self.central.state.rawValue), peripheral \(known == nil ? "not found" : "found") (\(self.discovered[id] == nil ? "retrieved" : "from scan"))")
                guard let target = known else {
                    continuation.resume(throwing: KatasymbolBluetoothError.printerNotFound)
                    return
                }
                if let old = self.peripheral, old.identifier != target.identifier {
                    self.central.cancelPeripheralConnection(old)
                }
                self.resetLinkState(error: KatasymbolBluetoothError.disconnected)
                self.peripheral = target
                target.delegate = self
                self.connectWaiter = continuation

                self.stage = "waiting for the printer to accept the connection"
                let timeoutItem = DispatchWorkItem {
                    self.note("timed out after \(Int(timeout)) s while \(self.stage)")
                    self.failConnect(KatasymbolBluetoothError.connectionTimedOut, cancelConnection: true)
                }
                self.connectTimeout = timeoutItem
                self.queue.asyncAfter(deadline: .now() + timeout, execute: timeoutItem)
                self.central.connect(target, options: nil)
            }
        }
    }

    func disconnect() {
        queue.async {
            if let peripheral = self.peripheral {
                self.central.cancelPeripheralConnection(peripheral)
            }
            self.failConnect(KatasymbolBluetoothError.disconnected, cancelConnection: false)
            self.resetLinkState(error: KatasymbolBluetoothError.disconnected)
        }
    }

    // MARK: - KatasymbolLink

    func write(_ bytes: [UInt8]) async throws {
        guard !bytes.isEmpty else { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard self.isLinkUp, let peripheral = self.peripheral, self.writeCharacteristic != nil else {
                    continuation.resume(throwing: KatasymbolBluetoothError.disconnected)
                    return
                }
                guard self.writeJob == nil else {
                    continuation.resume(throwing: KatasymbolBluetoothError.busy)
                    return
                }
                // CoreBluetooth truncates a write longer than this.
                let limit: Int = peripheral.maximumWriteValueLength(for: self.writeType)
                self.writeJob = WriteJob(chunks: NiimbotBLE.chunks(of: bytes, maxLength: limit), continuation: continuation)
                self.pumpWrites()
            }
        }
    }

    func receive(timeout: TimeInterval) async throws -> [UInt8] {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[UInt8], Error>) in
            queue.async {
                if !self.inbox.isEmpty {
                    continuation.resume(returning: self.inbox.removeFirst())
                    return
                }
                guard self.isLinkUp else {
                    continuation.resume(throwing: KatasymbolBluetoothError.disconnected)
                    return
                }
                if let previous = self.receiveWaiter {
                    self.receiveWaiter = nil
                    previous.continuation.resume(throwing: CancellationError())
                }
                self.receiveCounter += 1
                let id: UInt64 = self.receiveCounter
                self.receiveWaiter = ReceiveWaiter(id: id, continuation: continuation)
                self.queue.asyncAfter(deadline: .now() + max(timeout, 0)) {
                    guard let waiter = self.receiveWaiter, waiter.id == id else { return }
                    self.receiveWaiter = nil
                    waiter.continuation.resume(throwing: KatasymbolLinkTimeout())
                }
            }
        }
    }

    func discardPending() async {
        await onQueue { self.inbox.removeAll() }
    }

    // MARK: - Queue helpers (call only on `queue`)

    private func onQueue<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
            queue.async { continuation.resume(returning: body()) }
        }
    }

    private func waitUntilPoweredOn() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                if let failure = self.stateFailure() {
                    continuation.resume(throwing: failure)
                } else if self.central.state == .poweredOn {
                    continuation.resume()
                } else {
                    self.stateWaiters.append(continuation)
                }
            }
        }
    }

    private func stateFailure() -> KatasymbolBluetoothError? {
        switch central.state {
        case .unsupported: return .unsupported
        case .unauthorized: return .unauthorized
        case .poweredOff: return .poweredOff
        default: return nil
        }
    }

    private func pumpWrites() {
        guard let job = writeJob, let peripheral, let characteristic = writeCharacteristic else { return }
        if writeType == .withoutResponse {
            while job.next < job.chunks.count && peripheral.canSendWriteWithoutResponse {
                peripheral.writeValue(Data(job.chunks[job.next]), for: characteristic, type: .withoutResponse)
                job.next += 1
            }
            if job.next >= job.chunks.count {
                writeJob = nil
                job.continuation.resume()
            }
            // Otherwise peripheralIsReady(toSendWriteWithoutResponse:) calls this again.
        } else if job.next < job.chunks.count {
            // One acknowledged write at a time; didWriteValueFor continues.
            peripheral.writeValue(Data(job.chunks[job.next]), for: characteristic, type: .withResponse)
            job.next += 1
        }
    }

    private func failConnect(_ error: Error, cancelConnection: Bool) {
        connectTimeout?.cancel()
        connectTimeout = nil
        if let waiter = connectWaiter {
            connectWaiter = nil
            waiter.resume(throwing: error)
        }
        if cancelConnection, let peripheral {
            central.cancelPeripheralConnection(peripheral)
        }
    }

    private func resetLinkState(error: Error) {
        isLinkUp = false
        writeCharacteristic = nil
        notifyCharacteristic = nil
        servicesPending = 0
        inbox.removeAll()
        if let waiter = receiveWaiter {
            receiveWaiter = nil
            waiter.continuation.resume(throwing: error)
        }
        if let job = writeJob {
            writeJob = nil
            job.continuation.resume(throwing: error)
        }
    }

    // MARK: - Choosing the characteristics

    private func describe(_ properties: CBCharacteristicProperties) -> String {
        var names: [String] = []
        if properties.contains(.read) { names.append("read") }
        if properties.contains(.write) { names.append("write") }
        if properties.contains(.writeWithoutResponse) { names.append("writeNoResp") }
        if properties.contains(.notify) { names.append("notify") }
        if properties.contains(.indicate) { names.append("indicate") }
        return names.isEmpty ? "none" : names.joined(separator: "+")
    }

    /// Picks the write and notify characteristics once every service has been discovered: the first
    /// known Supvan service that has both, else any characteristic that notifies and can be written
    /// (outside the standard device-information services).
    private func chooseCharacteristics(on peripheral: CBPeripheral) {
        let services = peripheral.services ?? []
        func characteristic(_ uuid: String, in service: CBService) -> CBCharacteristic? {
            service.characteristics?.first { $0.uuid == CBUUID(string: uuid) }
        }
        var chosen: (write: CBCharacteristic, notify: CBCharacteristic, source: String)?
        for known in KatasymbolBLE.services {
            guard let service = services.first(where: { $0.uuid == CBUUID(string: known.service) }),
                  let write = characteristic(known.write, in: service),
                  let notify = characteristic(known.notify, in: service),
                  notify.properties.contains(.notify) || notify.properties.contains(.indicate),
                  write.properties.contains(.writeWithoutResponse) || write.properties.contains(.write)
            else { continue }
            chosen = (write, notify, "known service \(known.service)")
            break
        }
        if chosen == nil {
            for service in services where !KatasymbolBLE.ignoredServices.contains(service.uuid.uuidString) {
                let all = service.characteristics ?? []
                guard let notify = all.first(where: { $0.properties.contains(.notify) }),
                      let write = all.first(where: { $0.properties.contains(.writeWithoutResponse) || $0.properties.contains(.write) })
                else { continue }
                chosen = (write, notify, "guessed from service \(service.uuid.uuidString)")
                break
            }
        }
        guard let chosen else {
            note("no usable service: none of the known Supvan services, and no service with both a notifying and a writable characteristic")
            failConnect(KatasymbolBluetoothError.noDataCharacteristic, cancelConnection: true)
            return
        }
        writeCharacteristic = chosen.write
        notifyCharacteristic = chosen.notify
        writeType = chosen.write.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        stage = "enabling notifications"
        note("using \(chosen.source): write \(chosen.write.uuid.uuidString) (\(writeType == .withoutResponse ? "without response" : "with response")), notify \(chosen.notify.uuid.uuidString)")
        peripheral.setNotifyValue(true, for: chosen.notify)
    }
}

// MARK: - CBCentralManagerDelegate

extension KatasymbolBluetoothClient: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let failure: KatasymbolBluetoothError? = stateFailure()
        if central.state == .poweredOn || failure != nil {
            let waiters = stateWaiters
            stateWaiters.removeAll()
            for waiter in waiters {
                if let failure { waiter.resume(throwing: failure) } else { waiter.resume() }
            }
        }
        if let failure, isLinkUp || connectWaiter != nil {
            failConnect(failure, cancelConnection: false)
            resetLinkState(error: failure)
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let name: String? = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        let matches = KatasymbolBLE.looksLikeKatasymbol(name: name)
        guard matches || (showAllDevices && !(name ?? "").isEmpty) else {
            otherDevices.insert(peripheral.identifier)
            return
        }
        if discovered[peripheral.identifier] == nil && matches {
            // Only printers that look like ours are written to the log; other people's devices
            // aren't, since the log gets shared.
            let services = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map(\.uuidString).joined(separator: ",") ?? "-"
            let manufacturer = (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data)?.count ?? 0
            note("found \(name ?? "?") rssi \(RSSI.intValue) advertised services [\(services)] manufacturer data \(manufacturer) bytes")
        }
        discovered[peripheral.identifier] = DiscoveredEntry(peripheral: peripheral, name: name ?? "Label printer", rssi: RSSI.intValue)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        stage = "discovering services"
        note("connected, discovering services")
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        note("failed to connect: \(error.map { String(describing: $0) } ?? "no error")")
        failConnect(error ?? KatasymbolBluetoothError.disconnected, cancelConnection: false)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral.identifier == self.peripheral?.identifier else { return }
        note("disconnected while \(stage): \(error.map { String(describing: $0) } ?? "no error")")
        let reason: Error = error ?? KatasymbolBluetoothError.disconnected
        failConnect(reason, cancelConnection: false)
        resetLinkState(error: reason)
    }
}

// MARK: - CBPeripheralDelegate

extension KatasymbolBluetoothClient: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            failConnect(error, cancelConnection: true)
            return
        }
        let services = peripheral.services ?? []
        note("services: " + services.map { $0.uuid.uuidString }.joined(separator: ", "))
        guard !services.isEmpty else {
            failConnect(KatasymbolBluetoothError.noDataCharacteristic, cancelConnection: true)
            return
        }
        servicesPending = services.count
        stage = "discovering characteristics"
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        servicesPending -= 1
        note("service \(service.uuid.uuidString) characteristics: " + (service.characteristics ?? []).map { "\($0.uuid.uuidString) [\(describe($0.properties))]" }.joined(separator: ", "))
        if let error {
            failConnect(error, cancelConnection: true)
            return
        }
        if servicesPending <= 0 {
            chooseCharacteristics(on: peripheral)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            failConnect(error, cancelConnection: true)
            return
        }
        note("notifications \(characteristic.isNotifying ? "on" : "off")")
        guard characteristic.isNotifying, connectWaiter != nil else { return }
        isLinkUp = true
        connectTimeout?.cancel()
        connectTimeout = nil
        if let waiter = connectWaiter {
            connectWaiter = nil
            waiter.resume()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let data = characteristic.value, !data.isEmpty else { return }
        let bytes: [UInt8] = [UInt8](data)
        if let waiter = receiveWaiter {
            receiveWaiter = nil
            waiter.continuation.resume(returning: bytes)
        } else {
            inbox.append(bytes)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let job = writeJob else { return }
        if let error {
            writeJob = nil
            job.continuation.resume(throwing: error)
            return
        }
        if job.next >= job.chunks.count {
            writeJob = nil
            job.continuation.resume()
        } else {
            pumpWrites()
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        pumpWrites()
    }
}

/// Which printer to use, remembered between launches. A Bluetooth identifier isn't a credential, so
/// `UserDefaults` is fine here; the Keychain-only rule is for server URLs, keys and tokens.
nonisolated enum KatasymbolPrinterPreference {
    private static let idKey = "katasymbolPrinterID"
    private static let nameKey = "katasymbolPrinterName"

    static var savedID: UUID? {
        guard let string = UserDefaults.standard.string(forKey: idKey) else { return nil }
        return UUID(uuidString: string)
    }

    static var savedName: String? {
        UserDefaults.standard.string(forKey: nameKey)
    }

    static func save(_ printer: KatasymbolDiscoveredPrinter) {
        UserDefaults.standard.set(printer.id.uuidString, forKey: idKey)
        UserDefaults.standard.set(printer.name, forKey: nameKey)
    }

    static func forget() {
        UserDefaults.standard.removeObject(forKey: idKey)
        UserDefaults.standard.removeObject(forKey: nameKey)
    }
}
