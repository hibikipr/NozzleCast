# NozzleCastWidgets (Widget Extension)

Hosts the Live Activity (Dynamic Island, Lock Screen, Apple Watch Smart Stack), Home Screen & Lock
Screen widgets, iPad Extra Large fleet widgets, and Control Center / Action Button controls.

## Layout

- **`NozzleCastWidgetsBundle.swift`** — `@main` entry point registering all 4 widgets and 3
  Control Center controls.
- **`WidgetTheme.swift`** — shared v2.0 Liquid Glass palette (`WidgetPalette`, matching Obsidian
  Dark & Daylight Frost from `NozzleCast/DesignSystem.swift` with `nonisolated` dynamic `UIColor`
  closures), `WidgetBackgroundView` (transparent in Clear/Tinted `.accented` and StandBy modes),
  `WidgetSwatchRenderer` (pre-renders `FilamentSwatchView` into `CGImage`-backed `Image` values so
  spool colors stay vivid in iOS 26 Clear & Tinted Home Screens via `.widgetAccentedRenderingMode(.fullColor)`),
  minute-granular `WidgetTimelineSchedule` & `StatusStamp`, and `WidgetIconActionPill`.
- **`PrintActivityWidget.swift` & `PrintActivityComponents.swift`** — Live Activity UI using the
  shared `NozzleCastShared.PrintActivityAttributes` definition. Features translucent Obsidian Glass
  Lock Screen tinting, semantic status colors (emerald printing, amber paused, rose error), a
  compact Apple Watch Smart Stack layout (`.supplementalActivityFamilies([.small])`), and a quick
  Live Camera link in the expanded Dynamic Island.
- **`PrintStatusWidget.swift`** — Print Status widget (`.systemSmall`, `.systemMedium`,
  `.systemLarge`, `.systemExtraLarge`, `.accessoryCircular`, `.accessoryRectangular`,
  `.accessoryInline`) with Smart Stack `TimelineEntryRelevance`, explicit Offline state,
  preheating/soaking priority ranking, and inline quick actions (Live Camera, Chamber Light toggle,
  and in-place Refresh).
- **`AMSWidget.swift`** — AMS Colors widget (`.systemSmall`, `.systemMedium`, `.systemLarge`,
  `.systemExtraLarge`) keyed by stable `resolvedPrinterID`, per-printer deep links
  (`nozzlecast://printer/<id>`), full-color pre-rendered spool swatches, minute-based staleness
  stamps, and in-place Refresh.
- **`FilamentStockWidget.swift`** — Filament Stock widget (`.systemSmall`, `.systemMedium`,
  `.systemLarge`, `.accessoryCircular`, `.accessoryInline`) with true filament color bars/rings,
  contrast-safe hairline outlines for charcoal/white spools, amber low-stock indicators,
  proportional non-clipping rows, and per-printer deep links (fallback `nozzlecast://inventory`).
- **`WidgetInteractiveIntents.swift`** — `RefreshWidgetsIntent`, `WidgetToggleChamberLightIntent`,
  `WidgetPauseResumeIntent`, and Control Center open-app intents (`nozzlecast://scan`,
  `nozzlecast://camera/<id>`).
- **`NozzleCastControls.swift`** — Control Center / Lock Screen / Action Button controls:
  **Scan Spool**, **Chamber Light**, and **Live Camera**.

## Credentials & Data Pipeline

Snapshots live in the App Group (`group.com.victormanuel.NozzleCast`) via
`PrintStatusWidgetStore` and `AMSWidgetStore` in `NozzleCastShared`. Bambuddy server URL and API
key are shared via the Keychain access group (`$(AppIdentifierPrefix)com.victormanuel.NozzleCast.shared`)
so `WidgetBambuddyClient` can refresh snapshots and toggle chamber lights directly from widgets and
Control Center without opening the main app.
