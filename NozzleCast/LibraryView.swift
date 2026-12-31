import SwiftUI
import UniformTypeIdentifiers

/// Bambuddy File Manager (folders, files, upload, MakerWorld import) and Projects browser.
struct LibraryView: View {
    enum Mode: Hashable { case files, projects }

    @Environment(AppStore.self) private var store
    @State private var mode: Mode = .files
    @State private var folderTrail: [LibraryFolder] = []
    @State private var searchText = ""
    @State private var selectedFileToPrint: LibraryFile?
    @State private var selectedProject: BambuddyProject?
    @State private var showFileImporter = false
    @State private var showMakerWorldImport = false
    @State private var statusBanner: String?
    @State private var isUploading = false

    private var currentFolderID: Int? { folderTrail.last?.id }

    private var visibleSubfolders: [LibraryFolder] {
        let base: [LibraryFolder]
        if let currentID = currentFolderID {
            base = LibraryFolder.find(id: currentID, in: store.libraryFolders)?.children ?? []
        } else {
            base = store.libraryFolders
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { $0.name.lowercased().contains(q) }
    }

    private var visibleFiles: [LibraryFile] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.libraryFiles }
        return store.libraryFiles.filter {
            $0.displayName.lowercased().contains(q) || $0.filename.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                FilterChip(title: String(localized: "Files", comment: "Library sub-tab"), isActive: mode == .files) {
                    mode = .files
                }
                FilterChip(title: String(localized: "Projects", comment: "Library sub-tab"), isActive: mode == .projects) {
                    mode = .projects
                }
                Spacer()
                if mode == .files && store.isLive {
                    Menu {
                        Button {
                            showFileImporter = true
                        } label: {
                            Label(String(localized: "Upload File…", comment: "Library import menu"), systemImage: "doc.badge.plus")
                        }
                        Button {
                            showMakerWorldImport = true
                        } label: {
                            Label(String(localized: "Import MakerWorld URL…", comment: "Library import menu"), systemImage: "link.badge.plus")
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if isUploading {
                                ProgressView().controlSize(.mini).tint(NCColor.accentLight)
                            } else {
                                Image(systemName: "plus")
                            }
                            Text("Import", comment: "Library import button")
                        }
                        .ncFont(size: 13, weight: .semibold, relativeTo: .footnote)
                        .foregroundStyle(NCColor.accentLight)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.08), in: Capsule())
                    }
                }
            }
            .padding(.horizontal, 16)

            if let statusBanner {
                Text(statusBanner)
                    .ncFont(size: 12.5, weight: .medium, relativeTo: .caption)
                    .foregroundStyle(NCColor.statusPrinting)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(cornerRadius: 12)
                    .padding(.horizontal, 16)
            }

            if store.isShowingDemoData {
                message(String(localized: "Library and Projects come from your Bambuddy server. Connect one in Settings.", comment: "Library tab in demo mode"))
            } else if mode == .files {
                filesContent
            } else {
                projectsContent
            }
        }
        .task(id: TaskKey(mode: mode, folderID: currentFolderID)) {
            if mode == .files {
                await store.loadLibrary(folderID: currentFolderID)
            } else {
                await store.loadProjects()
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.data, .zip],
            allowsMultipleSelection: false
        ) { result in
            Task { await handleFileImport(result) }
        }
        .sheet(item: $selectedFileToPrint) { file in
            ReprintSheet(libraryFile: file)
        }
        .sheet(item: $selectedProject) { project in
            ProjectFilesSheet(project: project)
        }
        .sheet(isPresented: $showMakerWorldImport) {
            MakerWorldImportSheet(folderID: currentFolderID) { importedName in
                statusBanner = String(localized: "Imported \(importedName)", comment: "MakerWorld import success banner")
            }
        }
    }

    private struct TaskKey: Hashable {
        var mode: Mode
        var folderID: Int?
    }

    // MARK: - Files

    @ViewBuilder
    private var filesContent: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button {
                    folderTrail = []
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder.fill")
                        Text("Root", comment: "Library breadcrumb root")
                    }
                    .ncFont(size: 12.5, weight: folderTrail.isEmpty ? .semibold : .regular, relativeTo: .caption)
                    .foregroundStyle(folderTrail.isEmpty ? NCColor.accentLight : NCColor.textSecondary)
                }
                .buttonStyle(.plain)

                ForEach(Array(folderTrail.enumerated()), id: \.element.id) { idx, folder in
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(NCColor.textTertiary)
                    Button {
                        folderTrail = Array(folderTrail.prefix(idx + 1))
                    } label: {
                        Text(folder.name)
                            .ncFont(size: 12.5, weight: idx == folderTrail.count - 1 ? .semibold : .regular, relativeTo: .caption)
                            .foregroundStyle(idx == folderTrail.count - 1 ? NCColor.accentLight : NCColor.textSecondary)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }

        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(NCColor.textTertiary)
            TextField(String(localized: "Filter files or folders", comment: "Library search placeholder"), text: $searchText)
                .ncFont(size: 14, relativeTo: .subheadline)
                .foregroundStyle(NCColor.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(NCColor.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .glassCard(cornerRadius: 12)
        .padding(.horizontal, 16)

        if store.isLoadingLibrary && visibleSubfolders.isEmpty && visibleFiles.isEmpty {
            ProgressView().tint(NCColor.accentLight)
                .frame(maxWidth: .infinity)
                .padding(.top, 48)
        } else if let error = store.libraryLoadError, visibleSubfolders.isEmpty && visibleFiles.isEmpty {
            message(String(localized: "Couldn't load library: \(error)", comment: "Library load error"))
        } else if visibleSubfolders.isEmpty && visibleFiles.isEmpty {
            message(String(localized: "This folder is empty.", comment: "Library empty folder state"))
        } else {
            LazyVStack(spacing: 8) {
                ForEach(visibleSubfolders) { folder in
                    Button {
                        folderTrail.append(folder)
                        searchText = ""
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: folder.isExternal ? "externaldrive.fill" : "folder.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(NCColor.accentLight)
                                .frame(width: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(folder.name)
                                    .ncFont(size: 14.5, weight: .semibold, relativeTo: .subheadline)
                                    .foregroundStyle(NCColor.textPrimary)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text("\(folder.fileCount) files", comment: "Library folder file count")
                                    if let project = folder.projectName, !project.isEmpty {
                                        Text("· \(project)")
                                    }
                                }
                                .ncFont(size: 12, relativeTo: .caption)
                                .foregroundStyle(NCColor.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(NCColor.textTertiary)
                        }
                        .padding(12)
                        .glassCard(cornerRadius: 16)
                    }
                    .buttonStyle(.plain)
                }

                ForEach(visibleFiles) { file in
                    LibraryFileRow(file: file) {
                        selectedFileToPrint = file
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Projects

    @ViewBuilder
    private var projectsContent: some View {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = q.isEmpty ? store.projects : store.projects.filter { $0.name.lowercased().contains(q) }

        if filtered.isEmpty {
            message(String(localized: "No projects found on your server.", comment: "Projects empty state"))
        } else {
            LazyVStack(spacing: 10) {
                ForEach(filtered) { project in
                    Button {
                        selectedProject = project
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(project.colorHex.map { Color(hex: $0) } ?? NCColor.accent)
                                    .frame(width: 10, height: 10)
                                Text(project.name)
                                    .ncFont(size: 15, weight: .semibold, relativeTo: .headline)
                                    .foregroundStyle(NCColor.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Text(project.status.capitalized)
                                    .ncFont(size: 11, weight: .semibold, relativeTo: .caption2)
                                    .foregroundStyle(NCColor.textSecondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.white.opacity(0.08), in: Capsule())
                            }

                            if let progress = project.effectiveProgress {
                                ProgressView(value: progress)
                                    .tint(project.colorHex.map { Color(hex: $0) } ?? NCColor.accent)
                            }

                            HStack(spacing: 12) {
                                if let target = project.targetCount, target > 0 {
                                    Text("\(project.completedCount)/\(target) done", comment: "Project completion ratio")
                                } else {
                                    Text("\(project.completedCount) done", comment: "Project completed count")
                                }
                                Text("\(project.archiveCount) prints", comment: "Project archive count")
                                if project.queueCount > 0 {
                                    Text("\(project.queueCount) queued", comment: "Project queued count")
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(NCColor.textTertiary)
                            }
                            .ncFont(size: 12, relativeTo: .caption)
                            .foregroundStyle(NCColor.textSecondary)
                        }
                        .padding(14)
                        .glassCard(cornerRadius: 18)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func handleFileImport(_ result: Result<[URL], Error>) async {
        guard case .success(let urls) = result, let url = urls.first else {
            if case .failure(let error) = result {
                store.actionError = error.localizedDescription
            }
            return
        }
        let secured = url.startAccessingSecurityScopedResource()
        defer { if secured { url.stopAccessingSecurityScopedResource() } }
        isUploading = true
        defer { isUploading = false }
        do {
            let data = try Data(contentsOf: url)
            let uploaded = try await store.uploadLibraryFile(data: data, filename: url.lastPathComponent, folderID: currentFolderID)
            statusBanner = uploaded.duplicateOf != nil
                ? String(localized: "\(uploaded.filename) already exists in your library.", comment: "Duplicate file upload note")
                : String(localized: "Uploaded \(uploaded.filename)", comment: "File upload success banner")
        } catch {
            store.actionError = error.localizedDescription
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .ncFont(size: 13, relativeTo: .footnote)
            .foregroundStyle(NCColor.textTertiary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 32)
            .padding(.top, 40)
    }
}

struct LibraryFileRow: View {
    var file: LibraryFile
    var onPrint: () -> Void
    @Environment(AppStore.self) private var store

    var body: some View {
        HStack(spacing: 12) {
            PrintThumbnailView(key: "libfile-\(file.id)", size: 48) {
                (await store.libraryThumbnailData(fileID: file.id)).flatMap(UIImage.init(data:))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(file.displayName.humanizedJobTitle)
                    .ncFont(size: 14, weight: .semibold, relativeTo: .subheadline)
                    .foregroundStyle(NCColor.textPrimary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text(file.fileType.uppercased())
                        .ncFont(size: 10.5, weight: .bold, relativeTo: .caption2)
                        .foregroundStyle(NCColor.accentLight)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(NCColor.accent.opacity(0.2), in: Capsule())
                    if let model = file.slicedForModel, !model.isEmpty {
                        Text(model)
                    }
                    if let duration = file.formattedDuration {
                        Text("· \(duration)")
                    }
                    if let grams = file.formattedGrams {
                        Text("· \(grams)")
                    }
                }
                .ncFont(size: 11.5, relativeTo: .caption2)
                .foregroundStyle(NCColor.textSecondary)
                .lineLimit(1)
            }
            Spacer(minLength: 6)
            if file.isPrintable {
                Button(action: onPrint) {
                    Text("Print", comment: "Library file row print button")
                        .ncFont(size: 12.5, weight: .semibold, relativeTo: .caption)
                        .foregroundStyle(NCColor.onAccent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(NCColor.accent, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .glassCard(cornerRadius: 16)
    }
}

struct ProjectFilesSheet: View {
    var project: BambuddyProject
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(NCAppearance.storageKey) private var appearance: NCAppearance = .system
    @State private var files: [LibraryFile] = []
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var fileToPrint: LibraryFile?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 8) {
                    if isLoading {
                        ProgressView().tint(NCColor.accentLight).padding(.top, 48)
                    } else if let loadError {
                        Text(loadError)
                            .ncFont(size: 13, relativeTo: .footnote)
                            .foregroundStyle(NCColor.textTertiary)
                            .padding(.top, 40)
                    } else if files.isEmpty {
                        ContentUnavailableView(
                            String(localized: "No Linked Files", comment: "Project files empty state"),
                            systemImage: "doc",
                            description: Text("No library files are linked to this project yet.", comment: "Project files empty description")
                        )
                        .padding(.top, 36)
                    } else {
                        ForEach(files) { file in
                            LibraryFileRow(file: file) {
                                fileToPrint = file
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(NCColor.canvasBackground.ignoresSafeArea())
            .navigationTitle(project.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $fileToPrint) { file in
                ReprintSheet(libraryFile: file)
            }
            .task {
                isLoading = true
                do {
                    files = try await store.fetchProjectFiles(projectID: project.id)
                } catch {
                    loadError = error.localizedDescription
                }
                isLoading = false
            }
        }
        .preferredColorScheme(appearance.colorScheme)
    }
}

struct MakerWorldImportSheet: View {
    var folderID: Int?
    var onImported: (String) -> Void
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(NCAppearance.storageKey) private var appearance: NCAppearance = .system

    @State private var urlText = ""
    @State private var resolved: BambuddyMakerWorldResolveDTO?
    @State private var selectedProfileID: Int?
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://makerworld.com/models/...", text: $urlText)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        Task { await resolve() }
                    } label: {
                        HStack {
                            Text("Resolve Model", comment: "MakerWorld resolve button")
                            Spacer()
                            if isWorking && resolved == nil { ProgressView() }
                        }
                    }
                    .disabled(isWorking || urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("MakerWorld URL", comment: "MakerWorld import sheet header")
                }

                if let resolved {
                    Section {
                        if let title = resolved.designTitle, !title.isEmpty {
                            Text(title)
                                .ncFont(size: 14.5, weight: .semibold, relativeTo: .subheadline)
                        }
                        if !resolved.instances.isEmpty {
                            Picker(String(localized: "Profile", comment: "MakerWorld profile picker"), selection: $selectedProfileID) {
                                ForEach(resolved.instances, id: \.stableID) { inst in
                                    Text(inst.displayTitle).tag(Optional(inst.stableID))
                                }
                            }
                        }
                        Button {
                            Task { await performImport(resolved) }
                        } label: {
                            HStack {
                                Spacer()
                                if isWorking {
                                    ProgressView().tint(NCColor.onAccent)
                                } else {
                                    Text("Import to Library", comment: "MakerWorld confirm import button")
                                        .fontWeight(.semibold)
                                }
                                Spacer()
                            }
                        }
                        .disabled(isWorking)
                        .listRowBackground(NCColor.accent)
                        .foregroundStyle(NCColor.onAccent)
                    } header: {
                        Text("Ready to Import", comment: "MakerWorld resolved section")
                    }
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(NCColor.statusError)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(NCColor.canvasBackground.ignoresSafeArea())
            .navigationTitle(String(localized: "Import MakerWorld", comment: "MakerWorld import sheet title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .preferredColorScheme(appearance.colorScheme)
    }

    private func resolve() async {
        isWorking = true
        errorMessage = nil
        do {
            let dto = try await store.resolveMakerWorldURL(urlText.trimmingCharacters(in: .whitespacesAndNewlines))
            resolved = dto
            selectedProfileID = dto.profileId ?? dto.instances.first?.stableID
        } catch {
            errorMessage = error.localizedDescription
        }
        isWorking = false
    }

    private func performImport(_ dto: BambuddyMakerWorldResolveDTO) async {
        isWorking = true
        errorMessage = nil
        do {
            let imported = try await store.importMakerWorld(modelID: dto.modelId, profileID: selectedProfileID, folderID: folderID)
            onImported(imported.filename)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
        isWorking = false
    }
}
