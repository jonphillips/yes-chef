# Effort — A make-ahead dish's groceries come on the Advance trip

Status: Designed
Summary: When a multi-day menu is split into two trips, the add sheet asks which menu day the Fresh trip is on
(default: the day before the last day with dishes; not saved). A line whose dish is needed before that day, by its
first prep work day or its own day, goes on the Advance list, even when the rest of that ingredient goes Fresh, and
reads "Needed Day N". No schema change.

Implements: [ADR-0068 Amendment 2](../decisions/ADR-0068-two-trip-grocery-split.md#amendment-2--a-make-ahead-dishs-groceries-come-on-the-advance-trip-2026-12-12)
(G1–G3). Read it first, then D1–D3 above it. Origin: Jon, 2026-12-12, after the Thanksgiving 2026 shop.

## Where things are (architect, 2026-12-12, `origin/main` 5f74701)

**Core (`YesChefPackage/Sources/YesChefCore/`)**
- `GroceryTrip.swift`: `GroceryTrip` (`advance`, `fresh`), `GroceryTripAssignment` (D3's table),
  `GroceryTripRule.defaultTrip` (line 38) and `GroceryTripRepository.trips(forCanonicalNames:in:)` (line 56). Both
  are keyed by canonical name.
- `GroceryIngredientChoice.swift`: a choice is a recipe, a section and a line. It doesn't know its menu dish.
- `MenuPrepPlan.swift`: `PrepPlanStepRecord` has `sourceDish: MenuItem.ID?` and `workDayOffset: Int?` (line 20).
  `PrepPlanStepRepository.steps(for:in:)` reads them.
- `Models.swift`: `MenuItem` has `dayOffset`, and `MenuPlacement` (line 407) has `startDate`, for the weekday labels.

**App (`YesChefApp/`)**
- `GroceryModels.swift`: `GroceryIngredientSelectionContext.Source` (line 981) has `.menu(id)` and
  `.menuDay(id, dayOffset:)`. `GroceryLibraryModel.groceryTrips(for:)` (line 108) loads trips by canonical name.
- `GroceryViews.swift`: `GroceryIngredientSelectionView` (line 924) holds the split in view `@State`
  (`isSplitIntoTrips`, `tripByCanonicalName`, `switchedCanonicalNames`) and passes `tripByCanonicalName` to
  `confirmIngredientSelectionButtonTapped`. The section with the trip tags starts at line 1028.

**Real data to test against:** Thanksgiving Week 2026 (eight days, dinner on Day 5). Its dishes needed early include
Cranberry-Orange Sauce and Currant And Pine Nut Relish (Day 1), Our Favorite Turkey Gravy (Day 2), and Pumpkin Pie
and the turkey (Day 3). Its dinners include Beef Bulgogi on Day 2, with prep on Day 1.

## Build

1. **Core: the needed-by day.** A pure function that takes a menu's dishes and prep steps and gives each recipe dish
   its needed-by day (G1): the earliest `workDayOffset` among steps whose `sourceDish` is the dish, or the dish's own
   `dayOffset`. When a recipe is on the menu more than once, its lines are needed by the earliest of those days. Also
   the default Fresh day (G2): the day before the last day with a recipe dish, never before Day 1. Neither function
   applies to a one-day menu.
2. **Core: trips per line.** Given each line's canonical name, its needed-by day, the Fresh day, and today's trips by
   canonical name, return a trip **per line**: Advance when the needed-by day is before the Fresh day (G3), otherwise
   the canonical-name trip, as now. Also report which lines were placed by their day.
3. **Writing two lists.** Wherever the sheet's Add now writes "— Advance" and "— Fresh" by canonical name, it takes
   the per-line trips. One ingredient can now have a line on each list. Pantry thresholds use the ingredient's full
   amount, as now. A D3 switch is written only for an ingredient the user moved that wasn't placed by its day.
4. **The sheet.** Move the split state (`isSplitIntoTrips`, the trips, the switches, and now the Fresh day) out of
   `GroceryIngredientSelectionView` and into a small `@Observable @MainActor` model the view owns (guardrail 2),
   so the new rule is testable. For `.menu` and `.menuDay` sources of a menu with more than one day: **Fresh trip on**,
   a picker of the menu's days, under the toggle. Weekday and date come from `MenuPlacement` when there is one. A
   line placed by its day reads "Needed Day N" next to its tag. Changing the Fresh day re-places the lines; switches
   the user made on lines that weren't placed by day are kept.
5. **Help.** The How Groceries Work page's paragraph on splitting gains one sentence: lines a dish needs before the
   Fresh trip go on Advance. Mind `GroceryTripTests`' 1,800-character cap on that page.

## Tests

- **Needed-by days** on a fixture shaped like Thanksgiving Week: a dish with dated steps, one without steps, one
  whose steps have no `workDayOffset`, and a recipe on two days. A one-day menu returns nothing.
- **The default Fresh day:** an eight-day menu with dinner on Day 5 → Day 4; a menu whose only dishes are on Day 1 →
  Day 1.
- **Per-line trips:** cream for a Day-3 pie and cream for a Day-5 dish, with the Fresh trip on Day 4 → one line on
  each list. A remembered switch to Fresh doesn't move the pie's line. Onion for the Day-5 dish stays Advance under D2.
- **Writing:** the two lists get their lines, the merge happens within each list, and no switch is written for a
  day-placed line.
- **The sheet model:** changing the Fresh day re-places lines and keeps the user's other switches.

## Verify

`scripts/check-drift.sh`, the generic iOS build, and `YesChefTests` on a simulator (`docs/verification.md`): the
sheet's state moves into a model.

## Done when

- The tests above pass; closeout per ADR-0005 D16 marks Amendment 2 built.
- **Jon's device gate**, on the iPad: open Thanksgiving Week 2026 → Groceries → Add Ingredients for the menu → **Split
  into two trips** → **Fresh trip on** reads Day 4 · Wed Nov 25. Cranberry sauce, the relish, the gravy, the pie and
  the bulgogi have their lines on Advance with "Needed Day …". An ingredient used by both an early and a late dish has
  a line on each side. Set the Fresh trip to Day 2 → fewer lines are on Advance. Cancel.
