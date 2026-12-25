# Testing

This guide owns verification selection and the limits of each kind of evidence.
Commands for unit tests and Release builds remain in
[Contributing](../CONTRIBUTING.md), [AGENTS.md](../AGENTS.md) and
[Release](RELEASE.md). Isolated QA stores are described in
[Development and QA](TECHNICAL_PLAN.md). Performance scenarios and measurement
rules live in [Performance](PERFORMANCE.md).

## 2.0.0 preview verification — 2026-12-25

The Mac and iOS/iPadOS reviews agreed on the shared player, idle selection,
explicit start and stop, stale-window protection, exclusive Task and Habit
groups, and private copy versus in-memory test workspace. Watch uses its
existing mode navigation. All five locales were reviewed for changed copy.

- The Mac suite passed 769 tests in 81 suites, excluding screenshot release
  fixtures. The repository, notification service and workspace suites passed
  44, 70 and 1 Python tests respectively. Architecture and review routing passed.
- Release built for local Apple silicon Mac and for generic iOS with Watch
  and extensions. The local Mac signature omits App Groups and iCloud.
- Mac checks covered choosing Sleep at zero, Play, Stop, returning to Flow,
  activity switching and history. Reopening the imported generation kept the
  same marker. The original export matched byte for byte, SQLite quick_check
  succeeded and the separate server still had zero workspace rows. A separate
  temporary server exercised two Swift clients and revision conflicts.
- Inspected the player on iPhone 17, iPad Pro 11-inch and Watch SE 40 mm
  simulators. Physical devices, delivery, widget sharing, VoiceOver playback,
  power use and cross-device synchronization remain unverified.

## Choose evidence for the change

| Change | Required evidence |
| --- | --- |
| Pure projection or domain policy | Swift Testing regression cases with fixed dates, calendar and value inputs |
| Async feature state | Relevant/irrelevant event cases, cancellation, stale-result rejection, repeated activation and error recovery |
| Deadline scheduling | No deadline when idle; earliest relevant deadline; replacement/cancellation; past deadline; wake/clock change reconciliation |
| Persistence/model changes | Full unit suite with isolated containers, rollback/history/identity checks and migration compatibility; live CloudKit schema gate when applicable |
| Platform UI / command wiring | Mac and iOS counterpart source review, Release builds, native interaction/size-class checks; include Watch/widgets when consumed |
| Connectors/notifications | Injected transport tests plus signed-device/provider validation; preserve offline/outbox retry and idempotency |
| Architecture enforcement | Run the repository's architecture checks and their regression tests; review dynamic dependencies manually |
| Performance | Reproducible paired Release measurements with raw evidence and device-specific limits |

Use `ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)`
for unit fixtures. Supply the shared schema through
`AppModelContainerFactory.schema`. No test should delete or repair a user's
persistent store. Explicit timestamps and injected clocks are preferable to
long real sleeps. For task tests, control event delivery and completions so
cancellation and ordering assertions are deterministic.

## Existing starting points

- `ThruFlowTests/Runtime/AppRefreshScheduleTests.swift` covers shared scheduling
  boundaries; `FlowEventSynchronizationTests.swift` covers event-driven Flow
  reconciliation; `StatisticsCardRequestTests.swift` covers independent cards.
- `ThruFlowTests/Statistics/StatisticsPresentationCacheTests.swift` covers
  filter/calendar/day-boundary cache identity and independent report sections.
- `ThruFlowTests/Flow/FlowTests.swift` covers shared timer behavior;
  `FlowModePersistenceTests.swift` covers ordered deferred mode persistence.
- `ThruFlowTests/Flow/FlowRetainedRibbonTests.swift` covers retained motion and
  lifecycle inputs; `FlowPaletteTransitionTests.swift` covers palette sequencing.
- `ThruFlowTests/History/HistoryPeriodReportTests.swift` covers shared report
  preparation and related-model invalidation. Calendar/live-rest clock cases
  belong with the History projection regressions.
- `ThruFlowTests/Tasks/TaskReminderDeliveryTests.swift` and
  `NotificationDeliveryRuntimeTests.swift` cover notification ownership/transport.
- `ThruFlowTests/Connectors/ConnectorStoreTests.swift` covers injected connector
  behavior. `ConnectorKeychainTests` exercises reads, migration and removal
  with synthetic credentials. Real provider authorization uses a separate signed check.
- `scripts/platform_review.py` maps changed source paths to counterpart entry
  points and suggested tests. Its report is a review starting point, not a
  proof of parity or an executable behavioral test.

Preserve suite names used by existing Xcode selectors. The Xcode synchronized
source folders and target exclusions determine whether a test or platform file
actually compiles; inspecting a source file alone does not establish membership.

## Lifecycle acceptance scenarios

For a new or changed feature, verify mount → load → visible updates → hide →
cancel → remount. A late result from a cancelled or replaced request must not
publish into the current state. Repeated mounting must not duplicate subscriptions
or queries. Unrelated saves/events must not invalidate an independent projection.

For Tasks and Statistics, test a warm revisit, a local or imported change while hidden,
a logical-day rollover and a partially loaded report. Check that revisiting identical
inputs skips rebuilding, that missing cards load, and that cancelled requests cannot publish.
Exercise the native sidebar, phone tabs and tablet layout with Demo data.
`FlowProgressReconcilerTests` covers segmented and legacy records, excluded
sessions and segments, separate Task and Area ownership and repeated reconciliation.
`TodoTests` checks that imported duplicate Habit occurrences retain their history.
`OrphanTodoReconcilerTests` exercises conflicting Area evidence, a later history
import and duplicate Habit occurrences exposed by reattachment.
`ProductWidgetSnapshotTests` covers a custom logical day in a non-UTC time
zone, recent segments of older sessions, unsegmented legacy sessions, scoped
and unknown change notifications, and cancelled or superseded reads.
The Mac Flow UI suite samples ribbon pixels across successive frames and before
and after the first credited minute. It also checks the visible stream's
accessibility value. On a multi-display Mac, the test locates the stream from
its accessibility frame and crops the capture from the display containing it.
Only ribbon pixels contribute to the motion and colour assertions. A hosted
view test covers the accessibility value in both break modes.

For Flow and deadlines, cover focus/break transitions, pause/resume, overtime,
foreground after sleep, wall-clock/time-zone change and restored persisted state.
Preserve the existing rule that reaching the focus deadline does not finish the
user's focus automatically. For notification refill, retain nearest pending
reminders, cancellation and retry behavior under a transient read failure.

Use one temporary QA application and one test runner at a time. Stop only task-
owned processes. Do not start competing Xcode builds from reviewers. Report
actual test counts/results and failures; source agreement and successful builds
cannot stand in for native touch/keyboard, battery or sync verification.

### Seven-screen parity acceptance

Use the same isolated fixture on Mac and iPhone/iPad. Preserve platform-native
navigation, commands and accessibility identifiers; record intentional native
differences and unavailable scenarios. The table describes required checks,
not results already obtained for the current diff.

| Screen | Scenarios |
| --- | --- |
| Flow | Empty fallback and immediate zero-Block motion; first credited minute's Area colours; palette/Task switch; pause/resume, rest memo and overtime; viewport, scene/window and Reduce Motion suspension; return without a phase jump; timer continues under sheets and while hidden. |
| Tasks | Warm calendar return, retained selected date/filter/composer draft, hidden local/import change and app-day rollover; no hidden query/materialization/display deadline; common completion/reschedule commands. |
| History | Same Task/Area totals from one report; segment/Habit identity; linked Area/Project/Task edits; global search; live-rest catch-up on revisit and current editor draft seed; minute updates only for rendered live rails/durations; no static/aggregate idle deadline; hidden cancellation and stale-result rejection. |
| Areas | Empty/active/archive groups, reordered groups/Areas, completed-last Projects, retained native list/board/scroll state after a warm return, matching-revision reuse, retained selection/editor and compact/regular board transition; no hidden data source or reveal work. |
| Statistics | Exercise partial results, the four-entry cache, viewport demand, filter/calendar/day-boundary changes, cancelled requests and export. On iPad, open Settings and Connectors over a populated report and verify the same charts remain visible beneath each sheet and after dismissal. |
| Settings | Shared preferences, Chinese variants/restart notice, calendar/day boundary, active Flow blocks reset, reset failure/success completion and onboarding replay; local state remains section-owned. |
| Connectors | Independent provider rows, serialized busy state, mapping draft, toggle/import/disconnect commands and confirmation; dismissal during work; imported Tasks/history preserved; no navigation-triggered network request. |

On iOS 17, check initial compact detail, sidebar selection, tab-bar visibility,
native Back/sidebar affordances and repeated compact/regular transitions with an
open draft. On iOS 18+, exercise the sidebar-adaptable tab hierarchy. Compare the
icon and label positions of Connectors and Settings with the destination rows
in the expanded iPad sidebar. Open and dismiss each sheet and confirm that the
selected destination is retained. Test scene activation, backgrounding and
coverage by Settings, Connectors and the onboarding editor. Watch
Canvas and snapshot/Live Activity consumers need regression review when shared
APIs change; an embedded Watch build alone is not a device check.

Record final client verdicts and actual Release/test/device evidence separately
from this checklist in [Release](RELEASE.md) and [Performance](PERFORMANCE.md).

## CI scope and limits

The existing workflow classifies Markdown-only changes, validates platform review
routing, runs `python3 scripts/check_architecture.py` and Python/server tests, then
builds/tests Apple targets when needed. The checker enforces narrow lexical
imports and snapshot-extension construction rules, including the one named
existing UIKit adapter exception; see [Performance](PERFORMANCE.md).
Static checks are useful only for rules they can reliably recognize. An import
allowlist cannot prove absence of cycles through runtime values, leaks, actor
races or performance regressions. Keep those claims bounded to the specific
checks and runtime evidence collected.

Signed CloudKit exchange, EventKit/OAuth permissions, APNs delivery, widgets,
Live Activities and physical Watch integration remain explicit release gates.
When unavailable, record them as unverified in [Release](RELEASE.md) rather than
relabeling an unsigned build as successful integration validation.
