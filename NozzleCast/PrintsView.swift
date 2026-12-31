import SwiftUI

/// Bambuddy's print queue and print history, with "How did it come out?" on finished prints.
struct PrintsView: View {
    enum Segment: Hashable { case queue, history, library, stats }

    enum HistoryFilter: CaseIterable, Hashable {
        case all, unrated, good, rejected, failed

        var title: String {
            switch self {
            case .all: String(localized: "All", comment: "Print history filter")
            case .unrated: String(localized: "Needs Verdict", comment: "Print history filter: finished prints nobody rated yet")
            case .good: String(localized: "Good", comment: "Print history filter")
            case .rejected: String(localized: "Rejected", comment: "Print history filter")
            case .failed: String(localized: "Failed", comment: "Print history filter: failed or cancelled prints")
            }
        }

        func includes(_ record: PrintRecord) -> Bool {
            switch self {
            case .all: true
            case .unrated: record.isAwaitingVerdict
            case .good: record.verdict == .good
            case .rejected: record.verdict == .reject
            case .failed: record.outcome == .failed || record.outcome == .cancelled
            }
        }
    }

    @Environment(AppStore.self) private var store
    @Environment(\.openScanner) private var openScanner
    @Binding var selectedTab: RootTab
    @State private var segment: Segment = .queue
    @State private var historyFilter: HistoryFilter = .all
    @State private var pendingRemoval: QueuedPrint?
    @State private var pendingStart: QueuedPrint?
    @State private var loadMoreToken = 0
    @State private var loadMoreFailed = false

    private struct PaginationKey: Hashable {
        var count: Int
        var token: Int
    }

    private var isFirstLoad: Bool { !store.hasLoadedPrints && store.isLoadingPrints && !store.isShowingDemoData }

    private var filteredHistory: [PrintRecord] {
        store.printHistory.filter(historyFilter.includes)
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        header

                        if store.showsDemoDataBanner {
                            DemoDataBanner(connectionStatus: store.connectionStatus) { selectedTab = .settings }
                                .padding(.horizontal, 16)
                        } else if let message = store.serverUnreachableMessage {
                            ServerUnreachableBanner(message: message) { selectedTab = .settings }
                                .padding(.horizontal, 16)
                        }

                        Picker(selection: $segment) {
                            Text("Queue", comment: "Prints tab segment").tag(Segment.queue)
                            Text("History", comment: "Prints tab segment").tag(Segment.history)
                            Text("Library", comment: "Prints tab segment").tag(Segment.library)
                            Text("Stats", comment: "Prints tab segment: Bambuddy's print statistics").tag(Segment.stats)
                        } label: {
                            EmptyView()
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 16)

                        if segment == .stats {
                            PrintStatsView()
                        } else if segment == .library {
                            LibraryView()
                        } else if isFirstLoad {
                            VStack(spacing: 14) {
                                ProgressView().tint(NCColor.accentLight)
                                Text("Loading prints…")
                                    .ncFont(size: 13, relativeTo: .footnote)
                                    .foregroundStyle(NCColor.textTertiary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 80)
                        } else if let error = store.printsLoadError, !store.hasLoadedPrints {
                            emptyState(String(localized: "Couldn't load prints: \(error)", comment: "Prints tab load error"))
                        } else {
                            switch segment {
                            case .queue: queueContent
                            case .history: historyContent
                            case .library, .stats: EmptyView()
                            }
                        }
                    }
                    .padding(.bottom, 108)
                }
                .background(AmbientCanvasBackdrop(primaryTint: NCColor.accent, secondaryTint: NCColor.statusPrinting))
                .navigationBarHidden(true)
                .refreshable {
                    loadMoreFailed = false
                    loadMoreToken += 1
                    await store.loadPrints()
                }
                .task { await store.loadPrints() }
                .onChange(of: store.printHistory.count) {
                    loadMoreFailed = false
                }

                ScanOrbButton { openScanner() }
                    .padding(.trailing, 20)
                    .padding(.bottom, 16)
            }
            .confirmationDialog(
                Text("Print anyway?", comment: "Title when the server held a queued print over its filament"),
                isPresented: Binding(get: { store.filamentHold != nil }, set: { if !$0 { store.filamentHold = nil } }),
                titleVisibility: .visible,
                presenting: store.filamentHold
            ) { prompt in
                Button(String(localized: "Print Anyway", comment: "Start a queued print despite the server's filament check")) {
                    store.startQueuedPrint(prompt.itemID, skipFilamentCheck: true)
                }
                Button(String(localized: "Keep Waiting", comment: "Leave a held print in the queue"), role: .cancel) {}
            } message: { prompt in
                Text(Self.filamentHoldMessage(prompt))
            }
        }
    }

    static func filamentHoldMessage(_ prompt: AppStore.FilamentHoldPrompt) -> String {
        let reason = prompt.hold.errorDescription ?? ""
        let details = prompt.hold.problems.joined(separator: "\n")
        let consequence = switch prompt.hold.kind {
        case .notLoaded: String(localized: "\(prompt.destination) will print \(prompt.name) with whatever is loaded.", comment: "What Print Anyway does when the filament isn't loaded")
        case .tooShort: String(localized: "\(prompt.destination) may run out partway through \(prompt.name).", comment: "What Print Anyway does when a spool is too short")
        }
        return [reason, details, consequence].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Prints")
                .ncFont(size: 34, weight: .bold, relativeTo: .largeTitle)
                .foregroundStyle(NCColor.textPrimary)
            Text(summary)
                .ncFont(size: 15, relativeTo: .subheadline)
                .foregroundStyle(NCColor.textSecondary)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var summary: AttributedString {
        let queued = store.queue.count
        let unrated = store.printHistory.filter(\.isAwaitingVerdict).count
        if unrated > 0 {
            return AttributedString(localized: "^[\(queued) job](inflect: true) queued · \(unrated) to rate", comment: "Prints tab header, e.g. '3 jobs queued · 2 to rate'")
        }
        return AttributedString(localized: "^[\(queued) job](inflect: true) queued", comment: "Prints tab header")
    }

    // MARK: Queue

    @ViewBuilder
    private var queueContent: some View {
        if !store.queueTodoGroups.isEmpty {
            QueueTodoCard(groups: store.queueTodoGroups, totalCount: store.queueTodoCount)
                .padding(.horizontal, 16)
        }
        if store.queue.isEmpty {
            emptyState(String(localized: "Nothing queued. Jobs added to your server's print queue show up here.", comment: "Empty print queue"))
        } else {
            ForEach(store.queue) { item in
                QueueRow(
                    item: item,
                    startBlockedReason: startBlockedReason(item),
                    onStart: { pendingStart = item },
                    onRemove: { pendingRemoval = item }
                )
                .padding(.horizontal, 16)
                // On the row, not the scroll view: on iPad a confirmation dialog is a popover
                // pointing at the view it's attached to.
                .confirmationDialog(
                    Text("Remove from the queue?", comment: "Confirmation title for removing a queued print"),
                    isPresented: Binding(get: { pendingRemoval?.id == item.id }, set: { if !$0 { pendingRemoval = nil } }),
                    titleVisibility: .visible
                ) {
                    Button(String(localized: "Remove \(item.name)", comment: "Confirm removing a queued print"), role: .destructive) {
                        store.removeQueuedPrint(item.id)
                    }
                } message: {
                    Text("The file stays on your server; only the queued job is removed.", comment: "Explains what removing a queued print does")
                }
                .confirmationDialog(
                    Text("Start this print?", comment: "Confirmation title for starting a staged queued print"),
                    isPresented: Binding(get: { pendingStart?.id == item.id }, set: { if !$0 { pendingStart = nil } }),
                    titleVisibility: .visible
                ) {
                    Button(String(localized: "Start", comment: "Confirm starting a staged queued print")) {
                        store.startQueuedPrint(item.id)
                    }
                } message: {
                    Text("Your server sends it to \(item.destination) as soon as the printer is free. Make sure the build plate is clear.", comment: "Explains what starting a staged print does")
                }
            }
        }
    }

    private func startBlockedReason(_ item: QueuedPrint) -> String? {
        guard let printerID = item.printerID, store.printer(printerID)?.lacksDeveloperMode == true else { return nil }
        return String(localized: "Developer LAN mode is off on \(item.destination), so it won't accept a print from your server.", comment: "Why a queued print can't be started")
    }

    // MARK: History

    @ViewBuilder
    private var historyContent: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(HistoryFilter.allCases, id: \.self) { filter in
                    FilterChip(title: filter.title, isActive: historyFilter == filter) { historyFilter = filter }
                }
            }
            .padding(.horizontal, 16)
        }

        let history = filteredHistory
        if history.isEmpty && !store.hasMorePrintHistory {
            emptyState(store.printHistory.isEmpty
                ? String(localized: "No prints yet.", comment: "Empty print history")
                : String(localized: "No prints match this filter.", comment: "Print history filter shows nothing"))
        } else {
            ForEach(history) { record in
                HistoryRow(record: record)
                    .padding(.horizontal, 16)
            }
            if store.hasMorePrintHistory {
                // Pages in when scrolled to; a filter that matches few records still reaches older
                // ones because this row keeps appearing at the end.
                Group {
                    if loadMoreFailed {
                        Button {
                            loadMoreFailed = false
                            loadMoreToken += 1
                        } label: {
                            Label(
                                String(localized: "Couldn't load more · Tap to retry", comment: "Print history pagination retry button"),
                                systemImage: "arrow.clockwise"
                            )
                            .ncFont(size: 13, weight: .medium, relativeTo: .footnote)
                            .foregroundStyle(NCColor.accentLight)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 16)
                            .background(Capsule().fill(NCColor.surfaceSubtle))
                        }
                        .buttonStyle(.plain)
                    } else {
                        ProgressView()
                            .tint(NCColor.accentLight)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .task(id: PaginationKey(count: store.printHistory.count, token: loadMoreToken)) {
                    guard !loadMoreFailed else { return }
                    while store.isLoadingPrints && !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(150))
                    }
                    guard !Task.isCancelled else { return }
                    let countBefore = store.printHistory.count
                    await store.loadMorePrintHistory()
                    guard !Task.isCancelled else { return }
                    if store.hasMorePrintHistory && store.printHistory.count == countBefore {
                        loadMoreFailed = true
                    }
                }
            }
        }
    }

    private func emptyState(_ text: String) -> some View {
        Text(text)
            .ncFont(size: 13, relativeTo: .footnote)
            .foregroundStyle(NCColor.textTertiary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 32)
            .padding(.top, 40)
    }
}

// MARK: - Queue To Do card (Bambuddy 1.4+)

private struct QueueTodoCard: View {
    var groups: [QueueTodoGroup]
    var totalCount: Int
    @Environment(AppStore.self) private var store
    @State private var isExpanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy(duration: 0.22)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checklist")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NCColor.statusWarning)
                    Text("Needs Action", comment: "Queue To Do card header")
                        .ncFont(size: 14, weight: .bold, relativeTo: .subheadline)
                        .foregroundStyle(NCColor.textPrimary)
                    Text("\(totalCount)")
                        .ncFont(size: 11, weight: .bold, relativeTo: .caption2)
                        .foregroundStyle(.black)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(NCColor.statusWarning))
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(NCColor.textTertiary)
                }
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.printerName)
                                .ncFont(size: 12.5, weight: .semibold, relativeTo: .caption)
                                .foregroundStyle(NCColor.textSecondary)

                            ForEach(group.entries) { entry in
                                todoEntryRow(group: group, entry: entry)
                            }
                        }
                    }
                }
            }
        }
        .padding(13)
        .glassCard(cornerRadius: 20, tint: NCColor.statusWarning)
    }

    @ViewBuilder
    private func todoEntryRow(group: QueueTodoGroup, entry: QueueTodoEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: entry.kind.symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(entry.kind.isWarning ? NCColor.statusError : NCColor.statusWarning)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.kind.title)
                        .ncFont(size: 13.5, weight: .semibold, relativeTo: .footnote)
                        .foregroundStyle(NCColor.textPrimary)
                    if let detail = entry.detail {
                        Text(detail)
                            .ncFont(size: 12, relativeTo: .caption)
                            .foregroundStyle(NCColor.textSecondary)
                    }
                    if !entry.jobs.isEmpty {
                        Text(entry.jobs.map { $0.name.humanizedJobTitle }.joined(separator: ", "))
                            .ncFont(size: 11.5, relativeTo: .caption2)
                            .foregroundStyle(NCColor.textTertiary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
            }

            if !entry.filaments.isEmpty {
                FlowLayout(spacing: 6, rowSpacing: 6) {
                    ForEach(entry.filaments) { fil in
                        HStack(spacing: 5) {
                            if let hex = fil.colorHex {
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 9, height: 9)
                                    .overlay(Circle().strokeBorder(NCColor.printerWellBorder, lineWidth: 0.5))
                            }
                            Text(fil.colorName.map { "\(fil.type) · \($0)" } ?? fil.type)
                                .lineLimit(1)
                            if fil.noStock {
                                Text("Out of stock", comment: "Queue To Do filament chip when inventory has none left")
                                    .foregroundStyle(NCColor.statusError)
                            } else if fil.isShort, let grams = fil.requiredGrams {
                                Text("Needs \(Int(grams.rounded())) g", comment: "Queue To Do filament chip when spool is short")
                                    .foregroundStyle(NCColor.statusWarning)
                            }
                        }
                        .ncFont(size: 11.5, weight: .medium, relativeTo: .caption2)
                        .foregroundStyle(NCColor.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(NCColor.surfaceSubtle))
                    }
                }
                .padding(.leading, 20)
            }

            if entry.kind == .plateClear, let printerID = group.printerID {
                Button {
                    store.clearPlate(printerID)
                    Task { await store.loadPrints() }
                } label: {
                    Text("Mark Plate Clear", comment: "Queue To Do quick action")
                        .ncFont(size: 12, weight: .semibold, relativeTo: .caption)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(NCColor.accent))
                        .foregroundStyle(NCColor.onAccent)
                }
                .buttonStyle(.plain)
                .padding(.leading, 20)
            } else if entry.kind == .startStaged,
                      let job = entry.jobs.first(where: \.canStart),
                      group.printerID.flatMap({ store.printer($0)?.lacksDeveloperMode }) != true {
                Button {
                    store.startQueuedPrint("q-\(job.id)")
                } label: {
                    Text("Start", comment: "Queue To Do quick action to start a staged job")
                        .ncFont(size: 12, weight: .semibold, relativeTo: .caption)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(NCColor.accent))
                        .foregroundStyle(NCColor.onAccent)
                }
                .buttonStyle(.plain)
                .padding(.leading, 20)
            }
        }
    }
}

// MARK: - Rows

private struct QueueRow: View {
    var item: QueuedPrint
    var startBlockedReason: String?
    var onStart: () -> Void
    var onRemove: () -> Void
    @Environment(AppStore.self) private var store

    /// The preheat or heat soak the printer is doing for this job.
    private var preheat: QueuePreheat? { store.queuePreheat(forQueueItem: item.bambuddyID) }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PrintThumbnailView(key: item.id) { await store.queueThumbnail(for: item, maxPixelSize: 168) }

            VStack(alignment: .leading, spacing: 4) {
                Text(item.name.humanizedJobTitle)
                    .ncFont(size: 15, weight: .semibold, relativeTo: .headline)
                    .foregroundStyle(NCColor.textPrimary)
                    .lineLimit(2)
                if let label = item.label {
                    Label(label, systemImage: "tag.fill")
                        .ncFont(size: 12, weight: .medium, relativeTo: .caption)
                        .foregroundStyle(NCColor.accentLight)
                        .lineLimit(1)
                }
                Text(item.destination)
                    .ncFont(size: 12.5, relativeTo: .caption)
                    .foregroundStyle(NCColor.textSecondary)
                PrintFacts(duration: item.estimatedDuration, grams: item.filamentGrams, type: item.filamentType, colorHex: item.filamentColorHex)
                statusLine
                if item.waitsForShortFilament {
                    if let startBlockedReason {
                        Text(startBlockedReason)
                            .ncFont(size: 11.5, relativeTo: .caption2)
                            .foregroundStyle(NCColor.textTertiary)
                    } else {
                        Button(action: onStart) {
                            Label("Print Anyway", systemImage: "play.fill")
                                .ncFont(size: 13, weight: .semibold, relativeTo: .footnote)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .overlay(Capsule().stroke(NCColor.statusWarning, lineWidth: 1.5))
                                .foregroundStyle(NCColor.statusWarning)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                }
                if let preheat, store.serverFlavor != .printbuddy {
                    Button {
                        store.startQueuePreheatNow(preheat.queueItemID)
                    } label: {
                        Label("Start now", systemImage: "play.fill")
                            .ncFont(size: 13, weight: .semibold, relativeTo: .footnote)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(NCColor.accent))
                            .foregroundStyle(NCColor.onAccent)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
                if item.isStaged && item.status == .pending {
                    if let startBlockedReason {
                        Text(startBlockedReason)
                            .ncFont(size: 11.5, relativeTo: .caption2)
                            .foregroundStyle(NCColor.textTertiary)
                    } else {
                        Button(action: onStart) {
                            Label("Start", systemImage: "play.fill")
                                .ncFont(size: 13, weight: .semibold, relativeTo: .footnote)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(NCColor.accent))
                                .foregroundStyle(NCColor.onAccent)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if item.status == .pending {
                Menu {
                    menuItems
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(NCColor.textSecondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("More", comment: "Queue job actions menu"))
            }
        }
        .padding(13)
        .glassCard(cornerRadius: 22)
        .contextMenu {
            if item.status == .pending { menuItems }
        }
    }

    @ViewBuilder
    private var menuItems: some View {
        if item.isStaged && startBlockedReason == nil {
            Button(action: onStart) { Label("Start", systemImage: "play.fill") }
        } else if item.waitsForShortFilament && startBlockedReason == nil {
            Button(action: onStart) { Label("Print Anyway", systemImage: "play.fill") }
        }
        Button { store.moveQueuedPrint(item.id, by: -1) } label: { Label("Move Up", systemImage: "arrow.up") }
            .disabled(!store.canMoveQueuedPrint(item.id, by: -1))
        Button { store.moveQueuedPrint(item.id, by: 1) } label: { Label("Move Down", systemImage: "arrow.down") }
            .disabled(!store.canMoveQueuedPrint(item.id, by: 1))
        Button(role: .destructive, action: onRemove) { Label("Remove from Queue…", systemImage: "trash") }
    }

    @ViewBuilder
    private var statusLine: some View {
        Group {
            if let preheat {
                Label {
                    if let end = preheat.soakEndsAt, end > Date() {
                        Text("\(Text(preheat.label))\(Text(verbatim: " · "))\(Text(end, style: .timer))")
                    } else {
                        Text(preheat.label)
                    }
                } icon: {
                    Image(systemName: "flame.fill")
                }
                .foregroundStyle(NCColor.accent)
            } else if item.status == .printing {
                Label("Printing now", systemImage: "printer.fill")
                    .foregroundStyle(NCColor.statusPrinting)
            } else if item.isStaged {
                Label("Staged · waits for Start", systemImage: "hand.raised.fill")
                    .foregroundStyle(NCColor.statusWarning)
            } else if let scheduledAt = item.scheduledAt, scheduledAt > Date() {
                Label("Scheduled \(scheduledAt.formatted(date: .abbreviated, time: .shortened))", systemImage: "calendar")
                    .foregroundStyle(NCColor.textSecondary)
            } else if let reason = item.waitingReason, !reason.isEmpty {
                Label(reason, systemImage: "clock")
                    .foregroundStyle(NCColor.textSecondary)
            } else {
                Label("Up next", systemImage: "clock")
                    .foregroundStyle(NCColor.textSecondary)
            }
        }
        .ncFont(size: 12, weight: .medium, relativeTo: .caption)
        .labelStyle(CompactLabelStyle())
        .padding(.top, 2)
    }
}

private struct HistoryRow: View {
    var record: PrintRecord
    @Environment(AppStore.self) private var store
    @State private var isEditingVerdict = false
    @State private var openedQueueJob: QueueJobRef?
    @State private var openedTimelapse: PrintRecord?
    @State private var reprintingRecord: PrintRecord?

    private var needsTriage: Bool { record.acceptsVerdict && record.isAwaitingVerdict }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if needsTriage {
                HStack(spacing: 6) {
                    Circle().fill(NCColor.accent).frame(width: 6, height: 6)
                    Text("Needs Verdict", comment: "Highlight header on an unrated finished print")
                        .ncFont(size: 11.5, weight: .bold, relativeTo: .caption2)
                        .foregroundStyle(NCColor.accent)
                    Spacer()
                }
            }

            HStack(alignment: .top, spacing: 12) {
                PrintThumbnailView(key: record.id) { await store.printThumbnail(for: record, maxPixelSize: 168) }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(record.name.humanizedJobTitle)
                            .ncFont(size: 15, weight: .semibold, relativeTo: .headline)
                            .foregroundStyle(NCColor.textPrimary)
                            .lineLimit(2)
                        Spacer(minLength: 6)
                        if let verdict = record.verdict, !isEditingVerdict {
                            if record.acceptsVerdict {
                                Button {
                                    withAnimation(.snappy(duration: 0.22)) { isEditingVerdict = true }
                                } label: {
                                    VerdictBadge(verdict: verdict)
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint(Text("Tap to change verdict", comment: "Accessibility hint on a rated print verdict chip"))
                            } else {
                                VerdictBadge(verdict: verdict)
                            }
                        } else {
                            OutcomeBadge(outcome: record.outcome)
                        }
                    }

                    Group {
                        let printerName = record.printerName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        if let finishedAt = record.finishedAt {
                            if !printerName.isEmpty {
                                Text("\(printerName) · \(finishedAt.formatted(.relative(presentation: .named)))", comment: "Print history row: printer name · when it finished")
                            } else {
                                Text(finishedAt.formatted(.relative(presentation: .named)))
                            }
                        } else if !printerName.isEmpty {
                            Text(printerName)
                        }
                    }
                    .ncFont(size: 12.5, relativeTo: .caption)
                    .foregroundStyle(NCColor.textSecondary)

                    PrintFacts(duration: record.duration, grams: record.filamentGrams, type: record.filamentType, colorHex: record.filamentColorHex)
                    let canWatchTimelapse = record.hasTimelapse && record.archiveID != nil
                    let canReprint = record.archiveID != nil && store.isLive
                    if record.queueJobID != nil || canWatchTimelapse || canReprint {
                        FlowLayout(spacing: 12, rowSpacing: 6) {
                            if let queueJobID = record.queueJobID {
                                Button {
                                    openedQueueJob = QueueJobRef(id: queueJobID)
                                } label: {
                                    Label {
                                        Text("Queue job #\(queueJobID)", comment: "Print history row: the queue job that started this print (Bambuddy 1.4.1+). Tapping opens it.")
                                    } icon: {
                                        Image(systemName: "list.number")
                                    }
                                    .ncFont(size: 12, weight: .medium, relativeTo: .caption)
                                    .foregroundStyle(NCColor.accentLight)
                                }
                                .buttonStyle(.plain)
                            }
                            if canWatchTimelapse {
                                Button {
                                    openedTimelapse = record
                                } label: {
                                    Label(String(localized: "Timelapse", comment: "Print history row: button to play timelapse video"), systemImage: "film")
                                        .ncFont(size: 12, weight: .medium, relativeTo: .caption)
                                        .foregroundStyle(NCColor.accentLight)
                                }
                                .buttonStyle(.plain)
                            }
                            if canReprint {
                                Button {
                                    reprintingRecord = record
                                } label: {
                                    Label(String(localized: "Reprint", comment: "Print history row: button to queue a reprint"), systemImage: "arrow.clockwise")
                                        .ncFont(size: 12, weight: .medium, relativeTo: .caption)
                                        .foregroundStyle(NCColor.accentLight)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.top, 2)
                    }
                    if let failureReason = record.failureReason, !failureReason.isEmpty {
                        Text(failureReason)
                            .ncFont(size: 12, relativeTo: .caption)
                            .foregroundStyle(NCColor.statusError)
                    }
                }
            }

            // Show full verdict buttons only when unrated (triage) or when the user taps a chip to edit.
            if record.acceptsVerdict && (record.isAwaitingVerdict || isEditingVerdict) {
                VerdictPicker(record: record)
                    .onChange(of: record.verdict) { _, newVerdict in
                        if newVerdict != nil {
                            withAnimation(.snappy(duration: 0.22)) { isEditingVerdict = false }
                        }
                    }
            }
        }
        .padding(13)
        .glassCard(cornerRadius: 22, tint: needsTriage ? NCColor.accent : nil)
        .sheet(item: $openedQueueJob) { ref in
            QueueJobSheet(jobID: ref.id)
        }
        .sheet(item: $openedTimelapse) { target in
            TimelapsePlayerSheet(record: target)
        }
        .sheet(item: $reprintingRecord) { target in
            ReprintSheet(record: target)
        }
        .contextMenu {
            if record.hasTimelapse && record.archiveID != nil {
                Button { openedTimelapse = record } label: {
                    Label(String(localized: "Watch Timelapse", comment: "History context menu: open timelapse player"), systemImage: "film")
                }
            }
            if record.archiveID != nil && store.isLive {
                Button { reprintingRecord = record } label: {
                    Label(String(localized: "Reprint…", comment: "History context menu: open reprint sheet"), systemImage: "arrow.clockwise")
                }
            }
            if record.acceptsVerdict {
                Button { store.setVerdict(.good, forPrint: record.id) } label: {
                    Label("Came Out Good", systemImage: "hand.thumbsup")
                }
                .disabled(record.verdict == .good)
                Button { store.setVerdict(.reject, forPrint: record.id) } label: {
                    Label("Reject", systemImage: "hand.thumbsdown")
                }
                .disabled(record.verdict == .reject)
                if record.verdict != nil {
                    Button { store.setVerdict(nil, forPrint: record.id) } label: {
                        Label("Clear Verdict", systemImage: "xmark")
                    }
                }
            }
        }
    }
}

// MARK: - Verdict

/// "How did it come out?" with Good / Reject. Tapping the chosen answer again clears it.
struct VerdictPicker: View {
    var record: PrintRecord
    var showsQuestion = true
    @Environment(AppStore.self) private var store

    var body: some View {
        HStack(spacing: 8) {
            if showsQuestion {
                Text(record.verdict == nil ? "How did it come out?" : "Came out", comment: "Post-print outcome question; after answering, labels the answer")
                    .ncFont(size: 13, weight: .medium, relativeTo: .footnote)
                    .foregroundStyle(NCColor.textSecondary)
                Spacer(minLength: 4)
            }
            option(.good, title: String(localized: "Good", comment: "Print verdict"), systemImage: "hand.thumbsup.fill", tint: NCColor.statusPrinting)
            option(.reject, title: String(localized: "Reject", comment: "Print verdict"), systemImage: "hand.thumbsdown.fill", tint: NCColor.statusError)
            if !showsQuestion { Spacer(minLength: 0) }
        }
        .sensoryFeedback(.selection, trigger: record.verdict)
    }

    private func option(_ verdict: PrintVerdict, title: String, systemImage: String, tint: Color) -> some View {
        let isSelected = record.verdict == verdict
        return Button {
            store.setVerdict(isSelected ? nil : verdict, forPrint: record.id)
        } label: {
            Label(title, systemImage: systemImage)
                .ncFont(size: 13, weight: .semibold, relativeTo: .footnote)
                .foregroundStyle(isSelected ? .white : tint)
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .background(Capsule().fill(isSelected ? tint : tint.opacity(0.15)))
                .overlay(Capsule().strokeBorder(tint.opacity(isSelected ? 0 : 0.35), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct VerdictBadge: View {
    var verdict: PrintVerdict

    var body: some View {
        let isGood = verdict == .good
        let tint = isGood ? NCColor.statusPrinting : NCColor.statusError
        Label(isGood ? String(localized: "Good", comment: "Print verdict") : String(localized: "Reject", comment: "Print verdict"),
              systemImage: isGood ? "checkmark" : "xmark")
            .ncFont(size: 11.5, weight: .semibold, relativeTo: .caption2)
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(tint.opacity(0.14)))
    }
}

private struct OutcomeBadge: View {
    var outcome: PrintRecord.Outcome

    var body: some View {
        let (text, color): (String, Color) = switch outcome {
        case .completed: (String(localized: "Finished", comment: "Print history status"), NCColor.textTertiary)
        case .failed: (String(localized: "Failed", comment: "Print history status"), NCColor.statusError)
        case .cancelled: (String(localized: "Cancelled", comment: "Print history status"), NCColor.statusWarning)
        case .other(let raw): (raw.capitalized, NCColor.textTertiary)
        }
        Text(text)
            .ncFont(size: 11.5, weight: .semibold, relativeTo: .caption2)
            .foregroundStyle(color)
    }
}

// MARK: - Queue job details

/// Identifies the queue job a History row opens.
struct QueueJobRef: Identifiable, Equatable {
    var id: Int
}

/// What a queue job was and how it ended, opened from History's "Queue job #N". Bambuddy keeps finished
/// jobs until someone deletes them, so a missing job gets a plain explanation instead of an error.
private struct QueueJobSheet: View {
    var jobID: Int
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var lookup: QueueJobLookup?

    var body: some View {
        NavigationStack {
            Group {
                switch lookup {
                case nil:
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .found(let job):
                    QueueJobDetail(job: job)
                case .gone:
                    ContentUnavailableView(
                        String(localized: "Job no longer in the queue", comment: "Queue job details: the job was deleted"),
                        systemImage: "tray",
                        description: Text("Bambuddy no longer has queue job #\(jobID). It was deleted, or your account can't see it.", comment: "Queue job details: explanation when the job can't be found")
                    )
                case .failed(let message):
                    ContentUnavailableView(
                        String(localized: "Couldn't load the job", comment: "Queue job details: the request failed"),
                        systemImage: "exclamationmark.triangle",
                        description: Text(message)
                    )
                }
            }
            .navigationTitle(Text("Queue job #\(jobID)", comment: "Queue job details title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { lookup = await store.lookUpQueueJob(id: jobID) }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct QueueJobDetail: View {
    var job: QueueJob
    @Environment(AppStore.self) private var store

    private var statusText: String {
        switch job.status {
        case .pending: String(localized: "Waiting in the queue", comment: "Queue job status")
        case .printing: String(localized: "Printing", comment: "Queue job status")
        case .completed: String(localized: "Completed", comment: "Queue job status")
        case .failed: String(localized: "Failed", comment: "Queue job status")
        case .skipped: String(localized: "Skipped", comment: "Queue job status")
        case .cancelled: String(localized: "Cancelled", comment: "Queue job status")
        case .other(let raw): raw.capitalized
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    PrintThumbnailView(key: "qjob-\(job.id)", size: 72) { await store.queueJobThumbnail(job, maxPixelSize: 216) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(job.name.humanizedJobTitle)
                            .ncFont(size: 16, weight: .semibold, relativeTo: .headline)
                            .foregroundStyle(NCColor.textPrimary)
                        if let label = job.label {
                            Label(label, systemImage: "tag.fill")
                                .ncFont(size: 12.5, weight: .medium, relativeTo: .caption)
                                .foregroundStyle(NCColor.accentLight)
                        }
                        PrintFacts(duration: job.duration, grams: job.filamentGrams, type: job.filamentType, colorHex: job.filamentColorHex)
                    }
                }
                VStack(spacing: 0) {
                    row(String(localized: "Status", comment: "Queue job details row"), statusText)
                    row(String(localized: "Printer", comment: "Queue job details row"), job.destination)
                    if let createdBy = job.createdBy { row(String(localized: "Queued by", comment: "Queue job details row"), createdBy) }
                    if let startedAt = job.startedAt { row(String(localized: "Started", comment: "Queue job details row"), startedAt.formatted(date: .abbreviated, time: .shortened)) }
                    if let finishedAt = job.finishedAt { row(String(localized: "Finished", comment: "Queue job details row"), finishedAt.formatted(date: .abbreviated, time: .shortened)) }
                }
                .padding(.horizontal, 13)
                .glassCard(cornerRadius: 18)
                if let error = job.errorMessage {
                    Text(error)
                        .ncFont(size: 12.5, relativeTo: .caption)
                        .foregroundStyle(NCColor.statusError)
                }
            }
            .padding(16)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(NCColor.textSecondary)
            Spacer(minLength: 12)
            Text(value).foregroundStyle(NCColor.textPrimary).multilineTextAlignment(.trailing)
        }
        .ncFont(size: 13.5, relativeTo: .subheadline)
        .padding(.vertical, 10)
    }
}

// MARK: - Shared pieces

/// "2h 40m · ● PLA 38 g" — whichever of those facts are known.
private struct PrintFacts: View {
    var duration: TimeInterval?
    var grams: Double?
    var type: String?
    var colorHex: String?

    private var hasDuration: Bool { (duration ?? 0) > 0 }
    private var trimmedType: String? {
        guard let t = type?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
    private var hasGrams: Bool { (grams ?? 0) > 0 }
    private var hasFilamentFacts: Bool { trimmedType != nil || hasGrams }

    var body: some View {
        HStack(spacing: 6) {
            if let duration, duration > 0 {
                Text(Duration.seconds(duration).formatted(.units(allowed: [.hours, .minutes], width: .narrow)))
            }
            if hasDuration && hasFilamentFacts {
                Text("·")
            }
            if let colorHex, !colorHex.isEmpty, hasFilamentFacts {
                Circle().fill(Color(hex: colorHex)).frame(width: 9, height: 9)
                    .overlay(Circle().strokeBorder(NCColor.printerWellBorder, lineWidth: 0.5))
            }
            if let trimmedType {
                Text(trimmedType)
            }
            if let grams, grams > 0 {
                Text("\(grams, format: .number.precision(.fractionLength(0))) g", comment: "Filament weight in grams")
            }
        }
        .ncFont(size: 12, relativeTo: .caption)
        .foregroundStyle(NCColor.textTertiary)
    }
}

private struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 10.5, weight: .semibold))
            configuration.title
        }
    }
}

/// Plate thumbnail for a queued or past print, loaded once per row.
struct PrintThumbnailView: View {
    var key: String
    var size: CGFloat = 56
    var load: () async -> UIImage?
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(NCColor.printerWell)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(4)
            } else {
                Image(systemName: "cube.transparent")
                    .font(.system(size: size * 0.36))
                    .foregroundStyle(NCColor.textTertiary.opacity(0.55))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(NCColor.printerWellBorder, lineWidth: 1)
        )
        .task(id: key) { image = await load() }
    }
}

#Preview {
    let store = AppStore(config: BambuddyConfig())
    PrintsView(selectedTab: .constant(.prints))
        .environment(store)
        .preferredColorScheme(.dark)
        .onAppear { store.loadMockData() }
}
