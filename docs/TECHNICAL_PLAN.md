# Development and QA

Architecture and current behavior are specified in [Architecture](ARCHITECTURE.md),
[Domain model](DOMAIN_MODEL.md) and [Data model](DATA_MODEL.md). This guide owns
local QA setup, not a second implementation roadmap.

## Verification

Follow [Contributing](../CONTRIBUTING.md) for unit-test commands,
[Release](RELEASE.md) for Release builds and device checks, and
[AGENTS.md](../AGENTS.md) for agent review requirements. Cover changed validation,
state transitions, save rollback and cross-client command wiring. Persistence
changes require the full unit suite and the live Production schema gate.

Connector tests use injected transport and credentials. Real OAuth, Keychain,
EventKit permission, CloudKit exchange, notifications, widgets and Watch require
separate signed-device checks. A successful unsigned build does not verify them.

## Demo database

Run `ThruFlow Demo` or `ThruFlow iOS Demo` for disposable in-memory sample data.
The Debug-only `--demo-data` argument disables CloudKit and never seeds normal
stores. Do not rely on fixed fixture counts; the fixture builders are the source
of truth. The Mac demo also uses a fresh preference domain and keeps its timer
and widget updates inside the demonstration. For localized App Store assets, use the dedicated screenshot schemes
and instructions in [Release](RELEASE.md#localized-app-store-screenshots).

Onboarding preview schemes use an isolated in-memory container. User-confirmed
example creation cannot reach the production store. Verify both guided empty
workspace and read-only existing-workspace experiences.

## Build diagnostics


`TodoProgressCalculator` initialization and numeric progress/status calculations
are nonisolated so synchronous reconciliation can use this stateless calculator.
The Watch target skips App Intents metadata extraction in Debug and Release
(`LM_SKIP_METADATA_EXTRACTION`) because it defines no App Intents. Extraction
remains enabled for the macOS/iOS app and widget/Live Activity targets. Enable
Watch extraction when introducing Watch App Intents.

The macOS suggestion panel keeps its AppKit anchor class outside the generic
SwiftUI representable. Content is already erased to AnyView; a generic nested
NSView subclass triggered a Swift 6.3 Release deinitializer optimization crash.
This structure retains normal Release optimization and the existing panel lifecycle.

## Flow synchronization and rendering cadence

The active-session query filters persisted phases and statuses before loading
models. Launch/foreground entry resolves immediately in the owning context.
Relevant committed local Flow saves, remote-store events and completed imports
share a coalesced background read of active-session IDs and runtime versions.
There is no repeating two-second synchronization fallback. When versions differ
or multiple sessions require reconciliation, the owning context re-reads before
applying the existing conflict rules. Observation remains independent of visible
presentation while the process can run.

The day timeline follows snapshot changes on Mac and iPhone/iPad. Its clock
updates once per minute until a shown focus endpoint starts moving in overtime,
then once per second. The retained Flow renderer and player display have independent
lifetimes. The player's one-second presentation updates are scoped to the dial and
live Task progress. Controls observe the focus deadline and player state, and
Task selection follows the configured app-day boundary. The clock for checking
timer phase transitions remains separate from rendering.

Presentation schedules are suspended when their surface is not eligible to render.
On Mac eligibility follows the actual host window (including minimization,
occlusion, ordering out and application hiding), independently for the main window
and menu-bar player. On iPhone/iPad it requires the selected feature and an active
scene. Returning to a visible surface projects the current date immediately rather
than replaying missed ticks. Selected Task/Area lookup and color selection occur
outside the per-second timeline closures; those closures consume captured context.
Dashboard data/command/foreground revisions trigger a day-range read on a
SwiftData model actor. It returns immutable value records, never models or a
context. Day aggregates, palettes and timeline projection run away from the UI
actor. The visible dashboard reuses those values at the next meaningful focused
minute or logical-day boundary for aggregate updates without another database
read; finer player/timeline/renderer presentation remains independently scoped. Only reference
rebinding for native editors returns to the owning context. Cancellation and
request identity discard obsolete results; missing references retain the prior
snapshot until the owning query catches up. Hidden dashboards suspend this work.
Relevant persistence notifications continue through the background reader.

The store has no repeating one-second display clock. It schedules only the next
semantic deadline: adaptive focus transition or Live Activity overtime boundary.
These deadlines remain independent of view visibility, with immediate timer and
Live Activity catch-up on foreground entry and system-clock changes. Elapsed time remains date-derived;
notifications, segments, deferred mode-save/rollback and persistent fields retain
their existing rules. The visible Mac status-item countdown keeps its own clock.

Finite custom timeline sequences are restarted by changing only the clock
subtree identity when visibility/cadence or a scheduled boundary changes. This
ensures immediate Date-based catch-up after restore and pause/resume without
replacing player drafts or interrupting running mode-ring animation. Day timeline
clocks likewise restart when their surface becomes visible. The Mac status-item
countdown refreshes on timer commands and schedules seconds only while its text
changes with time; a fixed paused or awaiting state has no repeating label task.


### Mac and iOS retained stream presentation

Mac and iOS Flow use the shared `FlowRetainedRibbonSurface` and
`FlowRetainedRibbonRenderer`: semantic state, size and native scale changes
prepare retained gradients/masks, while Core Animation
advances curving drift/rotation/breathing without an application frame callback.
Requested cadence is 30 idle / 60 active, capped at 30 in Low Power Mode. Native
visibility freezes local layer time and preserves phase on return; Reduce Motion
keeps the surface static. Timer/player updates remain independently owned.

Thin AppKit/UIKit hosts adapt native lifecycle and accessibility. iOS gates
animation by selected route, active scene and viewport; iOS 17 uses measured
scroll-viewport intersection, while iOS 18+ uses native scroll visibility.
The empty fallback moves before data loads and credited focus supplies the Area
palette. Watch retains its Canvas renderer. These presentation changes add no
timer or persistence schema.

Earlier Mac exact-build native tests and CPU records, including short/excluded
fixture intervals and signing limits, are in [Performance](PERFORMANCE.md).
Those historical measurements do not verify this later cross-client extraction.
Actual FPS, GPU energy, active costs and physical iPhone/iPad behavior require
their own evidence.

### Historical visibility/projection validation — 2026-11-28

The shared owner and independent macOS and iOS/iPadOS reviewers agreed on the
common visibility, background-projection and clock-restart contract and the final
source. That candidate's macOS unit suite passed 621 tests in 62 suites. Both macOS and
iOS Release builds passed; the iOS build included the embedded Watch app. The
isolated iOS simulator demo also built and ran on iPhone 17 with iOS 27.2.

Native isolated macOS checks confirmed immediate catch-up after restoring a
minimized window, an advancing countdown, a fixed paused display, correct resume,
and functional rapid Short/Deep/Standard mode changes. Comparable approximately
12-second minimized running samples fell from 20.055% to 4.331% of one CPU core;
paused minimized CPU was 0.250%. No builds ran during these measurements. These
are bounded demo measurements, not a promise of zero CPU usage. The visible Mac
status-item countdown intentionally retains its one-second clock while running;
fixed paused and awaiting states do not schedule label ticks.

Native iPhone simulator checks confirmed start, fixed pause, resume, background
via Home and immediate elapsed-time catch-up on return, followed by an advancing
countdown. Rapid mode switching on iOS was not visually verified because the
available interaction surface could not complete those taps. No frame-rate or
animation-smoothness measurement is claimed. General occlusion/MenuBarExtra
interaction coverage, physical-device behavior, signed CloudKit exchange,
notifications, Live Activities and Watch integration remain unverified by these
checks; successful builds do not establish those integrations.


## Explicit connector work

Connector registration does no work. Typed post-commit user intents are the only
application-command trigger; generic save/import notifications and lifecycle
changes never enqueue connector synchronization. A worker coalesces requests and
stops when drained, with no periodic fallback. Read/preparation contexts are constructed away from MainActor and return only
value records. Final acknowledgement and targeted import application use a short
synchronous MainActor reread/merge/save so local checkbox commits cannot interleave
and lose a newer UUID command. The full metadata scan and insertion-index
preparation remain background work; duplicate repair retains its existing history
reconciliation path and is not claimed to be entirely off the UI actor. Provider
mapping and decoding use the same background ownership. UI configuration metadata and supported native authorization stay with
presentation. See [Connectors](CONNECTORS.md) for action, retry and Watch limits.


## Modernization ownership and verification

[Feature development](FEATURE_DEVELOPMENT.md) defines the independent-card
pattern. [Testing](TESTING.md) defines event/deadline/cancellation regressions;
[Performance](PERFORMANCE.md) owns comparable Release measurements, source-activity
inventory, budgets and limits. Historical validation above applies to its named
candidate and fixture, not every subsequent uncommitted change.

Statistics uses native viewport-triggered card requests and immutable input reuse,
with a separate export read. Each window keeps partial reports and full snapshots for up to four selections.
A warm return can satisfy all visible card requests from this cache. `AppRefreshSchedule` owns app-day/focused-minute
boundaries. Task reminder refill and remote-notification retry are owned by their
existing application services; they remain independent of visible features.

The seven screen composition boundaries are listed in
[Architecture](ARCHITECTURE.md#screen-data-and-card-ownership). Flow retains card
selection and prepared slices per window. Areas prepares active/archive boards
and project children on data/order changes. History uses one period report for
summary/breakdowns and visible-only calendar projection. Shared Settings
preference sections and per-provider connector cards keep native shells and
existing commands. The iOS 17 split/tab hierarchy stays mounted across width
changes; the iOS 18+ shell retains its sidebar-adaptable tabs. Onboarding queries
exist only while the guide needs workspace inspection/editor presentation.

Follow the [lifecycle scenarios](TESTING.md#seven-screen-parity-acceptance) for
the final diff. A source review, parse or build does not establish those runtime
outcomes or a performance gain; dated records above remain historical.
