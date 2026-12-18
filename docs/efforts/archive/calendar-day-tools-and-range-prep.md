# Effort — The calendar's tools in the day column, and Prep for a range of days

Status: Ready
Summary: The calendar's day column gets every tool for the day, all visible: Cook these, Prep, Groceries, and the AI
menu. The toolbar's AI menu and the week grid's per-day hand-off go, which also fixes the week cells' "Han / d off"
overlap and the day header's mid-word wrapping. Prep shows a range of days, and a calendar step can move to another
work day. No schema change. Two slices.

Implements: [ADR-0075](../../decisions/ADR-0075-calendar-tools-in-the-day-column.md). Read it whole: D1–D5 are the spec,
and this brief orders the work and names the code. One PR per slice, S1 first. It's for Christmas week, so S1 is
small enough to ship on its own.

## Where things are

- `YesChefApp/MealCalendarDayHeader.swift`: the header (`ViewThatFits`, `cookButton`, `prepButton`, `dayActionsMenu`)
  and `PlanningRangeSheet`.
- `YesChefApp/MealCalendarViews.swift`: `MealCalendarWorkspaceView` (owns `chatModel`, `chatButtonTapped`, and a
  `handoffTransport`), `MealCalendarNavigationToolbar` (about line 264), `MealCalendarDayAgendaView` (about line 319),
  and `MealCalendarWeekCell` (about line 854).
- `YesChefApp/CalendarPrepView.swift` and `CalendarPrepModel.swift`: Prep. `YesChefPackage/Sources/YesChefCore/CalendarPrep.swift`:
  `CalendarPrepRepository` and `CalendarPrepLayout`.
- `YesChefApp/MenuPrepPlanEditingViews.swift`: `PrepPlanStepEditorDraft` and `PrepPlanStepEditorSheet`. The Day picker
  only shows when `dayCount > 1`.
- `YesChefPackage/Sources/YesChefCore/AppHelp.swift`: the groceries page's **Add Days to Groceries** line.

## S1 — The day column's tools (D1–D3)

1. **Header row (D1).** Replace `dayActionsMenu` with **Groceries** (`Label("Groceries", symbol: .addToGroceries)`,
   calling `model.addSelectedDayToGroceriesButtonTapped()`, shown when `canAddSelectedDayToGroceries`) and the shared
   `HandoffMenu` from `LLMHandoffUI`. Its Hand off content is **This Day** (copy the prompt for
   `.calendarRange(selectedDate, selectedDate)`) and **Days…** (`showingRange = true`). Paste routes as
   `dayActionsMenu`'s Paste does now. Give the header's `HandoffInAppTransport` `model.toastCenter`, as the
   workspace's is given today.
2. **Ask now.** Pass the chat toggle from `MealCalendarWorkspaceView` down through `MealCalendarDayAgendaView` to the
   header, as an `isAskActive` binding built the way the toolbar builds it today. The chat state stays in the
   workspace, so `MealCalendarStackedContent`, `MealCalendarAgendaRail` and `MealCalendarCalendarBody` each pass it
   along.
3. **Layout (D1).** The title block is always above the row. The row is a `ViewThatFits(in: .horizontal)` of (a) all
   four labelled and (b) Cook these and Prep labelled, with Groceries and AI icon-only and given accessibility labels.
   Every label gets `.lineLimit(1)` and `.fixedSize()`, so a label that would wrap doesn't fit and (b) is chosen. Check
   it in the iPad rail at its narrowest (`agendaWidth` for an 840pt workspace) and on an iPhone 17 Pro.
4. **Toolbar (D2).** Remove `HandoffMenu` and `performHandoff` from `MealCalendarNavigationToolbar`, along with the
   workspace's now-unused `handoffTransport` and its alert. Keep Today, Guests and Add.
5. **Week cell (D3).** Remove the `Menu`, its transport, its alert and its `toastCenter` parameter from
   `MealCalendarWeekCell`. Drop the `ZStack` and shrink `Spacer(minLength: 32)` to the normal spacing.
6. **Words.** In `AppHelp.swift`, rename **Add Days to Groceries** to **Groceries** in that line ("**Groceries** on a
   calendar day adds…"). Update Prep's empty state to "No prep for this day. Add a step, or use **AI › Hand off ›
   Days…** to plan it." In `docs/device-passes.md`, change the `calendar-reorder-and-range-groceries` line's
   "Day actions › Add Days to Groceries" to "Groceries", and the `planning-handoff-and-calendar-prep` line's "choose
   Hand off Days" to "choose AI › Hand off › Days…".
7. **Grep before closeout:** `grep -rn "Hand off this day\|Day actions\|Add Days to Groceries\|Paste Hand-off" YesChefApp
   YesChefPackage/Sources docs/*.md` should return nothing except the Hand off Days sheet's title.

No new tests: S1 is controls and layout. Existing tests pass.

**Jon's device gate (S1)**, iPad then iPhone:

1. Week view of Dec 20–26. No cell shows a hand-off button, and each weekday letter is readable.
2. Select Dec 25. The day column shows Cook these, Prep, Groceries and AI on one row, with no word broken. The
   toolbar has Today, Guests and Add, and no AI.
3. **AI › Hand off › Days…** → Dec 22 to Dec 27 → Copy Prompt. **AI › Paste** with a return → its review opens.
   **AI › Ask now** opens the chat about Dec 25, and choosing it again closes it.
4. **Groceries** opens the From/To sheet on Dec 25.
5. On iPhone, Month view: scroll to the day under the grid. The same four controls are there, and no label wraps.

## S2 — Prep for a range, and moving a step's work day (D4, D5)

1. **Core layout (D4).** Change `CalendarPrepLayout.make(date:…)` to `make(from:to:…)`. When `from == to`, its output
   is exactly today's: the existing `CalendarPrepLayoutTests` pass with `from` and `to` set to their date. For a longer
   range: **Still open · before *From*** (undone steps from the 7 days before `from`), one section per day in the range
   that has steps (id: the day; title "Today" or `.dateTime.weekday(.abbreviated).month(.abbreviated).day()`), then
   **Get ahead** (undated steps whose dish is in the range, and Flexible menu steps from menus placed in it). No
   Tomorrow section. Placements are considered from 7 days before `from` to 7 days after `to`.
2. **Repository (D5).** `CalendarPrepRepository.update` takes the new `workDate`. When it changes, the step gets the
   new day's next `sortOrder` and keeps `completedAt`. The nil-`workDate`-needs-a-dish rule stays where it is.
3. **Model.** `CalendarPrepModel` holds `from` and `to` instead of `date`. `nearbyDishes` covers 7 days before `from`
   to 7 days after `to`. `save` writes the editor's work day instead of keeping the original's.
4. **Range control (D4).** In the Prep toolbar, replace the date `Text` with a button showing "Dec 25" or "Dec 22 –
   Dec 27" and a `chevron.down`. It opens a sheet with From/To pickers. Lift the pickers and their 30-day limit out of
   `PlanningRangeSheet` into one small view that both sheets use. Don't copy them. The arrows move both ends by the
   range's length in days. A range's empty state is "No prep for these days."
5. **Editor (D5).** For a calendar step, `PrepPlanStepEditorSheet` shows **Work day**: a date `DatePicker`, and an
   **Any time before the dish** toggle that's enabled only when a dish is chosen and is turned off when the dish is
   cleared. A new step defaults to `from`, or to today when today is in the range. Menu steps' editor is unchanged.
   Carry the work day on `PrepPlanStepEditorDraft` (a `calendarWorkDate: Date?`), next to the menu's
   `workDayOffset`.

**Tests (Core):**

- Range Dec 22–24 with calendar steps on Dec 22 and Dec 24, an undone Dec 20 step, a done Dec 21 step, an undated step
  for a Dec 23 dish, and a menu placed Dec 23 with a step at offset 0. The sections are Still open (only the Dec 20
  step), Dec 22, Dec 23 (only the menu step, under the menu's title), Dec 24 and Get ahead (the undated step). There's
  no Tomorrow. Inside a day, the calendar group comes before the menu group.
- A range of one gives the same sections as before (the existing tests).
- Moving a step from Dec 22 to Dec 20 puts it last on Dec 20, keeps `completedAt`, and leaves Dec 22's other steps in
  order. Setting `workDate` to nil on a step with no dish is still refused.

**Jon's device gate (S2)**, iPad then iPhone:

1. Prep on Dec 25 looks as it does today. Tap the date and choose Dec 20 to Dec 26. One list shows each day with
   steps, the Christmas menu's steps under its title on their days, and Get ahead at the end.
2. The next arrow moves the range to Dec 27 – Jan 2.
3. Back on Dec 20–26, edit a Dec 23 calendar step and set its work day to Sun Dec 20. It's last on Dec 20 and gone from
   Dec 23. It's moved on the iPhone too.
4. Add a step with a dish and **Any time before the dish**. It's in Get ahead.

## Not in this dispatch

- Ranges anywhere else on the calendar (selecting a range in the grid, for example).
- Moving a menu's steps from Prep. Menu steps stay check-only (ADR-0073 Amd 1-A4).
- A Prep entry in the toolbar. The day column is where the tools are (D1).

## Verify

The generic iOS build, `swift test` for the package, and `YesChefTests` ([`verification.md`](../../verification.md)).
No schema change, so no CloudKit work.

## Done when

- Each slice's tests pass, and its PR's closeout appends its device gate above to `device-passes.md`. S1 also makes
  the two device-pass line edits in S1.6.
- S2's closeout marks ADR-0075 built and archives this brief per ADR-0005 D16.
- The groceries help page names **Groceries** (ADR-0066 D5).
