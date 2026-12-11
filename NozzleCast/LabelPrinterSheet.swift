import NiimbotLabel
import SwiftUI
import UIKit

/// Pick the NIIMBOT printer and label size, and troubleshoot: a test label, which print flow to
/// use, and the log of the last print.
struct LabelPrinterSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(NCAppearance.storageKey) private var appearance: NCAppearance = .system

    var body: some View {
        @Bindable var model = store.labelPrinter
        NavigationStack {
            List {
                printerSection(model)
                labelSection(model: model)
                if !model.brandLogos.brands.isEmpty {
                    brandLogosSection(model.brandLogos)
                }
                troubleshootingSection(model: model)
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
            Text("Turn the printer on and bring it close, then tap Find Printer. NozzleCast asks for Bluetooth access the first time.", comment: "Label printer settings footer")
        }
    }

    // MARK: - Label

    private func labelSection(model: LabelPrinterModel) -> some View {
        @Bindable var model = model
        return Section {
            Picker(selection: $model.labelSize) {
                ForEach(LabelPrinterModel.labelSizes, id: \.self) { size in
                    Text(size.displayName).tag(size)
                }
            } label: {
                Text("Label Size", comment: "Label printer setting").foregroundStyle(NCColor.textPrimary)
            }
            .tint(NCColor.accentLight)

            Toggle(isOn: $model.includeQR) {
                Text("QR Code", comment: "Label printer setting").foregroundStyle(NCColor.textPrimary)
            }
            .tint(NCColor.accent)
            Toggle(isOn: $model.showSpoolID) {
                Text("Spool Number", comment: "Label printer setting: print #id on the label").foregroundStyle(NCColor.textPrimary)
            }
            .tint(NCColor.accent)
            Stepper(value: $model.density, in: 1...5) {
                HStack {
                    Text("Print Density", comment: "Label printer setting").foregroundStyle(NCColor.textPrimary)
                    Spacer()
                    Text("\(model.density)").foregroundStyle(NCColor.textSecondary)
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
            if !model.traceLines.isEmpty {
                NavigationLink {
                    LabelPrinterLogView(lines: model.traceLines)
                } label: {
                    Text("Print Log", comment: "Label printer: the log of the last print").foregroundStyle(NCColor.textPrimary)
                }
            }
        } header: {
            Text("Troubleshooting", comment: "Label printer settings section")
        } footer: {
            Text("If labels come out blank or the printer stops partway, try a different print flow, then copy the log from Print Log.", comment: "Label printer settings footer")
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

/// The frames sent to and received from the printer during the last print.
private struct LabelPrinterLogView: View {
    let lines: [String]

    var body: some View {
        ScrollView {
            Text(lines.joined(separator: "\n"))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(NCColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(16)
        }
        .background(NCColor.canvasBackground.ignoresSafeArea())
        .navigationTitle("Print Log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    UIPasteboard.general.string = lines.joined(separator: "\n")
                } label: {
                    Label("Copy Log", systemImage: "doc.on.doc")
                }
            }
        }
    }
}
