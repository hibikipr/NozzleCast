import AppIntents
import SwiftUI
import NozzleCastShared

/// What a scanned spool label opens: a read-only card that says which spool this is, how much is
/// left, and where it is, with the two things you usually do with a spool in hand: reorder it and
/// put it in an AMS slot. Editing the record is one tap away, behind Edit.
///
/// An empty spool leads with archiving and reordering instead, and assigning it is demoted,
/// because assigning makes Bambuddy send the spool's filament settings to the printer.
struct SpoolCardSheet: View {
    let spool: Spool

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(NCAppearance.storageKey) private var appearance: NCAppearance = .system

    @State private var isEditing = false
    @State private var isPickingSlot = false
    @State private var pendingSuggestion: SlotCandidate?

    init(spool: Spool) {
        self.spool = spool
    }

    /// The live spool, active or archived, so the card follows changes made while it's open
    /// (`spool` is the snapshot it was opened with).
    private var current: Spool { store.spool(spool.id) ?? store.archivedSpool(spool.id) ?? spool }

    private var isEmpty: Bool { !current.isArchived && current.remainingPercent <= 0 }

    private var amsLocation: (printerID: String, amsIndex: Int, trayIndex: Int)? {
        guard !current.isArchived, case .ams(let printerID, let amsIndex, let trayIndex) = current.location else { return nil }
        return (printerID, amsIndex, trayIndex)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    identityHeader
                    stockSection
                    locationSection
                    if !current.isArchived {
                        PrintLabelButton(spool: current)
                    }
                    SpoolPrinterProfilesSection(spool: current)
                    SpoolUsageSection(spoolID: spool.id)
                }
                .padding(16)
                .padding(.bottom, 40)
            }
            .background(NCColor.canvasBackground.ignoresSafeArea())
            .navigationTitle(Text("Spool", comment: "Title of the read-only spool card a scanned label opens"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text("Done", comment: "Closes the spool card")
                    }
                }
                if !current.isArchived {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            isEditing = true
                        } label: {
                            Text("Edit", comment: "Opens the spool's edit form from the spool card")
                        }
                    }
                }
            }
        }
        .preferredColorScheme(appearance.colorScheme)
        .sheet(isPresented: $isEditing) {
            EditSpoolSheet(spool: current)
        }
        .sheet(isPresented: $isPickingSlot) {
            AssignPickerSheet(spool: current) {
                isPickingSlot = false
            }
        }
        .confirmationDialog(
            Text("Assign to this slot?", comment: "Spool card: confirm assigning the spool to the suggested AMS slot"),
            isPresented: Binding(
                get: { pendingSuggestion != nil },
                set: { if !$0 { pendingSuggestion = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingSuggestion
        ) { candidate in
            Button {
                store.assign(spoolID: current.id, toPrinter: candidate.printerID, amsIndex: candidate.amsIndex, trayIndex: candidate.trayIndex)
            } label: {
                Text("Assign to \(store.slotTitle(candidate))", comment: "Spool card: confirm button naming the AMS slot")
            }
            Button(role: .cancel) {} label: { Text("Cancel") }
        } message: { candidate in
            Text("Your server will send this spool's filament settings (\(current.materialWithSubtype), \(current.colorName)) to the printer for \(store.slotTitle(candidate)).", comment: "Spool card: what assigning a spool to an AMS slot does to the printer")
        }
        .userActivity("com.victormanuel.NozzleCast.viewSpool", element: current) { value, activity in
            activity.title = "\(value.brand) \(value.materialWithSubtype) \(value.colorName)"
            activity.isEligibleForSearch = true
            activity.isEligibleForPrediction = true
            activity.userInfo = ["spoolID": value.id]
            activity.appEntityIdentifier = EntityIdentifier(for: SpoolEntity.self, identifier: value.id)
        }
    }

    // MARK: Identity

    private var identityHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                current.swatch
                    .frame(width: 64, height: 64)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(NCColor.printerWellBorder, lineWidth: 1))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: "\(current.materialWithSubtype) · \(current.colorName)")
                        .ncFont(size: 22, weight: .bold, relativeTo: .title2)
                        .foregroundStyle(NCColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtitle)
                        .ncFont(size: 14, relativeTo: .subheadline)
                        .foregroundStyle(NCColor.textSecondary)
                        .textSelection(.enabled)
                }
            }
            chips
        }
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        if let number = SpoolDeepLink.displayNumber(spoolID: current.id) {
            return String(localized: "\(current.brand) · Spool #\(number)", comment: "Spool card: brand and the spool's inventory number")
        }
        return current.brand
    }

    private var chips: some View {
        let subtype = current.subtype?.trimmingCharacters(in: .whitespaces)
        return FlowLayout(spacing: 6, rowSpacing: 6) {
            chip(current.material)
            if let subtype, !subtype.isEmpty, subtype.caseInsensitiveCompare(current.material) != .orderedSame {
                chip(subtype)
            }
            chip(current.colorHex.uppercased(), monospaced: true)
            chip(String(localized: "\(current.netWeightGrams) g", comment: "Spool card chip: the spool's label weight in grams"))
            if current.isArchived {
                chip(String(localized: "Archived", comment: "Spool card status chip: the spool is archived"), tint: NCColor.textTertiary)
            } else if amsLocation != nil {
                chip(String(localized: "In AMS", comment: "Spool card status chip: the spool is assigned to an AMS slot"), tint: NCColor.statusPrinting)
            }
            if isEmpty {
                chip(String(localized: "Empty", comment: "Spool card status chip: no filament left on the spool"), tint: NCColor.statusError)
            }
        }
    }

    private func chip(_ text: String, monospaced: Bool = false, tint: Color? = nil) -> some View {
        Text(verbatim: text)
            .ncFont(size: 12, weight: .semibold, relativeTo: .caption)
            .monospaced(monospaced)
            .foregroundStyle(tint ?? NCColor.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint.map { $0.opacity(0.18) } ?? NCColor.surfaceSubtle))
            .textSelection(.enabled)
    }

    // MARK: Stock

    private var stockSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Stock", comment: "Spool screen section: remaining filament").sectionEyebrow()
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(current.remainingGrams) g left", comment: "Grams of filament remaining on a spool")
                        .ncFont(size: 20, weight: .semibold, relativeTo: .title3)
                        .foregroundStyle(NCColor.textPrimary)
                    Text("of \(current.netWeightGrams) g", comment: "Spool label weight, after the grams remaining")
                        .ncFont(size: 14, relativeTo: .subheadline)
                        .foregroundStyle(NCColor.textTertiary)
                    Spacer()
                    RemainingLabel(spool: current, size: 14)
                }
                if isEmpty {
                    Label {
                        Text("This spool is empty", comment: "Spool card: the scanned spool has no filament left")
                    } icon: {
                        Image(systemName: "exclamationmark.circle.fill")
                    }
                    .ncFont(size: 13, weight: .medium, relativeTo: .footnote)
                    .foregroundStyle(NCColor.statusError)
                } else if current.isLowStock {
                    Label("Running low", systemImage: "exclamationmark.triangle.fill")
                        .ncFont(size: 13, weight: .medium, relativeTo: .footnote)
                        .foregroundStyle(NCColor.statusWarning)
                }
                if let lastUsedAt = current.lastUsedAt {
                    Text("Last used \(lastUsedAt.formatted(.relative(presentation: .named)))", comment: "When a spool was last used in a print")
                        .ncFont(size: 12.5, relativeTo: .caption)
                        .foregroundStyle(NCColor.textTertiary)
                }
                if isEmpty {
                    emptyActions
                } else if let item = store.shoppingListItem(for: current) {
                    Label(String(localized: "On your shopping list · \(item.status.title)", comment: "Spool's filament is on the shopping list, with its status"), systemImage: "cart.fill")
                        .ncFont(size: 13, weight: .medium, relativeTo: .footnote)
                        .foregroundStyle(NCColor.accentLight)
                        .padding(.top, 2)
                } else if !current.isArchived {
                    Button {
                        store.addToShoppingList(current)
                    } label: {
                        Label("Add to Shopping List", systemImage: "cart.badge.plus")
                            .ncFont(size: 14, weight: .semibold, relativeTo: .subheadline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(NCColor.surfaceSubtle))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(NCColor.accentLight)
                    .padding(.top, 2)
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isEmpty ? NCColor.statusError.opacity(0.10) : NCColor.cardFill)
            )
            .overlay {
                if isEmpty {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(NCColor.statusError.opacity(0.35), lineWidth: 1)
                }
            }
        }
    }

    /// Reorder and retire an empty spool in one tap. The inventory's Undo bar covers the archive.
    private var emptyActions: some View {
        let onList = store.shoppingListItem(for: current) != nil
        let title: String = switch (amsLocation != nil, onList) {
        case (true, false): String(localized: "Unassign, Archive and Add to Shopping List", comment: "Spool card button for an empty spool still in an AMS slot")
        case (true, true): String(localized: "Unassign and Archive", comment: "Spool card button for an empty spool still in an AMS slot and already on the shopping list")
        case (false, false): String(localized: "Archive and Add to Shopping List", comment: "Spool card button for an empty spool")
        case (false, true): String(localized: "Archive Spool", comment: "Spool card button for an empty spool already on the shopping list")
        }
        return Button {
            retireEmptySpool()
        } label: {
            Text(verbatim: title)
                .ncFont(size: 14, weight: .semibold, relativeTo: .subheadline)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(NCColor.accent))
        }
        .buttonStyle(.plain)
        .foregroundStyle(NCColor.onAccent)
        .padding(.top, 4)
    }

    private func retireEmptySpool() {
        let spool = current
        if store.shoppingListItem(for: spool) == nil {
            store.addToShoppingList(spool)
        }
        if let amsLocation {
            store.unassign(printerID: amsLocation.printerID, amsIndex: amsLocation.amsIndex, trayIndex: amsLocation.trayIndex)
        }
        store.archiveSpool(spool.id)
        dismiss()
    }

    // MARK: Location

    private var locationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Location", comment: "Spool card section: where the spool is").sectionEyebrow()
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text(current.locationCaption(printerName: store.printerName, amsUnitName: store.amsUnitName))
                        .ncFont(size: 15, weight: .semibold, relativeTo: .subheadline)
                        .foregroundStyle(NCColor.textPrimary)
                } icon: {
                    Image(systemName: current.isArchived ? "archivebox" : (amsLocation != nil ? "tray.full" : "shippingbox"))
                        .foregroundStyle(NCColor.textSecondary)
                }

                if current.isArchived {
                    cardButton(String(localized: "Restore Spool", comment: "Spool card: bring an archived spool back to the inventory"), systemImage: "arrow.uturn.backward", prominent: true) {
                        store.restoreSpool(current.id)
                    }
                } else if let amsLocation {
                    HStack(spacing: 8) {
                        cardButton(String(localized: "Move…", comment: "Spool card: assign the spool to a different AMS slot"), systemImage: "arrow.left.arrow.right") {
                            isPickingSlot = true
                        }
                        cardButton(String(localized: "Unassign", comment: "Spool card: remove the spool from its AMS slot"), systemImage: "tray.and.arrow.up", tint: NCColor.statusError) {
                            store.unassign(printerID: amsLocation.printerID, amsIndex: amsLocation.amsIndex, trayIndex: amsLocation.trayIndex)
                        }
                    }
                } else if isEmpty {
                    cardButton(String(localized: "Assign to AMS Anyway…", comment: "Spool card: assign an empty spool to an AMS slot"), systemImage: "tray.and.arrow.down", tint: NCColor.statusWarning) {
                        isPickingSlot = true
                    }
                } else {
                    if let suggestion = store.suggestedSlots(for: current).first {
                        suggestionCard(suggestion)
                    }
                    cardButton(String(localized: "Choose AMS Slot…", comment: "Spool card: open the AMS slot picker"), systemImage: "tray.and.arrow.down") {
                        isPickingSlot = true
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(NCColor.cardFill))
        }
    }

    private func suggestionCard(_ candidate: SlotCandidate) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: store.slotTitle(candidate))
                .ncFont(size: 15, weight: .semibold, relativeTo: .subheadline)
                .foregroundStyle(NCColor.textPrimary)
            Text("Loaded, with no spool assigned, and the printer reports a matching filament.", comment: "Spool card: why an AMS slot is suggested for the scanned spool")
                .ncFont(size: 12.5, relativeTo: .caption)
                .foregroundStyle(NCColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            cardButton(String(localized: "Assign to This Slot", comment: "Spool card: assign the spool to the suggested AMS slot"), systemImage: "checkmark", prominent: true) {
                pendingSuggestion = candidate
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(NCColor.accent.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(NCColor.accent, lineWidth: 1.5))
    }

    private func cardButton(_ title: String, systemImage: String, prominent: Bool = false, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .ncFont(size: 14, weight: .semibold, relativeTo: .subheadline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(prominent ? NCColor.accent : (tint.map { $0.opacity(0.15) } ?? NCColor.surfaceSubtle))
                )
        }
        .buttonStyle(.plain)
        .foregroundStyle(prominent ? NCColor.onAccent : (tint ?? NCColor.accentLight))
    }
}

#Preview {
    SpoolCardSheet(spool: MockData.makeSpools()[0])
        .environment(AppStore(config: BambuddyConfig()))
        .preferredColorScheme(.dark)
}
