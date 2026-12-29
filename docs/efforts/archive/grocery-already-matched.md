# Effort — Matching grocery items sit together, and you can combine them

Status: Ready
Summary: Grocery items sort by the matched ingredient, so "large red onion" and "thinly sliced red onion" are neighbours. **Same As…** shows items that already match, and tapping one combines them into one line ("½ cup + 1") even when the amounts can't be added. No schema change.

Origin: Jon, 2026-12-28: *"I am consistently not seeing the other item in the list. Maybe that means they are already
matched somehow? But if so, they should be next to each other in the list."* His pairs: large red onion and thinly
sliced red onion; medium shallots and finely chopped shallots. One slice, one PR.

Decisions: [ADR-0069 Amendment 2](../../decisions/ADR-0069-ingredient-name-fixes.md#amendment-2--matching-items-sit-together-and-can-be-combined-2026-12-28)
(B1–B6). Read it first, then Amendment 1 (A1–A4).

## Where things are (architect, 2026-12-28, `origin/main` 389008b)

**Core (`YesChefPackage/Sources/YesChefCore/`)**
- `GroceryCore.swift`: `GrocerySameAsCandidates`; `GroceryItemListRequest` and `areGroceryItemRowsInIncreasingOrder`;
  `addOrConsolidateGeneratedItem` (a draft folds into an item); `deleteGroceryItemSources` and `generatedMeasure`
  (the amount after a share is removed).
- `GroceryRepository+Editing.swift`: both `canConsolidate`s, `merge(_:into:)`, `consolidate`, `moveItems`, `sameAs`,
  `updateItem`.
- `Measure.swift` (`merged(with:)`), `IngredientParser.swift` (`QuantityParser`), `GroceryRapidAddItem.swift`.
- `AppHelp.swift`: `AppHelpPage.groceries`.

**App (`YesChefApp/`)**: `SameAsPickerSheet` in `IngredientNameFixViews.swift`, presented from
`AppDestinationPresentation.swift`; `confirmSameAsButtonTapped` in `GroceryNameFixModel.swift`.

## Build

1. **Sort (B1).** `GroceryItemListRequest` loads the name fixes and works out each row's fixed key once, before
   sorting. Order: list, unchecked first, fixed key (the title when there's no key) by `localizedStandardCompare`, then
   title, `sortOrder`, id. The store-area sections and the plain-text list keep the order they're given.
2. **`GroceryAmount` (B3).** A new Core value type: a list of parts, each a `Measure` or text that couldn't be read.
   - **Read** from an item's or a draft's `quantity`, `quantityText` and `unit`. A `quantity` is one measure. Without
     one, text with a unit is one part, and text without a unit splits on `" + "`. A range ("2–3") stays text. No
     quantity and no text is no parts, even if there's a unit.
   - **Add:** each measure goes into the first part it can be added to (`Measure.merged`), or becomes a new part. Text is
     always a new part.
   - **Write:** one measure is stored as today, in all three columns. One text is `quantityText`. Two or more parts are
     joined with `" + "` in `quantityText`, with `quantity` and `unit` nil. Parts with a unit come first and a plain
     count comes after them, so it's "½ cup + 1", never "1 + ½ cup", which reads as 1½ cups. Unreadable text goes last.
   - An item is **combined** when it has no `quantity` and no `unit` and its text reads as two or more parts.
3. **Merging.** `merge(_:into:)` and `addOrConsolidateGeneratedItem` add amounts through `GroceryAmount`. If the incoming
   side has no parts, leave the survivor's three columns alone. Both `canConsolidate`s also return true when the keys
   match and either item is combined (B4). Everything else about A1 stays, so amounts that can't be added still
   don't merge by themselves.
4. **Combine (B2, B3).** `GroceryRepository.combine(itemID:targetItemID:in:now:)`. Both items must be unchecked, on the
   same list and have the same fixed key; otherwise it changes nothing. The target survives and keeps its id and area.
   Notes follow A2. If the titles differ, ignoring case, its title becomes the fixed key ("red onion") and
   `canonicalName` follows the title.
   It saves no name fix.
5. **A typed amount stays with its share (B5).** `GroceryItemSource` has no amount, so a typed "2 red onions" would lose
   its 2 when a recipe's share is removed later. When a merge involves an uncombined item with amount text whose only
   source is `.custom`, write that source's `ingredientText` as amount, unit and title. No screen shows that field for
   a grocery source today.
6. **Removing a share (B5).** Replace `generatedMeasure` with each remaining source's `GroceryAmount`:
   - A recipe or note line gives what generation added: build it with `GroceryGeneratedItemDraft` at the source's scale.
     `generatedMeasure` uses a range's lower number, where generation used the upper one.
   - A `.custom` source gives the amount `GroceryRapidAddItem(line:)` reads from its `ingredientText`.
   - If every source has an amount, the item gets the total. If one doesn't, a combined item gets the total of the rest,
     and any other item is left blank, as today.
7. **Editing (B6).** `updateItem` clears `quantity` only when the amount text or the unit changed. Today changing the
   aisle, title or notes clears it too, and the item never merges again.
8. **Same As… (B2).** A pure function beside `GrocerySameAsCandidates.rows` returns the rows it leaves out as twins.
   - The sheet shows them under **Already Matched**, between **Matching** and **Same As**, with the amount and area line.
     Footer: `The app already knows these are the same. Tap one to combine them, even if the amounts don't add up.`
   - Tapping one calls a new model method that runs `combine` and closes the sheet, the same way as
     `confirmSameAsButtonTapped`. The tapped item is the target.
   - A checked-off twin, or any twin when the item itself is checked off, isn't tappable and says `Checked off`.
   - **Nothing Else to Match** shows only when both lists are empty.
9. **Help.** In `AppHelpPage.groceries`, under Merging, replace the first two bullets. The page has to stay within its
   1,900-character test; this comes to 1,900.
   - `Matching ingredients merge when units allow, ignoring notes and areas.`
   - `**Same As…** teaches synonyms (see **Name Fixes**) or combines items that already match.`

## What the architect checked (2026-12-28)

On a throwaway prototype of steps 1–7 in Core, since removed:

- Jon's red onion pair plus radishes: the onions sorted together, after the radishes. Combined, they were one line
  with both sources. A third recipe's 2 tablespoons joined it and made the ½ cup ⅝. Consolidate List took in a typed "2".
- Removing the recipes' shares one at a time left the right amount each time, and the typed 2 was still there at the end.
- The package suite passed except one test, `deletingSourceClearsLegacyIncompatibleQuantityInsteadOfLeavingStaleTotal`
  (`MeasureTests`). It expects a blank amount when the remaining cups and pounds can't be added. Change it to
  expect both parts. That is step 6 working.
- Not run: the app target, the sheet, and "plain counts last", which was decided after seeing "1 + ⅝ cup" in the output.

## Tests

`YesChefCoreTests`:
- **Sort:** Jon's two pairs come out together among other produce; a name fix moves an item beside its target; checked
  items still come last.
- **`GroceryAmount`:** reading back what it wrote gives the same parts, for fractions, mixed numbers, a unit it doesn't
  know, a range and "a few"; plain counts come after units; "1.5" with unit "cup" is one part.
- **Combine:** the red onion pair gives one item titled "red onion" with "½ cup + 1", both sources, and the target's id
  and area. Equal titles are kept. Two amounts that can be added give an ordinary item. A checked item, another list, or
  different keys change nothing.
- **Afterwards:** a third recipe joins the combined item, through generation, Consolidate List and moving items. Two
  uncombined items whose units can't be added still don't merge.
- **Removing a share:** each recipe in turn, and a typed amount that survives; removing a range's neighbour keeps the
  upper number.
- **Editing:** changing only the aisle keeps `quantity`, and the next recipe still adds up. Changing the amount clears it.
  Saving a combined item with a new note keeps it combined.
- **Already matched:** twins appear there and not under Same As; checked ones are marked.
- Help stays within its cap and names Same As….

`YesChefTests`: the new model method combines the two rows and closes the sheet; a failure shows the error.

**Verification:** `scripts/verify`.

**Done when:** the tests above pass, and closeout has run.

## Out of scope

- Typed items ("2 lemons") merging with a recipe's by themselves. They don't today, and Already Matched covers it by hand.
- Matching items in different store areas. They stay in their own areas; Already Matched shows both.
- Undo for a combine. Removing one recipe's share is the way back, as for any merge.
- `docs/bugs.md` **small-forms-stale**, which is also in `updateItem`. Step 7 doesn't fix it.

## Device gate (Jon)

- **grocery-already-matched:** (feel) TestFlight, iPhone or iPad. Open the grocery list with large red onion and thinly sliced red onion → they're next to each other. Long-press one → Same As… → tap the other under Already Matched → one "red onion" line with both amounts and both recipes under it, and the amount reads clearly.
