import os
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum AppIconOption: String, CaseIterable, Identifiable {
    /// The primary icon, now `NozzleCast.icon`. `AppIconSource` is a rendered copy for in-app previews (an `.icon` can't load as an image); re-export it with `ictool` when the icon changes.
    case `default`
    /// The original dark icon, formerly the primary — kept on as an alternate since Steel took
    /// over the primary slot.
    case classic
    case snow
    case midnight
    case ice

    var id: String { rawValue }

    /// `nil` selects the primary icon — `UIApplication.setAlternateIconName(nil)` is how you
    /// switch back to it, it isn't itself a registered alternate name.
    var alternateIconName: String? {
        switch self {
        case .default: nil
        case .classic: "AppIcon-Classic"
        case .snow: "AppIcon-Snow"
        case .midnight: "AppIcon-Midnight"
        case .ice: "AppIcon-Ice"
        }
    }

    var assetName: String {
        switch self {
        case .default: "AppIconSource"
        case .classic: "AppIconClassicSource"
        case .snow: "AppIconSnowSource"
        case .midnight: "AppIconMidnightSource"
        case .ice: "AppIconIceSource"
        }
    }

    var title: String {
        switch self {
        case .default: String(localized: "Default", comment: "App icon option name")
        case .classic: String(localized: "Classic", comment: "App icon option name")
        case .snow: String(localized: "Snow", comment: "App icon option name")
        case .midnight: String(localized: "Midnight", comment: "App icon option name")
        case .ice: String(localized: "Ice", comment: "App icon option name")
        }
    }
}

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var showConnectionSheet = false
    @State private var showRelaySheet = false
    @State private var showLabelPrinterSheet = false
    @State private var showFileImporter = false
    @State private var importError: String?
    @State private var pushManager = PushNotificationManager.shared
    @State private var selectedIcon: AppIconOption = AppIconOption.allCases.first { $0.alternateIconName == UIApplication.shared.alternateIconName } ?? .default
    /// Bumped after an alert check so the Alerts row and footer re-read the feed's status, which
    /// lives in plain statics rather than observable state.
    @State private var alertFeedStatusRefresh = 0
    @State private var liveActivitiesEnabled = PushSharedStore.liveActivitiesEnabled
    @State private var relayAlertsActive = PushSharedStore.relayAlertsActive
    @State private var firebaseConfigured = FirebaseConfigStore.isConfigured
    @State private var confirmRemoveFirebase = false
    @AppStorage(PrinterCardLayout.storageKey) private var cardLayout: PrinterCardLayout = .studio
    @AppStorage(NCAppearance.storageKey) private var appearance: NCAppearance = .system

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        Task { await enableAlerts() }
                    } label: {
                        settingsRow(title: String(localized: "Alerts", comment: "Settings row label: where Bambuddy's alerts come from"), value: alertsStatus)
                    }
                    .id(alertFeedStatusRefresh)
                    NavigationLink {
                        NotificationsView()
                    } label: {
                        Text("Notification History")
                            .foregroundStyle(NCColor.textPrimary)
                    }
                    Button {
                        showRelaySheet = true
                    } label: {
                        settingsRow(
                            title: String(localized: "Push-to-Start Relay", comment: "Settings row label"),
                            value: pushManager.registeredPushToStartToken != nil
                                ? String(localized: "Registered", comment: "Settings row value: relay token registered")
                                : (RelayConfigStore.isConfigured
                                    ? String(localized: "Configured", comment: "Settings row value: relay saved but not yet confirmed registered")
                                    : String(localized: "Not configured", comment: "Settings row value when no relay is set"))
                        )
                    }
                    Button {
                        showFileImporter = true
                    } label: {
                        settingsRow(
                            title: String(localized: "Firebase Config", comment: "Settings row label"),
                            value: firebaseConfigured
                                ? (FirebaseConfigStore.projectID ?? String(localized: "Imported", comment: "Settings row value when Firebase config is set but has no project id"))
                                : String(localized: "Not imported", comment: "Settings row value when no Firebase config is set")
                        )
                    }
                    if firebaseConfigured {
                        Button(role: .destructive) {
                            confirmRemoveFirebase = true
                        } label: {
                            Text("Remove Firebase Config", comment: "Settings button: delete the imported Firebase config and stop ntfy pushes")
                        }
                        .confirmationDialog(
                            String(localized: "Remove the Firebase config?", comment: "Confirmation title for removing the Firebase config"),
                            isPresented: $confirmRemoveFirebase,
                            titleVisibility: .visible
                        ) {
                            Button(String(localized: "Remove", comment: "Confirm removing the Firebase config"), role: .destructive) {
                                removeFirebaseConfig()
                            }
                        } message: {
                            Text(relayAlertsActive
                                ? String(localized: "Alerts keep coming through your relay.", comment: "Confirmation message when the relay delivers alerts")
                                : String(localized: "NozzleCast stops receiving ntfy pushes and reads your server's alerts from its notification log instead, which can be late.", comment: "Confirmation message when nothing else pushes alerts"))
                        }
                    }
                } header: {
                    Text("Push Notifications")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(alertsFooter)
                        if alertSource == .bambuddyLog, let error = BambuddyAlertFeed.lastError {
                            Text(error).foregroundStyle(NCColor.statusWarning)
                        }
                        if alertSource == .relayFeed, let error = RelayAlertFeed.lastError {
                            Text(error).foregroundStyle(NCColor.statusWarning)
                        }
                        if RelayConfigStore.isConfigured, store.relayControlStatus.enabled {
                            if store.relayControlStatus.reachable {
                                let matchedCount = store.printers.filter { !$0.relayControlActions.isEmpty }.count
                                if matchedCount > 0 {
                                    Text("Relay print control is active for ^[\(matchedCount) printer](inflect: true).", comment: "Settings footer when relay control bridge is active")
                                } else {
                                    Text("Relay print control is enabled, but no matching printers were found.", comment: "Settings footer when relay control bridge has no matching printers")
                                }
                            } else {
                                Text("Relay print control bridge is unreachable.", comment: "Settings footer warning when relay control bridge cannot be reached")
                                    .foregroundStyle(NCColor.statusWarning)
                            }
                        }
                    }
                    .id(alertFeedStatusRefresh)
                }

                Section {
                    Button {
                        showConnectionSheet = true
                    } label: {
                        settingsRow(
                            title: String(localized: "Server", comment: "Settings row label"),
                            value: store.config.isConfigured
                                ? store.config.serverURLString
                                : String(localized: "Not configured", comment: "Settings row value when no server is set")
                        )
                    }
                    if store.config.isConfigured {
                        Button {
                            showConnectionSheet = true
                        } label: {
                            settingsRow(title: String(localized: "API Key", comment: "Settings row label"), value: store.config.maskedAPIKey)
                        }
                        HStack {
                            Text("Status")
                                .foregroundStyle(NCColor.textPrimary)
                            Spacer()
                            statusIndicator
                        }
                    }
                } header: {
                    Text("Printer Server")
                } footer: {
                    Text(footerText)
                }

                Section("Printers") {
                    if store.printers.isEmpty {
                        Group {
                            if store.isRefreshing {
                                Text("Loading…")
                            } else {
                                Text("No printers found.")
                            }
                        }
                        .foregroundStyle(NCColor.textTertiary)
                    }
                    ForEach(store.printers) { printer in
                        NavigationLink(value: printer.id) {
                            HStack(spacing: 12) {
                                PrinterThumbnailImage(assetName: printer.imageAssetName)
                                    .frame(width: 30, height: 30)
                                    .padding(4)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(NCColor.printerWell))
                                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(NCColor.printerWellBorder, lineWidth: 1))
                                Text(printer.name)
                                    .foregroundStyle(NCColor.textPrimary)
                                Spacer()
                                Text(printer.model)
                                    .foregroundStyle(NCColor.textTertiary)
                            }
                        }
                    }
                }

                Section {
                    Picker(selection: $appearance) {
                        ForEach(NCAppearance.allCases) { mode in
                            Label(mode.title, systemImage: mode.systemImage).tag(mode)
                        }
                    } label: {
                        Text("Appearance", comment: "Settings: System, Obsidian Dark, or Daylight Light Liquid Glass theme")
                            .foregroundStyle(NCColor.textPrimary)
                    }
                    .tint(NCColor.accentLight)

                    Picker(selection: $cardLayout) {
                        ForEach(PrinterCardLayout.allCases) { layout in
                            Label(layout.title, systemImage: layout.systemImage).tag(layout)
                        }
                    } label: {
                        Text("Card Layout", comment: "Settings: how printer cards on the Monitor tab look")
                            .foregroundStyle(NCColor.textPrimary)
                    }
                    .tint(NCColor.accentLight)
                } header: {
                    Text("Appearance & Monitor", comment: "Settings section header for theme and Monitor tab options")
                } footer: {
                    Text("Choose Obsidian or Daylight Liquid Glass and switch between Studio Lens and Bento Command fleet layouts.", comment: "Settings footer for appearance and card layout pickers")
                }

                Section {
                    HStack {
                        Text("Live Activities").foregroundStyle(NCColor.textPrimary)
                        Spacer()
                        Toggle("Live Activities", isOn: $liveActivitiesEnabled)
                            .labelsHidden()
                            .tint(NCColor.accent)
                            .onChange(of: liveActivitiesEnabled) { _, enabled in
                                PushSharedStore.liveActivitiesEnabled = enabled
                                Task { await PrintLiveActivityManager.shared.sync(printers: store.printers) }
                            }
                    }
                } header: {
                    Text("Live Activities")
                } footer: {
                    Text("Shows a printer's progress on the Lock Screen and in the Dynamic Island while it prints.")
                }

                Section {
                    Button {
                        showLabelPrinterSheet = true
                    } label: {
                        settingsRow(
                            title: String(localized: "Printer", comment: "Settings row label: the label printer"),
                            value: store.labelPrinter.printerName
                                ?? String(localized: "Not set up", comment: "Settings row value when no label printer is chosen")
                        )
                    }
                } header: {
                    Text("Label Printer", comment: "Settings section header: printing spool labels")
                } footer: {
                    Text("Print spool labels on a NIIMBOT or KATASYMBOL label printer over Bluetooth.", comment: "Settings footer for the label printer")
                }

                Section("App Icon") {
                    ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(AppIconOption.allCases) { option in
                            Button {
                                selectIcon(option)
                            } label: {
                                VStack(spacing: 6) {
                                    Image(option.assetName)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .frame(width: 56, height: 56)
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .strokeBorder(selectedIcon == option ? NCColor.accent : Color.clear, lineWidth: 2.5)
                                        )
                                        .overlay(alignment: .bottomTrailing) {
                                            if selectedIcon == option {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.system(size: 16))
                                                    .symbolRenderingMode(.palette)
                                                    .foregroundStyle(.white, NCColor.accent)
                                                    .offset(x: 4, y: 4)
                                            }
                                        }
                                    Text(option.title)
                                        .ncFont(size: 11, relativeTo: .caption2)
                                        .foregroundStyle(NCColor.textSecondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selectedIcon == option ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 6)
                    }
                }

                Section {
                    VStack(spacing: 8) {
                        Image("AppIconSource")
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        // From the bundle, not typed in: this said 1.0.0 long after 1.0.0.
                        Text("NozzleCast \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")", comment: "App name and version in Settings")
                            .ncFont(size: 13, weight: .semibold, relativeTo: .footnote)
                            .foregroundStyle(NCColor.textPrimary)
                        if let siteURL = URL(string: "https://nozzlecast.townsville.cc") {
                            Link("nozzlecast.townsville.cc", destination: siteURL)
                                .ncFont(size: 12, relativeTo: .caption)
                        }
                        Text("Local-first control for your farm.")
                            .ncFont(size: 12, relativeTo: .caption)
                            .foregroundStyle(NCColor.textTertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(AmbientCanvasBackdrop())
            .navigationTitle("Settings")
            .navigationDestination(for: String.self) { id in
                PrinterDetailView(printerID: id)
            }
            .refreshable { await store.testConnectionAndRefresh() }
            .sheet(isPresented: $showRelaySheet, onDismiss: {
                relayAlertsActive = PushSharedStore.relayAlertsActive
                alertFeedStatusRefresh += 1
                Task {
                    await store.updateRelayAlertDelivery()
                    await store.updateRelayControlStatus()
                    relayAlertsActive = PushSharedStore.relayAlertsActive
                    alertFeedStatusRefresh += 1
                }
            }) {
                RelayConnectionSheet()
            }
            .sheet(isPresented: $showConnectionSheet) {
                BambuddyConnectionSheet()
            }
            .sheet(isPresented: $showLabelPrinterSheet) {
                LabelPrinterSheet()
            }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.propertyList, .xml, .item]) { result in
                switch result {
                case .success(let url):
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    do {
                        try FirebaseConfigStore.importConfig(from: url)
                        pushManager.configureFirebaseIfNeeded()
                        firebaseConfigured = true
                    } catch {
                        importError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    }
                case .failure(let error):
                    importError = error.localizedDescription
                }
            }
            .alert("Couldn't Import Config", isPresented: .init(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("OK", role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? "")
            }
            .task {
                await pushManager.refreshAuthorizationStatus()
                relayAlertsActive = PushSharedStore.relayAlertsActive
                await store.updateRelayAlertDelivery()
                await store.updateRelayControlStatus()
                relayAlertsActive = PushSharedStore.relayAlertsActive
            }
        }
    }

    @ViewBuilder
    private var statusIndicator: some View {
        switch store.connectionStatus {
        case .connected:
            HStack(spacing: 6) {
                Circle().fill(NCColor.statusPrinting).frame(width: 6, height: 6)
                Text("Connected").foregroundStyle(NCColor.textSecondary)
            }
        case .connecting:
            HStack(spacing: 6) {
                ProgressView().scaleEffect(0.7)
                Text("Connecting…").foregroundStyle(NCColor.textSecondary)
            }
        case .failed:
            HStack(spacing: 6) {
                Circle().fill(NCColor.statusError).frame(width: 6, height: 6)
                Text("Connection failed").foregroundStyle(NCColor.textSecondary)
            }
        case .notConfigured:
            HStack(spacing: 6) {
                Circle().fill(NCColor.statusOffline).frame(width: 6, height: 6)
                Text("Not connected").foregroundStyle(NCColor.textSecondary)
            }
        }
    }

    private var footerText: String {
        switch store.connectionStatus {
        case .connected:
            var granted: [String] = []
            if store.grantedPermissions.contains("inventory:update") || store.grantedPermissions.contains("inventory:create") {
                granted.append(String(localized: "Manage Inventory", comment: "Server API permission name"))
            }
            if store.grantedPermissions.contains("printers:read") {
                granted.append(String(localized: "Read Status", comment: "Server API permission name"))
            }
            if store.grantedPermissions.contains("printers:control") {
                granted.append(String(localized: "Printer Control", comment: "Server API permission name"))
            }
            if granted.isEmpty {
                return String(localized: "Connected.", comment: "Settings footer: connected with no listed permissions")
            }
            let list = ListFormatter.localizedString(byJoining: granted)
            return String(localized: "\(list) permissions granted.", comment: "Settings footer: list of granted API permissions")
        case .failed(let message):
            return String(localized: "Couldn't connect: \(message)", comment: "Settings footer: connection error")
        case .connecting:
            return String(localized: "Connecting to your server…", comment: "Settings footer: connecting")
        case .notConfigured:
            return String(localized: "Showing demo data. Tap Server to connect to your server instance.", comment: "Settings footer: no server configured")
        }
    }

    private func selectIcon(_ option: AppIconOption) {
        guard option != selectedIcon else { return }
        // Use the async overload rather than the ObjC completion handler, which can complete
        // off-main and trip Swift 6's `@MainActor` runtime isolation assertion.
        Task {
            do {
                try await UIApplication.shared.setAlternateIconName(option.alternateIconName)
                selectedIcon = option
            } catch {
                AppLog.app.error("setAlternateIconName failed: \(String(describing: error), privacy: .private)")
            }
        }
    }

    private enum AlertSource { case relay, relayFeed, ntfy, bambuddyLog }

    /// Where Bambuddy's alerts reach this device from: the relay when its webhook delivers them
    /// (with mutes applied there), else ntfy through Firebase, else Bambuddy's notification log.
    private var alertSource: AlertSource {
        if relayAlertsActive { return RelayAlertFeed.isActive ? .relayFeed : .relay }
        return firebaseConfigured ? .ntfy : .bambuddyLog
    }

    private var alertsStatus: String {
        if pushManager.authorizationStatus == .denied {
            return String(localized: "Disabled in Settings", comment: "Settings row value: notification permission denied in iOS Settings")
        }
        guard pushManager.authorizationStatus == .authorized else {
            return String(localized: "Tap to enable", comment: "Settings row value: needs permission")
        }
        switch alertSource {
        case .relay:
            return String(localized: "Through relay", comment: "Settings row value: alerts pushed by the relay")
        case .relayFeed:
            return RelayAlertFeed.lastError != nil
                ? String(localized: "Can't reach relay", comment: "Settings row value: relay alert feed not reachable")
                : String(localized: "From relay (checked periodically)", comment: "Settings row value: alerts fetched from the relay")
        case .ntfy:
            return pushManager.subscribedTopic != nil
                ? String(localized: "ntfy", comment: "Settings row value: alerts pushed by ntfy through Firebase")
                : String(localized: "Tap to subscribe", comment: "Settings row value: needs subscription")
        case .bambuddyLog:
            return BambuddyAlertFeed.lastError != nil
                ? String(localized: "Can't read alerts", comment: "Settings row value: alert log not readable")
                : String(localized: "From Server", comment: "Settings row value: alerts read from Bambuddy's notification log")
        }
    }

    private var alertsFooter: String {
        switch alertSource {
        case .relay:
            String(localized: "Your server sends its alerts to your relay, which pushes them here, leaving out the ones you've muted. NozzleCast doesn't need ntfy or a Firebase config for them.", comment: "Settings footer when the relay delivers alerts")
        case .relayFeed:
            String(localized: "Your server sends its alerts to your relay, and NozzleCast fetches them from it, leaving out the ones you've muted. Your relay has no Apple push keys, so nothing can wake NozzleCast when an alert fires: while it's open alerts show within seconds, otherwise when iOS next lets it check in the background, which can be much later.", comment: "Settings footer when alerts are fetched from a relay without push keys")
        case .ntfy:
            String(localized: "Alerts come from your ntfy server through the Firebase project in the imported config. To have your relay deliver them instead, with muted alerts kept off the Lock Screen, add a Webhook provider on your server pointing at the relay's /bambuddy/alerts.", comment: "Settings footer when ntfy delivers alerts")
        case .bambuddyLog:
            String(localized: "NozzleCast reads the alerts your server sends to its notification providers from its notification log, whenever the app refreshes and in the background when iOS allows, so they can arrive late. For instant alerts, add a Webhook provider on your server pointing at your relay's /bambuddy/alerts.", comment: "Settings footer explaining the alert fallback")
        }
    }

    /// Asks for notification permission, then sets up whatever delivers alerts here.
    private func enableAlerts() async {
        if pushManager.authorizationStatus == .denied {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                await UIApplication.shared.open(url)
            }
            return
        }
        try? await pushManager.requestAuthorization()
        await store.updateRelayAlertDelivery()
        await store.updateRelayControlStatus()
        relayAlertsActive = PushSharedStore.relayAlertsActive
        switch alertSource {
        case .relay: break
        case .relayFeed:
            _ = await store.checkBambuddyAlerts()
            BambuddyAlertFeed.scheduleBackgroundCheck()
        case .ntfy: await store.discoverAndSubscribeNtfy()
        case .bambuddyLog:
            _ = await store.checkBambuddyAlerts()
            BambuddyAlertFeed.scheduleBackgroundCheck()
        }
        alertFeedStatusRefresh += 1
    }

    /// Drops the ntfy subscription and the imported config. Firebase itself stays set up until the
    /// app next launches (it can't be unconfigured), but with no topic nothing reaches it.
    private func removeFirebaseConfig() {
        pushManager.unsubscribeCurrent()
        FirebaseConfigStore.clear()
        firebaseConfigured = false
        BambuddyAlertFeed.scheduleBackgroundCheck()
        alertFeedStatusRefresh += 1
    }

    private func settingsRow(title: String, value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(NCColor.textPrimary)
            Spacer()
            Text(value).foregroundStyle(NCColor.textSecondary)
        }
    }
}

#Preview {
    SettingsView()
        .environment(AppStore(config: BambuddyConfig()))
        .preferredColorScheme(.dark)
}
