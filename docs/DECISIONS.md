# Decisions

Historical rationale and accepted changes. Later entries supersede earlier
behavior; use the [documentation index](README.md) to find current specifications.
Repeated release checklists live in Git history, not in the current roadmap.

## D-001: Product Documentation Is Split By Responsibility

`docs/PRODUCT.md` defines the product overview, while the domain, data,
architecture, UX, localization, release, and roadmap documents own their
respective details. This decision log records accepted changes and explicitly
marks superseded behavior.

Reason: focused documents are easier to keep current and review than a second,
monolithic product specification that duplicates them.

## D-002: Area Types

Current visible Area types are:

- `いつでも` / Anytime / Обычное;
- `習慣` / Habit / Привычка;
- `できたら` / Optional / Если получится.

The persisted `AreaType` raw values remain `neutral`, `habit`, and `nice`.

Reason: the visible names describe when work belongs on the daily surface,
while stable internal identifiers preserve existing data.

## D-003: System Area

Tasks and Flow without a user-selected Area are assigned to the system Area
`その他` / Other / Другое. It keeps the stable `taskInbox` system role.

`その他` is hidden only from Area management to prevent editing. It may appear
in Task context and Statistics.

Reason: the app needs a stable Area relationship without forcing the user to
choose one every time.

## D-004: Empty Todo Title Is Valid

Todo title may be empty. The original Area placeholder was extended in 1.4.0:
use the assigned Project name first, then `(Area name)`.

Reason: generated Habit tasks should start as lightweight templates, and the same display rule remains available if automatic Flow Task creation is defined later.

## D-005: Backlog Lives Inside Tasks

There is no separate Inbox navigation item. Overdue normal Tasks appear in Today, while active normal Tasks with no date are available through a counted `日付なし` inspector in `タスク`. Habit instances are excluded because their dates are owned by Habit scheduling rules.

Reason: calendar planning should expose work that needs attention without adding another primary destination or mixing automatically generated Habit history into a manual backlog.

## D-006: FlowSession Owns The Per-Flow Memo

Each submitted Flow memo is stored in `FlowSession.result`. When the Flow is
linked to a Task, the same non-empty text is mirrored to `Todo.notes` for
Task-level continuity. Submitting without text never clears an existing Task
memo.

Reason: History must preserve what happened in each individual Flow, while the
linked Task still benefits from the latest useful working note.

## D-007: Block Display Uses Half-Block Credits

Exact focused seconds are preserved. Block display converts accumulated task focus into half-block credits:

- 12 minutes -> 0.5 Block;
- 24 minutes -> 1 Block;
- 25 minutes -> 1 Block.

Reason: short Flow sessions on the same task should combine into useful Block progress.

## D-008: Flow Does Not Auto-Switch

When planned focus time ends, the timer continues. Break starts only after user action and memo confirmation.

Reason: ThruFlow records actual work rhythm rather than forcing automatic Pomodoro transitions.

## D-009: Statistics Ranges

Status: superseded by D-025, D-030, and D-031. Retained only as historical
context for the original Statistics scope.

Statistics ranges are:

- current month;
- last 180 days;
- current calendar year.

Reason: these matched the original Statistics scope and kept GitHub-like statistics understandable.

## D-010: Weekly Habits Are Sequential

Status: automatic pending carry-forward superseded by the 2026-10-22 decision below.

A weekly-count Habit creates one pending Task at a time. Moving it does not create a duplicate, and a move is blocked when the remaining eligible days cannot satisfy the weekly target.

Reason: the daily surface stays focused while the weekly commitment remains achievable.

## D-011: Tasks Use A Calendar Kanban

The `タスク` screen combines `日`, `週`, and `月` ranges. Week replaces the overlapping 3-day/7-day concepts with one predictable seven-column board. Habit instances remain on the same calendar as normal Tasks and can be isolated with a filter instead of a separate navigation destination.

On macOS, a primary click on Task content in Tasks day/week/month, search and
backlog opens the same independent native editor as Flow dashboard Task content.
These surfaces use one context menu and its existing action eligibility. Progress
controls remain separate; drag, swipe and day-cell navigation keep their roles.
iOS preserves its idiomatic editor sheets and interactions.

Reason: users plan work by date and should not need to check separate screens for Tasks and Habits.

## D-012: Calendar Moves Preserve Habit Rules

Drag-and-drop in day, week, and month changes `scheduledDate` only for active normal Tasks and feasible weekly-count Habit Tasks. Completed Tasks and fixed-schedule Habit instances remain on their original date.

Reason: calendar planning must not silently invalidate historical completion or recurring commitments.

## D-013: Flow Is The Daily Dashboard

`Flow` is the first/default app section. Its wide dashboard gives roughly three quarters of the content to the animated stream and timeline, with a separate circular player panel on the right and today's Task/Habit/optional `できたら` sections plus compact Statistics below. It reuses the existing player behavior and derives all visual data from Todo and FlowSession records. A system Metal shader provides the broad, smooth visual layer without adding a persistence model or third-party rendering dependency; visual growth is capped at 6 Blocks and controlled by the testable `FlowVisualState` projection.

Reason: starting focused work and seeing its accumulated shape should be the primary app experience, while Tasks, History, Areas, and Statistics remain dedicated supporting surfaces.

## D-014: Day History Uses A Direct Record Timeline

The `日` History range directly renders every actual Flow and rest record for the selected app day as a chronological vertical timeline. Cards have a stable interactive size independent of recorded duration, and internal gaps of at least one hour are represented by a quiet, vertically spacious `記録なし` row. There is no `Elastic | 24時間` choice in this view. Selecting a record opens its canonical editor in a separate system sheet so the Day timeline remains stable. A right pane retains only the wide-layout date mini-calendar; record properties are not duplicated below it. Inside a Week series sheet, record editing remains an animated push transition with a leading Back control, and the sheet animates between the timeline, Flow editor, and compact rest editor sizes.

Reason: day history needs enough vertical and horizontal space to inspect short Flow records without duplicating editors or compressing the timeline into an unreadable calendar column.

`タスク` and `分野` reuse the two-column History workspace: aggregates on the left, mini-calendar and daily totals on the right. This keeps date navigation and visual hierarchy stable when switching modes.

macOS History and Tasks share one full-width date/range/navigation header above both
workspace columns. Its wide layout places the
range picker at the center and the date title with Previous/Today/Next on the right.
Compact widths reflow the same controls, keeping the date and its navigation together. Sidebars retain period selection and summaries,
without a second navigation header, and Day omits its duplicate date heading.
Global search retains its existing results presentation. This moves presentation
only: period calculation, History selection and native iOS navigation are unchanged.

Wide `週` keeps a week-selecting mini-calendar on the right; wide `月` replaces it with a twelve-month year picker. Week projects each connected Flow series as one composite block positioned by its exact outer interval. Selecting the block opens a vertical series timeline whose underlying Flow and rest records remain individually editable. A record editor is pushed inside the same sheet, and Back restores the series timeline. The projection does not merge persistence records or alter progress calculations.

## D-015: Dashboard Timeline Shows Flow Series

The Flow dashboard groups connected Flow and rest entries by `seriesID`. One series has one continuous light-gray base line beneath its Area-colored work and gray rest segments. A different series starts a separate line. History Calendar keeps every Flow and rest as an independent block.

Selecting empty calendar time opens the independent retrospective record window
and projects its unsaved interval in the calendar, as specified in D-026. Saving creates a completed FlowSession and FlowSegment with a new independent series, uses the normal progress calculation, and does not support manual rest creation.

Reason: the dashboard should communicate uninterrupted Flow rhythm without destroying the exact session and rest records required for editing and statistics.

## D-016: Dashboard Statistics Are A Derived Carousel

The fixed-height compact Dashboard Statistics card cycles between Flow-time distribution, a 7-day Flow trend with previous-day comparisons, and today's completion status. Distribution switches between Task and Area without changing persistence. `DashboardStatisticsBuilder` owns historical calculations so SwiftUI only renders derived values.

Reason: the first screen should answer where time went, how the recent rhythm changed, and what remains today without duplicating the full Statistics screen.

## D-017: Manual History Reuses Domain Records

Manual History entry creates a completed independent `FlowSession` and `FlowSegment`. A fixed linked Task receives measured progress but is never automatically completed. The Area aggregate action creates a new Task with that Area fixed and does not create Flow.

Reason: correction workflows must use the same accounting path as timer-created work while keeping Task completion an explicit or measurement-driven action.

## D-018: Measured Progress Is Read-Only

Only `チェック` indicators are directly interactive. `集中ブロック` and `分` indicators are read-only in Tasks, History, the dashboard, and the player because persisted Flow time owns their progress.

Measured Todo progress is reconciled from credited Flow history after every FlowSession/FlowSegment creation, edit, or deletion. The same idempotent reconciliation runs once at app launch to repair legacy drift. Relative progress deltas are not authoritative because deleting or reassigning old history must also recompute completion state.

Reason: one source of truth prevents UI taps from disagreeing with recorded focus history.

## D-019: Shared Core With Platform-Owned UI

Persisted models, domain rules, application state, shared services, and small
reusable controls live under `Shared`. The current navigation, windows,
menu-bar integration, feature views, and AppKit adapters live under
`Platforms/macOS`. The separate iOS layer depends on `Shared` without importing
macOS presentation code.

Reason: macOS behavior must remain stable while iOS receives a layout and scene
model appropriate to its platform. One shared product and persistence layer
prevents business-rule drift between the apps.

## D-020: Private CloudKit Over One Shared SwiftData Schema

Signed macOS and iOS application runs use the private CloudKit database in
`iCloud.com.shigorefu.thruflow`. Tests remain in-memory and local-only; developers
can use `THRUFLOW_DISABLE_CLOUDKIT=1` or `--local-store` when CloudKit is not
available. Relationships have explicit optional inverses and persisted scalar
properties have declaration defaults required by the synchronized schema.

Reason: one schema prevents device-specific data drift while retaining a
deterministic offline/test path and avoiding a second persistence stack.

## D-021: Narrow Native iPhone MVP

Status: superseded by D-022, D-031, and D-032. Retained as the first iPhone
scope decision.

The first iPhone target uses iOS 17.0 as its minimum deployment version and
uses Flow as its root and default screen. Bottom navigation from Flow opens
Tasks, History, and Areas, while Settings lives in the hamburger menu.
The timer and animated Flow stream share the first viewport; Tasks and compact
Statistics are horizontal dashboard pages. History provides native day, week,
and month browsing. Advanced Statistics and full calendar/history editing are
deferred to the next iPhone stage. The iPhone uses native compact navigation
rather than shrinking the macOS dashboard and calendar screens.

Reason: the core daily loop must be useful and stable on a phone before desktop
analysis and editing surfaces are redesigned for touch.

## D-022: Material iPhone Shell and Shared Flow Mode Selector

Status: navigation and Statistics scope are superseded by D-031 and D-032. The
shared mode-selector and touch-presentation decisions remain active.

The iPhone shell amends D-021 with four floating material navigation actions:
Flow, Tasks, History, and Statistics. Settings moves to the trailing More menu.
Area management remains reachable from that menu. The Flow stream appears
before the player, and both platforms use one shared segmented Sprint, Focus,
and Deep selector with a separate help presentation for work/rest duration and
usage guidance. The iPhone Statistics screen is a compact contribution summary;
advanced analysis remains deferred. The iPhone Task composer uses material
surfaces, shared quick-input parsing, autocomplete, and an explicit arbitrary
date picker. The iPhone selector presents Help as a system bottom sheet, while
macOS keeps a popover. Both platforms render the animated stream through the
same shared Metal surface and shader. The iPhone transport exposes destroy,
stop, break, subtract five minutes, Play/Pause, and add five minutes without changing the
established player-card dimensions. The five-minute controls operate during
focus and rest, including either paused phase, while subtraction preserves at
least one minute remaining. The shared timer ring animates between changed
progress proportions after seeking or changing focus mode. The Elastic dashboard
timeline keeps recorded time solid, shows the remaining plan translucently, and
animates its active endpoint and scale when that plan changes.

Reason: the primary touch targets must remain stable and legible on iPhone,
while mode meaning and task syntax should not drift between platforms.

## D-023: Live Activity Is A Projection Of ActiveFlowStore

The iPhone app owns one ActivityKit adapter behind the shared
`LiveActivityService` protocol. `ActiveFlowStore` publishes an immutable
`FlowLiveActivityContent` snapshot after every relevant timer or context
transition. Shared `FlowActivityAttributes`, formatting, and App Intents are
compiled into both the iOS app and its Widget Extension. The extension renders
Lock Screen and Dynamic Island surfaces but does not access SwiftData or run an
independent timer engine. Date-backed timer ranges let ActivityKit update time
and progress while the app is suspended. Expanded Dynamic Island actions for
subtracting five minutes, pause/resume, and adding five minutes resolve the app-owned store
through `AppDependencyManager`; they do not duplicate timer rules in the Widget
Extension. Lock Screen content remains read-only, and the activity URL returns
to the Flow tab.

Reason: system surfaces must remain synchronized with the canonical timer state.
Dynamic Island regions remain self-sizing: an unbounded `.infinity` frame inside
an expanded region produced a `NaN` layout origin and terminated Apple's
`WidgetRenderer_Activities` process on iOS 26.5. A static action registry is also
prohibited because it cannot bridge the application and extension processes.
The archived ActivityKit view tree must use system date-backed `Text` and
`ProgressView` implementations. A custom `DiscreteFormatStyle` in the running
clock caused WidgetRenderer to replace the whole activity with gray placeholder
redaction even though the extension compiled successfully. The system
`Text(timerInterval:countsDown:showsHours:)` keeps the clock numeric instead of
adaptively replacing short values with localized unit text such as `1分` or
`<1 min`. Countdown uses the planned timer range; overtime uses a count-up range
beginning at `plannedEndAt`. `ActiveFlowStore` publishes one boundary update
when an active app observes the sign change so the extension can switch ranges
and add the explicit overtime `+`; custom per-second formatting and per-second
ActivityKit updates are not allowed in the extension.
When the app is suspended, the archived countdown can reach zero without
switching the displayed range. With server delivery enabled, iPhone additionally
registers an independent ActivityKit boundary update for the first second of
overtime. The Lock Screen and Dynamic Island count up from the original planned
end. This update only changes presentation. Focus and rest continue under the
existing timer rules, including the adaptive focus extension decision. APNs
delivery can be delayed, and the foreground sign-change update remains available.
The dynamic timer text must remain flexible inside ActivityKit's compact,
expanded, and Lock Screen regions; `fixedSize()` is prohibited because it can
collapse the archived timer label at runtime.
The minimal Dynamic Island ring follows the in-app timer: focus fills toward
completion and rest drains toward zero. Its numeric label independently shows
remaining time. Expanded and Lock Screen progress uses the same direction.
Expanded Dynamic Island five-minute controls adjust either focus or rest through
the same `ActiveFlowStore` operations as the in-app player. Rest adjustments
preserve long-rest identity and never rewrite the canonical series continuation
window stored on the associated break record.

## D-024: Home Screen Timer Widget Is A Read-Only Snapshot

The Small and Medium `Flowタイマー` widgets reuse the existing multiplatform Widget Extension
but do not reuse ActivityKit rendering or create another timer controller. The
iOS Live Activity adapter and macOS Widget projection service write one Codable `FlowTimerWidgetSnapshot` to App
Group `group.com.shigorefu.thruflow` whenever the canonical
`FlowLiveActivityContent` changes, clears it when Flow ends, and requests a
targeted WidgetKit reload. The extension uses date-backed system timer and
progress views, and tapping the widget deep-links to Flow. Transport controls
remain in the app and Live Activity.

Reason: a Home Screen widget must stay glanceable and current while respecting
WidgetKit's update budget. Sharing an immutable cross-process snapshot preserves
one timer source of truth and avoids per-second timelines, SwiftData access, and
business-rule duplication in the extension.

## D-025: Product Widgets Use Application-Built Immutable Snapshots

The Widget Extension exposes three independent Home Screen/macOS desktop configurations:
`Flowタイマー`, `今日のタスク`, and `Flow Dots`. The timer remains a projection
of `FlowLiveActivityContent`. The iOS and macOS applications build Tasks with the
canonical Today filter and dashboard ordering, and builds Dots with the
canonical 180-day statistics heatmap. It serializes these immutable Codable
snapshots into the shared App Group and requests targeted WidgetKit reloads.
Tasks and Dots use separate observation scopes. Task completion does not rebuild
the Flow heatmap; a cancellable 350 ms debounce coalesces rapid changes before
publishing. Calendar/day-start changes, foreground entry, and a new day refresh
both projections.

The extension is presentation-only: it does not open SwiftData or CloudKit and
does not reproduce filtering, sorting, progress, color-mixing, or timer rules.
Small/Medium/Large Tasks and Small/Medium/Large Dots are different layouts over
the same snapshots, not separate data pipelines. Dots use exact family-sized
grids (`5 × 6`, `12 × 5`, `9 × 10`) with 30, 60, or 90 visible days, four
relative activity levels, and no placeholder cells.

Reason: WidgetKit has a constrained execution and refresh budget. Computing
product projections in the application preserves one source of truth, keeps the
extension deterministic, and prevents persistence or migration failures from
terminating the widget process.

## D-026: Retrospective Task Records Reuse Todo And Flow

History exposes one shared macOS/iOS `+` command for recording forgotten work.
It is a trailing toolbar action across History modes. macOS opens the shared
form in an independent native window in every History mode. Full Task create
and edit forms also use independent native windows, preserving their original
Area, Project and date seeds. The main workspace stays usable, and changing
History mode/date does not replace an open draft. Opening the same saved Task
again focuses its existing editor; separate new drafts remain independent.
Successful Save, Cancel and the native close control close only that editor;
Cancel/close never commit its draft.

While a Mac Calendar record window is open, its unsaved interval appears as a
shaded, noninteractive draft: a chronological card in Day, a time-positioned
block in Week, and highlighted intersecting dates in Month. Time edits update
that window's draft immediately; multiple windows retain independent drafts.
Closing, cancelling or successfully recording removes only that draft. These
in-memory decorations never enter history totals, progress, persistence or sync.
Task/Area mode record windows do not add this Calendar focus-interval decoration.

Requests are transient and stale restored window identifiers close without reopening an editor. Existing unrelated Area
and Project sheets retain their drafts and presentation.
iOS retains its system sheets. The Flow-style target picker separates Tasks,
Habits, and Areas. Mac Calendar opens those tabs in a popup from the selected
target button, retains an explicit No Task option, and reuses timer quick Task
creation for its add action. A Task saved by that quick composer remains saved
if the enclosing record form is later cancelled; no Flow is recorded until the
record form is saved. On Mac Calendar, eligible Tasks and Habits and quick
Task creation use the logical app day containing the record start, with the
configured calendar and day boundary (02:00 with a 04:00 boundary belongs to the
previous day). No Task returns the existing Other/first active Area fallback.
The form can select an existing Todo occurrence, create a new Task, materialize an eligible
missing historical Habit occurrence from its Area template, or
record Area-only Flow. Recording Check needs only a date, accepts optional time,
writes manual completion, and creates no Flow. Recording Block, Minute, or
Area-only work requires start/end time, creates the normal completed manual
FlowSession/FlowSegment pair, and relies on standard history reconciliation for
measured progress. Zero-Flow Todos remain absent from actual History summaries.

Reason: forgotten completion and forgotten focused work are different facts.
Reusing existing entities preserves that distinction and avoids a second
history model or fabricated focus time.

## D-027: Active Flow Runtime Synchronizes Through FlowSession

The active Flow timer is persisted in the same `FlowSession` record that owns
its history. `FlowSession` stores the complete reconstructable
`FlowTimerState`, including pause and break anchors, plus a monotonically
advanced runtime revision and mutation identifier. `ActiveFlowStore` remains
the only timer state machine; a shared coordinator only resolves the newest
active persisted session and adopts its absolute timestamp-based state.

macOS and iOS reconcile on launch, foreground entry, while their scene is
active, and when the running process receives a completed CloudKit import. A
command made on either platform updates the shared session, and the other
application adopts that revision without restarting elapsed time. Import-driven
reconciliation remains installed after foreground polling stops so remote timer
completion can cancel obsolete local notifications.
If concurrent offline starts produce multiple active sessions, the coordinator
selects one deterministically and marks the others interrupted. Local-only and
test stores use exactly the same reconciliation behavior without requiring
CloudKit.

CloudKit delivery is opportunistic. It can synchronize the active runtime and
restore it when the receiving app runs, but it cannot guarantee waking a fully
suspended iPhone or starting its Live Activity immediately. Guaranteed
background Dynamic Island updates require ActivityKit push tokens and an APNs
provider, which are a separate future transport and do not change this runtime
contract.

Reason: persisting the canonical runtime alongside its session avoids a second
timer entity, preserves offline operation, and gives macOS, iOS, and watchOS
one conflict and restoration model.

## D-028: Habit Pause Removes Expectations, Not History

A Habit Area can be paused for today, through an inclusive date, or until
the user resumes it. Pause periods are optional JSON-backed scalar data on the
Area and are interpreted by shared `HabitPauseService` and
`RequiredTodoPlanner` logic. They do not add a second schedule entity.

Paused days cannot generate or receive a Habit Todo. When a pause begins, only
uncompleted occurrences with zero measured progress and zero focused seconds
are soft-deleted. Completed occurrences, partial progress, and Flow history are
preserved. Because no planned Todo exists for a paused day, that day is excluded
from the completion denominator and cannot count as a failure; actual Flow
continues to count in focused-time statistics.

Reason: a deliberate break changes what the user intended to do, not what the
user already did. Keeping planning and actual history separate avoids false
failures without rewriting historical records.

## D-029: Version 1.x Does Not Require An APNs Backend

Status: the coupled connector/APNs deferral below is historical and partially
superseded by D-042. Local connectors now enter upcoming 1.3.0 independently;
the optional APNs backend remains deferred and the timer limitation still applies.

ThruFlow 1.x remains fully usable without an author-operated server. The
canonical active Flow continues to use absolute timestamps in SwiftData and
CloudKit even while an application is suspended. However, if iOS suspends the
application before the planned boundary, its Live Activity can remain visually
at `00:00` until the application next launches, enters the foreground, or
otherwise publishes new ActivityKit content. This is an accepted presentation
limitation of 1.x, not a loss or pause of canonical timer state.

The original decision deferred ActivityKit APNs and external connectors together
to 2.0; D-042 supersedes that coupling. The future APNs provider must remain
optional: local Flow recording and CloudKit synchronization stay the source of
truth and must continue working
without the provider, its credentials, AWS, or network access.

Reason: an open-source core release should not depend on the maintainer running
and funding a backend. APNs transport and OAuth/webhook Connectors introduce
operational cost, secret management, abuse protection, and privacy obligations
that belong to a separate product stage.

## D-030: macOS Statistics Is A Filtered Period Report

Statistics Area filters on macOS and iOS/iPadOS allow multiple selections.
Selected Areas are combined (OR); an empty selection means All, including
unassigned records. Search still intersects with the Area selection. The same
selection filters totals, comparisons, Trend, Dots, distributions, and calendar
indicators. CSV export starts with this selection and can change it independently.
The native menu marks selected Areas; on iOS it stays open while toggling.
All clears the set.


The standalone macOS Statistics workspace uses anchored Week, Month, and Year
periods plus an exact inclusive custom date range with summary, trend,
focused-time distribution, and Dots cards. The full-width header shared with Tasks and History centers the
period control above the report and persistent calendar. Its fourth segment,
`期間を指定`, opens the custom start/end popover, including when a custom range is already selected. Trend and Dots
own independent `Flow | タスク` display switches so comparison and contribution
views can be inspected without rebuilding the projection. Area filter and
text search apply before every aggregation, and CSV exports the combined visible
projection by default. A direct Share action opens export controls for combined,
Flow-only, or Task-only data, exact inclusive start/end dates, Area, and
text filter. Pie selection is presentation-only: the chosen sector remains
bright while other sectors are dimmed. Selecting a sector or legend row replaces
the legend with a named detail panel: logical-day minute bars for Tasks, Task
minute bars for Areas. Details use the same period, search, and Area filters;
grouped remainder details include every hidden category. Clearing restores the legend.
The toolbar Area filter shares the navigation Area symbol. Month trends
use seven-day totals rather than one noisy point per day and render current and
previous values as separate line series. Month can place Pie and Dots in one row;
its Dots columns fill their card, while Week and Year keep full-width Dots.
Custom Dots use a compact chronological grid with no weekday labels, calendar
padding, or legend for every range length; preset Month retains the regular calendar-cell size, and every
selectable real cell opens a daily summary on click/tap, including Year Dots.
The summary provides an explicit History action; macOS uses a popover and iOS
a sheet. Hover on macOS only highlights the cell. Current ranges stop at today: future calendar
dates, export/custom dates, Trend/Dots buckets, and forward navigation are
disabled or clipped. Preset Month Dots completes its boundary weeks with
crossed-out, non-interactive cells for dates outside the selected month. Preset calendar anchors retain their selected week, month, or
year even with a non-midnight Flow-day boundary; recorded activity retains
logical-day grouping. Custom endpoints and export endpoints likewise remain
calendar dates; only recorded timestamps are assigned to logical days. Cached
projections are scoped to the calendar and day-start setting. The
Year calendar lists the current year first and does not offer future years.
Flow switching is resolved per segment; the model does not add a Project
entity. The compact iPhone and widget contribution ranges from D-009 remain
unchanged until explicitly superseded.

Custom Statistics Dots ranges render only dates inside the inclusive selection.
There are no outside-range alignment slots or weekday headers. Dates without activity inside the range remain
visible. This applies to custom ranges of every length
on macOS and iOS/iPadOS; preset Week/Month/Year grids remain complete.

Reason: desktop space supports comparison and investigation while one shared,
segment-aware projection keeps cards, search, and export numerically
consistent. Task titles already provide the lightweight grouping needed for
work such as repeated sessions on one book.

## D-031: iPhone Statistics Reuses The Complete Period Report

The standalone iPhone Statistics screen now consumes the same
`StatisticsPeriodSnapshot` as macOS and supersedes only the compact-Statistics
limits in D-021, D-022, and D-030. It exposes anchored Week, Month, Year, and
exact custom periods; Summary, Trend, focused-time distribution, and Dots;
independent Trend/Dots Flow/Task modes; Area and text filters; interactive
Pie isolation; and combined, Flow-only, or Task-only CSV export. The shared
actor, period builder, export serializer, comparison interval, and bounded
four-projection cache remain the numeric source of truth.

iPhone owns a touch-native renderer rather than compiling the macOS view: one
vertical card scroll, graphical period and two-date custom-range sheets, a
native export sheet and ShareLink, a compact full-width Canvas for Year Dots,
and a daily detail sheet that can open History. Year Dots also support selecting a real day and exposing it through accessibility. Search begins as a toolbar magnifier and expands on demand;
Search stays trailing while context actions occupy the leading side: Tasks and
Areas use `その他`, History uses its report mode, and Statistics groups
Share with the Area filter. Creation actions remain trailing. The shared
principal title stays centered. All iPhone navigation destinations use this centered inline title
contract. The widget Dots projection
remains separate and compact.

Reason: analysis should give the same answer on Mac and iPhone, while platform
navigation, density, pointer behavior, and sharing must continue to follow the
system conventions of each device.

## D-032: iPad Uses The Universal Adaptive iOS Target

The iOS 18+ shell is refined by the 2026-10-23 Duo adaptation below; iOS 17
retains this original split/tab implementation.

`ThruFlow iOS` supports both iPhone and iPad rather than shipping a second app
bundle. Compact widths retain the system tab bar; regular widths switch to a
Mac-like `NavigationSplitView` with a persistent sidebar and wide feature
detail. The iPad presentation reuses the iOS-owned feature renderers and shared
application/domain state instead of compiling AppKit-owned macOS views or
forking SwiftData and CloudKit configuration. Narrow Split View and Stage
Manager windows return to the compact shell, and iPad enables all portrait and
landscape orientations.

Reason: one universal bundle preserves installation identity, CloudKit data,
deep links, and release versioning while allowing each available width to use
space appropriately.

## D-033: Guided Onboarding Teaches The Real Loop Safely

Version 1.0.0 replaces the passive seven-card introduction with one shared
ten-step journey on macOS, iPhone, and iPad: Welcome, Area, Task, Flow overview,
timer guidance, a transient Flow demo, History, Statistics, workflow summary,
and a final data/core-features card.
Guidance stays independent of target geometry and presents the real Area editor
and Task composer through platform-native surfaces.

An empty first installation may offer localized Work and report drafts. Opening
a draft writes nothing; only the user's normal Save or Submit action creates the
Area or Task. Those confirmed records are real user data and follow the standard
SwiftData and private CloudKit path. The Flow preview reuses the complete
production player appearance in a scripted, non-interactive sequence: Task
selection, visual Play, accelerated Short focus from `12:00` to `00:00`, visual
break action, and the demonstrated regular-break state at `03:00`. The demo
transition omits the note panel; the real player keeps focus running and starts
the break only after the user confirms that note. Demo controls, timer, phase,
and progress are presentation state only. They create no session, segment,
break, Task completion, focused progress, History, Statistics, Live Activity,
notification, or CloudKit record.

If user content already exists, first-run onboarding is a read-only tour.
Settings replay is always read-only, dismisses Settings before it begins, and
restarts from Welcome without clearing or modifying data. Every card has an
icon-only Close control. Dedicated preview schemes use an in-memory store, and watchOS does not
repeat onboarding because it is a companion surface.

On signed CloudKit runs, an initially empty query snapshot is not accepted as
final immediately. Onboarding waits for the first successful import event or a
bounded four-second grace period, then inspects again. It performs the same fresh
inspection before accepting an onboarding Area or Task save. Late imported
content switches the remaining journey to read-only without silently discarding
an editor draft.

Reason: performing one real, user-confirmed Area and Task action teaches the
product loop more clearly than a passive screen description, while a transient
Flow preview and read-only replay protect History, Statistics, and existing
CloudKit data from fabricated examples.

## D-034: Support Is Voluntary And Never Interrupts Work

The app does not send promotional notifications. StoreKit's review prompt may
be requested only at a natural post-Flow moment after seven days and either
five active Flow days or ten completed Flows, at most once per app version.
Settings owns a permanent website support link, App Store rating action, and a
secondary source-code link to the public GitHub repository. The first App Store
release exposes no in-app purchases; the dormant StoreKit tip implementation may
be reconsidered in a later release. Tasks, the Flow focus timer, History, and
Statistics are free and ad-free and require no payment. This decision makes no
pricing promise for possible future optional integrations or services.

Reason: support should remain visible to people who seek it without turning a
focus tool into an advertising surface, gating its core loop, or pressuring a
new user, while leaving future optional services to be evaluated separately
against their actual costs.

## D-035: Settings Owns Complete App-Data Reset

macOS exposes the native Settings scene through a gear at the bottom of its
sidebar. macOS, iPhone, and iPad Settings can delete every `Area`, `Todo`,
`FlowSession`, `FlowSegment`, and `FlowBreak` after an irreversible
confirmation. The operation is unavailable while a restorable Flow runtime is
active and runs as one model-actor transaction. Private CloudKit propagates the
deletions to the user's other devices. Local appearance, language, calendar,
and time preferences remain. After success, the timer selection is reset and
the first-run onboarding journey begins again.

Reason: users need one clear release-grade way to start over without leaving
related Tasks, Areas, notes, history, or computed progress behind, while keeping
device preferences that are not part of their productivity data.

## D-036: Feedback Uses The Website Support Form

macOS, iPhone, and iPad Settings use one compact support section rather than a
separate feedback screen. Its primary contact action opens the public website
support form, followed by the explicit App Store rating action and a secondary
`ソースコード` link to the public GitHub repository. TestFlight testers may
additionally use TestFlight's native feedback tools. The app does not add an
analytics SDK, expose GitHub Issues as the normal-user feedback path, or depend
on an undocumented TestFlight deep link. It may also request a system review at
an appropriate post-Flow moment under the review policy.

Reason: ordinary users need a clear, non-technical contact path, while the
open-source repository remains discoverable without dominating Settings.

## D-037: The Flow Stream Acknowledges The Rest Lifecycle

The shared Flow stream runs its existing idle and active phase-speed curves 25
percent faster without changing the 30/60 FPS cadence. A restrained idle-only
inner current makes the low end of that curve readable without applying another
speed multiplier. Every valid `休憩`
selection publishes one sequenced, non-persisted request cue and produces a
short reverse release wave. This acknowledges the tap but does not represent a
started rest. Only the actual `beginBreak` transition publishes the start cue;
user-facing controls reach that transition after memo confirmation. A regular rest
uses a soft exhale; a confirmed `長休憩` uses a stronger four-second fan and
bloom followed by a calm breathing spread. The canonical timer remains the
source of the ongoing regular/long-rest style, including after restoration. On
watchOS, where the stream is on another page, the rest control also bounces and
provides light sensory feedback immediately. Reduce Motion suppresses transient
stream movement without hiding the rest state.

Reason: the stream should feel directly connected to the player's controls and
reward the four-Block milestone, while memo cancellation, timer history,
CloudKit synchronization, and render performance retain their existing
semantics.

## D-038: Persistence Failures Are Explicit And Local Work Remains Available

User-data fetches and saves propagate errors to the application boundary rather
than using `try?` or treating a failed fetch as an empty database. Failed saves
roll back pending context changes, emit structured diagnostics, and show one
shared recovery alert. Background repair logs failures without interrupting the
current task. CloudKit account and import/export events are surfaced separately
in Settings because a successful local save does not guarantee that its remote
export has completed. CloudKit availability never gates local SwiftData work.

Lossy widget snapshots, optional encoded preferences, and cancellation-only
delays may deliberately discard errors because they are reconstructable and do
not represent persistence success.

Reason: silent persistence failure can produce incorrect history and progress,
while treating CloudKit as a prerequisite would make an offline-first focus
tool unreliable.

## D-039: History Preserves Individual Habit Task Occurrences

Task History groups and identifies rows by Todo identity, including Habit
occurrences that share one Area. A Flow remains linked to its exact Todo.
Editing a History title renames that linked Todo, and toggling Check changes
only that Todo's completion state. Another day's Habit occurrence remains a
separate row with its own title and status. No Flow title or completion
override is added to the persistence schema.

Reason: `筋トレ B` on Monday and `筋トレ C` on Wednesday are separate Tasks,
not interchangeable representatives of one Habit Area.

## D-040: Task Title Suggestions Copy Text, Not Todo Identity

The Task composers on macOS, iPhone, and iPad suggest matching non-deleted Todo
titles from local history. Prefix matches precede substring matches; frequency,
then recency, resolves ranking within each group. Suggestions are deduplicated
by case-, width-, and diacritic-insensitive title and limited to five. Selecting
one creates no relationship to the historical Todo and copies no status,
progress, Area, measurement, or date. In the macOS Flow timer's existing inline
rename field, the same history source supplies up to three suggestions. The
iPhone Task editor presents its suggestions above the edit form rather than
inside the form. In either editing surface, a selection renames only the current
Todo rather than switching Flow context. The Flow memo offers up to three
suggestions from the same history, excluding the Todo being edited. Selecting
a suggestion changes the draft title only; the existing memo submission remains
the sole commit point.

Reason: recurring work should be quick to type without reviving a completed
Todo or recreating the cross-day identity confusion fixed for Habit history.

## D-041: Area Is The Code Name While Direction Remains The Persistence Name

Version 1.2.0 uses `Area` / `area` for source files, application and domain
types, variables, UI helpers, widgets, tests, and CSV columns. The persistence
boundary is intentionally narrower: the SwiftData `@Model` runtime class
remains `Direction`, and the stored Todo, FlowSession, and FlowSegment
relationships remain `direction`. `Area` is a code-facing alias of that same
model, not a second entity. Existing raw values and legacy preference keys also
remain unchanged. Codable Widget and Live Activity properties use Area names in
Swift while retaining their existing `direction…` wire keys.

A schema contract test requires the `Direction` entity and `direction`
relationships and rejects an `Area` entity or persisted `area` field.

Reason: Production CloudKit entity and field names are forward-only. Keeping
their existing identities avoids data migration, duplicate records, and sync
risk while making current product terminology consistent for users and
developers.

## D-042: Upcoming 1.3.0 Connectors Read Directly From The Device

Apple Reminders and Todoist are the first optional connectors on macOS,
iPhone, and iPad. This starts upcoming 1.3.0 development without an APNs backend.
Reminders uses system EventKit permission. Todoist uses native browser OAuth,
`data:read_write`, PKCE, and a public HTTPS client metadata document; only
static OAuth/associated-domain files are added to the existing website.
There is no ThruFlow signup, embedded client secret, or required server process.
This supersedes only D-029's coupled connector/APNs deferral.

Access and refresh tokens stay in the current device's Keychain. Connection
account metadata, selected source IDs, Area mapping, and last-success details
stay in local UserDefaults. Imported Task data and non-secret external identity
follow the existing local SwiftData/private CloudKit path. Local Flow recording
continues to work without a connector, credentials, network, or iCloud service.

The first import creates unfinished Check Tasks in a non-Habit Area, copies
initial notes, maps source due dates to `deadline`, and leaves local planning
unscheduled. Title and deadline remain source-owned. Check completion and
reopening synchronize both ways, with pending local actions taking priority.
Memo, measurement, measured progress, Area, scheduled date, and exact Flow
relationships remain local. Remote deletion is never inferred or sent upstream.
Recurring source items with one external ID do not create new local occurrences.

Completion writeback was added after the initial read-only implementation.
Stable command UUIDs, a durable non-secret JSON outbox, acknowledgement-aware
deduplication, and scene-scoped retry protect queued user actions. Minute/Block
completion stays timer-owned. See CONNECTORS.md for conflict, recurrence,
credential-upgrade and device-verification limits.
Missing remote items and disconnection retain the local Task and history.

One optional JSON scalar on Todo identifies provider + account + external task;
source/list ID is movable metadata. Concurrent imports converge on one existing
Todo, reconnect history, and soft-delete redundant records. A separate marker
distinguishes those merge tombstones from user deletion. Existing external links
exclude a Task from generated-Habit deduplication, planning and pause removal,
even after the user changes its Area. No new SwiftData entity is introduced.

`コネクタ` is immediately above Settings in the macOS sidebar footer, iPhone
Flow More menu, and iPad sidebar footer. The platform shells present native
forms for connection, source selection, destination, refresh, and disconnect.
Todoist Tasks offer an original-task link; Reminders has no supported public
link to one reminder. Watch consumes synchronized Tasks without connection UI.

Reason: selected external Tasks can participate in the established local focus
loop without adding a service dependency or transferring authority over the
user's recorded work. Provider identity limitations, native consent/signing,
static-site delivery, migration, and real-device verification remain explicit
release gates in `docs/CONNECTORS.md`. This decision introduces no pricing and
preserves the free, ad-free core commitment in D-034.

## D-043: Playback Refreshes The Dashboard Without A Navigation Delay

The initial uncached dashboard load may yield for navigation. Once visible,
playback phase changes refresh its projection immediately, and subsequent
cache refreshes do not add a presentation delay. Elastic time labels and the
rail use one animation scope, respecting Reduce Motion. This prevents the
planned end from moving ahead of the displayed records after Play or resume.

## D-044: Optional Planned End On The Dashboard Timeline

Settings on macOS and iOS/iPadOS offers a local, persisted
`showsTimelinePlannedEnd` preference, enabled by default. Disabling it removes
the translucent future interval and its contribution to the Elastic range
for focus, restoring elapsed-time-only rendering. Rest always shows only elapsed
time, irrespective of this preference, without a projected end. It does not change
the timer, stored history, or CloudKit data.

## D-045: Reconcile Weekly Measured Progress Before Rollover

Habit materialization resolves weekly Minute/Block Todo progress from available
Flow history before testing pending status. History and derived status may
arrive in a different order; a completed occurrence must retain its date and
the next occurrence must have a new identity and zero progress. Reconciliation
is idempotent for unchanged Todo values. macOS move menus use the same
validation as drag and drop and do not offer moving completed Tasks. Existing
user-edited dates are not retrospectively inferred or rewritten.

## UI Parity: Statistics Details and Quick Creation (1.3.0)

Selecting a Dots day opens its summary before History on both platforms,
including Year. Shared quick-input options own priority/date/measurement labels,
icons, and prefix filtering. Flow quick creation offers a date control on both
platforms and persists its selected value, including dates entered as tokens.

## D-046: Toggl Track Exports Completed Focus From Its Recording Device

Superseded for 1.5.1 by the 2026-12-01 decision to retire Toggl Track.

Toggl Track is outgoing-only time export, configured by API token and Area/project
mapping. Each completed focus segment exports actual focused seconds without
rest or paused time. Export starts with new device-owned Flows after activation;
there is no automatic history backfill or remote timer control. Optional persisted
recording ownership and a device-only identity prevent concurrent device exporters.
A durable local outbox records dispatch uncertainty before POST and remote IDs
after success. Uncertain requests are reconciled by a unique remote match; absence
never implies permission to blindly retry. The user can explicitly allow retry
only after checking Toggl. Local edits after capture and remote deletion remain
out of scope. This adds no backend or changes to existing task connector ownership.

## D-047: Daily Month Trends and Explicit Smoothing

Month statistics use one point per calendar day, replacing seven-day totals.
Week stays daily and Year monthly. Keep the complete selected axis, omit future
current observations, and label a separate trailing mean `7日平均` / `3か月平均`
(using available selected-period buckets at the leading edge). Missing
previous-period dates are absent, not fabricated zeros. Native hover/tap reveals
the date, focused minutes, and completed Tasks. This supersedes the earlier
seven-day Month chart aggregation; Dots and distribution are unchanged.

## D-048: Consolidate Current Work Into 1.3.0 (11)

The maintainer moved the connector work previously planned for 2.0 into 1.3.0,
alongside Flow, task-entry, and Statistics improvements. Every Xcode target and
configuration uses version 1.3.0 and build 11. Merge the consolidated work into
main and delete the merged 1.3.0 and codex/connectors branches. This changes
release scope and source metadata, not the historical publication status of
1.2.0 or the outstanding physical-device/CloudKit release gates.

### 2026-09-16 — Preserve independent Tasks in Habit Areas

Manual Task creation must not turn into a Habit because of the selected Area.
Use an optional persisted occurrence flag; explicit independent Tasks are excluded
from Habit generation, deduplication, pauses, and schedule reconciliation. Legacy
records retain their existing classification without a destructive backfill.

### 2026-09-19 — Cumulative Flow distribution bars (1.3.1)

The bar width and cumulative placement rule below is superseded by
[the 2026-11-24 compact statistics decision](#2026-11-24--compact-flow-statistics-readability-150).
The unchanged donut proportions, duration labels and recorded data remain valid.

On macOS and iOS, compact Flow Statistics bars stack from right to left across
rows sorted by focused duration. Width remains each Task/Area's share of the
entire daily focus total, including entries beyond the four visible rows.
The offset is the sum of preceding rows, not the time of day. The donut,
duration labels, and recorded data are unchanged.

### 2026-09-19 — Connector Area mapping tables (1.3.1)

Connected Reminders and Todoist forms map sources per destination Area instead
of importing every selected source into one Area. One source has one destination;
an Area can receive multiple sources. Existing destination eligibility and local
Task ownership remain unchanged. Legacy local settings resolve to equivalent
mappings. macOS and iOS share native labeled mapping rows with Toggl, whose
project mapping remains outgoing-only. Saving an empty import mapping disables
imports without deleting existing Tasks.

### 2026-09-19 — Explain Toggl credential access before setup (1.3.1)

Each visit to Toggl settings begins with a native API-token/Keychain explanation
on macOS and iOS. Only Continue creates the setup content and allows its saved
credential read; Cancel returns to the provider list. The macOS explanation
prepares users for the possible system access/password prompt. This adds no
permission override and preserves noninteractive automatic synchronization.

### 2026-09-25 — Segmented focus timer colors (1.4.0)

The focus timer ring uses existing FlowSegment focused-second ranges and Area
colors on macOS, iOS/iPadOS, and watchOS. Earlier recorded context keeps its
color when another Task is selected. Pause, restoration, and duration changes
use the same persisted ranges, excluding paused wall time. The existing
sub-minute transfer rule is unchanged. No persisted model or CloudKit schema
change is needed; widget and Live Activity snapshot formats are unchanged.


### 2026-09-28 — Earned rest and actual recovery (1.4.0)

Replace counting created long-break records with a chronological projection of
actual focus and rest. Sprint retains 3 minutes; one, two, and three uninterrupted
Blocks earn 5, 10, and 15 minutes. Skipped ordinary rest carries focus forward;
partial ordinary rest pays the short-rest balance. At four accumulated Blocks
since the last fully paid long rest, recommend 20 minutes; at five recommend 25,
and at six or more cap at 30. Earlier short rests do not pay the long-rest
balance. Partial long rest does, including when the user resumes before its
timer finishes. Reset the cycle only when actual long rest pays the target.
Keep existing Block rounding and series continuation at 1.5 times the initial
rest recommendation; manual timer adjustments do not change earned rest.
Use existing FlowSession/FlowBreak records and explicit runtime long-rest
identity, including remaining balances below 20 minutes. No schema change.


### 2026-10-06 — Area selection creates an unnamed Flow Task

Supersedes the no-implicit-Task rule for explicit Area selection in the timer
picker only. Create an unnamed Check Todo scheduled for the current app day,
with `habitOccurrence = false`, and select it through the existing context
switch path. It is visible in Tasks and reuses existing placeholder display and
Mac double-click title editing; iPhone/iPad double-tap opens Task editing.
Default configuration, opening the picker, and historical Area-only Flow remain
unchanged. The Flow completion/rest form saves Task name above the result memo;
existing titles are prefilled, empty names remain valid, cancel discards drafts,
and empty memo submission preserves existing Task notes. Saving Flow does not
automatically mark a Check Task completed. All platforms use the same creation
and save operations. Existing persisted fields suffice; no schema migration.


### 2026-10-14 — Retire preplanned Habit occurrences on Area archival

Archival must retire unstarted generated occurrences from the Area's logical
archive day onward, not merely prevent new generation. Preserve completed or
started Tasks, Flow links, earlier dates, manual Tasks and connector imports.
Repeat the idempotent repair during Habit materialization to handle existing
and late-arriving records. Every Area archive UI saves the archive and cleanup
together; a failed save keeps editors open. No persisted schema change.

### 2026-10-16 — Simplified and Traditional Chinese localization (1.4.0)

Support `zh-Hans` and `zh-Hant` independently across the shared app and
InfoPlist catalogs. Keep full locale identifiers in the Mac/iOS language picker
and persisted language preference. Japanese remains the default and fallback;
app and provider brand names, persisted models, user content, and universal
English quick-input aliases stay unchanged. Both Chinese catalogs, format
placeholders, selected product terms, and built app resources are covered by tests.

Chinese language selection also shows a quiet caption explaining that the
translation uses AI and may contain inaccuracies, with a link to support for
reporting issues. Both Mac and iPhone/iPad use the same notice.


### 2026-10-16 — Shared Task and Area editing commands (1.4.0)

All native Task editors and manual quick-capture forms use
`TaskEditingService`; Mac and iOS Area editors use `AreaEditingService`.
Shared code owns normalization, validation, generated Habit field protection,
Other Area fallback, ordering, persistence and rollback. Existing unnamed and
undated Tasks stay valid; a current archived Area survives editing. A manual
Task in a Habit Area remains independent. An untouched empty composer remains
a no-op, while explicit metadata permits unnamed creation.

Area drafts share type/schedule normalization and reject a weekday Habit with
no selected days. Habit schedule reconciliation is saved atomically with the
Area update and preserves started Tasks and history. Native callers dismiss,
clear input and invoke success callbacks only after a successful save.

Platform presentation remains native: Mac shows validation errors on Save and
retains quick-capture presets; iOS validates live and resets presets after
success. iOS preserves live progress/deadline values because its editor does
not expose those fields. Mac edits those fields explicitly. No persisted model,
CloudKit schema, widget snapshot, or runtime dependency changes are required.

The orchestrator and both client agents agreed on the command contract before
implementation and exchanged counterpart reviews. Remaining token reducers,
bulk Task operations and other extraction candidates are tracked in Architecture.

Verification for this extraction: macOS and iOS agents both agreed after mutual
final review, including Watch creation, with no unresolved source objections.
The full macOS suite passed 473 tests across 46 suites (14 editor-service
regressions); final macOS and iOS/embedded Watch Release builds passed without
compiler warnings. Eight platform-review tooling tests also passed.
An isolated Mac app verified weekday validation, manual unnamed creation in a
Habit Area, and saving a Task without a date. Interactive iPhone/iPad and Watch
checks remain unverified; builds and shared tests do not establish UI parity.


### 2026-10-16 — Toggl export feedback and release scope 1.4.0

The maintainer confirmed outgoing ThruFlow-to-Toggl delivery only. Preserve
recording-device ownership, activation cutoff, immutable exported payloads and
uncertain-delivery safeguards. A connected account must not imply export is on.
Use the same setup state and synchronization result on Mac and iOS; explicit
setup can authorize the recording identity, while automatic sync remains
noninteractive. Missing identity must produce an actionable error. No new
persisted fields or CloudKit schema changes are needed.

Rename the unreleased 1.3.2 branch and scope to 1.4.0, retaining every existing
change. Shipping metadata stays at 1.3.1 (12) until release preparation.


### 2026-10-16 — Restore editor-owned changes before SwiftData rollback

PR #26 exposed two retained-model rollback failures on the macOS 26 CI runner:
persisted records reverted, but a Task title and a reconciled Habit tombstone
remained changed in objects held by the UI. The local macOS 27 suite did not
reproduce this difference. Both native clients now share an editor mutation
journal, following the existing connector import recovery pattern.

The journal restores fields touched by Task editing, Area editing and Habit
schedule reconciliation, including connector completion metadata. It removes
new records created during the failed operation and rolls back the context only
when no edits were already pending. Pre-existing pending edits and insertions
remain available. Native forms still keep their drafts and report save errors.
No persisted fields or CloudKit schema are changed.

macOS and iOS agents explicitly agreed on this contract and reviewed each
other's implementation/tests. The original failing assertions remain, with
additional retained-field, relationship, pending-edit and insertion coverage.


### 2026-10-16 — Prepare 1.4.0 (13)

Release preparation advances all target version/build settings from 1.3.1 (12)
to 1.4.0 (13). The earlier decision to retain shipping metadata until preparation
is now fulfilled. Historical releases and incident version numbers remain intact.
No tag, GitHub release, App Store upload or publication is implied by this bump.

### 2026-10-16 — Optional Projects and reversible Area archival (1.4.0)

The maintainer approved Area → optional Project → Task, with Projects managed
inside Area and direct Tasks retained. A Project has a fixed Area, name, memo,
and explicit complete/reopen state. It does not change Task completion, timer
behavior, historical attribution or connector mappings. New assignments require
an active Project and parent Area; existing assignments survive editing.
Generated Habit instances remain Area-owned. Additive optional relationships
preserve existing stores and require the live CloudKit schema gate.

Archived Area restoration was absent from both clients. Add one shared saved
lifecycle command and native restore actions. Preserve identity/history and
retired Task tombstones. Habit restoration records the inactive logical-day
interval using the existing pause field, preserving independent manual pauses.

### 2026-10-18 — Optional Task time and opt-in reminders (1.4.0)

Accepted after the maintainer clarified that "mention" means a Task reminder.
Task time uses strict `HH:mm` quick input, separately from focused duration and
calendar-day assignment. Notification opt-in is explicit; no startup/sync prompt,
past-time catch-up, implicit tomorrow shift, or time-based list reordering.
The shared plan uses civil date/time without applying the Flow day boundary.

Orchestrator, macOS and iOS/Watch agents agreed before implementation and reviewed
each other's callers. The additional field-specific timing timestamp was agreed
to preserve both configured times and explicit clears during duplicate merges;
general `updatedAt` is unsuitable because progress also changes it. Native
capture resets remain intentionally different. Localization review covers six
new keys and two reused labels in all five locales. Source agreement does not
claim physical-device notification delivery or cross-device runtime validation.

Final review: macOS and iOS/Watch agents both reported **agreed**, exchanged
findings and raised no unresolved objections. The localization agent also
reported **agreed**. Executed checks and remaining device gates are recorded in
[Release](RELEASE.md); live schema deployment/readback is in [CloudKit](CLOUDKIT.md#task-times-and-reminders--2026-10-18).


### 2026-10-19 — Time dropdowns and visible Project hierarchy (1.4.0)

Supersedes the 2026-10-18 opt-in default and strict two-digit-hour input: the
hint is `9:00`, input accepts `H:mm` and `HH:mm`, and a new clock defaults the
reminder preference on. Existing timed Tasks retain their preference. OS
permission remains local and user-action driven; denial preserves the preference,
and authorization completion never mutates a draft. The time control is a
native dropdown/popover instead of an inline removable chip.

Area lists display indented Project children, with parent-only reordering and
archive actions. Flow completion/rest places an optional same-Area Project picker
between Task name and memo for currently unassigned non-generated Tasks. Existing
assignments win over stale drafts. Shared validation precedes metadata mutation;
no new entity/field, timer accounting or historical attribution is introduced.
The orchestrator, Mac and iOS/Watch reviewers agreed on these rules before edits.

Verification for the 2026-10-19 time/Project UI refinement:
- Orchestrator, macOS and iOS reviewers agreed on the shared time-default,
  Project selection and failed-save restoration contract. Both client reviewers
  approved the final source after stale-selection and retained-session fixes.
- Independent localization review agreed on affected copy in all five locales;
  Project completion uses a context-specific status key.
- All 526 macOS unit tests in 50 suites passed. The restoration regression tests
  the mutation journal directly, not an injected end-to-end storage failure.
- Unsigned Release builds passed for macOS and iOS (including Watch), with no
  compiler warnings. Platform review report and whitespace checks passed.
- An isolated demo Mac app visually confirmed the Area/Project hierarchy and
  the time popover; entering `9:00` selected that time with reminder enabled.
- iPhone/iPad/Watch visual layouts, completion-form visual layout, signed
  notification authorization/delivery and cross-device exchange remain unverified.
  Native differences: iOS temporarily hides children in parent reorder mode;
  Watch exposes the shared completion picker without an Area management tree.
- This refinement adds no persisted fields or record types and requires no new
  schema deployment. Earlier schema verification is recorded in CLOUDKIT.md.


### 2026-10-22 — Project context in the Pomodoro player (1.4.0)

The Flow player and context picker display `Area/Project`. An unnamed Task
uses its assigned Project name as the primary title and inline-edit placeholder;
existing completed memberships are still displayed. A blank/missing Project
keeps the previous Area fallback. Named Tasks keep their own title. This is a
Shared display projection, not a persisted rename. Mac Menu Bar, iOS, Watch
and active timer widget/Live Activity labels use the same policy; global Tasks,
history and task widgets retain their existing display rules. Snapshot fields
and persisted model/schema contracts remain unchanged. Mac and iOS/Watch agents
explicitly agreed before implementation; localization review approved joining
user-authored names with a slash across all five supported locales.

Final review: macOS, iOS/Watch and localization reviewers reported **agreed**;
the Watch blank-Project caption guard was aligned with the shared fallback.
95 focused Flow, timer-widget snapshot and localization tests passed. Unsigned
Release builds passed for macOS and iOS with embedded Watch. An isolated Mac demo
visually confirmed an unnamed Task rendering `AWS` above `テスト・読書/AWS`, plus
the matching context-picker row. Temporary QA processes were closed. Physical
iPhone/Watch layouts, VoiceOver and signed Live Activity runtime remain unverified.
No CloudKit schema change or release was performed for this display-only change.


### 2026-10-22 — Project-aware Tasks, direct creation and Statistics (1.4.0)

Task list surfaces, Project detail and Task widget snapshots display the assigned
Project name for an unnamed Task, retaining the Area emoji. Named Tasks keep
their title; no Project keeps the old Area fallback. History's generic title
projection remains unchanged. Mac inline editing uses the same Task placeholder.

Each active nonsystem Area exposes a separate trailing add-Project button. It
opens the existing shared Project editor and validation; successful save updates
the existing query-backed tree immediately. The button is not part of the Area
edit/navigation hit target. Archived Areas and iOS reorder mode do not offer it.

Full Statistics adds Project grouping using current Task→Project membership
and Project UUID, including completed Projects. No-Project records remain a
separate bucket; Project details group Tasks by UUID. Segment-based attribution,
filters and total focused time are preserved. The existing top-five-plus-Other
rule applies above six groups; equal name/duration ties use stable identity.
This is a read projection and does not add a persisted Project snapshot to Flow.
Full Statistics orders the modes Area, Project, Task. It hides Project only
when the store contains no Projects and falls back to Area if Project was
selected. Compact Flow dashboard statistics retain their existing Task/Area modes.

Orchestrator, macOS and iOS/Watch agents explicitly agreed before implementation.
Native presentation: iOS uses a menu for the three grouping modes; Mac uses a
segmented picker where space permits and a menu in compact cards. Localization
review approved the added mode in all five locales and the existing no-Project
and add-Project labels. No persisted schema, CloudKit field or raw value changed.

Final evidence: macOS and iOS/Watch reviewers agreed on the final source and
cross-reviewed the counterpart changes; localization agreed on all five locales.
All 532 macOS unit tests passed, including Project grouping by UUID, segment
projection, filters, no-Project/remainder totals, stable ordering and Task widget
fallback. Unsigned Release builds passed for macOS and iOS with embedded Watch;
no compiler warnings were emitted by those builds. Platform impact report and
`git diff --check` passed. Visual QA was attempted with an isolated in-memory Mac
app but blocked by the locked Mac; that temporary process was then stopped.
iPhone/Watch visual checks and signed widget behavior remain unverified. No
Production schema deployment is needed for these projection/UI-only changes.

## 2026-10-22 — Independent daily Habit progress and partial completion statistics

Weekly-count occurrences no longer roll forward automatically. Preserve the
prior incomplete attempt and its history; create a zero-progress occurrence on
the next eligible current logical day while below the weekly completion quota.
A future pending occurrence explicitly reserved by the user still blocks a new
attempt. D-045's progress reconciliation before quota checks remains valid;
D-010's one-pending-occurrence restriction no longer applies to past attempts.
Do not infer or rewrite dates already moved by older released versions.

Statistics averages the partial completion of saved due generated occurrences,
weighted equally per Area/day obligation. It does not fabricate historic
schedules or substitute a weekly target denominator. Exact measured seconds
count toward the target, completed records cap at 1, and no eligible data means
an empty state. Deleted/canceled or paused unstarted obligations are excluded;
archiving an Area must not erase earlier due obligations. Both client agents
agreed on this shared contract and archive cutoff; the localization reviewer
approved affected copy in all five supported locales.

Area trees use tinted parent and Project tiles, no Project folder symbol, and
branches anchored to the actual Area emoji bounds. The sibling plus belongs
inside the parent tile. On iOS the native List row groups one tree, so parent
archive/restore uses the Area context menu rather than an ambiguous whole-tree
swipe. macOS retains its parent context menu and drag behavior.


## 2026-10-23 — Optional Project Habits and simpler Area controls

Supersedes the direct Area-row add button and Project memo/manual-Task creation
parts of the 2026-10-16 and 2026-10-22 decisions. Restore the Area or Area/Project
subtitle under Flow dashboard Tasks. Hide Task Project selection when no eligible
or retained Project exists; a now-unavailable selected Project stays removable.
Create Projects inside the saved Area editor. No Project means no tree controls.

The maintainer confirmed exactly one optional Habit per Project, with its own
target/unit/schedule, independently of the parent Area Habit. Shared
`HabitDefinition`, planner and reconciliation own behavior across Mac, iPhone/iPad
and Watch. Ordinary Tasks remain created from Flow/Tasks; Project detail edits
existing work and Project Habit configuration. Persisted notes are retained.

Completion/disable preserves settings and history, retires unused current/future
occurrences, and records inactive intervals. Reopen/enable does not backfill gaps.
Parent archive stops all child Habits; pausing only the Area Habit does not affect
children. Rename-only saves preserve a weekly occurrence's postponed date/UUID.
Statistics separates Area and Project obligations by owner type/UUID/day.

Optional Project settings JSON and a Todo owner key are additive persistence
fields. The owner key prevents unrelated Habit merging when CloudKit relationships
arrive later than scalar data. Unresolved owners reserve their planned date but
are excluded from mutation/deduplication/statistics until resolved. Legacy orphan
Area template recovery stays available. No user stores or history were reset.

Agreement: orchestrator, macOS agent and iOS/Watch agent explicitly agreed before
implementation and after the owner-key refinement; both final source reviews
reported agreed. Localization independently approved affected copy in all five
locales. Native presentation remains separate, with one shared Habit editor and
commands; Watch supports generated occurrences without a Project management UI.
Verification and live CloudKit evidence are recorded below and in CLOUDKIT.md.

The follow-up Project creation UI request uses the same native presentation as
Area creation: shared macOS section cards, iOS Form sections, inherited Area
emoji/name context, and matching goal/schedule controls. No editable Project
emoji, memo or ordinary Task-creation action was introduced. Both client reviewers
agreed on the final source, including individual weekday accessibility labels.

Validation on 2026-10-23: 550 tests in 52 suites passed, including Project Habit
migration and incomplete CloudKit relationship imports. After the editor rewrite,
9 ProjectHabit tests and 8 Localisation tests passed. macOS and iOS Release builds
(including embedded Watch) passed without compiler warnings. The Mac in-memory
demo was visually checked: create/save a weekly Project Habit, Project appears
under its Area, generated Habit appears in Flow with exact Area/Project subtitle,
and ordinary Tasks retain their Area subtitle. The iOS Simulator build and launch
passed, but the installed Xcode bundle has no Simulator.app GUI for CUA visual
inspection; iPhone/iPad visual layouts remain unverified. Temporary QA processes
and the task-booted simulator were stopped; the installed production app was
preserved. Live Production additions were deployed and reloaded successfully;
see CLOUDKIT.md. Actual signed cross-device exchange remains a release gate.


## iPhone Duo adaptive presentation — 2026-10-23

Accepted: expanded iPhone Duo uses the universal iPad-style presentation, based
on the current proposal and size class, without device-name, screen-size or
orientation detection. iOS 18+ uses one sidebar-adaptable native TabView; iOS 17
keeps its legacy fallback. Duo may use the native vertical tab rail instead of
the preferred sidebar; this system choice is intentional. Navigation stacks,
filter state and drafts remain
in the same hierarchy across compact/regular transitions. Flow uses a stable
four-card Layout with two columns when they fit; accessibility text stacks them.

Onboarding becomes a horizontal explanation/example presentation at readable
regular widths and on wide Mac windows. One Layout retains its demo subtree;
compact/accessibility layouts stack it. Header and navigation are pinned, the
body scrolls, and only the scrim ignores system safe areas. Narrow mobile player
cards place the timer controls below the dial when their intrinsic widths do not
fit side by side, preserving the same children. The primary semantic label color
at reduced opacity keeps supporting text readable on material backgrounds. The ten-step order,
copy, demo and save commands do not change.

Intentional native difference: regular-width Flow now uses the same centered
bottom composer as compact Flow and Tasks rather than replacing it with a
popover. This preserves raw text, parsed tokens and focus while folding. Existing
macOS presentation remains unchanged except for horizontal onboarding. Watch
and widgets have no new presentation or shared model contract.

The orchestrator, macOS and iOS agents explicitly agreed before implementation
and approved the final source. The independent localization agent reviewed the
affected existing copy in all five locales and approved wrapping/scrolling; no
translation keys changed. Actual checks and remaining device limits are recorded
in releases/1.4.0.md.


## Duo Area board and mobile player refinement — 2026-10-27

Accepted: regular-width Area management displays all three groups in saved order,
with existing Area/Project trees and archive/editor actions. Compact width keeps
its segmented type picker. The board reflows at insufficient readable widths;
explicit reorder mode uses the existing single-group native List/picker so its
ordering command remains unchanged. Tasks calendar filters/ranges are unaffected.

The mobile Pomodoro player retains ring-left/controls-right arrangement. A mobile
ring may fit from 164 down to 144 points; button targets are unchanged. Flow cards
reserve 360 points per column. Very narrow cards and accessibility text sizes
retain a vertical fallback, with the same view children and timer state. Mac's
dashboard timer remains unchanged; no persistence or timer rules change.

The orchestrator and both client agents agreed on this contract before edits.
Existing localized labels are reused; verification is recorded in releases/1.4.0.md.


## Persistent Tasks input at regular width — 2026-10-27

Accepted: regular-width Tasks shows its existing composer immediately, without
floating add or close buttons and without automatic keyboard focus. Compact width
keeps explicit add/close. Folding hides the panel and restores add; the hidden
composer has no layout, interaction, accessibility or keyboard presence. An opaque
system background separates input from the list. Once mounted, the same composer retains title, tokens
and metadata through folding and tab navigation until explicit compact dismissal
or submission. Initial defaults are applied once per composer instance; other
composer callers retain their automatic-focus default. Task creation commands,
date defaults and Mac presentation do not change. Both platform agents agreed
on this presentation/state-lifetime contract before implementation.

## Omit redundant Task completion subtitles — 2026-10-27

Accepted: checkbox Task rows and history target pickers do not repeat textual
Completed/Incomplete status. The progress control communicates completion;
accessibility values and explicit filters/actions retain their status wording.
Block/Minute numeric progress, Area/Project context and priority remain visible.
This is a rendering change across Mac, iOS/iPadOS and Watch, with no change to
completion rules or stored state.

## Memo before changing the active Flow Task — 2026-10-27

Accepted user clarification: collect the current Task name, eligible Project and
result before switching, with no timer stop/reset. A transient Application request
captures the old Task and destination. Submit saves to that Task and invokes the
existing context-switch policy at submission time; cancel clears the request only.
A paused timer remains paused. Pending requests cannot be overwritten; stale
session/task/phase changes invalidate them. Validation/save errors keep the form
for retry. New unnamed destination Tasks are created only on confirmed switching.
Existing Task notes hold the memo; FlowSession.result and persisted models do not
change. The existing under-one-minute transfer policy remains in force.
Both client agents agreed before implementation; native presentation waits for
the picker to dismiss.

### 2026-10-30 — Mode-switch ring geometry and deferred persistence (1.4.1)

The timer ring interpolates one progress scalar and derives both the arc and
all color boundaries from it. Projection retains off-arc segments when a shorter
mode is selected; clipping happens while drawing, preserving gradient topology.

Mode selection updates display state immediately and coalesces configuration and
runtime persistence for 450 ms, after the 380 ms ring transition. This is deferred
MainActor persistence, not background SwiftData I/O. Other timer commands and
lifecycle teardown flush first; failures restore only mode-related fields and
abort the dependent command. Deleted or externally changed sessions are not
overwritten. Mac, iOS and Watch share this behavior; Mac also flushes on normal
application termination. Forced process termination can still lose a pending
selection. No persisted fields or schema are changed.

Verification: 568 macOS unit tests passed (56 suites), and unsigned macOS and
iOS Release builds passed, including embedded Watch. Both client agents agreed
on the shared contract and final source diff. The lead exercised multiple Task
contexts and Short/Deep selection in an isolated Mac demo. A baseline Instruments
recording contained frame hitches; full SwiftUI analysis was stopped at about
2 GB RSS, and the after-change recording stalled during finalization. No numeric
performance improvement or signed cross-device/notification verification is
claimed from these checks.

### 2026-10-30 — Three-line Flow Task rows (1.4.1)

Flow Task rows on Mac and iPhone/iPad separate title, Area/Project context in
the Area color, and remaining properties with literal `・` separators. Omit
an empty property line. Keep existing property availability, time/reminder
labels and completion controls; do not restore redundant completion subtitles.
Standard Tasks screens retain their existing presentation. This supersedes
the previous two-line Flow row layout. Visual verification is left to the
maintainer at their explicit request.

### 2026-11-04 — Habit completion during the current day (1.4.1)

The shared statistics calculation includes current-day occurrences only when
their completion fraction is 1. Partial and zero progress enter the average
when the configured logical day ends. Mac and iOS/iPadOS use the same builder
and their existing statistics refresh.

### 2026-11-04 — Mac Statistics arrangement and connector switches (1.4.1)

Mac keeps the overview full width, followed by Habit completion on the left and
focus-time distribution on the right, with a stacked layout when space is tight.
Trend and Dots follow. This supersedes the monthly Pie and Dots pairing in D-030.

Connected providers can be paused without disconnecting. Toggl opens settings
silently, allows Keychain prompts during explicit connection or enable only,
and surfaces failures beneath its name. Mac preserves legacy Keychain items
and suppresses their UI during noninteractive access. See [Connectors](CONNECTORS.md).

### 2026-11-06 — Skip the switch memo for sub-minute segments (1.4.1)

The shared picker command uses the existing segment transfer policy before
requesting a switch memo. Below 60 focused seconds in the current open segment,
switch immediately and transfer that segment to the destination Task, including
a newly created unnamed Task for an Area selection. At 60 seconds or more,
retain the memo-before-switch workflow. Paused wall time is excluded. Earlier
segments and the running timer are preserved. Missing segment data retains the
memo fallback. This refines the earlier memo-before-switch decision without
changing persisted fields.

Verification: 88 Flow tests passed, including eight boundary/pause/current-segment
cases and an Area-only destination case. Unsigned macOS and iOS Release builds
passed, including the embedded Watch app. Mac/Watch and iOS/iPadOS reviewers
agreed on the shared contract and final source changes. Native interaction
review was source-only; signed device behavior was not exercised.


### 2026-11-13 — Stage destination data after navigation (1.4.2)

Tasks, History, Areas and Statistics show their controls before loading
uncached content on macOS and iOS. Tasks reveals up to five visible rows with
a short stagger and leaves other rows to the scroll container. History
browsing reads the visible range and calendar indicator dates, with global
search still available. Statistics sends its overview before the complete
report and displays an exact cached report immediately on return. The native
navigation and editing state remain platform-owned. Reveal animations follow
Reduce Motion, and existing Flow timer and connector operations keep their
separate loading lifecycle.

### 2026-11-13 — Load Statistics cards independently (1.4.2)

Statistics keeps its five cards on Mac and iOS. Wide layouts use one overview
row and pair distribution with Habit completion. Wide iPad and unfolded iPhone
Duo also pair Trend with Dots. Narrow layouts stack the cards. A compact Dots
grid bounds the height of its cells without changing date selection or padding
rules. Wide iOS places the same period controls in one horizontal row.
Each card calculation runs independently on the same fetched data and can
reveal its result without waiting for the others. Cached data may reveal
immediately. Routine refreshes update already visible cards in place.
This supersedes the earlier arrangement and overview-first loading sequence.

### 2026-11-13 — Add daily focus and task estimate accuracy to Statistics

On macOS and iOS, the report ends with habit completion followed by task
estimate accuracy. Wide layouts pair those two cards, the daily focus bar
chart with distribution, and the existing trend (titled Focus Quality) with
Dots. The trend retains its existing measures. Each loaded card animates from
its placeholder height to its natural height unless Reduce Motion is enabled.
See the domain model for the task-estimate calculation.

### 2026-11-21 — Weekly Habit quotas in completion rates and Task trends (1.4.2)

Weekly-count completion rates retain the best saved due attempts up to the
configured weekly quota, independently per Area/Project owner and calendar week.
This supersedes the weekly-denominator rule in the 2026-10-22 statistics entry.
Six full attempts out of a six-attempt target count as 100%, even with a missed
seventh attempt. Exact partial fractions, daily deduplication, current-day
deferral, pause/archive eligibility and selected-range filters remain in force.
Clipped weeks score selected records only; no off-range progress is credited.

The Task-mode trend skips zero-completion free days only after every relevant
weekly owner met its quota earlier in that week, using the logical completion
day (`completedAt`, or legacy `updatedAt`). Other saved Habit obligations and
unfinished ordinary Tasks veto skipping. Current/comparison series and the fixed-window
Task average honor those gaps. Focus values and annual buckets keep their
existing meaning. Enclosing-week context is detached on the model actor.
No persisted fields or CloudKit schema changes are introduced.

macOS and iOS/iPadOS reviewers agreed on this shared contract and final source
after correcting late-completion chronology and excluding already completed
ordinary Tasks from the pending-obligation guard. The focused regression run
passed 57 checks across Habit completion, Project Habits, period reports,
presentation updates and smoothing. A separate temporary Mac rendering check
confirmed the Task line bridges the free day and the weekly rate is 100%.
The macOS and iOS Release builds passed.
The iPhone simulator displayed the normal demo trend correctly. The exact
weekly-quota interaction was covered by shared regressions and the Mac chart
render; it was not exercised through iPhone/iPad controls. The temporary Mac
renderer cannot capture the native progress bar, so that image verifies the
rate text and chart only.

### 2026-11-21 — Minimum rest between weekly Habit completions (1.4.2)

Weekly-count Area and Project Habits may set zero through six full logical rest
days after completion, independently of each other. Partial or missed attempts
start no rest. Recovery uses `completedAt`, with legacy `updatedAt` fallback,
and the configured logical-day boundary across calendar weeks.
The editor rejects impossible cyclic weekday/rest/weekly-target combinations.
Movement validates spaced remaining capacity. Completion import or settings
updates retire only unused current/future occurrences that become ineligible;
past, worked and history-bearing records survive.

Both client reviewers agreed on one Shared planner/validator and native
editor wiring. Mac supports the existing weekly movement controls; iOS retains
its existing presentation. Watch uses the same materializer, while widgets
consume snapshots. Persistence adds one nullable Area Int and one optional
Project settings JSON member. The additive Production field was deployed and
reloaded in CloudKit Console; physical-device exchange remains unverified.

Validation completed on 2026-11-21: the full unit suite passed 589 tests in
58 suites, excluding the release screenshot fixture. macOS and iOS Release
builds and the iPhone simulator build passed. The Mac and iPhone simulator
editors both saved a three-per-week/one-rest-day Habit and retained its values
after reopening. Copies were reviewed in all five supported locales.
The full run also exposed pre-existing implicit localization API usage in two
Statistics cards; these callers now use the existing explicit localized keys.
The live schema check is recorded in CloudKit; physical-device settings sync
and native iPad/Watch interaction remain unverified.

### 2026-11-21 — Inline Habit rest-day feedback (1.4.2)

Mac/iOS Area and shared Project editors show the existing rest validation
messages directly under the rest-day picker, updating live with frequency,
rest days and weekday selections. Form footers omit those same messages.
Validation criteria and persistence commands are unchanged.

The counterpart UI reviewer agreed on the Mac, iOS and shared Project wiring.
The focused test run passed 42 checks in four suites; macOS/iOS Release and
iOS Simulator builds passed. An isolated Mac editor showed the error immediately
for four weekly attempts plus one rest day and cleared it after changing to
three attempts, without Save. iPhone interaction verification was attempted,
but Device Hub exposed no app accessibility elements and did not deliver
simulated-screen taps, even after selecting another device and returning.
The temporary simulator and Mac demo were stopped.

### 2026-11-21 — Disable Save for invalid Habit drafts (1.4.2)

Mac Area and shared Project editors disable Save while current validation fails.
The Mac Area editor validates the pending localized numeric text before focus
leaves the field, using the same normalized draft that Save submits. Project
validation ignores inactive Habit settings. iOS Area already uses live validation
for Save. Storage errors remain retryable and do not disable Save.

The macOS and iOS reviewers explicitly agreed before and after implementation;
there are no intentional validation differences. All 42 focused tests passed,
and macOS/iOS Release builds succeeded. An isolated Mac demo confirmed that
four weekly attempts plus one rest day immediately disables Save; reducing
the target to three clears the error and enables Save without submitting.
iPhone button interaction was not reverified: the preceding Device Hub check
was blocked by unavailable simulator interaction. Shared Project behavior has
source review and build coverage, without a new runtime interaction check.


### 2026-11-22 — Full-width Mac Statistics analysis rows (1.4.2)

Mac places Daily Focus Time, Distribution, Focus Quality and Dots in that order
as full-width rows below the overview, retaining the responsive Habit Completion
and Time Estimate Accuracy pair at the bottom. This supersedes the paired Mac
analysis rows in the 2026-11-13 arrangement; iOS keeps its existing pairs.
The report first measures natural row heights at the available width, then gives
spare viewport height to the loaded daily focus and trend plots. Compact Mac
plots start at 90 and 80 points respectively; narrow layouts keep their larger
plot sizes. No row is compressed to force the report into the viewport: longer
legends, calendar ranges and small windows scroll. Calendar cells, calculations,
card loading/reveal behavior and supported locales retain their existing rules.

Verification on 2026-11-22: macOS Debug and Release builds and the iOS Release
build passed; logs are in the local `DerivedData/StatisticsStackQA/` directory.
An isolated native Mac app at 2560 × 1440 showed all six report rows, a 12-point
bottom margin and expanded daily focus/trend plots. At 1194 × 800, the top
content remained readable and native scrolling reached Dots and the bottom
metric pair. Screenshots are local QA artifacts:
`DerivedData/StatisticsStackQA/mac-fullscreen.png`, `mac-small-top.png` and
`mac-small-bottom.png` in the same directory. The independent counterpart source
and visual reviews agreed, with no findings across all three artifacts: the
full-screen report fits, the small-window bottom pair is reachable, and content
is not clipped. No fresh iOS visual check
was performed for this Mac arrangement; shared plot options retain the previous
iOS defaults. All-locale layouts, large custom ranges and distribution-detail
states were not exhaustively checked.


### 2026-11-22 — Responsive Mac Statistics analysis pairs (1.4.2)

This supersedes the full-width-only Mac arrangement above. At a report width of
at least 700 points and an available viewport height of at least 650 points,
Mac pairs Daily Focus Time with Distribution (42/58 percent of the space after
the gap), then Focus Quality with Dots (50/50). Smaller viewports stack the four
cards in that reading order. These decisions use local view geometry, not screen
or full-screen state. The overview and the bottom metric pair retain their
existing behavior; the latter uses its own 610-point width breakpoint.

Six stable card wrappers retain identity across resizing. Each row is measured
at its actual column widths; paired surfaces share the greater natural height.
Positive spare viewport height grows rows containing loaded daily focus/trend
plots. Minimum plot sizes, loading/reveal behavior, calendars, calculations and
iOS defaults remain unchanged. Content that exceeds the viewport scrolls.
The full-width-only QA above describes the preceding revision.

Verification on 2026-11-22: macOS Debug and Release builds passed; logs are in
`DerivedData/StatisticsAdaptiveQA/`. Native Mac inspection at 2560 × 1440
confirmed the paired analysis rows, both bottom metrics and a 12-point bottom
margin. Leaving full screen for a 1194 × 800 window automatically stacked the
four analysis cards and exposed vertical scrolling. A later 1805 × 800 window
also showed paired rows, consistent with geometry-based rather than full-screen
selection. The independent counterpart source review agreed, with no blocking
findings. The local `DerivedData/StatisticsAdaptiveQA/mac-stacked.png` screenshot
shows the stacked report at 1175 × 800; paired layouts were observed in the
native inspection but have no exported screenshot artifact for this revision.

Concurrent window changes and delayed UI commands limited the interaction
checks. Nondefault picker-state preservation across resizing, reaching the
scroll end, empty/year views and exhaustive locale/custom-range/detail layouts
were not verified for this responsive revision. Earlier revision evidence does
not establish those checks here. No fresh iOS visual check was performed;
this revision changes Mac presentation only and preserves the shared defaults.


### 2026-11-22 — Compact Mac Distribution width and segmented grouping (1.4.2)

The paired Mac Daily Focus/Distribution row now gives Distribution 42 percent
of the available width after the gap, capped at 520 points; Daily Focus takes
the remainder. This supersedes the 42/58 Daily Focus/Distribution ratio above.
One shared Mac layout helper supplies both measured placement and the chart's
available width. Stacked cards remain full width, with legend/detail content
capped at 340 points to keep labels and durations together.
Mac Distribution now uses the native segmented picker in existing Area, Project,
Task order. Existing Project availability, selection, detail and chart behavior
are unchanged. Header layout can place the control below the heading. Existing
localized labels and iOS presentation are unchanged.


### 2026-11-22 — Mac Quality modes and three-column analysis row (1.4.2)

Mac Quality offers Focus, Task, Area and Project. Focus and Task keep the existing
current-period, previous-period and rolling-average series; Task still means
completed-Task count, including weekly-rest gaps. Area and Project add only
current-period focus-time lines per positive group, with every group retained.
They reuse filtered Flow-segment attribution, stable Area/Project UUIDs,
existing nil-owner fallbacks, source metadata and exact trend buckets. The
Domain builder owns these additive value projections. Partial trend updates,
complete snapshots and cached cards carry the same default-empty series arrays;
no persisted field, enum raw value or CloudKit schema changes.

Mac uses a separate local Quality-mode enum and the existing Project-availability
rule. iOS retains its two aggregate modes; Watch and widgets have no affected
trend-payload consumers. Group legends show all names/colors and focus totals,
with bucket values on hover, scrolling for dense lists and moving below the
plot on narrow cards. Area colors use source metadata; Mac Project colors are
deterministic from identity to distinguish Projects sharing one Area. Grouped
modes do not fabricate a quality score or per-group comparison/average series.
Existing localized labels are reused; localization review removed two unused
stale Statistics keys without adding new labels.

At report widths of at least 1100 points, Mac puts Daily Focus, Distribution and
Quality in one row, with Quality largest and a 240-point minimum plot, followed
by Dots. This supersedes the earlier two-pair wide layout. At report widths
from 700 to below 1100 points with a viewport at least 650 points high, only
Daily Focus and Distribution share a row; Quality and Dots each occupy the
full width below it. Smaller viewports stack all four analysis cards. The
overview, bottom metrics and right-hand calendar retain their existing adaptive
roles. Geometry and natural content sizes still control placement and scrolling.

Before implementation, the orchestrator and independent macOS and iOS reviewers
explicitly agreed on this contract and exchanged findings. All three final
source verdicts agreed, including the medium-width layout refinement, with no
outstanding findings. The independent localization reviewer approved affected
copy in Japanese, English, Russian, Simplified Chinese and Traditional Chinese.
Regression coverage adds pre-collapse group completeness, duplicate-name UUIDs,
nil fallbacks, deterministic ordering, filter/logical-day and aggregate Task
count invariants, exact daily/monthly/custom buckets, segmented attribution and
real-Project partial/snapshot/cache roundtrips.

Verification on 2026-11-22: all 592 unit tests in 59 suites passed after the
localization cleanup. Final macOS and iOS Release builds passed. Logs are in
`DerivedData/StatisticsQualityQA/`. Native Mac inspection at 1812 × 800 verified
all four Quality modes: Task kept a completed-count axis (0–3), Area showed five
focus-time lines, and Project showed three lines including No Project. The
right-hand legend and three-card analysis row with Dots below were observed.
At 2560 × 1440, all report cards fit. Local screenshots:
`DerivedData/StatisticsQualityQA/mac-area.png` and `mac-area-fullscreen.png` in
the same directory. Independent Mac visual review is pending. The isolated
demo was left open at the user's request for review.

Medium/narrow runtime behavior was not freshly verified because concurrent
user window changes interfered with UI automation; the source agreement covers
those layouts without claiming runtime parity. No new iOS visual check was
performed: the new modes are Mac-only and existing iOS defaults are retained.
Source checks include the platform impact report, final diff inspection and
`git diff --check`. All-locale layouts and dense/custom-range interactions
remain outside the completed visual checks. No persisted model or CloudKit
schema changed.


### 2026-11-22 — Full-width Quality and grouped legend hover (1.4.2)

This supersedes the three-card analysis-row placement above. Mac keeps the
overview first, followed by the responsive Daily Focus/Distribution pair, then
Quality on its own full-width row. Below Quality, Dots, Habit Completion and
Time Estimate Accuracy share a row at report widths of at least 1100 points.
Below that threshold Dots occupies a full-width row and the two metrics retain
their existing 610-point pairing breakpoint. Daily Focus/Distribution retain
their 700-point width and 650-point viewport-height pairing requirements and
the narrow Distribution width cap. Seven stable wrappers preserve identity
through resizing. Spare viewport height grows only the loaded full-width
Quality plot; the Daily Focus/Distribution row keeps its natural shared height.
The separate right-hand date-selection calendar is unchanged.

Focus and Task keep the legacy top inline legend, current/previous/average
lines, completed-Task counts and weekly-rest behavior. Area and Project keep
current-period focus lines and their right-hand legend with a narrow-card
fallback below the plot. Hovering a grouped legend row preserves that series'
color while all other chart lines and points turn gray. No groups, marks,
values or totals are filtered. Leaving the active row/container restores every
color; changing mode or series clears the transient hovered identity. An exit
from an old row cannot clear a newer row's active identity. Chart-date hover
and its per-bucket legend values remain independent of this color highlight.
The interaction is Mac-only presentation state; no Shared model, calculations,
localization labels or persistence contracts change.

The orchestrator, macOS and iOS reviewers explicitly agreed before edits and
on the final source for the seven-child layout, responsive thresholds, transient
hover/reset behavior and unchanged data contract. No source objections remain.
Empty-content disappearance also clears the transient date/series hover state.
The earlier 592-test full-suite and macOS/iOS Release results above cover the
existing data feature; this latest refinement makes no Domain changes.

Verification on 2026-11-22: the corrected Mac Debug and Release builds passed,
with logs in `DerivedData/StatisticsQualityLayoutQA/debug.log` and `release.log`
in the same directory. A new isolated demo with a unique bundle identity showed
Area and Project lines and confirmed the full-screen full-width Quality row
followed by Dots, Habit Completion and Time Estimate Accuracy in three equal
columns. Screenshots are `isolated-area-fullscreen.png` and
`isolated-project-fullscreen.png` in that QA directory.

Grouped legend hover remains runtime-unverified. The available UI automation
has no hover operation; moving the pointer via click/drag did not reliably
trigger hover events. Source review confirmed that both line and point marks
become gray without filtering and that row/container exits, series/mode changes
and empty-content disappearance reset the state. The older `hover-area.png`
artifact actually shows Task mode from an ambiguously selected same-bundle app
and is not hover evidence. Medium/narrow resizing and fresh iOS visual checks
were not repeated for this Mac-only refinement. Final diff/impact review and
`git diff --check` passed; no commit was made.


### 2026-11-22 — Natural Statistics card heights (1.4.2)

The latest user requirement replaces both Quality-only viewport growth and the
proposed balanced growth. Mac measures each row at its actual column widths and
uses the tallest child's natural height, without allocating spare viewport
height to any card. The report remains top-aligned; unused space below it is
acceptable. Content may require scrolling, and row content is not compressed.
Existing row order, responsive breakpoints, seven stable wrappers, chart modes,
hover behavior and Shared/iOS data contracts remain unchanged. Viewport height
is used only for the existing responsive pairing decision, not card sizing.
Final orchestrator, macOS and iOS source reviews agreed. Mac Debug and Release
builds passed (`DerivedData/StatisticsQualityLayoutQA/compact-debug.log` and
`compact-release.log` in the same directory). Native isolated full-screen Mac
inspection at 2560 × 1440 showed natural Daily Focus/Distribution cards of about
175 points, Area Quality of about 324 points, and the bottom three cards of
about 196 points, with unused space outside the cards and no overlap. The
independent macOS reviewer visually agreed with `compact-fullscreen.png` in
that QA directory. The platform impact report is `compact-platform-review.md`
in the same directory; `git diff --check` passed. Small-window and iOS runtime
checks were not repeated for this refinement; Shared data and iOS presentation
remain unchanged. No commit was made.


### 2026-11-22 — One card for Habit Completion and Estimate Accuracy (1.4.2)

Mac and iOS combine Habit Completion above Estimate Accuracy in one card with
a horizontal divider between the vertically stacked sections. Each section
retains its existing values, filters, accessible heading, independent async
slot/reveal and empty state. Sections are shown while loading or when they
have a value; the divider appears only when both are shown, including partial
loading, and never remains alone after a missing-result failure. There is no
combined percentage or new data projection.

The existing shared bottom-card API remains compatible. Habit/Accuracy views
add a default-off embedded presentation: embedded content omits its standalone
padding, surface and infinite-height frame; one outer surface owns the combined
card. Both sections retain natural content heights. On Mac six stable wrappers
place Dots beside the combined card at report widths of at least 1100 points;
both top-aligned card surfaces share the taller card's natural row height.
A default-off combined-card fill option is enabled only for this Mac pair;
inner async slots remain natural, without stretching chart/calendar content.
Below that width Dots precedes the combined card, each at its natural height.
iOS keeps the default natural-height option. Other analysis rows, chart modes,
hover, localization and data rules are unchanged.

The orchestrator and independent macOS and iOS reviewers explicitly agreed
before implementation and on the final Shared source, with no source findings.
Final macOS Release, iOS Release and iPhone Simulator builds passed. Logs are
`combined-equal-mac-release.log`, `combined-final-ios-release.log` and
`combined-ios-simulator.log` in `DerivedData/StatisticsUserPreview/`.

Native Mac inspection of the actual database at 2560 × 1440 confirmed identical
Calendar/combined-card bounds (approximately y=720–1132, height 412 points).
The combined card showed Habit Completion 34%, the horizontal divider and
Accuracy 75%, with natural section content. This equal-height result exists
only in the native inspection image: file capture failed for the remote/off-
screen window. The existing `combined-current-db-statistics.png` is from the
preceding unequal layout and is not proof of the final equal-height result.
No `combined-equal-current-db-statistics.png` artifact was produced.

An iPhone 17 simulator running iOS 27.2 showed the entire combined card after
scrolling: Habit Completion 100%, divider, Accuracy 100%. Its valid artifact is
`DerivedData/StatisticsUserPreview/combined-iphone-demo.png`. The task's
simulator app was terminated and device shut down; the Mac preview was left
open for user review. iPad, narrow Mac and partial-load/failure-injection runtime
checks were not performed. The platform report is `combined-platform-review.md`
in the same QA directory; `git diff --check` passed. No commit was made.


### 2026-11-22 — Expand paired Mac Week/Month calendar cells (1.4.2)

When the Mac Calendar card fills its wide paired row, Week and Month grids use
finite assigned height to grow date rows uniformly after reserving natural
weekday headings and existing gaps. Natural minimum date-row heights remain
22/16 points in compact Week/Month and 42/32 points otherwise. Unspecified,
infinite or smaller proposals retain those minima, without increasing the
report's natural row height. Card headers and the legend remain intrinsic.
Year and dense custom-range grids, date interactions, focus/color calculations,
the separate date-selection sidebar and iOS are unchanged. The change is scoped
to the existing paired-card fill environment; no screen-global sizing or
measurement state is introduced. Final macOS Release and isolated viewer Debug
builds passed: `calendar-cells-final-release.log` and
`calendar-cells-final-viewer.log` in `DerivedData/StatisticsUserPreview/`.
The platform report is `calendar-cells-platform-review.md` in the same directory;
`git diff --check` passed. After the Mac was unlocked, native inspection of the
actual November 2026 database at 2560 × 1440 confirmed date cells about 64
points tall instead of the former 16-point compact minimum. Five date rows
occupied approximately y=774–1103, with the legend below near y=1115 and the
paired card bottom at y=1132. Headers and metrics remained unchanged (31h11,
Habit Completion 34%, Accuracy 75%); no clipping or overlap was observed.
This evidence exists only in the native inspection image, with no filesystem
screenshot because of the Window Sharing capture limitation. Week, smaller
windows and day popovers were not freshly exercised; those paths have source
agreement only. Year and custom-range code remains unchanged. No commit was
made.

### 2026-11-24 — Server-preferred notification delivery (1.5.0)

The user authorized Mac/iOS notification delivery through `matrix-server` in
Docker, with local fallback. The accepted contract keeps local requests until
durable server acceptance, then reserves a 30-second safety delay; actual
version-matched receipt cancels the reserve through the app or notification
service extension. Acceptance alone is not delivery. Delivery is best effort,
with explicit in-flight cancellation and duplicate limits. SwiftData/CloudKit
remain authoritative; Watch stays local and ActivityKit transport is unchanged.
The implementation/logic orchestrator and both client reviewers agreed before
implementation and after resolving their findings. [Notifications](NOTIFICATIONS.md)
owns the API, operational/privacy boundaries, actual verification and outstanding
signed-device delivery checks. No persisted model change was introduced.

### 2026-11-24 — Compact Flow Statistics readability (1.5.0)

The latest user requirement replaces the compact Mac/iOS distribution bars'
full-day denominator and cumulative placement. Rows retain their existing
duration-descending order and use a common left-hand zero edge. The longest Task or
Area duration in the selected mode fills the available bar width; all remaining
rows scale against that same maximum and extend rightward without cumulative
offsets: 60/30/15 minutes produce full/half/quarter-width bars. The scale labels
zero on the left and that maximum duration on the right. The shared presentation
owner is `DashboardDistributionBarScale`; both native clients use it for the visible
rows and their scale. The donut continues to represent shares of the full daily
focus total, and row labels retain actual recorded durations.

The seven-day trend uses seven equal-width day cells spanning the proposed plot
width, with a thicker capsule centered in each cell. Height calculations, dates
and comparisons are unchanged. Achievement uses a 160-point outer ring with a
16-point stroke, a larger percentage and callout rows with closer spacing.
Distribution rings retain their 108-point Mac and 112-point iOS outer diameters.
Tracks use inset borders and arcs inset by half their line width before trimming
and stroking, keeping every ring within its declared bounds without added padding.
Native scrolling and card constraints remain;
completion criteria, Task/Habit counts, timers and persistence are unchanged.
Watch and widget consumers do not use these compact presentation components.

The orchestrator and independent macOS and iOS reviewers agreed before edits
and on the final Shared and native source. Regression assertions distinguish
50/25-minute bars of 1/0.5 from unchanged daily shares of 2/3 and 1/3, and cover
empty, zero and negative presentation inputs. Builds, test execution and native
layout inspection remain separate verification steps; source agreement alone
does not establish those results.

### 2026-11-27 — iPhone Statistics parity and focused title suggestions (1.5.1)

iPhone Statistics adopts the Mac 1.5.0 card surfaces, metric styling and four
Quality modes, using the existing report projections without changing totals,
filters or persistence. Area/Project grouped plots share one UI owner across
Mac and iOS, with hover on Mac and tap on iOS. Project availability and Area
fallback follow the existing store-level rule. Narrow phones stack six cards.
A stable Daily Focus/Distribution layout preserves selection and reveal state
across resizing, while the other four
cards are independent lazy rows. Wider layouts keep Quality full width and pair
Daily Focus with Distribution. Dots and the combined metrics remain stacked
inside the iOS report's 1,000-point limit. Accessibility sizes retain full labels
and stacked content. iOS reveals at natural height with a short opacity fade,
avoiding report-wide eager chart layout and per-frame height measurement.

Flow memo title fields show floating history suggestions on focus, including
an empty draft. Memo callers opt into empty-query support. Up to three non-deleted
titles exclude the current Todo, deduplicate by the existing normalized key,
and use frequency then recency for an empty query. Typed queries preserve
prefix/substring ranking. Selection fills only the draft and hides suggestions
until the user edits or refocuses the field. Submitting the memo applies
the draft. Watch presents matches after its system text entry. Mac's Task picker
popup follows the measured timer panel width, including menu-bar presentation.
No timer, identity or schema rules change.

The macOS and iOS reviewers agreed on the initial behavior and the final
implementation. Offscreen AppKit checks covered grouped charts at 320, 390 and
740 points and the Task picker at 280 and 360 points. Measuring scroll performance
and verifying touch interaction still require an iPhone.

### 2026-11-28 — Flow presentation eligibility and semantic deadlines

Accepted: per-second Flow presentation consumes context captured outside its
clock closures rather than searching the Task list for progress or color. Native
visibility suspends presentation work for hidden, minimized, occluded or inactive
surfaces. Reopening projects the current date immediately. Retained feature roots
preserve navigation and drafts while expensive hidden content stops participating
in layout. Main-window and menu-bar player visibility are independent; the visible
Mac status-item countdown remains a separate lightweight clock.

The shared store replaces its repeating display clock with a single semantic
boundary task. Adaptive transitions and Live Activity overtime remain independent
of presentation; foreground synchronization catches up immediately. Dashboard commands/data revisions and foreground entry reread the day on a
SwiftData model actor; immutable values cross to background aggregate/palette/
timeline calculations. Visible five-second live-growth projections reuse those
values without new database reads and stop when hidden. Native editor model
references are rebound only in their owning context. Stale/cancelled requests
cannot replace current presentation. The 450 ms mode commit remains deferred
MainActor persistence, as accepted
on 2026-10-30. No persistence schema, history, notification or timer elapsed-time
rule changes are introduced. Runtime CPU and signed integration evidence must be
reported separately from source review and unsigned builds.


Finite custom timeline schedules require a clock-subtree identity change after
exhaustion. Player clocks restart on cadence/visibility or boundary changes;
visible running mode transitions retain their dial identity and animation. Day
timeline clocks restart on visibility changes. Outer player, draft and popover
identities remain stable. Mac status-item countdown tasks stop in fixed paused
and awaiting states and refresh immediately on timer commands. Native restore
and pause/resume evidence is required in addition to schedule identity unit tests.


### 2026-11-28 — Connectors run only after explicit actions

Accepted: remove periodic connector scans, foreground/startup synchronization and
generic persistence/CloudKit triggers. Explicit Import/Refresh/Enable and committed
linked checkbox actions request import delivery; committed completed Flow/History
commands and explicit Send now/Retry request Toggl export. Mapping Save remains
configuration-only. Failed transactions emit no action. Watch/remote commands stay
durable until an explicit supported-client action requests delivery.

Each store coalesces explicit requests, owns one active worker and stops after
its queue drains. Background-owned contexts perform heavy reads, validation and import preparation;
immutable values cross actors. A short final MainActor reread/merge/save applies
acknowledgements and relevant imported Tasks atomically with local checkbox
commands. Duplicate repair preserves its existing history reconciliation path;
this correctness exception is not claimed to be fully background I/O. Toggl uses background file I/O,
loads the full outbox lazily on a relevant action/settings opening, excludes
captured sessions before payload construction and does not rewrite unchanged
outboxes. Provider decoding/mapping is kept away from UI coordination. Native
permission/authentication remains at its supported presentation boundary;
non-authorizing action consequences never permit interactive Keychain access.
Durable UUID commands, retry/uncertain-request safeguards and persisted schema
remain unchanged. Production idle measurements and delivery tests are separate
verification requirements; isolated demo timing does not represent configured
Production connectors.


### 2026-11-28 — Scoped events, deadlines and independent projections (1.5.1)

Accepted design: retain the existing platform/domain/application boundaries and
native layouts. A feature owns its state, request identity, relevant invalidation
and cancellation lifetime; no application-wide high-frequency event bus or new
runtime dependency is introduced. Heavy committed-data reads and projections use
actor-owned contexts and immutable cross-actor inputs. Unrelated saves and ticks
must not rebuild independent cards. Feature/card caches require complete keys
including data revision, filters, calendar and app-day policy.

Replace recurring housekeeping with relevant events and the nearest semantic
deadline where equivalent recovery is available. Reconcile launch/foreground,
committed local changes and completed remote imports independently of visible
Flow presentation. Preserve date-based elapsed time, overtime/adaptive boundaries,
notification refill/retry semantics and explicit-action connector delivery. Keep
useful visible presentation clocks, renderer cadence and native menu-bar behavior
scoped to their consumers. Hidden presentation cancellation must never cancel
application-owned correctness work.

The reason is to eliminate work with no changed input while keeping recovery
explicit. A generic event hub, one global observable clock, and copying validation
into native views would expand invalidation or duplicate product rules. Splitting
every card into a package is unnecessary for these ownership boundaries.

Consequences: each migrated feature needs cancellation, stale-result, event and
deadline regression cases; polling exceptions and actual measurements are recorded
in [Performance](PERFORMANCE.md). The independent-card template is documented in
[Feature development](FEATURE_DEVELOPMENT.md). Acceptance of this design is not a
claim that every module has migrated, budgets passed, devices synchronized or a
release was delivered; current implementation and gates are recorded in
[Architecture](ARCHITECTURE.md) and [Release](RELEASE.md).


### 2026-11-28 — macOS Flow uses retained Core Animation presentation

Selected for the Mac implementation: `FlowStreamView` supplies existing semantic
state to `FlowRetainedRibbonSurface`, an AppKit/QuartzCore retained compositor.
Geometry, masks and palette update for semantic, size or backing-scale changes;
Core Animation owns smooth curving ribbon motion between changes. There is no
application per-frame callback or Metal shader in this Mac Flow presentation.
Layered drift, rotation and breathing retain micro/macro motion rather than
replacing the animated experience with the static diagnostic background.

The requested cadence remains 30 FPS idle / 60 FPS active. Low Power Mode caps
active requests at 30 FPS. Hidden/ineligible surfaces freeze local layer time
and resume from that phase; Reduce Motion presents a static state without
transient motion. Actual compositor frame rate and GPU energy need separate
measurement. The scene/window and feature visibility contract continues to
control presentation only; timer state, history, save/sync and notifications
retain their existing owners.

The reason for choosing retained presentation is to let the system compositor
advance the ongoing scene without an application frame callback. The preceding
Mac A–B–A diagnostic isolated substantial process CPU in the combined animated
stream path; it did not establish that shader math alone caused the load. The
selected implementation has its own exact-build measurement and native-test
record in Performance; pilot results do not establish every resource budget.

Existing shared visual state, daily identity, Area palette and sequenced rest
interaction semantics remain inputs. Mac-specific geometry and effects are not
a claim of pixel equality with the previous shader. iPhone/iPad and Watch are
unchanged by this decision; no experimental renderer or diagnostic switch is
added to their UI. Earlier shader decisions and measurements remain historical.
See [Architecture](ARCHITECTURE.md) for ownership and
[Performance](PERFORMANCE.md) for bounded evidence. The subsequent ring-policy decision separates ordinary
tick interpolation from mode-selection feedback.


### 2026-11-28 — Mac timer-ring interpolation follows mode selection

The Mac dashboard supplies `selectedMode` as the optional ring-animation trigger.
`FlowTimerRingAnimationPolicy` renders ordinary elapsed-time ticks directly and
retains the established smooth 380 ms interpolation when the user changes mode.
Manual ±5-minute adjustments in a stable mode also update the ring directly;
countdown values and command behavior are unchanged.
An elapsed tick during that transition does not disable the in-flight mode
feedback; another mode selection restarts the bounded transition window. Reduce
Motion suppresses interpolation. The existing ordered 450 ms deferred mode save
and rollback remain independent and unchanged.

The shared presentation parameter defaults to `nil`, preserving existing behavior
for callers that do not opt in; iPhone/iPad presentation is unchanged. No elapsed
focus, ring segment coordinate, timer, persisted field or history rule changes.
The policy lives outside the view and is independently testable.

An isolated whole-fixture comparison with the retained compositor showed lower
active process CPU when ring interpolation alone was disabled. Its distinct-PID,
single-run scope does not establish final Production cost or explain all remaining
active CPU. The reason for the policy is to keep mode-selection animation while
avoiding a fresh geometry interpolation for each ordinary clock update. Final
native/UI validation and exact-build performance evidence are separate gates in
[Performance](PERFORMANCE.md).

### 2026-11-30 — Mac Flow playback and area colours

The dashboard owns the window and scroll visibility signal for the player,
timeline and ribbon surface. Starting focus animates an exposed stream at zero
Blocks, including while another control has keyboard focus. A hidden stream or
Reduce Motion freezes the retained animation. One transform per lane carries
motion between semantic changes.

As in 1.5.0, credited focus supplies the weighted area palette before the first
half Block. Early ribbons mix the palette pairs along their length. On a
multicolour day, the two pairs slowly shift in opposite directions using
retained gradient keyframes. A uniform lane has no colour animation. Growth
changes their shape and gradually selects the seeded daily lane colours. A new
palette enters from the right over 2.4 seconds. Colour-only changes reuse the
paths and continuous motion already installed.

### 2026-12-01 — Reuse prepared Tasks and Statistics across visits

Mac and iOS retain a window's last prepared Tasks calendar and up to four Statistics
presentations, including partial results. A tab switch changes visibility. Relevant
committed changes and calendar policy changes determine which results need refreshing.
Visible queries still validate local Task changes. Timers and Habit rules keep their
existing owners. Hidden views cancel active reads and display clocks.

### 2026-12-01 — Retire Toggl Track

Version 1.5.1 retires the exporter described in D-046 and the subsequent 1.3.x
and 1.4.x delivery decisions. Apple Reminders and Todoist retain their import,
mapping and checkbox operations. Existing SwiftData and CloudKit field names
stay compatible. The application leaves former credentials, queued exports
and time entries at the provider untouched.

### 2026-12-01 — Keep progress reconciliation idempotent

Mac, iOS and Watch use the same reconciliation rule. Walk eligible sessions
once for the requested Task and Area IDs. A segmented session credits each
segment's own Task and Area. An older session with no segments uses its stored
owners. Excluding every segment gives zero credit. An identical total preserves
the Area timestamp and an existing unset duration. A complete calendar query
can establish that duplicate repair has no work before fetching history.

### 2026-12-01 — Refresh product widgets from committed changes

Sampling the first visit to Tasks on Mac found both widget hosts hashing model
collections during navigation. Both clients now refresh widgets from scoped
save events, calendar changes and activation. Independent requests coalesce
bursts of writes and discard results superseded during a read. A utility actor
reads one scheduled date for Tasks and a 180-day contribution window for Dots.
The same domain rules supply task ordering, titles and daily Flow totals.
The extension consumes the existing App Group snapshot formats.

### 2026-11-30 — iOS screen cards share scoped ownership with Mac (1.5.1)

Accepted: Flow, Tasks, History, Areas, Statistics, Settings and Connectors retain
their native platform shells and existing shared commands. A feature/scoped
source supplies independent prepared card values; hidden presentation cancels
queries, projections and display clocks while retaining window/workspace
selection, drafts and caches. App-owned timer, sync, notification and explicit
connector work keep their existing lifetimes. No persisted model, raw value,
history or import contract changes.

Mac and iOS use one retained Core Animation ribbon renderer/palette with thin
AppKit/UIKit hosts. This extends the earlier Mac renderer decision to iPhone/iPad:
empty-day motion begins immediately, credited focus supplies weighted Area
colours, visibility freezes phase, and Reduce Motion/Low Power policies remain
semantic inputs. Watch retains its Canvas implementation. The earlier dated
Mac-only extraction and ring-policy records describe their original scope;
this decision does not extend Mac ring interpolation policy to other callers.

Areas prepares ordered active/archive groups and Project children on data/order
changes. History prepares one report for summary and Task/Area breakdowns,
keyed by exact period/search, calendar/day boundary and linked-model revision.
Unresolved live rest refreshes on activation/input; minute deadlines apply only
when the visible calendar renders a changing duration/rail. Static and aggregate
views have no idle display deadline. An editor seeds live rest from the current
record. Shared preference sections and per-provider connector cards keep local
presentation state around existing application operations.

On iOS 18+, one sidebar-adaptable tab hierarchy survives width changes. The iOS 17
fallback keeps native tab navigation stacks inside one stable split-view detail;
switching width changes controls rather than replacing feature state. Covered
routes suspend presentation work, and onboarding inspection queries are scoped
to the guide. The reason is to avoid duplicate sources, repeated projections and
lost drafts while retaining native interaction and one source of product rules.

See [Architecture](ARCHITECTURE.md#screen-data-and-card-ownership),
[Feature development](FEATURE_DEVELOPMENT.md#existing-screen-patterns) and
[Testing](TESTING.md#seven-screen-parity-acceptance). Acceptance of the design is
not a claim of completed runtime QA, measured resource gains or release delivery.
Actual checks and limits belong in [Release](RELEASE.md) and
[Performance](PERFORMANCE.md).

### 2026-12-03 — Custom Metal stream for Mac and iOS

The default Mac, iPhone and iPad Flow views now present the Metal shader
provided in `Flow-optimized.zip`. This replaces the earlier retained-renderer
selection. The supplied shader is used verbatim. The dashboard continues
to own visibility, timer state and credited Area colours. Watch renders the
Canvas branch of the same surface.


### 2026-12-04 — Native Metal submission for the Mac Flow stream

The Mac Flow stream uses a MetalKit host to avoid per-frame SwiftUI view-graph
and display-list submission. The original `flowStream` function remains intact;
a vertex/fragment adapter calls it with the same inputs. The iOS SwiftUI host
and Watch Canvas presentation retain their existing behavior.

The native host preserves active/idle/Low Power cadence, phase continuity,
visibility/Reduce Motion suspension, palette sweeps, break reactions and mode
easing. Native accessibility exposes one image with the existing localized
label/value. Initialization and runtime GPU failures select the original SwiftUI
renderer. The native pipeline explicitly links the stitchable function.

Offscreen comparisons established nonlinear sRGB uniforms and an unorm render
target as the matching working space for the existing SwiftUI color effect;
linear uniforms plus an sRGB render target altered the shader's color mixing.
Regression tests cover pipeline availability and pixel correspondence. These
checks do not establish mounted-display frame pacing, energy or CPU gains;
actual measurement evidence belongs in [Performance](PERFORMANCE.md).

### 2026-12-04 — Build the full Flow Dots history once per app launch

Mac and iPhone/iPad schedule one background read of the 180-day history at
process launch. Opening another scene or returning to the foreground reuses
the cached snapshot. Starting an empty Flow session adds no focused time and
does not invalidate Dots.

While the process is running, coalesce changes to credited focus for about a
minute and update the affected logical days. A date move can affect both its
old and new day. Keep the last published snapshot available while work is
pending. Events that would require a full scan, including unclassified remote
imports, are reconciled on the next launch. This updates the Dots scheduling
rules in D-025 and the 2026-12-01 widget decision.

### 2026-12-04 — Decouple active timer adoption from general persistence repair

Keep local timer commands and remote runtime adoption responsive while
checking the Inbox, orphan or duplicate Tasks, and connector links in a
separate background job. The runtime path keeps its short import-burst
coalescing delay. Maintenance gets one deadline roughly a minute after the
first eligible request. Events arriving during an active pass may require a
trailing pass. The app has no periodic idle maintenance timer.

Scan candidate records in pages of 32. Rest for at least 25 ms after a page
and scale the rest to 15 times the preceding synchronous work duration. This
limits how densely the checker schedules work. Wait one second before a
confirmed repair. Match orphan Tasks against only the history referencing
their IDs, retaining the complete history path for an actual Habit conflict.
Use the canonical atomic
repair when a candidate needs it so linked history, progress and stable
identifiers remain consistent. A large confirmed repair can still take more
work than a healthy-store check. Store notifications can arrive after a local
command; identify their source when interpreting an individual trace.


### 2026-12-05 — Immediate Mac timeline plan and anchored bar changes

Accepted: the Mac dashboard projects the active endpoint from live command state,
independent of the cached recorded-day input. Plan-only timer changes do not
restart that input load. A clean-context mode commit is classified synchronously
by exact save context and changed identifiers, before notification delivery moves
to the main run loop. Only that known save and its exact successful runtime
revision reuse the prior input revision. Dirty, mixed, unknown and remote saves,
real history changes and day rollover keep normal invalidation.

A fresh active focus plan uses a presentation-only shell with the real session
and segment identities until the recorded projection includes it. It adds no
credited time and observes the same app-day exclusion as the loaded projection.

The Mac timeline advances its date with a visibility-scoped semantic deadline task
using the existing minute/overtime schedule. Its visual tree is outside
`TimelineView`: an isolated native host confirmed that a minute-cadence
`TimelineView` left the insertion transition invisible after its expected end,
while the same view rendered correctly without that wrapper. Mode, phase,
visibility and planned-end preference changes restart only the date task.

Mac series and session bars use a one-second left-anchored width/reveal transition
for creation, growth, shortening and removal. Reduce Motion applies immediately.
The iOS presentation, timer engine, credited time and persisted schema stay the
same. Runtime verification is recorded separately from source review.


Mac renders the decorative bars in a retained Core Animation layer tree. Each
bar has its own local bounds and a position on the track. Its recorded and
planned portions have independent round ends. Changes animate from the visible
width, including when a second command interrupts the first. SwiftUI owns the
accessible hit regions and popovers. Removal retains the last painted extent
while it contracts to zero.

Mac and iOS/iPadOS source reviewers agreed on this scoped contract. A 30 FPS
capture of the running isolated Mac Demo verified insertion, extension,
shortening and removal: the left edge stayed at 4 pixels while widths changed
0 → 65 → 269 → 65 → 0 over approximately one second per action. This is Mac
presentation evidence; iPhone/iPad runtime behavior was not changed or visually
verified by this check. The date task derives each deadline from the current
wall clock so a long system sleep does not replay missed presentation ticks.

### 2026-12-07 — Animate History calendar record changes

Use the Flow timeline’s one-second ease-in/ease-out timing vertically for
calendar record insertion and removal. Keep the top edge fixed and clip the
content so text retains its size. Keep the current calendar visible during
a same-period data refresh so individual records can transition. Mac also
previews open record drafts; iOS keeps the existing sheet interaction.

### 2026-12-07 — Preview Production records in the wired iPhone beta

The separately signed iPhone beta can display a user-selected snapshot of the
Production Mac store. Each cold launch opens a fresh local working copy. Changes
made while testing stay in the beta sandbox. Refreshing the preview requires a
new export and transfer. The beta needs neither the Production App Group nor
CloudKit or APNs entitlements. See [CloudKit](CLOUDKIT.md).

### Cross-device mode changes for an existing iPhone Live Activity

With server notifications enabled on both devices, a committed Mac mode change
can update an existing iPhone Live Activity through ActivityKit APNs while the
phone app is suspended. The push carries the committed runtime version, mode
and timer interval. The extension keeps Task and Area presentation local.
CloudKit continues to own durable session synchronization. A push changes only
the presentation of the timer. Delivery depends on APNs and device eligibility.

### 2026-12-10 — Keep navigation and timer feedback consistent in 1.5.2

Accepted: iOS animates the page replacement after a horizontal swipe. Day
record activation requires a tap. History uses the shared Flow context label
and keeps aggregates grouped by Area identity. Stream motion and palette
changes travel left to right, including on Watch.

Mac Flow displays every distribution row and reuses the Habit completion chart
with live progress for today. Statistics keeps mounted charts during window
occlusion. Only matching period, day, boundary and calendar inputs can reuse
prior card contents while a newer revision loads. Exact revisions still govern
queries and calculations.

Committed Mac pauses, resumes and duration changes update the linked iPhone
alert schedule independently of Live Activity registration. Focus completion
uses the adjusted planned minutes. At 60 active minutes the completion and
hourly reminder coalesce. Longer plans retain the hour reminder, and a later
edit does not replay an elapsed reminder. See [Notifications](NOTIFICATIONS.md).

## Silent Mac Keychain operations — 2026-12-14

Accepted: even explicit Mac connector actions must use noninteractive Keychain
access. Keep the original notification identity and the existing Todoist migration
path. Legacy login keychain operations scope the Security framework's legacy UI
switch to one synchronous operation. Protected stores use a noninteractive
authentication context. Denied access must preserve existing credentials.

## Task input surface — 2026-12-11

Accepted: use one regular Liquid Glass surface for inline Task capture on
macOS and iOS 26+. Mac popovers use their native surface. Older systems retain
the previous presentation. Input, focus, suggestions and submission are unchanged.

## Single notification scheduler per installation — 2026-12-21

Accepted for 1.5.4. Supersedes the delayed local backup rule. With server
notifications enabled, only the service schedules ordinary alerts. Clients
persist and retry changes, including linked Flow endings and Task cancellations.
This trades offline availability for fewer stale alerts on disconnected peers.
With server notifications disabled, scheduling remains local. Watch keeps its
existing local behavior. See [Notifications](NOTIFICATIONS.md).

## Tasks swipe scheduling — 2026-12-24

Accepted for 1.5.5. Keep the 240 ms page transition independent of initial
row effects. Allow an additional 80 ms before follow-up Habit work after a
swipe. Retain the existing 180 ms debounce for ordinary changes and cancel
superseded requests. Skip past-only navigation when the last successful
request matches every input except dates. Initial reconciliation and revisions
from saves, imports or a new logical day still run. Only the Tasks day strip
opts into adjacent-day animation on iOS 18 and later.

## 2.0.0 isolated preview — 2026-12-25

Accepted for the preview. Evolve the 1.5.5 clients in place, targeting OS 26
on iPhone/iPad, Mac and Watch. Use native controls for selection and
retain platform navigation. Keep the app-owned timer independent of the
visible ribbon. Add independent Activities, daily Task Habits and optional
timer feedback. Convert legacy Optional work only on a private copy.
Preserve the 1.x store and schema. Production imports stay on the device.
The separate test service starts empty. See [Product](PRODUCT.md),
[Data model](DATA_MODEL.md) and [CloudKit](CLOUDKIT.md).

## Mac calendar controls and Activity column — 2026-12-25

Accepted for 2.0.0. Use native capsule selectors in the Mac toolbar for
periods and keep the date controls inside each calendar. History moves the
view picker to the right and keeps both focus and rest visible in Calendar.
Tasks and History animate the changing pages independently of the native
picker. History uses the availability of the requested presentation to
start its reveal, so fetching records alone does not trigger it. Same-period
calendar edits keep their own record transitions.

Mac Areas presents Habits as a Task subtype alongside other Tasks and puts
Activities in a separate column. This grouping preserves scheduling, IDs,
the stored column preference and existing mobile navigation.

Mac Activity creation accepts an emoji in the existing symbol string.
All clients display emoji and retain support for SF Symbol names. Activity
panel actions apply only to the interval shown when the action was offered.
Repeated starts and stale switches or stops leave the current interval intact.

## Timer activity shortcut and color transitions — 2026-12-26

Accepted for 2.0.0. Keep three segments in the Mac and iPhone/iPad focus
picker. A separate Activities button on their right replaces the timer type
menu above the countdown. Pressing the button shows the activity list
in place and clears the segment selection. A running or paused Flow
and an open Activity interval take precedence over any pending choice.
The history editor continues to select only focus contexts.

Use a single highlight per Task or Area change in the same focus session.
Blend neighboring colors without changing segment boundaries, the existing
first-minute transfer rule or the timing of mode changes. Button feedback
runs independently of commands. A change to the overtime deadline restarts
only the clock observer so that active button animations survive the change.
Respect Reduce Motion and avoid continuous
animation when idle.
