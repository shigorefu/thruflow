# ThruFlow Data Model

## 2.0.0 preview isolation

The preview uses separate app and extension identifiers, preferences, URLs
and a beta App Group. Both stores use `cloudKitDatabase: .none`. The six
1.x entities retain their names. The preview also has `DayActivity` and
`ActivityInterval`, linked by activity UUID. Open intervals have no end date.
Task Habit owner keys use `task:<UUID>` for the original and `daily:<UUID>`
for generated Tasks. Existing Project and Area keys remain valid.

Local mode accepts a one-time exported `ProductionPreview-import.store` in
the beta app's Application Support directory. The importer stages a copy,
opens a new private generation, converts legacy Optional Areas and clears
the old optional flag on imported Tasks. It publishes a marker only after
success. Relaunch opens that generation. The export stays untouched.
Without a valid import the beta can use its independent store.

Regular mode starts with a fresh in-memory store and hydrates it from the
[loopback server](../server/workspace/README.md) before presenting editors.
Both export and restore reject disk containers. Changing the mode requires
relaunch and never copies data from one mode to the other.

## 1.x production store

This document is the canonical inventory of persisted application data. ThruFlow uses one SwiftData schema on macOS and iOS. Signed application runs synchronize its local store through the private CloudKit database; tests and the documented local-only escape hatch do not use CloudKit.

## Persistence Rules

- Every domain record has a stable `UUID` identifier.
- Enum values are persisted through stable English raw values.
- Historical records use archive or soft-delete timestamps where removal must not destroy reporting context.
- `FlowSession`, `FlowSegment`, and `FlowBreak` preserve exact seconds and dates. Blocks and dashboard values are derived projections.
- A Flow series is a lightweight UUID association. Its sessions are not merged into one database row.
- CloudKit container: `iCloud.com.shigorefu.thruflow`. There is no account or sharing model; records live in the signed-in user's private database.
- CloudKit-compatible relationships are optional and have explicit inverses. Required scalar fields have declaration defaults so existing local stores and CloudKit imports can materialize records safely.

Code and file names use `Area`, including `AreaType`, `DefaultAreas`, and the
computed `area` relationships. The persisted `@Model` class intentionally
retains the runtime name `Direction`, and `Todo`, `FlowSession`, and
`FlowSegment` retain stored `direction` relationships with the same inverses.
Those names match the existing local store and Production CloudKit schema;
version 1.2.0 introduces no data migration or replacement entity.

## Area

`Area` groups work and supplies the emoji, color, behavior type, goal, schedule, and accumulated progress.

Persisted data includes:

- identity, name, emoji, color, and sort order;
- type (`neutral`, `habit`, or `nice`);
- optional stable system role (`systemRoleRawValue`); `taskInbox` identifies the
  built-in `その他` Area independently of its localized display name;
- goal unit, target, period, and schedule configuration;
- optional `habitPausePeriodsRawValue`, a JSON array of normalized pause
  intervals with inclusive start and exclusive optional end dates;
- accumulated occurrences, focused seconds, and supporting progress state;
- creation/update timestamps and archive state.

System Area `その他` is stored like other Areas but hidden from
Area management. Exactly one active `taskInbox` must exist. Legacy stores
without the role are recognized by the reserved system signature. If local or
CloudKit races produce duplicates, `DefaultAreaReconciler` keeps the oldest
record, reconnects Todo and Flow history to it, and soft-archives the others.

Habit pause periods stay inside `Area` rather than introducing another
SwiftData entity. The optional scalar keeps existing stores and CloudKit
lightweight migration compatible. Pausing changes future planning only:
completed/progressed Todos and persisted Flow records are never removed.

## Project (1.4.0)

The schema adds `Project` as its sixth entity. Stored fields are `id`, `name`,
`notes`, `createdAt`, `updatedAt`, `completedAt`, optional `habitSettingsRawValue`, and optional `direction`
(the parent Area). `Area.projects` and `Project.todos` are optional inverse
arrays; `Todo.project` is an optional to-one relationship. Deletion rules are
nullifying, with no cascade into Tasks or history. Required scalars have defaults;
there are no uniqueness constraints, entity/field renames or backfills.

Existing stores migrate additively. Existing Tasks keep a nil Project and their
canonical Area. `ProjectTests.existingStoreMigratesWithoutLosingIdentityOrHistory`
creates an on-disk store with the frozen pre-Project schema, reopens it with the
current schema, checks UUIDs, progress, Flow and segment links, then assigns a
Project. Local migration does not establish cross-device synchronization.

CloudKit materializes `CD_Project` and the String `CD_Todo.CD_project` link.
Inverse arrays use the existing Core Data CloudKit relationship representation,
not new array fields on `CD_Direction`. See [CloudKit](CLOUDKIT.md) for the live
deployment evidence and the remaining signed-device check. Reset All Data also
removes Projects; ordinary Area archive/restore preserves them.

### Project Habit compatibility

`Project.habitSettingsRawValue: String?` stores a Codable goal configuration plus
first activation date and inactive intervals. Nil means never enabled. Disabling
retains the value; it does not erase its schedule or lifecycle history. The memo
field remains persisted although its editor was removed.

`Todo.habitOwnerKeyRawValue: String?` stamps `area:<UUID>` or `project:<UUID>` on
new explicit generated occurrences. It is immutable during Task editing and
prevents merging unrelated owners while CloudKit relationships resolve. A matching
key reserves an occurrence for planning; mutation/deduplication/statistics defer
until the relationships agree with it. Legacy nil uses the prior relationship
inference. No existing IDs, raw values or history are rewritten.

Both fields are additive nullable strings. `ProjectHabitTests` upgrades an on-disk
pre-Habit Project store, checking Project/Task identity, notes, assignment and
Task time/reminder before enabling the new Habit. `PreProjectHabitSchema` freezes
that prior shape. CloudKit names are `CD_Project.CD_habitSettingsRawValue` and
`CD_Todo.CD_habitOwnerKeyRawValue`; no new index is required because these values
are decoded after fetching rather than used as server predicates.

## Todo

`Todo` is the actionable record for both manually created Tasks and generated Habit instances.

Persisted data includes:

- identity, title, notes (`メモ`), code-facing Area (`direction` in persistence), scheduled date, and optional `hashtagsRawValue`;
- priority and optional `余裕があれば` state;
- measurement type (`check`, `focusBlocks`, or `minutes`), planned amount, actual progress, and focused seconds;
- active/completed status, completion timestamp, generation metadata, and sort order;
- creation/update timestamps and deletion state.

Task timing adds `scheduledTimeMinutes: Int?` (0–1439),
`reminderEnabled: Bool = false`, and `scheduledTimeUpdatedAt: Date?`.
All are additive scalars; old records migrate with no clock and no reminder.
`scheduledDate` remains the existing day assignment, with no entity/field renames.
Only actual clock/reminder changes update the timing timestamp, including an
explicit clear. Habit and connector duplicate reconciliation copy the latest
explicit timing pair with a deterministic UUID tie-break; unrelated progress or
newly generated occurrences cannot erase it. Existing date-selection rules
remain unchanged. Timing fields participate in save-failure restoration.

`Todo.notes` stores the Task-level memo. A Flow-specific result is stored on
`FlowSession.result`; linked Flow currently mirrors that text to `Todo.notes`,
while Area-only Flow remains fully descriptive without a Todo.

An automatically generated Habit Todo is uniquely identified at the domain level by its Area UUID and local calendar day. SwiftData does not provide a compound uniqueness constraint for this relationship/date projection, so `HabitTodoMaterializer` enforces the invariant before generation on both platforms. A duplicate reconciliation retains one active Todo, reconnects its FlowSession and FlowSegment relationships, merges progress and user-authored fields, and soft-deletes the redundant rows. This repair is safe to repeat after CloudKit imports.

When an existing Habit Area changes, `HabitScheduleChangeReconciler`
updates its unstarted current/future Todo projections in the same save
transaction. Invalid occurrences are soft-deleted and missing eligible dates
are inserted. Completed, progressed, focused, or Flow-linked Todos remain
untouched so schedule edits cannot rewrite history.

Because CloudKit-compatible relationships are optional at the persistence
boundary, an imported Todo can temporarily or historically lose its Area
relationship. `OrphanTodoReconciler` restores an unambiguous Area from
linked Flow history or from one matching fixed-schedule Habit template. An
unresolved Todo is retained in storage but excluded from Task projections; it
must never be presented as the explicit system `その他` Area.

`hashtagsRawValue` is an optional JSON array of display values without `#`.
Normalization trims leading `#`, removes empty values, and deduplicates using a
locale-stable case-insensitive key while preserving the first spelling. The
optional field keeps existing local SwiftData stores migration-compatible.

`externalTaskLinkRawValue` is an optional JSON scalar on Todo containing the
connector provider, account, external task and source identifiers, original URL,
and last successful import date. Provider + account + external task identify one
import; moving the external task between sources retains its Todo and Flow links.
Credentials are never stored in this field. The migration is additive: the field
is nullable with a `nil` default, so existing local records require no backfill;
there are no field/entity renames or relationship changes, and the existing five
SwiftData entities remain. Deploy the added Development CloudKit field to
Production before distributing the connector release.

Imports create active Check Todos in non-Habit Areas, initially copy notes, and
map external due dates to `deadline`; local `scheduledDate` remains unset.
Refresh owns only title, deadline and link metadata. Local completion, memo,
measurement, planning, progress and Flow history remain under ThruFlow control;
missing external tasks and disconnected accounts never remove local records.
If the user later moves an imported Todo into a Habit Area, its external link
excludes it from occurrence generation, deduplication, schedule rewriting and
pause-driven removal.
`ConnectorTaskImporter` converges concurrent imports on the oldest Todo (UUID
breaks ties), reconnects FlowSession/FlowSegment references, preserves local
memos/completion, and rebuilds measured progress with `FlowProgressReconciler`.
Source-owned title, deadline, and link metadata come from the root record with
the latest successful import date (UUID breaks ties); local identity, Area and
priority remain with the deterministic oldest Todo.
Redundant Todos are soft-deleted with an optional `supersededByTodoID` inside the
same JSON scalar. This marker distinguishes merge tombstones from deliberate
user deletion, which must never be resurrected by a later import. Corrupt link
identity data fails visibly rather than being treated as an unlinked task.

## FlowSession

`FlowSession` stores one focused-work recording.

Persisted data includes:

- `id` and optional migration-safe `seriesID`;
- current Area and optional Todo;
- intent and optional result/memo text for that exact Flow;
- Flow mode, phase, and status raw values;
- start, planned end, actual end, and create/update timestamps;
- planned and actual focus seconds, planned break seconds, pause duration, pause flag, and interruption count;
- pause anchor, pre-pause phase, completion anchor, and break start anchor needed
  to reconstruct the exact timer state on another device;
- runtime revision and mutation UUID used to ignore stale cross-device state
  and resolve concurrent active sessions deterministically;
- a cascade relationship to its `FlowSegment` records.

Existing records with no `seriesID` are treated as a one-session series whose ID is the session ID.
New Sprint records persist the stable raw value `sprint`. The legacy
`twelveThree` value is accepted only while reading older local and CloudKit
records, then normal writes use `sprint`.

## FlowSegment

`FlowSegment` stores a Task/Area interval inside one `FlowSession`. Switching Task during focus does not create another FlowSession or reset the timer. A segment with at least 60 focused seconds is closed before the next segment opens. A shorter current segment is treated as a mistaken context selection and reassigned wholesale to the new Task/Area; returning to the immediately preceding context merges those adjacent segments back together.

Persisted data includes:

- identity and parent FlowSession;
- Area and optional Todo used in that interval;
- wall-clock start/end dates;
- cumulative focused-second offsets at start/end.

The focused offsets exclude pauses and provide deterministic progress attribution.

## FlowBreak

`FlowBreak` stores an explicit rest between Flow sessions.

Persisted data includes:

- identity and `seriesID`;
- previous FlowSession ID and optional next FlowSession ID;
- rest start, timer-stop, series-connection, and optional manually adjusted end timestamps;
- planned rest duration and `長休憩` flag;
- creation/update timestamps and soft-delete timestamp.

The continuation deadline is derived as `startedAt + plannedDurationSeconds × 1.5`. A next Flow started on or before that deadline receives the same `seriesID`; a later Flow starts a new series. `connectedUntil` stores the original series connection point. Optional `adjustedEndAt` stores a historical duration correction without rewriting the planned break used by product policy.

When an adjusted end overlaps the next session, `FlowBreakEditor` shifts that session and every later FlowSession, FlowSegment, and FlowBreak in the same series by the overlap. Other series are never shifted. A shorter duration leaves a gap rather than pulling later history backward.

Normal continuation windows are:

| Flow size | Planned break | Series window |
| --- | ---: | ---: |
| Sprint | 3 min | 4 min 30 sec |
| Focus | 5 min | 7 min 30 sec |
| Deep | 10 min | 15 min |
| `長休憩` | 20 min | 30 min |

A 20-minute `長休憩` is selected after each additional 4 accumulated Blocks in the same series. It still starts only when the user manually starts rest.

## Retrospective Records

Retrospective entry reuses `Todo`, `FlowSession`, and `FlowSegment`; it does not
persist a separate history-record entity. A missing eligible historical Habit
occurrence becomes a normal Todo linked to its Habit Area and scheduled on
the selected day. Check completion stores `completedAt` and creates no Flow.
Block, Minute, and Area-only records store an explicit completed Flow from
the selected start/end interval. Area-only Flow keeps `todo` nil.

## Transient And Derived Data

The following are not separate database entities:

- `FlowTimerState`: the in-memory value used by `FlowTimerEngine`; its canonical
  reconstructable fields are projected to and from the active `FlowSession`;
- dashboard stream shape, speed, palette, totals, and timeline geometry;
- contribution-grid cells, calendar items, overlap lanes, and history sections;
- Block display values derived from exact focused seconds;
- the Flow series itself, which is reconstructed from `seriesID`, `FlowSession`, and `FlowBreak` records.

The active timer is restored from absolute timestamps and persisted
`FlowSession` runtime fields. Runtime revisions affect synchronization only and
never change Flow credit. Decorative animation state is never persisted.

`履歴` does not add a calendar table. `HistoryCalendarBuilder` projects `FlowSession`/`FlowSegment` as separate timed focus entries and `FlowBreak` as separate timed rest entries. Each projected focus item keeps a transient reference to its source `FlowSegment`; this reference is presentation state and is not persisted. Search matches the projected segment's own Task and Area instead of every sibling segment in the parent session. Editing or deleting a projected segment changes only that interval, preserves sibling contexts, and then rebuilds the parent session's aggregate duration, bounds, current context, and measured Task progress. Legacy sessions without segments continue to use the whole-session editor. Dragging a completed Flow changes the session's actual time fields and applies the same offset to every segment; creation timestamps, duration, and measured progress remain unchanged. The dashboard independently derives its continuous series spans from `seriesID`; it does not merge or rewrite persisted records. Completed and pending Todos are excluded from calendar projection; completion timestamps remain available to Task statistics and summaries. Calendar range, selected inspector item, filtering, responsive breakpoints, scroll position, compact rendering, minimum visual duration, and overlap lanes are presentation state.

A manually added calendar Flow uses the existing FlowSession and FlowSegment schema. It is completed immediately, uses its own ID as `seriesID`, and stores exact start/end seconds. Block/Minute Todo progress and Area focus totals are projections rebuilt from all credited persisted FlowSession/FlowSegment records after every history mutation and once at app launch; they are not trusted as independent incremental counters. This allows deletion or shortening of old Flow to reopen a Task when its remaining history no longer reaches the target. Check Todo state remains manual. Linking a Flow to a Task never completes it independently of the measured target. No manual FlowBreak is created. Dashboard carousel values and comparisons are derived projections and add no persistence fields.

Retrospective recording introduces no new persistence entity. `HistoryTaskRecordEditor` either updates an existing Todo occurrence from the selected calendar day, inserts a normal Todo whose `scheduledDate` is that day, or creates a completed FlowSession/FlowSegment pair. In Task context, a Check record stores `isManuallyCompleted`/`completedAt` and creates no FlowSession, while Block and Minute records create Flow and use normal reconciliation. In Flow context, an optional Todo is only a link: even a checkbox Todo remains incomplete and the command always creates Flow. Area context creates Flow with no Todo. Scheduled zero-Flow Todos are selectable by this command but remain excluded from History aggregates and calendar projection until actual Flow exists.

Starting Flow with only an Area leaves `FlowSession.todo` and
`FlowSegment.todo` nil; it does not create a Todo implicitly. The Area,
focus history, and optional Flow result remain persisted and editable. In
History the user may explicitly link an existing Task or invoke
`タスクを追加`, which opens normal Task creation with Area and date
preselected. Creating a Task is never an automatic side effect of finishing or
editing Area-only Flow.

Connector completion adds only optional fields inside the existing external-link
JSON (`remoteCompletion`, `completionChanges`, `acknowledgedCompletionIDs`).
Pending commands contain UUID, target boolean and timestamp; no tokens or new
SwiftData fields/entities are introduced. Checkbox and command persist together.
Local Flow counters and relationships are untouched by incoming completion.

### Legacy Flow recording identity

Earlier clients used the optional `FlowSession.recordingDeviceID` for Toggl export.
Version 1.5.1 preserves this field and previously stored values for CloudKit and
SwiftData compatibility. New sessions use its existing nil default. The retired
device identity and export queue are outside SwiftData. This change requires
neither a schema deployment nor a migration of focus history.

### Habit occurrence identity (1.3.1)

`Todo.habitOccurrence: Bool? = nil` is an additive optional scalar. Manual creation
on macOS, iOS, watchOS, and history recording writes `false`; Habit generation writes
`true`. Older stores and CloudKit records read `nil` and preserve legacy Area-based
classification. No existing records are rewritten or guessed from their titles.

## Minimum Habit rest days (1.4.2)

`Direction.minimumRestDays` is an optional Int scalar, nil for older stores.
`ProjectHabitSettings.minimumRestDays` is an optional JSON member inside the
existing `Project.habitSettingsRawValue` String. Missing values resolve to zero,
preserving old JSON decoding and existing schedules. No entity or relationship
is renamed. The new Area property is included in editor save rollback.
