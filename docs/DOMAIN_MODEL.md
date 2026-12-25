# Domain Model

## 2.0.0 preview rules

An eligible manual Task becomes the first daily occurrence when repetition
is enabled. A missing date defaults to the current logical day. Generate
independent occurrences for requested days starting at the later of today
and the first date. Keep the first Task as the owner even when completed.
Stop generation for archived or deleted owners, archived Areas and completed
Projects. Turning repetition off preserves past and worked occurrences and
soft-deletes untouched future occurrences.

An Activity runs until stopped, replaced, or closed by starting Flow. A switch
uses one timestamp for both intervals. A running Flow must be finished before
an Activity starts. Activities record wall time separately and earn no Blocks.
Intervals retain their labels and Area IDs for history.

Choosing a timer type only changes the idle player. Play starts recording.
An open interval overrides any idle selection in other windows. Stop targets
the exact displayed interval and returns to the chosen activity at zero.
Duplicate and stale actions must not replace an interval from another window.

## Area

`Area` is a persistent area of activity.

Stable type raw values:

- `neutral` -> Anytime;
- `habit` -> Habit;
- `nice` -> Optional.

Legacy raw values `must` and `bonus` are normalized to `habit` and `nice`.

Other is represented as a system `Area` so Tasks and Flow always have a stable Area relationship. It is hidden from the Area management screen to prevent editing. It can still appear in task context and statistics.

Habit Areas may have:

- schedule kind: every day, weekly count, or selected weekdays;
- target amount;
- optional 0–6 minimum rest days for weekly-count schedules;
- goal unit: occurrences, focus blocks, minutes, or hours.

A Habit Area may also contain one or more paused local-day intervals.
Paused days are ineligible for automatic Todo generation and weekly rescheduling.
Pausing soft-deletes only generated occurrences that have not been completed and
have no measured progress or Flow history. Existing completed/progressed records
remain intact. Resuming re-enables planning from the current logical day.

Weekly-count Habits may reserve full logical rest days after each completed
occurrence. With one rest day, Monday completion makes Tuesday unavailable and
the next attempt can appear Wednesday. Completion timestamps follow the app's
day boundary, with `updatedAt` as the legacy fallback. Rest spans weeks;
incomplete attempts do not start it. Area and Project Habits keep independent
rest settings, and missing values mean zero days.

Validation checks a repeating seven-day pattern, including its week boundary
and selected weekdays. For example, three weekly attempts with one rest day are
valid; four are not sustainable every week. Invalid combinations are rejected
without changing the requested target. Weekly moves must leave enough spaced,
eligible dates to fulfill the remaining quota. A newly imported completion
retires only unused current/future occurrences inside its rest window; worked
or history-bearing occurrences retain their identity and progress.

Editing the schedule or goal of an existing Habit Area reconciles its Todo
occurrences from the current logical day through the already planned future
range. An occurrence is eligible for rebuilding only when it is incomplete,
has no measured or focused progress, and has no FlowSession or FlowSegment
relationship. Past and started occurrences preserve their identity and original
goal snapshot.

## Project

`Project` is a finite goal within one Area, with a required nonblank name,
legacy optional memo (not exposed by the editor), stable UUID, creation/update timestamps and optional
`completedAt`. Its parent Area is fixed. Ordinary Tasks and Flow keep their identities,
progress and history when completing/reopening a Project. There is
no automatic project completion and no automatic Task completion.

`Todo.project` is optional. New assignments require an active Project in the
Task's selected, unarchived Area. Existing assignments survive title/memo edits
even after Project completion or Area archival. Generated Habit occurrences
cannot acquire a Project through Task editing. The existing `direction`
relationship remains the canonical Task Area.

A Project optionally stores one `ProjectHabitSettings` value. `HabitDefinition`
selects the Area or Project owner without copying persisted Area models. The
planner, schedule reconciliation, weekly quota and partial statistics share that
owner. Disabling/completing retains settings and opens an inactive interval;
re-enabling closes it only when both enabled and not completed. Parent Area
archive intervals are retained on restore, independently of its own Habit pause.
Only unstarted current/future occurrences retire; started and past work survives.

## Todo

`Todo` is the task model used by the daily Tasks screen.

Important fields:

- `title`: may be empty;
- `notes`: Todo memo;
- `hashtags`: ordered display tags decoded from optional persistence; normalized without `#` and unique case-insensitively;
- `area`: resolved Area used by application code, usually never nil in
  app-created data; SwiftData persists the compatibility field as `direction`;
- `measurement`: checkbox, focus blocks, or minutes;
- `priority`: high, medium, low;
- `isRoomIfPossible`: only meaningful for low priority;
- `scheduledDate`: optional task date; nil places an active normal Task in the No Date projection;
- `plannedAmount` and `actualProgress`;
- `focusDurationSeconds`: exact accumulated focused seconds.
- `completedAt`: optional exact completion timestamp; nil on active and legacy completed records.

Display rule:

- non-empty title displays as title;
- empty title displays the assigned Project name, otherwise `(Area name)`;
- no visible Area fallback displays as `Other`.
- an empty-title fallback is rendered as translucent italic text.

Completion:

- checkbox: completed by user check;
- focus blocks: completed when accumulated block progress reaches planned amount;
- minutes: completed when accumulated focused minutes reaches planned amount.

Weekly measured Habit occurrences reconcile their progress from available Flow
history before automatic rollover. Planning therefore cannot move a completed
occurrence merely because its cached progress/status is stale. Repeated
reconciliation of unchanged measured Todo progress does not update its timestamp.

## FlowSession

`FlowSession` stores timing/history:

- Area;
- optional Todo;
- mode;
- phase/status;
- planned and actual focused seconds;
- break duration;
- timestamps;
- pause/interruption data.

`mode` records the explicitly selected `Sprint`, `Focus`, or `Deep` preset; it
is not inferred again from elapsed time. Changing mode replaces the total
planned focus duration without resetting elapsed focus. The two seek operations
adjust remaining focus by `-5` or `+5` minutes and preserve both elapsed focus
and mode; subtraction is clamped to one minute remaining and also applies during rest. Actual focused seconds remain canonical for
history, progress and rest calculation. Rest recommendations use the cumulative
focus and actual recovery rules in FlowBreak below, rather than a per-session
fixed cap. Boundary credit normalizes 24 to 25 and 49 to 50 focused minutes;
longer actual durations remain exact.

`FlowSession.result` stores the result/memo of that exact Flow recording. This
keeps Area-only Flow editable and descriptive without inventing a Todo.
When a Flow is linked to a Todo, the current completion/editor workflow also
mirrors the text to `Todo.notes` for the Task-level memo.

## FlowSegment

`FlowSegment` records a Task/Area interval inside one `FlowSession`. It stores wall-clock start/end dates and cumulative focused-second offsets at both boundaries, so pauses are excluded deterministically. Switching Task while focusing or paused closes the current segment and opens another without resetting the timer. Segments under 60 focused seconds transfer to the destination Task immediately without a switch memo; segments at or above 60 focused seconds require the memo before switching. Pauses are excluded from this threshold. Progress is credited from segment durations; legacy FlowSession records without segments keep the previous session-level fallback.

## FlowBreak

`FlowBreak` persists explicit rest between Flow sessions using stable session UUID references. It stores the series ID, previous/next session IDs, rest start, timer-stop, connection, optional adjusted-end timestamps, planned duration, and Long Break state. Sessions started within planned rest × 1.5 share the same series ID. The shared rest projection replays focused seconds and actual rest intervals in series order. Four accumulated Blocks earn a 20-minute Long Break, five earn 25, and six or more earn 30. Only rest actually taken after reaching the long-rest threshold pays this balance; completing it resets the cycle from that point. Short rest before that threshold does not reduce the long-rest balance. Skipped rest pays nothing. Ordinary rest is 3 minutes for Sprint, 5 for one Block, 10 for two uninterrupted Blocks, and 15 for three; partial ordinary rest is credited within the uninterrupted-focus group. Existing Block rounding is preserved. Recommendations and balances are derived from existing records with no new persisted fields. Actual rest uses the resolved historical end, bounded by the next focus start. Long-rest identity is explicit even when its remaining balance is less than 20 minutes. `FlowBreakEditor` applies manual start and duration corrections and pushes only overlapping downstream records from the same series. Deletion is a soft delete so the removal synchronizes safely through CloudKit.

The Flow dashboard is a projection, not a persisted model. `FlowDashboardBuilder` derives today's totals, Area color palette, timeline segments, breaks, and connected series spans from `FlowSession` and `FlowBreak`; the active session contributes a live overlay only after the one-minute credit threshold. See `DATA_MODEL.md` for the complete persistence inventory.

## Block

Block display is derived from focused seconds:

- under 12 focused minutes: `0 Block`;
- 12 focused minutes: `0.5 Block`;
- 24 focused minutes: `1 Block`;
- 25 focused minutes: `1 Block`;
- 37 focused minutes: `1.5 Blocks`;
- 50 focused minutes: `2 Blocks`.

The exact seconds are preserved. Block UI displays half-block credits; minute UI displays exact minutes.

## Weekly Habit Generation

Weekly-count Habit Areas generate a fresh occurrence on the current eligible logical day while the weekly completed count is below target. Past incomplete Todos stay on their original date with their original progress and Flow links. A pending occurrence explicitly scheduled in the future blocks a replacement; an existing current-day occurrence blocks duplicates. Rescheduling cannot leave too few eligible days to meet the weekly target.

Every Habit Area has at most one active Habit occurrence per local calendar day; independent Tasks in that Area do not count toward this limit. `HabitTodoMaterializer` is the shared macOS/iOS entry point: it fetches current persisted state, normalizes occurrence dates to the start of day, reconciles duplicates, and only then asks `RequiredTodoPlanner` to create missing occurrences. `HabitTodoReconciler` deterministically preserves the occurrence with history or completion state, reassigns related FlowSession and FlowSegment records, merges user data and progress, and soft-deletes the redundant occurrences. This makes repeated calls and CloudKit race recovery idempotent. Lightweight updates still check for occurrence identity collisions and load history only if duplicates exist. Persistence reconciliation repairs linked Habit duplicates even when no orphan Todo was reconnected. For Tasks missing an Area, it indexes the session and segment owners in one pass. One consistent Area can restore the link. Conflicting Areas leave the history ambiguous and use the existing Habit-template fallback. Reattached occurrences are checked again for collisions before saving. There is no automatic weekly roll-forward. Different Areas and independent Tasks are not merged by matching display names.

`OrphanTodoReconciler` repairs a Todo whose optional persistence relationship to
Area is missing. Flow history wins when it identifies one Area;
otherwise a generated occurrence may be restored only when one fixed-schedule
Habit template matches its date and unit exactly. Ambiguous records are not
guessed and are excluded from Today, calendar, widget, and backlog projections
instead of being mislabeled as Other.

`HabitPauseService` owns pause/resume behavior outside SwiftUI. Pause intervals
use the configured logical-day boundary at their command edge and persist as
normalized local calendar days. Supported commands are one-day rest, inclusive
date-range pause, indefinite pause, and resume. Overlapping or adjacent periods
are merged deterministically.

## Task Calendar

`TaskCalendarBuilder` creates deterministic day, seven-day week, and month-grid date ranges. `TaskRescheduleService` validates calendar drag-and-drop independently from SwiftUI.

Normal active Tasks may change `scheduledDate`. Completed Tasks and fixed daily/weekday Habit instances cannot move. Weekly-count Habit movement delegates to `RequiredTodoPlanner` feasibility rules.

`TaskBacklogBuilder` derives active overdue and undated normal Tasks. It excludes completed, archived, deleted, and Habit Todos. Overdue is evaluated against the configured logical day so time-of-day and time-zone differences do not change membership.

## Statistics

Flow statistics and day history are derived from FlowSession actual focus seconds. Task statistics use `Todo.completedAt`, with `updatedAt` as a legacy date fallback. Legacy completed Todos without `completedAt` are displayed without an invented clock time.

`StatisticsPeriodSnapshot` is an immutable projection for one anchored Week,
Month, or Year. It combines filtered summary totals, previous-period totals,
daily or monthly trend points, Task/Area/Project focused-time distribution,
contribution days, and CSV rows. `StatisticsPeriodBuilder` consumes Sendable
Flow-segment and completion records, and applies Area and text filters
before aggregation. A session count is distinct by stable session UUID; a
context-switched Flow contributes only the seconds of each matching segment.
Daily focus sums the same filtered Flow segments by logical day. It includes
elapsed days with zero focus and omits future days. Estimate accuracy includes
completed tasks in the selected period and filters that have a positive
minute or block estimate and recorded focus duration. A task's recorded
duration covers all its work. Planned and actual totals are shown separately;
accuracy divides the sum of each task's smaller value by the sum of its
larger value. A period with no comparable tasks has no accuracy percentage.
The projection is derived and adds no persistent records.

The trend payload also carries current-period focus series by Area and Project.
They reuse the distribution's pre-collapse positive Flow-segment groups, UUID
identity, nil-owner fallbacks, names and weighted Area colors. Every group is
retained, independently of the distribution's top-five-plus-Other presentation.
Each series fills the same daily/monthly buckets as the aggregate trend with
zeroes where that group has no focus. Custom ranges use the existing trend-period
selection and bucket boundaries. Group totals therefore cover the same filtered
focused seconds as the aggregate and distribution. Future buckets remain in the
value projection; native charts omit them when drawing, as in the aggregate.
The new grouped modes do not add per-group comparisons or rolling averages.
Aggregate Focus and Task trends retain their current/previous/average series;
Task mode continues to count completed Tasks, including its weekly free-day gaps.

Paused Habit days do not contribute a planned Todo, so they are excluded from
the completion-rate denominator and never count as missed. Previously completed
Todos and actual Flow recorded for that Habit remain visible in history and
focused-time statistics.

`DayHistoryBuilder` produces daily Task/Area aggregates. Its Task summaries require positive recorded focused time, so scheduled or completed Todos with zero focused minutes never appear as worked History on either platform. Habit occurrences remain separate Task summaries keyed by Todo identity even when they share one Area; changing the title or completion of one occurrence cannot replace another day's representative Task. `HistoryTaskRecordEditor` separately resolves eligible Todo occurrences for one exact day, including zero-Flow occurrences, and owns cross-platform retrospective recording. It can materialize a missing historical Habit occurrence directly from an eligible Habit Area without disturbing the planner's current pending occurrence. Task context preserves unit semantics: Check updates manual completion at an optional historical timestamp without creating Flow, while Block or Minute delegates to `FlowHistoryEditor` and reconciliation. Flow context always creates a completed independent Flow and treats the selected Todo as an optional link, so linking a checkbox Todo never completes it. Area context creates Flow without a Todo. `HistoryCalendarBuilder` projects actual FlowSession, FlowSegment, and FlowBreak records into separate date-range calendar items without persistence; Todo completion remains aggregate data rather than a calendar item. `FlowDashboardBuilder` derives connected `seriesSpans` from `seriesID` for the dashboard's continuous line without changing calendar records. `DashboardStatisticsBuilder` derives Task/Area time distribution, seven-day Flow values, previous-day deltas, completion status, and Area growth without persistence. The current day History view orders saved records chronologically; `HistoryTimelineGapBuilder` derives long internal gaps and `HistoryTimelineChainPolicy` connects only continuous records in the same series. `HistoryOverlapLayout` independently assigns lanes to colliding intervals in calendar grids. `HistoryDayTimelineWindowBuilder` remains a tested legacy hour-range projection but does not drive the chronological day view. `FlowHistoryEditor` creates independent manual Flow records and corrects Area and measured Todo totals when a historical Flow is changed or deleted. Its platform editors may also rename the selected canonical Todo; titles are trimmed and an empty draft does not replace the stored title. When a timeline item represents a persisted `FlowSegment`, its editor must update that exact segment. Session-level editing is reserved for legacy history without segments, so changing one Task interval never rewrites sibling intervals from the same Flow.

### Independent Tasks in Habit Areas

A manually created Todo remains an independent Task even when its Area is a Habit.
`Todo.habitOccurrence` explicitly distinguishes independent Tasks (`false`) from
planner-generated and retrospective Habit occurrences (`true`). Legacy `nil` values
retain Area-based classification because renamed old occurrences cannot reliably
be distinguished from manually entered Tasks. Only Habit occurrences participate
in duplicate reconciliation, schedule changes, pauses, and weekly quotas.
Task filters, Flow pickers, editors, and rescheduling use the Todo classification.
Existing merged/deleted records are not automatically restored.


Explicit Area selection in the live Flow picker creates an unnamed normal
Check Todo (`habitOccurrence = false`) using the existing scheduled-date and
Area fields. It follows normal Todo progress/history ownership. Flow memo
submission optionally updates that same Todo's title atomically with its memo;
no new persisted field or entity is introduced. Historical Area-only sessions
remain valid and do not materialize Tasks merely by being viewed.


Archiving a Habit Area stops generation and soft-deletes its unstarted generated
occurrences from the logical archive day onward, including future calendar
preplanning. Completed records, progress, linked Flow history, earlier days,
manual Tasks and connector Tasks are preserved. The shared materializer repeats
this repair for late-arriving/pre-existing occurrences even if the caller only
supplies active Areas. Archival and cleanup use existing fields; no schema change.

## Restoring an archived Area

`AreaLifecycleService` owns saved archive/restore actions on both clients.
Restoring clears `archivedAt` without replacing the Area or undeleting Tasks.
For a Habit, the logical days from archive through the day before restoration
are retained as a bounded interval in `habitPausePeriodsRawValue`. Independent
manual pauses remain intact. Normal Habit materialization resumes at its next
refresh, at most once per eligible day. Restoring on the same logical day adds
no pause. Failed saves restore retained models as well as persisted values.

## Task clock and reminders (1.4.0)

`scheduledTimeMinutes` is a local wall-clock value, not focused duration. It
requires `scheduledDate`; `reminderEnabled` additionally requires the clock.
`TaskEditingService` normalizes these invariants at persistence, including for
Habit occurrence edits. `Todo.reschedule` preserves the clock on dated moves and
clears the pair on undating. `TaskReminderPlan` derives future eligible requests
from committed Tasks; it excludes completed, archived, deleted and orphan Tasks
and archived Areas. DST gaps resolve to the next valid time on that civil day;
repeated times use the first occurrence. No next-day rollover occurs.

## Habit completion statistics (1.4.0)

`HabitCompletionRecord` detaches eligible saved occurrences inside
`StatisticsProjectionActor`; `HabitCompletionBuilder` derives the selected-period
summary without writes or schema changes. The actor separately fetches scheduled
Todos so incomplete records contribute to the denominator. Scheduled dates are
logical dates. The current day is determined by `AppDayBoundary`. Only fully
met goals count on the current day. Partial and zero progress enter the average
after that logical day ends.

Each Habit owner/day pair counts once (Area UUID or Project UUID with a type prefix) (highest fraction wins a duplicate collision).
Completed occurrences contribute 1, unchecked occurrences 0. Minutes use exact
focused seconds / (target × 60); Blocks use seconds / (target × 1500), capped at
1. This smooth fraction is separate from half-Block display credits; an already
completed Block occurrence contributes 1. Legacy records with no seconds field
fall back to stored progress, while an explicit zero remains zero. For every-day and selected-weekday schedules, all eligible occurrences count.
For weekly-count schedules, group by Habit owner and configured calendar week,
rank by fraction (then scheduled date and UUID), and retain up to the weekly
target. Six completed attempts plus one missed attempt against a target of six
therefore contribute six out of six. Partial attempts retain their exact
fraction and cannot be pooled to substitute for a fully completed attempt.
The overall rate weights the retained occurrences, rather than averaging owner
percentages. Empty input has no rate.

Month and custom ranges rank only occurrences inside the selected dates.
Current settings provide the weekly target because historical schedule versions
are not persisted. No missing historical obligations are manufactured.

Deleted, independent, connector, future, and unstarted paused occurrences do
not count. An unused archived Todo is canceled. Unstarted occurrences before an
Area's archive logical day remain obligations; on/after that day they are
excluded. Started/completed history remains counted after archival or pause.
The metric uses saved schedules, without inventing missed days or reconstructing
historical goal changes.

### Weekly free days in Task trends (1.4.2)

The Task-mode trend omits zero-completion daily points after all relevant
weekly Habit owners have met their full-completion quotas earlier in that
configured week. Fulfillment uses the logical completion day from
`completedAt`, falling back to `updatedAt` for legacy/full-progress records.
Eligible saved every-day/weekday obligations and scheduled unfinished ordinary
Tasks veto a free day. Current and comparison series classify their
own dates independently. Remaining marks connect over the omitted dates.
The seven-calendar-day Task average excludes those free-day samples without
extending its window. Focus-time zeros, daily bars, Dots, totals, CSV rows,
and annual monthly buckets retain their actual values.

The model actor fetches the enclosing weeks for both periods as read-only
context. Out-of-range attempts classify free days but never add to the
selected-period completion rate.
