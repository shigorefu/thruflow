# Release process

This document is the operational checklist for ThruFlow releases. Product scope remains in [`ROADMAP.md`](ROADMAP.md), and CloudKit details remain in [`CLOUDKIT.md`](CLOUDKIT.md).

## 1.5.4 (21) — published

The maintainer confirmed publication. The [Japanese App Store](https://apps.apple.com/jp/app/id6798609191)
lists version 1.5.4 with a release date of 2026-12-23 JST. The [GitHub release](https://github.com/shigorefu/thruflow/releases/tag/v1.5.4)
was published on 2026-12-24 JST and points to the uploaded source commit.

[GitHub Actions](https://github.com/shigorefu/thruflow/actions/runs/50931304833)
confirmed processing on 2026-12-22 of both iOS and macOS builds from
`6e79063e74ffb6af6a0f073a35043656bda54a30`. The first attempt stopped before
upload in the beta snapshot isolation test. The full suite passed on retry
with unchanged source. See [CloudKit](CLOUDKIT.md) for the Production check.
The compatible [notification service](NOTIFICATIONS.md) was deployed first.
Signed cross-device delivery remains unverified. Both platforms were subsequently
submitted to App Review with automatic release after approval.

## 1.5.3 (20)

Branch `1.5.3` starts from [1.5.2 (19)](https://github.com/shigorefu/thruflow/pull/53).
[GitHub Actions](https://github.com/shigorefu/thruflow/actions/runs/49738063048)
confirmed App Store Connect processing for both 1.5.2 binaries on 2026-12-16.

## 1.5.1 (18) publication candidate — 2026-12-08

[Five-language release notes](releases/1.5.1.md) accompany this candidate.
Build 18 follows the documented 1.5.0 (17) delivery on both platforms.
Before upload, confirm build availability in App Store Connect and inspect the
live Production CloudKit schema for the candidate SHA. Local schema export
could not authenticate on December 8 because cktool had no management token.
Generate and validate App Store distribution archives from the reviewed main
commit. The previous wired 1.5.1 (17) archives were for device testing.

## 1.5.1 Mac, iPhone and iPad feature architecture — 2026-12-01

The seven feature entry points, their data owners and update rules are described
in the [screen ownership table](ARCHITECTURE.md#screen-data-and-card-ownership).
The Mac and mobile reviews covered shared timer commands, History period and
live-rest projections, the retained ribbon renderer, Settings preferences and
provider rows. The phone keeps its tab bar and native sheets. The tablet keeps
its adaptable sidebar and multi-column layouts. Watch keeps its Canvas stream.

The signed Mac Release passed Build and Analyze with zero errors and zero
compiler or analyzer warnings. Its executable SHA-256 was
`571386887a9e977d8034442166392a81b0d12636340b37240c4a913580244498`. Strict
deep signature verification passed and the signed CloudKit environment was
Production. The persistence schema and version 1.5.1 (17) are unchanged.

The full Mac Demo suite passed all 734 tests, with zero failures and zero
skips. Xcode recorded two runner warnings during this action: a debugger ended
with signal 9 during app relaunch and Xcode could not collect coverage profiles
from the app container. The project tooling passed 33 tests and the notification
server passed 40. Architecture checks, the platform review map and the
five-language catalog also passed.

The same signed Mac executable then opened the local Production store.
Flow, Tasks, History, Areas, Statistics, Settings and Connectors displayed their
contents. The weekly charts remained available after closing Settings. Both
provider detail screens opened. No test record was added during this pass.

The generic iOS Release build and Analyze action also recorded zero errors
and zero compiler or analyzer warnings. The iPhone executable SHA-256 was
`9f5c181fd9d83c4e41de4da7d09102fc51b4bd89a3037942f36dec53f1683f72`. The
unsigned iOS product contains the Watch app and both iOS extensions.

On the iPhone 17 simulator, all five tabs and both sheets opened from their
normal entry points. An unsaved `Qa1` task, the December Statistics period
and the empty Archives selection survived round trips. The newly started rest
showed 00:00, then 02:12 after visiting other tabs. Opening its editor showed
08:00–08:02. Settings closed with its native Done button. Reminders and Todoist
each opened the correct provider-specific connection screen. Two pre-minute
frames and the first earned Area colour are documented alongside the
[optimized simulator comparison](PERFORMANCE.md#iphone-flow-and-tab-switching--2026-12-01).

On the 11-inch iPad Pro (M5) simulator in landscape, Flow used two columns,
History showed six focus records across a seven-day timeline, and Areas showed
three columns including an empty group. The selected Tasks date survived a
round trip through Statistics. The populated weekly report showed 2 h 54 min.
Its charts stayed visible underneath the Settings and Connectors sheets and
the selected sidebar destination survived both dismissals. Both provider detail
screens opened. The Settings reset confirmation was cancelled in Demo.

Matching 2× iPad screenshots show that the Connectors and Settings glyphs moved
36 pixels (18 pt) left. Their centers now match the Statistics glyph within
half a pixel. The action rows are spaced 44 pt apart. The iPhone and iPad ran
iOS/iPadOS 27.2. The iOS 17 navigation fallback received source and compilation
checks only.

## 1.5.1 navigation, Flow and connector validation — 2026-12-01

Version 1.5.1 (17) was exercised in Mac Demo and then on a signed Mac Release
with the local Production store. The sidebar checks cover Flow, Tasks, History,
Areas, Statistics, Settings and Connectors. A Tasks draft and the Statistics
period survived a trip to another screen. The saved three-minute focus session
was still present. Release process measurements and the first-minute Flow color
check are recorded in [Performance](PERFORMANCE.md#mac-sidebar-switching--2026-12-01).

Both Xcode Release builds and both Analyze actions completed with zero errors
and zero compiler or analyzer warnings. The macOS executable passed strict deep signature verification
and carries the Production CloudKit entitlement. Its SHA-256 is
`140fb1b0618c1a89d596d1d75c6cfd34d86a5b902e6426d9ee30d7ed9a451914`. The
unsigned generic iOS build includes the Watch app and its extensions.

The full Mac Demo test action passed 725 tests with zero failures or skips.
Xcode recorded two test-runner warnings. A debugger session ended with signal
9 during app relaunch and Xcode could not collect coverage profiles from the
private app container. The architecture checks and platform review map passed,
along with 33 project tooling tests and 40 notification-server tests.

| Mobile Demo destination | Checks performed in Xcode 27.2 |
| --- | --- |
| iPhone 17 simulator, portrait | Opened all five tabs and Settings. Entered a draft with the keyboard and returned to it on the selected day after visiting Statistics. Checked the monthly report. On the final build, the Connectors sheet showed exactly Apple Reminders and Todoist, and each detail screen displayed its connection button. |
| 11-inch iPad Pro (M5) simulator, landscape | Checked the sidebar, two-column Flow and wide Statistics cards. The selected Tasks date survived a round trip. Opened the Connectors sheet and checked its two provider choices. |

Mac, iPhone and iPad expose Apple Reminders and Todoist. New focus sessions have
no export to Toggl. Legacy time entries and the optional recording-device field
are preserved. The final Mac and iOS application binaries, five localization
tables per platform and compiled asset catalogs were checked for the retired
connector. Both catalogs contain only Reminders and Todoist provider artwork.
The verification also covered navigation and injected connector tests.
The macOS and iOS reviews agreed on card ownership, calendar invalidation and
shared widget publication. The Mac retains its keyboard suggestion panel,
the phone its tabs, and the iPad its sidebar. All five supported languages
were checked for affected connector copy. The final catalog contained 721 keys
with all supported translations and no stale entries.

Live provider authorization, physical-device sync, placement of a signed
widget on a user's device and App Store distribution were outside this check.

## 1.5.1 modernization validation — 2026-11-28

This work remains on the maintainer-selected `1.5.1` branch and retains version
1.5.1 (17). The starting source is `26539954b69a648494926c6721d1fac62c38a330`;
integration `41223a9` incorporates the existing 1.5.1 candidate `a24fb94` before
further scoped scheduling/card work. The earlier candidate evidence below is
historical; it does not verify the final modernization diff.

The selected Mac renderer/ring implementation is source `f2ea63c`. Its signed
Release executable SHA-256 is
`737cd2318f0fd732228f7a659ff56c0773a278f373bb7c6bb596f0ba893b5538`,
with Production CloudKit. The final native suite passed 699 tests, 0 failures,
0 skipped; 33 portable checks passed. Actual foreground Flow with a stopped timer
measured 0.026037% process CPU over 38.9983 seconds; hidden Flow measured
0.011189% over 16.0180 seconds. Mode selection and continued countdown were
checked on an exact-source disposable fixture, without starting a real user
timer; frame-by-frame easing was not verified. After real-app relaunch, timer
context initially defaulted and the original Habit/Task was manually reselected.
The exact-source fixture measured moving idle at 0.13895% over 22.0000 seconds
and active Standard at 2.88164% over only 4.0002 eligible seconds. The active
observation is exploratory; focus loss excluded the rest, and hidden running-timer
capture yielded no eligible intervals or mean. Retained transform changes were
observed; actual compositor FPS, GPU energy and sustained active/hidden-running
cost remain unverified. A longer repeat was unavailable after automatic Mac lock.

The native Mac app launched. Team/Production entitlement, 1,859 code-page hashes,
metadata seals and CMS signature were verified; the sandbox could not verify the
full trust chain (`CSSMERR_TP_NOT_TRUSTED`). No notarization is claimed. iPhone
renderer work is deferred. See
[Performance](PERFORMANCE.md#selected-mac-renderer--2026-11-28).

The following earlier modernization evidence applies to its named sources and
binaries, preceding the selected Mac renderer/ring implementation.

The modernization replaces recurring application housekeeping with relevant
persistence events and semantic deadlines, defers unrequested Statistics cards,
and adds reproducible sampling and feature-development guidance. The owner map,
lifecycle and retained work are recorded in [Architecture](ARCHITECTURE.md) and
[Performance](PERFORMANCE.md). Verification results must identify the exact source
and executable; the initial design acceptance is not release acceptance.

Earlier confirmed modernization checks: the actual native macOS Xcode host completed
687 tests with 0 failures and 0 skipped. Code coverage is unavailable because
profile extraction/merge was denied; earlier cancelled runs are not counted as
passes. The portable script suite passed 33 tests after the Mach-tick sampler correction and the notification backend
suite passed 40 tests using the explicit in-memory HTTP transport adapter.
Default socket tests could not bind localhost in the sandbox (`EPERM`), so live
HTTP socket behavior is unverified. The signed macOS Release build and signature
were checked;
its actual CloudKit environment is Production and its APNs entitlement is
**development**. The generic iOS Release build passed, including the embedded
Watch app. Native macOS inspection checked existing local History and weekly
aggregates, preserving the user's store. These checks establish neither live
Production push delivery nor physical-device synchronization.

The native 687-test run and iOS Release build used source `c4ba332`. The signed
macOS executable was built from `c075eb8`; `c4ba332` adds only a test change, so
app sources match. Its SHA-256 is
`2fd0512df899699615c3e1b62e3649fd58008acef388b55b8ba396bf0cd62151`.

The earlier native result bundle is
`/tmp/thruflow-151-native-tests-final.xcresult`; raw local artifacts are retained
by the verification operator. [Performance](PERFORMANCE.md) separates current
measurements from the older running Production process and supplemental headless probes.

The native Production comparison used locally built bundles launched from
temporary QA directories on the existing local store. It measured foreground
idle Flow at 30.266% before / 33.3503% candidate, visible weekly Statistics at
0.132% / 0.02329%, and hidden Flow at 0.000% (Activity Monitor resolution) /
0.11314%. These are one run per scenario with different counter precision and
durations; no statistically supported improvement or regression is claimed.
That earlier shader candidate exceeds the provisional 5% target. Static/hidden observations
are below their nominal guides; active-timer, 60 FPS, GPU/energy and physical-device
budgets are not established. Exact hashes, durations, CPU units, state qualification
and local evidence paths are recorded in
[Performance](PERFORMANCE.md#earlier-native-production-comparison--2026-11-28).

The current machine was independently identified as Apple M4 with 16 GB memory,
running macOS 27.2.1. A read-only Production CloudKit schema export was attempted
but failed to read the authentication token from Keychain (`-50`). The web
CloudKit Console also redirected to Apple login, so it provided no schema
inspection. No schema
change is requested and no records/stores were reset. Live Production readiness
and real cross-device exchange therefore remain unverified for this work. No
publication, merge, upload or deployment is recorded for this work.

## Local 1.5.1 (17) candidate — 2026-11-28

The maintainer requested version `1.5.1`, build `17`, and a local commit of the
current changes. All 14 target configurations use that version/build pair,
including macOS, iOS, Watch and extensions. This does not change or replace the
historical 1.5.0 delivery records below. No upload, submission, approval or public
release is claimed for 1.5.1.

The candidate includes timer visibility/restore fixes and background dashboard
projections, explicit-action connector workers and safe atomic completion
receipts, the 320-point Mac Flow picker, and the normal Mac Run scheme using
Release configuration and Production CloudKit. Explicit Debug builds retain
Development CloudKit. No persisted schema or data-reset operation is introduced.
See the current [Changelog](../CHANGELOG.md) and
[technical validation](TECHNICAL_PLAN.md).

The November 28 implementation baseline passed 634 macOS unit tests in 63 suites
before the metadata bump. The final signed universal macOS Release build passed,
including strict deep code-signature verification. The main app, Live Activity/
widget extension and notification extension all report `1.5.1` / `17`; the main
app's CloudKit environment is Production. The final unsigned generic iOS Release
build also passed;
the main app, embedded Watch app and both extensions all report `1.5.1` / `17`.
Both client source reviews and the five-locale localization review agreed.

The November 28 Production baseline's open-Flow idle measurement was approximately 24.0%
of one CPU core before and 24.6% after, each over 15 seconds. These observations
do not establish a material CPU improvement. The then-current Mac connector screens, including the former Toggl integration,
were checked without importing or sending real provider data; native iOS
connector behavior remains unverified for this candidate. No upload, live-provider
delivery or cross-device exchange is established. The live Production CloudKit
schema was not reinspected for this local candidate; prior dated schema evidence
is not a new release-gate verification.

## SDK 27 rebuild, 1.5.0 (17) — 2026-11-25

The maintainer requested withdrawal of build 16 from App Review, rebuild with
SDK 27 and resubmission of both platforms, and reported that application checks
were already complete. Build 16 remains a historical accepted binary and must
not be overwritten. All 14 target configurations now use `1.5.0` / `17`.

The two build 16 submissions, made by the maintainer at 11:25 JST, were cancelled
and read back as `削除済み` (Removed) in App Review:

- macOS submission `976834f3-2fef-4159-baeb-deb57f9c1de8`.
- iOS submission `0f97c815-dc0e-4c57-a594-c5f2ca87c374`.

CI and TestFlight now select the standard `xcode-27` Apple Silicon runner and
explicit `/Applications/Xcode_27.2.app/Contents/Developer`. The official image
inventory and local toolchain both report Xcode `27.2` (`27B52`) with iOS,
macOS and watchOS SDK `27.2`. A preflight checks the actual selected toolchain;
every archived and exported app/extension must also carry platform-correct SDK
27 metadata before upload. Mac binaries must contain both arm64 and x86_64.
Signing, Production CloudKit, deployment targets and protected release gates
remain unchanged; app implementation and persisted models are unchanged.
See [TestFlight](TESTFLIGHT.md) for the checks and official image references.

The Sol orchestrator and independent macOS/iOS reviewers agreed before edits and
on the final source. Offline checks passed: 22 Python tests and 16 Ruby delivery
helper tests with 672 assertions, syntax/YAML/whitespace checks, and actual local
Xcode/SDK 27.2 preflight. A dated [live Production inspection](CLOUDKIT.md#sdk-27-rebuild-150-17--2026-11-25)
was completed without changes. No repeated UI check is claimed; the maintainer
waived it after their own testing.

[PR #45](https://github.com/shigorefu/thruflow/pull/45) merged the SDK guards and
build 17 at source `3954656841faad130aeb60e63693adb201597b8c`. Its
[main CI](https://github.com/shigorefu/thruflow/actions/runs/45536657252) passed 614
tests in 60 suites and both unsigned Release builds with Xcode 27.2 / SDK 27.2.
[TestFlight 45536774271](https://github.com/shigorefu/thruflow/actions/runs/45536774271)
passed its complete 615-test / 61-suite verification, including the screenshot
fixture, and was approved for the existing protected `testflight` environment.
The signed iOS archive and exported IPA passed validation for the main app,
widget and notification extension (`iphoneos27.2`, SDK build `24B8118`) and
Watch (`watchos27.2`, SDK build `24S118`), all with Xcode `2720` / `27B52`.
The iOS job completed with temporary signing cleanup and Apple processing
confirmed. App Store Connect readback shows binary state Validated, build 17,
SDK build `24B8118`, Production entitlements and all five localizations.

iOS build 17 was selected, saved and submitted at 13:03 JST on 2026-11-25.
The new submission
[`c3ee62ed-451b-42d6-a816-6668489d6e84`](https://appstoreconnect.apple.com/apps/6798609191/distribution/reviewsubmissions/details/c3ee62ed-451b-42d6-a816-6668489d6e84)
was read back as `審査待ち` (Waiting for Review).

The macOS job also completed successfully. All three archived and exported
bundles (main app, widget and notification extension) carry `macosx27.2`, SDK
build `26B118`, Xcode `2720` / `27B52`, and both arm64 and x86_64 slices.
Installer signature validation and temporary signing cleanup passed. Upload was
accepted at 13:07:59 JST, and Apple processing completed at 13:10:05 JST.
App Store Connect readback confirms binary state Validated, version `1.5.0`,
build `17`, SDK build `26B118`, both architectures, all five localizations,
and Production CloudKit/APNs entitlements.

macOS build 17 was selected, saved and submitted at 13:12 JST. Submission
[`c2882c48-6849-4ad7-b65a-8cf6a8854505`](https://appstoreconnect.apple.com/apps/6798609191/distribution/reviewsubmissions/details/c2882c48-6849-4ad7-b65a-8cf6a8854505)
was read back as `審査待ち`, with `1.5.0 (17)` in its submitted item. The
reloaded App Review table shows both new submissions Waiting for Review and
both previous build 16 submissions Removed. The complete TestFlight run and
[main CI](https://github.com/shigorefu/thruflow/actions/runs/45536657252)
succeeded. Both client reviewers independently inspected each other's actual
archive/export and Apple-processing evidence and explicitly agreed; no
delivery objections remain. This establishes signed delivery, not new native
UI, physical APNs or device-sync verification.

The previously prepared five-language metadata and 155 screenshots are reused;
no asset or release-mode setting was changed. The existing automatic release
after approval remains selected. App Review approval and public release are
not claimed. These binaries retain source
`3954656841faad130aeb60e63693adb201597b8c` after documentation-only commits;
do not redispatch their upload from a documentation SHA.

### Notification privacy disclosure

On 2026-11-25, App Store Connect App Privacy was updated, published and reloaded
with exactly two collected types: Device ID and Product Interaction. Each is
used only for App Functionality, linked to the installation/device, and not
used for tracking. This matches the existing app privacy manifest and approved
[`PRIVACY.md`](../PRIVACY.md); no new collection behavior was added.

The existing public privacy URL was aligned with that policy in Japanese,
English and Russian through
[website PR #2](https://github.com/shigorefu/thruflow-site/pull/2), source
`3441035be27a30a2f5ed75978742c93ae5e9b364`. Existing Amplify automatic deployment
8 succeeded at 12:07:35 JST. HTTPS readback of `/privacy/`, `/ja/privacy/`,
`/en/privacy/` and `/ru/privacy/` returned HTTP 200 and the exact reviewed
exported text, including notification data, device opt-out and seven-/90-day
retention rules. No hosting settings, access or infrastructure were changed.

## 1.5.0 (16) delivered to App Store Connect — 2026-11-25

Both platforms were uploaded and finished Apple processing from tested source
`435d5ae1df4662c31afb35fc9cbbabc60bc214ef`. All 14 target configurations use
`1.5.0` / `16`. App, project and extension source is unchanged from reviewed
`8603de2749d6af717d1fe7bccd77784768e8ebb9`; subsequent changes prepared delivery
tooling and recorded verification. This is a TestFlight/App Store Connect
candidate, not a published App Store release. At completion of this initial
upload, no App Review submission or production release tag had yet been created.

[PR #40](https://github.com/shigorefu/thruflow/pull/40) merged the app candidate;
[PR #41](https://github.com/shigorefu/thruflow/pull/41) and
[PR #42](https://github.com/shigorefu/thruflow/pull/42) prepared signing and hosted
tooling. The maintainer authorized merge and both uploads on 2026-11-25.

### Delivery evidence

[TestFlight run 45452911016](https://github.com/shigorefu/thruflow/actions/runs/45452911016)
completed successfully, including signed export validation and temporary Keychain
cleanup for both platforms. Times below are **JST, 2026-11-25**.

| Platform | Upload accepted | Processing completed | App Store Connect |
| --- | --- | --- | --- |
| iOS, including Watch | 03:27:41 | 03:30:17 | [1.5.0 (16)](https://appstoreconnect.apple.com/teams/577567e5-2bb3-4b5b-bd40-37252e6f118a/apps/6798609191/testflight/ios/00d813c5-7872-40c5-b633-7b686f46a030) |
| macOS | 03:41:08 | 03:43:14 | [1.5.0 (16)](https://appstoreconnect.apple.com/teams/577567e5-2bb3-4b5b-bd40-37252e6f118a/apps/6798609191/testflight/macos/cb696acf-ed0f-4708-86ca-77dccb88c619) |

Both live TestFlight pages were read back with version `1.5.0`, build `16` and
status `提出準備完了` (Ready to Submit). No tester groups were added, external
beta review requested, or public release performed. These uploaded binaries keep
the source SHA above even after documentation-only follow-up commits.

- [Final main CI 45452350929](https://github.com/shigorefu/thruflow/actions/runs/45452350929)
  passed automation checks, macOS unit tests and both Release builds, including
  embedded Watch. [PR #42 CI](https://github.com/shigorefu/thruflow/actions/runs/45445669292)
  also passed on the standard Intel runner with Xcode 26.6.
- TestFlight source verification passed **615 tests in 61 suites**, including
  the release screenshot fixture, with CloudKit disabled and isolated data. The
  hosted test run completed in 1155.338 seconds with `TEST SUCCEEDED`.
- Delivery tooling passed **26 Ruby tests / 161 assertions** and **18 Python
  tests**, plus syntax, YAML and diff checks. The actual Ubuntu bootstrap tests
  also passed before its Apple API step.
- [Bootstrap 45452440651](https://github.com/shigorefu/thruflow/actions/runs/45452440651)
  created the two NSE App Store profiles using the existing distribution
  certificate and App Group. Both profiles were validated and match-v2 encrypted;
  the exact two-file ciphertext artifact was checked and committed to the private
  signing repository (`129f0a5`). Its CI deploy key remains read-only. No existing
  certificate was revoked, exported or replaced.
- Export validation checked signatures, expected bundle IDs, version/build,
  signing team, development entitlements, NSE App Group and required CloudKit
  Production entitlements before upload. Installer signature validation passed
  for macOS. [Live CloudKit verification](CLOUDKIT.md#release-150-16-delivery-verification--2026-11-25)
  covered both environments and all six model types without mutations.

The Sol orchestrator and independent macOS/iOS reviewers agreed on the common
profile/tooling contract, final source and runtime delivery evidence. Intentional
profile platform/identifier differences are retained; app presentation and
persisted models were unchanged. Physical APNs/NSE delivery, real device CloudKit
exchange and exact-build native UI behavior remain unverified.

### Resolved hosted delivery issues

| Evidence | Cause | Correction |
| --- | --- | --- |
| [Runner acquisition failure](https://github.com/shigorefu/thruflow/actions/runs/45433278706) | macOS arm64 capacity; no build started for 15 minutes | Standard `macos-26-intel`, same Xcode 26.6, destinations and gates |
| [Offline bootstrap failure](https://github.com/shigorefu/thruflow/actions/runs/45441721647) | Host Minitest activated `mutex_m 0.2.0` before locked `0.3.0` | Pinned test-only Minitest; Bundler first and bundled helper suites |
| [Unavailable Metal compiler](https://github.com/shigorefu/thruflow/actions/runs/45441591964) | Downloadable component could not remount (`kDAReturnBusy`) | Shared compiler probe, conditional Apple component installation and mandatory recheck |

The failed bootstrap stopped before secrets-bearing Apple calls; it changed no
profiles. No tests, shader behavior, signing checks or environment protections
were removed to resolve these issues. See [TestFlight delivery](TESTFLIGHT.md)
for the maintained procedure.

### Local validation

- The final complete macOS suite passed **615 tests in 61 suites**, including
  the five-language screenshot fixture, on the reviewed source. Tests used
  isolated storage with CloudKit disabled; the suite completed in 8.461 seconds
  and the test command exited 0 with `TEST SUCCEEDED`. Evidence:
  `DerivedData/Release150QA/release-final-tests.log`.
- The latest iOS screenshot/demo and unsigned iOS Release builds passed; iOS
  Release includes embedded Watch. Evidence: `flow-framing-ios-demo.log` and
  `flow-framing-ios-release.log` in the same QA directory. Mac Debug and unsigned
  macOS Release passed at `4f08d4d`; Mac presentation source is unchanged by the
  later iOS-only screenshot-framing addition. The earlier `duration-fit-*.log`
  builds also passed. The notification service privacy manifest was inspected
  in both platform build products.
- Preparation checks passed: 28 backend tests, 13 Ruby delivery-helper tests
  with 35 assertions, 14 Python automation tests, platform-review mapping and
  whitespace checks. Live CloudKit Production was inspected without changes;
  see the [dated schema record](CLOUDKIT.md#release-150-16-preparation--2026-11-24).
- [App-source CI for `8603de2`, run 45414260579, attempt 2](https://github.com/shigorefu/thruflow/actions/runs/45414260579)
  passed both classification and Apple build/test jobs. The initial attempt did
  not acquire a hosted Apple runner after repeated attempts, as recorded by
  GitHub's capacity annotation; the rerun resolved this infrastructure failure.
  [Earlier CI for `4f08d4d`](https://github.com/shigorefu/thruflow/actions/runs/45410358538)
  also passed.

### Local screenshot set and platform review

All **200 native JPEG candidates** are captured under the Git-ignored
`screenshots/1.5.0/`: eight routes × five layouts × five languages. Identified
loading-state, text-fit and framing images were replaced. This completes the
local candidate set. The selected draft uploads are recorded below; maintainer
review and approval remain pending.
The local `index.html` gallery, `manifest.json` inventory and 25 final review
sheets (`review/<language>-<layout>.jpg`) are present. The manifest records all
200 originals, 40 per layout, their dimensions and SHA-256 hashes, together with
the reviewed app-source identifier. The complete local set remains available;
155 selected images were uploaded to the App Store drafts as recorded below.

Independent overview review agreed on all 25 canonical sheets / 200 thumbnails:
10 iPad/iPhone sheets (80 thumbnails) and 15 Mac/Duo Closed/Duo Open sheets
(120 thumbnails). This complements the native image checks below; it is not a
full native-size text or native-speaker audit.

| Layout | Native JPEG dimensions | Images |
| --- | --- | --- |
| Mac | 2560 × 1600 | 40 |
| iPhone | 1206 × 2622 | 40 |
| iPad | 2752 × 2064 | 40 |
| iPhone Duo Closed | 1398 × 2034 | 40 |
| iPhone Duo Open | 2853 × 2007 | 40 |

Independent visual checks confirmed the final Mac Statistics images 05–08 in
all five languages: data loaded, complete rings, two-line English/Russian center
captions and full Chinese durations. Reviewed Chinese Duo Open Statistics
captures retain their native 2853 × 2007 frame. Closed Duo Flow 01 in all five
languages shows the complete timer and controls using the isolated Debug framing
flag. All 40 iPhone captures were viewed; the History/Areas clocks were confirmed
in the actual image files, with no app status-bar change. All 40 iPad captures
passed after replacing the three loading-state images; no specific underlying
cause for those transient captures was established.

Long Task properties, titles and legends retain native ellipsis where space is
limited. Large iPad Statistics images 05–08 may coincide when the full report
fits without scrolling.

Both client reviewers agreed on longest-relative, left-anchored distribution
bars, centered wider seven-day bars and bounded larger achievement rings.
Daily donut shares, completion calculations and recorded data are unchanged.
Counterpart reviews also agreed on bounded caption/value fitting and the
Debug-only iOS screenshot scroll, with normal and Release launches unaffected.
Native Mac and iPad checks covered all three compact Flow Statistics pages.
The server-OFF setting was exercised in the Mac demo. iPhone timer start/pause was exercised, with the countdown
observed at 24:52 after starting from 25 minutes. Compact iPhone Flow Statistics
pages two and three were not gesture-verified because automated scrolling was
unavailable; the screenshots do not establish those interactions.

### App Store Connect drafts — 2026-11-25

Created the iOS and macOS `1.5.0` versions and selected processed build `16` on
both. The [iOS draft](https://appstoreconnect.apple.com/apps/6798609191/distribution/ios/version/inflight)
and [macOS draft](https://appstoreconnect.apple.com/apps/6798609191/distribution/macos/version/inflight)
remain `提出準備中` (Prepare for Submission). No App Review item was added or
submitted, and no public release was performed.

Saved the [five-language release notes and description addendum](releases/1.5.0.md)
in Japanese, US English, Russian, Simplified Chinese and Traditional Chinese on
both platforms. Existing descriptions were retained and extended with the
notification server default, per-device local-only option and exclusion of Task
names/notes from server requests. Existing names, keywords, pricing, review
contacts and public privacy answers were not changed. Independent localization
review agreed on the source copy in all five languages; this is not a full
native-speaker or live layout audit.

Uploaded the following images from `screenshots/1.5.0/{locale}/`, in the order
shown, for each of the five locales:

| App Store set | Selection | Per locale | Total |
| --- | --- | --- | --- |
| Mac | `Mac/01–08` | 8 | 40 |
| iPhone, medium Dynamic Island display | `iPhone/01–08` | 8 | 40 |
| iPad, 13-inch display | `iPad/01–05` | 5 | 25 |
| iPhone Duo | Combined selection below | 10 | 50 |
| **Total** | | **31** | **155** |

The Duo sequence is Closed Flow, Open Flow, Closed Tasks, Open Tasks, Closed
History, Open History, Open Areas, Open Statistics, Open Statistics Trend and
Open Statistics Breakdown. The iPad Statistics captures `05–08` are byte-identical,
so only `05` was selected. Duo Open `06` and `08` are also byte-identical; the
selection uses `06`. Independent asset review verified all 200 source hashes
and dimensions against the manifest and checked representative contact sheets.

All 20 device/locale sets were read back with the expected counts and filename
order. Both saved drafts were reloaded, and all ten localized text pages were
read back with matching release notes and description additions. Old screenshot
associations were replaced only in the new drafts; original assets remain in
Apple's asset library. A local, Git-ignored selection/evidence inventory is
`screenshots/1.5.0/appstore-draft.json`. These checks establish saved metadata
and assets, not App Review approval or physical-device notification/sync behavior.

### Remaining public release gates

- Obtain maintainer review and approval of the saved App Store drafts above.
  The 200-image local candidate set remains available alongside the 155 uploaded
  selections. Do not add to App Review or submit until explicitly authorized.
- Update App Store privacy answers and the public policy page before public
  distribution. Source policy/manifests do not establish published disclosures.
- Complete exact-build signed-device checks in [Notifications](NOTIFICATIONS.md)
  and [CloudKit](CLOUDKIT.md), or retain their explicit unverified status in the
  release decision. Physical APNs/NSE delivery and real Mac/iPhone exchange remain
  unverified; signed exports and Apple processing are verified above. Server-only
  opt-out leaves iCloud and connectors unchanged; see
  [the notification contract](NOTIFICATIONS.md#per-device-server-preference).

## Released 1.4.1 build 15

The maintainer confirmed App Store publication on 2026-11-12. The [TestFlight
workflow](https://github.com/shigorefu/thruflow/actions/runs/42777913607) delivered
this build from commit `96b7ba6`. See the [Changelog](../CHANGELOG.md#141---2026-11-12)
and the [CloudKit Production record](CLOUDKIT.md#release-141-build-15-preparation--2026-11-10).

## Released 1.4.0 build 14

Updated on 2026-10-30 from the merged 1.4.0 development scope. All Debug and
Release configurations for macOS, iOS, Watch, the widget/Live Activity extension
and test bundles use marketing version `1.4.0`, build `14`. App Store publication was confirmed by the maintainer on 2026-10-30.
See [release notes](releases/1.4.0.md).

Build 14 corrects localized month picker labels and includes isolated screenshot
schemes. Xcode 27.1 (27A9275) is the local development toolchain; CI retains its
separately pinned Xcode version. The month-label change does not alter persisted
models. Live Production CloudKit was inspected again on 2026-10-29; see
[CloudKit evidence](CLOUDKIT.md#release-140-build-14-preparation--2026-10-29).
Signed-device checks were not repeated; the upload gates below still apply.

### App Store Connect draft — 2026-10-29

[PR #28](https://github.com/shigorefu/thruflow/pull/28) was merged into main
at `838a44dc6ae75e3a0073d7527ec6cddb2c5d9450`. The
[main CI run](https://github.com/shigorefu/thruflow/actions/runs/40814805364)
passed macOS tests and both Release builds, including embedded Watch.

Created iOS and macOS 1.4.0 drafts, with release notes in Japanese, English,
Russian, Simplified Chinese and Traditional Chinese. Added Chinese descriptions,
keywords, app name and subtitle. Replaced screenshots for all five locales:
6 iPhone, 6 iPad, 6 Mac and 10 Duo images per locale (140 total). Duo uses
5 closed and 5 open screenshots to fit its ten-image limit. Source assets remain
in the gitignored `screenshots/1.4.0/` directory. Prior screenshot associations
were removed from the drafts; original assets remain in the asset library.

The maintainer subsequently authorized upload and App Review submission. Both
iOS and macOS 1.4.0 (14) were uploaded through GitHub Actions, processed as
`VALID`, selected and submitted. App Store Connect showed Waiting for Review
for both platforms (iOS at 14:24 JST; macOS at 14:42 JST on 2026-10-29).
The existing automatic release after approval setting was preserved. The maintainer confirmed App Store publication on 2026-10-30. See
[TestFlight delivery evidence](TESTFLIGHT.md#account-setup-progress--2026-10-29).

Remaining verification:

- Verify signed Mac/iPhone exchange of Projects, Task assignments and Task times/
  reminder preferences, including delivery and cancellation of local notifications.
  Live Production schema additions were deployed and read back on 2026-10-16
  (Projects) and 2026-10-18 (Task timing); see [CloudKit evidence](CLOUDKIT.md#task-times-and-reminders--2026-10-18).
- Signed archives and exported bundle checks passed in the delivery workflow.
  Runtime testing of the exact processed TestFlight builds on Mac, iPhone/iPad
  and Watch remains unverified.


Historical release notes are in [Changelog](../CHANGELOG.md) and `releases/`.
Earlier preparation logs remain available in Git history.

## CloudKit schema gate for every model change

Before uploading a build that adds persisted properties, compare its SwiftData
fields with the live Development and Production record types. Materialize and
deploy additive fields, reload Production to verify names/types, then confirm a
real two-device exchange. Local builds/tests and an upload marked successful do
not satisfy this gate. For 1.3.1, `CD_Todo.CD_habitOccurrence` (`INT64`) was deployed
on 2026-09-20; see [the incident record](CLOUDKIT.md#production-schema-repair--2026-09-20).

## Automated checks

Run the complete unit suite sequentially to avoid excessive simulator and
test-runner memory use. This includes the five-language screenshot fixture test.
Regular CI skips that one test. The TestFlight verification job runs it as part
of the complete suite before upload.

```sh
THRUFLOW_DISABLE_CLOUDKIT=1 xcodebuild test \
  -project ThruFlow.xcodeproj \
  -scheme ThruFlow \
  -destination 'platform=macOS' \
  -only-testing:ThruFlowTests \
  -parallel-testing-enabled NO \
  -maximum-parallel-testing-workers 1 \
  -derivedDataPath DerivedData/ReleaseTests \
  CODE_SIGNING_ALLOWED=NO
```

Also build the iOS and Watch Release schemes without signing. CI performs the same categories of checks on pull requests and pushes to `main`.

## Localized App Store screenshots

Use the screenshot schemes in **Debug** to capture the current native UI with
localized sample data. These are separate from the smaller `ThruFlow Demo` QA
fixtures; they seed approximately 180 days of history, Tasks, Areas and Projects.
Fixtures are fictional and neutral: reports, correspondence, language practice,
reading and everyday activities. Historical durations are tied to the activity
identity, not randomly chosen timer modes (for example, email takes 10 minutes).
Project relationships follow the activity: correspondence and planning do not
belong to the report project. No production database is copied.
The sample reference time is 18:30 on the launch date, so captures from different
calendar dates are not byte-for-byte identical.

| Language | macOS scheme | iPhone/iPad scheme | Language argument |
| --- | --- | --- | --- |
| Japanese | `ThruFlow Screenshots JA` | `ThruFlow iOS Screenshots JA` | `ja` |
| English | `ThruFlow Screenshots EN` | `ThruFlow iOS Screenshots EN` | `en` |
| Russian | `ThruFlow Screenshots RU` | `ThruFlow iOS Screenshots RU` | `ru` |
| Simplified Chinese | `ThruFlow Screenshots ZH-HANS` | `ThruFlow iOS Screenshots ZH-HANS` | `zh-Hans` |
| Traditional Chinese | `ThruFlow Screenshots ZH-HANT` | `ThruFlow iOS Screenshots ZH-HANT` | `zh-Hant` |

1. Choose the scheme and a Mac or iOS Simulator destination in Xcode.
2. In **Edit Scheme > Run > Arguments**, keep `--screenshot-mode` and the scheme's
   `--screenshot-language=<language>` enabled. The matching `-AppleLanguages` and
   `-AppleLocale` arguments localize system controls too.
3. Enable exactly one `--screenshot-screen=<route>` argument; `flow` is enabled
   by default. Each checked-in scheme supplies six presets. For
   `statistics-trend` or `statistics-breakdown`, add the matching argument
   manually and disable every other screen argument. `ScreenshotScreen` supports
   all eight routes below; the two extra routes are not prelisted in the schemes.
4. Run and wait for the actual screen and fixture data to finish loading before
   capturing at the intended App Store device/window size. Verify the language,
   selected date, non-placeholder metrics and intended chart/scroll position.
   Statistics anchor routes wait for report data before scrolling; a fixed delay
   or a nonblank frame alone does not establish readiness. Check duration/unit
   wrapping and donut center text in every language. Build/run does not itself
   capture or upload an image.
5. Save `screenshots/<version>/<language>/<layout>/<NN>-<route>.jpg`. The five
   layouts are `Mac`, `iPhone`, `iPad`, `iPhoneDuo-Closed` and `iPhoneDuo-Open`.
   Eight routes × five languages × five layouts make 200 candidate files;
   their presence is separate from visual review and maintainer approval.
   `/screenshots/` is ignored by Git; do not commit generated captures or private
   user screenshots. Stop temporary QA apps after capture.

| File | Route | Native start | Scheme preset |
| --- | --- | --- | --- |
| `01-flow.jpg` | `flow` | Flow dashboard | Yes; default |
| `02-tasks.jpg` | `tasks` | Tasks | Yes |
| `03-history.jpg` | `history` | History | Yes |
| `04-directions.jpg` | `directions` | Areas, including Project children | Yes |
| `05-statistics.jpg` | `statistics` | Statistics, initially Month | Yes |
| `06-statistics-trend.jpg` | `statistics-trend` | Month report scrolled to Focus Quality | Add manually |
| `07-statistics-breakdown.jpg` | `statistics-breakdown` | Month report scrolled to Distribution | Add manually |
| `08-statistics-dots.jpg` | `statistics-dots` | Month report scrolled to Dots | Yes |

### Native iPhone Duo capture

For the Duo simulator used for 1.5.0 preparation, capture the native display
matching its actual posture:

| Posture | `simctl io <UDID> screenshot` option | Output layout |
| --- | --- | --- |
| Closed | `--display=1` | `iPhoneDuo-Closed` |
| Open | `--display=3` | `iPhoneDuo-Open` |

Select Closed or Open using the simulator's native posture control before
launch/capture. A display option selects a buffer; it does not change posture.
After a posture change or relaunch, confirm that the visible compact/expanded
layout, active display and fixture data agree, then wait for the intended route
to settle. Reject blank, stale, transitional or wrong-posture frames rather
than renaming them into the other layout. Preserve native aspect ratios.
The display numbering is specific to the tested simulator; reconfirm it when
changing the simulated device or toolchain.

For a timer-focused mobile Flow capture, optionally add
`--screenshot-flow-section=timer` together with `--screenshot-mode` and
`--screenshot-screen=flow`. After the visible fixture snapshot and Task groups
load, the iOS Debug presentation scrolls the existing player to the top without
animation. It does not resize or reorder cards, start a timer or change data.
The flag is inert in normal launches and Release, and has no Mac/Watch effect.
Use this framing for Closed Duo `01-flow.jpg` when a timer-focused view is
needed. All five 1.5.0 language captures were replaced and independently checked
with the complete timer and controls visible; other routes retain their normal
framing.

Local review composites belong under `screenshots/<version>/review/` and are not
App Store candidates or part of the 200-file count. Rebuild any gallery/manifest
after replacing captures so dimensions, hashes and missing-file status describe
the current originals. Review composites never replace individual image review.

### Isolation and Watch

Watch has no dedicated screenshot schemes. A Debug Watch launch with the same
arguments supports its native Flow, Tasks and Statistics pages; History and
Areas routes fall back to Flow because Watch has no corresponding screens.

Isolation is enforced by `ScreenshotMode`, not by a different production bundle
or a copied user database. `--screenshot-mode` is disabled in Release. In Debug,
SwiftData uses an **in-memory** container with CloudKit disabled, and seeded data
is discarded when the process exits. This path never opens the user's persistent
store or accesses Development/Production CloudKit. Preferences use a separate,
uniquely named **persistent UserDefaults suite** per process; they are not
memory-only, but never write screenshot settings into the normal app preference
domain. Failure to create that suite stops the screenshot launch instead of
falling back to standard preferences.

Screenshot launches use isolated connector state and recording identity, skip
credential access and connector synchronization, and disable notification
permission/scheduling, Live Activities, widget snapshot publication and review
prompts. They do not verify signing, notifications, widgets or cross-device sync.
The live Production schema and signed-device gates below still apply to releases.

## App Store Connect prerequisites

- Create the ThruFlow app record with bundle ID `com.shigorefu.thruflow`.
- Confirm `THRUFLOW_APP_STORE_ID = 6798609191` so the review action opens the
  ThruFlow product page.
- Add localized metadata, screenshots, review notes, support URL, and privacy-policy URL.
- In `TestFlight > Test Information`, set a monitored public feedback email;
  do not use the GitHub noreply commit address.
- Keep tester feedback enabled for every TestFlight group unless a documented
  privacy or support reason requires email-only feedback.
- Complete App Privacy answers from the behavior described in [`../PRIVACY.md`](../PRIVACY.md) and the checked-in privacy manifests.
- After the first external contribution, include
  [`../CONTRIBUTORS.md`](../CONTRIBUTORS.md) and the applicable files from
  [`../LICENSES/`](../LICENSES/) in the official binary's acknowledgements.

Recommended public URLs after the files are merged to `main`:

- support: `https://thruflow.shigorefu.com/support`;
- privacy: `https://thruflow.shigorefu.com/privacy`.

## CloudKit and device gate

1. Inspect the Development schema for `iCloud.com.shigorefu.thruflow`.
2. Deploy the verified schema and indexes to Production.
3. Install a clean Release build that uses the Production environment.
4. Test signed macOS, physical iPhone/iPad, and paired Apple Watch builds.
5. Verify offline-to-online changes, simultaneous edits, deletion, history recalculation, active Flow adoption, widgets, Live Activity, and notifications.
6. Verify migration using a copy of the current user database before changing or deleting any real store.

## Automated TestFlight delivery

The [TestFlight pipeline](TESTFLIGHT.md) defines protected tag/manual delivery,
Fastlane signing and required environment settings. Ordinary pushes only run CI.
Initial setup and live Production verification are required before its first upload.

## Archive and upload

1. Select the `ThruFlow iOS` scheme and a generic iOS device destination.
2. Confirm App Store distribution signing for the app, extension, and embedded
   Watch app.
3. Archive with the stable Xcode version recorded for the release.
4. Repeat with the `ThruFlow` scheme and a generic macOS destination. Confirm
   App Store distribution signing for the app and embedded extension.
5. In Organizer, validate both archives before distribution.
6. Upload both archives to App Store Connect and wait for processing
   diagnostics.
7. Install the exact processed builds from TestFlight and complete the smoke
   test on every supported device family.
8. Submit one sanitized screenshot feedback item from iPhone/iPad and one from
   macOS, then confirm both appear under `TestFlight > Feedback` with the
   expected build and device context.

Never publish by rebuilding after the smoke test. Promote the exact tested build.

## After TestFlight validation

- Update the release gate in [`ROADMAP.md`](ROADMAP.md).
- Tag the tested release source as `v<marketing-version>` only after the build
  is accepted and smoke-tested. Existing published tags must not be moved.
- Publish release notes that clearly identify known limitations and migration behavior.

## SDK 27 compatibility checks (1.3.1)

- Keep the existing deployment targets; SDK 27 does not require raising them.
- Live Activity attributes and their content state are nonisolated value types,
  so ActivityKit can transfer them to its concurrent update/end APIs.
- Explicit checkmark labels in selection menus use `titleAndIcon` to preserve
  the selected-state indicator under the new menu image defaults.
- In-memory unit-test stores explicitly disable CloudKit. With automatic
  CloudKit selection on macOS 27, repeated saves failed with
  `No eligible connection available`; the application factory already selects
  `.none` for isolated runs.
- Xcode 27 requires its matching Metal Toolchain component to compile the Flow
  shader. Install it with `xcodebuild -downloadComponent MetalToolchain` if absent.

References: [iOS 27 release notes](https://developer.apple.com/documentation/ios-ipados-release-notes/ios-ipados-27-release-notes)
and [macOS 27 release notes](https://developer.apple.com/documentation/macos-release-notes/macos-27-release-notes).
Build and unit-test checks do not replace signed physical-device checks for
Live Activity, widgets, OAuth, and CloudKit Production.
