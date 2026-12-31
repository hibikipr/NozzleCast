import AVKit
import SwiftUI

/// Plays a print run's archived timelapse video from Bambuddy and offers the native iOS share sheet
/// to save or forward the file. Unconverted formats (e.g., raw AVI from P1S before server-side MP4
/// conversion) fall back to a shareable download view rather than failing silently.
struct TimelapsePlayerSheet: View {
    var record: PrintRecord
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(NCAppearance.storageKey) private var appearance: NCAppearance = .system

    private enum LoadState {
        case loading
        case playable(URL, AVPlayer)
        case unplayableFormat(URL)
        case failed(String)
    }

    @State private var loadState: LoadState = .loading
    @State private var downloadedURL: URL?

    var body: some View {
        NavigationStack {
            Group {
                switch loadState {
                case .loading:
                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(NCColor.accentLight)
                        Text("Loading timelapse…", comment: "Timelapse player loading state")
                            .ncFont(size: 13, relativeTo: .footnote)
                            .foregroundStyle(NCColor.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                case .playable(_, let player):
                    VStack(alignment: .leading, spacing: 16) {
                        VideoPlayer(player: player)
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(NCColor.printerWellBorder, lineWidth: 1)
                            )
                            .onDisappear { player.pause() }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(record.name.humanizedJobTitle)
                                .ncFont(size: 16, weight: .semibold, relativeTo: .headline)
                                .foregroundStyle(NCColor.textPrimary)
                            if let printerName = record.printerName, !printerName.isEmpty {
                                Text(printerName)
                                    .ncFont(size: 13, relativeTo: .subheadline)
                                    .foregroundStyle(NCColor.textSecondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(16)

                case .unplayableFormat(let url):
                    ContentUnavailableView {
                        Label(
                            String(localized: "Format not playable in app", comment: "Timelapse format unsupported by AVPlayer"),
                            systemImage: "film"
                        )
                    } description: {
                        Text(
                            "This timelapse is saved in \(url.pathExtension.uppercased()), which iOS can't play inline. Share or save it to open in another player.",
                            comment: "Explanation when a timelapse video cannot play inline"
                        )
                    } actions: {
                        ShareLink(item: url) {
                            Label(
                                String(localized: "Save or Share Video", comment: "Button to share an unplayable timelapse file"),
                                systemImage: "square.and.arrow.up"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(NCColor.accent)
                    }

                case .failed(let message):
                    ContentUnavailableView {
                        Label(
                            String(localized: "Couldn't load timelapse", comment: "Timelapse load error title"),
                            systemImage: "exclamationmark.triangle"
                        )
                    } description: {
                        Text(message)
                    } actions: {
                        Button(String(localized: "Retry", comment: "Retry loading timelapse")) {
                            Task { await load() }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(NCColor.accent)
                    }
                }
            }
            .background(NCColor.canvasBackground.ignoresSafeArea())
            .navigationTitle(Text("Timelapse", comment: "Timelapse sheet navigation title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let downloadedURL {
                    ToolbarItem(placement: .topBarLeading) {
                        ShareLink(item: downloadedURL) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel(Text("Share timelapse", comment: "Accessibility label for timelapse share button"))
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await load() }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(appearance.colorScheme)
    }

    private func load() async {
        loadState = .loading
        downloadedURL = nil
        do {
            let url = try await store.fetchTimelapseFile(for: record)
            guard !Task.isCancelled else { return }
            downloadedURL = url
            let asset = AVURLAsset(url: url)
            let isPlayable = (try? await asset.load(.isPlayable)) ?? false
            guard !Task.isCancelled else { return }
            if isPlayable {
                let player = AVPlayer(url: url)
                loadState = .playable(url, player)
                player.play()
            } else {
                loadState = .unplayableFormat(url)
            }
        } catch {
            guard !Task.isCancelled else { return }
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            loadState = .failed(message)
        }
    }
}
