import SwiftUI
import UIKit

/// Interactive top-down plate view and list for excluding failed objects mid-print.
struct SkipObjectsSheet: View {
    var printerID: String

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(NCAppearance.storageKey) private var appearance: NCAppearance = .system

    @State private var snapshot: PrintableObjectsSnapshot?
    @State private var plateImage: UIImage?
    @State private var selectedIDs: Set<Int> = []
    @State private var isLoading = true
    @State private var isSubmitting = false
    @State private var loadError: String?
    @State private var actionFeedback: String?
    @State private var showConfirmSkip = false

    private var printer: Printer? { store.printer(printerID) }
    private var lacksDeveloperMode: Bool { printer?.lacksDeveloperMode == true }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if lacksDeveloperMode {
                        developerModeBanner
                    }

                    if let feedback = actionFeedback {
                        Text(feedback)
                            .ncFont(size: 13, weight: .medium, relativeTo: .footnote)
                            .foregroundStyle(NCColor.statusPrinting)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .glassCard(cornerRadius: 14)
                    }

                    if isLoading {
                        VStack(spacing: 12) {
                            ProgressView().tint(NCColor.accentLight)
                            Text("Loading plate objects…", comment: "Skip objects loading state")
                                .ncFont(size: 13, relativeTo: .footnote)
                                .foregroundStyle(NCColor.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                    } else if let loadError {
                        VStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.title2)
                                .foregroundStyle(NCColor.statusWarning)
                            Text(loadError)
                                .ncFont(size: 13, relativeTo: .footnote)
                                .foregroundStyle(NCColor.textSecondary)
                                .multilineTextAlignment(.center)
                            Button("Retry") {
                                Task { await load(reload: false) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(NCColor.accent)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                        .padding(.horizontal, 24)
                    } else if let snapshot {
                        if snapshot.objects.isEmpty {
                            ContentUnavailableView(
                                String(localized: "No Objects Reported", comment: "Skip objects empty title"),
                                systemImage: "cube.transparent",
                                description: Text("The printer hasn't reported selectable objects for this plate yet.", comment: "Skip objects empty description")
                            )
                            .padding(.vertical, 40)
                        } else {
                            plateView(snapshot)
                            objectList(snapshot)
                        }
                    }
                }
                .padding(16)
                .padding(.bottom, selectedIDs.isEmpty ? 20 : 88)
            }
            .background(NCColor.canvasBackground.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                if !selectedIDs.isEmpty && !lacksDeveloperMode {
                    skipBar
                }
            }
            .navigationTitle(String(localized: "Skip Objects", comment: "Skip objects sheet title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Close", comment: "Close button")) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await load(reload: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoading || isSubmitting)
                    .accessibilityLabel(String(localized: "Reload objects from 3MF", comment: "Reload printable objects button"))
                }
            }
            .alert(
                selectedIDs.count == 1
                    ? String(localized: "Skip 1 Object?", comment: "Skip single object alert title")
                    : String(localized: "Skip \(selectedIDs.count) Objects?", comment: "Skip multiple objects alert title"),
                isPresented: $showConfirmSkip
            ) {
                Button(String(localized: "Cancel", comment: "Cancel button"), role: .cancel) {}
                Button(String(localized: "Skip", comment: "Confirm skip objects button"), role: .destructive) {
                    Task { await submitSkip() }
                }
            } message: {
                Text("Skipped objects cannot be resumed during this print.", comment: "Skip objects confirmation message")
            }
        }
        .preferredColorScheme(appearance.colorScheme)
        .task { await load(reload: false) }
    }

    private var developerModeBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(NCColor.statusWarning)
            Text("Developer LAN mode is off — objects can be inspected, but skipping requires Developer LAN mode.", comment: "Skip objects banner when developer mode is disabled")
                .ncFont(size: 12.5, relativeTo: .caption)
                .foregroundStyle(NCColor.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glassCard(cornerRadius: 14)
    }

    private func plateView(_ snapshot: PrintableObjectsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tap an object pin to mark it for skipping.", comment: "Skip objects plate helper text")
                .ncFont(size: 12.5, relativeTo: .caption)
                .foregroundStyle(NCColor.textSecondary)

            GeometryReader { proxy in
                ZStack {
                    if let plateImage {
                        Image(uiImage: plateImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .opacity(0.88)
                    } else {
                        plateGrid
                    }

                    ForEach(Array(snapshot.objects.enumerated()), id: \.element.id) { index, object in
                        if let pos = snapshot.normalizedPosition(for: object) {
                            let isSelected = selectedIDs.contains(object.id)
                            Button {
                                toggleSelection(object)
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(pinColor(object: object, isSelected: isSelected))
                                        .frame(width: 30, height: 30)
                                        .overlay(Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: isSelected ? 2.5 : 1.5))
                                        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                                    if isSelected {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(.white)
                                    } else {
                                        Text("\(index + 1)")
                                            .font(.system(size: 12, weight: .bold).monospacedDigit())
                                            .foregroundStyle(object.skipped ? NCColor.textTertiary : .white)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(object.skipped || lacksDeveloperMode || isSubmitting)
                            .position(
                                x: proxy.size.width * pos.x,
                                y: proxy.size.height * pos.y
                            )
                            .accessibilityLabel("\(object.name), \(statusText(object: object, isSelected: isSelected))")
                        }
                    }
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .glassCard(cornerRadius: 18)
        }
    }

    private var plateGrid: some View {
        Canvas { context, size in
            let step = size.width / 8
            var path = Path()
            for i in 1..<8 {
                let offset = CGFloat(i) * step
                path.move(to: CGPoint(x: offset, y: 0))
                path.addLine(to: CGPoint(x: offset, y: size.height))
                path.move(to: CGPoint(x: 0, y: offset))
                path.addLine(to: CGPoint(x: size.width, y: offset))
            }
            context.stroke(path, with: .color(.white.opacity(0.08)), lineWidth: 1)
        }
    }

    private func objectList(_ snapshot: PrintableObjectsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Objects (\(snapshot.total))", comment: "Skip objects list header")
                    .ncFont(size: 13, weight: .semibold, relativeTo: .subheadline)
                    .foregroundStyle(NCColor.textSecondary)
                Spacer()
                if snapshot.skippedCount > 0 {
                    Text("\(snapshot.skippedCount) skipped", comment: "Skipped objects count")
                        .ncFont(size: 12, relativeTo: .caption)
                        .foregroundStyle(NCColor.textTertiary)
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(snapshot.objects.enumerated()), id: \.element.id) { index, object in
                    let isSelected = selectedIDs.contains(object.id)
                    Button {
                        toggleSelection(object)
                    } label: {
                        HStack(spacing: 12) {
                            Text("\(index + 1)")
                                .ncFont(size: 12, weight: .bold, relativeTo: .caption)
                                .monospacedDigit()
                                .foregroundStyle(object.skipped ? NCColor.textTertiary : .white)
                                .frame(width: 24, height: 24)
                                .background(pinColor(object: object, isSelected: isSelected), in: Circle())

                            Text(object.name)
                                .ncFont(size: 14, weight: .medium, relativeTo: .subheadline)
                                .foregroundStyle(object.skipped ? NCColor.textTertiary : NCColor.textPrimary)
                                .strikethrough(object.skipped)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)

                            Spacer(minLength: 8)

                            Text(statusText(object: object, isSelected: isSelected))
                                .ncFont(size: 11.5, weight: .semibold, relativeTo: .caption2)
                                .foregroundStyle(badgeColor(object: object, isSelected: isSelected))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(badgeColor(object: object, isSelected: isSelected).opacity(0.16), in: Capsule())
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(object.skipped || lacksDeveloperMode || isSubmitting)

                    if index < snapshot.objects.count - 1 {
                        Divider().overlay(Color.white.opacity(0.06)).padding(.leading, 50)
                    }
                }
            }
            .glassCard(cornerRadius: 18)
        }
    }

    private var skipBar: some View {
        VStack(spacing: 0) {
            Button(role: .destructive) {
                showConfirmSkip = true
            } label: {
                HStack(spacing: 8) {
                    if isSubmitting {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "forward.end.fill")
                    }
                    Text(
                        selectedIDs.count == 1
                            ? String(localized: "Skip 1 Object", comment: "Submit skip single object button")
                            : String(localized: "Skip \(selectedIDs.count) Objects", comment: "Submit skip multiple objects button")
                    )
                    .ncFont(size: 15, weight: .semibold, relativeTo: .headline)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(NCColor.statusError, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isSubmitting)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(.ultraThinMaterial)
    }

    private func pinColor(object: PrintableObject, isSelected: Bool) -> Color {
        if object.skipped { return Color.gray.opacity(0.45) }
        if isSelected { return NCColor.statusError }
        return NCColor.statusPrinting
    }

    private func badgeColor(object: PrintableObject, isSelected: Bool) -> Color {
        if object.skipped { return NCColor.textTertiary }
        if isSelected { return NCColor.statusError }
        return NCColor.statusPrinting
    }

    private func statusText(object: PrintableObject, isSelected: Bool) -> String {
        if object.skipped { return String(localized: "Skipped", comment: "Object status: already skipped") }
        if isSelected { return String(localized: "Skip", comment: "Object status: selected to skip") }
        return String(localized: "Active", comment: "Object status: currently printing")
    }

    private func toggleSelection(_ object: PrintableObject) {
        guard !object.skipped, !lacksDeveloperMode else { return }
        if selectedIDs.contains(object.id) {
            selectedIDs.remove(object.id)
        } else {
            selectedIDs.insert(object.id)
        }
    }

    private func load(reload: Bool) async {
        isLoading = true
        loadError = nil
        do {
            async let objectsTask = store.fetchPrintableObjects(printerID: printerID, reload: reload)
            async let imageTask = store.fetchTopDownPlateImage(printerID: printerID)
            let fetched = try await objectsTask
            let imageData = await imageTask
            snapshot = fetched
            plateImage = imageData.flatMap(UIImage.init(data:))
            selectedIDs.formIntersection(Set(fetched.objects.filter { !$0.skipped }.map(\.id)))
        } catch {
            loadError = error.localizedDescription
        }
        isLoading = false
    }

    private func submitSkip() async {
        let ids = selectedIDs.sorted()
        guard !ids.isEmpty else { return }
        isSubmitting = true
        loadError = nil
        actionFeedback = nil
        do {
            let message = try await store.skipObjects(printerID: printerID, objectIDs: ids)
            actionFeedback = message ?? String(localized: "Skipped \(ids.count) object(s).", comment: "Skip objects success message")
            selectedIDs.removeAll()
            await load(reload: false)
        } catch {
            loadError = error.localizedDescription
        }
        isSubmitting = false
    }
}
