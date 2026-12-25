# Performance

## 2.0 preview

The main Mac and iOS stream uses retained Core Animation layers. Cached
paths move by translation. Changes to palette, progress or focus mode can
rebuild geometry. Viewport and window visibility govern motion independently
of timer correctness. Activity elapsed time uses the system timer text
style from the stored start date. Button feedback is event driven.

No paired 1.5.5 versus 2.0 energy or CPU measurement is recorded yet.
Earlier Metal and timeline measurements below apply to their named builds.

## iPhone Tasks day swipes — 2026-12-24

Compared 1bc792e with 1.5.5 (22) on the iPhone 17 simulator running iOS 27.3.
Both used Release optimization with DEBUG enabled for the same isolated Tasks
screenshot fixture. XCTest dragged horizontally between 82% and 18% of the
screen width at 48% height, then reversed. After one warm-up pair, the
largest gaps between frames in each simulator recording were as follows.

| Direction | 1bc792e (ms) | 1.5.5 (ms) |
| --- | --- | --- |
| Today to tomorrow | 117, 99, 71, 106 | 60, 62, 65, 70 |
| Tomorrow to today | 55, 30, 31, 33 | 35, 39, 47, 42 |

The first forward swipe still had a 135 ms recording gap (96 ms before).
Recordings include capture overhead and can omit unchanged frames. The
forward repeats improved in this sample. Neither the return direction nor
CPU time showed a consistent gain. Verify first-use and repeated swipes
with Instruments on a physical iPhone before drawing frame-rate conclusions.

## Investigating a Mac timer-start spike

With the signed Release app open on Flow and its timer stopped, run the
following from the repository root. Use a new output path for each recording.
Press Start after Instruments reports that recording has begun.

```sh
python3 scripts/profile_mac_flow_start.py /tmp/flow-start.trace --pid "$(pgrep -x ThruFlow)" --seconds 20
```

Use the PID of the intended executable if several copies are open. The same
command without `--pid` analyzes an existing trace. Open the trace in
Instruments to inspect the call tree, filtered to the first two seconds after
`MacFlowStartPressed`. The report lists executing frames and the closest
symbolized ThruFlow caller in each sampled stack. Signpost intervals report
elapsed time, which can include waiting. The first-frame marker is emitted
after command-buffer submission. GPU completion and display presentation
are outside that measurement.

In the signed Mac app, `DotsFullProjection` marks the launch-time Dots
database read and `DotsIncrementalProjection` marks a read for changed days.
Capture after launch work has settled to separate it from pressing Start.
Starting a fresh session should produce no Dots read of its own. For the
incremental path, finish a session with credited time and capture past the
one-minute coalescing delay.

For repeatable CPU measurements, run the following **separately** from
Instruments, builds and tests, on an unlocked Mac desktop:

```sh
python3 scripts/run_mac_startup_benchmark.py --output /tmp/flow-start-cpu.json
```

The diagnostic Release build uses a separate bundle identifier and the
in-memory demo fixture. Each repetition launches a fresh process, starts
the timer through its real button, and measures process CPU from Mach
counters. Compare the median CPU seconds in the first two seconds, maximum
rolling one-second CPU within the first five seconds, and average CPU over
seconds 5–30. Keep the machine, visible window size, power state and fixture
constant across revisions. Record several baseline runs to establish normal
variation before choosing a regression threshold. Production captures include
the user's store and live services. The demo uses no-op widget and
notification delivery, so its startup numbers cannot quantify the Production
widget cost. Use the signed app trace to investigate that path.

Compare two completed reports with the same diagnostic configuration:

```sh
python3 scripts/run_mac_startup_benchmark.py --compare /tmp/baseline.json /tmp/candidate.json
```

The comparison prints the median and difference for each metric. Adding
`--margin METRIC=DELTA` turns an explicitly chosen allowable increase into
an exit-status check. Keep the raw reports for checking individual runs.

On 2026-12-04, three fresh launches of the diagnostic fixture on the M4
produced 0.323, 0.307, and 0.331 CPU-seconds in the first two seconds. The
median rolling one-second peak was 20.67% and median steady CPU was 9.69%.
These figures establish a local reference for this fixture.

## Mac Flow window CPU investigation — 2026-12-04

The baseline was commit `9fa373b`, built with the normal signed `ThruFlow`
Release scheme in Xcode 27.2 and launched with the existing Production store.
The MacBook Air M4 (16 GB, macOS 27.2.1, AC power) showed the Japanese Flow
screen in a 1,417 × 923 point window. With Play available and the timer
stopped, the application used **28.53% mean process CPU** over 26.08 seconds.
The highest sampling interval was 30.24%. Intervals required the same
foreground window at both endpoints. CPU is cumulative user plus system time
as a percentage of one core.

A separate stack sample on this process showed the stream's SwiftUI animation
timeline entering view-graph updates, display-list rendering and Core Animation
commits. These paths ran between countdown ticks and also with the timer
stopped. The Mac presentation now submits the existing ribbon shader from a
MetalKit view. SwiftUI supplies changes to the palette, mode, timer phase and
visibility. The frame callback updates motion and reaction inputs directly.

### Signed Production measurements with the display unlocked

The signed Release executable `dfed65d408d8` used the Production CloudKit
entitlement and existing store on the same M4. The four measurements used
one process and the same 1,138 × 579 point window. CPU is derived from
kernel process counters. The window stayed in front throughout each reported
interval. Each steady-state sample began after a five-second settling period.

| Timer state | Screen | Measured seconds | Mean CPU | Highest approximately one-second interval |
| --- | --- | ---: | ---: | ---: |
| Running | Flow | 60.80 | 10.80% | 20.02% |
| Running | Tasks | 30.33 | 3.73% | 5.54% |
| Stopped after saving | Flow | 30.37 | 4.04% | 4.45% |
| Stopped after saving | Tasks | 30.42 | 0.007% | 0.05% |

Switching to Tasks lowered CPU with either timer state. On Tasks, running the
timer added about 3.73 percentage points compared with the stopped state.
The earlier 28.53% baseline used a different window size and a stopped timer,
so an exact before/after improvement for active Production use is unmeasured.

In a separate seven-second stack sample with Tasks selected and the timer
running, the app evaluated `MacOSFlowMenuBarLabel.menuTitle(now:)`. AppKit
updated the status item and redrew its snapshot (`NSStatusItem` and
`NSStatusBarButtonCell`). No native ribbon draw appeared in that sample.
This identifies work outside Flow without assigning the entire 3.73% to it.

An additional check kept the timer running on Flow and used a 1,138 × 469
point window for both samples. At the top of the dashboard the whole 215
point ribbon was visible and CPU averaged 11.10% over 20.72 seconds.
Scrolled to the bottom, the ribbon had zero intersection with the viewport
and CPU averaged 5.14% over 30.35 seconds. Scrolling also changes the
visibility of neighboring dashboard content, so the 5.96 point difference
includes that content. The original scroll position and window size were
restored after the two measurements.

A separate capture started before one press of Play on Flow. Process CPU
averaged 4.01% over the preceding two seconds, 88.93% in the first second
after Play, 35.24% in the second and 11.94% in the third. It averaged
11.64% at 5–10 seconds and 11.60% at 20–30 seconds. The sampler targeted
50 ms intervals and bracketed the accessibility press. The 250 ms peak in
the first five seconds was about 119% of one core. These timings establish
the duration of this start burst.

A subsequent Time Profiler recording on the signed, instrumented Production
Release (executable SHA-256 prefix `7a568e8b8b03`) captured a fresh Start on
the same Mac. The store start interval took 37 ms, including 13 ms in the save.
Notification scheduling returned after 6 ms, with asynchronous system callbacks
continuing afterward. The first active frame was submitted 110 ms after Start.

Of 986 sampled process stacks in the two seconds after the button press,
267 (27.1%) included `ProductWidgetProjectionActor.dotsSnapshot`, which read
session status and segments. Another 148 (15.0%) included
`ActiveFlowStore.reconcilePersistenceIfNeeded`. The Metal draw method
appeared in 21 (2.1%). These inclusive stack frequencies can overlap. They
identify widget data projection and persistence reconciliation as candidates
for a paired optimization experiment. The CPU percentages above come from a
separate, unprofiled start.

After changing Dots scheduling, a signed Production Release on the same Mac
(executable SHA-256 prefix `5d6fc0ef3964`) emitted one
`DotsFullProjection` at process launch (698 ms elapsed). Start was pressed
9.8 seconds later. There was no Dots projection between Start and Stop
66 seconds later. Of 1,310 sampled stacks in the two seconds after Start,
491 (37.5%) included `ActiveFlowStore.reconcilePersistenceIfNeeded`.
A second trace of the same process showed one `DotsIncrementalProjection`
after the credited session, approximately 60 seconds after Stop. It took
5.1 ms elapsed. The two traces verify when the Dots work ran; the remaining
persistence work was observed independently of it.

In a separate unprofiled run of the signed build with the date-jump guard,
the 1,138 × 579 window was foreground and exposed at both endpoints. Mean
process CPU was 16.85% in the preceding two seconds, 54.48% in the first
second after Start, 33.55% in the second, 10.05% in the third, and 10.11%
over seconds 5–30. The earlier start measured 88.93% in its first second,
with a 4.01% pre-start baseline. Each is one real-store observation under
different background load. A repeatable CPU reduction cannot be inferred
from that difference. The tested interval ended with the timer stopped.

A separate optimized 800 × 220 point synthetic stream fixture ran with a fixed
three-colour palette, one Block and four past sessions. With the screen locked
and the window failing the visibility check, the original active stream still
executed 924 phase callbacks and averaged 6.64% process CPU in 15 seconds.
The native host executed zero callbacks and averaged 0.04% in the corresponding
interval. This comparison covers suspension of a hidden presentation.

On the M4, native offscreen images differed from the original SwiftUI shader
output by at most 1/255 per colour channel across both appearances, three
stages of palette reveal and two backing scales. The pipeline and pixel tests
passed. The final Mac suite reported 687 tests passed and one mounted
accessibility test failed. The same accessibility lookup failed on the
unmodified baseline while the desktop was locked. The iOS Release build,
including the embedded Watch app, passed.

### Mac timeline mode changes — 2026-12-05

A native macOS reproduction showed an inserted bar still invisible after
1.5 seconds inside a minute-scheduled SwiftUI TimelineView. Moving the bar
outside the clock container restored interpolation. A capture of the actual
Mac Demo window then exercised Start, Short → Deep, Deep → Short and Discard
in one session. ScreenCaptureKit sampled the timeline region at 30 fps.

In the sampled row, the blue bar grew from zero to 65 pixels, extended to
269, contracted to 65, and disappeared. The visible left edge stayed at the
same x coordinate throughout. Zoom, scale and window length affect pixel
counts. These observations verify movement on this fixture. They do not
measure process CPU or establish a frame-time threshold for Production data.
The local recording is in `DerivedData/QA/FlowTimeline-Dec05/timeline.gif`.

A follow-up at a nonzero bar origin exposed a clipped short bar and a square
moving edge in the original renderer. The final native renderer was exercised
in the optimized Release configuration with in-memory Demo fixture hooks.
ScreenCaptureKit requested 60 fps and delivered 618 samples in the four-action
run. The detected left edge stayed at x=145 while widths changed
0 → 64 → 267 → 64 → 0 pixels. Across the middle of each transition, the outer
edges at a row near the top were inset by a median of 4–5 pixels on the left
and 4 on the right relative to the center row. The largest single-frame movement
was 8 pixels. The longest interval between measured edge changes in the middle
of each movement was 19.3, 18.7, 20.1 and 19.2 ms, respectively. The local
movie preserves the sample timestamps in
`DerivedData/QA/FlowTimeline-Dec05/rounded-timeline.mp4`.

### Active timer synchronization and background maintenance

A paired signed Release capture on the same M4 and local Production store
compared the Dots-only change with the paced persistence implementation.
The 1,138 × 579 window was fully exposed during each Start interval.
Each column describes one observed interaction. Timing starts at the Start
signpost. Frame submission is measured before presentation.

| Start metric | Before | Paced |
| --- | ---: | ---: |
| Mean process CPU, first second | 51.51% | 46.13% |
| Mean process CPU, second second | 34.50% | 18.03% |
| First active frame submitted | 124.67 ms | 96.95 ms |
| Longest matched frame lifetime (8 frames each) | 176.27 ms | 96.21 ms |
| Longest attributable hitch | 80.03 ms | 50.00 ms |

The earlier implementation sampled persistence reconciliation in 154 of 865
stacks in the first two seconds. In the paced build, the background maintenance
signpost began 40.14 seconds after Start (about one minute after launch).
Today's Habit materialization remained on 162 of 657 sampled stacks after
Start, with progress reconciliation on 136. Stack counts overlap. Process CPU
averaged 8.41% while Flow remained visible during seconds 5–30. The window
lost exposure around second 40, preventing a comparable foreground measurement
for the later active maintenance interval.

Separate recordings with the timer stopped captured the same launch maintenance
before and after introducing adaptive pauses. Its elapsed duration changed
from 0.257 to 6.076 seconds, the highest adjacent or overlapping one-second
process CPU from 20.31% to 13.49%, and process CPU time within the interval
from 0.167 to 0.644 seconds. The longer interval also includes ordinary app
work. These real-store samples measure peak smoothing, without establishing
a reduction in total energy or CPU cost. A separate-context test applied a
remote pause in 44.32 ms while maintenance was blocked. This measures local
notification handling. Network delivery and physical devices were not tested.

On Tasks with the timer stopped, the final executable averaged 0.073% CPU
over 20.57 seconds, with a highest interval of 0.46%. The window was exposed
but inactive throughout this separate control sample.

The local traces and 50 ms CPU samples are in
`DerivedData/QA/FlowSync-Dec04`. Use `scripts/profile_mac_flow_start.py` for
the first two seconds and inspect `ActiveFlowFastProbe`, `ActiveFlowFastSync`
and `FlowPersistenceMaintenance` separately in Instruments.


## Custom Metal stream — 2026-12-03

A standalone Mac window ran the production Flow view with the imported shader
at 800 × 220 points. After a four-second warm-up per mode, fifteen seconds of
sampling gave 9.89% mean process CPU and 85.8 MiB mean RSS at idle, and 11.96%
and 84.8 MiB during Play. Successive captures showed moving ribbons. These
measurements cover the window host; GPU and full dashboard costs are excluded.

## Mac Flow trajectory comparison — 2026-12-03

This comparison measured the earlier retained Core Animation renderer, before
the switch to the custom Metal shader.

The standalone Release-optimized Mac window hosted the production
`FlowStreamView` from local `main` (`f10b13c`) and then the 1.5.1 candidate.
Both used an exposed 800 × 220 point stream, three palette colours, one Block
and four Flow entries. Each mode warmed up for four seconds and then sampled
process CPU time and resident memory for fifteen seconds. Captures during Play
showed the new bends moving across the window.

| Mode | main CPU | Candidate CPU | main mean RSS | Candidate mean RSS |
| --- | ---: | ---: | ---: | ---: |
| Idle | 7.75% | 0.41% | 80.2 MiB | 80.2 MiB |
| Play | 13.77% | 0.04% | 75.9 MiB | 74.1 MiB |

These short samples cover the stream and its window host. They exclude the
full dashboard, WindowServer and GPU work.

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

## iPhone Flow and tab switching — 2026-12-01

The comparison uses the iPhone 17 simulator on an M4, iOS 27.2, the Japanese
interface and the same Xcode Release optimizations for both executables. Each
launch seeds the existing in-memory Statistics demo with three Areas, 21
historical focus sessions and three Tasks scheduled for today. The temporary
simulator builds enable the two fixture entry points normally compiled only
in Debug. Device builds retain their ordinary Release configuration.

The baseline was commit `8720235`. The two baseline builds produced the same
simulator executable (`964e505db11f`). The final source was built twice
(`d8fb476fbd37` and `cd9f4fef9a99`). Each run followed its own verified
app PID and executable. CPU is accumulated process user and system time, with
100% representing one CPU core. These figures exclude the compositor, GPU,
Xcode and simulator host.

| Flow, 24-second foreground interval | Baseline | Final source |
| --- | ---: | ---: |
| Populated screen, timer stopped, 20 seconds after visual confirmation | 8.69% | 0.0004% |
| Timer stopped, 70-second process warm-up | 9.48% | 0.00% and 0.13% |
| Timer running at zero Blocks, starting 14–15 seconds after Play | 16.82% and 17.42% | 5.08% and 5.35% |

The 0.00% interval recorded no change in the cumulative CPU counter. All
active samples used the orange exercise Area. Sampling an intermediate build
20 seconds after process launch while it was still loading produced a 35.29%
mean. Its later settled sample averaged 0.002%. Launch time and idle CPU
require separate measurements.

For navigation, each launch started on populated Flow with the timer stopped.
One initial round visited Tasks, History, Areas, Statistics and Flow. The same
sequence then ran twice more. Each cell gives the **first visit / median repeat
visit**, in milliseconds of process CPU in the first **1.5 wall-clock seconds**
after the tap. The identical observation windows end before the next tap or
camera capture. The process can use multiple cores during that window.

| Destination | Baseline 1 | Final 1 | Baseline 2 | Final 2 |
| --- | ---: | ---: | ---: | ---: |
| Tasks | 1,414 / 478 | 1,358 / 478 | 2,219 / 534 | 464 / 476 |
| History | 1,506 / 468 | 1,998 / 618 | 1,262 / 511 | 1,680 / 552 |
| Areas | 1,325 / 454 | 1,394 / 483 | 416 / 455 | 1,243 / 545 |
| Statistics | 2,429 / 487 | 1,980 / 614 | 2,730 / 521 | 2,154 / 457 |
| Flow | 852 / 505 | 1,134 / 678 | 780 / 554 | 1,087 / 536 |
| Five-tab round | 7,526 / 2,393 | 7,865 / 2,871 | 7,406 / 2,574 | 6,629 / 2,566 |

Across the two runs, the repeat round used 2.39–2.57 CPU seconds on the
baseline and 2.57–2.87 on the final source. The first final run used more CPU
than its baseline on repeat visits. The second final run was within 0.01 CPU
seconds of its baseline across all five tabs. History and Areas used more CPU
on repeat visits in both comparisons. These runs did not establish a general
navigation speedup. Time to first frame, physical-device speed and battery use
were outside the measurements.

On the final build, 1,333 of 1,600 ribbon sample cells changed between the
two early frames. The comparison used mean absolute RGB change above 2/255
on a 40 × 40 interior grid. The orange-cell count went from zero before the
first earned minute to 1,027 at 68 seconds of focus, with the dashboard
still showing zero Blocks. Simulator camera captures, Mach process counters
and tab timestamps are retained locally under `DerivedData/MobileParity`.

## Mac Production verification — 2026-12-01

The signed Release executable `571386887a9e` ran on the same M4 and the local
Production store. After visiting all seven sections, the foreground Flow screen
showed the stopped timer. Following a 15-second warm-up, the next 20 seconds
averaged 0.059% process CPU and 138.1 MiB RSS. The highest one-second CPU
sample was 0.94%. This sample covers steady state on the final Mac executable.
The earlier paired sidebar and playback measurements below identify their own
builds and conditions.

## Mac Flow playback — 2026-11-30

In the Mac demo, the timer counted from 12:00 to 11:55 while every sampled
ribbon block kept the same brightness. With the dashboard visibility fix and
retained transform, 73.9% and 80.6% of the 4,725 sampled blocks changed across
two successive pairs at zero credited Blocks. Measurements compared mean luma
in 8 × 8 pixel blocks within the stream, with a 2/255 change threshold, in
the same 2,834 × 1,846 window image. The countdown and text were outside the
sample.

On the M4, signed Release `3b0f684d0cfb0c42d2e21199b529189405f76f91f654dffffe9962c0038e85ce`
with Production entitlements used 3.93% mean process CPU and 119.6 MiB mean
RSS over 30.0 seconds of active focus. Peak one-second CPU was 18.29%.
A separate idle sample included a timer start and cannot establish idle cost.
These measurements precede the palette correction.

On the 1.5.1 palette candidate, both Mac Demo UI tests passed. With an orange
task, 0 of 1,600 points in the middle of the visible stream were orange before
Play. After the first credited minute, 1,328 points (83%) were orange at zero
Blocks. A separate test sampled successive frames before the first minute.
The 49 dashboard, retained-ribbon and palette-transition checks also passed.

The final December 1 Mac Demo run repeated both UI checks. In the captured
1,732 × 430 stream, 0 of 1,600 sampled points were orange before Play. After
the first credited minute 1,335 (83.4%) were orange. The test captured the
display containing the stream and sampled only the interior of its frame.

The palette candidate also ran against the Mac Production store. During a new
focus session the retained ribbons adopted the selected area's blue after the
first credited minute, while the dashboard still showed zero Blocks. The
three-minute session was saved and the idle Play control returned.

| Foreground Flow, signed Release `fc6667f98a63` | Sample | Mean CPU | Peak one-second CPU | Mean RSS |
| --- | ---: | ---: | ---: | ---: |
| Timer stopped | 30 s | 0.014% | 0.22% | 142.2 MiB |
| Timer running | 55 s | 3.58% | 19.29% | 177.5 MiB |

The counters cover the application process on the M4 with a 15-second warm-up.
Core Animation compositor and GPU work are outside these process CPU figures.

## Mac feature screens — November 30 through December 1, 2026 (JST)

Each screen ran on the in-memory Mac Demo first and then in a signed Release
process using the local Production store. The samples below cover a foreground
window at rest after the interaction. Each measured interval starts after a
separate 15-second warm-up. Each hash identifies the Release executable used for that row.

| Screen and observed interaction | Executable SHA-256 prefix | Measured time | Mean process CPU | Peak one-second CPU | Mean RSS |
| --- | --- | ---: | ---: | ---: | ---: |
| Tasks, enter and clear a draft | `b999fa722f93` | 20 s | 0.005% | 0.07% | 212.1 MiB |
| History, day report for the saved focus session | `c8fe650f20d0` | 20 s | 0.005% | 0.05% | 181.3 MiB |
| Areas, open the archive and return to active columns | `1ab7a041d04f` | 20 s | 0.108% | 2.07% | 143.4 MiB |
| Statistics, select an Area in the weekly distribution | `e896648e9213` | 20 s | 0.017% | 0.18% | 159.7 MiB |
| Settings, open and dismiss the appearance picker | `b47a15c22d03` | 20 s | 0.002% | 0.04% | 188.1 MiB |
| Connectors, return from both supported provider details | `42d40efdd453` | 20 s | 0.003% | 0.022% | 174.1 MiB |

These observations describe steady process CPU on the local data set. Input
latency, scrolling frame time and battery use require separate measurements.
The per-second counters and Demo palette evidence are available locally in
`DerivedData/MacViewChecks`.

An earlier full Demo run exposed an empty-store test that inherited the seeded
Demo workspace. It now selects an explicitly empty in-memory container and checks
the committed result from a second context.

## Mac sidebar switching — 2026-12-01

The two signed builds ran in the foreground on the same M4 and macOS 27.2.1
with the same local Production store, Japanese locale and stopped timer. For
each run the ThruFlow window was placed on the built-in Retina display and its
capture size checked at 1,470 × 923. Both connector detail screens were opened
and dismissed before starting on Flow.
One pass visits Tasks, Statistics and Flow, in that order. For each executable
the first pass opens the workspaces and five more passes measure warm returns.
The click starts the interval and the first accessibility read confirming the
selected destination and its controls ends it. The wall time includes the
automation and the accessibility traversal. It is not a first-frame measurement.

Process CPU time is the change in cumulative user and system time for the
verified signed executable. Samples use a 50 ms interval, with interpolation
at the recorded click and confirmation timestamps. The figures exclude Xcode,
the compiler and the system compositor.

| Destination | First visit CPU, before → after | Warm CPU, before → after | Warm CPU change | First visit wall, before → after | Warm wall, before → after |
| --- | ---: | ---: | ---: | ---: | ---: |
| Tasks | 1,027 → 699 ms | 776 → 334 ms | −57% | 1,537 → 1,134 ms | 1,240 → 802 ms |
| Statistics | 1,110 → 1,054 ms | 529 → 445 ms | −16% | 1,259 → 1,210 ms | 937 → 873 ms |
| Flow | 442 → 334 ms | 437 → 334 ms | −24% | 791 → 708 ms | 784 → 715 ms |

A second pair of independent launches used three passes and waited for
populated content in each destination. The checks required a Task progress row,
the Statistics summary with current and previous values, and the Flow daily
summary. CPU time for the first populated Tasks screen fell from 1,021 to
705 ms. Its wall time fell from 1,502 to 1,161 ms. Median CPU for the two
returns fell from 799 to 338 ms for Tasks, 519 to 440 ms for Statistics and
435 to 330 ms for Flow. The first populated Flow visit took 773 and 790 ms
of wall time respectively. This two-launch sample establishes no universal
navigation or frame-time budget.

Executable SHA-256 values were
`2e3816c029190406b5e189c62b3ef613ba44d3114cdb76628337c5d4174e19e2`
(baseline) and `140fb1b0618c1a89d596d1d75c6cfd34d86a5b902e6426d9ee30d7ed9a451914`
(1.5.1 candidate). In a separate 20-second foreground observation, stopped
Flow on the candidate used 0.011% mean process CPU, peaking at 0.151% in a
one-second sample. This follows a 15-second warm-up. The active-playback
observation above identifies the earlier signed palette build. Local raw counters
and click timestamps are in `DerivedData/NavigationQA` under the
`retina-` and `populated-` prefixes.

## Mac Flow with zero Blocks — 2026-11-29

The original retained renderer compressed six nearly parallel waves into the
middle of an empty card. Source `6571eaf` restores six individually curved
lanes in visible card coordinates and rasterizes their soft edges before motion.
In a 1,068 × 294 static rendering of the real layer tree, visible pixels covered
7.5% then 74.8% of the middle column in dark appearance, and 6.8% then 70.4%
in light appearance. Both versions used zero focus, zero sessions and the empty
palette. A pixel counted if any sRGB channel differed from the backdrop by at
least 8/255.

The signed Mac Release executable (`b21cb235dffe49fb36be7e61bd8d92d55b3c0720a3a8f12dae84098a4b779c2b`)
showed the revised waves in the real empty-day window with the timer stopped.
On the M4, the app used 0.066% mean process CPU over 37.0 qualifying foreground
seconds in the 1,383 × 923 window. Later, with a focus timer running and the
counter still showing zero Blocks, the same foreground process used 2.95% over
50.0 seconds. All 700 native Mac tests passed, including
regressions that render both empty-day appearances and sample five columns.

## Selected Mac renderer — 2026-11-28

The final local Mac 1.5.1 (17) implementation uses retained Core Animation
ribbons and mode-triggered timer-ring smoothing. App source is `f2ea63c`; the
signed Release executable, built from the same unchanged files before commit,
has SHA-256
`737cd2318f0fd732228f7a659ff56c0773a278f373bb7c6bb596f0ba893b5538`.
CloudKit entitlement is Production. Measurements use the actual app and existing
store on the M4 host, with the same 1,383 × 923 window.

| Actual signed Mac observation | Mean process CPU | Duration |
| --- | ---: | ---: |
| Earlier original shader, diagnostic run 1 | 18.58945% | 34.001 s |
| Earlier original shader, diagnostic repeat | 22.43495% | 28.9965 s |
| Selected retained renderer, foreground Flow with stopped timer | 0.026037% | 38.9983 s (0.010154 CPU s) |
| Selected retained renderer, hidden Flow | 0.011189% | 16.0180 s |

The old-shader repetitions use the same signed diagnostic build; the selected
renderer uses the final signed executable above. These are distinct processes,
not alternating modes inside one final process. The earlier 33.3503% observation
remains separate historical evidence below. The low idle measurements establish
process CPU in these windows, not GPU energy, actual compositor FPS, all-device
budgets or statistical confidence across repeated final-build runs.

Exact-source disposable-fixture observations were separate from the real-store
rows above:

| Fixture state | Mean process CPU | Eligible duration | Cadence request / evidence |
| --- | ---: | ---: | --- |
| Moving idle | 0.13895% | 22.0000 s | 30 FPS requested; retained transform matrices changed across the window |
| Active Standard timer | 2.88164% | 4.0002 s | 60 FPS requested; **short exploratory sample** |
| Hidden running timer | Not reported | 0 s | No eligible intervals; no mean can be established |

The remaining active capture lost focus and was excluded. A longer repeat was
unavailable after the Mac automatically locked following QA cleanup/restoration.
The four-second active result does not establish sustained performance or a
cadence/budget pass. The separate 32-second interpolation-disabled control below
supports the mechanism; it is not a substitute final-build active measurement.
Actual compositor FPS, GPU energy and hidden-running-timer resource cost remain
unverified.

The final native unit suite passed 699 tests with 0 failures and 0 skipped;
33 portable checks passed. The disposable fixture verified mode selection while
active and a continuing countdown; no real user timer was started for that check,
and frame-by-frame easing was not verified. After real-app relaunch the timer
context initially defaulted; the original Habit/Task was manually reselected.
The native Mac app launched. Signing checks confirmed the team, Production
CloudKit entitlement, 1,859 code-page hashes, metadata seals and CMS signature.
The sandbox could not verify the full trust chain (`CSSMERR_TP_NOT_TRUSTED`);
no notarization is claimed. iPhone renderer work remains deferred.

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

## Earlier scheduling migration

The working modernization incorporates the prior 1.5.1 candidate from `a24fb94`
via integration commit `41223a9`; later working-tree changes add the following
ownership before the retained Mac renderer selection. This is a source
comparison, not a measured cost reduction.

| Process | Candidate mechanism | Retained work / limitation |
| --- | --- | --- |
| Active Flow reconciliation | Launch/foreground + relevant committed Flow saves, remote-store and completed import events | Coalesced version probe; immediate catch-up; no 2-second fallback |
| Flow semantic transition | Single replaceable adaptive/overtime deadline | Independent of view visibility; no global 1-second display clock |
| Flow dashboard aggregates | Data/command revisions + next relevant focused minute/logical day | Reuse immutable data; local dial/timeline clocks still render finer changes |
| Statistics | Visible card requests + committed revisions/clock/day boundary | Shared immutable input; only requested card calculations; CSV export reads separately |
| Reminder queue | Save/import/time events + nearest queue-capacity refill | Refill after a queue slot becomes available; zero capacity follows the nearest actual pending trigger; unknown capacity release or failed scheduling retains failure-only retry |
| Notification transport | One-shot retry after failed readiness/replacement/network operation | Failed operations retain a 60-second retry delay; accepted idle state has no repeating retry |
| Reminders and Todoist | Explicit import or committed checkbox change | Pending completion commands wait for supported delivery actions |
| Mac/iOS renderer and player | Native visibility-scoped 30/60 FPS and local display clocks | These are intentional visible presentation work, not eliminated clocks |
| Notification backend worker | Committed queue-change condition + nearest delivery/retry/maintenance deadline | Single queue owner; existing HTTP shutdown polling and Docker health check remain |
| Watch presentation | Visible-page dashboard projection + shared player schedule | Immutable input reused until data/day changes; no per-second full dashboard rebuild; physical-device resource behavior unverified |

`FlowStreamSurface` resolves geometry outside its animation timeline and caches
its immutable launch-argument check. This removes layout-size resolution from
the per-frame subtree while preserving the existing shader/cadence. The source
change alone does not quantify its contribution to total CPU.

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
Sampler schema 2 stores cumulative kernel user/system Mach ticks and the
runtime `mach_timebase_info` conversion before deriving CPU seconds, alongside
sampled RSS and physical footprint. Reports using the earlier assumed-nanosecond
conversion are invalid; comparison rejects the older unit protocol. Sampling can miss short memory/CPU peaks and does not measure GPU,
energy, individual database queries or network requests. Keep sampling overhead
consistent across both runs.

Comparison fails for unmatched scenario, fixture, settings, machine, Release
configuration, OS, instrumentation or sampling cadence/duration. The budget JSON maps
metric names to an approved absolute allowed increase over baseline, for example
`mean_cpu_percent` in percentage points and `peak_sampled_rss_bytes` in bytes.
Calibrate and approve those tolerances on repeated paired runs before treating a
comparison as a release gate. `scripts/performance_budget.example.json` is illustrative and unapproved; its
values are not calibrated release thresholds. No universal performance pass is
implied by the sampler's unit tests. Existing CI discovers its regression tests through
`python3 -m unittest discover -s scripts/tests -p 'test_*.py'`.

## Available observations — 2026-11-28

The host was identified as Apple M4, 16 GB, macOS 27.2.1. These observations
are limited to their named binary/scenario; they are not a paired final-diff
benchmark and do not establish the provisional targets.

| Source / scenario | Observation | Limit |
| --- | --- | --- |
| Imported prior 1.5.1 Production candidate, open Flow | 24.575% mean CPU over 15.015 seconds (3.69 CPU seconds) | Historical running process, not the new modernization executable |
| Same old Production process, later Activity Monitor view | 25.9% instantaneous CPU, 0.0 GPU at observation | A snapshot; cannot infer average GPU, energy or a before/after improvement |
| Earlier isolated demo minimized running test | 20.055% before, 4.331% after; paused 0.250% | Historical approximately 12-second demo runs recorded in Development and QA; different fixture from Production |

These approximately 24% observations refer to an older running Production process and
are retained as historical context, not the current paired baseline. They cannot
be compared directly with the new executable or attributed entirely to polling.
The later native comparisons supersede these historical references;
physical-device integration and resource-budget coverage remain distinct gates.

## Earlier native Production comparison — 2026-11-28

The official comparison uses the real signed macOS applications on the same
existing local store, with no running timer, on the M4 / 16 GB / macOS 27.2.1 host.
The locally built app bundles were launched from temporary QA directories.
The native window was 1,383 × 923 points. The candidate was the verified
Production-CloudKit executable identified below; navigation and existing History/
weekly totals were checked without resetting the store.

| Scenario | Before mean CPU | Before duration | Candidate mean CPU | Candidate duration / CPU time |
| --- | ---: | ---: | ---: | --- |
| Foreground Flow, idle animation | 30.266% | 28.481 s | 33.3503% | 34.0273 s / 11.3482 CPU s |
| Visible weekly Statistics | 0.132% | 22.791 s | 0.02329% | 32.0007 s / 0.007451 CPU s |
| Hidden Flow, no timer | 0.000% at display resolution | 22.767 s | 0.11314% | 28.0172 s / 0.031700 CPU s |

There is one run per scenario. Before uses Activity Monitor cumulative CPU-time
deltas displayed to 0.01 seconds; the zero hidden delta means no change visible
at that precision, not proof of zero CPU. Foreground Flow snapshots were roughly
29–33%. Candidate uses qualified adjacent native process-resource samples after
discarding warmup. It verifies exact PID/start identity and `NSWorkspace` /
`CGWindow` active/frontmost/not-hidden state at both endpoints for visible
intervals, or hidden state for hidden intervals. Disqualified gaps are excluded.

Candidate CPU counters are Mach ticks, converted with the validated
`mach_timebase_info` ratio `125 / 3` nanoseconds per tick. Legacy observer fields
named `user_cpu_ns` / `system_cpu_ns` are ticks despite their names. Weighted mean
CPU divides summed converted CPU deltas by summed monotonic qualified intervals;
100% is one occupied core. The sanitized JSON records this correction explicitly.

| Binary | SHA-256 |
| --- | --- |
| Before, older local Production 1.5.1 (17) | `3e9f0326410aba8d32c6b34450e37620357d15ebd85350eeca5dd4d68b333f26` |
| Candidate, Production CloudKit / development APNs | `2fd0512df899699615c3e1b62e3649fd58008acef388b55b8ba396bf0cd62151` |

Raw observations and qualified intervals are retained locally in the ignored
`DerivedData/QA/Architecture-2026-11-28/production-before.json` and
`production-after.json`. Candidate PID was 58097; the JSON preserves its start
identity and state qualification. These are operational evidence, not committed
user-data fixtures.

Different precision/duration and a single run do not establish a statistically
supported improvement or regression. This earlier shader candidate remained far above
the provisional 5% idle-animation target; it did not resolve that load.
Static Statistics and hidden idle are below the nominal 0.5% / 0.2% guides in these
samples. Hidden and minimized states are not interchangeable device scenarios,
and these observations do not establish a full budget pass. The renderer's idle
cadence is configured at 30 FPS; actual frame rate, GPU/energy cost and hitches
were not measured here. The active-timer/no-animation and 60 FPS budgets remain
unverified by this comparison.

## First theory experiment: bypass animated stream — 2026-11-28

Scope was limited to the actual macOS Production app; iPhone work was deferred.
A signed local 1.5.1 (17) diagnostic build used source `e0ee1bc` plus a disposable
two-file diff. By default it bypassed both the original Flow Metal shader and its
per-frame `TimelineView`, drawing a same-sized static solid background. The
in-memory `Stream Diagnostic → Use Original Metal Stream` switch restored the
original animated path. The switch exists only in the diagnostic build; it is
absent from the main branch and was not distributed.

The same process (PID 76596), existing store, dashboard, stopped timer and
1,383 × 923 foreground window were retained across the native A–B–A experiment.
Foreground/window eligibility was verified. All three measurements use matched
counter precision; 100% CPU is one occupied core.

| Native Production diagnostic phase | Mean process CPU | Qualified duration |
| --- | ---: | ---: |
| A1: static background | 0.03234% | 32.002 s |
| B: original animated stream | 18.58945% | 34.001 s |
| A2: static background restored | 0.02124% | 33.987 s |

Diagnostic diff SHA-256:
`a85ce43ff9ed243b9f54263cbdec5f6949af65da2640084c08a5e9558d210c3c`.
Executable SHA-256:
`8fd34ddc1d066b739745be447246be1c7d7078d77c2f2b70d3d5d6f994a9c65f`.
The earlier 33.3503% result belongs to a different signed process/window
observation and is not a paired phase of this experiment.

A separate isolated whole-fixture A–B–A test retained the animated scene while
freezing/restoring its stream updates:

| Isolated fixture phase | Mean process CPU | Duration | Stream callbacks |
| --- | ---: | ---: | ---: |
| Live | 21.2194% | 30 s | 900 |
| Frozen | 0.07623% | 22 s | 0 |
| Live restored | 21.1391% | 30 s | 900 |

The fixture observation and window qualification are retained locally in ignored
`DerivedData/QA/Architecture-2026-11-28/streamtoggle-aba.json` and
`streamtoggle-aba-windows.json`. Fixture results are separate from the native
Production-process phases above. Callback counts measure submitted presentation
work, not GPU completion or verified display frame rate.

The reversible results isolate a large process-CPU contribution from the combined
animated stream path under these conditions. They do not separate shader math
from SwiftUI timeline/layout/submission work. The macOS compositor remains active;
GPU energy, total system energy and shader math alone were not established.
This is a diagnostic experiment, not a shipped renderer change or a claim that
the original animated presentation meets its resource budget.

## Retained-compositor and ring-policy pilots

These synthetic whole-fixture measurements informed the Mac implementation;
they are separate from the real-store Production comparisons above and are not
final-build benchmarks. Moving idle and active with existing ring interpolation
used the same compositor prototype process (PID 89539). Only the interpolation-
disabled control used a distinct process (PID 98180), on the same fixture.

| Pilot | Mean process CPU | Duration |
| --- | ---: | ---: |
| Retained Core Animation stream, moving idle | 0.24336% | 150 s |
| Retained stream, active timer with existing ring interpolation | 14.0195% | 18 s |
| Same active fixture with ring interpolation alone disabled | 2.82586% | 32 s |

The active control observation is retained locally in ignored
`DerivedData/QA/Architecture-2026-11-28/ca-ring-interpolation-control.json`.
These observations distinguish an interpolation contribution under fixture
conditions; they do not attribute all active cost to the ring, measure GPU
energy, establish visual parity or prove a final Production improvement.

The selected Mac policy renders ordinary elapsed ticks and stable-mode ±5-minute
adjustments directly. Actual mode switches keep smooth 380 ms ring interpolation,
including a tick arriving inside that transition window. Countdown/actions and
the existing 450 ms deferred mode save remain unchanged. Other callers keep
their default presentation behavior. A native 695-test run passed with 0 failures
and 0 skips for the interim compositor-only implementation, before the
final ring-policy change; it is not evidence that the final combination passed.
The final 699-test run and selected signed build are recorded above; these pilot
results do not substitute for that build's active/hidden QA.

## Earlier modernization verification — 2026-11-28

| Check | Result | Evidence limit |
| --- | --- | --- |
| Native macOS Xcode test host | 687 tests passed, 0 failures, 0 skipped | Actual native run; code coverage unavailable because profile extraction/merge was denied |
| Portable scripts | 33 tests passed after the schema-2 counter-unit correction | Includes sampler and narrow architecture-check regressions; not runtime performance proof |
| Notification backend | 40 tests passed with explicit in-memory HTTP adapter | Localhost binding failed with `EPERM`; no live socket/APNs validation |
| Signed macOS Release | Build/signature and running app checked | Actual CloudKit entitlement is Production; APNs entitlement is development |
| Generic iOS Release | Build passed, including embedded Watch | Does not prove physical iPhone/Watch behavior or paired exchange |
| Existing local data | History and weekly aggregates checked in the native app | User store preserved; no reset or schema mutation; not a CloudKit convergence test |

The native 687-test run and iOS Release build used source `c4ba332`. The signed
macOS executable was built from `c075eb8`; `c4ba332` adds only a test change, so
app sources match. Its SHA-256 is
`2fd0512df899699615c3e1b62e3649fd58008acef388b55b8ba396bf0cd62151`.

The native test result is retained by the verification operator as
`/tmp/thruflow-151-native-tests-final.xcresult`, with parsed object/test JSON.
It is a local operational artifact, not a committed test fixture. Earlier aborted
or cancelled runs are not included in the 687-test success claim. Source reviewers
for macOS and iOS/Watch agreed on the final shared contract; their agreement does
not replace the missing physical-device/runtime integration checks.

The Production CloudKit schema export failed to read its Keychain token (`-50`).
No schema change was requested. Development APNs entitlements on the signed local
app do not establish Production APNs acceptance. Signed cross-device exchange,
provider delivery and physical Watch/Live Activity behavior remain unverified;
see [Release](RELEASE.md).

## Isolated notification-worker comparison

A two-second empty-queue sample compared baseline `server.py` blob `b8fbf62`
with implementation commit `9f135d1`. Each worker used SQLite `:memory:`, no
registrations/events, real wall time and a no-op unused APNs boundary. An inline
operator script wrapped `Store.claim` and attached SQLite trace callbacks; both
workers were stopped and joined after the sample.

| Worker | Claim calls in 2 seconds | SQLite statements including initial maintenance |
| --- | ---: | ---: |
| Baseline quarter-second polling | 8 | 20 |
| Condition and nearest deadline | 1 | 7 |

The table is recorded in [the service guide](../server/notifications/README.md).
No standalone raw benchmark artifact was retained. This measures idle queue
operations, not CPU, energy, loaded throughput or APNs/device delivery. The normal
HTTP server shutdown cadence and Docker health check remain. The worker's
condition-based wakeup assumes writes through its single owning service; direct
SQLite writes cannot notify it. An isolated wall-clock jump is observed at the
next committed change or maintenance wake, at most one hour.

Backend verification used:

```sh
THRUFLOW_HTTP_TEST_TRANSPORT=memory python3 -m unittest discover -s server/notifications -p 'test_*.py'
```

The adapter covers the HTTP handler/parser/response path without a socket. It
cannot establish accept/concurrency/timeouts/shutdown behavior of a live server.

## Supplemental probe and architecture checks

The optimized Flow probe is separate from the GUI app. Build it with
`scripts/build_performance_probe.py --file-list <Release SwiftFileList> --output
<probe>` and run through `scripts/run_performance_probe.py` with the executable,
scenario (`idle-sync`, `active-sync` or `active-hidden`), revision, machine,
duration, warmup and output path. Its manifest records source/toolchain/binary
hashes; the driver requires the manifest and owns/cleans up only its child PID.

The probe requires `--uitesting` before model/store work and uses an in-memory store, unique
preferences and no-op notification/widget adapters. Reports use configuration
`OptimizedProbe` and instrumentation `supplemental-O-source-probe-v2`; they must
never be labeled GUI Release or Production measurements. The comparator permits
matched probe pairs separately from matched Release pairs. Earlier pilots with
incorrect event-loop setup, build contention or missing identity isolation were
discarded. A functional probe preflight is not a resource comparison; it excludes
SwiftUI, shader, scene, widget and CloudKit costs.

`python3 scripts/check_architecture.py` is wired into CI. It checks all on-disk
conditional import branches: Domain/Logic cannot import SwiftUI/AppKit/UIKit;
Application cannot import AppKit/UIKit, except the existing exact UIKit feedback
adapter `TaskCompletionFeedbackPlayer.swift`. Widget sources cannot construct
`ModelContainer`, `ModelContext`, `ActiveFlowStore` or `FlowTimerEngine`, or call
`Timer.publish`. These are lexical boundaries, not dependency-cycle, race, leak,
cancellation or performance proofs. Existing technical debt remains explicit.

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
