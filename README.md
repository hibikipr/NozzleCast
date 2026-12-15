# NozzleCast

A local-first iPhone and iPad companion app for [Bambuddy](https://github.com/karliky/bambuddy) — a
self-hosted command center for Bambu Lab 3D printers. NozzleCast talks directly to your own
Bambuddy server; there is no NozzleCast backend, account system, or analytics of any kind.

NozzleCast is built and tested against Bambuddy. It also connects to
[PrintBuddy](#printbuddy-servers-and-non-bambu-printers), a Bambuddy fork that adds Klipper, Prusa and
OctoPrint printers, with some features switched off (see that section for exactly which).

[Download on the App Store](https://apps.apple.com/us/app/nozzlecast/id6807135097) ·
[Website](https://nozzlecast.townsville.cc)

## Features

- **Fleet monitoring** — live status, progress, ETA, layer count, temperatures (including dual-nozzle
  printers such as the H2C), fans, Obico AI failure-detection state, and AMS filament colors across
  your Bambuddy fleet — including Rack AMS units (`AMS 3H` on the H3C and `AMS 3P` on the P3C),
  numbered AMS units, and `AMS-HT` units. Switch between monitor card layouts in Settings or from
  the Monitor header, and view live camera streams falling back to each job's sliced plate render.
  Printer state and HMS alerts are shown separately using Bambu's own alert severity scale.
- **Non-Bambu printers (PrintBuddy)** — on a PrintBuddy server, Klipper (Moonraker, Mainsail,
  Fluidd), PrusaLink / Prusa Connect, OctoPrint and Elegoo printers appear next to your Bambu ones.
  Each gets one of three original stand-in printer images (generic, enclosed cube, open frame)
  picked from its provider and model name, its cover comes from the slicer thumbnail on the
  print's archive (never the camera), and a multi-tool machine's **Tools** show as a section, with
  chips, in its detail view. **Untested on real hardware:** only Bambu printers on PrintBuddy have
  been verified against a live server. See
  [PrintBuddy servers and non-Bambu printers](#printbuddy-servers-and-non-bambu-printers).
- **AMS & SpoolBuddy NFC** — tap an AMS slot to assign inventory to it (with a material-mismatch
  warning matching Bambuddy's UI); long-press a slot to re-read its RFID tag. Scan and link
  **SpoolBuddy** NFC tags live via Bambuddy's event stream, and work transparently with either
  Bambuddy's built-in inventory or its Spoolman backend.
- **Scan a spool label, get a spool card** — scanning a NozzleCast spool label's QR code (with the
  iOS Camera or the in-app Scan tab) opens a read-only **spool card** instead of the edit sheet: the
  spool's identity, remaining stock with *Add to Shopping List*, and where it lives. It suggests a
  loaded-but-unassigned AMS slot of a matching material and a near color, lets you assign it from
  the card (confirming first if the slot already holds another spool), and for an empty spool
  offers to archive it or reorder. Edit is one tap further.
- **NIIMBOT spool labels** — print a label for a spool straight from the app to a NIIMBOT
  **D110_M** over Bluetooth: spool number, brand, material, color name and an optional QR code that
  opens the spool card. With the QR code off, the brand gets a header row showing a **logo you import
  once per brand** (NozzleCast ships no brand logos; without one the brand name prints as text). A
  spool's storage location is never printed. Verified on a real D110_M, with a text label and the
  QR code; the logo layout has not yet been checked on paper. Other NIIMBOT models are not supported.
- **KATASYMBOL spool labels (experimental)** — the same labels on a KATASYMBOL / Supvan **E11** over
  Bluetooth LE, chosen under *Settings → Label Printer → Printer Type*. Ported from the open-source
  [supvan-katasymbol-printer-web-ui](https://github.com/khromov/supvan-katasymbol-printer-web-ui)
  driver (MIT); **not yet tested on a printer** (an E13 is not confirmed to use the same protocol).
  Every Bluetooth step and printer frame goes to a *Debug Log* that can be shared from the same screen.
- **Filament inventory** — browse, edit, archive/restore, and scan-to-add spools (barcode or label
  photo lookup via Open Filament Database and SpoolmanDB-Community), with a **Quantity** stepper
  (`1`–`50`) for bulk additions and type-or-pick fields matching Bambuddy's input UX. Includes
  low-stock flags and filtering (using Bambuddy's server threshold), per-spool usage history,
  material numbers and suppliers, and Bambuddy's shopping list.
- **On-device Apple Intelligence** — when scanning a filament label misses both databases or omits
  fields, **SystemLanguageModel** runs strictly on-device via Apple's `FoundationModels` framework
  to extract brand, material, subtype, color, weight, nozzle temperatures, and finish (multimodal
  photo + OCR on iOS 27, OCR text on iOS 26 — never cloud LLMs). Physical spool recognition via
  **Visual Intelligence** matches labels, barcodes, and OCR text against your inventory.
- **Siri, Shortcuts & Spotlight** — hands-free Siri phrases and Shortcuts actions with dark SwiftUI
  snippets (`Get Print Status`, `Find Filament`, `Check Printer Warnings & Maintenance`, `Check Print
  Queue`, `Toggle Chamber Light`, `Pause or Resume Print`, `Stop Current Print`, `Mark Build Plate
  Clear`, `Rate Last Print`, `Add Filament to Shopping List`, `Open Printer`, `Show Live Printer
  Camera`, `Open Filament Spool`), confirmation prompts on disruptive controls, Developer LAN mode
  enforcement, Spotlight semantic search (`IndexedEntity`, plus iOS 27 `IndexedEntityQuery`),
  on-screen context (`NSUserActivity`), and plain-text sharing via `Transferable`.
- **Maintenance** — each printer's maintenance tasks from Bambuddy (due, warning, remaining hours or
  days, last performed), with guide links where Bambuddy provides them and one-tap completion.
- **Print queue & history** — manage Bambuddy's print queue (start staged jobs, *Start now* on a
  preheating job (Bambuddy 1.3.3+), see preheat and heat-soak state, handle insufficient-filament
  holds with *Print Anyway*, reorder, remove) and browse print history with plate
  thumbnails, duration, filament usage, and cost. Finished prints prompt "How did it come out?"
  (`Good` / `Reject`), syncing with Bambuddy's post-print verdict statistics (including Bambuddy
  1.3.0+ per-run ratings).
- **Alerts** — Bambuddy notifications (print progress/completion, errors, HMS/humidity warnings)
  with attached camera snapshots, an in-app Notification History, alert muting rules, and unread
  badges on the app icon and bell. See
  [How alerts and Live Activities reach your phone](#how-alerts-and-live-activities-reach-your-phone).
- **Live Activities & Home Screen widgets** — Lock Screen / Dynamic Island progress Live Activities
  showing the trimmed plate render, layer count, and nozzle/bed temperatures, plus three Home Screen
  widgets: **AMS Colors**, **Print Status** (supporting Tinted Home Screen full-color covers), and
  **Filament Stock**.
- **Selectable app icon** — five alternates switchable in Settings.

## Setting up the app

Everything is configured in the app's **Settings** tab. Without a server configured, NozzleCast loads
interactive demo data so you can explore the UI right away.

### 1. Printer Server (required)

In **Settings → Printer Server → Server**, enter:

| Field | What to enter |
|---|---|
| **Server URL** | The address of your Bambuddy server, e.g. `https://bambuddy.example.com` or its address on your local network. Your phone must be able to reach it — at home, or remotely through a VPN or reverse proxy. |
| **API Key** | A key created in Bambuddy under **Settings → API Keys**. |

Tap **Save & Test Connection**. Once connected, the footer lists the permissions your key holds.

Only **Read Status** is required; leave the rest unchecked to keep those actions disabled on the
server:

| Bambuddy checkbox | Needed for |
|---|---|
| **Read Status** (required) | Everything you view: printers and their live status, camera, print queue, print history, inventory, and Bambuddy's notification log (*Can't read alerts* appears in Settings without it). |
| **Manage Inventory** | Adding, editing, archiving, and deleting spools, assigning spools to AMS slots, linking SpoolBuddy tags, and managing the shopping list. |
| **Control Printer** | Pausing, resuming, and stopping a print, chamber light, homing, clearing the plate, re-reading an AMS slot, and smart plugs. |
| **Manage Queue** | Starting, removing, and reordering queued prints. |
| **Manage Maintenance** | Marking a maintenance task as done. |

Both the server URL and API key are stored in the iOS Keychain (and relay/ntfy credentials live in
the shared Keychain Access Group), never in `UserDefaults` or plain JSON files.

### PrintBuddy servers and non-Bambu printers

Enter a [PrintBuddy](https://github.com/vmhomelab/Printbuddy) server's URL and API key exactly as you
would for Bambuddy's. NozzleCast recognizes it from the server's unauthenticated
`GET /api/v1/updates/version` (once per connection) and degrades gracefully rather than fully
supporting it:

- **Hidden on PrintBuddy:** the SpoolBuddy scan mode (PrintBuddy removed those routes) and *Start now*
  for queue preheat (not in PrintBuddy's synced Bambuddy version). *Re-read RFID* is hidden per
  printer for non-Bambu printers only, so Bambu printers on a PrintBuddy server keep it.
- **Non-Bambu printers:** the stand-in printer image, the archive-thumbnail cover and the Tools section
  described under Features. Klipper-, Prusa- and OctoPrint-specific controls and labels are
  deliberately not handled.
- **Not verified:** NozzleCast has been tested against a real PrintBuddy server with a Bambu printer
  (H2C) only. No Klipper, Prusa or OctoPrint printer has been tried; that support rests on PrintBuddy's
  API shape and mocked data. Whether PrintBuddy sends notification events for non-Bambu jobs, and
  so whether Live Activities and push work for them, is unconfirmed.

The [Android app](https://github.com/hibikipr/nozzlecast-android) (v1.0.0-beta7+) and
[nozzlecast-relay](https://github.com/hibikipr/nozzlecast-relay) (v1.10.1+) handle PrintBuddy the same
way. Details: [ARCHITECTURE.md](ARCHITECTURE.md#printbuddy-servers-graceful-degradation).

### 2. Push Notifications & Relay (in **Settings → Push Notifications**)

| Row | What to configure |
|---|---|
| **Alerts** | Enables system notifications and checks Bambuddy's notification log or your relay's alert feed (`GET /alerts`). |
| **Notification History** | View past alerts, attached snapshots, and manage per-alert muting rules. |
| **Push-to-Start Relay** | Optional URL of your [nozzlecast-relay](https://github.com/hibikipr/nozzlecast-relay) (e.g. `https://relay.example.com`) and its `RELAY_AUTH_SECRET`. Used for relay-forwarded alerts (`GET /alerts` or APNs push), archived print covers (`GET /cover/archive/:id`), and (on self-built builds with APNs keys) push-to-start Live Activities. |
| **Firebase Config** | Optional `GoogleService-Info.plist` for your own self-hosted ntfy → Firebase push setup (self-built apps). Once the relay starts receiving Bambuddy webhooks (`GET /alerts/status` reports `active`), NozzleCast automatically switches off ntfy/Firebase alerts so duplicates never arrive. |

### 3. Monitor, Live Activities & App Icon

- **Monitor → Card Layout** — switch printer card presentation (also reachable from the Monitor tab
  header).
- **Live Activities** — enable or disable Live Activity tracking while printers run (Lock Screen /
  Dynamic Island cards always display the plate cover render, never raw camera frames).
- **App Icon** — pick from the default icon or five alternates.

## How alerts and Live Activities reach your phone

| | App Store app | Any build + Relay (no APNs keys) | Self-built + Firebase | Self-built + Relay (with APNs keys) |
|---|---|---|---|---|
| **Alerts** | Polled from Bambuddy's notification log while open / during background refresh (may arrive late). | Fetched from relay's `/alerts` feed (foreground + background refresh), respecting server-side mute rules and attaching relay-shrunk snapshots. | Instant push via ntfy → Firebase → APNs (or relay webhook once active). | Instant APNs alerts forwarded directly from Bambuddy webhooks (`POST /bambuddy/alerts`) with muted alerts suppressed before push. |
| **Live Activities** | Start and update while the app is foregrounded. | Start and update while the app is foregrounded (covers still served by relay). | Start while foregrounded; updated when alert pushes wake the NSE. | Started via APNs push-to-start the instant a print begins — even locked — then updated and ended via per-activity tokens or iOS 18+ broadcast channels. |

Instant APNs delivery requires Apple Push Notification service credentials for your app's bundle ID,
which Apple restricts to the signing developer account — that is why push-to-start Live Activities and
instant APNs alert pushes require building NozzleCast yourself with your own Apple Developer account.

## Building it yourself

### Requirements

- Xcode with the iOS 26+ SDK (tested with Xcode 27.2; deployment target remains **iOS 26.0**, with
  `@available(iOS 27.0, *)` progressive enhancements for `IndexedEntityQuery` and `FoundationModels`
  multimodal image attachments).
- A running Bambuddy server and an API key.
- Optional: [nozzlecast-relay](https://github.com/hibikipr/nozzlecast-relay) (works with or without
  Apple `.p8` push keys), and for Firebase/ntfy pushes, a paid Apple Developer account and
  `GoogleService-Info.plist`.

### Steps

1. Open `NozzleCast.xcodeproj` and build/run the `NozzleCast` scheme. Swift Package dependencies
   (FirebaseMessaging + local `NozzleCastShared`) resolve automatically.
2. Under **Signing & Capabilities**, select your team for all three app/extension targets
   (`NozzleCast`, `NozzleCastNSE`, `NozzleCastWidgets`). For device builds, update the bundle IDs
   (`com.victormanuel.NozzleCast` and `.NozzleCastNSE` / `.NozzleCastWidgets`), the App Group
   (`group.com.victormanuel.NozzleCast`), and the Keychain Access Group
   (`$(AppIdentifierPrefix)com.victormanuel.NozzleCast.shared`) in entitlements and
   `PushSharedStore.swift` / `KeychainStore.swift` / `NozzleCastShared`.
3. If using ntfy + Firebase pushes, update `knownNtfyDefaultBaseUrl` in `PushNotificationManager.swift`
   — see [ARCHITECTURE.md](ARCHITECTURE.md#push-notifications).
4. Configure your server and relay in **Settings** as described in [Setting up the app](#setting-up-the-app).

See [CONTRIBUTING.md](CONTRIBUTING.md) for running tests.

## Project structure

| Target / Package | Role |
|---|---|
| `NozzleCast` | Main iOS/iPadOS app — SwiftUI views, `AppStore`, Bambuddy/OFD/SpoolmanDB/SpoolBuddy clients, Siri/Shortcuts `AppIntents`, `FoundationModels` / `VisualIntelligence`, and token managers. |
| `NozzleCastNSE` | Notification Service Extension — formats Bambuddy/relay alert pushes, fetches & attaches snapshots, and feeds local updates into active Live Activities. |
| `NozzleCastWidgets` | Widget Extension — Lock Screen / Dynamic Island Live Activity (`PrintActivityWidget`) plus Home Screen widgets (`AMSWidget`, `PrintStatusWidget`, `FilamentStockWidget`). |
| `NozzleCastShared` | Local Swift Package shared across all targets (`PrintActivityAttributes`, `CoverImageProcessing`, `LiveActivityCoverStore`, widget snapshots, `ActivityTeardownPolicy`, `RemainingTimeTrust`, the NIIMBOT protocol and label layout in `NiimbotLabel`, the KATASYMBOL E11 protocol in `KatasymbolLabel`, `SpoolDeepLink`, `SlotSuggestion`, `ArchiveCoverMatcher`). |
| `NozzleCastTests` | App unit test suite covering parsing, label OCR/DB lookups, Bambuddy 1.3.0 / SpoolBuddy flows, PrintBuddy payloads and printer artwork, NIIMBOT label rendering, Siri entities/intents, AI label extraction, and Visual Intelligence matching. |

See [ARCHITECTURE.md](ARCHITECTURE.md) for how these components interact and the reasoning behind each design choice.

## Notable non-features

- **No bundled brand logos and no NIIMBOT cloud.** Filament brands' logos are their trademarks, so
  you import your own for labels. Labels are rendered on the phone and sent over Bluetooth; there is
  no NIIMBOT account or template service, and only the D110 family is supported.
- **No full PrintBuddy support.** SpoolBuddy and *Start now* are off on PrintBuddy, and nothing is
  specific to Klipper, Prusa or OctoPrint beyond what is described above.
- **No separate hardware `configure` command for AMS.** NozzleCast *assigns* inventory spools to
  slots and never invokes Bambuddy's slot-configure endpoint directly. Assigning a spool already
  triggers Bambuddy to configure matching slot metadata on the printer; see
  [ARCHITECTURE.md](ARCHITECTURE.md#assign-vs-configure).
- **No unconfirmed destructive Siri actions or cloud LLMs.** Siri always confirms before stopping
  or pausing a print, enforces Developer LAN mode, and keeps all Apple Intelligence label extraction
  strictly on-device.

## Contributing

Bug reports, fixes, and features within scope are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md).
Report security issues privately via [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE)
