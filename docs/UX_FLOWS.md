# UX flows

This document describes the current presentation. Business rules belong in
[Domain model](DOMAIN_MODEL.md); persistence contracts in [Data model](DATA_MODEL.md).

## 2.0.0 preview

Use system controls for selection. Flow mode uses a segmented picker on
Mac and iPhone/iPad and an inline picker on Watch. A legacy adaptive value
remains readable while selected. Weekdays are independent button-style
toggles. A stepped slider with a visible count selects one to seven times
per week. The iOS History menu and Mac quick-capture priority use pickers.
On Mac, segmented controls use the system capsule shape and standalone
Boolean settings use switches. Menu choices keep their native checkmarks.

The Areas board groups legacy Optional entries with ordinary Areas.
On Mac, the Tasks column also includes Habit Areas. A repeat marker identifies
them, and the Habit switch in the Area editor reveals the existing schedule.
The Activities column on the right offers Start, Stop, History and Add.
Creating an Activity from this column or the timer uses the same emoji picker,
name and optional Area. Archive management shows just the archived Areas.
Today's dashboard and Task lists show ordinary Tasks and Habits. An Inbox
Task with daily repetition appears only in Habits. Grouping leaves stored
type values and completion history intact.
Open a manual Task editor for daily repetition. On Mac and iPhone/iPad,
the focus picker has three segments for Tasks, Habits and Areas. A separate
Activities (活動) button to their right shows built-in and custom activities
in the same list area, with Add and History above the rows. Select any focus
segment to return to its list. The Mac menu-bar player uses the same control.
Choosing an activity closes the picker and shows the idle stopwatch. Start
begins recording. Before starting or after stopping, Back returns to the
countdown and preserves the focus selection. The picker in the Mac history
editor keeps its three focus tabs. Watch combines
focus modes and activities in its existing navigation picker. During a
running or paused session the type is locked. Allowed changes between
focus lengths still work. Activities replace the countdown with elapsed
time and a Start or Stop button. The separate Activities panel supports
direct switching. The onboarding demo remains independent of real timers.

On Mac, Today's Flow, the timer, Tasks, Habits and Statistics each use
the same regular Liquid Glass surface with 22-point corners in both layouts.
Use Liquid Glass for timer controls, with a shared capsule on Mac. Each
button animates its own symbol on activation. The dial has a soft glow in
the current tint. Adjacent progress colors blend at their boundaries. A
change of Task or Area within one focus session sweeps a highlight around
the dial once, including when the new Task shares the previous color.
Reduce Motion disables the sweep and symbol animations. Timer sounds are
in Notifications. Watch uses system feedback.
The preview shows the production notification switch as disabled and off.

## Areas and Projects (1.x)

Areas are grouped as Anytime, Habit and Optional. Mac and expanded iPad/Duo show
three columns; compact layouts use a type picker. Group descriptions appear once
in the header. Archived Areas can be restored from archive management.

Projects appear as indented colored children connected to the Area emoji. There
is no folder icon or plus button on each Area row. Create Projects in the saved
Area editor; Areas without Projects retain the simple layout. The Project editor
follows the Area editor design and optionally configures one Habit. It does not
create ordinary Tasks or expose the old Project memo field.

On Mac, Save validates the current Habit goal text, including an active edit.
Invalid goal text keeps the editor open with the goal validation message.

## Tasks and quick capture

Create ordinary Tasks in Tasks or Flow. Expanded Tasks has a persistent input
panel; compact iPhone/folded Duo retains the plus button. On iOS and macOS 26+
the inline composer groups the field, tokens and actions on one Liquid Glass
surface. Mobile keeps an opaque backing between the composer and the list.
Drafts survive layout changes without forcing focus.

Suggestions float above the mobile composer. Mac menu-bar capture places them
below the field; owned forms close with the host window. Task title suggestions
use history from the selected Area. A new Task without an explicit Area uses
Inbox history. Flow uses the Area of the Task being renamed, including when the
memo title field is empty. Selecting a suggestion copies only its title. Quick syntax can select an
Area, priority, date, duration or clock time; time hints use `9:00`. The time
control is a dropdown containing the clock and reminder preference. See the
parser and its tests for supported aliases; English aliases work in every locale.

Hide the Project picker when the Area has no eligible Projects and there is no
existing selection to clear. Changing Area clears an incompatible Project.
Unnamed Tasks display their Project name when assigned, otherwise the Area
placeholder. Flow rows have three lines: title, colored Area or Area/Project context,
then available Task attributes separated by `・`. Omit the third line when
there are no attributes. Checkbox Tasks have no redundant
Completed/Incomplete subtitle; numeric progress remains visible.

Task rows show the Area name or Area/Project context alongside the Area emoji.
Tasks offers day, week and month views, overdue work and an undated inspector.
Search covers the Task database rather than just the selected date. Compact
period strips use native snapping; dragging does not mutate dates until the
selection settles. Task moves still obey Habit scheduling rules.

On Mac, a primary click on Task content in the Tasks calendar, search/backlog
lists or Flow dashboard opens the same independent native Task editor window.
These surfaces share the same Task context menu and action eligibility. The
progress control remains separate, while drag-and-drop and swipe commands
retain their existing behavior. iOS keeps its native Task editor sheet. The title and Area icon stay
above the scrolling grouped form. When the Task allows changing Area, select it
in the form row or click the icon to open the same Area grid used by the Flow
picker. The first section also contains notes, tags, and any source link.
Classification and progress, then scheduling and reminders, follow in separate
sections. Save and Cancel stay in the editor toolbar.

## Flow player

On iOS, each tab in Today's Tasks shows the number of completed items over the
total for that group. Empty groups show zero. The labels appear without counts
while today's groups load. Swiping the Statistics card slides to the next or
previous page in the direction of the gesture, including when wrapping around.
With Reduce Motion enabled, the page changes immediately.

On Mac, Task and Habit headings include the completed count over the total, or zero for an empty group. The Statistics header names the current page. Its arrows slide between pages in either direction; Reduce Motion switches pages immediately. Distribution rows show their duration beside the label.

On wide Mac windows, the Flow dashboard aligns Tasks, Habits, and Statistics
in one row. On narrow windows, the timer and stream stack with a fixed gap and
the dashboard scrolls vertically. Mac Areas uses equal-height columns and
allows horizontal scrolling at narrow widths.

The dashboard combines the stream, today's timeline, Tasks, the player and a
compact Statistics carousel. Mac Task context menus show Start Focus first,
then Edit and Move when available, with Delete in its own final group. Task and
Habit headings navigate to their corresponding Tasks groups. On mobile, the
player places its dial beside the controls, including expanded Duo.

The Mac Flow picker follows the timer card width, with a minimum of 376
points to fit the separate Activities button and a height of 460 points.

The compact Statistics carousel ranks Task/Area time rows by recorded duration.
The longest row fills the common left-to-right bar width; other rows use that
same maximum as their denominator. On both platforms, the header names the active page and the bars omit endpoint labels. Row durations remain actual
recorded time. The donut retains each row's share of the full daily total.
The seven-day trend centers thicker bars in seven equal-width day cells across
the plot. Completion uses a larger ring and percentage with larger row text and
closer spacing; totals and completion criteria are unchanged. Both native cards
retain their existing scrolling and available-size constraints.

Selecting an Area explicitly creates an unnamed Task for today. Selecting a Task
with a Project shows Area/Project context. Earlier focus ring colors remain when
context changes; pauses add no colored time. The planned-end setting applies to
focus only; rest displays elapsed time on the dashboard timeline.

Finishing focus and starting rest open a form with Task name, eligible Project
and result memo. Focusing Task name shows up to three titles from local Task
history, including when the field is empty. Typing filters the list. Selecting a
title fills the draft and closes the popup until the user edits or refocuses the
field. Submitting the form applies the draft. Watch shows matches after system
text entry. The same picker sizing applies in the Mac menu bar.
Switching Tasks opens the same form only after at least 60
focused seconds in the current segment. Switching waits for submission; the current
Task keeps receiving elapsed time while the form is open. The new Task begins
receiving time only after the switch. See [Decisions](DECISIONS.md) for the
accepted memo-before-switch contract. A shorter segment switches immediately
without a form, transferring its focused time to the selected Task. Pauses do
not count toward this threshold.

Focus does not automatically stop or start rest. Five-minute adjustments preserve
elapsed time and at least one remaining minute. The rest ring is neutral and
drains; the focus ring fills. On Mac, iPhone and iPad, Play starts visible ribbon
motion even before the first credited minute. Bends travel along each ribbon,
carrying its brighter colour and soft glow. The daily seed and accumulated focus shape the stream. A credited session below half a Block uses the
small-stream VoiceOver description. A visible focus stream keeps moving when
keyboard focus changes. Scrolling the stream out of view, hiding or minimizing
the window, leaving the active iOS scene, and Reduce Motion suspend its animation.
The timer and persistence have their own lifetimes.

Mac, iPhone and iPad share a retained ribbon renderer. The stream and its
2.4-second palette sweep move left to right on all platforms, including the
first credited minute's weighted Area palette. An empty stream appears before dashboard loading completes. Watch keeps
its compact Canvas presentation. Motion and playback correctness remain
independent; a covered player or stream does not pause focused time.

The iOS dashboard retains its Task filter, statistics page and distribution mode
per window. Its summary, stream, timeline and statistics update independently.
Hidden routes and offscreen animated surfaces suspend presentation work. iOS 18+
uses the native sidebar-adaptable tabs; the iOS 17 fallback keeps one set of tab
navigation stacks inside the split-view detail across compact/regular changes.
On iPad, Connectors and Settings align with the other sidebar items and open
sheets over the selected screen. The selected destination stays highlighted.

On Mac, today's timeline reads the live timer plan independently of its loaded
recorded-day snapshot. Selecting a focus mode updates the active endpoint
immediately; a clean mode-only persistence commit reuses that snapshot. Ordinary
history edits, mixed saves, remote changes and day rollover still refresh it.
A fresh focus plan appears immediately with the real session identity before
its first credited minute; this presentation does not add focused time.
Timeline bars grow or retract from their left edge over one second, including
insertion and removal. Both the elapsed fill and the planned extent retain rounded
ends during motion. Adjacent elapsed segments share a straight color boundary.
Rapid mode changes continue from the current visible width. Reduce Motion
applies these changes immediately.

On Mac, Flow's distribution card scrolls through every Task or Area. Achievement
uses the Statistics Habit chart for today's scheduled Habits, including zero and
partial progress. Returning to an obscured Statistics window restores visible
charts. Updated data replaces the matching cards as each becomes ready.

## History

On iPhone, horizontal swipes in Tasks and History move between periods.
The Tasks list slides as one page without replaying the initial row reveal.
On iOS 18 and later, the Tasks date strip slides with adjacent day changes
when Reduce Motion is off. Older versions position the strip immediately.
A tap on a History record opens its editor. History keeps the outgoing day visible
until the next projection is ready. Record subtitles and Task summaries use
Area/Project for linked Tasks and the Area alone otherwise.

History contains focus records, Task summaries and Area summaries. Calendar
items represent actual sessions and breaks. Selecting a timeline item opens its
detail; editing completed history recalculates progress through shared commands.
Habit occurrences keep their individual dates and identities. A series can be
shown as a connected rail without merging its stored records.

On Mac, History, Tasks and Statistics center the period selector in the window
toolbar. The calendar and main content start below the toolbar so its background
stays continuous across both columns, including during scrolling.
In Tasks and History, Day, Week and Month respond immediately. The board
and calendar crossfade over 340 ms. The task composer and record editors
keep their identity. History starts revealing records when the selected
period is ready. Reduce Motion switches pages immediately.
Each calendar contains its date title and Previous, Today and Next
controls. These wrap to two rows when the localized title needs more space.
Compact History keeps navigation immediately above its inline calendar.
The Mac task composer sits below the task list or board. It spans the search results when the calendar is hidden.
History offers a view menu on the right, then separate Add and Search actions.
Calendar shows focus and rest records together. Task and Area reports keep
their aggregate filters. Tasks groups its backlog actions together and places
the All/Tasks/Habits filter in an icon menu on the right. In compact windows
or during search, the backlog buttons keep their counts and use icons with
tooltips. In compact Tasks, the period selector yields space to expanded search.

On iOS, Tasks, History and Statistics use the system search field in the navigation
bar. The close button beside the field clears the query, hides the keyboard and
collapses search. The clear button inside the field and Backspace let the user
edit or replace the query while search stays open.

The History toolbar `+` opens the shared retrospective record form. On macOS,
all History modes open independent native windows; full Task creation/editing
uses the same window presentation. Each window retains its initial date,
context, Area and Project while the main workspace remains usable. Opening the
same saved Task again focuses its existing draft. Saving successfully, cancelling
or using the native close button closes that editor; cancel/close discard only
its unsaved draft. Existing Area/Project sheets are preserved when opening a
Task editor from them. iOS retains its system sheets.

While a Mac Calendar record window is open, its unsaved interval appears as a
shaded, noninteractive draft: a chronological card in Day, a time-positioned
block in Week, and highlighted intersecting dates in Month. Time edits update
that window's draft immediately; multiple windows retain independent drafts.
Closing, cancelling or successfully recording removes only that draft. These
in-memory decorations never enter history totals, progress, persistence or sync.
Task/Area mode record windows do not add this Calendar focus-interval decoration.

Calendar record blocks reveal downward from their top edge over one second.
On Mac, opening a draft previews the interval this way. Saving reveals the
record, and cancelling or closing the editor retracts the draft upward. On
Mac and iOS, deleting a record retracts it toward its top edge. On iOS the
calendar keeps a display snapshot during editing so the transition is visible
when the sheet closes. The form opens with the date and time selected in the
calendar. Reduce Motion makes these transitions immediate.

The record form retains its mode-specific target picker, date/time controls and
focus settings. Mac Calendar opens the Task, Habit and Area target tabs in a
popup from the target button, including an explicit `タスクなし` choice. Its add
Task action reuses the timer quick composer with the record date fixed. Creating
a Task selects it without resetting the record draft or recording Flow. A Task
explicitly saved there remains saved even if the record form is then cancelled. On Mac Calendar, eligible Tasks and Habits and quick
Task creation use the logical app day containing the record start, with the
configured calendar and day boundary (02:00 with a 04:00 boundary belongs to the
previous day). No Task returns the existing Other/first active Area fallback.

Task and Area modes share one prepared report for the selected period or explicit
global search. Changing display filters or opening an editor reuses that report;
record, relationship, search or calendar-policy changes refresh it. Visible live
rest durations/rails follow the current time; static rows catch up on activation
or relevant input changes. Opening a live rest editor resolves its current end
time before seeding the draft. Hidden History retains selection and presentation
without a live display clock.

## Habit settings

Area and Project Habit editors offer rest days when the schedule is a weekly
count. The native menu defaults to None and offers one through six days.
After full completion, automatic planning waits that many complete logical days.
Incompatible frequency, rest and weekday choices show an inline error
directly below the rest-day menu as soon as any relevant value changes.
Correcting the inputs clears the message immediately; the form footer does
not repeat these errors. Save is disabled while the current Area or enabled
Project Habit draft has validation errors, and becomes available after correction.
Disabling a Project Habit ignores its inactive settings; storage failures remain
retryable. Mac weekly movement uses the same eligibility rule.

## Statistics

On Mac the toolbar centers a single selector for Week, Month, Year and Choose
Period. Choosing the custom segment again reopens the editor. The toolbar
groups the Area filter and CSV export, with Search in a separate control.

Week, month and year presets show their calendar grids; custom ranges show only
chronological cells for the selected range, without weekday labels or padding.
Future cells cannot be selected. Month trends use daily points; year trends use
months. Native month names follow the selected locale.

Multiple Area selections combine with OR; search intersects that selection.
Totals, trends, distributions and calendar indicators use the same filters.
The distribution menu lists Area, Project and Task in that order. Project is
available whenever at least one Project exists, even if none has focus time
in the selected period. If the selected Project mode becomes unavailable,
the chart switches to Area. Selecting a Task shows daily
minute bars; selecting an Area or Project shows Task/time bars. A day cell opens
a summary with a History action. CSV export offers its own configurable scope.
The overview spans the report width. On Mac, Daily Focus Time pairs with
Distribution when the report is at least 700 points wide and its viewport is
at least 650 points high; otherwise those cards stack. Focus Quality always
occupies the next full-width row with a plot at least 240 points high. Below
Quality, Dots and the combined metrics card share a two-column row when the
report is at least 1100 points wide. In that row, Dots and the combined card
share the taller card's natural surface height, aligned at the top; their inner
content retains its natural size. At smaller widths Dots appears above the
combined card, each at its own natural height.
Six stable wrappers retain card identity across resizing. Every row measures
its content at its actual column widths; Daily Focus/Distribution share the
tallest card's natural height, as does the paired bottom row. The report stays top-aligned and does not distribute
unused viewport height into cards. Empty space below the report is
acceptable. Longer content and smaller windows scroll without compressing row
content. The right-hand Mac date-selection calendar remains separate.

The Mac Distribution card uses a native Area/Project/Task segmented control.
Its existing Project availability rule is unchanged. In paired layouts its width
is 42 percent of the row after the gap, capped at 520 points. Legend/detail
content stays at most 340 points wide to keep names
and durations together. Quality offers Focus, Task, Area and Project modes, with
Project available whenever the store contains a Project and falling back to
Area if that availability ends. Switching Quality modes cross-fades the plot
and legend over 0.2 seconds while the header and picker stay stable; Reduce
Motion disables this animation. Focus and Task retain their existing aggregate
current/previous/rolling-average lines and top inline legend; Task means
completed-Task count. Area
and Project show one current-period focus-time line per group, without collapsing
groups. Their legend shows group names, matching line colors and totals, or the
selected bucket's time on chart hover. It scrolls when there are many groups.
These grouped-mode legends sit to the right where the Quality card is at least
520 points wide and below the plot when narrower. Hovering a group legend row
keeps that group's chart line and points colored and turns all others gray;
all groups and values remain present. Leaving the legend or changing mode or
series restores the full colors, independently of chart-date hover. Area
colors follow their source colors; Mac Project
lines use deterministic identity-based colors to distinguish Projects sharing
an Area. These colors do not change stored data or distribution colors.

Habit Completion and Time Estimate Accuracy occupy one shared card on Mac and
iOS. The Habit section appears above a horizontal divider, followed by Accuracy.
Each section keeps its own loading/reveal and empty state; a section missing
after a load failure is hidden, and the divider appears only when both sections
have content or are loading. Each keeps its existing calculation and filters;
there is no combined percentage. Sections use natural heights inside a single
surface without nested card backgrounds.

iOS uses the Mac card surfaces, metric styling, segmented Distribution control
and all four Quality modes. Phone layouts stack cards in reading order. Daily
Focus and Distribution retain their state when moving into a shared row on wider
layouts. The other four cards load as independent rows. Quality stays full
width and Dots sits above the combined metrics within the 1,000-point report
limit. Paired cards and metric tiles share the tallest natural row height.
Accessibility text sizes retain stacked layouts and full labels. Grouped charts
use tap selection and put their legends below the plot on narrow cards. Daily
Focus Time shows actual focus per elapsed logical day and scrolls horizontally
through long ranges. On Mac and iOS its bars occupy 70 percent of each day slot,
including the unchanged gaps for zero-focus days. The minute axis starts at
zero and uses an explicit rounded ceiling around 10 percent above the selected
range's maximum (at least two minutes), with distinct whole-minute labels.
Ranges longer than 31 days keep the existing 31-day scrolling window. Month trends use daily points and year trends use monthly
points. The estimate card compares planned and recorded time for completed
timed Tasks. Dots retains its date selection and custom-range rules. In a wide
Mac Calendar/combined-card pair, Week and Month date rows grow uniformly to
use the finite height assigned to the calendar grid; weekday headings and the
legend retain natural height. Without finite extra height the existing cell
minimums apply. Year and dense custom-range grids keep their existing sizing,
as do iOS grids. Reports scroll to fit longer lists and date ranges.

Habit completion shows overall and per-Habit values. Fully met goals count
immediately. Partial and zero progress count after the configured day ends.
Weekly-count Habits retain the best attempts up to their weekly target, so
meeting six out of six remains 100% despite another missed day. In the Task
trend, zero-completion free days after every relevant weekly target is met
are skipped, connecting the neighboring points. Days with other scheduled
obligations still appear, and Focus mode continues to show actual time.

Mac has a persistent calendar column; mobile uses native sheets and a vertical
report. Reopening the same report restores its loaded cards. Scrolling to a new card requests its data.
Returning to Tasks preserves the selected date and any valid calendar projection.
Widgets retain their separate compact snapshots.

## Connectors and Settings

Provider switches pause or resume synchronization after setup.
After connection, mapping rows pair local Areas with provider lists/projects.
The connector list contains Apple Reminders and Todoist on Mac, iPhone and iPad.
Each provider row updates from its own connection state. Authorization/import
busy state still serializes actions across providers. Opening or leaving this
list does not start synchronization; disconnect preserves imported Tasks and
Flow history.
See [Connectors](CONNECTORS.md) for authentication and synchronization behavior.

Settings owns appearance, language, calendar/day-boundary preferences, timeline
presentation, support, onboarding replay and confirmed data-reset actions.
Mac theme and language controls use dropdowns. Chinese selections show an
AI-translation notice and support link. Changing language requires a restart.
Preference sections share the same controls/values across clients while the
native Settings window or sheet owns navigation. Reset confirmation and progress
stay with the data section, including the existing active-Flow restriction.
The footer shows only the app's short version string on Mac, iPhone and iPad.

## Motion

Task and Habit editors use short transitions when optional fields appear or
disappear. The Flow result form fades in on Mac and uses the system sheet on
iPhone and iPad. The Flow primary button crossfades its symbol on state changes.
The iPhone and iPad quick composer fades with a short vertical transition.
The selected destination shows its controls while loading its content.
Tasks uses a system loading indicator for the initial list and a short
top-to-bottom reveal for up to five visible rows. History reveals the selected
period's records inside its calendar. Areas reveals its groups with their
Projects. Statistics shows a loading indicator in each pending card. Cards
fade in individually when data is ready, including after a period change. Mac
also animates card height. iOS draws cards at their natural height to avoid
repeated chart measurements. An exact cached result can begin its reveal
immediately. Background
refreshes update displayed values in place. Reveal animations follow Reduce
Motion and leave the controls interactive.
In the compact Flow Statistics card, time-allocation bars share a left-hand
zero edge and extend rightward on a scale based on the longest Task/Area duration
in the current mode.

## Onboarding and companion surfaces

Onboarding uses a horizontal sequence, with guided creation only for an empty
workspace. Example records require explicit confirmation; the timer preview is
transient and adds no history. Existing-workspace tours and Settings replay are
read-only. Steps can be skipped or closed. On macOS, the centered card fits the
current step. If the content is taller than the available space, the body
scrolls while the header and navigation remain visible.

Watch keeps a native compact player and Tasks experience backed by shared rules.
Widgets and Live Activities show app-generated snapshots and system-driven time
projections. Signed-device checks remain necessary; see [Release](RELEASE.md).
