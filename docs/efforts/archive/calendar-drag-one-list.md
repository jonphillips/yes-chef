# Effort — A calendar meal reorders as one list

Status: Ready
Summary: Fix the calendar day's drag-to-reorder, where every row doubles in height once a drag starts. Each meal
becomes one reorderable list of its loose dishes, with the meal's menu dishes listed after them, and divider lines
move inside the rows. No schema change.

Implements: [ADR-0073](../../decisions/ADR-0073-the-calendar-plans-by-range.md) D2 as amended by Amendment 1-A1. Origin: Jon,
2026-12-17, on device: dragging a dish on the calendar day "works okay", but rows double in height as soon as the drag
starts, so the drop target is hard to find. **No persistent model change.** One slice, one PR.

## Why it happens (architect's read, not verified on device)

`MealPlanSlotSection` (`YesChefApp/MealCalendarViews.swift`, line 1004) wraps **each** loose row in its own
`ForEach([row]) { … }.reorderable(collectionID: mealSlot)`. That gives a meal N one-row reorderable groups that share
a collection ID, with menu rows and `Divider`s between them. Apple's shape is one `ForEach` per collection
(`swiftui-whats-new-27` › `reorderable.md` § Sections and multiple collections), and the system opens a drop gap for
each reorderable group. That fits "every row doubles". It was split that way so that menu rows wouldn't drag
(ADR-0073 D2).

The menu Dishes list (`MenuDetailSections.swift`, line 293) already has one `ForEach` per day. But there each element
is the row **plus** its `Divider`, so the lifted item and its gap include the divider line.

## S1 — One list per meal

1. **The slot's rows split in two, in display order.** First the loose rows (`!row.isFromMenu`), then the menu rows,
   each part keeping its order from `model.rows(on:mealSlot:)`. Don't change `areMealPlanRowsInIncreasingOrder`. Only
   the day agenda splits them. The week list and grids keep the comparator's order.
2. **Loose rows:** one `ForEach(looseRows) { rowContent($0) }.reorderable(collectionID: mealSlot)` per slot, only when
   `isReorderable`. **Menu rows:** a plain `ForEach` after it. Delete the `ForEach([row])` wrapper.
3. **Dividers go inside the row.** Each element is a single view: the row with
   `.overlay(alignment: .bottom) { Divider().padding(.leading, 72) }` when it isn't the slot's last row, across both
   parts. No `Divider` sits between elements. Do the same in `MenuDaySection`'s `ForEach` (`.padding(.leading, 44)`).
4. **The model doesn't change.** `MealCalendarModel.reorderItems` (`MealCalendarModels.swift`, line 742) already maps
   a `before` to the next loose row and refuses menu rows. With menu rows outside the reorderable list, `before` is
   always a loose row or `.end`.
5. **No help change.** `AppHelp` doesn't describe drag or the order within a meal.

**Tests:** an App test that the day agenda's slot partition puts loose rows before menu rows and keeps each part's
order, for a slot where the comparator interleaves them. If the partition is a pure function, put it in Core and test it
there. No UI automation.

## Verify

`scripts/check-drift.sh`, the generic iOS build, `swift test` for the package, and `YesChefTests`
([`verification.md`](../../verification.md)).

## Done when

- The test above passes. Closeout per ADR-0005 D16 marks ADR-0073 Amendment 1-A1 built.
- **Jon's device gate**, on the iPad: open a calendar day with three loose dinner dishes and a placed menu's dish in
  the same dinner. Start dragging the middle dish: the rows keep their height, and one gap opens where the dish would
  land. Drop it first: the order holds after switching days, and the menu dish is still listed last and doesn't drag.
  In a menu, drag a dish within a day: the gap is the row's height, with no extra divider line.
