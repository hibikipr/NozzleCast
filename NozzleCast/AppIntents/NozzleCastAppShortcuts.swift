import AppIntents

struct NozzleCastAppShortcuts: AppShortcutsProvider {
    static let shortcutTileColor: ShortcutTileColor = .teal

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: GetPrintStatusIntent(),
            phrases: [
                "Check print status in \(.applicationName)",
                "How are my prints doing in \(.applicationName)",
                "Check \(\.$printer) in \(.applicationName)",
                "How is \(\.$printer) doing in \(.applicationName)",
            ],
            shortTitle: "Print Status",
            systemImageName: "printer.fill"
        )

        AppShortcut(
            intent: FindFilamentIntent(),
            phrases: [
                "Find filament in \(.applicationName)",
                "Check my filament spools in \(.applicationName)",
                "Check low stock filament in \(.applicationName)",
            ],
            shortTitle: "Find Filament",
            systemImageName: "circle.grid.cross.fill"
        )

        AppShortcut(
            intent: CheckPrinterAlertsIntent(),
            phrases: [
                "Check printer warnings in \(.applicationName)",
                "Any printer alerts in \(.applicationName)",
                "Check maintenance for \(\.$printer) in \(.applicationName)",
            ],
            shortTitle: "Printer Alerts",
            systemImageName: "exclamationmark.triangle.fill"
        )

        AppShortcut(
            intent: GetPrintQueueIntent(),
            phrases: [
                "Check my print queue in \(.applicationName)",
                "What's next in \(.applicationName)",
            ],
            shortTitle: "Print Queue",
            systemImageName: "list.bullet.rectangle"
        )

        AppShortcut(
            intent: ToggleChamberLightIntent(),
            phrases: [
                "Toggle light on \(\.$printer) in \(.applicationName)",
                "Switch chamber light on \(\.$printer) in \(.applicationName)",
            ],
            shortTitle: "Chamber Light",
            systemImageName: "lightbulb.fill"
        )

        AppShortcut(
            intent: PauseResumePrintIntent(),
            phrases: [
                "Pause or resume \(\.$printer) in \(.applicationName)",
            ],
            shortTitle: "Pause or Resume",
            systemImageName: "pause.circle.fill"
        )

        AppShortcut(
            intent: MarkPlateClearIntent(),
            phrases: [
                "Mark plate clear on \(\.$printer) in \(.applicationName)",
                "Plate is clear on \(\.$printer) in \(.applicationName)",
            ],
            shortTitle: "Mark Plate Clear",
            systemImageName: "checkmark.square.fill"
        )

        AppShortcut(
            intent: OpenLiveCameraIntent(),
            phrases: [
                "Show camera for \(\.$printer) in \(.applicationName)",
                "Watch live feed for \(\.$printer) in \(.applicationName)",
            ],
            shortTitle: "Live Camera",
            systemImageName: "video.fill"
        )

        AppShortcut(
            intent: OpenPrinterIntent(),
            phrases: [
                "Open \(\.$target) in \(.applicationName)",
            ],
            shortTitle: "Open Printer",
            systemImageName: "arrow.up.forward.app.fill"
        )
    }
}
