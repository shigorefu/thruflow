# Architecture

## Goal

ThruFlow keeps one product model and one persistence model while allowing each
Apple platform to provide its own application shell and feature presentation.
macOS remains the complete desktop editing and analysis surface. The iPhone app
uses a separate, Flow-first presentation that reuses the same domain, application
state, and persistence schema without copying the desktop UI.

## Source layout

```text
ThruFlow/
  Platforms/{macOS,iOS,watchOS}/
    App/                App scenes, navigation and platform configuration
    Features/<Feature>/ Screen entry points and their components
    Support/            Platform adapters and cross-feature presentation helpers
  Shared/
    Domain/
      Models/           SwiftData entities and stable enums
      Logic/<Feature>/  Calculations and product rules by feature
      Services/         Shared capability protocols and implementations
    Application/<Feature>/  Use cases, data access and shared state
    UI/<Feature>/           UI shared by clients, with common controls in Components/
    Connectors/         Provider clients, credential storage and OAuth
    LiveActivity/       ActivityKit attributes and intents shared with the extension
    Widget/             Cross-process snapshots and App Group storage
  Localisation/         Shared Apple String Catalogs
ThruFlowLiveActivity/
  LiveActivity/         Lock Screen and Dynamic Island presentation
  Widgets/<Feature>/   Widget configuration, snapshot provider and presentation
ThruFlowTests/<Feature>/
ThruFlowUITests/<Feature>/
```

Start at the platform's feature screen to follow how the screen is composed.
The screen coordinates selection, navigation, toolbar actions, sheets and data
loading. Give independently editable sections a named view with the inputs and
actions that section uses. Keep small labels, rows and styling helpers next to
their owner when they are easiest to understand together. Add a subdirectory
when a section has multiple related files, such as a calendar's grid, date
strip and controls.

| Feature | macOS | iOS and iPadOS | Shared owners |
| --- | --- | --- | --- |
| Flow | [Dashboard and player](../ThruFlow/Platforms/macOS/Features/Flow) | [Dashboard and timeline](../ThruFlow/Platforms/iOS/Features/Flow) | [Timer and stream UI](../ThruFlow/Shared/UI/Flow), [active flow state](../ThruFlow/Shared/Application/Flow) |
| Tasks | [Calendar, rows, composer and editor](../ThruFlow/Platforms/macOS/Features/Tasks) | [Calendar, composer and editor](../ThruFlow/Platforms/iOS/Features/Tasks) | [Task rules](../ThruFlow/Shared/Domain/Logic/Tasks), [editing and reminders](../ThruFlow/Shared/Application/Tasks) |
| History | [Calendar, timeline and editors](../ThruFlow/Platforms/macOS/Features/History) | [Calendar, timeline and search](../ThruFlow/Platforms/iOS/Features/History) | [Calendar calculations](../ThruFlow/Shared/Domain/Logic/History/HistoryCalendarBuilder.swift), [record queries](../ThruFlow/Shared/Application/History), [record editor](../ThruFlow/Shared/UI/History) |
| Areas and Projects | [Area board and editor](../ThruFlow/Platforms/macOS/Features/Areas) | [Area board and editor](../ThruFlow/Platforms/iOS/Features/Areas) | [Area operations](../ThruFlow/Shared/Application/Areas), [project UI](../ThruFlow/Shared/UI/Projects) |
| Statistics | [Report, period controls and export](../ThruFlow/Platforms/macOS/Features/Statistics) | [Report cards and sheets](../ThruFlow/Platforms/iOS/Features/Statistics) | [Period and report calculations](../ThruFlow/Shared/Domain/Logic/Statistics), [projection and cache](../ThruFlow/Shared/Application/Statistics) |
| Settings | [Native settings window](../ThruFlow/Platforms/macOS/Features/Settings) | [Native settings Form](../ThruFlow/Platforms/iOS/Features/Settings) | [Preference sections](../ThruFlow/Shared/UI/Settings), [local preferences](../ThruFlow/Shared/Application/Settings) |
| Connectors | [Provider navigation](../ThruFlow/Platforms/macOS/Features/Connectors) | [Provider navigation](../ThruFlow/Platforms/iOS/Features/Connectors) | [Provider cards and setup](../ThruFlow/Shared/UI/Connectors), [connector operations](../ThruFlow/Shared/Application/Connectors) |

Onboarding composes [native Mac](../ThruFlow/Platforms/macOS/Features/Onboarding)
and [iOS](../ThruFlow/Platforms/iOS/Features/Onboarding) presentations over the
[shared journey](../ThruFlow/Shared/Application/Onboarding) and
[tour UI](../ThruFlow/Shared/UI/Onboarding).

The [Watch dashboard](../ThruFlow/Platforms/watchOS/Features/Dashboard/WatchFlowDashboardView.swift)
composes the [Flow](../ThruFlow/Platforms/watchOS/Features/Flow),
[Tasks](../ThruFlow/Platforms/watchOS/Features/Tasks) and
[Statistics](../ThruFlow/Platforms/watchOS/Features/Statistics) pages.
The [widget bundle](../ThruFlowLiveActivity/ThruFlowLiveActivityBundle.swift)
registers the widget configurations and Live Activity.

The Xcode project uses synchronized folders for app, test and widget sources.
New platform-specific Swift files use an `os(...)` guard around their imports
and declarations. Check target exclusions and explicit widget references before
moving files across source roots or renaming platform-specific files. Keep
test suite names stable so existing Xcode test selectors keep working.

## Dependency Rules

Dependencies point inward:

```mermaid
flowchart TD
  Mac["macOS presentation"] --> App["Shared Application"]
  IOS["iOS / iPadOS presentation"] --> App
  Watch["watchOS presentation"] --> App
  App --> Domain["Shared Domain"]
  App --> Adapters["Capabilities and connector adapters"]
  Mac --> UI["Shared UI components"]
  IOS --> UI
  Watch --> UI
  UI --> Domain
```


- `Shared/Domain/Models` owns persisted entities and stable raw values.
- `Shared/Domain/Logic` owns product calculations and cannot import SwiftUI,
  AppKit, or UIKit.
- `Shared/Domain/Services` exposes capabilities used by shared application
  state. Implementations may use Apple frameworks available on every supported
  platform, such as UserNotifications.
- `Shared/Application` coordinates domain operations and persistence. It may
  import Foundation, Combine, and SwiftData, but not AppKit or UIKit. The existing
  `TaskCompletionFeedbackPlayer.swift` UIKit import is a single named legacy
  exception in `scripts/check_architecture.py`, not permission for new imports.
- `Shared/Connectors` owns optional EventKit and URLSession clients plus
  Keychain and OAuth adapters. Its value DTOs are available on every platform;
  active provider and browser operations are macOS/iOS only. The Todo import
  rules remain in `Shared/Domain/Logic`, independent of provider APIs and UI.
  `Shared/Application/ConnectorStore` orchestrates those boundaries.
- `Shared/LiveActivity` owns the iOS ActivityKit attributes, immutable content
  state, formatting, and App Intents shared by the application and extension.
- `Shared/UI` contains only components whose behavior and layout are intended
  to remain common across platforms.
- `Localisation/Localizable.xcstrings` owns user-facing copy for every platform;
  Japanese is the source and fallback language.
- `Platforms/macOS` owns navigation, windows, menu-bar scenes, keyboard/focus
  integration, drag-and-drop presentation, and the current desktop layouts.
- `Platforms/iOS` owns the adaptive iPhone/iPad presentation. Compact widths use
  the Flow-first tab shell; regular widths use a Mac-like split view with a
  persistent sidebar and the same native Flow, Tasks, History, Areas,
  Statistics, and Settings destinations.
- On iOS 18 and later, one sidebar-adaptable `TabView` retains the destination
  hierarchy across width changes. The iOS 17 fallback keeps one `TabView` with
  per-route `NavigationStack` instances inside a stable `NavigationSplitView`
  detail; regular widths hide the tab bar and use the sidebar. Width changes
  change native navigation visibility rather than replacing feature state.
  Settings, connectors and onboarding editors suspend the covered route's
  presentation work. App-owned timer, sync and notification services continue.
- `Platforms/watchOS` owns the four-page vertical Watch dashboard, compact
  player, Tasks, Statistics, and fullscreen Flow stream presentations.
- iOS date navigation owns a bounded virtual window around the selected day or
  week. It recenters only after scrolling settles, so infinite-feeling paging
  does not retain thousands of date-card views.
- `ThruFlowLiveActivity` owns Lock Screen, Dynamic Island, and Home Screen
  widget rendering. It does not open SwiftData or create another timer state
  machine.
- Platform-specific behavior is reached through small adapters in the owning
  platform folder. Shared code does not use conditional AppKit/UIKit imports.

## Application Composition

Each platform owns its composition root:

- `Platforms/macOS/App/ThruFlowApp.swift` declares the macOS scenes.
- `MacOSRootView` owns desktop navigation and feature presentation.
- `MacOSAppDelegate`, menu-bar presentation, window behavior, focus handling,
  and AppKit integration remain inside `Platforms/macOS`.
- `AppModelContainerFactory` creates the shared SwiftData container without
  importing a platform UI framework.
- `ActiveFlowStore` is shared application state. Platform views observe and
  control it but do not create a second timer state machine. It publishes a
  platform-neutral `FlowLiveActivityContent` projection through
  `LiveActivityService`; the iOS adapter translates that projection into
  ActivityKit state.
- `ActiveFlowSyncCoordinator` resolves the canonical active `FlowSession` from
  SwiftData and reconstructs its `FlowTimerState`. It contains no timer
  calculations. Both composition roots invoke the same reconciliation path on
  launch and foreground entry. Relevant committed local Flow saves, remote-store
  events and completed CloudKit imports request a coalesced refresh while the
  process can run. There is no two-second synchronization poll. Observation
  remains installed independently of visible presentation so a remote stop can
  cancel obsolete local notifications without reopening the Flow screen.
- `AppSettings` owns typed local preferences and derives the effective
  `Calendar`, `Locale`, and `AppDayBoundary`. Platform composition roots inject
  those values into their scene environments; settings never enter SwiftData.
  `AppDayBoundary` is the shared, DST-aware authority for deciding which
  logical day contains an instant. Domain builders accept it explicitly so
  Tasks, Habits, Flow, History, Statistics, watchOS, and widgets cannot develop
  platform-specific midnight rules.
- `OnboardingStore` owns the local first-run completion flag, launch kind,
  guided/read-only experience, deterministic ten-step screen projection,
  pending editor presentation, IDs of user-confirmed onboarding records, and
  transient Flow-preview state. It never inserts an Area or Task itself; the
  platform's normal editor/composer reports a saved stable ID only after the
  user confirms creation. The preview drives the shared production Flow-player
  presentation components from a local scripted projection: Task-card press and
  selection, Play press, accelerated Short focus from `12:00` to `00:00`, break
  press, and the demonstrated `03:00` regular-break state. It does not invoke
  `ActiveFlowStore`, present or submit the production note panel, or reach
  persistence. The real player continues focus while that note is open and
  begins its break only after note confirmation.
- `OnboardingWorkspaceInspector` derives whether real user Areas, Tasks, or Flow
  history already exist. Platform roots use that value once the workspace is
  available: an empty first run can be guided, while an existing workspace and
  every Settings replay are read-only. The roots keep the real workspace mounted,
  follow the requested onboarding screen, and own native editor/sheet/popover
  presentation. Signed CloudKit runs keep the first empty snapshot unresolved
  until a successful initial import event or a bounded four-second grace period,
  then inspect the workspace again. The same fresh inspection runs before an
  onboarding Area or Task save is accepted; late imported content changes the
  remaining journey to read-only without discarding an open draft. Settings is
  dismissed before replay begins. `--onboarding-preview` forces the journey while
  `--uitesting` keeps confirmed preview records inside an in-memory application
  container.
- `ReviewPromptPolicy` is a deterministic value policy. `ReviewRequestGate`
  queries completed Flow history only at application entry or after the shared
  `flowDidComplete` event, then delegates presentation to StoreKit's system
  `requestReview` action. The last requested application version stays in local
  preferences and is not synced.
- `SupportPurchaseStore` remains a dormant StoreKit 2 boundary for possible
  future optional consumable tips. The first App Store release does not inject
  or present it. If re-enabled, it accepts only verified transactions, finishes
  them, and exposes no entitlement because support purchases unlock no
  functionality.
- `AppDataResetActor` performs the user-requested application-data reset away
  from the main UI. `AppDataResetService` rejects an active Flow and deletes
  every Area, Todo, FlowSession, FlowSegment, and FlowBreak in one save.
  Platform Settings own confirmation and presentation, then clear the local
  timer selection and restart first-run onboarding. AppSettings preferences are
  intentionally outside the reset service.

- `Platforms/iOS/App/ThruFlowiOSApp.swift` declares the universal iPhone/iPad scene and injects
  the same `ActiveFlowStore`, `AppSettings`, calendar, locale, and model schema.
  It also registers the Live Activity control dependency used by system actions.
- `Platforms/watchOS/App/ThruFlowWatchApp.swift` declares the Watch scene and
  injects the same model schema, settings-derived calendar/locale, and
  `ActiveFlowStore`. It reconciles persisted active Flow state on appearance
  and foreground entry instead of creating a Watch-only timer.
  The Watch does not compile onboarding, review-presentation, or support-store
  UI; those surfaces are owned by the companion iPhone/iPad/macOS application.

## Connector Boundaries

`ConnectorStore` owns per-device connection metadata, selected list/project IDs,
Area mapping, success timestamps, and sanitized failures. It uses injectable
`ConnectorClient`, credential-storage, browser, and URLSession boundaries for
local tests. `RemindersConnectorClient` reads EventKit after permission;
`TodoistConnectorClient` reads selected projects through the provider API.
Both can apply explicit Check completion/reopening commands. Missing rows never imply completion. The durable outbox lives in the existing external-link JSON, and each acknowledged write re-reads the current Task to preserve newer local actions.

`TodoistAuthorization` creates PKCE/state values, validates the callback, and
exchanges/refreshes user tokens directly with Todoist. Only public client
metadata and the callback page are hosted on the existing static website;
there is no app-owned OAuth secret, signup service, or webhook receiver.
The separate [notification service](NOTIFICATIONS.md) adds an APNs
backend. Platform support factories supply the native authentication window
anchor to shared AuthenticationServices presentation. `ConnectorKeychain`
keeps access and refresh tokens on the current device; only non-secret
connection preferences enter UserDefaults.

`ConnectorTaskImporter` receives value DTOs and saves through a separate
ModelContext so a failed import cannot roll back an open editor's draft. Its
optional JSON field on Todo links provider/account/task identity to the normal
local record. The importer adds unfinished Check tasks, then refreshes title,
deadline, external metadata and Check completion when no local command is
pending. Local planning, memo, measured progress and Flow remain authoritative. Duplicate reconciliation runs with the
existing persistence-repair cycle, reconnects exact Flow relationships, and
rebuilds measured progress through `FlowProgressReconciler`. A linked Task
cannot become a generated Habit occurrence simply because its Area changes.

macOS and iOS own the connectors' navigation/Form shell; shared components
provide the same setup fields and Todo source label/link. Manual refresh and
committed relevant local actions feed one coalesced worker. There is no polling,
foreground/startup sync, generic persistence trigger or navigation network load.
Heavy scans/validation/preparation run on owned background contexts; a short final
MainActor reread/merge/save serializes targeted imports and acknowledgements with
local checkbox commands. Failed requests remain durable until another explicit
action requests delivery. watchOS compiles link metadata
and reconciliation over synchronized Tasks, but no connection UI or provider
access. See [Connectors](CONNECTORS.md) for provider identity constraints and
native OAuth release checks.

## Feature Boundaries

- Views transform user interaction into calls to application/domain operations.
- Product calculations, validation, scheduling, reconciliation, statistics,
  and timer transitions belong in `Shared/Domain/Logic`.
- Database-wide Task and History search matching, date grouping, and aggregate
  scope belong in `Shared/Domain/Logic`; platform views only select a mode and
  render the resulting sections or snapshots.
- History chronology and series projection are shared domain projections.
  `HistoryCalendarSeriesProjector` builds connected Flow/rest series,
  `HistoryTimelineChainPolicy` decides whether adjacent records share a rail,
  and `HistoryVerticalTimelineEntry` interleaves persisted records with
  presentation-only internal gaps. macOS and iOS must consume these projections
  instead of independently inferring series, gaps, or ordering in SwiftUI.
- Flow and rest editors operate on the same persisted entities on both
  platforms. Rest duration changes go through `FlowBreakEditor`; platform views
  may present that editor as a macOS window or iOS sheet but may not implement a
  second mutation path.
- High-frequency presentation state such as scroll position must not directly
  start full-store reconciliation or persistence writes. iOS date strips index
  visible markers once, debounce Habit materialization, and reserve duplicate
  and Flow-history reconciliation for entry or structural data changes.
- Persistence orchestration shared by platforms belongs in
  `Shared/Application`; direct platform presentation does not.
- Reusable UI belongs in `Shared/UI` only when behavior and layout are genuinely
  the same across owning platforms. Sharing a large desktop screen to avoid a
  platform-native presentation is not a valid abstraction.
- Each iOS feature keeps screen composition in its own `Layouts/` folder.
  The [app navigation layouts](../ThruFlow/Platforms/iOS/App/Layouts) arrange
  the native tabs and sidebar. The root owns the selected route, sheets and
  per-feature state. When adding a layout, keep shared content in a single
  hierarchy where a width change needs to preserve its state.
  - Flow lays out the same dashboard cards in one or two columns. Areas chooses
    between its board and selected group list. History fits the week timeline
    to the viewport while preserving a minimum width for each day.
  - Statistics arranges the report and its paired cards. Tasks adapts capture
    and suggestion placement while sharing the same composer and draft.
  - Connectors, Settings and Onboarding each use one native arrangement across
    widths. Add a distinct device layout when an interaction requires it.
- Mac and iOS `FlowStreamView` entry points select the retained compositor in
  `Shared/UI/Flow/Stream`. `FlowRetainedRibbonSurface` supplies semantic inputs;
  `FlowRetainedRibbonRenderer` owns Core Animation gradient ribbons and soft
  shape masks. Thin AppKit and UIKit hosts supply native lifecycle, size, scale
  and accessibility. There is no application per-frame `TimelineView`, display-
  link callback or custom shader evaluation on these clients. Geometry/colors
  are prepared when size, scale or semantic inputs change; retained animations
  translate periodic curves horizontally. Each curve carries its colour and soft
  halo together. Timer and
  persistence ownership stay in Shared Application.
- The shared `FlowVisualState`, daily seed, weighted Area palette and
  `FlowBreakInteraction` continue to supply semantic inputs. Native ribbon
  geometry uses fixed lane trajectories shaped by accumulated focus. The daily
  seed affects the palette. An
  empty Mac or iOS day already shows six broad, separately curved ribbons in the
  default palette. The first credited minute supplies the Area colours.
  A palette change sweeps across the existing ribbons from right to left
  over 2.4 seconds. As Blocks accumulate, the seventh ribbon and the fuller
  wave shape emerge. Further focus increases the stream's fullness through six Blocks.
  Its dark/light presentation and rest/growth reactions share the retained renderer;
  rendering equality with the earlier shader is not implied.
- Mac and iOS request 30 FPS idle and 60 FPS active through Core Animation frame-rate
  ranges. Low Power Mode caps the requested active rate at 30. These are
  scheduling requests, not measured display/GPU frame-rate guarantees.
  A selected, exposed Flow window continues its focus animation and updates
  its day data when keyboard focus moves. The idle animation also requires
  an active scene. Scrolling the stream offscreen, covering or minimizing the
  window, and hiding the app freeze the retained animation clock. Restoring
  visibility resumes its phase. Reduce Motion keeps a static image.
  No per-frame application callback is required to detect these changes.
  The native ribbon view exposes one accessible image. Its localized value
  changes when the first minute is credited, when the flow grows or when a break
  begins. Accessibility updates run independently of ribbon geometry.
- iOS requires an active scene and visible stream viewport. Its iOS 18+
  viewport signal uses native scroll visibility; iOS 17 measures intersection
  with the actual named dashboard scroll viewport. An empty fallback stream is
  available before the first data projection. watchOS retains the Canvas branch
  of `FlowStreamSurface`; its renderer is unchanged. The earlier shader remains
  source history/compatibility code, not the Mac/iOS Flow entry point.
- `ActiveFlowStore` publishes a transient sequenced `FlowBreakInteraction` for
  each valid rest request and confirmed rest start. It remains application/UI
  state only and never enters SwiftData, CloudKit, runtime synchronization or
  history. Platform renderers consume that cue with regular/long-rest style.
  Renderer scheduling remains separate from date-based timer correctness,
  local player timelines and the Mac menu-bar countdown.
- The Mac dashboard opts into `FlowTimerRingAnimationPolicy` with its selected
  mode. Ordinary elapsed ticks and stable-mode ±5-minute adjustments render
  directly; mode changes keep the smooth
  380 ms transition, including ticks inside its bounded window. The existing
  450 ms deferred mode save/rollback is separate. Other callers retain the
  default ring-animation behavior independently of the shared stream renderer.
- Desktop-specific dashboard layout remains macOS-owned.
  Each other platform receives its own explicit implementation and performance budget.

### Screen data and card ownership

One feature/scoped data source feeds independently observed cards. Keep cached
presentation and local selections with the window or retained workspace; mount
query/projection children only when the consumer is visible. Bound browsing
queries to the required date window; explicit global search and full feature
inventories retain their documented scope. A source change establishes ownership,
not a measured resource improvement.

| Screen | Prepared presentation and invalidation |
| --- | --- |
| Flow | Window-owned `IOSFlowDashboardCards` / `MacFlowDashboardCards` publish separate summary, stream, timeline and statistics values. Visible queries renew at the app-day boundary; live projections reuse input until a data/command change. Statistics work follows the exposed carousel page. |
| Tasks | Retained calendar state validates visible data and reuses an exact matching snapshot. Date/filter and composer state keep native ownership; materialization and display deadlines stop while hidden. |
| History | `HistoryPeriodReport` prepares Task/Area breakdowns from one snapshot; native projection adapters share the selected period/search/calendar/day-boundary input. Linked entities participate in the revision. Minute deadlines apply only to rendered live-rest durations/rails; static calendar/search rows refresh on activation/input. |
| Areas | Visible source prepares ordered active/archive groups, project children and editor Areas once per data/order revision; empty groups retain their native board positions. After the first visit, the static native list/board stays mounted while hidden; queries/reveal work stop and an identical returning revision is not reassigned. |
| Statistics | Window-owned bounded cache reuses independent card results by complete report key. Visible cards request missing data. A ready card keeps its presentation when a sheet covers the report. Visibility gates first appearance and loading indicators. Export has its own request. |
| Settings | Shared preference sections observe local settings; native data sections own reset confirmation/progress and platform completion. Settings never changes the persisted schema. |
| Connectors | Each provider card follows its own connection state and the shared busy flag. Provider setup retains its draft; all authorization, mapping, import and disconnect operations remain in `ConnectorStore`. |

## Persistence

The existing SwiftData models and schema remain the single source of truth.
Application layers use `Area` / `area`; the persistence boundary intentionally
implements that type as an alias of the `@Model` runtime class `Direction` and
keeps the three stored relationship fields named `direction`. This preserves
the existing local and CloudKit schema without a migration while keeping the
legacy name out of feature, domain-logic, widget, and test APIs.
Normal signed app runs use the private CloudKit database in
`iCloud.com.shigorefu.thruflow`. Tests use an in-memory local configuration, and
the iOS Simulator uses a persistent local configuration because its builds do
not contain the iCloud container entitlement. The
`THRUFLOW_DISABLE_CLOUDKIT=1` or `--local-store` provides an explicit local-only
escape hatch. CloudKit availability must never be a precondition for domain
logic or tests.

All derived progress must be reproducible from persisted history. Mutations to
Flow history go through the shared reconciliation logic rather than applying
view-local relative deltas.

SwiftData fetches and saves that affect user data propagate errors to an
application boundary; they must not use `try?` or substitute an empty result.
`PersistenceIssueCenter` owns structured logging, rollback for failed saves,
and one platform-neutral recovery alert. Background maintenance may log an
error without interrupting the user. Lossy widget caches, optional JSON
preferences, and cancellation-only sleeps may still discard errors because
their failure does not claim that user data was saved or loaded successfully.

Every shipped executable declares its required-reason API use in a bundled
`PrivacyInfo.xcprivacy`. The main app and Watch bundle declare app-local
UserDefaults (`CA92.1`) and App Group defaults (`1C8F.1`); the widget/Live
Activity extension declares only its App Group snapshot access. No target
declares tracking or developer-accessible collected data. Private CloudKit
records remain owned by the user and are not visible in the developer portal;
the App Store privacy answers and public privacy policy must still explain the
private iCloud synchronization accurately. Connector builds must also
describe the user's explicit access to selected external services and local
credential storage; external provider traffic is not an analytics feature.

Active timer synchronization follows the same local-first rule. Every timer
transition is written to the active `FlowSession` with absolute anchors and a
new runtime revision. CloudKit is transport, not the timer authority.
Concurrent active sessions are resolved in shared application code; platform
views never choose a winner. The iOS Live Activity remains a projection started
or updated after iOS adopts the persisted runtime.

## Cross-platform duplication and extraction priorities

Source review on 2026-10-16 (1.4.0, app code at `7afe3442`) found the following
duplication. The Task/Area save extraction below is implemented in 1.4.0;
the table tracks remaining candidates and the later Settings extraction. Keep native shells separate and
extract one behavior at a time with paired
client scenarios. The executable entry-point map is
[`platform_review_map.json`](../scripts/platform_review_map.json); agent review
ownership and completion rules live only in [`AGENTS.md`](../AGENTS.md).

| Priority / feature | Current duplicate entry points | Proposed shared boundary | Paired scenario to verify |
| --- | --- | --- | --- |
| 1 — Task quick-input state | Mac `TasksView` and iOS `IOSTaskComposer` | Shared token application/removal around the existing parser; creation and editor save already use `TaskEditingService` | Remove/replace Area, date, priority, and tag tokens while preserving native capture behavior |
| 2 — Flow command dispatch | [Mac player](../ThruFlow/Platforms/macOS/Features/Flow/FlowMiniPlayerView.swift), [iOS Flow](../ThruFlow/Platforms/iOS/Features/Flow/IOSFlowView.swift) | Shared primary-action resolution and memo command; retain native sheet/popover state | Idle, focusing, paused, overtime, resting, pending result; memo submit/cancel and Task switching |
| 2 — History commit and Task bulk actions | [Mac inspector](../ThruFlow/Platforms/macOS/Features/History/Editors/FlowHistoryInspectorView.swift), [iOS History](../ThruFlow/Platforms/iOS/Features/History/IOSHistoryView.swift); Mac `TasksView` / iOS `IOSTasksView` | Application transactions around existing `FlowHistoryEditor` and `TodoRescheduleService`, including rename/save/rollback and bulk ordering | Switched-session edit updates measured progress; failed save rolls back rename; mixed eligible/blocked Tasks move consistently |
| 3 — Statistics workspace | [Mac](../ThruFlow/Platforms/macOS/Features/Statistics/StatisticsView.swift), [iOS](../ThruFlow/Platforms/iOS/Features/Statistics/IOSStatisticsView.swift) | Pure period selection plus Application request/cache/export lifecycle; preserve cancellation and stale-result guards | September range; exact custom range; multiple Areas; calendar/day-boundary invalidation; late requests and CSV range |
| Implemented in 1.5.1 — Settings preferences | [Mac](../ThruFlow/Platforms/macOS/Features/Settings/MacOSSettingsView.swift), [iOS](../ThruFlow/Platforms/iOS/Features/Settings/IOSSettingsView.swift) | Shared appearance/language/calendar/clock/timeline/Task preference sections in `Shared/UI/Settings`; native data sections retain reset state and completion | Both Chinese variants and notice; restart hint; day boundary; active Flow blocks reset |
| Lower priority — emoji selection and app composition | [Mac emoji picker](../ThruFlow/Platforms/macOS/Features/Areas/Editor/EmojiPickerView.swift), picker inside iOS Area editor; both App/RootView entry points | Shared emoji catalog/search/recents policy and common settings environment; assess lifecycle extraction separately | Literal emoji search, recent order and legacy preference migration; launch/foreground behavior without duplicate sync work |

### Task and Area editing extraction (1.4.0)

`Shared/Application/Tasks/TaskEditingService.swift` owns Task validation, generated
Habit field protection, default Other Area resolution, creation ordering,
completion initialization, updates, and explicit save/rollback. Mac Task forms,
both Mac quick-capture paths, iOS editors/composer, and Watch creation call it.
`TodoDraft(todo:)` preserves an existing Task's nil scheduled date. Unnamed
Tasks are valid; an untouched blank quick composer still performs no action.
Manual Tasks in Habit Areas remain independent, and editing keeps an existing
archived Area. Native forms report failures and only dismiss, clear input, or
invoke success callbacks after a successful save.

`Shared/Application/Areas/AreaEditingService.swift` owns Area validation, ordering,
updates and Habit schedule reconciliation in one save. Both clients use
`AreaDraft.normalizedForEditing` for type/schedule transitions. Weekday Habits
require at least one weekday; reconciliation preserves started/completed Tasks
and history. Persisted models and CloudKit fields are unchanged.

This resolves the source audit's three confirmed discrepancies: iOS no longer
substitutes today while editing an undated Task, rejects valid unnamed Tasks,
or bypasses shared weekday validation. Regression coverage is in
`ThruFlowTests/Tasks/EditorServiceTests.swift`, including injected save failures and
rollback of Area schedule changes together with their Task projections.
The editor mutation journal restores touched fields on retained models before
rollback, including connector completion metadata and Habit projections. It
removes only operation-created records and avoids rolling back unrelated edits
that were already pending. This covers SwiftData 26, where rollback alone can
restore storage while leaving retained instances with stale values.

Native exceptions remain explicit: iOS validates live and disables Save while
Mac reports errors on Save; Mac retains quick-capture presets and iOS resets
them after success. iOS has no progress/deadline controls, so editing preserves
those live model values at submission; Mac exposes editable draft values.
Both Task editors retain raw hashtag text while typing and normalize on save.
Navigation, keyboard behavior, and token presentation stay platform-owned.

Different Statistics debounce intervals, Flow button dispatch branches, and
emoji preference keys are confirmed implementation differences, not established
runtime bugs. Check their intent and reachability before changing behavior.

### Already shared; preserve these boundaries

Timer/rest calculations and active state are already in `ActiveFlowStore` and
Domain logic. Statistics already shares its builders, projection actor, CSV
exporter, trend plot, and distribution detail. Task parsing, suggestions,
rescheduling validation, Habit materialization, and calendar snapshots are also
shared. Extract the duplicated UI-to-command wiring rather than creating a
second calculation or persistence layer.

Mac and iOS use shared importer setup sections and mapping rows for Reminders and Todoist.
Their native connector list, authorization presentation and navigation follow each platform.

## Test Boundaries

- Domain rules are tested without SwiftUI, AppKit, or UIKit.
- Shared application tests may use in-memory SwiftData containers.
- Platform UI tests cover navigation and critical interaction wiring rather
  than duplicating domain assertions.
- Shared behavior changes require both client Release builds, relevant shared
  unit tests, and review of both native callers. A successful build alone does
  not verify that both buttons invoke the same operation.
- Current CI executes `ThruFlowTests` on macOS and builds Mac plus iOS/embedded
  Watch. `ThruFlow iOS.xcscheme` has an empty `Testables` list; the UI-test target
  is macOS-only. Paired iOS runtime/UI checks therefore require separate manual
  or device evidence until an iOS UI-test target is added.
- The platform review script produces an impact checklist in CI. Independent
  AI counterpart review is orchestrated during coding tasks through `AGENTS.md`,
  not by the CI script.

## iPhone and iPad presentation

The first iPhone release includes the Flow dashboard, Tasks/Habits across
day/week/month ranges, Area management and ordering, day/week/month
History with the same chronology and editing semantics as macOS, the complete
period-report Statistics feature in a native iPhone presentation, basic
settings, and CloudKit synchronization.
Its persistent five-item navigation contains
`Flow`, `タスク`, `履歴`, `分野`, and `統計`. The shell uses the system `TabView`
so iOS owns selection, accessibility, and Liquid Glass. On iOS 26 the tab bar
minimizes while content scrolls down and returns on upward scrolling; older
systems keep their native tab-bar behavior. The Task quick-capture composer is
presented above that system navigation.
Drag-based calendar rescheduling remains macOS-only. Statistics calculations
are shared, but desktop views are never compiled into the iOS target. iOS uses
native cards, sheets, search, ShareLink, and navigation
for record details while macOS uses its window/sheet hierarchy; this
presentation difference must not change which records, gaps, series, progress,
or filters the user sees.

An active iPhone Flow publishes one system Live Activity. The Lock Screen and
Dynamic Island show Task, Area, remaining time, and progress. During a
break, the task identity is replaced by `☕️ 休憩` and the Area is hidden.
Date-backed timer ranges let the system advance timer text and progress while
the app is suspended. Compact Dynamic Island shows only the Task emoji and
remaining `MM:SS`; minimal presentation shows circular progress. Expanded
Dynamic Island adds `-5 minutes`, pause/resume, and `+5 minutes` controls.
Those App Intents call the same `ActiveFlowStore` operations as the in-app
player for both focus and rest. The Lock Screen presentation is read-only, and tapping any activity
deep-links to the Flow tab.

On iPad and other regular-width iOS presentations, the same five destinations
move into a persistent system sidebar and the selected feature uses the wide
detail column. The composition mirrors macOS navigation without compiling
AppKit-owned views into iOS. Compact Split View and Stage Manager widths fall
back to the iPhone tab shell automatically; data, feature state, deep links,
and navigation selection remain shared across both presentations. iPad supports
portrait and landscape orientations, while iPhone remains portrait-only.

Home Screen and macOS desktop widgets are read-only projections delivered through App Group
`group.com.shigorefu.thruflow`:

- `Flowタイマー` supports Small and Medium and projects the current
  `FlowLiveActivityContent`. Date-backed timer and progress views advance
  without a second timer engine or per-second application wakeups.
- `今日のタスク` supports Small, Medium, and Large. The host application builds
  its immutable snapshot with the canonical Today filter and dashboard sorter.
- `Flow Dots` renders one GitHub-style contribution grid from the canonical
  180-day snapshot: Small uses `5 × 6` for 30 days, Medium `12 × 5` for 60
  days, and Large `9 × 10` for 90 days. Every family fills its content area
  without calendar-alignment placeholders.

`ProductWidgetSnapshotSyncView` listens for committed changes in the Mac and
iOS hosts. A Task or Project change refreshes the Tasks widget. A Flow session
or segment change refreshes Dots. Area changes and unclassified remote imports
refresh both. Each widget coalesces requests independently. Activation, clock
changes and the configured day boundary also refresh the snapshots.
`ProductWidgetProjectionActor` reads the scheduled day for Tasks and 180 logical
days for Dots on a utility task. It includes recent segments of older sessions
and credits a legacy session without segments on its start day. A current
request publishes its immutable snapshot to the App Group and reloads its own
widget kind. Demo and screenshot schemes keep their fixtures out of the App Group.
The Widget Extension decodes these snapshots. Widget taps deep-link to Flow,
Tasks or Statistics. The
App Group capability must be provisioned for the iOS app, macOS app, and the
shared Widget Extension. ActivityKit rendering remains conditionally compiled
for iOS; macOS embeds only the three regular WidgetKit configurations.

Dynamic Island regions must remain self-sizing. Do not use unbounded layout such
as `.frame(maxWidth: .infinity)` or geometry-derived offsets inside an expanded
region. The iOS 26.5 renderer can pass an unbounded proposal there; propagating
it into the archived SwiftUI tree caused `WidgetRenderer_Activities` to trap on
an invalid `NaN` view origin. Add presentation changes one surface at a time and
verify compact, minimal, expanded, and Lock Screen rendering independently.
The running clock must also remain a system-supported archived view:
`Text(timerInterval:countsDown:showsHours:)` and date-backed `ProgressView` are
allowed. Do not place a custom
`FormatStyle`/`DiscreteFormatStyle` in a Live Activity view tree. It can compile
and pass unit tests while WidgetRenderer fails to restore the tree and redacts
all text and symbols as gray placeholders at runtime. Running time uses a
countdown interval before zero and a count-up interval after zero so every
surface stays numeric `MM:SS` instead of changing to localized unit text. While
the application process is active, `ActiveFlowStore` publishes one additional
content update when the sign changes; that update switches intervals and adds
the explicit overtime `+` without sending per-second ActivityKit updates.
If iOS suspends the application before the boundary, the system countdown can
continue to render `00:00`, but SwiftUI cannot switch to the overtime branch
until new ActivityKit content arrives. A guaranteed `00:00 -> +00:01`
transition while the app is suspended requires an ActivityKit push update
through APNs; `staleDate`, widget timelines, background tasks, and local
notifications are not reliable substitutes. The current implementation accepts
this presentation limitation and does not require an APNs provider. Remote
ActivityKit transport remains deferred and optional. The local
connectors are independent of that transport under D-042, and neither may
replace SwiftData/CloudKit as the source of truth.
Do not apply `fixedSize()` to the dynamic interval text: ActivityKit supplies a
bounded region for each presentation, and forcing the archived text's intrinsic
width can collapse it instead of rendering the clock.

## Migration Strategy

1. Move files without changing declarations or behavior.
2. Build the macOS target after each source-boundary change.
3. Extract direct AppKit calls behind macOS adapters.
4. Run the complete macOS test suite before merging.
5. Build and smoke-test both application targets after shared changes.

## Navigation And Rendering Lifecycle

The native Mac sidebar and iOS tabs show the selected feature's controls
independently of its data. A lightweight feature shell can retain navigation,
drafts, and cached presentation data between visits. Hidden destinations
suspend data sources and periodic work. Root navigation views keep all-history
SwiftData queries out of the initial render.

Tasks prepares its calendar snapshot after the shell appears. It keeps access
to the complete Task set for global search, backlog and Habit planning.
History queries the visible period and dates used by calendar indicators.
Related sessions keep their context on rest and series records. An explicit
global search can query the entire history. Area and Project data is grouped
when the visible Area board receives it.

On Mac, the inline Task composer owns its draft and validation. The calendar
passes its selected date and provides recent suggestions from the existing Task
query. The first focused request sorts the captured modification dates. The
composer reuses that order until the Todo revision changes. It mounts the native
suggestion panel when there are suggestions or a visible quick-input legend.
The day and week sidebar mounts its calendar cells when the first snapshot is ready.
In History, the period summary and the Task or Area breakdown share one report. Area rows consume
pre-grouped tasks and sessions. Weekly Task sections reuse each day's filtered
rows. The Area board prepares active and archived columns when records or column
order change. Drag highlights and opening the editor reuse those columns.
The Statistics screen retains chart options across scrolling. Its distribution,
trend and calendar controls observe their own selection and reuse the same
period request when a display option changes.
Mac and iOS Settings compose shared preference sections around
`AppSettings`. The Data section owns the reset confirmation, command state and
active-session guard. Connector navigation passes the existing store to each
provider card. Each import label subscribes to its provider’s connection. A detail requests its Area mappings when opened.

The Flow dashboard owns bounded rolling queries for the recent 16-day session,
break, and scheduled-task window needed by its daily presentation and weekly
habit planning. Habit materialization receives that bounded task set and does
not repeat the all-history duplicate reconciliation during navigation. The
dashboard retains its last projection while visible queries refresh it.

Each window owns one `MacFlowDashboardCards` or `IOSFlowDashboardCards` instance. The dashboard
composes its player, timeline, stream, task columns and statistics panel. Each
consumer observes its own values. A day update prepares session groups once.
Task and Habit rows use a separate revision, and the statistics panel requests
its distribution or trend when that page enters the viewport. The native player
and timeline start their display clocks only while exposed.
On iOS, the active-only `IOSFlowDashboardData` child owns query windows,
record/relation revisions, materialization and projection deadlines. The native
workspace owns sheets and commands; sheet or viewport changes do not recreate
the data owner. Removing it cancels presentation work while card values remain
with the window.

Statistics uses `StatisticsProjectionActor` to read the selected range in its own
SwiftData context. A visible `StatisticsCardRequest` shares that immutable input
across requested cards. Each window retains up to four partial or complete
presentations. The report key includes filter, calendar, logical day, day boundary
and committed data revision. Reopening the same report can reuse every loaded
card without fetching the report again. When additional cards enter the viewport,
the screen requests missing kinds and passes already prepared cards to the actor.
A hidden screen cancels ongoing reads. A lightweight save/import observer records
changes so an older result cannot overwrite a newer revision. CSV export reads
the selected export range separately.

### Statistics card data flow

```mermaid
flowchart TD
  Screen["Mac or iOS Statistics screen"] -->|"compose"| Overview["Overview card"]
  Screen -->|"compose"| Trend["Trend card"]
  Screen -->|"check requested cards"| Cache["Window report cache"]
  Screen -->|"request missing cards"| Request["StatisticsCardRequest"]
  Data["SwiftData"] -->|"selected records"| Actor["StatisticsProjectionActor"]
  Actor -->|"immutable inputs"| Request
  Request -->|"completed cards"| Cache
  Cache --> Overview
  Cache --> Trend
```

The macOS and iOS card workspaces request the selected Week/Month/Year or exact custom
date range together with its immediately preceding equal-length comparison
interval. The actor maps Flow segments
and completed Todos to detailed value records; `StatisticsPeriodBuilder` owns
search, filtering, summaries, trends, distributions, Dots, and export rows.
`StatisticsCSVExporter` serializes those rows outside SwiftUI. Each platform UI
only owns toolbar state, navigation, a bounded four-snapshot presentation
cache, loading placeholders, independent Trend/Dots display modes, responsive
card layout, interactive Dots, date bounds through today, chart presentation,
and the system export/share surface. Switching Flow/Task presentation reuses the
same data. The trend result also carries default-empty additive Area/Project
focus-series arrays, copied into complete snapshots and restored through the
same cache path. Those series are calculated in Domain from the same filtered
Flow records and bucket boundaries before distribution category collapsing.
Mac and iOS expose those grouped modes through the shared
`StatisticsQualityMode` and `StatisticsGroupedTrendPlot` presentation components. Mac supports hover and iOS supports tap selection.
iPhone inserts four cards and one stable Daily Focus/Distribution pair into
its lazy report stack and reveals them by opacity at natural height. Only
the pair shares eager measurement, preserving card identity across resizing
without measuring every chart as one report-wide custom layout. Month aggregate
trends use daily buckets and render separate current and comparison series. Export options create an independent period/filter projection only while
the Share popover is open; its period is always an exact inclusive start/end
range. Pie selection remains local presentation state. CSV serialization and temporary-file creation run
away from the main actor. iOS renders the same report as one touch-native
vertical scroll, uses sheets for period/export/day details, and draws Year Dots
in one compact Canvas. The widget heatmap projection remains a separate consumer
of its bounded 180-day source and family-specific output ranges.

The launch-wide Flow progress repair follows the same rule. The composition
root waits until the first presentation has settled, then
`FlowProgressReconciliationActor` performs the full-store reconciliation in its
own SwiftData model context. It traverses eligible sessions and segments once
to total the requested Tasks and Areas independently. Repeated reconciliation
leaves timestamps and the context untouched when the totals match.
The calendar can also rule out duplicate Habit occurrences from a complete Task
query before loading any history for duplicate repair. The rolling Flow window
retains its bounded-input behavior.

Query adapters compare explicit record membership, model versions and linked
entities used by their projections. A matching complete request/revision reuses
prepared output. User-visible ordering is applied by the relevant shared sorter
or feature projection, independently of query ordering. Revision capture does
not imply constant-time work or a measured database/CPU reduction.

Each Tasks workspace retains an index of active Tasks by day and UUID plus
overdue and undated groups. Visible SwiftData queries validate record membership,
versions, calendar policy and logical day on return. Matching inputs reuse the
index. The Mac composer also reuses recent suggestions when Todo versions match.
Hidden workspaces pause their queries. The iOS 17 split detail keeps the same
tab navigation stacks across width changes, retaining feature editing, filters
and picker state; iOS 18+ keeps its sidebar-adaptable tab hierarchy.

Habit occurrence materialization is not part of a date-selection transaction.
Tasks surfaces perform one full reconciliation after their initial frame, then
debounce lightweight materialization while the selected range is changing.
Rapid navigation cancels superseded work, and the lightweight path saves only
when an occurrence actually needs to be created or moved.

The Flow player and timeline schedule their display clocks only while exposed;
the retained stream animates only while selected and eligible in its native host.
The iOS shell retains tab roots through the system `TabView`; it passes the same
visibility signal to Flow and Statistics so hidden tabs suspend periodic
refresh, projection building, habit materialization, and stream rendering. Scene
inactivity stops rendering on iOS and Watch. Mac's exposed focus stream can
continue when another control has keyboard focus; idle motion also needs the
active scene. App-owned timer deadlines remain independent.

Visible Statistics invalidates from committed-data revisions, foreground/clock
changes and the next configured logical-day boundary. It has no thirty-second
refresh loop. Native card visibility requests `StatisticsCardKind` values through
`StatisticsCardRequest`: one actor/request caches immutable report input and
completed card values for the current filter/calendar/boundary/data revision.
Offscreen card calculations are deferred; reaching another card reuses the input.
Export separately reloads its range and generates CSV rows. The shared
`AppRefreshSchedule` owns day and focused-minute deadline calculations; native
visibility decides whether to install a presentation deadline.

## Non-Goals

The shared cross-platform layer does not replace platform-native presentation
or introduce watch-only business rules. The watchOS companion is a thin
presentation client over the same shared models, calculations, active-Flow
store, and CloudKit container.

## watchOS Presentation

`Platforms/watchOS` owns the Watch app entry point and its native
`NavigationStack` presentation. The root is a system
`VerticalPageTabViewStyle` pager with four full-screen pages:

- `タイマー` is the initial complete Flow player;
- `Flow` is a fullscreen stream without a timeline;
- `タスク` presents today's Tasks and Habits;
- `統計` presents today's completion and focus summary.

The pages are ordered vertically and use the system page indicator and Digital
Crown behavior. The timer page has no nested vertical scroll, so the page swipe
is not intercepted by its controls. Its compact layout keeps context and mode
selection above a two-column player: the timer ring on the left and transport
controls on the right. Off-screen Flow rendering is disabled.
The timer uses the shared `FlowPlayerTimeline` display schedule, active only for
its visible page. Flow and Statistics use `WatchFlowDashboardProjection`: data
revisions load immutable input through the shared projection actor, then minute/
logical-day deadlines reuse it. They no longer rebuild the full dashboard every
second. Scene/page visibility still owns rendering eligibility; physical Watch
power and interaction behavior require a separate device check.


The Watch target reuses `ActiveFlowStore`, SwiftData models, domain builders,
Task progress controls, and `FlowVisualState`. Mac and iOS share a retained Core
Animation compositor with native hosts. watchOS uses
a `Canvas` renderer because SwiftUI
`ShaderLibrary` and `colorEffect` are unavailable there; both renderers consume
the same palette, daily seed, growth, speed, and mode parameters. The Watch
Tasks page creates new records through a platform form composed of system
pickers and steppers; it inserts the same shared `Todo` model without adding a
second task-creation service or watch-only business rules.

### Optional Projects and Area lifecycle (1.4.0)

`Shared/Domain/Models/Project.swift` owns the additive Project entity.
`ProjectEditingService` validates names and fixed Area ownership and saves
completion/reopening without completing ordinary Tasks. Optional Project Habits
use `HabitDefinition` for owner-specific planning, lifecycle gaps, reconciliation
and statistics. Generated occurrences persist their stable owner key; delayed
CloudKit relationships cannot merge them with another owner. `TaskEditingService` validates
optional project assignments on all creation/editor paths. Existing Task/Flow
Area attribution stays canonical. `AreaLifecycleService` coordinates saved archive
and restore, including the bounded Habit pause interval and mutation-journal
rollback. `Shared/UI/Projects` supplies the small Project management/detail/editor
surfaces and optional picker; native clients provide their Task editor bodies.
Watch uses the picker and shared model, while widgets keep their existing snapshots.

Orchestrator, Mac and iOS agents agreed before implementation and reviewed each
other's final callers. A separate localization agent reviewed the 16 new keys in
all five locales. Intentional differences: Mac quick capture preserves the last
Area/Project, iOS resets both after success; Watch offers Task assignment rather
than full Project management. Verification evidence belongs in Release/CloudKit;
source agreement alone is not device or synchronization verification.

## Task reminder scheduling

`TaskReminderPlan` owns clock resolution and eligibility; `TaskTimingReconciler`
owns explicit timing conflict resolution. `TaskReminderScheduler` is an
app-lifetime object in Mac, iOS/iPadOS and Watch roots. It reads committed models
through a fresh context on save/import, foreground/start, clock/timezone changes,
and a one-shot refill after the nearest queued reminder while the process can run. The Mac Menu Bar initializes the
same owner; hiding a window does not tear down persistence observation.

`TaskReminderDelivery` serializes replacement/cancellation and only owns
`task.reminder.<UUID>` identifiers. Up to 60 nearest Task reminders are queued,
with at least four system slots reserved for Flow; other pending notifications
can reduce that capacity. A later refresh refills the queue. `TaskTimingDefaults` owns the new-clock default policy. The owning forms use its
shared modifier; `TaskReminderAuthorization` coalesces user-action permission
requests without retaining or mutating drafts and triggers immediate scheduling
after authorization. Startup and synchronization never request permission. Widgets remain snapshot consumers and
do not schedule notifications. Task reminders also use the [1.5.0 notification transport](NOTIFICATIONS.md);
local-only scheduling remains its fallback.


## Remote notification transport

The application-owned [notification runtime and Docker service](NOTIFICATIONS.md)
coordinate local safety requests and APNs delivery. Domain notification protocols
remain transport-independent. Mac/iOS lifecycle adapters register device tokens;
the separate notification service extension cancels matching safety requests.
No timer, user-record API or SwiftData store is added to either extension.


## Feature lifetime and data flow

A feature boundary is an owner inside the existing source tree, not a mandate
for another package or global coordinator. Domain projections take immutable
values; application actors own heavy reads/calculation; native feature state
owns selection, presentation results and cancellable requests. See
[Feature development](FEATURE_DEVELOPMENT.md) for a complete small-card template
and [Performance](PERFORMANCE.md) for the observed starting activity inventory.

```mermaid
flowchart TD
  Action["Native user action"] --> Command["Shared command and committed save"]
  Command --> Event["Relevant invalidation"]
  Event --> Request["Feature request / data actor"]
  Request --> Values["Immutable input and projection"]
  Values --> State["Current feature state"]
  State --> View["Native visible presentation"]
  View -->|"visibility / cancellation"| Request
  Deadline["Nearest semantic deadline"] --> Request
```

`PersistenceChangeScope` reads immutable saved entity identifiers only. A delayed
notification can outlive its posting context/container or cross executors, so
filters must not dereference its sender or managed objects. Missing identifier
detail conservatively invalidates rather than dropping a possible data change.

Only matching request identity/revision may publish a completion. Cancellation
stops unnecessary preparation and stale-result guards protect state even when an
underlying API cannot cancel immediately. A committed save is required before
export/connector consequences; broad persistence events do not authorize provider
traffic. Snapshots for widgets/Live Activities remain app-owned outputs.

| Component | Active lifetime | Hidden/inactive behavior | Recovery |
| --- | --- | --- | --- |
| Native feature state | Mounted feature; drafts may be retained | Cancel expensive presentation tasks | Reproject latest committed state on return |
| Pure projection | One immutable input/request identity | No subscription or scheduler of its own | Rebuild only for a relevant changed input |
| Data actor | Owned request/cache scope | No view-driven permanent loop | New request after relevant revision |
| Active Flow state | Application owner | Timer elapsed time remains date-based | Foreground/import/save reconciliation and semantic deadlines |
| Connector worker | Explicit relevant action through queue drain | No startup or background poll | Explicit refresh/retry; durable commands survive |
| Widget / Live Activity | System-owned snapshot lifecycle | No private database or timer engine | App publishes a new projection; system schedules display |

Native visibility gates layout/rendering and projection growth, not domain
correctness. In particular, the Mac menu-bar countdown is an independent visible
consumer even when the main window is minimized. iOS inactive scenes and Watch
inactive presentation follow their own system lifecycle. Do not make remote-stop
adoption or notification cancellation depend on the Flow screen being visible.

Architecture checks can enforce recognized imports, scoped source rules and
known regression signatures; they cannot prove arbitrary runtime cycles,
cancellation, leaks, concurrency safety or energy use. Pair them with
[Testing](TESTING.md), bounded client reviews and actual runtime evidence.
