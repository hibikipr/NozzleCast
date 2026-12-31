import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum SharedPayload: Sendable {
    case file(url: URL, filename: String)
    case webURL(URL)
}

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let rootView = ShareExtensionView(
            loadPayload: { [weak self] in
                await self?.extractPayload()
            },
            onClose: { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: nil)
            }
        )
        let hosting = UIHostingController(rootView: rootView)
        addChild(hosting)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        hosting.didMove(toParent: self)
    }

    private func extractPayload() async -> SharedPayload? {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else { return nil }
        for item in items {
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    if let url = await loadURL(from: provider, typeIdentifier: UTType.fileURL.identifier) {
                        return .file(url: url, filename: url.lastPathComponent)
                    }
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let url = await loadURL(from: provider, typeIdentifier: UTType.url.identifier),
                       let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                        return .webURL(url)
                    }
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.data.identifier) {
                    if let file = await copyDataItem(from: provider, typeIdentifier: UTType.data.identifier) {
                        return .file(url: file.url, filename: file.filename)
                    }
                }
            }
        }
        return nil
    }

    private func loadURL(from provider: NSItemProvider, typeIdentifier: String) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                if let url = item as? URL {
                    continuation.resume(returning: url)
                } else if let str = item as? String, let url = URL(string: str) {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func copyDataItem(from provider: NSItemProvider, typeIdentifier: String) async -> (url: URL, filename: String)? {
        let suggested = provider.suggestedName ?? "shared-model.3mf"
        return await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { tempURL, _ in
                guard let tempURL else {
                    continuation.resume(returning: nil)
                    return
                }
                let ext = tempURL.pathExtension.isEmpty ? "3mf" : tempURL.pathExtension
                let name = suggested.contains(".") ? suggested : "\(suggested).\(ext)"
                let dest = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
                do {
                    try FileManager.default.copyItem(at: tempURL, to: dest)
                    continuation.resume(returning: (dest, name))
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

private struct ShareExtensionView: View {
    var loadPayload: () async -> SharedPayload?
    var onClose: () -> Void

    @State private var credentials: ShareCredentials?
    @State private var payload: SharedPayload?
    @State private var folders: [(folder: ShareFolder, depth: Int)] = []
    @State private var selectedFolderID: Int?
    @State private var resolved: ShareMakerWorldResolve?
    @State private var selectedProfileID: Int?
    @State private var isLoading = true
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var successMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                if isLoading {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Preparing…")
                        }
                    }
                } else if credentials == nil {
                    Section {
                        Label("Connect your Bambuddy server in NozzleCast first.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                } else if let successMessage {
                    Section {
                        Label(successMessage, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                } else if let payload {
                    payloadSection(payload)
                    folderSection
                    if let errorMessage {
                        Section {
                            Label(errorMessage, systemImage: "xmark.circle.fill")
                                .foregroundStyle(.red)
                        }
                    }
                    Section {
                        Button {
                            Task { await submit(payload) }
                        } label: {
                            HStack {
                                Spacer()
                                if isSubmitting {
                                    ProgressView()
                                } else {
                                    Text(submitTitle(payload)).fontWeight(.semibold)
                                }
                                Spacer()
                            }
                        }
                        .disabled(isSubmitting)
                    }
                } else {
                    Section {
                        Text("No supported file or link found.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("NozzleCast Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(successMessage != nil ? "Done" : "Cancel") { onClose() }
                }
            }
            .task { await bootstrap() }
        }
    }

    @ViewBuilder
    private func payloadSection(_ payload: SharedPayload) -> some View {
        switch payload {
        case .file(_, let filename):
            Section("File") {
                Label(filename, systemImage: "doc.fill")
                    .lineLimit(2)
            }
        case .webURL(let url):
            Section("MakerWorld Link") {
                Text(url.absoluteString)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if let resolved {
                    if let title = resolved.designTitle, !title.isEmpty {
                        Text(title).fontWeight(.semibold)
                    }
                    if !resolved.instances.isEmpty {
                        Picker("Profile", selection: $selectedProfileID) {
                            ForEach(resolved.instances, id: \.stableID) { instance in
                                Text(instance.displayTitle).tag(Optional(instance.stableID))
                            }
                        }
                    }
                }
            }
        }
    }

    private var folderSection: some View {
        Section("Destination Folder") {
            Picker("Folder", selection: $selectedFolderID) {
                Text("Root (Default)").tag(Optional<Int>.none)
                ForEach(folders, id: \.folder.id) { entry in
                    let prefix = String(repeating: "  ", count: entry.depth)
                    Text("\(prefix)\(entry.folder.name)").tag(Optional(entry.folder.id))
                }
            }
        }
    }

    private func submitTitle(_ payload: SharedPayload) -> String {
        switch payload {
        case .file: return "Upload to Library"
        case .webURL: return "Import to Library"
        }
    }

    private func bootstrap() async {
        isLoading = true
        credentials = ShareKeychainReader.load()
        payload = await loadPayload()
        if let credentials {
            let client = ShareBambuddyClient(credentials: credentials)
            if let tree = try? await client.listFolders() {
                folders = ShareFolder.flatten(tree)
            }
            if case .webURL(let url) = payload {
                do {
                    let info = try await client.resolveMakerWorld(url: url.absoluteString)
                    resolved = info
                    selectedProfileID = info.profileId ?? info.instances.first?.stableID
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
        isLoading = false
    }

    private func submit(_ payload: SharedPayload) async {
        guard let credentials else { return }
        isSubmitting = true
        errorMessage = nil
        let client = ShareBambuddyClient(credentials: credentials)
        do {
            switch payload {
            case .file(let url, let filename):
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url)
                let uploaded = try await client.uploadFile(data: data, filename: filename, folderID: selectedFolderID)
                successMessage = uploaded.duplicateOf != nil
                    ? "\(uploaded.filename) is already in your library."
                    : "Uploaded \(uploaded.filename) to Bambuddy."
            case .webURL(let url):
                let info: ShareMakerWorldResolve
                if let resolved {
                    info = resolved
                } else {
                    info = try await client.resolveMakerWorld(url: url.absoluteString)
                }
                let imported = try await client.importMakerWorld(
                    modelID: info.modelId,
                    profileID: selectedProfileID ?? info.profileId ?? info.instances.first?.stableID,
                    folderID: selectedFolderID
                )
                successMessage = imported.wasExisting
                    ? "\(imported.filename) is already in your library."
                    : "Imported \(imported.filename) to Bambuddy."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isSubmitting = false
    }
}
