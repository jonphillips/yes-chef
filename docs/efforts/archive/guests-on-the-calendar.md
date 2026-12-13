# Effort — Guests on the calendar

Status: Dispatched
Summary: You can record who came to a calendar meal (a day plus a slot) by picking guests from a list or typing a new
name. A Guests screen, reached from the calendar toolbar, lists each guest's meals newest first, with the dishes served,
including placed menus. Two new synced tables, `guests` and `mealGuests`, which need a Production deploy before the
build.

Implements: [ADR-0072](../../decisions/ADR-0072-guests-on-the-calendar.md) (D1–D6). Read it first. Origin: Jon,
2026-12-13, after having Beth and Tony over for dinner on Sat Dec 12. **Persistent model change, authorized by
ADR-0072 once this plan merges.** Two slices: S1 (Core) and S2 (UI), in one PR or two.

## Where things are (architect, 2026-12-13, `origin/main` 0e67826)

**Core (`YesChefPackage/Sources/YesChefCore/`)**
- `Models.swift`: `MealPlanItem` (line 243, `scheduledDate`, `mealSlot`) and `MealPlanItemSlot` (around line 297).
  `MenuPlacement` is at line 406.
- `MealCalendarCore.swift`: `MenuPlacementDay` (line 72) is the shared day arithmetic. `MealCalendarRequest` (line 97)
  builds the calendar's rows: manual rows from line 138, then `projectedMenuRows` (line 169). The repository's
  `addRecipeItem` (line 345) shows how a day is passed in.
- `DeterministicID.swift`: the `uuidV5` pattern. Add `mealGuest(guestID:day:mealSlot:)`.
- `Schema.swift`: append the migration after the last one ("Add ingredient name fixes", line 1313).
- `CloudSync.swift`: add both types to **both** table lists (around lines 73 and 357, near `MealPlanItem`), and bump
  `declaredSchemaVersion` (63 at this commit) by one on top of whatever main has when you branch. Backup copies the
  whole store, so it needs nothing.
- Pattern to copy for a small synced table: `GroceryTrip.swift` (`GroceryTripAssignment` and its repository).

**App (`YesChefApp/`)**
- `MealCalendarModels.swift`: `MealCalendarModel`, its `Destination` (line 13) and its `@Fetch(MealCalendarRequest())`.
- `MealCalendarViews.swift`: `MealCalendarNavigationToolbar` (line 258, the trailing group: Today, AI, Add);
  `MealCalendarDayAgendaView` (line 314) and its `occupiedMealSlots` (line 322); `MealCalendarWeekDaySection` (line 737);
  the month and week cells (lines 784 and 833); `MealPlanSlotSection` (line 954).
- `AppSymbol.swift`: add `guest` (`person.2`).

**Repo root:** `cloudkit-expected-fields.txt`, the `testflight` gate's field list.

## S1 — Core: guests, attendance, and a guest's history

1. **Tables** (ADR-0072 D1, D2). `@Table("guests") Guest`: `id`, `name`, `notes: String?`, `dateCreated`,
   `dateModified`. `@Table("mealGuests") MealGuest`: `id`, `guestID`, `day: Date`, `mealSlot: MealPlanItemSlot`,
   `dateCreated`. One migration, "Create guests", adds both as `STRICT` tables shaped like `groceryTripAssignments`,
   with `mealGuests.guestID` a `REFERENCES guests(id) ON DELETE CASCADE`. No other indexes but an ordinary
   (non-unique) one on `mealGuests(guestID)`. Register both for sync and add their fields to
   `cloudkit-expected-fields.txt` in sorted position.
2. **`GuestRepository`**, pure functions over an explicit `Database` (guardrail 2):
   - `normalizedName(_:)`: trimmed, inner whitespace collapsed, case-folded. Used for matching only; the stored name
     is the trimmed text as typed.
   - `addGuest(named:in:now:uuid:) -> Guest.ID`: returns the existing guest when the normalized name matches (D3),
     otherwise inserts one. An empty name throws.
   - `rename(_:to:in:now:)`: throws when another guest has that normalized name. `updateNotes`, `delete`.
   - `setGuests(_ guestIDs: Set<Guest.ID>, day:mealSlot:in:now:)`: writes the meal's guests as a set. Inserts use the
     deterministic id; removals delete. The day is normalized to the start of the local day before anything else.
   - `convergeDuplicateNames(in:now:)`, called at the start of every write above (D3): survivor by `dateCreated`,
     then `id.uuidString`; rewrite each loser's attendance to the survivor; append differing notes; delete the losers.
     Comment the delete site: it relies on foreign keys being on for the cascade.
3. **Reads**, non-mutating (law 3, last bullet):
   - `GuestListRequest(search:)`: guests grouped by normalized name (lowest survivor wins the display), each with its
     meal count and most recent past meal day, ordered by most recent visit then name. Search is a case-insensitive
     substring of the name.
   - `MealGuestsRequest` (or a field on the calendar's fetch): guest names per day and slot, for the agenda line and
     the cell glyph.
   - `GuestHistoryRequest(guestID:)`: each attended meal (day, slot, the other guests' names) with the calendar rows
     for that day and slot, split into upcoming and past against `@Dependency(\.date.now)`'s day. **Extract** the
     row-building in `MealCalendarRequest` (manual rows plus `projectedMenuRows`) into one internal function both
     requests call, so neither copies the other (D5).

### S1 tests
- Adding "beth " when "Beth" exists returns Beth. Renaming Tony to "beth" throws.
- `setGuests` twice with the same set leaves one row per guest; removing Tony deletes only Tony's row; a day passed in
  at 7 pm lands on that day's start.
- **Seeded duplicates:** two "Beth" rows with different `dateCreated`, each on a different meal, one with notes.
  The next write leaves one Beth with both meals and the notes, on every device order (swap the insertion order).
  `GuestListRequest` shows one Beth before any write, and writes nothing.
- **History:** a fixture with Beth and Tony on Sat Dec 12 2026 dinner (two calendar recipes and a note), Beth on a
  dinner inside a placed two-day menu, and Beth on a future lunch with nothing planned. Beth's history has one upcoming
  meal with no dishes, and two past meals, newest first: Dec 12 with "Tony" and three rows, and the menu dinner with the
  menu's dishes for that day only. A dish moved to another day after the fact doesn't appear (D2).
- Deleting Beth removes her attendance rows and nothing on the calendar.
- The migration: both tables exist, and both are in the sync table list. Follow the existing schema tests and the
  expected-fields test.

## S2 — UI: the sheet, the agenda line, and the Guests screen

1. **The guest sheet** (D4), driven by a small `@Observable @MainActor` model the calendar model presents through a new
   `Destination` case (no `isShowing` flags). Meal picker (default Dinner, or the day's only occupied slot), the chosen
   guests as removable chips, a search field, and the matching guests below. When no guest's name matches the search
   exactly (normalized), the first row is **Add "<text>" as a guest**. Cancel / Done; Done calls `setGuests`.
2. **Entry points:** **Guests…** in the calendar's Add menu, with the `guest` glyph; and on the day agenda, a line under
   each slot section that has guests, "With Beth, Tony", that opens the sheet on that meal. `occupiedMealSlots` includes
   slots with guests but no dishes. The week list's day sections get the same line.
3. **The cell glyph:** month and week cells show `AppSymbol.guest`, small and secondary, on a day with any guests.
4. **The Guests screen** (D5): a **Guests** button in the calendar's trailing toolbar group, after Today (that group
   then has four items). It opens a searchable list of guests, rows reading `Beth · 6 meals · Dec 12`. A row opens the
   guest's page: the name (tap to rename, with the rename error shown inline), notes (multi-line, saved on Done or
   when leaving), **Upcoming** and **Past**. Each meal row reads `Sat, Dec 12 · Dinner · with Tony`, with its dishes
   under it; a recipe dish opens the recipe, a menu dish shows its menu's title. Rows have no buttons; **Delete Guest**
   is in the page's toolbar and confirms with "Removes Beth from 6 meals. The dishes stay on the calendar."
   On iPhone it pushes; on iPad it can be a sheet or a push, whichever the calendar's navigation already does for a
   detail. Note which in the PR.
5. **Help:** the calendar has no help page. Don't add one for this.

### S2 tests (`YesChefTests`)
- The sheet model: searching "be" lists Beth; typing "Bethany" offers Add; Done with Beth and a new "Bethany" writes two
  attendance rows and one new guest.
- The agenda's occupied slots include a slot that has only guests.
- Deleting from the guest page's model removes the guest and leaves the calendar rows.

## Verify

`scripts/check-drift.sh`, the generic iOS build, `swift test` for the package, and `YesChefTests` on a simulator
([`verification.md`](../../verification.md)): S2 adds model code in `YesChefApp/`.

## Done when

- The tests above pass. Closeout per ADR-0005 D16 marks ADR-0072 built.
- **Gate, before any TestFlight upload:** the `guests` and `mealGuests` record types and their fields are in
  Production. The architect imports them to Development with `cktool`, and Jon deploys them in the Console. It's
  already a **Held** line in `device-passes.md`.
- **Jon's device gate**, iPad then iPhone: on the calendar, select Sat Dec 12 → **Add › Guests…** → Dinner → type
  "Beth", **Add "Beth" as a guest**, then "Tony" the same way → Done. The dinner section reads "With Beth, Tony", and
  Dec 12's cell shows the guest glyph. Add Beth to a dinner next week with nothing planned; that day shows the line and
  no dishes. Open **Guests** → Beth: next week's dinner is under Upcoming, Dec 12's dishes are under Past and open
  their recipes. Add a note to Tony. On the iPhone, the same guests, meals and note are there after sync.
