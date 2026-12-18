# ADR-0075 — The calendar's tools live in the day column, and Prep shows a range

> **One-line:** The calendar's day column holds every tool for the selected day, all visible: **Cook these**,
> **Prep**, **Groceries**, and the AI menu. The toolbar's AI menu and the week grid's per-day hand-off menu go, so
> there's one place to do each thing. Prep shows a range of days the way groceries already can, and a calendar step
> can move to another work day.

Status: **Accepted** — 2026-12-18, on the merge of [#593](https://github.com/jonphillips/yes-chef/pull/593).
Built in [#594](https://github.com/jonphillips/yes-chef/pull/594) (S1) and [#595](https://github.com/jonphillips/yes-chef/pull/595) (S2).
Brief: [`calendar-day-tools-and-range-prep`](../efforts/archive/calendar-day-tools-and-range-prep.md).
Origin: Jon, 2026-12-18, on iPad while planning Christmas week. The calendar had shopping for a range of days but not
prep for one. The toolbar's AI menu could hand off only one day, and the same day's hand-off was also in the day
column's `⋯` and in each week-grid cell. In the week grid, each cell's hand-off button printed "Han / d off" over the
weekday. In the day column, **Cook these** and **Prep** wrapped mid-word ("Coo / k / thes / e"). He'd rather have the
tools in the day column and visible.
Builds on: [ADR-0073](ADR-0073-the-calendar-plans-by-range.md) (ranges are selections; D3 range groceries, D6 the
planning hand-off, D7 the calendar prep plan, D8 Prep across the calendar) ·
[ADR-0067](ADR-0067-todays-prep.md) (Today's prep view) · [ADR-0065](ADR-0065-one-glyph-per-concept.md) (glyphs) ·
[ADR-0066](ADR-0066-in-app-help-pages.md) D5 (help pages track their controls) · jon-platform `ui-and-platforms.md`
§ Controls (the AI entry point), amended alongside this ADR.

## Context

After #582 the calendar offers the selected day's hand-off in three places:

| Where | Items |
|---|---|
| Toolbar **AI** menu | Hand off › Hand off this day · Paste · Ask now |
| Day column `⋯` (Day actions) | Hand off Days… · Paste Hand-off · Add Days to Groceries… |
| Each week-grid cell | Hand off this day · Paste |

Only the day column offers a range. The toolbar menu acts on the selected day, which is shown in the day column, not
next to the toolbar. The week cell's menu is a `Menu` with a `Label`, laid over the cell's top-right corner, and it
shows its title in a column about 130pt wide. The day header's `ViewThatFits` takes the side-by-side layout because a
wrapping label still "fits", so the buttons wrap mid-word.

Prep (D8) shows one date with previous/next arrows. A range hand-off can plan a week of prep, but the cook can only
read it back a day at a time. A calendar step's work day is set when the step is created (the shown date, or the
hand-off's day) and can't be changed afterward: the editor's Day picker appears only for multi-day menus.

## Decision

### D1 — The day column holds the day's tools, visible

The day header (`MealCalendarDayHeader`) is shown in every layout: in the iPad rail, below the grid on iPhone, and in
Day mode. Under the title it has one row of controls, in this order:

| Control | Does |
|---|---|
| **Cook these** (prominent) | Unchanged, including when it's shown |
| **Prep** | Opens Prep on the selected day (D4) |
| **Groceries** (`AppSymbol.addToGroceries`) | Opens the existing From/To add sheet, starting on the selected day (ADR-0073 D3) |
| **AI** (`sparkles`, the shared `HandoffMenu`) | **Hand off** › **This Day** · **Days…**; **Paste**; **Ask now** |

- The `⋯` Day actions menu is removed. All three of its items are now in the row.
- **Days…** opens the existing Hand off Days sheet. **Ask now** toggles the calendar's chat inspector, as the toolbar
  item does today. The chat's subject stays the selected day.
- **No label wraps.** The row offers two layouts and takes the first that fits at its ideal width: all four labelled,
  then **Cook these** and **Prep** labelled with **Groceries** and **AI** as icons. The title and the row are always
  stacked; they're never side by side.

### D2 — The calendar toolbar has no AI menu

The calendar's toolbar keeps **Today**, **Guests** and **Add**. Its AI menu goes, because every AI verb on this screen
acts on the day the column shows. The column's menu (D1) is the screen's only AI menu.

The jon-platform rule is "one trailing toolbar menu", with a scoped copy allowed for a panel such as the Playbook
column. A copy that *replaces* the toolbar menu is new, so the rule is amended in jon-platform alongside this ADR:
when every AI verb on a screen acts on what one column shows, that column's menu replaces the toolbar menu. The
label, icon, verbs and order are unchanged.

On iPhone the day column sits below the grid, so reaching the AI menu takes a scroll. That's accepted: you pick the
day first anyway.

### D3 — The week grid has no per-day hand-off

`MealCalendarWeekCell` loses its hand-off `Menu`. Tapping a cell selects the day, and the day column has the tools.
The cell's header no longer saves room for the menu. Month cells and the compact week list are unchanged.

### D4 — Prep shows a range of days

A range is a selection, never stored (ADR-0073 D1). Prep opens on the selected day, as a range of one.

- **The range control.** The toolbar's date becomes a button showing the range ("Dec 25", or "Dec 22 – Dec 27") with
  a chevron. It opens the same From/To pickers and 30-day limit as Hand off Days. The previous and next arrows move the
  whole range by its length.
- **A range of one keeps today's sections exactly:** Still open, the day, Get ahead, Tomorrow.
- **A longer range** has these sections:
  - **Still open · before *From***: undone steps from the 7 days before the range.
  - One section per day that has steps, titled with its weekday and date ("Tue, Dec 22"), or **Today**.
  - **Get ahead**: undated steps whose dish falls in the range, and Flexible steps from a menu placed in it.

  There's no Tomorrow section; tomorrow is in the list. Inside every section, grouping and done state work as D8 has
  them: the calendar first, then each menu by placement start under its title.
- **The empty state** for a range is "No prep for these days." For one day it's the current text, with the control
  path updated to the new menu: "Add a step, or use **AI › Hand off › Days…** to plan it."

### D5 — A calendar step's work day can be changed

The step editor shows a **Work day** for calendar steps, both when adding and when editing:

- A date picker, which defaults to the range's first day (or today, when today is in the range).
- **Any time before the dish**, which sets `workDate` to nil. It's offered only when a dish is chosen, since a step
  needs a date or a dish (ADR-0073 Amd 1-A4).
- A step moved to another day goes **last** on that day and keeps `completedAt`.
- The editor's **Dish** picker lists the calendar dishes from 7 days before the range to 7 days after it.

So batch prep is a range view plus moving steps: open Dec 20–26, then move Tuesday's and Thursday's make-ahead steps
to Sunday. Menu steps stay check-only and link to their menu, as D8 has them.

## Rejected

- **Keep the toolbar AI menu and make it range-aware.** That would be two AI menus on one screen offering the same
  verbs. The toolbar also sits away from the day it acts on.
- **Keep a `⋯` in the day column for groceries and hand-off.** Jon asked for the tools to be visible, and four
  controls fit in the rail once two of them can drop to icons.
- **A separate range Prep screen, or a Prep menu ("This Day" / "Days…").** One view whose range you can widen is
  simpler, and it's how Day/Week already work on the calendar.
- **A stored "prep session" or batch-prep day.** It would be a container ADR-0073 rejected. Moving steps between days
  does the job.
- **Showing empty days in a range.** They make a week's list long. Add Step takes a work day (D5), so an empty day
  doesn't need a row to add to.

## Consequences

- No schema change and no deploy. D5 writes `workDate` and `sortOrder`, which already exist.
- The groceries help page's **Add Days to Groceries** line is renamed to **Groceries** (ADR-0066 D5). The calendar
  has no help page.
- The device-pass lines for `calendar-reorder-and-range-groceries` and `planning-handoff-and-calendar-prep` name the
  old menu paths. The brief rewrites them.
- Any other screen whose AI verbs all act on one column can use the amended jon-platform rule. None does today.
