# Effort — Calendar reorder, range groceries, and "on a list"

Status: Dispatched
Summary: Before Christmas, with no schema change: drag a day's calendar dishes into order; add a range of calendar
days (loose dishes and placed-menu dishes) to groceries with the two-trip split and a Fresh-trip date; show which
dishes are already on a grocery list and start those unchecked; and let ChatGPT stage a new recipe from any hand-off
chat.

Implements: [ADR-0073](../../decisions/ADR-0073-the-calendar-plans-by-range.md) D2–D5. Read it first. Origin: Jon,
2026-12-16, planning Christmas week on the calendar. **No persistent model change.** Four slices, one PR, built in
order. S4 builds on S3's sheet; S1 and S2 stand alone. If one blocks, ask in the PR and carry on with the others.

## Where things are (architect, 2026-12-16, `origin/main` 9a6d064)

**Core (`YesChefPackage/Sources/YesChefCore/`)**
- `MealCalendarCore.swift`: `MealCalendarProjection.rows(in:)` (line 106) builds loose rows and `projectedMenuRows`;
  `areMealPlanRowsInIncreasingOrder` (line 586) orders a slot by `sortOrder`, loose rows before menu rows on a tie.
  `MealCalendarRepository.updateRecipeItem` / `updateNoteItem` (lines 462, 490) show how a slot move renumbers
  (`nextSortOrder`, line 537).
- `MenuCore.swift`: `MenuRepository.reorderItems` (line 674) is the pattern for a multi-item drop with a destination.
- `GroceryRepository+Generation.swift`: `addMealPlanRows` (line 106) already files a placed-menu row under its placement
  (`origin = .menuPlacement`) and a loose row under `.calendarItem`. `addMenu` writes `origin = .menu` with no placement.
- `GroceryTripPlanning.swift`: `neededByDayOffsets(menu:dishes:prepSteps:)` (line 29), `defaultFreshDayOffset` (line 51)
  and `placements(...)` (line 60), all in menu-day offsets.
- `Models.swift`: `GroceryItemSource` (line 543): `mealPlanItemID`, `menuItemID`, `menuPlacementID`, `scheduledDate`.
- `GroceryCore.swift`: `clearPurchasedItems` (line 324) deletes items, and their sources cascade (`Schema.swift` 411).
- `AppHelp.swift`: `AppHelpPage.groceries` (line 58), "How Groceries Work".
- `ChatAccessServerInstructions.swift`: the server instructions text.

**MCP (`YesChefMCP/Sources/YesChefMCPServer/`)**
- `YesChefMCPServer.swift`: `stage_recipe`'s description (line 341), and `stage_handoff_return`'s nearby.

**App (`YesChefApp/`)**
- `MealCalendarViews.swift`: `MealCalendarDayAgendaView` (line 326) and `MealPlanSlotSection` (line 970), whose rows
  are a plain `VStack`; `MealCalendarWeekDaySection` (line 750).
- `MealCalendarMealPlanItemRow.swift`: `MealPlanItemRowView`.
- `MenuDetailSections.swift`: the menu Dishes `reorderContainer` (line 138) and `.reorderable(collectionID:)` (line 308),
  the shape to copy.
- `MealCalendarDayHeader.swift`: the day's `⋯` menu, **Add Day to Groceries** (line 57).
- `MealCalendarModels.swift`: `onAddDayToGroceries` (line 48), `canAddSelectedDayToGroceries` (line 118).
- `GroceryModels.swift`: `selectMealRowsButtonTapped` (line 343) builds the sheet; the add switch (line 628).
- `GroceryViews.swift`: `GrocerySourceMenu` (line 175), the **Add Ingredients** menu with the date entry.
- `GroceryIngredientSelectionContext.swift` (`Source`, line 20), `GroceryIngredientSelectionModel.swift` (the
  `freshDayOffset` trip model, line 22) and `GroceryIngredientSelectionView.swift` (the **Fresh trip on** picker,
  line 105; `canSplitIntoTrips`, line 167).

## S1 — A new recipe goes through `stage_recipe` from any chat (D5)

1. `stage_recipe`'s description: drop "Only for a conversation with no `YC-HANDOFF:` line". Say instead that it stages
   any new standalone recipe, including from a hand-off chat whose prompt doesn't list `YC-NEW-RECIPE:`, and keep the
   `stage_recipe_return` sentence.
2. `ChatAccessServerInstructions.text`: replace "In a `YC-HANDOFF:` chat, finalize with `stage_handoff_return`" with
   one sentence carrying both rules: a hand-off chat finalizes its own deliverables with `stage_handoff_return`, and a
   new recipe the hand-off doesn't list goes through `stage_recipe`. **Keep the first 512 characters standing alone**
   (ADR-0060 Amd 1-D4): the existing tests check the opening. Check the total length doesn't grow by more than a
   sentence.
3. `docs/CHATGPT-SETUP.md` § Staging a recipe: the sentence "With the plugin on, a hand-off pasted into any chat
   returns through `stage_handoff_return`" gains "; a new recipe from that chat is staged with `stage_recipe`".
4. **Tests:** update the instruction tests in `ChatAccessInboxTests` and `YesChefMCPTests` for the new wording; add one
   that the instructions mention `stage_recipe` alongside `YC-HANDOFF`. Don't touch `AIHandoffReturnContract`.

## S2 — Drag a day's dishes into order (D2)

1. **Core:** `MealCalendarRepository.reorderItems(itemIDs:destinationDay:destinationSlot:before:in:now:)`, modeled on
   `MenuRepository.reorderItems`. It takes loose item ids only (throw on an unknown id), sets `mealSlot` to the
   destination for moved items, and rewrites `sortOrder` 0…n for the destination slot's **loose** items in the new
   order. When items leave a slot, renumber the source slot too. `before` is a loose item id or nil (end). Touch
   `dateModified` only on rows whose slot or order changed. Same day only: `destinationDay` must equal the items' day.
2. **Menu rows in a mixed slot.** They aren't draggable and aren't valid `before` targets. When the drop lands before a
   menu row, the view passes the next loose row after it, or nil. Their position among loose rows stays whatever
   `areMealPlanRowsInIncreasingOrder` gives. Don't change that comparator.
3. **View:** `MealPlanSlotSection`'s rows get `.reorderable(collectionID: mealSlot)` on loose rows, and the day agenda's
   slot stack gets `.reorderContainer(for: MealPlanItemRowData.self, in: MealPlanItemSlot.self)`, calling a new
   `MealCalendarModel.reorderItems(...)`. Day agenda only; the week list and grids don't reorder.
4. **Tests (Core):** reorder three loose dinner rows; move one from Lunch to the top of Dinner (both slots renumbered,
   `mealSlot` changed); a slot with a projected menu row keeps the menu row and reorders the loose ones; a menu item id
   throws; a moved row's `dateModified` changes and an untouched one's doesn't.

## S3 — Groceries for a range of days (D3)

1. **Source.** Replace `Source.mealPlanRows([MealPlanItem.ID])` with `Source.calendarRange(from: Date, to: Date)`.
   The sheet reads the range's rows from `MealCalendarProjection` (loose and projected), recipe kind with a recipe
   only. A one-day add is from = to. The add switch calls `addMealPlanRows` with those rows, unchanged.
2. **Pickers.** For `.calendarRange`, the sheet shows **From** and **To** date pickers above the lines. To can't be
   before From; the span is capped at 31 days (clamp To, don't alert). A change reloads the choices and resets the
   trip model. Title: the range ("Dec 19 – Dec 27"), or the date when it's one day.
3. **Needed by, in dates.** Add a Core function beside `neededByDayOffsets` that works on a range: for each recipe in
   the range, the earliest of (a loose dish's date; a placed-menu dish's earliest dated prep step for that dish mapped
   through `MenuPlacementDay` to a date, or its own date when it has none). Return day offsets from From, so
   `placements(...)` and the trip model are reused as they are. Key by recipe, as the menu version does.
4. **Fresh trip on** lists the range's dates ("Wed Dec 23"), defaulting to the day before the last date with a recipe
   dish, or the first date when that's From. Shown only when split is on and the range is longer than one day.
5. **Trip name.** With split on, a **Trip name** text field, defaulting to the range title. Lists are "*name* —
   Advance" / "*name* — Fresh", reusing an existing list with exactly that title (the menu path's rule). Without split,
   the add goes to the selected list, as now.
6. **Entry points.** The day `⋯` item becomes **Add Days to Groceries…** (same glyph), opening the sheet with from = to
   = the selected day. `GrocerySourceMenu`'s date entry opens the same. `onAddDayToGroceries` passes the selected date,
   not rows. Delete the row-passing path.
7. **Tests (Core):** the needed-by function: a loose dish on Dec 20; a placed two-day menu on Dec 24 whose dish has a
   prep step with `workDayOffset` −1 (Dec 23); the same recipe on Dec 22 and Dec 27 (earliest wins); a menu whose placement
   starts before From contributes only its in-range days. **App tests:** a range sheet over two days with one loose and
   one menu dish adds both, with the right source origins; split with a Fresh day of Dec 23 puts a Dec 22 dish's lines
   on Advance.

## S4 — "On a list" (D4)

1. **Core read:** `GroceryCoverage` (pure), given the range's rows and the `groceryItemSources` that name them, returns
   for each dish whether it's on a list and the list titles. Match rules are ADR-0073 D4's: `mealPlanItemID` for a loose
   dish; `menuItemID` plus the same `menuPlacementID`, or a source with no placement, for a menu dish. One query for the
   range, not one per dish.
2. **Calendar rows:** `MealPlanItemRowView` shows `AppSymbol.groceries`, small and secondary, on a dish that's on a list,
   on the day agenda and the week list. The calendar model gets coverage from an observed fetch (guardrail 1), so the
   glyph appears when an add finishes, without a reload.
3. **The sheet:** lines whose dish is on a list start unchecked, in an **Already on a list** section placed after the
   trip sections and before **Skipped Pantry Staples**, each headed "*Dish* · *List title*". Checking one moves it into
   the normal flow. Applies to range sources only; menu and recipe sources are unchanged.
4. **Help:** How Groceries Work gains one bullet: "**Add Days to Groceries** takes every recipe in a range of days,
   including menu dishes. Dishes already on a list start unchecked under **Already on a list**, and show a cart on the
   calendar. Clearing purchased items clears the cart." Respect the help-label guard (ADR-0066 D5).
5. **Tests (Core):** a loose dish added → covered; its list's purchased items cleared → not covered; a menu dish added
   through its placement → covered on that placement and not on another placement of the same menu; a menu added as a
   whole (`.menu`, no placement) → covered; a dish with all lines deselected at add time → not covered.

## Verify

`scripts/check-drift.sh`, the generic iOS build, `swift test` for the package and for `YesChefMCP`, and `YesChefTests`
([`verification.md`](../../verification.md)). Then reinstall the helper per `CHATGPT-SETUP.md` § After a helper update;
note in the PR if Codex can't, and the architect does it on merge.

## Done when

- The tests above pass. Closeout per ADR-0005 D16 marks ADR-0073 D2–D5 built.
- **Jon's device gate**, iPad then iPhone, after the helper reinstall: on the calendar, open Thu Dec 24 → drag the
  potatoes above the pork → the order holds after switching days and on the iPhone. **⋯ › Add Days to Groceries…** →
  From Dec 19, To Dec 27 → both loose dishes and the Christmas menu's dishes are listed → turn on **Split into two
  trips**, Fresh trip on Wed Dec 23, Trip name "Christmas" → Add → "Christmas — Advance" and "Christmas — Fresh" exist,
  and the Dec 24 dishes show a cart glyph. Add Dec 22–28 → the Dec 22–27 dishes are under **Already on a list**,
  unchecked. In ChatGPT, from a calendar Complement hand-off chat, ask for a new recipe → it's staged with
  `stage_recipe` and appears under **From Chat** in Create Recipe.
