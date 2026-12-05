@preconcurrency import CoreBluetooth
import Foundation
import NiimbotLabel

/// A NIIMBOT printer seen while scanning.
nonisolated struct NiimbotDiscoveredPrinter: Identifiable, Equatable, Sendable {
    /// CoreBluetooth's per-device identifier. Stable on this phone, not the printer's MAC address.
    let id: UUID
    let name: String
    let rssi: Int
}

nonisolated enum NiimbotBluetoothError: Error, Equatable, LocalizedError {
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
            // The printer takes one connection at a time, and the NIIMBOT app keeps its connection
            // while in the background, so a connect that never completes is usually that.
            return "The label printer didn't respond in time. If the NIIMBOT app is open, close it: the printer only connects to one app at a time."
        case .noDataCharacteristic: return "This Bluetooth device doesn't look like a supported label printer."
        case .disconnected: return "The label printer disconnected."
        case .busy: return "The label printer is busy."
        }
    }
}

/// CoreBluetooth transport for a NIIMBOT label printer: scans, connects, and acts as the
/// `NiimbotLink` that `NiimbotSession` (in the shared package) talks through.
///
/// - Creating a client creates the `CBCentralManager`, which is what makes iOS ask for Bluetooth
///   access, so create it when the user starts setting up or printing, not at launch.
/// - Every piece of mutable state is touched only on `queue`, the queue the central manager
///   delivers its callbacks on. The `async` methods hop onto it with continuations. That is the
///   whole concurrency story, hence `@unchecked Sendable`.
/// - One printer at a time, and one outstanding `write` and `receive` at a time, which is how
///   `NiimbotSession` already behaves.
nonisolated final class NiimbotBluetoothClient: NSObject, NiimbotLink, @unchecked Sendable {
    // CBUUID isn't Sendable, so a stored static would be rejected under Swift 6; build it on demand.
    private static var serviceUUID: CBUUID { CBUUID(string: NiimbotBLE.serviceUUID) }

    private let queue = DispatchQueue(label: "com.victormanuel.NozzleCast.niimbot-ble")
    private var central: CBCentralManager!

    // Everything below: `queue` only.
    private var stateWaiters: [CheckedContinuation<Void, Error>] = []
    private var discovered: [UUID: DiscoveredEntry] = [:]
    private var peripheral: CBPeripheral?
    private var characteristic: CBCharacteristic?
    private var isLinkUp = false
    private var connectWaiter: CheckedContinuation<Void, Error>?
    private var connectTimeout: DispatchWorkItem?
    private var servicesPending = 0
    private var inbox: [[UInt8]] = []
    private var receiveWaiter: ReceiveWaiter?
    private var receiveCounter: UInt64 = 0
    private var writeJob: WriteJob?
    private var traceSink: (@Sendable (String) -> Void)?
    /// The last connection step reached, so a timeout can say where it stalled.
    private var stage = "idle"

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
        central = CBCentralManager(
            delegate: self,
            queue: queue,
            options: [CBCentralManagerOptionShowPowerAlertKey: true]
        )
    }

    // MARK: - Tracing

    /// Receives one line per connection step (connect, services, characteristics, notify, failures),
    /// for the Print Log. Set before `connect`; calls arrive on the client's own queue.
    func setTrace(_ sink: (@Sendable (String) -> Void)?) {
        queue.async { self.traceSink = sink }
    }

    private func note(_ text: String) {
        traceSink?("ble: " + text)
    }

    // MARK: - Scanning and connecting

    /// Scans for `duration` seconds and returns the NIIMBOT printers seen, strongest signal first.
    func scan(duration: TimeInterval = 6) async throws -> [NiimbotDiscoveredPrinter] {
        try await waitUntilPoweredOn()
        await onQueue {
            self.discovered.removeAll()
            self.central.scanForPeripherals(
                withServices: nil,
                options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
            )
        }
        try? await Task.sleep(for: .seconds(duration))
        return await onQueue {
            self.central.stopScan()
            return self.discovered
                .map { NiimbotDiscoveredPrinter(id: $0.key, name: $0.value.name, rssi: $0.value.rssi) }
                .sorted { $0.rssi > $1.rssi }
        }
    }

    /// Connects to the printer with `id` (from `scan`, or a remembered one) and sets up the data
    /// characteristic. Returns when the link is ready for `write` and `receive`.
    func connect(to id: UUID, timeout: TimeInterval = 15) async throws {
        try await waitUntilPoweredOn()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard self.connectWaiter == nil else {
                    continuation.resume(throwing: NiimbotBluetoothError.busy)
                    return
                }
                let known: CBPeripheral? = self.discovered[id]?.peripheral
                    ?? self.central.retrievePeripherals(withIdentifiers: [id]).first
                self.note("connect, central state \(self.central.state.rawValue), peripheral \(known == nil ? "not found" : "found") (\(self.discovered[id] == nil ? "retrieved" : "from scan"))")
                guard let target = known else {
                    continuation.resume(throwing: NiimbotBluetoothError.printerNotFound)
                    return
                }
                if let old = self.peripheral, old.identifier != target.identifier {
                    self.central.cancelPeripheralConnection(old)
                }
                self.resetLinkState(error: NiimbotBluetoothError.disconnected)
                self.peripheral = target
                target.delegate = self
                self.connectWaiter = continuation

                self.stage = "waiting for the printer to accept the connection"
                let timeoutItem = DispatchWorkItem {
                    self.note("timed out after \(Int(timeout)) s while \(self.stage)")
                    self.failConnect(NiimbotBluetoothError.connectionTimedOut, cancelConnection: true)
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
            self.failConnect(NiimbotBluetoothError.disconnected, cancelConnection: false)
            self.resetLinkState(error: NiimbotBluetoothError.disconnected)
        }
    }

    func isConnected() async -> Bool {
        await onQueue { self.isLinkUp }
    }

    // MARK: - NiimbotLink

    func write(_ bytes: [UInt8]) async throws {
        guard !bytes.isEmpty else { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard self.isLinkUp, let peripheral = self.peripheral, self.characteristic != nil else {
                    continuation.resume(throwing: NiimbotBluetoothError.disconnected)
                    return
                }
                guard self.writeJob == nil else {
                    continuation.resume(throwing: NiimbotBluetoothError.busy)
                    return
                }
                // CoreBluetooth truncates a write-without-response longer than this.
                let limit: Int = peripheral.maximumWriteValueLength(for: .withoutResponse)
                self.writeJob = WriteJob(
                    chunks: NiimbotBLE.chunks(of: bytes, maxLength: limit),
                    continuation: continuation
                )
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
                    continuation.resume(throwing: NiimbotBluetoothError.disconnected)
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
                    waiter.continuation.resume(throwing: NiimbotLinkTimeout())
                }
            }
        }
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
                    // .unknown or .resetting: Bluetooth permission prompt pending, or restarting.
                    self.stateWaiters.append(continuation)
                }
            }
        }
    }

    private func stateFailure() -> NiimbotBluetoothError? {
        switch central.state {
        case .unsupported: return .unsupported
        case .unauthorized: return .unauthorized
        case .poweredOff: return .poweredOff
        default: return nil
        }
    }

    private func pumpWrites() {
        guard let job = writeJob, let peripheral, let characteristic else { return }
        while job.next < job.chunks.count && peripheral.canSendWriteWithoutResponse {
            peripheral.writeValue(Data(job.chunks[job.next]), for: characteristic, type: .withoutResponse)
            job.next += 1
        }
        if job.next >= job.chunks.count {
            writeJob = nil
            job.continuation.resume()
        }
        // Otherwise peripheralIsReady(toSendWriteWithoutResponse:) calls this again.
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

    /// Drops the link and fails anything waiting on it. Safe to call repeatedly.
    private func resetLinkState(error: Error) {
        isLinkUp = false
        characteristic = nil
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
}

// MARK: - CBCentralManagerDelegate

extension NiimbotBluetoothClient: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let failure: NiimbotBluetoothError? = stateFailure()
        if central.state == .poweredOn || failure != nil {
            let waiters = stateWaiters
            stateWaiters.removeAll()
            for waiter in waiters {
                if let failure {
                    waiter.resume(throwing: failure)
                } else {
                    waiter.resume()
                }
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
        let services: [CBUUID]? = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]
        let advertisesService: Bool = services?.contains(Self.serviceUUID) ?? false
        guard NiimbotBLE.looksLikeNiimbot(name: name) || advertisesService else { return }
        discovered[peripheral.identifier] = DiscoveredEntry(
            peripheral: peripheral,
            name: name ?? "NIIMBOT printer",
            rssi: RSSI.intValue
        )
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        stage = "discovering services"
        note("connected, discovering services")
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        note("failed to connect: \(error.map { String(describing: $0) } ?? "no error")")
        failConnect(error ?? NiimbotBluetoothError.disconnected, cancelConnection: false)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral.identifier == self.peripheral?.identifier else { return }
        note("disconnected while \(stage): \(error.map { String(describing: $0) } ?? "no error")")
        let reason: Error = error ?? NiimbotBluetoothError.disconnected
        failConnect(reason, cancelConnection: false)
        resetLinkState(error: reason)
    }
}

// MARK: - CBPeripheralDelegate

extension NiimbotBluetoothClient: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            failConnect(error, cancelConnection: true)
            return
        }
        note("services: " + (peripheral.services ?? []).map { $0.uuid.uuidString }.joined(separator: ", "))
        // The data service has a 128-bit UUID; skip the standard 16-bit ones (battery, device info...).
        let candidates: [CBService] = (peripheral.services ?? []).filter { $0.uuid.data.count == 16 }
        guard !candidates.isEmpty else {
            failConnect(NiimbotBluetoothError.noDataCharacteristic, cancelConnection: true)
            return
        }
        servicesPending = candidates.count
        for service in candidates {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        servicesPending -= 1
        note("service \(service.uuid.uuidString) characteristics: " + (service.characteristics ?? []).map { "\($0.uuid.uuidString) props=\($0.properties.rawValue)" }.joined(separator: ", "))
        if let error {
            failConnect(error, cancelConnection: true)
            return
        }
        if characteristic == nil {
            // Same rule as niimbluelib: the first characteristic that can both notify and be written
            // without response.
            let match: CBCharacteristic? = (service.characteristics ?? []).first {
                $0.properties.contains(.notify) && $0.properties.contains(.writeWithoutResponse)
            }
            if let match {
                characteristic = match
                stage = "enabling notifications"
                note("using \(match.uuid.uuidString), enabling notifications")
                peripheral.setNotifyValue(true, for: match)
            }
        }
        if characteristic == nil && servicesPending <= 0 {
            failConnect(NiimbotBluetoothError.noDataCharacteristic, cancelConnection: true)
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

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        pumpWrites()
    }
}

/// Which printer to use, remembered between launches. A Bluetooth identifier isn't a credential,
/// so `UserDefaults` is fine here; the Keychain-only rule is for server URLs, keys and tokens.
nonisolated enum NiimbotPrinterPreference {
    private static let idKey = "niimbotPrinterID"
    private static let nameKey = "niimbotPrinterName"

    static var savedID: UUID? {
        guard let string = UserDefaults.standard.string(forKey: idKey) else { return nil }
        return UUID(uuidString: string)
    }

    static var savedName: String? {
        UserDefaults.standard.string(forKey: nameKey)
    }

    static func save(_ printer: NiimbotDiscoveredPrinter) {
        UserDefaults.standard.set(printer.id.uuidString, forKey: idKey)
        UserDefaults.standard.set(printer.name, forKey: nameKey)
    }

    static func forget() {
        UserDefaults.standard.removeObject(forKey: idKey)
        UserDefaults.standard.removeObject(forKey: nameKey)
    }
}
