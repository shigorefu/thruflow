# CloudKit

## 2.0.0 preview check — 2026-12-25

Inspected Record Types and Indexes in CloudKit Console, team `BR727PS795`,
container `iCloud.com.shigorefu.thruflow`, Production. Counts below exclude
the six metadata fields. All six `CD_id` fields were queryable.

| Record | App fields | Queryable | Sortable | Searchable |
| --- | ---: | ---: | ---: | ---: |
| CD_Direction | 20 | 19 | 19 | 11 |
| CD_FlowBreak | 14 | 14 | 14 | 5 |
| CD_FlowSegment | 10 | 10 | 10 | 5 |
| CD_FlowSession | 28 | 27 | 27 | 12 |
| CD_Project | 9 | 8 | 8 | 5 |
| CD_Todo | 28 | 25 | 25 | 10 |

The existing Todo direction and project fields were STRING, habitOccurrence
and isRoomIfPossible were INT64, and scheduledDate was DATE/TIME. No user
records were queried in Console. No deployment or edits were performed.
Development was not changed. The preview's two Activity entities are private
to the beta. The beta has no iCloud entitlement and does not test device
exchange. A later iCloud build requires a separate live schema comparison
and device checks before distribution.

## Configuration (1.x)

- Apple Developer Team: `BR727PS795`.
- macOS and iOS bundle identifier: `com.shigorefu.thruflow`.
- Test bundle identifiers use the lowercase suffixes `.tests` and `.uitests`.
- Shared container: `iCloud.com.shigorefu.thruflow`.
- Service: CloudKit private database. There is no public/shared database product
  behavior in version 1.x.
- iOS minimum deployment target: 17.0. Delivery builds use Xcode 27.2 and iOS
  SDK 27.2 without raising the deployment target.
- macOS minimum deployment target: 14.0; watchOS minimum deployment target: 10.0.

Both app targets contain the CloudKit entitlement. `AppModelContainerFactory`
uses the same SwiftData schema and private container on normal signed runs.
macOS additionally verifies the entitlement on the running process before
opening the CloudKit-backed store. iOS device builds rely on the signed target
entitlement; the simulator is rejected earlier by the platform check and stays
local-only.

Development and Production use separate persistent store files so Core Data's
CloudKit export metadata cannot leak between environments. Debug builds use
`default-development.store`; Release, TestFlight, and App Store builds retain
the existing `default.store`. The Production filename must not change because
it owns shipped user data. A new Debug store repopulates from Development
CloudKit on its first signed run. Widgets continue using App Group snapshots
and never open either SwiftData store.

## Ordinary macOS Xcode Run

The shared `ThruFlow` scheme runs the macOS app with the Release configuration.
The macOS target explicitly requests the `Production` CloudKit environment in
Release and `Development` in Debug through `CLOUDKIT_ENVIRONMENT`. This keeps
the signed environment aligned with the existing store selection: ordinary Run
uses `default.store`, while Debug uses `default-development.store`. The APNs
environment setting is separate and does not select the CloudKit database.

The scheme's Test action remains Debug. Demo, onboarding, screenshot, iOS and
Watch schemes retain their existing configurations. No records are copied
between environments, and neither persistent store is reset. Ordinary macOS
Run uses the existing Release APNs configuration and optimized executable;
CloudKit access still requires valid signing and an available iCloud account.

Verification on 2026-11-28: the signed macOS Release build completed using
`DerivedData/macOS-Release`. Both its generated `.xcent` and the built app's
signed entitlements contain CloudKit environment `Production` and container
`iCloud.com.shigorefu.thruflow`; `codesign --verify --deep --strict` passed.
Resolved Debug build settings retain `CLOUDKIT_ENVIRONMENT = Development` and
`DEBUG`. The existing Apple Development profile supplies the development APNs
entitlement independently of CloudKit. The app was not launched, no live schema
was inspected or changed, and real cross-device exchange remains unverified by
this configuration check.

## Persistence Naming Compatibility

Version 1.2.0 renames application symbols and files to `Area`, but does not
rename the stored model. The `@Model` runtime class remains `Direction`, and
the Todo, FlowSession, and FlowSegment relationship fields remain `direction`.
CloudKit therefore continues using the existing entity and fields; no schema
migration, duplicate Area entity, or record copy is introduced. A schema
contract test guards these exact names.

## Connector Link Migration — Released in 1.3.0

Connectors add only `Todo.externalTaskLinkRawValue`, a nullable String scalar
with a `nil` default. Existing Todos stay unlinked and require no backfill.
The five entity names and all relationship names remain unchanged. The JSON
contains provider/account/task/source identity, original URL, last import time,
and an optional duplicate-repair marker; never access or refresh tokens.

Credential storage and list-to-Area configuration are device-local. Only
imported Tasks and their non-secret link metadata follow private CloudKit.
Concurrent imports converge through `ConnectorTaskImporter` during normal
persistence repair, reconnecting FlowSession/FlowSegment history to the
canonical Task. Genuine local deletions cannot be resurrected by later imports.

Before distributing a connector build, run a migration against a backed-up copy
of an existing store, initialize and inspect the new field in Development, then
deploy that additive field to Production. Verify real signed Mac/iPhone imports,
source moves, concurrent imports, and late-arriving Flow records. In-memory
schema and reconciliation tests do not validate production deployment or actual
CloudKit delivery. Native OAuth signing has additional Associated Domains gates
in [Connectors](CONNECTORS.md).

## Local And Test Modes

- Unit/UI tests use an in-memory `ModelConfiguration` with CloudKit disabled.
- iOS Simulator uses a persistent local SwiftData store with CloudKit disabled
  because simulator builds do not receive the iCloud container entitlement.
- Unsigned and ad-hoc macOS diagnostic builds use the persistent local store
  when the running process does not contain the configured iCloud container entitlement.
  This prevents Core Data's CloudKit setup from terminating the process while
  preserving CloudKit for normally signed application builds.
- Set `THRUFLOW_DISABLE_CLOUDKIT=1` for a persistent local-only development run.
- Pass `--local-store` for the same local-only behavior from a scheme.

These modes exist for deterministic development. They must not introduce a
second model schema or different domain behavior.

## Error And Sync Visibility

A successful local SwiftData save means the change is durable on that device;
it does not prove that CloudKit has already exported it. SwiftData save and
fetch failures are handled explicitly and logged by `PersistenceIssueCenter`.
User-initiated failures roll back pending changes and show a recoverable alert.
CloudKit account status and persistent-container import/export events drive the
read-only iCloud status in Settings. A failed CloudKit event is shown as a sync
problem without blocking subsequent local work or changing the local-first data
model.

## System Area Convergence

The built-in `その他` Area is identified by the stable optional
`systemRoleRawValue = taskInbox`, not by its localized name. The optional field
keeps existing SwiftData stores lightweight-migration compatible.

Two devices can create the built-in Area while offline before either sees
the other's record. After CloudKit imports both records,
`DefaultAreaReconciler` deterministically keeps the oldest record (UUID is
the tie-breaker), reconnects Todo and Flow relationships, and soft-archives the
duplicates. The reconciliation uses the existing active persistence polling
cycle; it does not add another timer or require CloudKit for local-only runs.

The new optional field must be present in the Development schema and deployed
to Production with the rest of the SwiftData schema before release.

## Development Verification

1. Sign in to an Apple ID with iCloud Drive enabled on the Mac and iPhone.
2. In Xcode, select team `BR727PS795` for both application targets.
3. Connect the iPhone once and trust the Mac so Xcode can register the device
   and create the `com.shigorefu.thruflow` development profile.
4. Run both signed apps. The development schema is materialized from the
   SwiftData model when the CloudKit-backed store starts.
5. Create or edit an Area/Task/Flow on one device and verify it arrives on
   the other after both apps have had network time to process CloudKit changes.
6. Start Flow on one device while the other application is active. Verify that
   Task, Area, mode, phase, pause state, and remaining time are adopted
   without restarting the timer. Repeat the command in the opposite direction.

Simulator builds cannot validate CloudKit synchronization because Xcode strips
the iCloud container entitlement for the simulator SDK. Use signed macOS and
physical iPhone builds for synchronization diagnostics.

## Active Flow Runtime

The active timer is synchronized through the current `FlowSession`. Absolute
timestamps, pause/break anchors, and a runtime revision allow another client to
reconstruct the timer without transferring per-second ticks. macOS, iOS, and
watchOS reconcile on launch, foreground entry, and while active. Once the
synchronization lifecycle has started, a completed CloudKit import also invokes
the same reconciliation path even after foreground polling stops. This allows a
remote stop or phase change to cancel the receiving device's obsolete local
completion and forgotten-timer notifications. The same timer reconciliation
mechanism works in local-only mode.

CloudKit does not provide a guaranteed real-time wakeup channel for a suspended
application. If the iPhone app is suspended when Flow starts on macOS, the
session is adopted the next time iOS receives and processes the CloudKit change,
typically when the app becomes active. Guaranteed background creation or
updating of Dynamic Island requires ActivityKit push tokens and an APNs
provider. That server-assisted transport is not part of the current private
CloudKit implementation and remains deferred. D-042 allows local
connectors independently of APNs; they do not change timer delivery. In 1.x,
a suspended iPhone Live Activity may remain at `00:00` until the application
next launches or becomes active; the canonical Flow still
advances from its absolute timestamps. The same delivery limitation applies to
notification cancellation when a device is offline or the user has force-quit
the app; the next received import or foreground reconciliation removes the
obsolete requests.

## Production Schema

Before distributing a build, open CloudKit Console for
`iCloud.com.shigorefu.thruflow`, inspect the Development schema and indexes, then
deploy that schema to Production. Do not deploy schema changes casually:
production CloudKit schema changes are forward-only and must remain compatible
with existing app versions and local SwiftData stores.

## Provisioning Requirements

Signed CloudKit verification requires registered physical devices and matching
development profiles for every tested target. TestFlight/App Store archives
additionally require an Apple Distribution certificate and current App Store
provisioning profiles for the app and each embedded extension. These signing
assets stay outside the repository and must be checked in Xcode and App Store
Connect as part of every release gate.

The former Toggl integration added the optional String `FlowSession.recordingDeviceID`.
Version 1.5.1 retains the deployed field for compatibility with existing devices.
New sessions use the nil default. Removing the exporter changes application code only.

### 1.3.1 Habit occurrence field

The optional `Todo.habitOccurrence` Boolean is represented in CloudKit as
`CD_Todo.CD_habitOccurrence` (`INT64`). It was added in Development and deployed
to Production on 2026-09-20; the Production field was verified after reloading
CloudKit Console. Missing values
retain legacy classification. Older clients do not understand independent Tasks
in Habit Areas and can still merge them: use updated clients on all devices for
this workflow. Local tests do not validate Production schema deployment.

### Production schema repair — 2026-09-18

CloudKit Console confirmed deployment of two missing String fields to Production:
`CD_FlowSession.CD_recordingDeviceID` and `CD_Todo.CD_externalTaskLinkRawValue`.
Both were missing from Development as well and were added there first. The reviewed
deployment changed two record types, with no index or security-role changes.
The missing recording-device field had caused CKError 12/2006 and rejected a batch
of 80 records from the installed 1.3.0 (11) macOS app. No records were deleted or reset.
This deployment does not include the 1.3.1 `habitOccurrence` field described above.

### Production schema repair — 2026-09-20

The installed Mac app was 1.3.0 (11), signed for Production; the maintainer
reported iPhone 1.3.1. Production logs showed an iPhone private-database
`RecordSave` rejected with `BAD_REQUEST` at 04:10:43 UTC, while a Mac export
completed at 04:10:02 UTC. The server entry did not expose a field-level cause.
Inspection confirmed `CD_Todo.CD_habitOccurrence` was absent from both schemas.
Added the optional field as `INT64` in Development and deployed it to Production.
The reviewed deployment changed one field on one record type, with no index
or security-role changes. A fresh Production page showed 27 CD_Todo fields,
including `CD_habitOccurrence`. No user records or stores were deleted/reset.

After the deployment, the maintainer confirmed on 2026-09-20 that cross-device
synchronization worked again. This is user-confirmed recovery, not an automated
record-by-record comparison. Existing 1.3.0 clients still lack the independent-Task/
Habit classification rules added in 1.3.1; use updated clients on both devices.


### 1.4.0 (13) release preparation — 2026-10-16

The initial live Production inspection was blocked: `cktool`
reported no management token, and CloudKit Console opened the Apple Account
sign-in screen. No schema deployment or user-data mutation was performed.
This initial result is superseded by the authenticated inspection below; prior
1.3.1 evidence alone was not treated as a current schema check.


### Projects and Area restoration — 2026-10-16

After the maintainer authenticated, both live environments of
`iCloud.com.shigorefu.thruflow` (team `BR727PS795`) were inspected in CloudKit
Console. Their exported schemas contained the same five application record
types and lacked three fields already used by the app, as well as Projects.
The full Development schema was imported with additive changes only:

| Record type | Added fields | CloudKit types |
| --- | --- | --- |
| `CD_Direction` | `CD_weekdayMask` | `INT64` |
| `CD_Todo` | `CD_archivedAt`, `CD_deadline` | `TIMESTAMP` (Date/Time in Console) |
| `CD_Todo` | `CD_project` | `STRING` |
| `CD_Project` | `CD_id`, `CD_name`, `CD_notes`, `CD_direction`, `CD_entityName` | `STRING` |
| `CD_Project` | `CD_createdAt`, `CD_updatedAt`, `CD_completedAt` | `TIMESTAMP` |

The relationships use the same Core Data CloudKit String representation as
existing to-one links; inverse collections are not added as array fields.
New scalar fields have Queryable/Sortable indexes; String fields also have
Searchable indexes, matching the existing generated schema convention.
The reviewed deployment diff showed 2 new indexes on Direction, 7 on Todo and
21 on Project. It removed or altered no existing fields, indexes or permissions.
The new record type follows the existing record-type grants; app records remain
in the user's private database. No user records or stores were modified/reset.

Console first reported a successful Development import, then **Changes Deployed:
The schema is deployed to Production**. After switching to Production and
reloading, the record list showed `CD_Project` (14 fields including metadata),
`CD_Direction` (25) and `CD_Todo` (30). The fields and their indexes above were
read back on the live Production detail pages. The additive Development revision
was `b1314881-c95b-11f1-a6b6-bfa6b1f81655`.

This verifies the deployed schema, not physical-device synchronization. A signed
Mac/iPhone exchange creating, editing and completing a Project and assigning a
Task still needs to run before distribution. Local migration was verified against
a disk store with the pre-Project schema, preserving identities, progress and
Flow history; the full 499-test suite passed.


### Task times and reminders — 2026-10-18

After the maintainer renewed the CloudKit Console session, both live schemas for
`iCloud.com.shigorefu.thruflow` (team `BR727PS795`) were inspected. Their schema
exports matched before this change, with six application record types and
`CD_Todo` containing 30 fields including metadata. Both lacked the new timing
fields. Added these fields in Development using the record-type editor:

| Record type | Added field | CloudKit type | Indexes |
| --- | --- | --- | --- |
| `CD_Todo` | `CD_scheduledTimeMinutes` | `INT64` | Queryable, Sortable |
| `CD_Todo` | `CD_reminderEnabled` | `INT64` | Queryable, Sortable |
| `CD_Todo` | `CD_scheduledTimeUpdatedAt` | `TIMESTAMP` | Queryable, Sortable |

The exact deployment diff contained only these three additive field lines,
each with both indexes. Existing fields, record types and security grants were
unchanged. The Development revision reviewed was
`72af16b0-cab3-11f1-bd59-17680b734955`. Console confirmed **Changes Deployed**.
After switching to Production and reloading, `CD_Todo` showed 33 fields; all
three names, types and Queryable/Sortable indexes were read back on its live
field page. No user records or local stores were modified or reset.

Legacy records retain no time and reminders off. Permission remains device-local;
only the time, reminder preference and timing revision synchronize. Completion,
archival or time changes update local notification requests after a save/import
is processed; an offline or force-quit device may retain an obsolete request
until its next reconciliation. Actual signed Mac/iPhone exchange and notification
delivery remain unverified and are required before distribution. Full local
validation passed 521 tests, including disk migration and timing reconciliation;
see [Release](RELEASE.md) for platform evidence and remaining gates.


### Project Habits and stable ownership — 2026-10-23

After the maintainer renewed the Console session, live Development and Production
for `iCloud.com.shigorefu.thruflow` (team `BR727PS795`) were compared. Both lacked
the two new optional scalar fields. Added these fields in Development:

| Record type | Added field | CloudKit type | Indexes |
| --- | --- | --- | --- |
| `CD_Project` | `CD_habitSettingsRawValue` | `STRING` | None |
| `CD_Todo` | `CD_habitOwnerKeyRawValue` | `STRING` | None |

No server predicate or sort uses these fields; reconciliation resolves ownership
locally. Existing indexes, types and security grants were preserved. The reviewed
Development revision was `51ee2b30-ce98-11f1-8d2d-dfc7f3b9cc0b`; the deployment
diff contained only these two additive fields. Console confirmed **Changes
Deployed**. After switching to Production and reloading, its record list showed
15 Project fields and 34 Todo fields, including metadata. Both new names and
STRING types were read back on their live field pages. No user records or stores
were reset. Screenshot evidence was saved locally during the task.

Old Projects default to no Habit; legacy Todos infer ownership from relationships.
New generated Todos carry a stable owner key, so incomplete relationship imports
cannot merge unrelated Area/Project occurrences. The full local suite passed 550
tests, including disk migration and both relationship arrival orders. Actual
signed Mac/iPhone exchange of Project settings and generated occurrences remains
unverified and must be checked before distribution.


### Release 1.4.0 build 14 preparation — 2026-10-29

Inspected the live Production field pages in CloudKit Console for
`iCloud.com.shigorefu.thruflow`, team `BR727PS795`. The six application record
types contained these field counts including metadata: Direction 25, Project 15,
Todo 34, FlowSession 34, FlowSegment 16 and FlowBreak 20. Existing field types
and indexes were read on each page. In particular, Todo task timing fields
remain INT64/TIMESTAMP with Queryable and Sortable indexes, the Project
`CD_habitSettingsRawValue` and Todo `CD_habitOwnerKeyRawValue` remain STRING
without indexes, and Project relationships are present. No schema or user
records were changed. This build's month-label correction adds no fields.

Production schema inspection passed; actual signed Mac/iPhone exchange and
notification delivery were not exercised during this preparation. Those
distribution gates remain open.

### 1.4.1 mode persistence verification — 2026-10-30

No model fields, record types or indexes change. Attempted to inspect live
Production for `iCloud.com.shigorefu.thruflow`; CloudKit Console redirected to
Apple Account sign-in. Live schema inspection and signed Mac/iPhone exchange
remain unverified for this change. The previous inspection is not treated as
a fresh verification. No cloud records or schema were modified.

### Release 1.4.1 build 15 preparation — 2026-11-10

Inspected the live Production field pages for
`iCloud.com.shigorefu.thruflow` (team `BR727PS795`). Counts including metadata:
Direction 25, Project 15, Todo 34, FlowSession 34, FlowSegment 16 and FlowBreak 20.
Direction goal and weekday mask, FlowSegment focus offsets, and FlowBreak
planned duration remain INT64 with Queryable and Sortable indexes. Todo's
scheduled time and reminder fields remain INT64 with Queryable and Sortable
indexes. Project Habit settings and the Todo Habit owner key remain STRING
without indexes. The release changes no persisted models or entitlements.
No schema deployment or data edits were made. Signed device exchange for this
build remains pending.

### Minimum Habit rest days — 2026-11-21

Inspected the live Development and Production schemas for team `BR727PS795`,
container `iCloud.com.shigorefu.thruflow`. Both initially lacked the new Area
property. Added `CD_Direction.CD_minimumRestDays` as nullable `INT64` in
Development using CloudKit Console. Deployment diff contained exactly that
one additive field, zero index changes and zero security-role changes.
Deployed it to Production and reloaded Production's `CD_Direction` fields;
`CD_minimumRestDays INT(64)` is present with no indexes. The app reads this
configuration from fetched Areas and does not query or sort on this field.

The reviewed full schema also retains
`CD_Project.CD_habitSettingsRawValue STRING`; Project rest days use an optional
member of that existing JSON value, requiring no extra CloudKit field.
No user records were edited. Signed Mac/iPhone exchange of this new setting
has not yet been verified.


## Release 1.5.0 (16) preparation — 2026-11-24

Read the live `iCloud.com.shigorefu.thruflow` **Production** field pages for
`CD_Direction`, `CD_Todo`, `CD_Project`, `CD_FlowSession`, `CD_FlowSegment` and
`CD_FlowBreak` in CloudKit Console. Direction's `CD_minimumRestDays INT(64)`
is present without indexes; Project's `CD_habitSettingsRawValue STRING` and
Todo's `CD_habitOwnerKeyRawValue STRING` are present without indexes. Todo's
`CD_scheduledTimeMinutes` and `CD_reminderEnabled` remain INT(64), and
`CD_scheduledTimeUpdatedAt` remains DATE/TIME, all Queryable/Sortable.
Task/Project and Flow relationships, runtime revision/mutation, timestamps and
focus counters are present with the existing indexes. Session's recording
device ID remains STRING without indexes. No fields, indexes, permissions or
user records were changed during this inspection.

Notification transport and its per-device switch use local preferences,
Keychain and the separate server queue; they introduce no SwiftData/CloudKit
model field. The minimum-rest-days addition from 1.4.2 is already deployed, as
recorded above, and was read back again here. Production schema inspection does
not establish a real Mac/iPhone exchange or notification delivery; exact-build
physical-device checks remain pending before distribution.

## Release 1.5.0 (16) delivery verification — 2026-11-25

After maintainer sign-in, read the live **Production** and **Development** field
pages in CloudKit Console for team `BR727PS795`, container
`iCloud.com.shigorefu.thruflow`: `CD_Direction`, `CD_Todo`, `CD_Project`,
`CD_FlowSession`, `CD_FlowSegment` and `CD_FlowBreak`. The existing fields, types
and single-field indexes match between both environments. In particular:

- Direction: `CD_minimumRestDays INT(64)`, no index.
- Project: `CD_habitSettingsRawValue STRING`, no index.
- Todo: `CD_habitOwnerKeyRawValue STRING`, no index; `CD_project STRING`
  Queryable/Searchable/Sortable; `CD_scheduledTimeMinutes` and
  `CD_reminderEnabled INT(64)`, plus `CD_scheduledTimeUpdatedAt DATE/TIME`,
  all Queryable/Sortable.
- FlowSession: `CD_recordingDeviceID STRING`, no index; runtime revision,
  runtime mutation ID, phase, timestamps and Task/Area relationships retain
  their existing indexes.
- FlowSegment: start/end focus counters and session/Task/Area relationships
  retain their existing types and indexes. FlowBreak retains duration,
  start/end anchors, series/session links and existing indexes.

Evidence is the live Console field tables at
`/dashboard/database/teams/BR727PS795/containers/iCloud.com.shigorefu.thruflow/`
`environments/{PRODUCTION,DEVELOPMENT}/types/{recordType}/fields`, read back
after selecting each environment/type. No fields, indexes, permissions or user
records were changed or deployed. The merged app source from PR #40 and the
subsequent signing-bootstrap tooling have no further persisted-model changes.
The protected delivery SHA can be set to the final reviewed candidate carrying
this verification record. Signed Mac/iPhone exchange and actual APNs/NSE delivery
remain separate physical-device checks; this schema inspection does not prove
either.

The delivery attestation was bound to final source
`435d5ae1df4662c31afb35fc9cbbabc60bc214ef` after confirming that app/project/model
source was unchanged from the inspected candidate.
[TestFlight delivery 45452911016](https://github.com/shigorefu/thruflow/actions/runs/45452911016)
then completed signed export validation, upload and Apple processing for both
1.5.0 (16) platforms. This completes binary delivery, while the physical-device
exchange and notification checks above retain their unverified status.


## SDK 27 rebuild, 1.5.0 (17) — 2026-11-25

Read the live **Production** field tables again for team `BR727PS795`, container
`iCloud.com.shigorefu.thruflow`, before the SDK 27 rebuild. Inspected
`CD_Direction` (26 total fields), `CD_Todo` (34), `CD_Project` (15),
`CD_FlowSession` (34), `CD_FlowSegment` (16) and `CD_FlowBreak` (20), including
six system metadata fields per type. Field names, types and required single-field
indexes remain consistent with the build 16 verification above: Direction rest
days, Project Habit settings, Todo owner/Project/time/reminder fields, Session
recording identity/runtime mutation/revision, Segment focus counters and Break
anchors are present. No schema or user records were changed or deployed.

Evidence: the live Production pages under
`/dashboard/database/teams/BR727PS795/containers/iCloud.com.shigorefu.thruflow/`
`environments/PRODUCTION/types/{recordType}/fields`. Development comparison and
schema deployment are not required for this rebuild because persisted models and
entitlements are unchanged. The protected attestation was bound to reviewed
source `3954656841faad130aeb60e63693adb201597b8c` after confirming the unchanged
model/app-source diff. TestFlight run
[45536774271](https://github.com/shigorefu/thruflow/actions/runs/45536774271)
used that source, passed the gate and delivered both SDK 27.2 build 17 binaries.
App Store Connect independently shows Production CloudKit entitlements in both
processed builds, including Watch inside the iOS package. The maintainer reports
that application checks are complete; no new independent physical-device sync
or notification check is claimed for the rebuilt binary. Documentation-only
follow-ups do not change this candidate source or justify another upload.


## 1.5.1 modernization inspection attempt — 2026-11-28

A read-only schema export for the existing Production container was attempted
while validating the 1.5.1 modernization. `cktool` could not read its authentication
token from Keychain (error `-50`), so no live schema was retrieved or compared.
The web CloudKit Console redirected to Apple login and did not expose the schema.
No persisted model/schema changes, store resets or CloudKit record mutations are
part of the modernization. Earlier schema evidence remains historical. The live
Production gate and actual Mac/iPhone exchange are unverified for this candidate;
retry with available authenticated access before distribution. See
[Release](RELEASE.md#151-modernization-validation--2026-11-28).

## Active timer scheduling verification — 2026-12-04

The change separates processing of ingested timer state from general local
maintenance. Stored record types, fields and indexes are unchanged. A
read-only export of the live Production schema for team `BR727PS795` and
container `iCloud.com.shigorefu.thruflow` could not proceed because
`cktool` had no management token. The signed Mac run and the separate-context
regression exercise different parts of the flow; neither verifies the live
schema or the transport latency between physical devices.


## Local iPhone beta and Production data previews

An iPhone build compiled with `THRUFLOW_LOCAL_BETA` uses its own application
container. To refresh the preview, transfer a consistent SQLite export to
`Library/Application Support/ProductionPreview-import.store` in that beta
container and relaunch the beta. The export captures the data present on the
source Mac at export time. Later Production changes require another export.

At cold launch the beta opens the imported database read-only, makes a new
SQLite backup under `ProductionPreview-copies`, and opens that working copy with
SwiftData CloudKit mirroring disabled. Changes made in the preview last until
the next cold launch. A successful mount releases older working generations.
Without an import, or if preparing or mounting the import fails, the beta opens
its independent local database. Production App Group, iCloud and APNs
entitlements are unnecessary for the preview.

## Release 1.5.1 (18) — 2026-12-08

Inspected the live Production schema export in CloudKit Console for team
`BR727PS795`, container `iCloud.com.shigorefu.thruflow`, and release source
`21a351e1a78c52157affd7656fdc01415301f7da`. The field names, types and index
attributes matched the build 17 inventory: Direction (26 fields), FlowBreak
(20), FlowSegment (16), FlowSession (34), Project (15) and Todo (34), including
system fields. Session runtime revision is queryable and sortable, and runtime
mutation ID is also searchable. No schema deployment was required. This check
read schema metadata only and did not exercise cross-device synchronization.

## Release 1.5.2 (19) — 2026-12-16

Inspected the live Production schema export in CloudKit Console for team
`BR727PS795`, container `iCloud.com.shigorefu.thruflow`, PR #53 source
`b59386282be7403235880a402d673854c0addd2e`. Field names, types and indexes
matched the previous inventory. Including system fields, Direction has 26,
FlowBreak 20, FlowSegment 16, FlowSession 34, Project 15 and Todo 34.
FlowSession runtimeRevision is queryable and sortable, and runtimeMutationID
is also searchable. No schema deployment was required. Cross-device exchange
was not tested in this schema check.

## Release 1.5.4 (21) — 2026-12-22 JST

After signing in to CloudKit Console, inspected the live Production schema
export for team `BR727PS795`, container `iCloud.com.shigorefu.thruflow`
and release commit `6e79063e74ffb6af6a0f073a35043656bda54a30`.
Field names, types and index attributes matched the previous inventory.
Counts including system fields were Direction 26, FlowBreak 20, FlowSegment 16,
FlowSession 34, Project 15 and Todo 34. FlowSession runtimeRevision is queryable
and sortable. runtimeMutationID is also searchable. No schema deployment was
needed. Only metadata was inspected. Signed cross-device exchange remains
unverified.
