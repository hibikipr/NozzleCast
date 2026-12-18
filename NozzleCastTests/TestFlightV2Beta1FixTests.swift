import Foundation
import SwiftUI
import Testing
import UIKit
@testable import NozzleCast

/// Regression tests for the v2.0.0-beta1 (172) TestFlight feedback and crash fixes.
@Suite(.serialized)
struct TestFlightV2Beta1FixTests {
    // MARK: - Crash [0]: Background-thread resolution of Color.adaptive tokens

    @Test func ncColorTokensResolveSafelyOnBackgroundThread() {
        let tokens: [Color] = [
            NCColor.canvasBackground,
            NCColor.cardFill,
            NCColor.cardBorder,
            NCColor.surfaceSubtle,
            NCColor.well,
            NCColor.wellAlt,
            NCColor.printerWell,
            NCColor.printerWellBorder,
            NCColor.textPrimary,
            NCColor.textSecondary,
            NCColor.textTertiary,
            NCColor.accent,
            NCColor.accentLight,
            NCColor.accentDark,
            NCColor.statusPrinting,
            NCColor.statusWarning,
            NCColor.statusError,
            NCColor.statusOffline,
            NCColor.statusOfflineDark,
            NCColor.settingsBackground,
            NCColor.settingsSeparator,
            NCColor.segmentTrack,
            NCColor.segmentThumb,
        ]

        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        let lightTraits = UITraitCollection(userInterfaceStyle: .light)

        // QuartzCore / SwiftUI render threads can evaluate UIColor dynamic trait providers
        // off the main thread; verify none trap under SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor.
        let resolvedPairs: [(CGColor, CGColor)] = DispatchQueue.global(qos: .userInitiated).sync {
            tokens.map { color in
                let uiColor = UIColor(color)
                return (
                    uiColor.resolvedColor(with: darkTraits).cgColor,
                    uiColor.resolvedColor(with: lightTraits).cgColor
                )
            }
        }

        #expect(resolvedPairs.count == tokens.count)
        // Spot-check that textPrimary and accent actually vary across dark vs light traits.
        #expect(resolvedPairs[8].0 != resolvedPairs[8].1)
        #expect(resolvedPairs[11].0 != resolvedPairs[11].1)
    }

    // MARK: - Feedback [3]: Localized grammar inflection rendering

    @Test func warningAndAlertCountsInflectWithoutMarkdownSyntax() {
        let oneWarning = String(
            AttributedString(localized: "^[\(1) Warning](inflect: true)", locale: Locale(identifier: "en_US")).inflected().characters
        )
        let twoWarnings = String(
            AttributedString(localized: "^[\(2) Warning](inflect: true)", locale: Locale(identifier: "en_US")).inflected().characters
        )
        let oneAlert = String(
            AttributedString(localized: "^[\(1) alert](inflect: true) active", locale: Locale(identifier: "en_US")).inflected().characters
        )
        let threeAlerts = String(
            AttributedString(localized: "^[\(3) alert](inflect: true) active", locale: Locale(identifier: "en_US")).inflected().characters
        )

        #expect(oneWarning == "1 Warning")
        #expect(twoWarnings == "2 Warnings")
        #expect(oneAlert == "1 alert active")
        #expect(threeAlerts == "3 alerts active")
        #expect(!oneWarning.contains("^["))
        #expect(!oneAlert.contains("inflect"))
    }

    // MARK: - Feedback [1]: Non-Developer-LAN MQTT verification alert suppression

    @Test func hmsErrorDetectsMQTTCommandVerificationFailure() {
        let byHex = HMSError(fullCode: "0500050000010007", severity: 3, description: nil)
        let byDashedHex = HMSError(fullCode: "0500-0500-0001-0007", severity: 3, description: "System warning")
        let byDescription = HMSError(
            fullCode: "0500050000019999",
            severity: 3,
            description: "MQTT Command verification failed. Please update Studio."
        )
        let unrelated = HMSError(
            fullCode: "0700010000020001",
            severity: 3,
            description: "AMS slot 1 filament runout"
        )

        #expect(byHex.isMQTTCommandVerificationFailure)
        #expect(byDashedHex.isMQTTCommandVerificationFailure)
        #expect(byDescription.isMQTTCommandVerificationFailure)
        #expect(!unrelated.isMQTTCommandVerificationFailure)
    }

    @Test func mqttVerificationFailureGetsReadableCopy() {
        let failure = HMSError(fullCode: "0500050000010007", severity: 2, description: "MQTT Command verification failed. Please update Studio.")
        let other = HMSError(fullCode: "0700010000020001", severity: 2, description: "AMS slot 1 filament runout")

        #expect(failure.readableDescription?.contains("Developer LAN mode") == true)
        #expect(failure.readableDescription?.contains("Studio") == false)
        #expect(other.readableDescription == "AMS slot 1 filament runout")
    }

    @Test func pushSharedStoreSuppressesMQTTVerificationOnlyForNonDeveloperPrinters() {
        let originalNonDev = PushSharedStore.nonDeveloperModePrinters
        let originalDev = PushSharedStore.developerModePrinters
        let originalMuted = PushSharedStore.mutedAlerts
        defer {
            PushSharedStore.nonDeveloperModePrinters = originalNonDev
            PushSharedStore.developerModePrinters = originalDev
            PushSharedStore.mutedAlerts = originalMuted
        }

        PushSharedStore.nonDeveloperModePrinters = []
        PushSharedStore.developerModePrinters = []
        PushSharedStore.mutedAlerts = []

        PushSharedStore.updateDeveloperModePrinters(
            nonDeveloperNames: ["Vic H2C", "P1S"],
            developerNames: ["Sam P1S"]
        )

        #expect(PushSharedStore.isSuppressedNonLANMQTTAlert(
            title: "Printer Error: Nozzle/Extruder Error",
            body: "Vic H2C\nMQTT Command verification failed. Please update Studio (including the network plugin) or Handy to the latest version, then restart the software and try again."
        ))

        // Longer printer name in Developer Mode must win over substring "P1S".
        #expect(!PushSharedStore.isSuppressedNonLANMQTTAlert(
            title: "Printer Error: System Error",
            body: "Sam P1S\nMQTT Command verification failed."
        ))

        // Non-MQTT alerts for a non-Developer printer must never be suppressed.
        #expect(!PushSharedStore.isSuppressedNonLANMQTTAlert(
            title: "Printer Error: AMS/Filament Error",
            body: "Vic H2C\nFilament runout detected."
        ))

        // Transitioning Vic H2C to Developer Mode stops suppression cleanly.
        PushSharedStore.updateDeveloperModePrinters(
            nonDeveloperNames: ["P1S"],
            developerNames: ["Vic H2C", "Sam P1S"]
        )
        #expect(!PushSharedStore.nonDeveloperModePrinters.contains("Vic H2C"))
        #expect(!PushSharedStore.isSuppressedNonLANMQTTAlert(
            title: "Printer Error: Nozzle/Extruder Error",
            body: "Vic H2C\nMQTT Command verification failed."
        ))

        // Explicit user mutes remain respected via shouldSuppressAlert.
        PushSharedStore.mutedAlerts = [
            PushSharedStore.MutedAlert(title: "Custom Alert", body: "Mute me")
        ]
        #expect(PushSharedStore.shouldSuppressAlert(title: "Custom Alert", body: "Mute me"))
    }
}
