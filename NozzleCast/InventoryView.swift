import SwiftUI

enum InventoryFilter: Hashable, CaseIterable {
    /// `archived` is last and, unlike the rest, lists `AppStore.archivedSpools` rather than a
    /// subset of the active inventory.
    case all, inAMS, inStorage, lowStock, pla, petg, abs, tpu, archived

    var title: String {
        switch self {
        case .all: String(localized: "All", comment: "Inventory filter: show all spools")
        case .inAMS: String(localized: "In AMS", comment: "Inventory filter: spools currently loaded in an AMS")
        case .inStorage: String(localized: "In Storage", comment: "Inventory filter: spools not loaded in an AMS")
        case .lowStock: String(localized: "Low Stock", comment: "Inventory filter: spools below their low-stock level")
        case .pla: FilamentMaterial.pla.rawValue
        case .petg: FilamentMaterial.petg.rawValue
        case .abs: FilamentMaterial.abs.rawValue
        case .tpu: FilamentMaterial.tpu.rawValue
        case .archived: String(localized: "Archived", comment: "Inventory filter: spools that have been archived")
        }
    }
}

/// Shared by the inventory's deep-link handling and the Scan tab's QR handling.
enum SpoolLinkMessages {
    static var notInInventory: String {
        String(localized: "That label's spool isn't in this server's inventory. It may have been deleted, or printed from another Bambuddy server.", comment: "Alert shown when a scanned spool label QR code points at a spool the connected server doesn't have")
    }
}

enum InventoryLayout {
    case grid, list
}

struct InventoryView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openScanner) private var openScanner
    @State private var filter: InventoryFilter = .all
    @State private var searchText = ""
    @State private var layout: InventoryLayout = .grid
    @State private var editingSpool: Spool?
    /// The spool a scanned label (`nozzlecast://spool/<id>`) opened: a read-only card, not the
    /// edit sheet, since a scan asks "what is this and where does it go?".
    @State private var scannedSpool: Spool?
    /// Set by a card's "Delete…" menu item; drives the confirmation dialog. Deleting is permanent,
    /// so it never happens straight from the menu tap.
    @State private var spoolPendingDeletion: Spool?
    @State private var showShoppingList = false
    @State private var selectedLocationID: Int? = nil
    @Binding var selectedTab: RootTab

    /// Recomputed via `onChange`/`onAppear` below rather than as a computed property, so
    /// filtering/searching over `store.spools` only runs when an actual input changed, not on
    /// every unrelated body evaluation of this view.
    @State private var filtered: [Spool] = []
    /// Pre-resolved `[spool.id: caption]` map so `SpoolCard` / `SpoolListRow` don't subscribe
    /// directly to `store.printers` inside every row's `body`.
    @State private var locationCaptions: [String: String] = [:]

    /// Opens the spool a scanned label points at, active or archived. Once a refresh has
    /// completed without it, the link is dropped with an alert rather than left pending, which
    /// used to switch to this tab and show nothing.
    private func resolvePendingSpoolLink() {
        guard let pendingID = store.pendingDeepLinkSpoolID else { return }
        if let match = store.spool(pendingID) ?? store.archivedSpool(pendingID) {
            store.pendingDeepLinkSpoolID = nil
            scannedSpool = match
        } else if store.lastSuccessfulRefreshAt != nil {
            store.pendingDeepLinkSpoolID = nil
            store.actionError = SpoolLinkMessages.notInInventory
        }
    }

    private func resolvedLocationCaption(for spool: Spool) -> String {
        spool.locationCaption(
            printerName: { store.printer($0)?.name },
            amsUnitName: { store.printer($0)?.amsUnitName(amsIndex: $1) }
        )
    }

    private func caption(for spool: Spool) -> String {
        if let cached = locationCaptions[spool.id] { return cached }
        guard selectedTab == .inventory else {
            return spool.locationCaption(printerName: { _ in nil })
        }
        return resolvedLocationCaption(for: spool)
    }

    private func recomputeLocationCaptions() {
        var map: [String: String] = [:]
        map.reserveCapacity(filtered.count)
        for spool in filtered {
            map[spool.id] = resolvedLocationCaption(for: spool)
        }
        if map != locationCaptions {
            locationCaptions = map
        }
    }

    /// Lightweight key for printer/AMS display-name metadata; only reads `store.printers` when
    /// the Inventory tab is active so 30s printer refreshes don't invalidate this view off-tab.
    private var printerCaptionKey: [String] {
        guard selectedTab == .inventory else { return [] }
        return store.printers.map { printer in
            let units = printer.amsUnits.map { "\($0.index):\($0.isHT)" }.joined(separator: ",")
            return "\(printer.id)|\(printer.name)|\(units)"
        }
    }

    private func recomputeFiltered() {
        let source = filter == .archived ? store.archivedSpools : store.spools
        filtered = source.filter { spool in
            let matchesFilter: Bool
            switch filter {
            case .all, .archived: matchesFilter = true
            case .inAMS: if case .ams = spool.location { matchesFilter = true } else { matchesFilter = false }
            case .inStorage: if case .storage = spool.location { matchesFilter = true } else { matchesFilter = false }
            case .lowStock: matchesFilter = spool.isLowStock
            case .pla: matchesFilter = Self.material(spool.material, isIn: .pla)
            case .petg: matchesFilter = Self.material(spool.material, isIn: .petg)
            case .abs: matchesFilter = Self.material(spool.material, isIn: .abs)
            case .tpu: matchesFilter = Self.material(spool.material, isIn: .tpu)
            }

            let matchesSearch = spool.matchesSearch(searchText)
            let matchesLocation: Bool
            if let selectedLocationID, filter != .archived {
                matchesLocation = StorageLocationHierarchy.spool(spool, isInLocation: selectedLocationID, locations: store.storageLocations)
            } else {
                matchesLocation = true
            }

            return matchesFilter && matchesSearch && matchesLocation
        }
        recomputeLocationCaptions()
    }

    static func material(_ material: String, isIn family: FilamentMaterial) -> Bool {
        MaterialFamily.same(material, family.rawValue)
    }

    private static func gramsOnHand(_ spools: [Spool]) -> Int {
        spools.reduce(0) { $0 + Int(Double($1.netWeightGrams) * Double($1.remainingPercent) / 100) }
    }

    @ViewBuilder
    private var headerSummary: some View {
        let grams = Self.gramsOnHand(filtered)
        let lowCount = store.lowStockSpools.count
        let isNarrowed = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedLocationID != nil
        if filter == .archived {
            let total = store.archivedSpools.count
            if isNarrowed {
                Text("\(filtered.count) of ^[\(total) archived spool](inflect: true)", comment: "Inventory header: archived spools matching a search, e.g. '3 of 10 archived spools'")
            } else {
                Text("^[\(total) archived spool](inflect: true)", comment: "Inventory header: number of archived spools")
            }
        } else if filter != .all || isNarrowed {
            Text("\(filtered.count) of ^[\(store.spools.count) spool](inflect: true) · \(grams) g on hand", comment: "Inventory header when a filter or search is active, e.g. '12 of 59 spools · 6200 g on hand'")
        } else if lowCount > 0 {
            Text("^[\(store.spools.count) spool](inflect: true) · \(grams) g on hand · \(lowCount) low", comment: "Inventory header: all active spools, their remaining weight, and how many are low on stock")
        } else {
            Text("^[\(store.spools.count) spool](inflect: true) · \(grams) g on hand", comment: "Inventory header: all active spools and their remaining weight")
        }
    }

    private let columns = [GridItem(.adaptive(minimum: 160, maximum: 220), spacing: 12)]

    private var isConnecting: Bool { store.isLoadingSpools }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Filament")
                                    .ncFont(size: 34, weight: .bold, relativeTo: .largeTitle)
                                    .foregroundStyle(NCColor.textPrimary)
                                Group {
                                    if isConnecting {
                                        Text("Connecting to server…")
                                    } else {
                                        headerSummary
                                    }
                                }
                                .ncFont(size: 15, relativeTo: .subheadline)
                                .foregroundStyle(NCColor.textSecondary)
                            }
                            Spacer()
                            GlassEffectContainer(spacing: 8) {
                                HStack(spacing: 8) {
                                    layoutToggle
                                    shoppingListButton
                                }
                            }
                            .overlay(alignment: .topTrailing) {
                                if store.openShoppingListCount > 0 {
                                    Text("\(store.openShoppingListCount)")
                                        .ncFont(size: 10, weight: .bold, relativeTo: .caption2)
                                        .foregroundStyle(NCColor.onAccent)
                                        .padding(.horizontal, 4)
                                        .frame(minWidth: 16, minHeight: 16)
                                        .background(Capsule().fill(NCColor.accent))
                                        .offset(x: 4, y: -4)
                                        .allowsHitTesting(false)
                                }
                            }
                            .padding(.top, 6)
                        }
                        .padding(.horizontal, 16)

                        if store.showsDemoDataBanner {
                            DemoDataBanner(connectionStatus: store.connectionStatus) { selectedTab = .settings }
                                .padding(.horizontal, 16)
                        } else if let message = store.serverUnreachableMessage {
                            ServerUnreachableBanner(message: message) { selectedTab = .settings }
                                .padding(.horizontal, 16)
                        }

                        if isConnecting {
                            VStack(spacing: 14) {
                                ProgressView().tint(NCColor.accentLight)
                                Text("Loading your inventory…")
                                    .ncFont(size: 13, relativeTo: .footnote)
                                    .foregroundStyle(NCColor.textTertiary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 80)
                        } else {
                            searchField
                                .padding(.horizontal, 16)

                            // Full-width horizontal filter strip (layout toggle now lives cleanly in the header)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(InventoryFilter.allCases, id: \.self) { f in
                                        FilterChip(title: f.title, isActive: filter == f) { filter = f }
                                    }
                                    if filter != .archived && !store.storageLocations.isEmpty {
                                        locationFilterMenu
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 2)
                            }

                            if filter == .archived && !filtered.isEmpty {
                                Text("Long-press a spool to restore it or delete it for good.", comment: "Hint above the archived spools list")
                                    .ncFont(size: 12, relativeTo: .caption)
                                    .foregroundStyle(NCColor.textTertiary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 16)
                            }

                            if filtered.isEmpty {
                                let trimmedSearch = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                                Group {
                                    if filter == .archived && trimmedSearch.isEmpty {
                                        Text("No archived spools.", comment: "Empty state of the Archived inventory filter")
                                    } else if trimmedSearch.isEmpty {
                                        Text("No spools match this filter.")
                                    } else {
                                        Text("No spools match \"\(trimmedSearch)\".")
                                    }
                                }
                                .ncFont(size: 13, relativeTo: .footnote)
                                .foregroundStyle(NCColor.textTertiary)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 40)
                            } else if layout == .grid {
                                LazyVGrid(columns: columns, spacing: 12) {
                                    ForEach(filtered) { spool in
                                        Button { edit(spool) } label: {
                                            SpoolCard(spool: spool, locationCaption: caption(for: spool))
                                        }
                                        .buttonStyle(.plain)
                                        .contextMenu { spoolActions(spool) }
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.bottom, 108)
                            } else {
                                LazyVStack(spacing: 8) {
                                    ForEach(filtered) { spool in
                                        Button { edit(spool) } label: {
                                            SpoolListRow(spool: spool, locationCaption: caption(for: spool))
                                        }
                                        .buttonStyle(.plain)
                                        .contextMenu { spoolActions(spool) }
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.bottom, 108)
                            }
                        }
                    }
                    .padding(.top, 8)
                }
                .background(AmbientCanvasBackdrop(primaryTint: Color(hex: "#F97316"), secondaryTint: NCColor.accent))
                .navigationBarHidden(true)
                .refreshable { await store.testConnectionAndRefresh() }

                ScanOrbButton { openScanner() }
                    .padding(.trailing, 20)
                    .padding(.bottom, 16)
            }
            .overlay(alignment: .bottomLeading) {
                if let archived = store.recentlyArchivedSpool {
                    ArchivedSpoolUndoBar(spool: archived) { store.restoreArchivedSpool() }
                        .padding(.leading, 16)
                        .padding(.trailing, 88)
                        .padding(.bottom, 20)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: store.recentlyArchivedSpool?.id)
            // The Undo bar is only offered briefly; the archive itself already happened.
            .task(id: store.recentlyArchivedSpool?.id) {
                guard let id = store.recentlyArchivedSpool?.id else { return }
                try? await Task.sleep(for: .seconds(8))
                if store.recentlyArchivedSpool?.id == id { store.recentlyArchivedSpool = nil }
            }
            .sheet(item: $editingSpool) { spool in
                EditSpoolSheet(spool: spool)
            }
            .sheet(item: $scannedSpool) { spool in
                SpoolCardSheet(spool: spool)
            }
            // A cold launch from a scanned label races the first refresh, so the link is retried
            // whenever the inventory (active or archived) or a refresh lands.
            .onAppear { resolvePendingSpoolLink() }
            .onChange(of: store.pendingDeepLinkSpoolID) { _, _ in resolvePendingSpoolLink() }
            .onChange(of: store.spools) { _, _ in resolvePendingSpoolLink() }
            .onChange(of: store.archivedSpools) { _, _ in resolvePendingSpoolLink() }
            .onChange(of: store.lastSuccessfulRefreshAt) { _, _ in resolvePendingSpoolLink() }
            .sheet(isPresented: $showShoppingList) {
                ShoppingListSheet()
            }
            .confirmationDialog(
                Text("Delete this spool?", comment: "Delete spool confirmation title"),
                isPresented: Binding(
                    get: { spoolPendingDeletion != nil },
                    set: { if !$0 { spoolPendingDeletion = nil } }
                ),
                titleVisibility: .visible,
                presenting: spoolPendingDeletion
            ) { spool in
                Button(role: .destructive) {
                    store.deleteSpool(spool.id)
                } label: {
                    Text("Delete Permanently", comment: "Delete spool confirmation button")
                }
                Button(role: .cancel) {} label: { Text("Cancel") }
            } message: { spool in
                // Suggesting "archive it instead" only makes sense for a spool that isn't already.
                if store.archivedSpool(spool.id) != nil {
                    Text("\(spool.brand) \(spool.material) \(spool.colorName) will be removed for good, including its usage history.", comment: "Delete confirmation message for an already-archived spool")
                } else {
                    Text("\(spool.brand) \(spool.material) \(spool.colorName) will be removed from your inventory for good, including its usage history. Archive it instead to keep the record.", comment: "Delete spool confirmation message")
                }
            }
        }
        .onAppear { recomputeFiltered() }
        .onChange(of: store.spools) { recomputeFiltered() }
        .onChange(of: store.archivedSpools) { recomputeFiltered() }
        .onChange(of: filter) { recomputeFiltered() }
        .onChange(of: searchText) { recomputeFiltered() }
        .onChange(of: selectedLocationID) { recomputeFiltered() }
        .onChange(of: store.storageLocations) {
            if let selectedLocationID, !store.storageLocations.contains(where: { $0.id == selectedLocationID }) {
                self.selectedLocationID = nil
            }
            recomputeFiltered()
        }
        .onChange(of: selectedTab) { _, tab in
            if tab == .inventory { recomputeLocationCaptions() }
        }
        .onChange(of: printerCaptionKey) {
            if selectedTab == .inventory { recomputeLocationCaptions() }
        }
    }

    private var locationFilterMenu: some View {
        let selectedLocation = selectedLocationID.flatMap { id in store.storageLocations.first { $0.id == id } }
        let isActive = selectedLocation != nil
        return Menu {
            Button {
                selectedLocationID = nil
            } label: {
                Label(String(localized: "All Locations", comment: "Inventory nested location filter: clear selection"), systemImage: selectedLocationID == nil ? "checkmark" : "square.grid.2x2")
            }
            Divider()
            ForEach(store.storageLocations) { loc in
                Button {
                    selectedLocationID = loc.id
                } label: {
                    let indent = String(repeating: "  ", count: loc.depth)
                    let title = loc.spoolCount.map { "\(indent)\(loc.name) (\($0))" } ?? "\(indent)\(loc.name)"
                    Label(title, systemImage: selectedLocationID == loc.id ? "checkmark" : "shippingbox")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "shippingbox")
                    .font(.system(size: 11, weight: .semibold))
                Text(selectedLocation?.name ?? String(localized: "Location", comment: "Inventory location filter menu chip"))
                    .ncFont(size: 13, weight: .semibold, relativeTo: .footnote)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(isActive ? NCColor.onAccent : NCColor.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(isActive ? NCColor.accent : NCColor.surfaceSubtle))
            .overlay(Capsule().strokeBorder(isActive ? Color.clear : NCColor.printerWellBorder, lineWidth: 0.75))
        }
    }

    /// Long-press actions on a spool card or row. Archive is the everyday "done with this spool"
    /// action (reversible from the Undo bar); Delete is permanent and always confirms first.
    @ViewBuilder
    private func spoolActions(_ spool: Spool) -> some View {
        if store.archivedSpool(spool.id) != nil {
            Button { store.restoreSpool(spool.id) } label: {
                Label("Restore", systemImage: "arrow.uturn.backward")
            }
        } else {
            Button { editingSpool = spool } label: {
                Label("Edit", systemImage: "pencil")
            }
            if store.shoppingListItem(for: spool) == nil {
                Button { store.addToShoppingList(spool) } label: {
                    Label("Add to Shopping List", systemImage: "cart.badge.plus")
                }
            } else {
                Button {} label: {
                    Label("On Shopping List", systemImage: "cart")
                }
                .disabled(true)
            }
            Button { store.archiveSpool(spool.id) } label: {
                Label("Archive", systemImage: "archivebox")
            }
        }
        Button(role: .destructive) { spoolPendingDeletion = spool } label: {
            Label("Delete…", systemImage: "trash")
        }
    }

    /// Opens the editor for an active spool. Archived spools aren't editable (Bambuddy's own UI
    /// doesn't offer it either); their actions live in the long-press menu instead.
    private func edit(_ spool: Spool) {
        guard store.archivedSpool(spool.id) == nil else { return }
        editingSpool = spool
    }

    /// Bambuddy's filament shopping list, with a count of what's still to buy or arrive.
    private var shoppingListButton: some View {
        let openCount = store.openShoppingListCount
        return Button {
            showShoppingList = true
        } label: {
            Image(systemName: "cart")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(NCColor.textPrimary)
                .frame(width: 38, height: 38)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Shopping List", comment: "Opens the filament shopping list"))
        .accessibilityValue(
            openCount > 0
                ? Text("^[\(openCount) item](inflect: true)", comment: "Accessibility value for shopping list badge count")
                : Text("")
        )
    }

    private var layoutToggle: some View {
        Button {
            withAnimation(.snappy(duration: 0.22)) {
                layout = layout == .grid ? .list : .grid
            }
        } label: {
            Image(systemName: layout == .grid ? "list.bullet" : "square.grid.2x2")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(NCColor.textPrimary)
                .frame(width: 38, height: 38)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(layout == .grid ? Text("Switch to list view") : Text("Switch to grid view"))
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(NCColor.textTertiary)
            TextField("Search filament", text: $searchText)
                .ncFont(size: 15, relativeTo: .subheadline)
                .foregroundStyle(NCColor.textPrimary)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(NCColor.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear search", comment: "Accessibility label for clearing the search field"))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .overlay(Capsule().strokeBorder(NCColor.cardBorder.opacity(0.55), lineWidth: 0.75))
    }
}

struct SpoolCard: View {
    var spool: Spool
    var locationCaption: String
    @Environment(\.colorScheme) private var colorScheme

    private var spoolColor: Color { Color(hex: spool.colorHex) }

    private var remainingGrams: Int {
        Int((Double(spool.netWeightGrams) * Double(min(100, max(0, spool.remainingPercent))) / 100.0).rounded())
    }

    var body: some View {
        let clampedFraction = Double(min(100, max(0, spool.remainingPercent))) / 100
        VStack(alignment: .leading, spacing: 10) {
            // Glossy swatch header with direct contrast-safe typography (replaces flat white sticker)
            ZStack(alignment: .topTrailing) {
                spool.swatch
                    .overlay(
                        LinearGradient(
                            colors: [Color.white.opacity(0.22), .clear, Color.black.opacity(0.18)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(alignment: .bottomLeading) {
                        Text(spool.colorName)
                            .ncFont(size: 13, weight: .bold, relativeTo: .caption)
                            .foregroundStyle(spoolColor.isLight ? Color.black.opacity(0.84) : .white)
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 62)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(spoolColor.isLight ? Color.black.opacity(0.14) : Color.white.opacity(0.20), lineWidth: 0.75)
                    )
                    .opacity(dimming)

                if spool.isArchived {
                    ArchivedBadge().padding(6)
                } else if spool.isLowStock {
                    Text("Low", comment: "Short low-stock badge on a filament spool card")
                        .ncFont(size: 10, weight: .bold, relativeTo: .caption2)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(NCColor.statusWarning))
                        .padding(6)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(spool.materialWithSubtype)
                        .ncFont(size: 13.5, weight: .bold, relativeTo: .caption)
                        .foregroundStyle(NCColor.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text("\(remainingGrams)g")
                        .ncFont(size: 11, weight: .medium, relativeTo: .caption2)
                        .monospacedDigit()
                        .foregroundStyle(NCColor.textTertiary)
                        .fixedSize()
                }
                Text(spool.brand)
                    .ncFont(size: 11, relativeTo: .caption2)
                    .foregroundStyle(NCColor.textSecondary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    ProgressBar(
                        progress: clampedFraction,
                        height: 4,
                        tint: spool.isLowStock ? NCColor.statusWarning : spoolColor.contrastSafeBarTint(for: colorScheme)
                    )
                    RemainingLabel(spool: spool, size: 10)
                }
                .padding(.top, 2)

                Text(locationCaption)
                    .ncFont(size: 10.5, relativeTo: .caption2)
                    .foregroundStyle(NCColor.textTertiary)
                    .lineLimit(1)
                    .padding(.top, 2)
            }
            .opacity(dimming)
        }
        .padding(10)
        .glassCard(cornerRadius: 20, tint: (spool.isArchived || spoolColor.relativeLuminance > 0.88) ? nil : spoolColor, interactive: true)
    }

    private var dimming: Double { spool.isArchived ? ArchivedBadge.contentOpacity : 1 }
}

struct SpoolListRow: View {
    var spool: Spool
    var locationCaption: String? = nil
    @Environment(AppStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let resolvedCaption = locationCaption ?? spool.locationCaption(printerName: store.printerName, amsUnitName: store.amsUnitName)
        let clampedFraction = Double(min(100, max(0, spool.remainingPercent))) / 100
        let spoolColor = Color(hex: spool.colorHex)
        HStack(spacing: 12) {
            spool.swatch
                .frame(width: 46, height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(spoolColor.isLight ? Color.black.opacity(0.14) : Color.white.opacity(0.18), lineWidth: 0.75))
                .opacity(dimming)
                .overlay(alignment: .bottomTrailing) {
                    if spool.isArchived { ArchivedBadge(size: 16).offset(x: 4, y: 4) }
                }

            VStack(alignment: .leading, spacing: 4) {
                Text("\(spool.colorName) · \(spool.materialWithSubtype)")
                    .ncFont(size: 14, weight: .semibold, relativeTo: .subheadline)
                    .foregroundStyle(NCColor.textPrimary)
                    .lineLimit(1)
                Text("\(spool.brand) · \(resolvedCaption)")
                    .ncFont(size: 11.5, relativeTo: .caption)
                    .foregroundStyle(NCColor.textTertiary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    ProgressBar(
                        progress: clampedFraction,
                        height: 3.5,
                        tint: spool.isLowStock ? NCColor.statusWarning : spoolColor.contrastSafeBarTint(for: colorScheme)
                    )
                    RemainingLabel(spool: spool, size: 10.5)
                }
                .padding(.top, 2)
            }
            .opacity(dimming)

            Spacer()
        }
        .padding(11)
        .glassCard(cornerRadius: 18, tint: (spool.isArchived || spoolColor.relativeLuminance > 0.88) ? nil : spoolColor, interactive: true)
    }

    private var dimming: Double { spool.isArchived ? ArchivedBadge.contentOpacity : 1 }
}

/// A spool's remaining percentage, in amber with a warning mark when it's below its low-stock level.
struct RemainingLabel: View {
    var spool: Spool
    var size: CGFloat

    var body: some View {
        HStack(spacing: 2) {
            if spool.isLowStock {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: size * 0.85, weight: .semibold))
            }
            Text(Double(spool.remainingPercent) / 100, format: .percent.precision(.fractionLength(0)))
                .ncFont(size: size, weight: .semibold, relativeTo: .caption2)
                .monospacedDigit()
        }
        .foregroundStyle(spool.isLowStock ? NCColor.statusWarning : NCColor.textSecondary)
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityValue(spool.isLowStock ? Text("Low stock", comment: "Accessibility value for a low-stock spool") : Text(""))
    }
}

/// Small archive-box marker on an archived spool's swatch, so the card says "archived" on its
/// own — not only through the Archived filter it happens to be listed under.
private struct ArchivedBadge: View {
    var size: CGFloat = 20

    /// How far an archived spool's card contents are dimmed.
    static let contentOpacity = 0.55

    var body: some View {
        Image(systemName: "archivebox.fill")
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(Color.black.opacity(0.7)))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
            .accessibilityLabel(Text("Archived", comment: "Accessibility label for the archived spool badge"))
    }
}

#Preview {
    InventoryView(selectedTab: .constant(.inventory))
        .environment(AppStore(config: BambuddyConfig()))
}

/// Brief confirmation after archiving a spool, with the only way back: archived spools are hidden
/// everywhere in the app, so without Undo a mis-tap would mean a trip to Bambuddy's web UI.
private struct ArchivedSpoolUndoBar: View {
    var spool: Spool
    var undo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "archivebox.fill")
                .foregroundStyle(NCColor.textSecondary)
            Text("Archived \(spool.colorName) \(spool.material)", comment: "Undo bar after archiving a spool, e.g. 'Archived Jade White PLA'")
                .ncFont(size: 14, weight: .medium, relativeTo: .subheadline)
                .foregroundStyle(NCColor.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button(action: undo) {
                Text("Undo", comment: "Undo archiving a spool")
                    .ncFont(size: 14, weight: .semibold, relativeTo: .subheadline)
                    .foregroundStyle(NCColor.accent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .capsule)
        .overlay(Capsule().strokeBorder(NCColor.cardBorder, lineWidth: 0.75))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text("Undo")) { undo() }
    }
}
