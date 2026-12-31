import NozzleCastShared
import SwiftUI

struct WatchFleetView: View {
    @Environment(WatchSessionStore.self) private var session

    var body: some View {
        NavigationStack {
            List {
                if let status = session.statusMessage {
                    Text(status)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }

                if session.snapshot.printers.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "printer.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                        Text("Open NozzleCast on iPhone to sync printers.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                } else {
                    if session.snapshot.todoCount > 0 {
                        Label("\(session.snapshot.todoCount) need action", systemImage: "checklist")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    ForEach(session.snapshot.printers) { printer in
                        NavigationLink(value: printer.id) {
                            WatchPrinterRow(printer: printer)
                        }
                    }
                }
            }
            .navigationTitle("NozzleCast")
            .navigationDestination(for: String.self) { id in
                WatchPrinterDetailView(printerID: id)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        session.send(.refresh)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(session.isSending)
                }
            }
        }
    }
}

private struct WatchPrinterRow: View {
    var printer: WatchPrinterSnapshot

    private var tint: Color {
        if printer.hasAlert { return printer.alertIsError ? .red : .orange }
        switch printer.stateRaw {
        case "printing": return .green
        case "paused": return .orange
        case "offline": return .gray
        default: return .blue
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle()
                    .stroke(tint.opacity(0.25), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: printer.isActive ? (printer.progress ?? 0) : 1)
                    .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if printer.isActive {
                    Text("\(Int(((printer.progress ?? 0) * 100).rounded()))")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .monospacedDigit()
                } else {
                    Image(systemName: printer.awaitingPlateClear ? "tray.full.fill" : "printer.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(tint)
                }
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 1) {
                Text(printer.name)
                    .font(.headline)
                    .lineLimit(1)
                if printer.isActive, let end = printer.estimatedEndAt, end > Date() {
                    Text(end, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(tint)
                        .lineLimit(1)
                } else {
                    Text(printer.stateRaw.capitalized)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}
