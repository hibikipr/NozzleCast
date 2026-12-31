import KatasymbolLabel
import NiimbotLabel
import SwiftUI
import UIKit

/// Pick the label printer (NIIMBOT or KATASYMBOL) and label size, and troubleshoot: a test label,
/// which print flow to use, and the debug log.
struct LabelPrinterSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(NCAppearance.storageKey) private var appearance: NCAppearance = .system

    var body: some View {
        @Bindable var model = store.labelPrinter
        NavigationStack {
            List {
                kindSection(model)
                if model.kind == .bambuddyServer {
                    serverPrinterSection(model)
                } else {
                    printerSection(model)
                    labelSection(model: model)
                    if !model.brandLogos.brands.isEmpty {
                        brandLogosSection(model.brandLogos)
                    }
                    troubleshootingSection(model: model)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(NCColor.canvasBackground.ignoresSafeArea())
            .navigationTitle("Label Printer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(appearance.colorScheme)
        .task { await store.refreshServerLabelPrinterStatus() }
    }

    // MARK: - Bambuddy Server Printer (Brother QL)

    private func serverPrinterSection(_ model: LabelPrinterModel) -> some View {
        @Bindable var model = model
        return Group {
            Section {
                HStack {
                    Text("Status", comment: "Server label printer status row").foregroundStyle(NCColor.textPrimary)
                    Spacer()
                    Text(model.serverConfigured
                         ? String(localized: "Configured", comment: "Server label printer configured")
                         : String(localized: "Not Configured", comment: "Server label printer not configured"))
                    .foregroundStyle(model.serverConfigured ? NCColor.statusPrinting : NCColor.statusWarning)
                }
                HStack {
                    Text("Tape", comment: "Server label printer tape row").foregroundStyle(NCColor.textPrimary)
                    Spacer()
                    Text("\(model.serverTape) mm").foregroundStyle(NCColor.textSecondary)
                }
                if model.isServerDieCutTape {
                    HStack {
                        Text("Label Length", comment: "Server label printer length row").foregroundStyle(NCColor.textPrimary)
                        Spacer()
                        Text("\(Int(model.effectiveServerLengthMm)) mm (Die-cut)").foregroundStyle(NCColor.textSecondary)
                    }
                } else {
                    Picker(selection: $model.serverLabelLengthMm) {
                        ForEach(LabelPrinterModel.serverLengthOptions, id: \.self) { length in
                            Text("\(Int(length)) mm").tag(length)
                        }
                    } label: {
                        Text("Label Length", comment: "Server label printer length picker").foregroundStyle(NCColor.textPrimary)
                    }
                    .tint(NCColor.accentLight)
                }
                Button {
                    Task { await store.refreshServerLabelPrinterStatus() }
                } label: {
                    Text("Refresh Server Status", comment: "Server label printer refresh button")
                }
                .tint(NCColor.accentLight)
                Button {
                    Task { await model.printServerTestLabel() }
                } label: {
                    HStack {
                        Text("Print Test Label", comment: "Label printer: print a sample label")
                        Spacer()
                        if model.phase.isBusy { ProgressView() }
                    }
                }
                .disabled(!model.serverConfigured || model.phase.isBusy)
                .tint(NCColor.accentLight)
                if case .failed(let message) = model.phase {
                    Text(message).foregroundStyle(NCColor.statusWarning)
                }
            } header: {
                Text("Bambuddy Server Printer", comment: "Server label printer section header")
            } footer: {
                Text("Configure your network Brother QL printer in Bambuddy Settings → Label Printer. Labels are rendered and printed directly by your server.", comment: "Server label printer footer")
            }
        }
    }

    // MARK: - Printer type

    private func kindSection(_ model: LabelPrinterModel) -> some View {
        @Bindable var model = model
        return Section {
            Picker(selection: $model.kind) {
                ForEach(LabelPrinterKind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            } label: {
                Text("Printer Type", comment: "Label printer setting: which brand of printer").foregroundStyle(NCColor.textPrimary)
            }
            .tint(NCColor.accentLight)
            .disabled(model.phase.isBusy)
        } footer: {
            if model.kind == .katasymbol {
                Text("KATASYMBOL support is experimental and hasn't been tested on every model yet. If printing fails, open Troubleshooting and share the Debug Log.", comment: "Label printer settings footer: KATASYMBOL is experimental")
            } else if model.kind == .bambuddyServer {
                Text("Sends print jobs to the network Brother QL printer configured on your Bambuddy server.", comment: "Label printer settings footer: server printer")
            }
        }
    }

    // MARK: - Printer

    private func printerSection(_ model: LabelPrinterModel) -> some View {
        Section {
            HStack {
                Text("Printer").foregroundStyle(NCColor.textPrimary)
                Spacer()
                Text(model.printerName ?? String(localized: "None", comment: "Label printer setting value: no printer chosen"))
                    .foregroundStyle(NCColor.textSecondary)
            }
            Button {
                Task { await model.scan() }
            } label: {
                HStack {
                    Text(model.hasPrinter
                         ? String(localized: "Choose a Different Printer", comment: "Label printer: scan again")
                         : String(localized: "Find Printer", comment: "Label printer: scan for printers"))
                    Spacer()
                    if model.phase == .scanning { ProgressView() }
                }
            }
            .disabled(model.phase.isBusy)
            .tint(NCColor.accentLight)

            if model.kind == .niimbot {
                ForEach(model.discovered) { printer in
                    Button {
                        model.choose(printer)
                    } label: {
                        HStack {
                            Text(printer.name).foregroundStyle(NCColor.textPrimary)
                            Spacer()
                            if NiimbotPrinterPreference.savedID == printer.id {
                                Image(systemName: "checkmark").foregroundStyle(NCColor.accentLight)
                            }
                        }
                    }
                }
            } else {
                ForEach(model.discoveredKatasymbol) { printer in
                    Button {
                        model.choose(printer)
                    } label: {
                        HStack {
                            Text(printer.name).foregroundStyle(NCColor.textPrimary)
                            Spacer()
                            if KatasymbolPrinterPreference.savedID == printer.id {
                                Image(systemName: "checkmark").foregroundStyle(NCColor.accentLight)
                            }
                        }
                    }
                }
            }

            if model.hasPrinter {
                Button(role: .destructive) {
                    model.forget()
                } label: {
                    Text("Forget Printer", comment: "Label printer: remove the saved printer")
                }
            }
            if case .failed(let message) = model.phase {
                Text(message).foregroundStyle(NCColor.statusWarning)
            }
        } header: {
            Text("Printer", comment: "Label printer settings section")
        } footer: {
            if model.kind == .katasymbol {
                Text("Turn the printer on and bring it close, then tap Find Printer. Close the Katasymbol or SUPRINT app first: the printer connects to one app at a time. NozzleCast asks for Bluetooth access the first time.", comment: "Label printer settings footer for KATASYMBOL printers")
            } else {
                Text("Turn the printer on and bring it close, then tap Find Printer. NozzleCast asks for Bluetooth access the first time.", comment: "Label printer settings footer")
            }
        }
    }

    // MARK: - Label

    private func labelSection(model: LabelPrinterModel) -> some View {
        @Bindable var model = model
        return Section {
            if model.kind == .katasymbol {
                Picker(selection: $model.katasymbolLabelSize) {
                    ForEach(LabelPrinterModel.katasymbolLabelSizes, id: \.self) { size in
                        Text(size.displayName).tag(size)
                    }
                } label: {
                    Text("Label Size", comment: "Label printer setting").foregroundStyle(NCColor.textPrimary)
                }
                .tint(NCColor.accentLight)
            } else {
                Picker(selection: $model.labelSize) {
                    ForEach(LabelPrinterModel.labelSizes, id: \.self) { size in
                        Text(size.displayName).tag(size)
                    }
                } label: {
                    Text("Label Size", comment: "Label printer setting").foregroundStyle(NCColor.textPrimary)
                }
                .tint(NCColor.accentLight)
            }

            Toggle(isOn: $model.includeQR) {
                Text("QR Code", comment: "Label printer setting").foregroundStyle(NCColor.textPrimary)
            }
            .tint(NCColor.accent)
            Toggle(isOn: $model.showSpoolID) {
                Text("Spool Number", comment: "Label printer setting: print #id on the label").foregroundStyle(NCColor.textPrimary)
            }
            .tint(NCColor.accent)
            if model.kind == .katasymbol {
                Stepper(value: $model.katasymbolDensity, in: 1...7) {
                    HStack {
                        Text("Print Density", comment: "Label printer setting").foregroundStyle(NCColor.textPrimary)
                        Spacer()
                        Text("\(model.katasymbolDensity)").foregroundStyle(NCColor.textSecondary)
                    }
                }
            } else {
                Stepper(value: $model.density, in: 1...5) {
                    HStack {
                        Text("Print Density", comment: "Label printer setting").foregroundStyle(NCColor.textPrimary)
                        Spacer()
                        Text("\(model.density)").foregroundStyle(NCColor.textSecondary)
                    }
                }
            }
        } header: {
            Text("Label", comment: "Label printer settings section")
        } footer: {
            Text("The QR code opens the spool in NozzleCast. It needs room, so it is left off when the label is too small for a scannable code. Without it, the brand's logo goes at the top right: add one from a spool's Label section.", comment: "Label printer settings footer")
        }
    }

    // MARK: - Brand logos

    private func brandLogosSection(_ logos: BrandLogoStore) -> some View {
        Section {
            ForEach(logos.brands.sorted { $0.value.localizedStandardCompare($1.value) == .orderedAscending }, id: \.key) { entry in
                HStack(spacing: 12) {
                    if let image = logos.image(forBrand: entry.value) {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 64, height: 24)
                            .padding(4)
                            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white))
                    }
                    Text(entry.value).foregroundStyle(NCColor.textPrimary)
                }
            }
            .onDelete { offsets in
                let sorted = logos.brands.sorted { $0.value.localizedStandardCompare($1.value) == .orderedAscending }
                for index in offsets { logos.remove(key: sorted[index].key) }
            }
        } header: {
            Text("Brand Logos", comment: "Label printer settings section: saved brand logos")
        } footer: {
            Text("Each logo is saved once and used on every label of that brand. Swipe to remove one.", comment: "Label printer settings footer for brand logos")
        }
    }

    // MARK: - Troubleshooting

    private func troubleshootingSection(model: LabelPrinterModel) -> some View {
        @Bindable var model = model
        return Section {
            Button {
                Task { await model.printTestLabel() }
            } label: {
                HStack {
                    Text("Print Test Label", comment: "Label printer: print a sample label")
                    Spacer()
                    if model.phase.isBusy && model.phase != .scanning { ProgressView() }
                }
            }
            .disabled(!model.hasPrinter || model.phase.isBusy)
            .tint(NCColor.accentLight)

            if model.kind == .niimbot {
                Picker(selection: $model.variantOverride) {
                    Text("Automatic", comment: "Label printer print flow: chosen from what the printer reports").tag(NiimbotPrintVariant?.none)
                    ForEach([NiimbotPrintVariant.b1, .d110mV4, .d110], id: \.self) { variant in
                        Text(Self.title(for: variant)).tag(NiimbotPrintVariant?.some(variant))
                    }
                } label: {
                    Text("Print Flow", comment: "Label printer setting: which command sequence to use").foregroundStyle(NCColor.textPrimary)
                }
                .tint(NCColor.accentLight)

                if let report = model.lastReport {
                    HStack {
                        Text("Last Print Used", comment: "Label printer: the print flow the last print used").foregroundStyle(NCColor.textPrimary)
                        Spacer()
                        Text(Self.title(for: report.variant) + (report.variantOverridden ? " ✎" : ""))
                            .foregroundStyle(NCColor.textSecondary)
                    }
                }
            } else {
                Toggle(isOn: $model.scanAllDevices) {
                    Text("Show All Bluetooth Devices", comment: "Label printer setting: list every named device when scanning").foregroundStyle(NCColor.textPrimary)
                }
                .tint(NCColor.accent)
            }
            NavigationLink {
                LabelPrinterLogView()
            } label: {
                Text("Debug Log", comment: "Label printer: the saved log of printer activity").foregroundStyle(NCColor.textPrimary)
            }
        } header: {
            Text("Troubleshooting", comment: "Label printer settings section")
        } footer: {
            if model.kind == .katasymbol {
                Text("If a label doesn't print, tap Print Test Label, then open Debug Log and share it with the developer. TestFlight feedback can't include it, so attach the shared file to your report.", comment: "Label printer settings footer for KATASYMBOL printers")
            } else {
                Text("If labels come out blank or the printer stops partway, try a different print flow, then share the Debug Log.", comment: "Label printer settings footer")
            }
        }
    }

    private static func title(for variant: NiimbotPrintVariant) -> String {
        switch variant {
        case .b1: return "B1"
        case .d110mV4: return "D110 M v4"
        case .d110: return "D110"
        }
    }
}

/// Everything the label printer code logged, kept across launches: Bluetooth steps, the frames sent
/// to and received from the printer, and errors. Shareable as a text file, because TestFlight feedback
/// has no room for logs.
private struct LabelPrinterLogView: View {
    @State private var text = ""
    @State private var exportURL: URL?
    @State private var confirmClear = false

    var body: some View {
        ScrollView {
            Text(text.isEmpty ? String(localized: "Nothing has been logged yet. Find a printer or print a test label first.", comment: "Label printer debug log: empty") : text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(NCColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(16)
        }
        .background(NCColor.canvasBackground.ignoresSafeArea())
        .navigationTitle("Debug Log")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .refreshable { reload() }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label("Share Log", systemImage: "square.and.arrow.up")
                    }
                }
                Button {
                    UIPasteboard.general.string = LabelPrinterLog.shared.text()
                } label: {
                    Label("Copy Log", systemImage: "doc.on.doc")
                }
                Button(role: .destructive) {
                    confirmClear = true
                } label: {
                    Label("Clear Log", systemImage: "trash")
                }
            }
        }
        .confirmationDialog("Clear the debug log?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear Log", role: .destructive) {
                LabelPrinterLog.shared.clear()
                text = ""
                exportURL = nil
            }
        }
    }

    private func reload() {
        text = LabelPrinterLog.shared.text()
        exportURL = text.isEmpty ? nil : LabelPrinterLog.shared.exportFile()
    }
}
