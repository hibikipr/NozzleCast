import SwiftUI
import Testing
@testable import NozzleCast

/// Regression tests for the v2.0.0-beta2 (173) TestFlight feedback fixes.
struct TestFlightV2Beta2FixTests {
    @Test func darkFilamentsPreserveTrueBarColorAndGainDarkModeOutline() {
        let black = Color(hex: "#000000")
        let charcoal = Color(hex: "#1A1A1A")

        let blackTint = black.contrastSafeBarTint(for: .dark)
        let charcoalTint = charcoal.contrastSafeBarTint(for: .dark)

        #expect(blackTint.toHexString() == "#000000")
        #expect(charcoalTint.toHexString() == "#1A1A1A")
        #expect(blackTint.relativeLuminance < 0.16)
        #expect(charcoalTint.relativeLuminance < 0.16)
        #expect(blackTint.barOutlineColor(for: .dark) != nil)
        #expect(charcoalTint.barOutlineColor(for: .dark) != nil)
        #expect(charcoalTint.barOutlineColor(for: .light) == nil)
    }

    @Test func lightFilamentsPreserveTrueBarColorAndGainLightModeOutline() {
        let pureWhite = Color(hex: "#F2F2F2")
        let tint = pureWhite.contrastSafeBarTint(for: .light)

        #expect(tint.toHexString() == "#F2F2F2")
        #expect(tint.relativeLuminance > 0.80)
        #expect(tint.barOutlineColor(for: .light) != nil)
        #expect(tint.barOutlineColor(for: .dark) == nil)
    }

    @Test func midToneFilamentsNeedNoBarOutlineInEitherTheme() {
        let orange = Color(hex: "#E8622C")
        let green = Color(hex: "#2F6B3A")

        #expect(orange.barOutlineColor(for: .dark) == nil)
        #expect(orange.barOutlineColor(for: .light) == nil)
        #expect(green.barOutlineColor(for: .dark) == nil)
        #expect(green.barOutlineColor(for: .light) == nil)
    }
}
