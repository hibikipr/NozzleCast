# Architecture & design decisions

This document is the "why," not the "what" — for what each file does, read the file (they're
commented where the reasoning isn't obvious from the code itself). This covers decisions that
shaped the app and are easy to second-guess without the context behind them.

## Overall shape

- **SwiftUI + `@Observable`, one store.** `AppStore` is the single source of truth for printers,
  spools, and connection state; every view reads it via `@Environment(AppStore.self)`. There's no
  Redux-style action/reducer layer — `AppStore`'s methods (`refresh()`, `assignSpool`, `clearPlate`,
  etc.) mutate `@Observable` state directly and views re-render. For an app this size, an extra
  indirection layer would cost more than it'd save.
- **No backend of NozzleCast's own.** Every API call goes straight to the user's Bambuddy server.
  This keeps the trust model simple: your printer data goes exactly where you already trust it to
  go (your own Bambuddy instance), and nowhere else.
- **Keychain-only credentials.** The Bambuddy server URL and API key both live in the Keychain
  (`KeychainStore.swift`), never in `UserDefaults` or a plain file. This was tightened partway
  through development after finding the server URL specifically had been left in `UserDefaults`
  while the API key was already correctly in the Keychain — an inconsistency, not a deliberate
  choice, fixed with a one-time migration on first launch after the fix.

  Relay (`RelayConfigStore` and `PushSharedStore.RelayConnection`) and ntfy
  (`PushSharedStore.NtfyConfig`) credentials likewise live in the Keychain — specifically in the
  shared Keychain Access Group (`$(AppIdentifierPrefix)com.victormanuel.NozzleCast.shared`,
  `kSecAttrAccessibleAfterFirstUnlock`) shared between `NozzleCast` and `NozzleCastNSE`. Legacy
  plaintext JSON files (`relay-config.json` in Application Support, and `relay-connection.json` /
  `ntfy-config.json` in the App Group container) are migrated once into the shared Keychain and
  removed only after the Keychain write succeeds.
- **Mock data as the zero-config state**, not an error state. With no server configured, the app
  shows `MockData` printers/spools rather than an empty or broken screen, so the UI is browsable
  immediately.

## Push notifications

NozzleCast doesn't run its own push infrastructure. Instead it reuses the same
Firebase Cloud Messaging → APNs pipeline the user's own separate ntfy iOS app already uses against
their self-hosted ntfy server — the same server Bambuddy is already configured to publish alerts
to. Concretely:

- **Firebase is configured at runtime**, not baked into the binary. The user imports their own
  `GoogleService-Info.plist` (validated in `FirebaseConfigStore`, including the `GOOGLE_APP_ID`
  regex check Firebase itself needs or it traps with an uncatchable `NSException`), stored in
  Application Support. There is no NozzleCast-specific Firebase project — it rides on the same
  project as the user's ntfy app.
- **Topic discovery is automatic.** `AppStore.discoverAndSubscribeNtfy()` calls Bambuddy's own
  `GET /api/v1/notifications/` and finds its `ntfy` provider's `server`/`topic`/`auth_token` — the
  user never types a topic name in.
- **FCM topic name.** ntfy's real behavior (confirmed against the actual server, not assumed):
  a client subscribes to the *raw* topic name if the ntfy server matches the subscribing app's own
  bundled default server, or to `SHA256(normalizedBaseUrl + "/" + topic)` otherwise. The first
  implementation always hashed, which turned out wrong for this specific setup — the user's own
  ntfy app has `ntfy.townsville.cc` baked in as *its own* default server, so per that same rule it
  subscribes to the raw topic. `PushNotificationManager` mirrors that by comparing against the
  known server rather than hashing unconditionally. This is the one piece of this pipeline that's
  genuinely tied to this specific deployment rather than being generically correct — if the ntfy
  server ever changes, this constant needs to change with it.
- **The notification extension does real work, not just formatting.** Bambuddy's push payload is
  data-only (no `aps.alert`), so `NozzleCastNSE` builds the entire visible notification: parses
  ntfy's `attachment` field (present on most Bambuddy print events, confirmed against live traffic
  — both the flat `attachment_url` key in the push payload and the nested
  `{"attachment":{"url":...}}` shape in the REST poll fallback), downloads the photo, attaches it
  to the banner, and feeds it into the matching Live Activity (see below). It also handles ntfy's
  `poll_request` event (privacy-preserving relays sometimes omit content from the push and expect
  a follow-up `GET {server}/{topic}/json?poll=1&id=...` instead).
- **Unread tracking lives in the shared store, not the system's notification center.** Each
  history entry has an `isRead: Bool?` — `Bool?` rather than a plain `Bool` with a default,
  because a non-optional property's synthesized `Decodable` doesn't apply its default when the key
  is missing from older stored JSON; it throws instead, and since the whole array decode is one
  `try?`, that would have silently wiped the entire history for anyone who had one from before
  this field existed. `nil` reads as "predates this feature," not as unread.

## Shared state between three processes

The main app, the notification extension, and the widget extension are three separate processes.
Two mechanisms bridge them, chosen for how small the actual needs are:

- **`PushSharedStore`** — notification history (`notification-history.json`, plus a folder of JPEGs
  in `notification-images/`) and lightweight preferences in the App Group container (`UserDefaults`
  suite + coordinated JSON file), while ntfy and relay credentials (`ntfy-config`,
  `relay-connection`) live in the shared Keychain Access Group (`$(AppIdentifierPrefix)com.victormanuel.NozzleCast.shared`)
  with one-time migration from the legacy App Group JSON files. This is *not* a general-purpose
  sync mechanism; it's sized for "one ntfy subscription and a short list of recent notifications,"
  which is what the app actually needs. Core Data/CloudKit would be solving a problem this app
  doesn't have.
- **`PushSharedStore` is a duplicated small Swift file, not real shared source** — near-identical
  copies in `NozzleCast/` and `NozzleCastNSE/` instead of one file with multi-target membership.
  This project uses `PBXFileSystemSynchronizedRootGroup` (each target's whole folder syncs
  automatically, no per-file pbxproj entries needed for ordinary source changes), which scopes a
  synced folder to one target; sharing one file across targets means hand-editing
  `PBXFileSystemSynchronizedBuildFileExceptionSet` entries, real pbxproj surgery. The App Group
  JSON this type serializes to only needs the two copies to stay *structurally* identical, not the
  literally same Swift type, so duplication with a comment pointing at the other copy is the
  lower-risk trade here. If these ever drift out of sync, that's a real bug to fix by hand, not
  something the compiler will catch across targets.
- **`PrintActivityAttributes` & shared widget/cover types live in `NozzleCastShared`, not duplicated.**
  `PushSharedStore` remains mirrored in `NozzleCast/` and `NozzleCastNSE/` for App Group JSON persistence, while types whose module identity or cross-target logic must stay identical live in the local `NozzleCastShared` Swift package imported by `NozzleCast`, `NozzleCastNSE`, and `NozzleCastWidgets`: `PrintActivityAttributes` (ActivityKit identifies `ActivityAttributes` by module-qualified name), `CoverImageProcessing`, `LiveActivityCoverStore`, `AMSWidgetSnapshot`, `PrintStatusWidgetSnapshot`, `ActivityTeardownPolicy`, `RemainingTimeTrust`, `MaterialLabel`, `SwatchContrast`, and `FilamentSwatchView`. `NozzleCastWidgets` renders both Live Activities (`PrintActivityWidget`) and all three Home Screen widgets (`AMSWidget`, `PrintStatusWidget`, and `FilamentStockWidget`).

## Live Activities

The Live Activity is entirely relay-driven today — [`nozzlecast-relay`](https://github.com/hibikipr/nozzlecast-relay),
a small self-hosted Node.js service the user runs alongside Bambuddy (not a NozzleCast-operated
service, matching this project's "no backend of NozzleCast's own" principle), starts it, updates
it, and ends it, all via direct APNs pushes. The app's own local creation/update code
(`PrintLiveActivityManager`) still exists and still works, but only ever runs when the app happens
to be foregrounded — which is why it can't be the primary mechanism for something that has to
keep working with the phone locked.

- **Local discovery of a push-to-start-created activity does work — an earlier version of this
  document said the opposite, and was wrong.** It previously asserted, as confirmed fact, that
  neither the app nor the notification extension could *ever* locally discover such an activity:
  "not a timing race — confirmed empty via both `Activity<PrintActivityAttributes>.activities`
  and `.activityUpdates` across an entire real print." That observation was real, but the
  explanation was not. Push-to-start was silently broken at the time (the relay sent a
  module-qualified `attributes-type`, which APNs accepts with a 200 and iOS drops on the device
  with no error anywhere but `liveactivitiesd`'s log), so **no activity was ever being created**.
  Discovery found nothing because there was nothing to find.

  Confirmed 2026-09-07, once `attributes-type` was corrected to the bare
  `PrintActivityAttributes`: `.activityUpdates` delivered the push-to-start-created activity to
  the app, and `/register-activity` registered its per-activity token ~3.5s after print start.
  See nozzlecast-relay's ARCHITECTURE.md for the relay-side timeline.

  What *is* still true and unrelated to any of this:
  `ActivityAuthorizationError.visibility` ("The app tried to start the Live Activity while it was
  in the background") makes `Activity.request()` a non-starter for *starting* an activity while
  locked — which is why push-to-start exists at all. And the widget extension is fed an
  already-resolved `ActivityViewContext` by the system at render time, so it renders correctly
  regardless of what any other process can see.

  **The relay architecture below is unchanged and is still the right design** — pushing
  `update`/`end` straight through APNs does not depend on any local process running, which is
  more robust than local discovery either way. Only the stated justification was wrong, not the
  decision. Treat "local discovery is impossible" as retracted; do not reason from it.
- **Starting**: the relay watches for a print-start event by polling Bambuddy's own
  `/api/v1/printers/` + `/status` and diffing raw `gcode_state` transitions
  (`BambuddyPoller`/`printerStateClassifier.js`) — and sends a push-to-start APNs request straight
  to Apple, bypassing the app/NSE entirely. A second trigger that classified Bambuddy's ntfy alert
  *titles* was removed from the relay on 2026-09-07: it could only ever see the events Bambuddy
  chose to notify on (start, 25/50/75%, end), so pause, resume and HMS issues were invisible to
  it, and running it alongside the poller wiped the per-activity push token the app had just
  registered. Unrelated to the app's own ntfy → Firebase → NSE notification path, which stays.
  `PushNotificationManager` observes `Activity<PrintActivityAttributes>.pushToStartTokenUpdates`
  and POSTs each token to the relay's `/register` endpoint.
- **Updating and ending**: these go straight through APNs, per-activity, bypassing the app and
  extension — not because local discovery is impossible (see the retraction above), but because a
  path that needs no local process running at all is strictly more robust for something that has
  to keep working with the phone locked. Apple's docs promise the system wakes the
  app specifically to deliver a fresh per-activity `pushToken` when an activity starts via
  push-to-start, independent of whether the app is resident. `PushNotificationManager` observes
  every activity's own `pushTokenUpdates` (discovered via `.activityUpdates`) and POSTs each
  token, keyed by `printerID`, to the relay's `/register-activity` endpoint. The relay pushes
  `update`/`end` events directly to that token as Bambuddy's real state changes — no local
  discovery needed on either side. This observation starts from `configureFirebaseIfNeeded()` at
  launch (gated on `RelayConfigStore.isConfigured`) and is re-armed from `RelayConnectionSheet`
  when the relay is configured post-launch — **confirmed live 2026-09-05: the re-arm call was
  missing for this specific observer** (only the push-to-start observer was re-armed), so
  `/register-activity` never fired at all on any process whose first `configureFirebaseIfNeeded()`
  ran before the relay was configured, with no way to recover short of a full relaunch. Fixed by
  adding the matching call in `RelayConnectionSheet.save()`.
- **Anything read at launch can be unreadable at launch, and "unreadable" is not "absent"
  (confirmed live 2026-09-08).** An iPad was power-cycled, launched in the background before its
  first unlock, and showed blank Bambuddy settings for the rest of that process's life — the
  credentials were never gone, and force-quitting while unlocked brought them straight back.
  Keychain items here are `kSecAttrAccessibleAfterFirstUnlock` (and `RelayConfigStore`'s file
  previously sat in Application Support, protected until first unlock, before moving to the
  shared Keychain Access Group as well), so both are unreadable in that window,
  and both used to report it as "not configured."

  The expensive consequence was not the blank settings, it was that
  `startObservingActivityKitTokens()` ran **once**, from `didFinishLaunching`, behind a
  `RelayConfigStore.isConfigured` guard. A launch while locked armed neither token observer, and
  nothing retried — so for that whole process no push-to-start token was observed and no activity
  token registered, the relay went on pushing to a stale token, APNs returned a genuine 200, and
  no Live Activity was ever created. What the user saw was the "open the app" fallback banner
  firing over and over. Two days went into chasing that, via a payload-size theory, an
  `attributes-type` theory, and `liveactivitiesd`'s real-but-unrelated push budget, before the
  cause turned out to be a guard that ran too early exactly once.

  The rules that follow, both now enforced in code: **arm on every activation, not at launch** (a
  foreground app is by definition on an unlocked device, so it is the one moment these stores are
  guaranteed readable), and **never map an unrecognized read failure onto "absent"** —
  `KeychainStore.read` returns `notFound` and `unavailable` as distinct answers and treats
  anything it doesn't recognize as the latter.
- **A token the relay drops has to be re-sendable, and an async sequence alone cannot do that
  (confirmed live 2026-09-08).** An iPad and a phone on the same build, same print: only the iPad
  got a Live Activity, while the phone showed the "open the app" fallback. The relay deletes a
  push-to-start token on a 400/410, and the app only ever registered one when
  `pushToStartTokenUpdates` yielded — which happens when iOS issues or rotates a token, not on
  launch and not on demand. So a deleted token that never rotates again is never re-sent, the
  relay has nothing to push push-to-start to, and every subsequent print silently creates no
  activity. The iPad worked only because a TestFlight update had issued it a fresh token.
  Re-arming the observer cannot fix this — `pushToStartObservationTask` is already non-nil, so the
  guard returns immediately. `recheckPushToStartToken()` reads
  `Activity<PrintActivityAttributes>.pushToStartToken` directly instead, forced on every
  background wake so a dropped token heals by the next print. Same reasoning as
  `recheckActivityTokens()`, which had had this treatment for the *per-activity* token all along —
  the asymmetry was the bug.
- **Background wake is a secondary fallback, not the primary fix.** The app also registers its
  plain APNs device token (`/register-device`); the relay sends it a `content-available` push
  alongside every push-to-start, which runs `PrintLiveActivityManager.sync()` in the background —
  this is what lets a locally-created/backgrounded activity stay in sync even without a
  foreground, but the per-activity push path above is what actually carries the print end-to-end
  while the phone stays locked and the app never runs at all.
- **Content is real Bambuddy telemetry, not text parsed from a notification.** The relay calls
  Bambuddy's own `GET /api/v1/printers/{id}/status` directly (`BambuddyClient`/
  `bambuddyEnrichment.js`) for progress, layer count, nozzle/bed temps, job name, and remaining
  time — the same API this app's own `BambuddyAPIClient` uses — rather than regex-parsing ntfy
  alert text. Enrichment failures fail open independently *per field* (numeric telemetry and
  `coverImage` each get their own try/catch): a flaky cover fetch costs exactly that one image,
  never the whole update. (The relay no longer sends `liveSnapshot`, a camera frame: the Live
  Activity shows the cover only.)
- **The cover the Live Activity shows is a file, not the content-state's `coverImage`.** A Live
  Activity can't fetch anything, and its content-state is capped at ~4KB, which held a cover only
  at 36px. So `AppStore.refresh` fetches the full render (relay `GET /cover` first, Bambuddy
  otherwise), and `CoverImageProcessing` trims it to the model and flattens it onto a backdrop
  that suits the model's brightness; the sharp copy goes to `LiveActivityCoverStore` in the App
  Group, keyed by printer and job, and the widget reads it from there. Refresh runs on the relay's
  background wakes too, so a relay-started activity gets the file without the app being opened.
  `coverImage` (96px, ≤2200 bytes: WebP from the relay, JPEG from the app) is only the fallback
  until that file exists. `estimatedEndAt` specifically distrusts an
  implausible `remaining_time` (Bambuddy reports `0`–`3`s at print start before it's computed a
  real estimate, and for at least one test G-code file, seemingly never computes one at all) —
  when rejected, the field is simply omitted rather than shown wrong; the widget's fallback
  (below) renders cleanly either way.
- **The issue badge mirrors Bambuddy's own HMS severity scale, confirmed from its frontend
  source** (`HMSErrorModal.tsx`'s `getSeverityInfo`), not guessed: severity 1/2 (Fatal/Serious) →
  `issueSeverity: "error"`, severity 3 (Warning) → `"warning"`, severity 4/anything else (Info) →
  no badge at all. This last case is load-bearing, not incidental: a persistent "Developer Mode
  not enabled" advisory on this deployment is genuine severity 5, and briefly shipped as a
  Live-Activity-wide false "Error" before the severity floor (and Bambuddy's own `hms_errors`
  presence-flakiness, needing a debounce) were both accounted for. `AppStore.mapState` computes
  the app's *own* printer-list status the same way, independently, for the same reason —
  see below.
- **A printer only shows as `Error` (app) or gets a "Failed" label (relay) when a real qualifying
  HMS issue is actually attached — not just because the raw state string says `FAILED`.**
  Confirmed against Bambuddy's own frontend (`classifyPrinterStatus`, `PrintersPage.tsx`): "FAILED
  without an active HMS error is the printer's terminal state after any unsuccessful end —
  including user-cancellations. Treat the same as FINISH... only escalate to error when an HMS
  code is actually attached." Before this, `AppStore.mapState` mapped raw `FAILED` straight to
  `.error` unconditionally, so a printer sitting idle after any stopped print showed "Error"
  forever. The relay applies the same principle to the Live Activity's terminal `stateLabel`:
  "Failed" only when a real issue was confirmed active going into the transition
  (`priorIssueSeverity`, captured from the poll *before* the FAILED tick — Bambuddy resets
  `progress`/`layer_num` to 0 the instant `gcode_state` becomes `FAILED`, so both the label
  decision and the final progress shown use the last-good pre-transition snapshot, not a fresh,
  already-reset query); otherwise it says "Stopped" — deliberately not "Complete" (implies
  success, wrong for a print the user manually ended) and not "Failed" (implies a fault that
  isn't confirmed).
- **The widget shows the actual reported progress, not a time-interpolated estimate — and a
  clock time, not a countdown.** A locally interpolated `elapsed / (estimatedEndAt - startedAt)`
  fraction drifts from the real percentage whenever print speed isn't linear (a slow first layer,
  say), and — separately — a Live Activity's rendering only guarantees continuous on-device
  refresh for a specific short list of primitives (date-styled `Text`, `ProgressView(timerInterval:)`);
  an arbitrary `TimelineView`, which is what the interpolation used, isn't reliably re-evaluated
  between pushes in that context, so it likely wasn't buying the smoothness it was written for
  either. The progress bar and percentage both read `state.progress` directly now. The former
  countdown-timer display is a localized "Est. finish" clock time instead
  (`Text(_:style: .time)`, a stopwatch icon in place of a text label), which is both more useful
  and, being date-styled, one of the primitives that *does* refresh live.
- **Corrections happen on a fixed interval, not on Bambuddy's own progress milestones.** The
  relay's poll trigger only reacts to real `gcode_state` transitions (start/pause/resume/
  finish/failed) and a new HMS issue — "progress crossed 50%" isn't one of those. A periodic
  correction (`LIVE_ACTIVITY_CORRECTION_INTERVAL_MS`, currently 1 minute — a short print can
  finish well inside the old 10-minute default, during which nothing but a state-change event
  would ever refresh the display) re-fetches and re-pushes fresh telemetry to any active print
  with no other event, filling the gap between real transitions.
- **The `UIGraphicsImageRenderer` scale trap** (relevant to the app's own local downscale
  helpers, which the relay's separate `sharp`-based downscale — see the relay's own docs — doesn't
  share the same failure mode for but does replicate the same output caps for). Both pin
  `format.scale = 1` explicitly: without it, `UIGraphicsImageRenderer(size:)` defaults to the
  device's screen scale (2x/3x), so a "40pt" thumbnail was actually rasterizing at up to 9x the
  intended pixel count — no amount of JPEG quality reduction could compress that back down under
  budget, and every real photo was silently rejected by the size guard.
- **Why the images are capped so small (under ~1.3KB each).** ActivityKit's real budget for the
  *whole* serialized `ContentState` is close to 4KB, and a `Data` field costs ~33% more once
  base64-encoded into that JSON on top of it. Blowing that budget doesn't fail gracefully — the
  system ends the Live Activity outright rather than just dropping the update — so every guard
  here fails closed: if compression can't hit the target, no image is sent for that field rather
  than risking the activity.
- **One writer per Live Activity: the relay, whenever one is configured.** Both sides used to
  recompute the *entire* content state from the same Bambuddy API and write it — and since
  ActivityKit replaces content wholesale, whichever wrote last won. The app added nothing the
  relay did not already have, but derived some of it less carefully: Bambuddy reports a near-zero
  `remaining_time` at print start before it has computed a real estimate, the relay rejects it,
  and foregrounding the app during that window overwrote the correctly-omitted estimate with an
  "Est. finish" a couple of minutes out. The same shape applied to the issue badge (the relay
  debounces Bambuddy's flaky `hms_errors`, the app did not) and to `stateLabel` (the app's
  `mapState` collapses a qualifying HMS issue into `.error` before it looks at the gcode state, so
  a print with a warning announced itself as "Error" while the relay called the same print
  "Printing" with a badge).

  Making two writers agree on every field is a losing game, so `PrintLiveActivityManager.sync()`
  no longer calls `activity.update()` at all when `RelayConfigStore.isConfigured`. It still
  creates activities (foreground, when none exists) and ends them (see the teardown rule above).
  **With no relay configured the app is the sole writer and updates normally** — and its own
  derivations were aligned with the relay's for exactly that path: `RemainingTimeTrust` mirrors
  the relay's thresholds, and `JobPhase.liveActivityLabel` keeps a warning on the badge instead of
  in place of the phase.

  The relay's HMS debounce is deliberately *not* ported. It is calibrated to a fixed 15s poll (two
  consecutive observations = 30s); the app refreshes on foreground and background wakes, sometimes
  hours apart, so the same rule would delay a genuine warning by an arbitrary amount — worse than
  the flicker it prevents. The severity floor that fixed the false positive actually observed
  (a severity-5 "Developer Mode" advisory) is shared by both already.

  Known tradeoff: if the relay dies mid-print, the activity freezes at its last pushed state even
  with the app open and fresh data in hand. Narrow — the relay is what created the activity — and
  preferred over two writers disagreeing.
- **`await`, never a bare `Task { }`, for `activity.update()`/`.end()`.** Two real, confirmed bugs
  came from this: in the app, `AppStore.refresh()` returning before an un-awaited update Task
  finished meant the update could be dropped if the app was backgrounded moments later; in the
  extension, it was close to guaranteed to fail, since the extension process is liable to be
  terminated shortly after `deliver(content)` is called. Both `PrintLiveActivityManager.sync()`
  and the extension's `updateLiveActivity()` are `async` specifically so their callers can await
  them fully before returning.
- **The extension's own local end/update logic is a rarely-exercised fallback.** It's correct if
  it finds a matching activity, and real ending happens via the relay's per-activity push
  regardless. How often it actually matches a push-to-start-created activity is now an open
  question rather than a settled "never": the claim that it could never find one rested on the
  retracted local-discovery finding above. The extension is still a fresh OS process per push
  with no state carried between invocations, so it plausibly still finds nothing — but that has
  not been re-measured since push-to-start started working. Kept in place either way.
- **Printer matching by normalized name text, not an ID, on both sides of the relay boundary.**
  ntfy/Bambuddy carry no printer identifier usable across process/service boundaries, only a name
  — and inconsistently, sometimes the display name ("Vic H2C") and sometimes the printer's raw
  slug ("vic-h2c"). `PrintActivityAttributes.normalizedID` strips everything but letters/digits
  before comparing; the relay's own `normalizedID()` (`parsing.js`) does the same thing
  independently, so a name computed on either side of the process boundary matches.

  `RelayConfigStore`/`RelayConnectionSheet` hold the relay's URL and auth secret, entered once in
  Settings.

## AMS and inventory

- **`assign` vs `configure`.** Bambuddy exposes two distinct operations: *assign* (a
  database-only link between an inventory spool and a slot — `POST /inventory/assignments`) and
  *configure* (`POST /printers/{id}/slots/{ams}/{tray}/configure`, which sends real
  `ams_filament_setting`/`extrusion_cali_sel` MQTT commands to the physical AMS hardware).
  NozzleCast implements only *assign*, plus a "Material Mismatch" warning that mirrors Bambuddy's
  own dialog when the assigned spool's material doesn't match what the printer's RFID/manual entry
  reports. Pushing real hardware commands from a mobile client felt like a materially different
  risk level than a database link, so it was scoped out deliberately rather than by omission.
- **RFID re-read is a long-press, not a tap.** Tapping an AMS slot opens the assign/filament
  picker (the common action); long-press pops up a context menu with "Re-read RFID" (calling
  Bambuddy's `POST /printers/{id}/ams/{ams}/slot/{tray}/refresh`), mirroring how Bambuddy's own
  web UI separates the two interactions.
- **`Spool.material` is a raw `String`, not an enum.** It started as a small closed `enum
  FilamentMaterial`, but Bambuddy accepts arbitrary material strings (`"PLA"`, `"PETG-HF"`,
  `"Support for PLA"`, ...) and the edit-spool flow needed type-or-pick fields (type freely, or
  pick from a suggestion list) matching Bambuddy's own input UX for material/brand/subtype — which
  isn't representable by a fixed enum. `FilamentMaterial` still exists as a coarse bucketing helper
  for filtering, but it's derived from the string, not the source of truth.

## App icon

Five alternates, registered via `ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS = YES` rather
than hand-written `CFBundleIcons`/`CFBundleAlternateIcons` Info.plist entries — Xcode generates
those automatically from the asset catalog's icon sets (any additional `.appiconset` beyond the
primary one becomes a selectable alternate, named after its folder), which is far less error-prone
than maintaining that nested plist structure by hand alongside a `GENERATE_INFOPLIST_FILE = YES`
project. The primary icon (what a fresh install gets, and what "Default" represents in the picker)
can change over time — it currently is "Steel" — without needing any Info.plist changes, only
swapping which image sits in `AppIcon.appiconset`.

## Assign vs. configure

NozzleCast assigns spools to AMS slots through Bambuddy's assignment endpoints
(`/inventory/assignments`, or `/spoolman/inventory/slot-assignments` in Spoolman mode) and
deliberately never calls Bambuddy's slot *configure* endpoint (`/printers/{id}/slots/{ams}/{tray}/configure`)
itself — pushing arbitrary filament settings to physical hardware is judged too risky for an
app action.

That no longer means an assignment stays in the database. Confirmed live on 2026-10-02 against
Bambuddy 1.2.5.7 (Spoolman mode, H2C): assigning a spool made Bambuddy publish
`ams_filament_setting` (type, color, temperatures) and `extrusion_cali_sel` (K profile) to that
slot. So:

- **A mismatched assignment reconfigures the slot.** The material-mismatch warning says so, and
  compares material *families* (`MaterialFamily`) so "PLA Matte" in a tray reported as "PLA" is
  not flagged.
- **Without Developer LAN mode the printer rejects both commands** ("mqtt message verify failed")
  and raises HMS `0500-0500-0001-0007`, "MQTT Command verification failed". The assignment itself
  still saves. The assign sheet explains this on printers Bambuddy reports with Developer LAN
  mode off. Unassigning sends nothing to the printer.
- **Developer LAN mode is off unless the server says it's on.** Bambuddy doesn't always report
  `developer_mode`, which used to leave Pause, Stop and Home visible on a printer that would reject
  them. For a Bambu printer with a status, `lacksDeveloperMode` is now `developer_mode != true`:
  the controls are hidden, the command-verification alert is dropped and the printer joins the
  push-suppression list. Non-Bambu providers are never judged, and neither is a printer whose
  status failed to load. Where that alert still shows, `HMSError.readableDescription` replaces
  Bambu's Studio-update wording with what to do.
- **Relay-backed job control keeps Cloud Mode active (`RelayControlClient`).** When a configured
  `nozzlecast-relay` exposes `GET /control/status` with `enabled: true`, `reachable: true`, and
  matching printer entries, `AppStore` stores the advertised actions on `Printer.relayControlActions`
  without altering `lacksDeveloperMode`. `Printer.canPauseOrResume` and `Printer.canStop` allow
  pause/resume and stop (including Siri intents) to route through `POST /control/:printerID/:action`
  instead of Bambuddy while Home Axes, AMS drying, RFID re-reads, AMS slot-assign warnings, and
  `0500-0500-0001-0007` filtering remain strictly gated on `lacksDeveloperMode`.
- **Notification HMS wiki links & timelapse playback.** `NotificationsView` extracts normalized HMS
  codes (`HMSCodeLookup.extractCodes(from:)`) from stored alert titles/bodies and links directly to
  Bambu Lab's HMS wiki. `HistoryRow` exposes `TimelapsePlayerSheet` when `timelapse_path` is set on
  the print-log row, downloading from `GET /archives/{id}/runs/{run_id}/timelapse` (with a 404
  fallback to `GET /archives/{id}/timelapse`) via Bearer auth and falling back to `ShareLink` for
  formats `AVPlayer` cannot play inline (such as raw AVI).
- **Bambuddy 1.4 Queue "To Do" & nested storage locations.** `loadPrints()` fetches
  `GET /queue/todo` fail-open (older servers and PrintBuddy omit it) and renders a collapsible
  **Needs Action** card above the queue with quick **Mark Plate Clear** and **Start** buttons.
  `StorageLocationHierarchy` builds full paths (`Garage / Rack 1 / Shelf 2`), natural pre-order
  tree ordering, and descendant filtering from Bambuddy's optional `parent_id` / `path` fields,
  falling back to path-prefix matching for unmapped Spoolman free-text locations.
- **Reprint from History.** Because Bambuddy removed `POST /archives/{id}/reprint` (410 Gone),
  `ReprintSheet` reads `GET /archives/{id}/filament-requirements`, pre-maps loaded AMS/external
  trays with `ReprintAMSMatcher` (matching base material family and nearest RGB color), and submits
  to `POST /queue/`.
- **AMS drying (Bambuddy 1.4) is gated like pause and stop.** `AppStore.canControlDrying` needs a Bambu
  printer that `lacksDeveloperMode` is false for, because the start/stop routes publish an
  `ams_filament_drying` MQTT command and answer success without checking Developer LAN mode. The sheet
  starts from `GET .../ams/{id}/drying-plan` (the plan auto-drying uses), and 400/409 `detail` texts from
  the server are shown as written. Written from Bambuddy's source; not yet tried on a printer.
- **Rack AMS printers (H3C / P3C) & SpoolBuddy NFC.** `RackAMS` models Bambu's `AMS 3H`
  (`ams_type == 6`, H3C) and `AMS 3P` (`ams_type == 7`, P3C) unnumbered (`AMS 3H` / `AMS 3P`)
  rather than forcing `"AMS 1"` numbering alongside standard 4-slot AMS units, and maps slot
  global IDs cleanly across the P3C/H3C range (`247`–`253` / rack offsets). `BambuddyEventStream`
  listens to Bambuddy's WebSocket event stream for live **SpoolBuddy** NFC tag events to scan and
  link spools interactively.

## PrintBuddy servers (graceful degradation)

NozzleCast targets Bambuddy. The PrintBuddy fork (`vmhomelab/Printbuddy`) is only tolerated, not
fully supported. `AppStore.serverFlavor` is probed once per connection (server URL or API key
change) from the unauthenticated `GET /api/v1/updates/version`: `repo == "vmhomelab/Printbuddy"`
means PrintBuddy, and any failure means Bambuddy. On PrintBuddy the app hides the SpoolBuddy scan
mode (its routes were removed upstream in the fork) and "Start now" for queue preheat
(`/queue/{id}/start-now`, Bambuddy 1.3.3). "Re-read RFID" (slot refresh is Bambu-only) is hidden
per printer instead: PrintBuddy sends a `provider` on each printer, mapped to
`Printer.isBambuProvider` (a missing value means Bambu), so Bambu printers on a PrintBuddy server
keep it. A 404 from `/printers/{id}/cover` is remembered per printer for the connection as "no cover"; the Live
Activity then shows no image and never falls back to the live camera snapshot. Klipper, Prusa and
OctoPrint-specific labels are deliberately not handled. For a non-Bambu printer `/cover` is never asked
for: `AppStore.archiveThumbnailCoverData` takes the slicer thumbnail PrintBuddy saves on the print's archive
(`GET /archives/?printer_id=`, then `/archives/{id}/thumbnail`), chosen by `ArchiveCoverMatcher` (an exact file
match for a running job, so a wrong picture is never shown; the last print when idle). It is a job picture, never a camera
frame. A multi-tool Klipper machine's `tool_slots` show as a Tools section in the printer detail view. Printer images are 640x640 PNGs (`Printer*`
imagesets, animated by `PrinterArtGeometry`). Bambu models have their own; other printers get one of three
original stand-ins (`PrinterGeneric`, `PrinterCoreXY`, `PrinterCartesian`, drawn by
`design/printer-art/generate_printer_art.py`) chosen by `AppStore.assetName(forModel:provider:)`, and
an unrecognised model always falls back to `PrinterGeneric` rather than the system printer glyph.

## Siri, App Intents & Spotlight

- **Headless dependency registration & awaitable actions.** `AppDelegate.init()` registers the
  singleton `AppStore` via `AppDependencyManager.shared.add(dependency: store)` before any scene or
  background intent wakes. `AppStore` exposes async intent helpers (`ensureLoadedForIntent`,
  `setChamberLightForIntent`, `setPauseStateForIntent`, `stopPrintForIntent`, `clearPlateForIntent`,
  `setVerdictForIntent`, `addToShoppingListForIntent`) that `await` server round-trips instead of
  firing detached UI `Task`s that could be suspended when an extension exits. Destructive/disruptive
  controls call `requestConfirmation` (`StopPrintIntent` always; `PauseResumePrintIntent` when
  pausing) and enforce `printer.lacksDeveloperMode`.
- **Spotlight indexing with iOS 26 compatibility + iOS 27 progressive enhancement.** Deployment target
  stays `26.0`. `NozzleCastPrinterEntity`, `SpoolEntity`, and `PrintRecordEntity` conform to
  `IndexedEntity` (with `Transferable` summaries on printers and spools) and `EntityStringQuery`.
  `@available(iOS 27.0, *)` extensions add `IndexedEntityQuery` (`reindexEntities` /
  `reindexAllEntities`), while `NozzleCastSpotlightIndexer` debounces and fingerprint-diffs updates
  into `CSSearchableIndex.default()` (skipping demo data and `XCTest` runs).
- **On-screen context & deep linking.** `PrinterDetailView` and `EditSpoolSheet` donate
  `NSUserActivity` records tagged with `EntityIdentifier`, and `MyApp` handles both
  `CSSearchableItemActionType` continuations and `nozzlecast://{printer|camera|spool}/<id>` links
  through `AppStore.handleUserActivity(_:)` / `openPrinter` / `openSpool`.

## 3D Filament Profiles barcode lookup

- **Last resort, through Bambuddy.** For a GTIN that neither OFD nor SpoolmanDB-Community knows,
  `FilamentLookupService` asks the user's own Bambuddy (`GET /api/v1/threedfp/lookup`, then
  `/filaments/{id}`; Bambuddy 1.4.0+). Bambuddy holds the user's 3DFP token, so the app stores
  nothing new. Account setup stays in Bambuddy's web Settings; the app only explains a 409 (not
  connected), 403 (API key lacks cloud access) or 429 (free plan's 100 requests a month used) on the
  review screen. 404 (older Bambuddy, PrintBuddy) is treated as "no match" without a message.
  It runs only after the open databases missed, to spare the quota, and is skipped on PrintBuddy
  (`AppStore.threeDFPClient`). Code in `ThreeDFPLookup.swift`.

## On-device Apple Intelligence

- **Strict on-device `FoundationModels` label extraction.** When barcode/SKU lookups miss both OFD
  and SpoolmanDB-Community and key fields remain blank, `FilamentAILabelExtractor` uses
  `SystemLanguageModel.default` (never `PrivateCloudComputeLanguageModel` or external cloud LLMs)
  with a `@Generable` schema (`ExtractedFilamentLabel`) to extract label fields, sanitizes output
  (canonical materials, hex colors, weight/temp bounds, effect allowlist), and merges only missing
  fields in `FilamentLookupService.analyze` without overwriting database or barcode hits. When
  running on `#available(iOS 27.0, *)` with a label photo, it sends multimodal `Attachment(cgImage,
  orientation:)` alongside Vision OCR text; on iOS 26.x, it falls back to OCR text extraction.
- **Visual Intelligence spool matching.** `SpoolVisualLookupQuery` (`IntentValueQuery` accepting
  `SemanticContentDescriptor`) runs Vision OCR/barcode detection off-main on incoming pixel buffers
  and scores matches against inventory spools (`SpoolVisualMatcher`). Because Apple's SDK currently
  ships `VisualIntelligence.framework` only in `iPhoneOS.sdk` and not `iPhoneSimulator.sdk`, the
  framework import and query conformance are gated behind `#if canImport(VisualIntelligence)` while
  keeping `SpoolVisualMatcher` unconditionally compiled and unit-tested.

## Spool label printing (NIIMBOT)

- **Protocol and layout live in `NozzleCastShared/NiimbotLabel`, Foundation only.** It holds packet
  framing, the print flows, the bitmap encoder and the label layout, and builds and tests under
  plain `swift test` with no CoreBluetooth, UIKit or SwiftUI. The CoreBluetooth transport (a
  `NiimbotLink`) and the drawing of the layout with real fonts belong in the app target, so the part
  that has to be exactly right is the part that is unit-tested on every platform.
- **Ported, not wrapped.** The packet, print-flow and image-encoder code follows
  [niimbluelib](https://github.com/MultiMote/niimbluelib) (MIT, attribution in each file). No
  Swift library exists for these printers, and embedding a JS runtime for ~300 lines of protocol
  was not worth it. `NiimbotSession` talks to the printer through the injectable `NiimbotLink`, so
  the same code runs against a scripted fake printer in tests.
- **The print flow is chosen per printer, and can be overridden.** A D110_M uses a different command
  sequence depending on the protocol version the printer reports (`b1` or `d110mV4`; plain D110 uses
  `d110`). Verified on a real D110_M (hardware 4.01, firmware 4.31; it reports protocol version 4,
  model id 2320): automatic selection picks `d110mV4` and a text label prints correctly. Other
  firmware may need another flow, so `NiimbotPrintOptions.variantOverride` exists, the session reports the variant it used, and every
  frame can be traced as hex. Don't remove those as noise: they are how a wrong guess gets debugged
  on a real printer.
- **The label canvas is the label as read.** Layout works on a landscape canvas at 8 px/mm (a
  12 x 22 mm label is 176 x 96 px); the encoder rotates it onto the print head. A QR code is optional
  and sized in whole pixels per module from the payload length (never under 2 px, which won't scan off
  a thermal head), left off with a reason when it can't fit beside the text; on a 12 x 22 mm label a
  short deep link fits at 3 px per module.
- **Without a QR code, the brand gets a header row, as a logo the user imported.** When no QR code
  is placed (`SpoolLabelOptions.brandHeader`), the top 27% of the label (24 px on 12 mm) holds the
  brand at the right and the spool number (when switched on) at the left, and the material
  line below gets more height than in the stacked layout. The brand is drawn as its saved logo,
  fitted to whole pixels in `SpoolLabelLayout.logoFrame`, or as bold text in the same box when the
  brand has none, so labels with and without logos line up. NozzleCast ships no logos: filament
  brands' logos are their trademarks, and bundling them in a public repo and an App Store build
  (App Review 5.2.1) is not ours to do. The user imports one per brand, once:
  `BrandLogoStore` keys it by `BrandLogoKey` ("Bambu Lab", "BambuLab" and "bambu-lab" share one),
  stores it as a greyscale PNG on white cropped to its ink in Application Support/BrandLogos, and
  every label of that brand reuses it. Logos are kept greyscale and thresholded with the rest of the
  label at print time, so a grey or gradient logo shows its 1-bit result in the preview; solid
  black-on-white marks are the ones that survive a 203 dpi head at 3 mm tall.
- **A spool's storage location is never printed on a label.** A label travels with the spool, a
  location doesn't, so a printed one goes stale and misleads. `SpoolLabelContent` has no location
  field, in either layout; don't add one back.
- **Labels use a bundled font, Outfit (OFL 1.1).** At 8 dots/mm every font prints as a pixel
  grid; what a font choice changes is whether strokes stay even and whole after thresholding.
  Outfit SemiBold / Regular, a geometric sans close to the NIIMBOT app's own templates, kept 2 px
  stems and open counters at label sizes when compared at real 1-bit resolution against SF/Inter,
  Figtree, Lexend, Atkinson Hyperlegible and others; it is also narrower than SF, so long material
  names shrink less. `LabelFonts` registers it per process on first use (no Info.plist entry) and
  falls back to the system font if registration fails; Core Text's cascade covers characters it
  lacks.
- **The CoreBluetooth transport is queue-confined, not an actor.** `NiimbotBluetoothClient`
  (`NozzleCast/NiimbotBluetooth.swift`) owns one serial `DispatchQueue`, creates its
  `CBCentralManager` on it, and touches all state only there; the `async` methods bridge in with
  continuations. An actor would put a hop between every delegate callback and the state it mutates,
  and CoreBluetooth's delegates are not async. It is `nonisolated` because the app defaults to
  MainActor isolation. It creates the central manager when it is constructed, which is what makes iOS
  ask for Bluetooth access, so construct it when the user starts printing or printer setup, never at
  launch.
- **Writes are chunked and flow-controlled; a silent link is a typed timeout.** A frame can be longer
  than the link's maximum write length, and CoreBluetooth truncates a longer write-without-response,
  so frames are split (`NiimbotBLE.chunks`) and written only while `canSendWriteWithoutResponse`,
  resuming on `peripheralIsReady`. `receive(timeout:)` throws the shared `NiimbotLinkTimeout`, which
  the session reports as the timed-out request. The data characteristic is the first one that can
  notify and write without response, as in niimbluelib, and scanning matches advertised model-name
  prefixes as well as the service UUID because not every printer advertises the service.
- **One connection at a time.** The printer accepts a single central, and the NIIMBOT app keeps its
  link while in the background. CoreBluetooth then never completes our connect (it doesn't time
  out on its own), so the 15 s timeout's message tells the user to close the NIIMBOT app. Each
  connection step goes to the Print Log, which is also mirrored to `AppLog.labelPrinter`.
- **The remembered printer is a `UserDefaults` identifier.** It is CoreBluetooth's per-phone
  identifier, not a credential, so the Keychain-only rule does not apply to it.
- **Drawing and printing are one pass, and the QR is verified by decoding it.** `SpoolLabelRenderer`
  draws the layout at one canvas pixel per bitmap pixel (no `UIGraphicsImageRenderer`, which would
  render at screen scale), thresholds above mid-grey so thin strokes survive a thermal head, and draws
  the QR at integer module sizes with interpolation off. A test reads the rendered QR back with
  `CIDetector` (Vision's barcode request returns nothing in the simulator, even for a perfect code),
  so a mirrored or mis-scaled code fails in CI rather than on a printed label. The 3 px modules of
  the deep link on a 12 x 22 mm label are verified on paper: printed on a D110_M at density 3, the
  code decodes and opens the right spool.
  `LabelPrinterModel` (`store.labelPrinter`) runs render, connect, print, disconnect per label: a
  label printer is idle almost all the time and holding the link open drains its battery. The
  printer, label size and print settings are `UserDefaults`; the last print's hex log is kept in memory
  for the Troubleshooting screen.
- **A scanned label opens a read-only spool card, not the edit sheet.** A scan asks "what is this,
  and where does it go?", so `nozzlecast://spool/<id>` (from the iOS Camera through `onOpenURL`, or
  read by the Scan tab's own scanner, which checks for the app's own links before any filament
  database lookup) opens `SpoolCardSheet`. Edit is one tap further. The link resolves archived spools
  too; once a refresh has completed without the id, it is dropped with an alert instead of staying
  pending. Assigning from the card goes through the same assignment endpoints and the same
  confirmations as every other assign (see "Assign vs. configure"), plus one when the slot holds
  another spool. Suggested slots are trays the printer reports loaded but unassigned, in the same
  material family and a near colour (`SlotSuggestion` in `NozzleCastShared`).
- **The spool card and the edit sheet show what Bambuddy pairs a spool with per printer.** K profiles
  (pressure advance) are keyed on an individual printer, extruder and nozzle, because a K value is
  measured on one hotend; slicer presets are keyed on the printer *model* and nozzle size, with the
  spool's own preset as fallback. Both come from `GET /inventory/spools/{id}/k-profiles` and
  `.../filament-presets` (under `/spoolman/inventory` in Spoolman mode, same row shapes). When the server can't be read, the section says why (refused key, older server, bad answer) instead of disappearing; only demo data hides it. K profiles are display-only: a K value is per hotend, so the app never copies or edits
  one. A slicer preset row can be chosen from a picker that merges Bambuddy's three preset sources
  the way its own spool form does (Bambu Cloud settings, imported local presets, the built-in
  filament table), each stored under that source's own id (`SpoolPresetCatalog` in
  `NozzleCastShared`). The `PUT` replaces the spool's whole per-model set, so saving first re-reads
  the current rows and sends every other row back unchanged; a source the server can't provide
  (Bambu Cloud when signed out) is named in the picker instead of failing it.
  A new row is saved for a concrete nozzle size, like Bambuddy's form (it draws rows for 0.2/0.4/0.6/0.8
  and never writes the empty "any nozzle" size): the size is the one in the preset's name ("... 0.4
  nozzle"), else 0.4 mm, and can be set in the picker. Rows already stored as "any nozzle" are left
  alone until the user moves one to a size or removes it; preset names wrap instead of truncating.
- **Non-features.** No NIIMBOT account or cloud templates, no support for other NIIMBOT models beyond
  the D110 family, no background printing. Labels are rendered locally from the spool's own fields.

### KATASYMBOL E11 labels (experimental)

- **A second printer behind the same label UI, chosen by `LabelPrinterKind`.** `LabelPrinterModel`
  keeps one preference per kind (printer, label size, density) and routes scan, render and print by
  `kind`. The label layout, QR and logo code are shared; only the transport, protocol and the bitmap
  fed to it differ.
- **Protocol in `NozzleCastShared/KatasymbolLabel`, Foundation only, like `NiimbotLabel`.** It is a
  port of the E11 driver in [supvan-katasymbol-printer-web-ui](https://github.com/khromov/supvan-katasymbol-printer-web-ui)
  (MIT), itself a port of the Katasymbol and SUPRINT Android apps' `G15Print`: `7E 5A` command and
  512-byte data frames, status/tape/dot-pitch parsing, 4000-byte print buffers of up to 332 columns
  and the check, start, transfer, buffer-full flow. The print buffers are tested byte for byte
  against the reference driver's (golden vectors), and the whole flow against a fake printer.
  `KatasymbolSession` talks through the injectable `KatasymbolLink`, like `NiimbotSession`.
- **Own LZMA encoder, not LZMA-JS.** Every buffer goes out as a plain `.lzma` stream (lc 3, lp 0, pb 2,
  8 KB dictionary, size in the header, no end marker), which is what the firmware expects. The
  reference ships a modified LZMA-JS; `KatasymbolLZMA` writes the same stream layout with a small
  hash-chain match finder (about 1.6x the size of LZMA-JS on label data, which the printer doesn't
  care about). Its streams are checked against golden streams from a JavaScript twin of the
  algorithm, decoded by LZMA-JS, and round-tripped through an independent decoder in the tests.
- **The head prints 88 of its 96 dots and the first and last 2 mm are fed blank.** The design is
  therefore laid out on 11 mm x (label length - 4 mm) (`KatasymbolE11.designSize`) and padded with the
  blank ends (`paddedForBlankEnds`), so the columns the printer drops are the added ones and nothing
  drawn is lost.
- **Not verified on any printer, and the GATT service is a guess.** The reference E11 driver is itself
  untested on hardware, and an E13 is not confirmed to behave like an E11. `KatasymbolBluetoothClient`
  tries the five vendor services the Supvan apps know, in order, then any service with a notifying
  and a writable characteristic, and logs every service and characteristic the printer offers. The
  tape type (die-cut or continuous) is read from the printer; the print position commands are sent
  with 0.
- **Everything goes to a persistent debug log.** TestFlight feedback has no room for logs, so
  `LabelPrinterLog` keeps the Bluetooth steps, every frame sent and received, stream sizes and
  errors in a capped file in Application Support (excluded from backups), with Share and Copy in
  *Label Printer → Troubleshooting → Debug Log*. It holds no credentials or spool data; only nearby
  devices whose names look like a label printer are written to it.
- **Non-features.** Only the E11 protocol; no E10/E12/T50/T80/G-series flows, no tape catalogue, no
  background printing.

## Print statistics

The Prints tab has a third segment, *Stats*, that shows Bambuddy's own totals instead of computing
any from the history list (which is paged, so it never holds every print).

- **Server numbers only.** `GET /api/v1/archives/stats` for prints, success rate, hours, filament,
  cost and the per-filament and per-printer counts; `GET /api/v1/archives/analysis/failures` for
  failure reasons and, from the verdicts, the rejected count. Bambuddy counts one row per print, so
  a reprint adds to the totals. The failure breakdown is optional: the totals show without it.
- **Ranges are calendar days in the device's time zone.** `date_from`/`date_to` go with `tz`, so
  "last 7 days" means the person's days, not the server's. *All time* sends no dates for the totals
  and `days=36500` for the failure analysis, which otherwise looks back 30 days.
- **No currency symbol.** Bambuddy doesn't expose which currency its cost settings use, so the cost
  is a bare number.
- **Needs `stats:read`.** A key without it shows the server's refusal instead of an empty page.
  Demo data shows a "connect a server" note rather than invented numbers.
- **Native Swift Charts and activity heatmap.** Outcomes render as a `SectorMark` donut ring,
  breakdowns use horizontal `BarMark` charts, energy consumption renders when reported, and
  `GET /api/v1/archives/slim` is fetched fail-open to build a daily stacked `BarMark` activity
  chart plus a 7-row heatmap grid (`DailyPrintActivity`).

## Remaining Tier 1–3 Features

- **Speed profiles and interactive skip objects.** `PrinterDetailView` shows a four-mode speed
  profile bar (`Silent` / `Standard` / `Sport` / `Ludicrous` via `POST /api/v1/printers/{id}/print-speed`)
  and opens `SkipObjectsSheet` for multi-object plates (`GET /api/v1/printers/{id}/print/objects`,
  `GET /api/v1/printers/{id}/cover?view=top`, `POST /api/v1/printers/{id}/print/skip-objects`).
  Both controls reflect `lacksDeveloperMode` accurately.
- **Library and Projects browsing.** The Prints tab includes a *Library* segment (`LibraryView`)
  supporting folder drill-down, search, file uploads (`POST /api/v1/library/files`), MakerWorld
  URL resolve/import (`POST /api/v1/makerworld/resolve` and `/import`), Projects browsing
  (`GET /api/v1/projects/`), and printing any sliced file via the generalized `ReprintSheet`
  (`POST /api/v1/queue/` with `library_file_id`).
- **Server-side Brother QL label printing.** `LabelPrinterKind.bambuddyServer` sits alongside
  NIIMBOT and KATASYMBOL. Server readiness comes from `GET /api/v1/settings/ui-flags`, jobs post
  to `/api/v1/inventory/labels/print` (or `/api/v1/spoolman/labels/print`) and poll
  `/api/v1/labels/print-jobs/{job_id}`, and test prints hit `/api/v1/settings/label-printer/test`.
- **Wall Mode and StandBy widget.** `WallModeView` presents a landscape-friendly kiosk grid with
  `isIdleTimerDisabled = true` while active and a 10 s refresh loop. On `systemSmall` widgets
  when `showsWidgetContainerBackground == false` (iOS StandBy), `PrintStatusStandByView` renders a
  high-contrast circular progress gauge and ETA.
- **`NozzleCastShare` Share Extension.** Reads Bambuddy credentials exclusively from the shared
  Keychain Access Group (`ShareKeychainReader`, zero `UserDefaults` or plaintext files) and
  uploads shared files or imports MakerWorld links directly into a chosen Bambuddy library folder.
- **Apple Watch app and complications (`NozzleCastWatch` / `NozzleCastWatchWidgets`).** Uses
  `WatchFleetSnapshot` in `NozzleCastShared` (strictly non-secret — no URLs, API keys, or relay
  tokens). The iPhone pushes updates via `WatchConnectivity.updateApplicationContext` and
  persists them to `watch-fleet-snapshot.json` in the App Group. Wrist actions
  (`pause`/`resume`, `toggleLight`, `clearPlate`, `refresh`) proxy through the iPhone via
  `WCSession.sendMessage` so pause/resume automatically honors relay print control when enabled.
