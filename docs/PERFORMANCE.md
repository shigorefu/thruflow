# Performance

## Evidence and scope

This document owns performance methodology and budgets. It distinguishes source
activity from measured cost: finding a periodic task does not establish its CPU,
GPU or battery contribution. Release delivery and signed-device evidence belong
in [Release](RELEASE.md); architecture belongs in [Architecture](ARCHITECTURE.md).

The modernization starts from commit
`26539954b69a648494926c6721d1fac62c38a330` on the maintainer-selected `1.5.1`
branch. The version remains 1.5.1. Earlier 1.5.0 publication is not inferred from
this branch name. Baseline and candidate measurements must identify their exact
commit and dirty diff, toolchain, hardware, OS, build flags and fixture.

## Source audit baseline — 2026-11-28

These are observed scheduling mechanisms at the starting commit, not measured
wakeups or an attribution of total application CPU.

| Owner | Starting activity | Scope / reason |
| --- | --- | --- |
| `ActiveFlowStore` synchronization | 2-second Combine timer | Foreground fallback in addition to persistence/import events |
| `ActiveFlowStore` display boundary | 1-second Combine timer while timer state exists | Non-published display date and Live Activity time boundary |
| Mac/iOS Statistics | 30-second visible refresh loops | Rebuild current report projections |
| `TaskReminderScheduler` | 60-second timer plus save/import/time events | Refill bounded local notification queue |
| `NotificationDeliveryRuntime` | 60-second retry timer | Retry pending remote transport work |
| `ConnectorStore` | 5-second foreground loop | Drain completion outbox; provider reads separately throttled |
| Watch timer, stream and Statistics | 1-second local `TimelineView` | Presentation updates; not an additional timer state machine |
| Mac/iOS Flow renderer | 30 FPS idle, 60 FPS active while permitted to draw | Existing product rendering contract; paused for inactive surface |
| Player and dashboard timelines | Local display schedules | Dial, progress, app-day boundary and moving timeline endpoints |

A 25 ms synchronization coalescing delay, 450 ms mode persistence debounce,
750 ms deferred startup reconciliation and search debounces are bounded one-shot
work, not continuous polling. Removing them solely to eliminate `Task.sleep`
would change their scheduling semantics without demonstrating a performance gain.

## Candidate scheduling changes

The working modernization incorporates the prior 1.5.1 candidate from `a24fb94`
via integration commit `41223a9`; later working-tree changes add the following
ownership. This is a source comparison, not a measured cost reduction.

| Process | Candidate mechanism | Retained work / limitation |
| --- | --- | --- |
| Active Flow reconciliation | Launch/foreground + relevant committed Flow saves, remote-store and completed import events | Coalesced version probe; immediate catch-up; no 2-second fallback |
| Flow semantic transition | Single replaceable adaptive/overtime deadline | Independent of view visibility; no global 1-second display clock |
| Flow dashboard aggregates | Data/command revisions + next relevant focused minute/logical day | Reuse immutable data; local dial/timeline clocks still render finer changes |
| Statistics | Visible card requests + committed revisions/clock/day boundary | Shared immutable input; only requested card calculations; CSV export reads separately |
| Reminder queue | Save/import/time events + nearest queue-capacity refill | Refill only when eligible reminders exceed capacity; earliest queued fire +31 seconds preserves Flow reserve |
| Notification transport | One-shot retry after failed readiness/replacement/network operation | Failed operations retain a 60-second retry delay; accepted idle state has no repeating retry |
| Connectors / Toggl | Explicit relevant action, coalesced worker until drained | Durable pending work waits for supported explicit delivery; no startup/foreground scans |
| Mac/iOS renderer and player | Native visibility-scoped 30/60 FPS and local display clocks | These are intentional visible presentation work, not eliminated clocks |
| Watch presentation | Existing local timelines | Watch-specific power/runtime behavior requires physical-device evidence |

`StatisticsCardRequest` retains a bounded shared input load across card-scroll
requests, but exposes cancellation when the report revision is replaced or the
feature becomes hidden. Stream cancellation and obsolete-result protection are
separate from stopping a non-cancellable underlying database operation.
Local save filtering uses entity identifiers when available; system notifications
without reliable details conservatively invalidate. This avoids claiming perfect
row-level incremental updates or zero queries for every unrelated OS event.

## Comparable measurements

Use a Release build with signing disabled where appropriate. Use a disposable
persistent store when measuring launch or database work; Debug-only demo schemes
are appropriate for interaction QA but cannot stand in for a Release performance
fixture. Never benchmark experimental operations against a user's store.

For each baseline/candidate pair:

1. Hold hardware, OS, power source/mode, display refresh, window size, locale,
   animation settings, network and fixture constant. Record thermal state and
   connected debugger/profilers. Warm up before steady-state measurement.
2. Measure minimized idle, static visible screen, timer without Flow animation,
   animated Flow at 30/60 FPS, report navigation and a representative large store.
   Repeat each scenario at least three times and keep the raw samples.
3. Report wall duration, process CPU time and average CPU, peak/steady RSS,
   wakeups, GPU/energy data, launch/navigation latency and hitches when available.
   Average CPU is `100 × delta process CPU seconds / elapsed wall seconds`;
   one fully occupied CPU core corresponds to 100%. Do not compare this with
   percentages normalized across every machine core.
4. Capture report projection/database counts and network requests as well as UI
   timing. Moving a query to an actor does not reduce total work by itself.
5. Compare medians and sample spread. Separate deterministic operation-count
   regressions from noisy machine-dependent timing. Missing Instruments or
   physical-device data stays unverified.

Use Instruments Time Profiler for stacks, SwiftUI for invalidations, Allocations
and Leaks for lifetime, and Energy Log / GPU tools for rendering cost. Process RSS
is physical memory evidence; reserved VSZ is not memory consumption. A process
CPU sampler cannot establish GPU utilization, Energy Impact or battery life.

## Read-only macOS sampler

`scripts/performance_sample.py` samples an already-running, explicitly identified
process. It never launches the app or chooses/mutates a store. The operator must
establish the isolated Release fixture and actual scenario first. Example:

```sh
python3 scripts/performance_sample.py sample \
  --pid 12345 --executable /absolute/path/ThruFlow.app/Contents/MacOS/ThruFlow \
  --scenario static-flow --fixture isolated-empty-store \
  --settings 'ja/dark/1280x800' --machine 'M4-Air-16GB' \
  --revision EXACT_COMMIT_AND_DIFF --instrumentation none \
  --seconds 60 --interval 1 --warmup 15 --output /tmp/baseline.json

python3 scripts/performance_sample.py compare \
  /tmp/baseline.json /tmp/candidate.json --budgets /tmp/approved-budgets.json
```

Replace the example PID/path and provenance with the real values. Output retains
executable hash, process identity, OS, provenance, raw samples and derived metrics.
The sampler uses cumulative kernel user/system CPU time, sampled RSS and physical
footprint. Sampling can miss short memory/CPU peaks and does not measure GPU,
energy, individual database queries or network requests. Keep sampling overhead
consistent across both runs.

Comparison fails for unmatched scenario, fixture, settings, machine, Release
configuration, instrumentation or sampling cadence/duration. The budget JSON maps
metric names to an approved absolute allowed increase over baseline, for example
`mean_cpu_percent` in percentage points and `peak_sampled_rss_bytes` in bytes.
Calibrate and approve those tolerances on repeated paired runs before treating a
comparison as a release gate. No universal performance pass is implied by the
sampler's unit tests. Existing CI discovers its regression tests through
`python3 -m unittest discover -s scripts/tests -p 'test_*.py'`.

## Available observations — 2026-11-28

The host was identified as Apple M4, 16 GB, macOS 27.2.1. These observations
are limited to their named binary/scenario; they are not a paired final-diff
benchmark and do not establish the provisional targets.

| Source / scenario | Observation | Limit |
| --- | --- | --- |
| Imported prior 1.5.1 Production candidate, open Flow | 24.575% mean CPU over 15.015 seconds (3.69 CPU seconds) | Historical installed process, not the new modernization executable |
| Same old Production process, later Activity Monitor view | 25.9% instantaneous CPU, 0.0 GPU at observation | A snapshot; cannot infer average GPU, energy or a before/after improvement |
| Earlier isolated demo minimized running test | 20.055% before, 4.331% after; paused 0.250% | Historical approximately 12-second demo runs recorded in Development and QA; different fixture from Production |

The approximately 24% Production observation is the unresolved motivation for
further profiling. Source polling is a candidate contributor, but total CPU
attribution requires stack/render/query measurements. No source-only diagnosis
establishes that polling explains this load or that the new implementation fixes
it. Current paired Release measurements and full physical-device integration
coverage remain required before declaring modernization complete.

## Initial budgets

The MacBook Air M4 CPU targets below come from the modernization requirement.
They are provisional acceptance targets, not established measurements. Validate
on that hardware before revising or declaring them achieved.

| Scenario | Provisional mean process CPU |
| --- | ---: |
| Minimized, no active timer | ≤ 0.2% |
| Static visible screen | ≤ 0.5% |
| Timer, Flow animation disabled | ≤ 1% |
| Flow at 30 FPS | ≤ 5% |
| Flow at 60 FPS | ≤ 8% |

Budgets for other resources require a paired baseline and device-specific
calibration. Until calibrated, use the following review gates rather than
inventing measured thresholds:

| Resource | Acceptance / measurement gate |
| --- | --- |
| Memory | No retained feature instances after dismissal; compare steady and peak RSS on the same fixture |
| Wakeups | No recurring feature work with no subscriber or deadline; inspect wakeups with Energy Log |
| GPU and energy | Preserve 30/60 FPS contract and do not trade CPU reduction for a measured energy/GPU regression |
| Launch/navigation | Compare cold/warm launch and repeated navigation p50/p95; no eager startup of unused modules |
| Main thread | No database-wide projection in `body`; investigate work exceeding a frame (16.7 ms at 60 Hz, 33.3 ms at 30 Hz) |
| Hitches | Record missed-frame/hitch metrics for the same interaction and refresh rate |
| Network | No periodic remote requests without pending work or an explicit provider freshness policy |
| Database | No steady idle fetch loop without a documented recovery requirement; measure queries per action |
| iPhone/iPad | Calibrate on a named physical device; include foreground, background, Low Power Mode and memory pressure |
| Watch | Calibrate on a named physical Watch; include wrist-down/inactive rendering and complication/system refresh limits |

Simulator and macOS measurements cannot establish iOS or watchOS resource
budgets. Do not relax correctness, persistence, notification reliability or
cross-device synchronization to meet a resource target.

## Regression policy

A scheduling change needs deterministic tests for event relevance, latest-result
protection, cancellation and deadline replacement. A memory claim needs observed
release or allocation evidence. A concurrency claim needs compiler diagnostics,
relevant race scenarios and, when available, runtime tools; text searches do not
prove absence of races or leaks. See [Testing](TESTING.md).

Retain any necessary periodic safety path with its owner, frequency, visibility
scope and justification. New polling must explain the missing event/deadline and
include a reproducible before/after comparison. Update this document with actual
measurements and limitations before making a performance improvement claim.
