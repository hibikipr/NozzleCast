import SwiftUI

struct RelayConnectionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppStore.self) private var store
    @AppStorage(NCAppearance.storageKey) private var appearance: NCAppearance = .system
    @State private var pushManager = PushNotificationManager.shared

    @State private var urlString: String
    @State private var authSecret: String
    @State private var saveError: String?

    init() {
        let existing = RelayConfigStore.load()
        _urlString = State(initialValue: existing?.url.absoluteString ?? "")
        _authSecret = State(initialValue: existing?.authSecret ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://relay.example.com", text: $urlString)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    SecureField("Registration Secret", text: $authSecret)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Push-to-Start Relay")
                } footer: {
                    Text("Your self-hosted nozzlecast-relay's URL and RELAY_AUTH_SECRET. This lets a Live Activity start the instant a print begins, even while your phone is locked.")
                }

                if let saveError {
                    Section {
                        Label(saveError, systemImage: "xmark.circle.fill")
                            .foregroundStyle(NCColor.statusError)
                    }
                }

                Section {
                    Button {
                        save()
                    } label: {
                        HStack {
                            Spacer()
                            Text("Save")
                            Spacer()
                        }
                    }
                    .disabled(urlString.isEmpty || authSecret.isEmpty)
                    .listRowBackground(NCColor.accent)
                    .foregroundStyle(NCColor.onAccent)
                }

                if RelayConfigStore.isConfigured {
                    Section {
                        Button(role: .destructive) {
                            RelayConfigStore.clear()
                            PushSharedStore.relayAlertsPush = false
                            PushSharedStore.relayAlertsActive = false
                            pushManager.clearRelayRegistrationState()
                            store.clearRelayControlStatus()
                            dismiss()
                        } label: {
                            HStack {
                                Spacer()
                                Text("Disconnect")
                                Spacer()
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(NCColor.canvasBackground.ignoresSafeArea())
            .navigationTitle("Push-to-Start Relay")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .preferredColorScheme(appearance.colorScheme)
    }

    private func save() {
        do {
            _ = try RelayConfigStore.save(urlString: urlString, authSecret: authSecret)
            saveError = nil
            // Re-arm here too: both observers no-op unless RelayConfigStore.isConfigured, which
            // it wasn't yet when this process launched.
            pushManager.startObservingActivityKitTokens()
            Task {
                await pushManager.registerAllTokensForCurrentRelay()
                await store.updateRelayControlStatus()
            }
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
