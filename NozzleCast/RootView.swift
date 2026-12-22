import SwiftUI

enum RootTab: Hashable {
    case monitor, prints, inventory, settings
}

struct RootView: View {
    @Environment(AppStore.self) private var store
    @AppStorage(NCAppearance.storageKey) private var appearance: NCAppearance = .system
    @State private var selectedTab: RootTab = .monitor
    @State private var showScanner = false

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Monitor", systemImage: "square.grid.2x2", value: RootTab.monitor) {
                MonitorView(selectedTab: $selectedTab)
            }

            Tab("Prints", systemImage: "list.bullet.rectangle", value: RootTab.prints) {
                PrintsView(selectedTab: $selectedTab)
            }

            Tab("Filament", systemImage: "circle.grid.cross", value: RootTab.inventory) {
                InventoryView(selectedTab: $selectedTab)
            }

            Tab("Settings", systemImage: "gearshape", value: RootTab.settings) {
                SettingsView()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tint(NCColor.accent)
        .preferredColorScheme(appearance.colorScheme)
        .onChange(of: appearance, initial: true) { _, next in
            next.applyToConnectedWindows()
        }
        .environment(\.openScanner, OpenScannerAction { showScanner = true })
        .sheet(isPresented: $showScanner) {
            ScanView(selectedTab: $selectedTab, isPresentedAsSheet: true)
                .preferredColorScheme(appearance.colorScheme)
                .presentationCornerRadius(32)
        }
        // Tapping the Live Activity can land here from any tab — jump to Monitor first;
        // `MonitorView` itself pushes to the specific printer once its printer list is loaded.
        .onChange(of: store.pendingDeepLinkPrinterID) { _, id in
            if id != nil {
                showScanner = false
                selectedTab = .monitor
            }
        }
        .onChange(of: store.pendingDeepLinkSpoolID) { _, id in
            if id != nil {
                showScanner = false
                selectedTab = .inventory
            }
        }
        .onChange(of: store.pendingDeepLinkPrintRecordID) { _, id in
            if id != nil {
                showScanner = false
                selectedTab = .prints
                store.pendingDeepLinkPrintRecordID = nil
            }
        }
        .onChange(of: store.pendingDeepLinkTab) { _, tab in
            if let tab {
                showScanner = false
                selectedTab = tab
                store.pendingDeepLinkTab = nil
            }
        }
        .onChange(of: store.pendingOpenScanner) { _, shouldOpen in
            if shouldOpen {
                showScanner = true
                store.pendingOpenScanner = false
            }
        }
        .alert(
            Text("Couldn't Complete That", comment: "Alert title when a printer/inventory action fails"),
            isPresented: Binding(
                get: { store.actionError != nil },
                set: { if !$0 { store.actionError = nil } }
            ),
            presenting: store.actionError
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
    }
}

#Preview {
    RootView()
        .environment(AppStore(config: BambuddyConfig()))
}
