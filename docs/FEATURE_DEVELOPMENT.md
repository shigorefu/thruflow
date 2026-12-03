# Feature development

A feature is an ownership boundary inside the existing synchronized source
folders. It does not require a new framework, global store or dependency. Use
[Architecture](ARCHITECTURE.md) for dependencies, [Testing](TESTING.md) for
verification and [Performance](PERFORMANCE.md) for resource evidence.

## Module template

```text
Shared/Domain/Logic/<Feature>/<Feature>Projection.swift
Shared/Application/<Feature>/<Feature>Request.swift
Shared/UI/<Feature>/<Feature>Card.swift        (only genuinely shared UI)
Platforms/macOS/Features/<Feature>/...
Platforms/iOS/Features/<Feature>/...
ThruFlowTests/<Feature>/<Feature>Tests.swift
```

Before adding files, specify the user action, immutable input/output, owning
command, relevant invalidation events, request/cache identity, visibility and
cancellation policy. Include Mac and iPhone/iPad entry points, intentional native
differences and Watch/widget consumers. Add actual boundaries to
`scripts/platform_review_map.json`; inspect Xcode membership and platform guards.

Keep calculations in pure domain projections. Read committed data in an actor
with its own context and pass immutable values across actor boundaries. Never
pass live SwiftData models or a UI `ModelContext` to detached work. Application
state publishes only the smallest result the feature renders. Commands continue
to use existing shared editing/persistence operations.

Save-event adapters must use immutable saved identifiers. Never dereference a
notification sender or managed objects after queue/executor delivery: the posting
context may already have been released. Use `PersistenceChangeScope` for the
existing safe entity-level filter and conservative missing-detail behavior.

Subscribe only to relevant events; an event is an invalidation hint, not the
record payload or a reason to recompute every feature. Match affected entity
identities/revisions and report filters. Scope request/cache keys to every input
that changes the result, including calendar, app-day boundary and data revision.
Coalesce repeated relevant events and reject stale completions. A missing event
source calls for a documented recovery policy, not a new global tick.

### Existing screen patterns

Use the [seven-screen ownership table](ARCHITECTURE.md#screen-data-and-card-ownership)
before adding a source or cache. Flow's window-owned card state exposes separate
values to independently observed subviews; `IOSFlowDashboardData` owns its
active-only queries and scheduling separately from native sheet/viewport state.
Areas prepares ordered groups and
project children in its query adapter. History's `HistoryPeriodReport` prepares
Task and Area breakdowns together; calendar projections use the same scoped
records and an explicit reference date when unresolved rest changes with time.
Settings sections and connector provider cards retain their own presentation
state while using existing shared commands.

Do not put a duplicate query in every card. Keep a single data source for the
feature/scope, then derive only demanded card values. Model-backed projections
that remain on MainActor must be computed outside `body` and cached by their
complete input. A filter or editor presentation must not rebuild unrelated
cards. Query lifetime and retained editor state are separate concerns: remove
the hidden query child while retaining the workspace and draft.

## Independent card example

The following is a development example, deliberately absent from production
navigation. It counts unfinished Tasks from immutable inputs. The data adapter
would read committed Tasks and map to `TaskCountInput`; it must reuse existing
Task eligibility semantics for a real feature. No new persisted fields or
product rule is implied by this example.

```swift
// Shared/Domain/Logic/Example/TaskCountProjection.swift
struct TaskCountInput: Equatable, Sendable {
    let isFinished: Bool
}

struct TaskCountProjection: Equatable, Sendable {
    let count: Int

    init(tasks: [TaskCountInput]) {
        count = tasks.reduce(0) { $0 + ($1.isFinished ? 0 : 1) }
    }
}
```

The sample consumes an injected, card-specific invalidation stream. Its caller
owns the bridge from relevant committed Task changes; it does not subscribe the
card to every app event. Each activation gets a generation so a previous
activation cannot publish after a newer one starts. The loader is injected for
tests and must honor cancellation where possible.

```swift
// Shared/Application/Example/TaskCountCardState.swift
import Observation

@MainActor @Observable
final class TaskCountCardState {
    private(set) var projection: TaskCountProjection?
    private(set) var failed = false
    private var generation = 0

    func run(
        invalidations: AsyncStream<Void>,
        load: () async throws -> TaskCountProjection
    ) async {
        generation += 1
        let request = generation
        await reload(request: request, load: load)
        for await _ in invalidations {
            guard !Task.isCancelled, request == generation else { break }
            await reload(request: request, load: load)
        }
    }

    private func reload(
        request: Int,
        load: () async throws -> TaskCountProjection
    ) async {
        do {
            let value = try await load()
            guard !Task.isCancelled, request == generation else { return }
            if projection != value { projection = value }
            failed = false
        } catch {
            guard !Task.isCancelled, request == generation else { return }
            failed = true
        }
    }
}
```

The host retains one state instance with `@State`, supplies a bounded event
stream and loader, and runs it from `.task` on the card. Removal cancels that
structured task; stream termination must also uninstall its underlying observer.
If navigation retains the view, key the task to explicit visibility and return
without calling `run` when hidden. Keep recoverable error presentation local;
production loading/error/accessibility strings need all five supported locales.

```swift
// Shared/UI/Example/TaskCountCard.swift
import SwiftUI

struct TaskCountCard: View {
    let projection: TaskCountProjection

    var body: some View {
        Text(projection.count, format: .number)
            .monospacedDigit()
    }
}
```

Mac and iOS wrappers choose native card chrome and accessibility context. They
inject the same value projection and keep local selection/expansion state. A
static count needs no timer; an unrelated Flow tick does not invalidate it.
Add a shared card only when the same layout is useful to both clients.

```swift
// ThruFlowTests/Example/TaskCountCardTests.swift
import Testing
@testable import ThruFlow

struct TaskCountProjectionTests {
    @Test func countsOnlyUnfinishedInputs() {
        let result = TaskCountProjection(tasks: [
            TaskCountInput(isFinished: false),
            TaskCountInput(isFinished: true),
            TaskCountInput(isFinished: false)
        ])
        #expect(result.count == 2)
        #expect(TaskCountProjection(tasks: []).count == 0)
    }

    @MainActor @Test func finishedStreamLoadsOnceWithoutPolling() async {
        let state = TaskCountCardState()
        let events = AsyncStream<Void> { $0.finish() }
        var loads = 0
        await state.run(invalidations: events) {
            loads += 1
            return TaskCountProjection(tasks: [])
        }
        #expect(loads == 1)
        #expect(state.projection?.count == 0)
        #expect(!state.failed)
    }
}
```

These snippets are a template, not a compiled feature or a claim of executed
tests. A real implementation also tests a relevant update, cancellation during
load, out-of-order generations, observer removal, failure/retry, repeated mounting
and absence of a refresh on irrelevant events. Use controlled continuations or
an injected clock rather than wall-clock sleeps.

## Completion checklist

- Keep state, subscriptions and projection lifetime local to the feature;
  initialize only when the consumer needs them.
- Call shared commands for mutations and emit invalidation after successful save.
  A cancelled request or failed save cannot publish success or trigger export.
- Treat app-day, clock and time-zone changes as explicit inputs. Use the shared
  scheduling policy rather than a copied midnight/minute calculation.
- Build both clients, run meaningful regressions and record counterpart verdicts.
  Check snapshot consumers if the shared API changes.
- Measure added queries, requests, CPU and memory using the paired Release
  protocol. Update the owning specifications and decision record when behavior
  changes. Report unavailable runtime evidence explicitly.

## Returning to a feature

Keep prepared output with the window when navigation can remove its view.
Validate the complete input key before starting a read. A cached Statistics card
satisfies its own request even if other cards have never been opened. Tasks keeps
its query validation on the visible screen and skips rebuilding a matching calendar.
History retains bounded records/projection caches, including exact search input
and linked-model revision. A rendered live-rest duration/rail uses a visible
minute deadline; static rows refresh on activation/input and aggregate-only
reports need no clock. On iOS 17,
retain the same split/detail/tab hierarchy across size-class changes; on iOS 18+
retain the sidebar-adaptable tab hierarchy. Viewport helpers must support the
minimum deployment version without turning hidden animation on as a fallback.
Areas retains its already presented native list/board while detaching hidden
query/reveal work. Reattaching a query with the same complete revision must not
replace cached records. Clearing a loaded native subtree during a tab switch
loses the reuse benefit even when its model snapshot survives.
When evaluating this pattern, include the first click and repeated visits in a
Release sample. Steady-state measurements answer a different question.
