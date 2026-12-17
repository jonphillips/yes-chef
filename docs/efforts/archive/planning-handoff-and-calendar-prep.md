# Effort — One planning hand-off, a calendar prep plan, and Prep across the calendar

Status: Ready
Summary: For Christmas week. A range of calendar days, or a menu, gets one **Hand off** whose return can carry new
recipes, dishes, prep steps and learnings. Calendar prep steps get a synced table keyed by work day. A calendar
**Prep** view shows a day's work from the calendar and from placed menus together, and that's also where calendar
steps are edited. One new synced table, which needs a Production deploy.

Implements: [ADR-0073](../../decisions/ADR-0073-the-calendar-plans-by-range.md) D6–D8, as amended by its Amendment 1
(A2–A6). Read both first, then [ADR-0061](../../decisions/ADR-0061-one-recipe-handoff.md) (the pattern) and
[ADR-0067](../../decisions/ADR-0067-todays-prep.md) (the view being extended). Origin: Jon, 2026-12-17: "I'd rather dogfood it
when I'm in the thick of things; we can rev it quickly." **Persistent model change** (S1): one new synced table,
`calendarPrepSteps`, authorized by ADR-0073 D7 on this brief's merge, plus two columns on the local-only
`aiHandoffs` table. Four slices, one PR, built in order. S4 is the menu half. If the PR runs long, mark it ready
after S3 and say so; S4 becomes the next dispatch.

## Where things are (architect, 2026-12-17, `origin/main` 9c47d24)

**Core (`YesChefPackage/Sources/YesChefCore/`)**
- `Schema.swift`: `prepPlanSteps` (line 829, plus later `ALTER`s at 1288–1311) is the column set to copy; `aiHandoffs`
  (line 767) is local-only. `CloudSync.swift`: the synced table lists (lines 78 and 396).
- `MenuPrepPlan.swift`: `PrepPlanStepRecord` (line 10), `PrepPlanStep` (105), `MenuPrepPlan.editableReviewText` /
  `parsingEditableReviewText(dayCount:)` (208, 234; `Day N · session:` headers, days −6…dayCount),
  `PrepPlanStepRepository.replace` (667; content-matched survivors keep their ids and `completedAt`),
  `PrepPlanDishMatcher` (806).
- `MenuPrepPlanBands.swift`: `PrepPlanProgress.doneStepIDs` (124), `TodayPrepLayout.make` (182) and its sections.
- `AIHandoff.swift`: `AIHandoffSourceType` (62), `AIHandoffTaskType` (72, `acceptsRepeatReturns`),
  `AIHandoffToken.DeliverableFormat` (460), `AIHandoffReview` (786; `.recipeItems` is the composite to copy),
  `AIHandoffReturn.menuComplement(from:dayCount:)` (875), `Learning` (168; **synced**, keyed by `AIHandoffSourceType`).
- `AIHandoffContext.swift`: the recipe hand-off's labeled-deliverables prompt (line 74); `MealPlanHandoffContext`
  (280) with its per-row `serialized()`.
- `AIHandoffIntentImport.swift`: `menuReview` (142), `labeledRecipeReview` (248; the label splitter), `mealPlanReview`
  (313).
- `MenuChatContext.swift`: the menu prep prompt (`prepPrompt`, line 196), `scoped(toDayOffset:)` (83).
- `MealCalendarCore.swift`: `addRecipeItem` (351), `addNoteItem` (407), `addComplementItem` (436), `deleteItem` (569),
  `MealCalendarProjection.rows(in:)`. `MenuCore.swift`: `MenuRepository.addComplementItem` (462).
- `MenuBringIn.swift`: `bringIn` (258). `GroceryCalendarRange.swift`: `GroceryCoverage` (47).
- `MealPlanMakeAheadStrategy.swift`: `addMakeAheadStrategyNote` (280), still used by Ask (see Not in this dispatch).

**App (`YesChefApp/`)**
- `AppIntents/HandoffIntents.swift`: `HandoffExportSource` (140), its metadata (≈200), and the prompt builders per
  source (590–710). `AppIntents/HandoffEntities.swift`: the Shortcuts `HandoffSource` (185).
- `HandoffInAppTransport.swift`: `HandoffMenuActions` (379), the two-door menu being retired.
- `HandoffReviewCoordinator.swift`: review items and commits; `commitLearnings` (≈440).
- `MealCalendarViews.swift`: the week card's hand-off menu (line 911). `MealCalendarDayHeader.swift`: Cook these and
  the day `⋯`. `GroceryCalendarRangeModel.swift` and the D3 sheet's From/To pickers.
- `MenuViews.swift`: the menu toolbar's Prep button and `HandoffMenu` (lines 213–242). `MenuDetailSections.swift`: the
  menu day's two-door menu (line 276).
- `TodayPrepView.swift`: the view and its row, check and editor (`PrepPlanStepEditorDraft`) to reuse.

## S1 — The calendar prep table (Core)

1. **Migration (append; shipped migrations are frozen):** `calendarPrepSteps`: `id` (TEXT PK, the house default),
   `workDate` (TEXT, nullable, a start-of-day date), `sortOrder` INTEGER NOT NULL, `session` TEXT NOT NULL, `task` TEXT
   NOT NULL, `serves` TEXT, `makeAheadWindow` TEXT, `timeOfDay` INTEGER, `sourceDish` TEXT (a loose `MealPlanItem` id,
   **no foreign key**), `completedAt` TEXT. STRICT. Index on (`workDate`, `sortOrder`). Add `CalendarPrepStep` to both
   synced table lists and its fields to `cloudkit-expected-fields.txt`.
2. **One rule the type keeps:** `workDate` is nil only when `sourceDish` is set (Amendment 1-A4). The repository refuses
   anything else; the parser gives such a step the range's first date.
3. **`CalendarPrepRepository`**, modeled on `PrepPlanStepRepository`: `create`, `update` (column-targeted),
   `delete`, `setCompleted`, `reorder` within one `workDate`, `steps(from:to:)` (the steps with a `workDate` in the
   range, plus undated steps whose dish is dated in it), and `replace(_:from:to:looseItemIDs:)`. **Replace scope**
   (Amendment 1-A4): the steps whose `sourceDish` is one of `looseItemIDs`, plus the steps with no dish (or a dish that
   no longer exists) whose `workDate` is in the range. Survivors are content-matched as `PrepPlanStepRepository.replace`
   does, so an unchanged step keeps its id and `completedAt`.
4. **Deleting a loose item** (`MealCalendarRepository.deleteItem` and any bulk delete) deletes the calendar steps whose
   `sourceDish` is that item, in the same write. Moving an item leaves its steps where they are.
5. **Bring-in moves steps** (ADR-0063): in `bringIn`, each calendar step whose `sourceDish` is a brought-in item
   becomes a `prepPlanSteps` row on the target menu: `sourceDish` is the new `MenuItem` id, and `workDayOffset` is its
   `workDate` minus the placement's start, or nil when undated. It keeps `completedAt` and is removed from
   `calendarPrepSteps`. Same write.
6. **Hand-off rows (local, no sync):** append a migration adding `rangeStart` and `rangeEnd` (TEXT, nullable) to
   `aiHandoffs`, and add `AIHandoffSourceType.calendarRange` and `AIHandoffTaskType.planning` (title "Plan",
   `acceptsRepeatReturns` true). A range hand-off's `sourceID` is its own id.
7. **Tests:** replace keeps a matched step's id and `completedAt`; replace leaves steps outside the scope (another
   range's dish, an unattached step dated outside the range) alone; the nil-`workDate` rule; deleting an item deletes its
   steps; bring-in moves a dated and an undated step with the right `workDayOffset` and `completedAt`, and leaves
   another item's step alone.

## S2 — The planning hand-off for a range of days (Core + App)

1. **Prompt (Core):** a `CalendarRangeHandoffContext(from:to:rows:…)` beside `MealPlanHandoffContext`. Its context lists
   the days as `Day N = Thu Dec 24` (Day 1 = From), then each day's dishes by meal using `MealPlanHandoffContext`'s
   per-row lines, plus, per dish:
   - "On a grocery list" when `GroceryCoverage` says so (D4).
   - "Has prep steps" when the calendar plan has a step for it.
   - For a placed-menu dish, "From the menu *Title*; its prep is in that menu's plan", with that menu's steps for the
     dish listed read-only.
   - The meal's guests, when it has any.

   Then the calendar plan's existing steps in the range, in `editableReviewText` form. Use `bounded()`.
2. **The deliverables menu** follows the recipe hand-off's wording ("return only the deliverables requested … prefix
   each with its label"):
   - `YC-NEW-RECIPE:`: as the recipe hand-off says it, standing alone. Add: "Over the Yes Chef tools, stage each new
     recipe with `stage_recipe` instead."
   - `YC-DISHES:`: blank-line-separated blocks. The first line is `Recipe: <exact library title>` or
     `Note: <dish name>`, the second is `Day N - <Meal slot>`, and an optional third line holds a short note. Recipes
     come from the library tools; anything else is a note.
   - `YC-PREP:`: the menu prep plan's format, with `Day N · <session>:` headers (Day 0 and below for work before the
     range), `- task → serves`, and optional `Keeps:` and `Time:` lines. Reuse `MenuChatContext`'s make-ahead and
     time-of-day guidance text; don't copy it. It returns the **whole** plan for the range's loose dishes and
     unattached work, and leaves menu dishes to their menus.
   - `YC-LEARNINGS:`: unchanged. Omit it from the menu when the range has no dishes (Amendment 1-A5).
3. **Export (App):** `HandoffExportSource.calendarRange(from: Date, to: Date)` makes a `.planning` /
   `.calendarRange` row with `rangeStart` and `rangeEnd`. The title is "Plan: Dec 19 – Dec 27", or the date for one
   day.
4. **Import (Core):** a `planningReview` for `.planning` with the recipe splitter (factor `labeledRecipeReview`'s
   block split into a shared function; don't copy it). It returns `.planningItems(handoffID:items:)`:
   - `YC-NEW-RECIPE:` must stand alone → `.recipeNew`, as for recipes.
   - `YC-DISHES:` → `.calendarDishes`. Each block resolves to a date and slot. A `Recipe:` title matches the library
     exactly (case-insensitive, archived excluded); one that doesn't match becomes a note, with a visible review warning
     (data rule 5). A `Day N` outside the range is unparsed and shown.
   - `YC-PREP:` → `.calendarPrep`, parsed with `parsingEditableReviewText(dayCount: range length)`, days mapped to
     dates. `PrepPlanDishMatcher` runs against the range's **loose** rows. A step that matches a menu dish is kept
     unattached, with an advisory note naming the menu. The review shows how many existing steps it replaces.
   - `YC-LEARNINGS:` → a learnings item. Unlabeled or unknown blocks are unfiled text, as for recipes.
5. **Review and commit (App):** dishes go through `addRecipeItem` / `addNoteItem` on each date and slot, appended to
   the slot. Prep goes through `CalendarPrepRepository.replace` for the range. Learnings go through `commitLearnings`
   with the anchor from Amendment 1-A5: `.mealPlan` and the range's first loose item, else `.menu` and the first placed
   menu. **Never** `.calendarRange`.
6. **Entry points.**
   - The day header's `⋯` gains **Hand off Days…**, which opens a small sheet with the D3 From/To pickers (from = to =
     the selected day, the 31-day cap, the same clamp) and **Copy Prompt**. It also gains **Paste Hand-off**, routed by
     token as every paste is.
   - The week card's two-door menu (`MealCalendarViews.swift`, line 911) becomes **Hand off this day** and **Paste**.
   - The Shortcuts `.mealPlan` entity exports a one-day `.calendarRange` for its item's date.
   - The calendar stops minting `.mealPlanMakeAheadStrategy` and `.mealPlanComplement`. Their tokens already out still
     import: keep `mealPlanReview` and its commits.
7. **Tests (Core):**
   - The prompt for a three-day range with a loose dish on a grocery list, a placed-menu dish with menu steps, and an
     existing calendar step names each, as described above.
   - The splitter: a return with dishes, prep and learnings gives three items. A `Recipe:` title matching an archived
     recipe becomes a note with a warning. `Day 4` in a three-day range is unparsed.
   - Prep `Day 0 · Evening` maps to the day before From. A step matching a menu dish stays unattached.
   - `YC-NEW-RECIPE:` with another block is refused.
   - Learnings anchor to `.mealPlan`, or to `.menu` when the range has only menu dishes; no `Learning` is written
     with `.calendarRange`.
   - A second return on the same token imports.

## S3 — Prep across the calendar, where calendar steps are edited (D8)

1. **Core layout:** `CalendarPrepLayout.make(date:calendarSteps:menus:loose rows:…)`, beside `TodayPrepLayout`. Each
   step gets a date: a calendar step's `workDate`, or a placed menu's step at placement start + `workDayOffset`. Do this
   for every placement within 7 days either side of the date.
2. **Sections, as `TodayPrepLayout` does for one menu:**
   - **Still open · *date***: undone steps from the 7 days before.
   - **Today**: the selected date. For a past or future date, the title is that date.
   - **Get ahead**: undated steps whose dish is dated in the next 7 days, and Flexible steps from a menu placed in
     that window.
   - **Tomorrow.**

   Within each section, group by source: the calendar first, then each menu by placement start, with the menu's title
   as a subheading. **Done:** a calendar step is done when `completedAt` is set. A menu step uses
   `PrepPlanProgress.doneStepIDs` for its menu.
3. **View:** `CalendarPrepView` with its own `@Observable @MainActor` model and observed fetches (guardrail 1),
   presented full screen like `TodayPrepFullScreenCover`. Reuse `TodayPrepView`'s row and check control. Don't copy
   them: lift them out of `TodayPrepView` if they're private.
   - Checking writes `completedAt` on whichever table owns the step.
   - **Calendar steps** can be edited, deleted and moved up or down within their date through the existing
     `PrepPlanStepEditorDraft` editor. An **Add Step** button adds one on the shown date.
   - **Menu steps** are check-only, with a link to their menu, just as menu rows on the calendar are read-only.
4. **Entry:** a **Prep** button on the day header beside Cook these (`flame.gauge.open`, as the menu toolbar has it),
   always shown, since an empty day is where you add a step. It opens on the selected date, with previous/next-day
   arrows in the view.
5. **No help page change** (the calendar has none). The view's empty state says: "No prep for this day. Add a step, or
   use **⋯ › Hand off Days…** to plan it." Respect the help-label guard (ADR-0066 D5) for the control names it uses.
6. **Tests (Core):** a calendar step on Dec 23 and a placed menu's step on Dec 23 both land in Today for Dec 23, grouped
   calendar first. An undone Dec 22 step is Still open on Dec 23; a done one isn't. A menu step's done state follows
   `PrepPlanProgress` across two placements. An undated step for a Dec 26 dish is in Get ahead on Dec 23.

## S4 — A menu's hand-off becomes the planning hand-off

1. **Menu scope:** `.planning` with `sourceType .menu` (and `dayOffset` for a menu day). The prompt is the menu's
   context (`scoped(toDayOffset:)` for a day) and the same four labels:
   - `YC-DISHES:` uses `Day N - <Meal slot>` in menu days.
   - `YC-PREP:` is the menu's existing prep format and refine/regenerate rule, unchanged.
2. **Import:** `YC-DISHES:` → the existing `.menuComplement` review. `Recipe:` lines resolve as in S2 and become recipe
   `MenuItem`s; `Note:` lines become notes, as now. `YC-PREP:` → the existing `.menuPrepPlan` review. `YC-NEW-RECIPE:`
   and `YC-LEARNINGS:` work as in S2, with learnings on the menu.
3. **Entry points:** the menu toolbar's `HandoffMenu` keeps **Menu** and **Fresh prep plan** (now `.planning` with
   refine and regenerate) and **Recipe capture request**. The menu day's two-door menu becomes **Hand off this day** and
   **Paste**. Delete `HandoffMenuActions` once nothing uses it. The menu stops minting `.prepPlan` and `.menuComplement`;
   their tokens still import.
4. **Tests (Core):** a menu return with dishes and prep gives a complement item and a prep-plan item. A `Recipe:` line
   becomes a recipe item. A menu-day return's dishes land on that day.

## Not in this dispatch

- **Ask's calendar make-ahead verb** keeps writing its note through `addMakeAheadStrategyNote` (Amendment 1-A6).
- **New MCP `stage_*` tools.** A planning return over MCP is `stage_handoff_return` with the same labeled text
  (Amendment 1-A3). No server or instruction change, so no helper reinstall.
- **Converting old make-ahead notes** (ADR-0034 Amd 1-A4 stands).

## Verify

`scripts/check-drift.sh` (it checks `cloudkit-expected-fields.txt`), the generic iOS build, `swift test` for the
package, and `YesChefTests` ([`verification.md`](../../verification.md)).

## Done when

- The tests above pass. Closeout per ADR-0005 D16 marks ADR-0073 D6–D8 and Amendment 1-A2…A6 built, and appends:
  - a **Held** line for the `calendarPrepSteps` schema deploy, modeled on the guests one: the architect imports the
    record type to Development with `cktool`, Jon deploys it to Production in the Console, and no TestFlight build with
    this PR uploads before that;
  - the device gate below.
- **Jon's device gate**, iPad then iPhone, after the deploy:
  1. On the calendar, **⋯ › Hand off Days…**, From Dec 22 to Dec 27, then **Copy Prompt**. In ChatGPT, plan the week,
     with one new recipe, a few dishes and a prep plan.
  2. Finalize. The new recipe is under **From Chat** in Create Recipe. The return's review shows the dishes on their
     dates and the prep steps.
  3. Accept. The dishes are on the calendar, and **Prep** on Dec 23 shows the calendar's steps for that day and the
     Christmas menu's steps for that day, under its title.
  4. Check one step. It's checked on the iPhone, too.
  5. Add a step by hand in **Prep**, then delete a dish that has steps: its steps go.
  6. In the Christmas menu, use the toolbar's hand-off menu, **Menu**, and paste a return with a dish and prep. Both
     land in the menu.
