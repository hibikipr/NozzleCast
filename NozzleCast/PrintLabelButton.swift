import SwiftUI

/// "Print Label" for one spool: prints straight away when a printer is set up, otherwise opens the
/// label printer setup. Shows connect / print progress and the last error. Shared by the spool
/// screen, the scan result and the SpoolBuddy card.
struct PrintLabelButton: View {
    @Environment(AppStore.self) private var store
    let spool: Spool

    @State private var showSetup = false

    var body: some View {
        let model = store.labelPrinter
        VStack(spacing: 6) {
            Button {
                if model.hasPrinter {
                    Task { await model.print(spool: spool) }
                } else {
                    showSetup = true
                }
            } label: {
                HStack(spacing: 8) {
                    if model.phase.isBusy { ProgressView() }
                    Label(title(model), systemImage: model.hasPrinter ? "printer.fill" : "printer")
                }
                .ncFont(size: 14, weight: .semibold, relativeTo: .subheadline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
            }
            .buttonStyle(.plain)
            .foregroundStyle(NCColor.accentLight)
            .disabled(model.phase.isBusy)

            if case .failed(let message) = model.phase {
                Text(message)
                    .ncFont(size: 12.5, relativeTo: .caption)
                    .foregroundStyle(NCColor.statusWarning)
                    .multilineTextAlignment(.center)
            }
        }
        .sheet(isPresented: $showSetup) { LabelPrinterSheet() }
    }

    private func title(_ model: LabelPrinterModel) -> String {
        guard model.hasPrinter else {
            return String(localized: "Set Up Label Printer", comment: "Spool screen button: choose a label printer first")
        }
        switch model.phase {
        case .connecting:
            return String(localized: "Connecting…", comment: "Label printing: connecting to the printer")
        case .printing(let progress):
            return String(localized: "Printing… \(Int(progress * 100))%", comment: "Label printing: progress percent")
        case .scanning, .idle, .failed:
            return String(localized: "Print Label", comment: "Spool screen button: print this spool's label")
        }
    }
}
