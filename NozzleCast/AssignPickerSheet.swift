import SwiftUI
import NozzleCastShared

struct AssignPickerSheet: View {
    var spool: Spool
    var onFinished: () -> Void

    @Environment(AppStore.self) private var store
    @AppStorage(NCAppearance.storageKey) private var appearance: NCAppearance = .system
    @State private var selectedPrinterID: String?
    @State private var pendingAssignment: PendingAssignment?
    @State private var showMismatchWarning = false
    @State private var showReplaceConfirmation = false

    /// With one printer there's nothing to choose, so the sheet opens on its slots.
    private var hasSinglePrinter: Bool { store.printers.count == 1 }

    private struct PendingAssignment {
        var printerID: String
        var amsIndex: Int
        var trayIndex: Int
        var trayMaterial: String
        var slotLabel: String
        /// The other spool assigned to the chosen slot, which the assignment sends back to storage.
        var occupantName: String? = nil
    }

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(NCColor.textTertiary.opacity(0.35))
                .frame(width: 36, height: 5)
                .padding(.top, 10)
                .padding(.bottom, 16)

            if let printerID = selectedPrinterID ?? (hasSinglePrinter ? store.printers.first?.id : nil) {
                slotStep(printerID: printerID)
            } else {
                printerStep
            }
        }
        .background(NCColor.canvasBackground.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(24)
        .presentationDragIndicator(.hidden)
        .preferredColorScheme(appearance.colorScheme)
        .alert("Material Mismatch", isPresented: $showMismatchWarning, presenting: pendingAssignment) { pending in
            Button("Cancel", role: .cancel) {}
            Button("Assign Anyway") {
                performAssign(printerID: pending.printerID, amsIndex: pending.amsIndex, trayIndex: pending.trayIndex)
            }
        } message: { pending in
            Text(
                "The selected spool's material \"\(spool.material)\" doesn't match the tray material \"\(pending.trayMaterial)\" for \(pending.slotLabel). Your server will also set this slot's filament settings on the printer to match the spool, so the printer will treat the slot as \"\(spool.material)\" even though the filament loaded there is unchanged. Assign anyway?",
                comment: "Material mismatch confirmation when assigning a spool whose material differs from what the printer reports for that AMS slot"
            )
        }
        .alert(
            Text("Replace \(pendingAssignment?.occupantName ?? "") in \(pendingAssignment?.slotLabel ?? "")?", comment: "Confirmation title when assigning a spool to an AMS slot another spool is assigned to: the other spool's name and the slot"),
            isPresented: $showReplaceConfirmation,
            presenting: pendingAssignment
        ) { pending in
            Button("Cancel", role: .cancel) {}
            Button(String(localized: "Replace", comment: "Confirms assigning a spool to an AMS slot in place of the spool assigned there")) {
                performAssign(printerID: pending.printerID, amsIndex: pending.amsIndex, trayIndex: pending.trayIndex)
            }
        } message: { _ in
            Text("The spool assigned there now goes back to storage, and your server sends this spool's filament settings to the printer for that slot.", comment: "Confirmation message when assigning a spool to an AMS slot another spool is assigned to")
        }
    }

    private func attemptAssign(printerID: String, unit: AMSUnit, tray: AMSTray, slotLabel: String) {
        let occupant = store.spool(tray.spoolID)
        let rawMaterial = tray.rawMaterialLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        let existingMaterial = (rawMaterial?.isEmpty == false ? rawMaterial : nil) ?? occupant?.material
        if (tray.isLoaded || occupant != nil), let existingMaterial, !MaterialFamily.same(existingMaterial, spool.material) {
            pendingAssignment = PendingAssignment(
                printerID: printerID,
                amsIndex: unit.index,
                trayIndex: tray.trayIndex,
                trayMaterial: existingMaterial,
                slotLabel: slotLabel
            )
            showMismatchWarning = true
        } else if let occupant, occupant.id != spool.id {
            pendingAssignment = PendingAssignment(
                printerID: printerID,
                amsIndex: unit.index,
                trayIndex: tray.trayIndex,
                trayMaterial: existingMaterial ?? occupant.material,
                slotLabel: slotLabel,
                occupantName: "\(occupant.materialWithSubtype) \(occupant.colorName)"
            )
            showReplaceConfirmation = true
        } else {
            performAssign(printerID: printerID, amsIndex: unit.index, trayIndex: tray.trayIndex)
        }
    }

    private func performAssign(printerID: String, amsIndex: Int, trayIndex: Int) {
        store.assign(spoolID: spool.id, toPrinter: printerID, amsIndex: amsIndex, trayIndex: trayIndex)
        onFinished()
    }

    private var printerStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose a Printer")
                .ncFont(size: 17, weight: .bold, relativeTo: .headline)
                .padding(.horizontal, 20)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(store.printers) { printer in
                        Button {
                            selectedPrinterID = printer.id
                        } label: {
                            HStack(spacing: 12) {
                                PrinterThumbnailImage(assetName: printer.imageAssetName)
                                    .frame(width: 30, height: 30)
                                    .padding(4)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(NCColor.printerWell))
                                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(NCColor.printerWellBorder, lineWidth: 1))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(printer.name)
                                        .ncFont(size: 15, weight: .semibold, relativeTo: .subheadline)
                                        .foregroundStyle(NCColor.textPrimary)
                                    Text(printer.model)
                                        .ncFont(size: 12, relativeTo: .caption)
                                        .foregroundStyle(NCColor.textTertiary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(NCColor.textTertiary)
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                        }
                        .buttonStyle(.plain)
                        Divider().overlay(NCColor.settingsSeparator.opacity(0.65)).padding(.leading, 20)
                    }
                }
            }
        }
    }

    private func slotStep(printerID: String) -> some View {
        let printer = store.printer(printerID)
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                if !hasSinglePrinter {
                    Button {
                        selectedPrinterID = nil
                    } label: {
                        Image(systemName: "chevron.left")
                            .foregroundStyle(NCColor.textSecondary)
                    }
                    .accessibilityLabel(Text("Back", comment: "Accessibility label for returning to printer selection"))
                }
                Text("\(printer?.name ?? String(localized: "Printer", comment: "Fallback name for a printer with no known name")) · Choose a Slot", comment: "Sheet title: printer name and 'Choose a Slot'")
                    .ncFont(size: 17, weight: .bold, relativeTo: .headline)
            }
            .padding(.horizontal, 20)

            if let printer, printer.lacksDeveloperMode {
                Label {
                    Text("Developer LAN mode is off on this printer. Assigning still saves, but the printer will reject the slot settings your server sends and show an \"MQTT command verification failed\" error.", comment: "Assign sheet note for a printer without Developer LAN mode")
                } icon: {
                    Image(systemName: "lock.fill")
                }
                .ncFont(size: 12, relativeTo: .caption)
                .foregroundStyle(NCColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
            }

            if let printer, printer.amsUnits.isEmpty {
                Text("This printer has no AMS units.")
                    .ncFont(size: 13, relativeTo: .footnote)
                    .foregroundStyle(NCColor.textTertiary)
                    .padding(.horizontal, 20)
            }

            let standardUnitOrder = Dictionary(uniqueKeysWithValues: (printer?.amsUnits ?? []).filter(\.isRegular).enumerated().map { ($1.id, $0) })
            let isDualNozzle = printer?.isDualNozzle ?? false
            let suggested = Set(store.suggestedSlots(for: spool).filter { $0.printerID == printerID }.map { "\($0.amsIndex)-\($0.trayIndex)" })

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(printer?.amsUnits ?? []) { unit in
                        let unitLabel = unit.displayName(position: standardUnitOrder[unit.id] ?? 0)
                        VStack(alignment: .leading, spacing: 8) {
                            let nozzleSide = isDualNozzle ? unit.feedsRightNozzle : nil
                            if (printer?.amsUnits.count ?? 0) > 1 || nozzleSide != nil {
                                HStack(spacing: 6) {
                                    Text(unitLabel)
                                        .ncFont(size: 11, weight: .semibold, relativeTo: .caption2)
                                        .foregroundStyle(NCColor.textTertiary)
                                    // Same pill as the printer screen's AMS section.
                                    if let feedsRight = nozzleSide {
                                        InfoPill(
                                            icon: feedsRight ? "arrow.right" : "arrow.left",
                                            text: feedsRight
                                                ? String(localized: "R", comment: "Right nozzle, in a temperature chip")
                                                : String(localized: "L", comment: "Left nozzle, in a temperature chip")
                                        )
                                    }
                                }
                            }
                            LazyVGrid(columns: AMSSlotGrid.columns, spacing: 8) {
                                ForEach(unit.trays) { tray in
                                    Button {
                                        attemptAssign(printerID: printerID, unit: unit, tray: tray, slotLabel: unitLabel)
                                    } label: {
                                        AMSSlotCard(spool: store.spool(tray.spoolID), slotIndex: tray.trayIndex, tray: tray, fillsWidth: true)
                                            .overlay(alignment: .top) {
                                                if suggested.contains(tray.id) {
                                                    Text("Suggested", comment: "Badge on the AMS slot that looks like where the spool being assigned is loaded")
                                                        .ncFont(size: 9.5, weight: .bold, relativeTo: .caption2)
                                                        .foregroundStyle(NCColor.onAccent)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(Capsule().fill(NCColor.accent))
                                                        .offset(y: -7)
                                                }
                                            }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                // Room for a "Suggested" badge on the first row, which sits above its card.
                .padding(.top, 8)
            }

            Spacer()
        }
    }
}
