// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "NozzleCastShared",
    // macOS is declared only so `swift test` can build this package on a Mac for
    // ActivityTeardownPolicy's tests -- nothing here ships to macOS. Without it SwiftUI symbols
    // resolve against the 10.13 default and every view in FilamentSwatchView fails availability.
    platforms: [.iOS(.v17), .macOS(.v14), .watchOS(.v10)],
    products: [
        // Both targets ship in the one product the app already links, so
        // ActivityTeardownPolicy is importable app-side with no Xcode project change.
        .library(name: "NozzleCastShared", targets: ["NozzleCastShared", "ActivityTeardownPolicy", "NiimbotLabel", "KatasymbolLabel"]),
    ],
    targets: [
        .target(name: "NozzleCastShared", dependencies: ["ActivityTeardownPolicy"]),
        // Deliberately free of ActivityKit/SwiftUI so it (and its tests) build on macOS under
        // plain `swift test` -- NozzleCastShared itself cannot, ActivityAttributes is iOS-only.
        .target(name: "ActivityTeardownPolicy"),
        .testTarget(name: "ActivityTeardownPolicyTests", dependencies: ["ActivityTeardownPolicy"]),
        // NIIMBOT BLE label-printer protocol, bitmap encoding and spool-label layout. Foundation
        // only (no CoreBluetooth/UIKit/SwiftUI) so it builds and tests anywhere `swift test` runs;
        // the CoreBluetooth transport and the drawing live in the app target.
        .target(name: "NiimbotLabel"),
        .testTarget(name: "NiimbotLabelTests", dependencies: ["NiimbotLabel"]),
        // KATASYMBOL / Supvan E11 BLE label-printer protocol: frames, LZMA print buffers, status and
        // the print flow. Foundation only, like NiimbotLabel, whose LabelBitmap it prints.
        .target(name: "KatasymbolLabel", dependencies: ["NiimbotLabel"]),
        .testTarget(name: "KatasymbolLabelTests", dependencies: ["KatasymbolLabel", "NiimbotLabel"]),
        // NozzleCastShared itself is testable on macOS now that its one ActivityKit-dependent
        // file is gated behind `os(iOS)` -- so the pure helpers here get real tests, not just a
        // compile. Only those helpers are exercised; the SwiftUI views are not.
        .testTarget(name: "NozzleCastSharedTests", dependencies: ["NozzleCastShared"]),
    ]
)
