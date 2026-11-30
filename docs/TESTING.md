# Testing

This guide owns verification selection and the limits of each kind of evidence.
Commands for unit tests and Release builds remain in
[Contributing](../CONTRIBUTING.md), [AGENTS.md](../AGENTS.md) and
[Release](RELEASE.md). Isolated QA stores are described in
[Development and QA](TECHNICAL_PLAN.md). Performance scenarios and measurement
rules live in [Performance](PERFORMANCE.md).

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
