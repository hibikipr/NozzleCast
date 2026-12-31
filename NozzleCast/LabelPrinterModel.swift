import CoreGraphics
import Foundation
import KatasymbolLabel
import NiimbotLabel
import Observation
import os

/// The label printers NozzleCast can print to.
enum LabelPrinterKind: String, CaseIterable, Identifiable {
    case niimbot
    case katasymbol
    case bambuddyServer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .niimbot: return "NIIMBOT D110_M"
        case .katasymbol: return "KATASYMBOL E11"
        case .bambuddyServer: return String(localized: "Bambuddy Server (Brother QL)", comment: "Label printer kind: server-side network printer")
        }
    }

    /// Shown in the log and the print log header.
    var logName: String {
        switch self {
        case .niimbot: return "NIIMBOT"
        case .katasymbol: return "KATASYMBOL"
        case .bambuddyServer: return "Bambuddy Server"
        }
    }
}

/// Everything the UI needs to print spool labels on a Bluetooth label printer (NIIMBOT or
/// KATASYMBOL): which printer, label size and print settings, the current state, and the "render,
/// connect, print" run itself. Held by
/// `AppStore` (`store.labelPrinter`) so views reach it through the one environment object.
///
/// The Bluetooth client is created on first use, not at launch, because creating it is what makes
/// iOS ask for Bluetooth access. The connection is opened for each print and closed after it: a
/// label printer is idle almost all the time, and holding a link open drains its battery.
@Observable
final class LabelPrinterModel {
    enum Phase: Equatable {
        case idle
        case scanning
        case connecting
        /// 0...1.
        case printing(Double)
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .scanning, .connecting, .printing: return true
            case .idle, .failed: return false
            }
        }
    }

    static let labelSizes: [LabelSize] = [.d110_12x22, .d110_12x30, .d110_12x40, .d110_12x50]
    /// The E11 prints 11 mm of a 12 mm tape and feeds the first and last 2 mm blank, so these are the
    /// tape lengths; the design area is 4 mm shorter and 1 mm narrower.
    static let katasymbolLabelSizes: [LabelSize] = [.d110_12x22, .d110_12x30, .d110_12x40, .d110_12x50]

    private(set) var phase: Phase = .idle
    private(set) var discovered: [NiimbotDiscoveredPrinter] = []
    private(set) var discoveredKatasymbol: [KatasymbolDiscoveredPrinter] = []
    private var niimbotPrinterName: String?
    private var katasymbolPrinterName: String?

    var kind: LabelPrinterKind {
        didSet {
            UserDefaults.standard.set(kind.rawValue, forKey: Keys.kind)
            if case .failed = phase { phase = .idle }
        }
    }
    /// KATASYMBOL: list every named Bluetooth device, for a printer that advertises an unexpected name.
    var scanAllDevices = false

    // Bambuddy server-side Brother QL label printer status & settings.
    var serverConfigured = false
    var serverTape = "50"
    var serverLabelLengthMm: Double {
        didSet { UserDefaults.standard.set(serverLabelLengthMm, forKey: Keys.serverLabelLength) }
    }
    var isServerDieCutTape: Bool { serverTape == "29x90" || serverTape == "62x29" }
    var effectiveServerLengthMm: Double {
        switch serverTape {
        case "29x90": 90
        case "62x29": 29
        default: serverLabelLengthMm
        }
    }
    var serverPrintAction: ((_ spool: Spool, _ tape: String, _ lengthMm: Double, _ onProgress: @escaping @MainActor (Double) -> Void) async throws -> Void)?
    var serverTestAction: (() async throws -> Void)?

    static let serverLengthOptions: [Double] = [30, 40, 50, 62, 80]

    var printerName: String? {
        switch kind {
        case .niimbot: return niimbotPrinterName
        case .katasymbol: return katasymbolPrinterName
        case .bambuddyServer: return serverConfigured ? "Brother QL (\(serverTape)mm)" : nil
        }
    }
    private(set) var lastReport: NiimbotPrintReport?
    /// Every frame sent and received during the last print, as hex, for troubleshooting on a real
    /// printer. Holds no personal data: only the print commands and the printer's replies.
    private(set) var traceLines: [String] = []

    var labelSize: LabelSize {
        didSet { UserDefaults.standard.set(Self.sizeKey(labelSize), forKey: Keys.size) }
    }
    var katasymbolLabelSize: LabelSize {
        didSet { UserDefaults.standard.set(Self.sizeKey(katasymbolLabelSize), forKey: Keys.katasymbolSize) }
    }
    /// 1...7.
    var katasymbolDensity: Int {
        didSet { UserDefaults.standard.set(katasymbolDensity, forKey: Keys.katasymbolDensity) }
    }
    var includeQR: Bool {
        didSet { UserDefaults.standard.set(includeQR, forKey: Keys.includeQR) }
    }
    var showSpoolID: Bool {
        didSet { UserDefaults.standard.set(showSpoolID, forKey: Keys.showSpoolID) }
    }
    /// 1...5.
    var density: Int {
        didSet { UserDefaults.standard.set(density, forKey: Keys.density) }
    }
    /// nil = choose from what the printer reports. A manual choice exists because which print flow a
    /// given D110_M firmware needs can't be known without trying it.
    var variantOverride: NiimbotPrintVariant? {
        didSet { UserDefaults.standard.set(variantOverride?.rawValue, forKey: Keys.variant) }
    }

    /// Brand logos, saved once per brand and drawn on every label of that brand when the QR code
    /// is off.
    let brandLogos = BrandLogoStore()

    private var client: NiimbotBluetoothClient?
    private var katasymbolClient: KatasymbolBluetoothClient?

    private enum Keys {
        static let kind = "labelPrinterKind"
        static let katasymbolSize = "katasymbolLabelSize"
        static let katasymbolDensity = "katasymbolLabelDensity"
        static let size = "niimbotLabelSize"
        static let includeQR = "niimbotLabelIncludeQR"
        static let showSpoolID = "niimbotLabelShowSpoolID"
        static let density = "niimbotLabelDensity"
        static let variant = "niimbotPrintVariant"
        static let serverLabelLength = "serverLabelLengthMm"
    }

    init() {
        let defaults = UserDefaults.standard
        niimbotPrinterName = NiimbotPrinterPreference.savedID == nil ? nil : NiimbotPrinterPreference.savedName ?? "NIIMBOT printer"
        katasymbolPrinterName = KatasymbolPrinterPreference.savedID == nil ? nil : KatasymbolPrinterPreference.savedName ?? "KATASYMBOL printer"
        kind = defaults.string(forKey: Keys.kind).flatMap(LabelPrinterKind.init(rawValue:)) ?? .niimbot
        let savedServerLength = defaults.double(forKey: Keys.serverLabelLength)
        serverLabelLengthMm = savedServerLength > 0 ? savedServerLength : 50.0
        katasymbolLabelSize = Self.katasymbolLabelSizes.first { Self.sizeKey($0) == defaults.string(forKey: Keys.katasymbolSize) } ?? .d110_12x30
        let savedKatasymbolDensity = defaults.integer(forKey: Keys.katasymbolDensity)
        katasymbolDensity = savedKatasymbolDensity == 0 ? KatasymbolE11.defaultDensity : min(max(savedKatasymbolDensity, 1), 7)
        labelSize = Self.labelSizes.first { Self.sizeKey($0) == defaults.string(forKey: Keys.size) } ?? .d110_12x22
        includeQR = defaults.bool(forKey: Keys.includeQR)
        showSpoolID = defaults.bool(forKey: Keys.showSpoolID)
        let savedDensity = defaults.integer(forKey: Keys.density)
        density = savedDensity == 0 ? 3 : min(max(savedDensity, 1), 5)
        variantOverride = defaults.string(forKey: Keys.variant).flatMap(NiimbotPrintVariant.init(rawValue:))
    }

    private static func sizeKey(_ size: LabelSize) -> String {
        "\(size.widthMm)x\(size.lengthMm)"
    }

    var hasPrinter: Bool { printerName != nil }

    // MARK: - Choosing a printer

    func scan() async {
        guard !phase.isBusy else { return }
        phase = .scanning
        LabelPrinterLog.shared.beginRun("Scan for \(kind.logName) printers")
        do {
            switch kind {
            case .niimbot:
                discovered = []
                let client = ensureClient()
                client.setTrace(traceSink())
                discovered = try await client.scan(duration: 6)
            case .katasymbol:
                discoveredKatasymbol = []
                let client = ensureKatasymbolClient()
                client.setTrace(traceSink())
                discoveredKatasymbol = try await client.scan(duration: 6, includeAll: scanAllDevices)
            case .bambuddyServer:
                break
            }
            phase = .idle
        } catch {
            fail(error)
        }
    }

    func choose(_ printer: NiimbotDiscoveredPrinter) {
        NiimbotPrinterPreference.save(printer)
        niimbotPrinterName = printer.name
        if case .failed = phase { phase = .idle }
    }

    func choose(_ printer: KatasymbolDiscoveredPrinter) {
        KatasymbolPrinterPreference.save(printer)
        katasymbolPrinterName = printer.name
        LabelPrinterLog.shared.append("chose printer \(printer.name)")
        if case .failed = phase { phase = .idle }
    }

    func forget() {
        switch kind {
        case .niimbot:
            NiimbotPrinterPreference.forget()
            niimbotPrinterName = nil
            client?.disconnect()
        case .katasymbol:
            KatasymbolPrinterPreference.forget()
            katasymbolPrinterName = nil
            katasymbolClient?.disconnect()
        case .bambuddyServer:
            break
        }
        if case .failed = phase { phase = .idle }
    }

    func updateServerStatus(configured: Bool, tape: String?) {
        serverConfigured = configured
        if let tape, !tape.isEmpty {
            serverTape = tape
        }
    }

    /// The label size that applies to the printer in use.
    var activeLabelSize: LabelSize {
        kind == .katasymbol ? katasymbolLabelSize : labelSize
    }

    func dismissError() {
        if case .failed = phase { phase = .idle }
    }

    // MARK: - Labels

    func options(forSpoolID id: String?) -> SpoolLabelOptions {
        var options = SpoolLabelOptions()
        options.includeQR = includeQR && id != nil
        options.qrPayload = id.map { SpoolLabelContent.spoolDeepLink(id: $0) }
        options.showSpoolID = showSpoolID
        return options
    }

    /// The bitmap that would be printed for `spool`, for the on-screen preview. Without a QR code
    /// the brand goes in a header row, as its saved logo when there is one.
    func previewBitmap(for spool: Spool) -> LabelBitmap {
        let logo: CGImage? = brandLogos.image(forBrand: spool.brand)
        return renderLabel(
            content: SpoolLabelContent(spool: spool),
            options: SpoolLabelRenderer.logoOptions(options(forSpoolID: spool.id), logo: logo),
            logo: logo
        )
    }

    /// Draws a label for the printer in use. A KATASYMBOL E11 prints 11 mm of the tape and feeds the
    /// first and last 2 mm blank, so the design is laid out on 11 mm x (length - 4 mm) and padded with
    /// the blank ends, which keeps every drawn pixel on paper.
    private func renderLabel(content: SpoolLabelContent, options: SpoolLabelOptions, logo: CGImage?) -> LabelBitmap {
        switch kind {
        case .niimbot:
            return SpoolLabelRenderer.render(content: content, size: labelSize, options: options, logo: logo)
        case .katasymbol, .bambuddyServer:
            let design = KatasymbolE11.designSize(forLabelLengthMm: katasymbolLabelSize.lengthMm)
            let size = LabelSize(widthMm: design.widthMm, lengthMm: design.lengthMm)
            return KatasymbolE11.paddedForBlankEnds(SpoolLabelRenderer.render(content: content, size: size, options: options, logo: logo))
        }
    }

    @discardableResult
    func print(spool: Spool, copies: Int = 1) async -> Bool {
        if kind == .bambuddyServer {
            guard !phase.isBusy else { return false }
            guard serverConfigured else {
                phase = .failed(String(localized: "No label printer is configured on your Bambuddy server.", comment: "Server label printer not configured"))
                return false
            }
            guard let action = serverPrintAction else {
                phase = .failed(String(localized: "Not connected to your Bambuddy server.", comment: "Server label printer unavailable"))
                return false
            }
            phase = .connecting
            do {
                phase = .printing(0.05)
                try await action(spool, serverTape, effectiveServerLengthMm) { [weak self] progress in
                    self?.setProgress(progress)
                }
                phase = .idle
                return true
            } catch {
                fail(error)
                return false
            }
        }
        return await printBitmap(previewBitmap(for: spool), copies: copies)
    }

    func printServerTestLabel() async -> Bool {
        guard !phase.isBusy else { return false }
        guard serverConfigured, let action = serverTestAction else {
            phase = .failed(String(localized: "No label printer is configured on your Bambuddy server.", comment: "Server label printer not configured"))
            return false
        }
        phase = .connecting
        do {
            try await action()
            phase = .idle
            return true
        } catch {
            fail(error)
            return false
        }
    }

    /// A sample label, to check the printer, label size and density without picking a spool.
    @discardableResult
    func printTestLabel() async -> Bool {
        if kind == .bambuddyServer {
            return await printServerTestLabel()
        }
        let content = SpoolLabelContent(brand: "NozzleCast", materialLine: "PLA Basic", colorName: "Test Label", spoolID: nil)
        // A sample id so the QR Code switch applies to the test label too: without it the QR could
        // only be tried by printing a real spool.
        let bitmap = renderLabel(
            content: content,
            options: SpoolLabelRenderer.logoOptions(options(forSpoolID: "test"), logo: nil),
            logo: nil
        )
        return await printBitmap(bitmap, copies: 1)
    }

    // MARK: - Printing

    private func printBitmap(_ bitmap: LabelBitmap, copies: Int) async -> Bool {
        guard !phase.isBusy else { return false }
        switch kind {
        case .niimbot: return await printNiimbot(bitmap, copies: copies)
        case .katasymbol: return await printKatasymbol(bitmap, copies: copies)
        case .bambuddyServer: return false
        }
    }

    private func printNiimbot(_ bitmap: LabelBitmap, copies: Int) async -> Bool {
        guard let printerID = NiimbotPrinterPreference.savedID else {
            phase = .failed(String(localized: "No label printer is set up yet.", comment: "Label printing error: no printer chosen"))
            return false
        }
        traceLines = []
        phase = .connecting
        LabelPrinterLog.shared.beginRun("Print on NIIMBOT \(printerName ?? "printer"), \(bitmap.width)x\(bitmap.height) px, \(copies) cop\(copies == 1 ? "y" : "ies")")
        let client = ensureClient()
        let sink = traceSink()
        client.setTrace(sink)
        defer { client.disconnect() }
        do {
            try await client.connect(to: printerID)
            let session = NiimbotSession(link: client, trace: sink)
            phase = .printing(0)
            let options = NiimbotPrintOptions(density: density, variantOverride: variantOverride)
            let page = NiimbotPrintPage(image: NiimbotImageEncoder.encode(bitmap), copies: max(copies, 1))
            lastReport = try await session.print(pages: [page], options: options, progress: { [weak self] value in
                Task { @MainActor in self?.setProgress(value) }
            })
            phase = .idle
            return true
        } catch {
            fail(error)
            return false
        }
    }

    private func printKatasymbol(_ bitmap: LabelBitmap, copies: Int) async -> Bool {
        guard let printerID = KatasymbolPrinterPreference.savedID else {
            phase = .failed(String(localized: "No label printer is set up yet.", comment: "Label printing error: no printer chosen"))
            return false
        }
        traceLines = []
        phase = .connecting
        LabelPrinterLog.shared.beginRun("Print on KATASYMBOL \(printerName ?? "printer"), \(bitmap.width)x\(bitmap.height) px, \(copies) cop\(copies == 1 ? "y" : "ies"), tape length \(katasymbolLabelSize.lengthMm) mm")
        let client = ensureKatasymbolClient()
        let sink = traceSink()
        client.setTrace(sink)
        defer { client.disconnect() }
        do {
            try await client.connect(to: printerID)
            let session = KatasymbolSession(link: client, log: sink)
            phase = .printing(0)
            let options = KatasymbolPrintOptions(density: katasymbolDensity, lengthMm: katasymbolLabelSize.lengthMm, copies: max(copies, 1))
            try await session.print(bitmap: bitmap, options: options, progress: { [weak self] value in
                Task { @MainActor in self?.setProgress(value) }
            })
            phase = .idle
            return true
        } catch {
            fail(error)
            return false
        }
    }

    private func ensureKatasymbolClient() -> KatasymbolBluetoothClient {
        if let katasymbolClient { return katasymbolClient }
        let created = KatasymbolBluetoothClient()
        katasymbolClient = created
        return created
    }

    private func ensureClient() -> NiimbotBluetoothClient {
        if let client { return client }
        let created = NiimbotBluetoothClient()
        client = created
        return created
    }

    /// Where the printer code reports each step. Lines go to the on-disk debug log in call order, from
    /// whichever thread they arrive on, and to the on-screen trace on the main actor.
    private func traceSink() -> @Sendable (String) -> Void {
        { [weak self] line in
            LabelPrinterLog.shared.append(line)
            AppLog.labelPrinter.debug("\(line, privacy: .public)")
            Task { @MainActor in self?.showTrace(line) }
        }
    }

    private func showTrace(_ line: String) {
        traceLines.append(line)
        if traceLines.count > 400 { traceLines.removeFirst(traceLines.count - 400) }
    }

    private func appendTrace(_ line: String) {
        LabelPrinterLog.shared.append(line)
        AppLog.labelPrinter.debug("\(line, privacy: .public)")
        showTrace(line)
    }

    private func setProgress(_ value: Double) {
        // A late progress update must not undo a failure or a finished print.
        if case .printing = phase { phase = .printing(value) }
    }

    private func fail(_ error: Error) {
        let message: String
        if let localized = (error as? LocalizedError)?.errorDescription {
            message = localized
        } else if let niimbot = error as? NiimbotError {
            message = niimbot.description
        } else {
            message = error.localizedDescription
        }
        appendTrace("error: \(message)")
        phase = .failed(message)
    }
}
