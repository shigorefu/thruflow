# Roadmap

## 1.4.0 (14) — released

App Store publication was confirmed by the maintainer on 2026-10-30. This version includes the work previously planned as 1.3.2.

- Optional Projects within Areas, including one Habit per Project.
- Task times and reminders, with quick capture and native timing controls.
- Partial Habit completion statistics and independent daily progress.
- Task name, Project and result capture before completion or Task switching.
- Segmented timer colors and rest based on actual work and recovery.
- Shared Task/Area commands, archive restoration and connector export feedback.
- Expanded iPad/iPhone Duo layouts and preserved task drafts.
- Simplified and Traditional Chinese, localized month names and new demo assets.
- Protected GitHub Actions delivery to App Store Connect.

See [release notes](releases/1.4.0.md) for user-facing changes and
[Release](RELEASE.md) for actual checks and outstanding verification.

## Released versions

[Changelog](../CHANGELOG.md) is the canonical release history. Version 1.4.1
(15) is the latest published version, confirmed by the maintainer on
2026-11-12. Earlier release checklists are available in Git history.

## 1.5.1 (18) — release candidate

- Suspend hidden presentation work and restore date-based timer displays promptly.
- Prepare Flow dashboard projections away from the UI actor.
- Replace connector polling with coalesced work after explicit relevant actions.
- Align the Mac Flow picker width and use the normal Production Mac Run scheme.
- Reuse prepared Tasks calendars and Statistics cards when returning to an unchanged tab on Mac and iOS.
- Offer Apple Reminders and Todoist as the two supported task importers. Toggl export was retired.

- Modernize housekeeping with scoped persistence events, semantic deadlines and
  independent visible Statistics card projections.
- Add feature/lifecycle guidance, reproducible Release sampling and regression
  checks; calibrate physical-device budgets before declaring performance targets met.

The wider modernization request remains subject to paired performance evidence,
full tests and native/integration gates. A documented pattern or passing source
check does not establish that every feature migrated or every budget passed.
See [Performance](PERFORMANCE.md) and [Testing](TESTING.md).

Publication and submission are not claimed. See [Release](RELEASE.md) for actual
verification and [Changelog](../CHANGELOG.md) for the candidate notes.

## 1.5.0 — previous release preparation

- Docker-hosted APNs scheduling for Mac/iOS, with local notification fallback.
  See [Notifications](NOTIFICATIONS.md) for actual scope and verification.

## Deferred — no committed release date

- Webhooks and remote Live Activity delivery.
- Writing external Task titles or dates back to providers.
- Local recurrence generation for external Tasks.
- Additional providers and connector management on Watch.
- Any new pricing or optional paid services.

These are deferred possibilities, not promised features. New behavior requires
an explicit product decision before implementation.
