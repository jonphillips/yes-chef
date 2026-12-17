# ADR-0073 — The calendar plans by range: a range of days is a selection, and menus are for occasions

> **One-line:** The calendar gets what only menus had. You can shop for a range of days, check whether a dish is
> already on a grocery list, reorder a day's dishes by drag, and, later, hand off and prep a range of days. A range is
> a selection you make, never a stored thing. Menus go back to being occasions worth reusing next year. Whether a dish
> is on a grocery list is read from the grocery rows that already name it.

Status: **Accepted** — 2026-12-16, on the merge of its plan PR. D2–D5 built in [#579](https://github.com/jonphillips/yes-chef/pull/579), D6–D8 and A2–A6 built in [#582](https://github.com/jonphillips/yes-chef/pull/582). Briefs:
[`calendar-reorder-and-range-groceries`](../efforts/archive/calendar-reorder-and-range-groceries.md) (D2–D5, before Christmas)
and [`planning-handoff-and-calendar-prep`](../efforts/archive/planning-handoff-and-calendar-prep.md) (D6–D8, now: Amendment 1-A2).
[Amendment 1](#amendment-1--one-list-per-meal-plan-now-and-the-detail-d6d8-left-open-2026-12-17) (2026-12-17) also
fixes D2's drag in A1, built in [#581](https://github.com/jonphillips/yes-chef/pull/581)
([`calendar-drag-one-list`](../efforts/archive/calendar-drag-one-list.md)).
Origin: Jon, 2026-12-16, planning Christmas week on the calendar: the boys are home for a long stretch, arriving and
leaving on different days. He wanted to reorder a day's dishes, shop for several calendar days at once, prep for a
range of days, and have Christmas Eve and Day as a menu while keeping everything on the calendar. A ChatGPT
complement hand-off couldn't return a standalone recipe. Jon accepted this direction the same day, and decided that
a dish put on a grocery list is done, with no further tracking.
Builds on: [ADR-0063](ADR-0063-menus-absorb-calendar-days.md) (bring-in; `MenuPlacementDay`) ·
[ADR-0068](ADR-0068-two-trip-grocery-split.md) Amd 1–2 (the add sheet, the split, the Fresh trip day) ·
[ADR-0055](ADR-0055-drag-and-drop-on-the-sanctioned-reorder-path.md) (`reorderContainer`) ·
[ADR-0060](ADR-0060-chat-access-over-mcp.md) Amd 1-D4 (narrowed by D5) ·
[ADR-0061](ADR-0061-one-recipe-handoff.md) (the pattern D6 applies) ·
[ADR-0034 Amendment 1](ADR-0034-prep-plan-work-session-timeline.md#amendment-1--a-calendar-day-gets-a-real-plan-2026-11-05)
(revised by D7) · [ADR-0067](ADR-0067-todays-prep.md) Deferred (taken up by D8).

## Context

Planning grew up on the Menu. A menu has two-trip groceries with a Fresh-trip day, a prep plan with work days, the
Prep view, drag-to-reorder dishes, and hand-offs. As the calendar's day view came to look like a menu's, Jon started
planning there too. But only some tools came with it:

- **Groceries.** The calendar adds one day at a time (`GroceryIngredientSelectionContext.Source.mealPlanRows`, fed by
  the selected day). A long visit is several trips over many days.
- **Order.** `MealPlanItem.sortOrder` exists and orders a slot, but nothing on the calendar changes it.
- **Hand-offs.** A calendar day has two (**Make-ahead** and **Complement**), each with a fixed return shape. A menu
  has the same two-door shape (**Prep** and **Complement**). ADR-0061 fixed this for recipes and named the meal-plan day
  as the next case.
- **Prep.** A calendar day has nowhere to keep prep steps. ADR-0034 Amendment 1 decided on a date-keyed table on
  2026-11-05, and it wasn't built.

**What went wrong in ChatGPT.** `stage_recipe`'s tool description says it is "only for a conversation with no
`YC-HANDOFF:` line", and the server instructions say a hand-off chat finalizes through `stage_handoff_return`
(ADR-0060 Amd 1-D4). That was written for the recipe hand-off, whose return can carry `YC-NEW-RECIPE:`. A meal-plan
complement's return can't, so a recipe made up in a complement chat had no way back except as a note.

**Why not a week-long menu.** ADR-0063 already lets a menu take in calendar days. But a menu's rows are read-only on the
calendar, and bringing one menu (Christmas) into another (Christmas week) copies it in and takes it off the calendar.
A long visit has people coming and going, and it belongs on the calendar where it can be edited.

## Decisions

### D1 — A range is a selection, not a thing

Nothing stores a range. Each range action (add groceries, hand off, prep) takes a from date and a to date, reads
whatever is on those days (loose calendar items and the dishes placed menus project onto them, through
`MealCalendarProjection`), and forgets the range when it's done. Two ranges can overlap freely.

**Menus are for occasions:** Thanksgiving, Christmas Eve and Day, a dinner party. You build one, place it, reflect on
it, and reuse it next year. ADR-0063's bring-in stays the way to turn calendar days into an occasion. Multi-day menus
keep working; they just aren't the way to plan a long stretch of ordinary days.

### D2 — A day's dishes reorder by drag

On the day agenda (`MealCalendarDayAgendaView`), a loose calendar item can be dragged within its meal or into another
meal shown that day. Dropping it rewrites `sortOrder` for that meal's loose items and, for a move between meals,
`mealSlot`. It uses `reorderContainer`, as the menu's Dishes list does (ADR-0055), with the meal as the collection.

- **Menu dishes don't drag on the calendar.** They're read-only there (ADR-0063), and they reorder in their menu.
- Meals with nothing in them aren't shown, so they can't be drop targets. Moving a dish to an empty meal or another
  day stays in the item editor.
- No schema change.

### D3 — Add Days to Groceries

The calendar day's **⋯ › Add Day to Groceries** becomes **Add Days to Groceries…**, and **Groceries › Add Ingredients ›
*date*** opens the same sheet. The sheet gains **From** and **To** date pickers at the top, both starting on the selected
day. Changing either reloads the lines. The range is capped at 31 days, the same limit as `get_meal_plan`.

- **Every recipe dish in the range comes in:** loose items and placed-menu dishes alike. `addMealPlanRows` already files
  a menu dish under its placement (`origin = .menuPlacement`).
- **Split into two trips** works as it does for a menu (ADR-0068 D1–D3, G1–G3), with dates in place of menu days:
  - **Fresh trip on** lists the range's dates, defaulting to the day before the last date with a recipe dish, and to
    the first date when that's the first day.
  - **A dish is needed by** its own date when it's a loose item. A placed-menu dish is needed by its menu's earliest
    dated prep step for that dish, mapped through the placement to a date, or by its own date when it has none. Once
    D7 exists, a loose dish's earliest calendar prep step counts the same way.
  - A line needed before the Fresh trip goes on Advance (G3).
- **List titles.** With the split on, the sheet shows a **Trip name** field, defaulting to the range ("Dec 19 –
  Dec 27"). Lists are titled "*<trip name>* — Advance" and "— Fresh", and an existing list with exactly that title is
  reused (ADR-0068 D1). A one-day range defaults to the date, as today.
- The single-day path (`addSelectedMealRowsButtonTapped`) becomes the range path with from = to. No schema change.

### D4 — A dish knows whether it's on a grocery list, by reading the grocery rows

A dish is **on a list** when any `groceryItemSources` row names it:

- a loose item: `mealPlanItemID` equals the item's id;
- a placed-menu dish: `menuItemID` matches, and either `menuPlacementID` matches the row's placement, or the source
  has no placement (`origin = .menu`, added from the menu as a whole).

This is a read of existing data. It's never stored, and nothing tracks ranges.

- **On the calendar,** a dish on a list shows a small `AppSymbol.groceries` glyph in its row, on the day agenda and the
  week list. It's status, so it's a glyph and not a control (ADR-0065).
- **In the add sheet,** lines from dishes already on a list start unchecked, in an **Already on a list** section that
  names each dish and the list it's on ("Bête Noire · Christmas — Advance"). Checking one adds it again, on purpose.
  So two overlapping ranges don't buy the same dish twice, and a dish added to the 22nd after the big shop comes in by
  itself.
- **Done means added** (Jon, 2026-12-16). There's no "shopped" state. Clearing purchased items deletes their source
  rows (`clearPurchasedItems` → cascade), so the glyph goes with them. That's accepted: by then the food is home.
- **Help.** How Groceries Work (`AppHelp.swift`, ADR-0066) gains a bullet for ranges and **Already on a list**.

### D5 — A new recipe always goes through `stage_recipe`

This narrows ADR-0060 Amd 1-D4. In a hand-off chat, the hand-off's own deliverables still finalize through
`stage_handoff_return`. A new standalone recipe goes through `stage_recipe` **unless the hand-off's prompt lists
`YC-NEW-RECIPE:` as a deliverable** (the recipe hand-off does, ADR-0061 D2). `stage_recipe` no longer refuses a chat
with a token. Both paths end in Create Recipe's review, so neither can save without Jon.

The change is text: `stage_recipe`'s description and `ChatAccessServerInstructions.text`. The return contract
(`AIHandoffReturnContract`) doesn't change, so nobody re-copies project instructions. The helper is rebuilt and
reinstalled per `CHATGPT-SETUP.md` § After a helper update.

### D6 — One planning hand-off, for a range of days or a menu *(direction; detail in its brief)*

The calendar's **Make-ahead** and **Complement**, and the menu's **Prep** and **Complement** hand-offs, become one
**Hand off** with a deliverables menu picked at finalize, as ADR-0061 did for recipes:

| Label | Deliverable |
|---|---|
| `YC-NEW-RECIPE:` | A new recipe (over MCP: `stage_recipe`, once per recipe) |
| `YC-DISHES:` | Dishes or notes to add, each with a date (or menu day) and a meal |
| `YC-PREP:` | Prep steps, each with a work day and the dish it serves |
| `YC-LEARNINGS:` | Unchanged |

- **Scope is a range or a menu.** On the calendar, the range is picked the same way as D3's. A day is a range of one.
- **The context names what's already covered:** which dishes are on a grocery list (D4), and which already have prep
  steps, in a menu's plan or the calendar's (D7). So the chat plans the gaps.
- **A planning token takes repeat returns,** as `.recipe` does (ADR-0061 D4).
- **Over MCP, each `stage_*` tool carries its own format,** so the prompt carries the context and the deliverables
  menu. The paste path still needs the formats in the prompt. This is the move ADR-0061 D6 deferred "until the
  contract moves into the MCP server's instructions".

### D7 — A calendar prep plan keyed by work day *(revises ADR-0034 Amendment 1)*

Amendment 1 keyed a calendar day's plan by the **service** date. This keys each step by the **day the work happens**,
so a date-based view can show today's work across everything (D8):

- A new synced table with `prepPlanSteps`' step fields (`session`, `task`, `serves`, `sourceDish`, `timeOfDay`, the
  make-ahead window, `completedAt`, `sortOrder`), a nullable `workDate` in place of `menuID` and `workDayOffset`, and no
  parent foreign key. `sourceDish` is a loose id to a `MealPlanItem`. Additive, and it needs a Production deploy.
- **One owner per step.** A range's prep writes only steps for loose dishes, or steps that serve no one dish. Dishes in
  a placed menu keep their steps in that menu's plan, which the range hand-off reads as context. A step that serves
  both ("stock for Christmas and the 27th") lives in whichever plan the chat files it in, with `serves` saying so.
- **Bring-in moves these steps** along with the dishes they serve (ADR-0063's noted consequence).
- Amendment 1's A2–A4 stand: one shared plan UI, the verb writes steps, existing make-ahead notes stay as notes.

### D8 — Prep across the calendar *(takes up ADR-0067's Deferred items)*

The calendar gets a **Prep** entry. Today's steps come from both the calendar plan (D7, by `workDate`) and every placed
menu whose work day is today (by `workDayOffset` through its placement). It's grouped by source, and checks write the
same `completedAt`. It uses ADR-0067's view, sectioning and done rule. This is ADR-0067's "Today across menus" and
"Calendar days", triggered now that a long visit and an occasion menu overlap.

### D9 — Order

1. **Before Christmas, one dispatch, no schema:** D2, D3, D4, D5.
2. **After:** D6–D8, with D7's Production deploy. *(Revised by Amendment 1-A2: dispatched now, after A1's fix.)* Its brief is written in a later plan PR, against how the first
   dispatch reads on device.

## Rejected

- **A stored range: a "stay", "trip" or "plan" record.** It would be a second container next to Menu, with its own
  owner, edits and sync. D1 gets the same use from a selection, and per-dish coverage (D4) keeps overlapping ranges
  safe.
- **A week-long menu for a long visit.** The calendar rows become read-only, and the occasion menu inside it is copied
  in and unplaced (see Context).
- **Recording coverage per range.** Ranges overlap and aren't stored. The dish is the unit that's bought for.
- **A stored "shopped" or "added" marker.** It's a synced field for state Jon said he doesn't need (D4).
- **Letting `stage_handoff_return` carry any new recipe.** Every hand-off type would need a new-recipe route. One tool
  that already does it is simpler (D5).

## Consequences

- No schema change before Christmas. D7 adds one synced table later.
- After a list's purchased items are cleared, its dishes read as not on a list, and a later range add offers them
  checked again.
- A menu added to groceries as a whole (no placement) marks its dishes on every placement of that menu. Old lists are
  usually cleared, so this rarely shows.
- `stage_recipe` can be called from a recipe hand-off chat too, where `YC-NEW-RECIPE:` also works. Both reach the same
  review.
- The calendar day's two hand-off buttons stay until D6 ships (Amendment 1).

## Amendment 1 — One list per meal, plan now, and the detail D6–D8 left open (2026-12-17)

Accepted on the merge of its plan PR. Origin: Jon, 2026-12-17, after using #579 on device. Dragging a calendar dish
"works okay", but every row doubles in height once the drag starts. And he would rather dogfood the planning hand-off
during Christmas week than after it.

### A1 — A calendar meal reorders as one list *(refines D2)*

D2's view gave every loose row its own one-row reorderable group, all sharing the meal's collection ID, so that menu
rows wouldn't drag. The reorder container opens a gap per group, which matches the doubling. Each meal is now one
reorderable list of its loose dishes, with the meal's menu dishes listed **after** it, not interleaved. Divider lines
move inside the rows, here and on the menu's Dishes list, so each dragged item is just its row. This replaces D2's "their
position among loose rows stays whatever `areMealPlanRowsInIncreasingOrder` gives" for the day agenda only. The
comparator doesn't change: it interleaves two unrelated `sortOrder` sequences, so the old position meant little.

### A2 — D6–D8 ship now *(revises D9)*

D9 put D6–D8 after Christmas, to be detailed against how D2–D5 read on device. Jon would rather find the rough edges
while he's actually planning a long visit, and rev quickly. The brief is detailed now and dispatched after A1's fix.

### A3 — A planning return over MCP is `stage_handoff_return` *(revises D6's last bullet)*

D6 had each `stage_*` tool carry its own format over MCP. That means new calendar staging tools and a second parser and
review for each deliverable. Instead, a planning chat finalizes over MCP the way a recipe hand-off does: the same
labeled text, through `stage_handoff_return`. New recipes still go through `stage_recipe` (D5). There is one parser
and one review for paste and MCP alike. The prompt carries every format, which the paste path needed anyway. If text
returns misparse in use, dedicated tools are the fallback.

### A4 — Calendar steps are edited in the Prep view, and their scope is fixed *(refines D7, revises ADR-0034 Amd 1-A2)*

- **Where they're edited.** ADR-0034 Amd 1-A2 shared Menu's `MenuPrepPlanSection` onto the day. Its separation from
  `PrepPlanStepRecord` and `MenuItemRowData` was never sized. D8's date view is where the work is seen and checked, so
  calendar steps are added, edited, deleted and reordered there, using Today's row and step editor. A menu's steps in
  that view stay check-only, with a link to their menu.
- **`workDate` is nil only for a step with a dish.** An undated step with no dish would belong to no day and no range.
- **Replace scope.** A range's prep return replaces the steps serving the range's loose dishes, plus the steps with no
  dish whose `workDate` is in the range. Survivors are content-matched, as Menu's replace does, so a two-device
  conflict behaves as Menu's does today.
- **Deleting a loose dish deletes its steps,** so no step is left serving nothing ([[no-dead-data]]). Moving a dish
  leaves its steps on their work days.

### A5 — Range learnings use an existing source

`Learning` is synced and keyed by `AIHandoffSourceType`, so a new `.calendarRange` value written there would reach
CloudKit in a shape older builds can't decode. A range's learnings attach to its first loose item (`.mealPlan`, which is
what a day hand-off anchors on today), or else to its first placed menu (`.menu`). A range with no dishes doesn't offer
`YC-LEARNINGS:`. `.calendarRange` lives only on the local `aiHandoffs` row.

### A6 — `YC-DISHES:` can name a library recipe; Ask keeps its note

- A dish block may start `Recipe: <exact title>`. It resolves case-insensitively against unarchived recipes. A title
  that doesn't match becomes a note, with a visible warning. Planning a week means scheduling recipes Jon already has,
  not only notes.
- ADR-0034 Amd 1-A3 had the calendar's **Ask** make-ahead verb write steps, too. It keeps writing its note for now,
  because converting its relative timings is a separate piece of work. Only the hand-off path moves.

