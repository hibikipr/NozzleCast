import NozzleCastShared
import SwiftUI

struct WatchPrinterDetailView: View {
    var printerID: String
    @Environment(WatchSessionStore.self) private var session

    private var printer: WatchPrinterSnapshot? {
        session.snapshot.printers.first { $0.id == printerID }
    }

    var body: some View {
        ScrollView {
            if let printer {
                let tint: Color = printer.hasAlert ? (printer.alertIsError ? .red : .orange) : (printer.isPrinting ? .green : (printer.isPaused ? .orange : .blue))
                VStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .stroke(tint.opacity(0.25), lineWidth: 7)
                        Circle()
                            .trim(from: 0, to: printer.isActive ? (printer.progress ?? 0) : 1)
                            .stroke(tint, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: 1) {
                            if printer.isActive {
                                Text("\(Int(((printer.progress ?? 0) * 100).rounded()))%")
                                    .font(.system(size: 22, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                            } else {
                                Text(printer.stateRaw.capitalized)
                                    .font(.caption.weight(.semibold))
                            }
                            if let cur = printer.layerCurrent, let total = printer.layerTotal, total > 0, printer.isActive {
                                Text("L\(cur)/\(total)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                    .frame(width: 86, height: 86)

                    if let job = printer.jobName, printer.isActive {
                        Text(job)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    }

                    HStack(spacing: 10) {
                        if let nozzle = printer.nozzleTemp {
                            Label("\(nozzle)°", systemImage: "flame.fill")
                        }
                        if let bed = printer.bedTemp {
                            Label("\(bed)°", systemImage: "square.grid.2x2")
                        }
                    }
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)

                    if printer.isActive && printer.canControlPrint {
                        Button {
                            session.send(printer.isPrinting ? .pause : .resume, printerID: printer.id)
                        } label: {
                            Label(printer.isPrinting ? "Pause" : "Resume", systemImage: printer.isPrinting ? "pause.fill" : "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .tint(printer.isPaused ? .orange : .blue)
                        .disabled(session.isSending)
                    }

                    if printer.canToggleLight {
                        Button {
                            session.send(.toggleLight, printerID: printer.id)
                        } label: {
                            Label(printer.chamberLightOn ? "Light Off" : "Light On", systemImage: printer.chamberLightOn ? "lightbulb.fill" : "lightbulb")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(session.isSending)
                    }

                    if printer.awaitingPlateClear {
                        Button {
                            session.send(.clearPlate, printerID: printer.id)
                        } label: {
                            Label("Plate Clear", systemImage: "checkmark.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .tint(.green)
                        .disabled(session.isSending)
                    }

                    if let status = session.statusMessage {
                        Text(status)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(.horizontal, 6)
                .navigationTitle(printer.name)
            } else {
                Text("Printer unavailable.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}
