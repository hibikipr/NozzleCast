import CoreGraphics
import Foundation
import NiimbotLabel
import Observation
import os

/// Everything the UI needs to print spool labels on a NIIMBOT printer: which printer, label size and
/// print settings, the current state, and the "render, connect, print" run itself. Held by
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

    private(set) var phase: Phase = .idle
    private(set) var discovered: [NiimbotDiscoveredPrinter] = []
    private(set) var printerName: String?
    private(set) var lastReport: NiimbotPrintReport?
    /// Every frame sent and received during the last print, as hex, for troubleshooting on a real
    /// printer. Holds no personal data: only the print commands and the printer's replies.
    private(set) var traceLines: [String] = []

    var labelSize: LabelSize {
        didSet { UserDefaults.standard.set(Self.sizeKey(labelSize), forKey: Keys.size) }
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

    private enum Keys {
        static let size = "niimbotLabelSize"
        static let includeQR = "niimbotLabelIncludeQR"
        static let showSpoolID = "niimbotLabelShowSpoolID"
        static let density = "niimbotLabelDensity"
        static let variant = "niimbotPrintVariant"
    }

    init() {
        let defaults = UserDefaults.standard
        printerName = NiimbotPrinterPreference.savedID == nil ? nil : NiimbotPrinterPreference.savedName ?? "NIIMBOT printer"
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
        discovered = []
        do {
            discovered = try await ensureClient().scan(duration: 6)
            phase = .idle
        } catch {
            fail(error)
        }
    }

    func choose(_ printer: NiimbotDiscoveredPrinter) {
        NiimbotPrinterPreference.save(printer)
        printerName = printer.name
        if case .failed = phase { phase = .idle }
    }

    func forget() {
        NiimbotPrinterPreference.forget()
        printerName = nil
        client?.disconnect()
        if case .failed = phase { phase = .idle }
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
        return SpoolLabelRenderer.render(
            content: SpoolLabelContent(spool: spool),
            size: labelSize,
            options: SpoolLabelRenderer.logoOptions(options(forSpoolID: spool.id), logo: logo),
            logo: logo
        )
    }

    @discardableResult
    func print(spool: Spool, copies: Int = 1) async -> Bool {
        await printBitmap(previewBitmap(for: spool), copies: copies)
    }

    /// A sample label, to check the printer, label size and density without picking a spool.
    @discardableResult
    func printTestLabel() async -> Bool {
        let content = SpoolLabelContent(brand: "NozzleCast", materialLine: "PLA Basic", colorName: "Test Label", detail: nil, spoolID: nil)
        // A sample id so the QR Code switch applies to the test label too: without it the QR could
        // only be tried by printing a real spool.
        let bitmap = SpoolLabelRenderer.render(
            content: content,
            size: labelSize,
            options: SpoolLabelRenderer.logoOptions(options(forSpoolID: "test"), logo: nil)
        )
        return await printBitmap(bitmap, copies: 1)
    }

    // MARK: - Printing

    private func printBitmap(_ bitmap: LabelBitmap, copies: Int) async -> Bool {
        guard !phase.isBusy else { return false }
        guard let printerID = NiimbotPrinterPreference.savedID else {
            phase = .failed(String(localized: "No label printer is set up yet.", comment: "Label printing error: no printer chosen"))
            return false
        }
        traceLines = []
        phase = .connecting
        let client = ensureClient()
        client.setTrace { [weak self] line in
            Task { @MainActor in self?.appendTrace(line) }
        }
        defer { client.disconnect() }
        do {
            try await client.connect(to: printerID)
            let session = NiimbotSession(link: client, trace: { [weak self] line in
                Task { @MainActor in self?.appendTrace(line) }
            })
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

    private func ensureClient() -> NiimbotBluetoothClient {
        if let client { return client }
        let created = NiimbotBluetoothClient()
        client = created
        return created
    }

    private func appendTrace(_ line: String) {
        AppLog.labelPrinter.debug("\(line, privacy: .public)")
        traceLines.append(line)
        if traceLines.count > 400 { traceLines.removeFirst(traceLines.count - 400) }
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
