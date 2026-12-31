# Effort — The small editors save only what you changed

Status: Dispatched
Summary: Saving a dish, note, grocery item, menu, prep step or label you had open no longer undoes what another device changed meanwhile. Covers thirteen editors, eight more than the bug named. No schema change.

Takes `docs/bugs.md` **small-forms-stale**. Related: [recipe-editor-saves-what-changed](archive/recipe-editor-saves-what-changed.md)
(the same rule), [sync-write-guards](archive/sync-write-guards.md) (the tests that are waiting),
`AISettingsRepository.save(_:opened:in:now:)` (the shape to copy).

## Why

Each editor writes every field from the copy it opened with. A field another device changed meanwhile goes back to its old
value, and sync sends that out as the newest edit.

The bug named five editors. The architect checked every other one that saves more than one field, and eight more fail the same way:

| Editor | Write |
| --- | --- |
| Menu dish, menu note | `MenuRepository.updateRecipeItem`, `updateNoteItem` |
| Calendar dish, calendar note | `MealCalendarRepository.updateRecipeItem`, `updateNoteItem` |
| Grocery item, grocery list | `GroceryRepository.updateItem`, `updateList` |
| Pantry item | `PantryRepository.updateItem` |
| Menu (title, notes, days) | `MenuRepository.updateMenu`, `updateMenuDayCount` |
| Menu prep step, calendar prep step | `PrepPlanStepRepository.update`, `CalendarPrepRepository.update` |
| Serve With item | `RecipeServeWithRepository.update` |
| Label | `CategoryRepository.updateCategory` |
| Workbench log entry | `WorkbenchRepository.updateLogEntry` |

## Decisions

1. **Each write takes `opened`, the stored row the editor opened with, in place of its ID.** It isn't optional: a caller that
   forgets it must not compile. Each draft or context carries that row from the tap that opens the editor. Never re-read it at save.
2. **Inside the write, read the row as it is now and change only the fields that differ from `opened`.** Clean up the form's text
   first (trimmed, blank as `nil`), so an untouched blank field isn't an edit.
3. **If nothing differs from the row as it is now, write nothing,** not even `dateModified`.
4. **Some fields move together.** If you changed one, all of them come from the form:
   - **What a dish is:** kind, recipe and title. Changing the recipe, or switching between dish and note, counts.
   - **A grocery amount:** quantity text and unit. The parsed `quantity` is cleared only then.
   - **A pantry policy:** its three columns.
   - **A label's place:** group and parent.
5. **What follows from a field follows the merged row:**
   - A dish's `sortOrder` moves to the end only if its day or meal differs from the row as it is now. The same goes for a prep step's
     position and its day or time.
   - A grocery item's `canonicalName` changes only with its title. The aisle is learned only if you changed the aisle.
   - A dish's note ingredients are deleted only when you turned a note into a dish. Today any dish save deletes them.
   - "Is this recipe still in the library?" is checked only when you changed the recipe.
   - Serve With's `editedAt` is set only when the title or note changes.
6. **A note's ingredient lines merge like the recipe editor's.** `updateNoteItem` takes the edited and opened text and saves the lines
   itself, so the app makes one call. Untouched text writes nothing. Otherwise use `mergeText` from `RecipeEditorMerge.swift`
   (make it internal) with a newline separator, then `NoteIngredientRepository.save`.
7. **If the other device turned your note into a dish,** it stays a dish, with your notes, unless you changed the title or the
   ingredients. Then it's your note again, with all your ingredient lines. Without this rule the save throws `parentIsNotNote`.
8. `MenuDetailModel.commitDepositToNote` changes only the notes. It passes the row it already holds, with that row's ingredient text
   as both copies.
9. A row deleted elsewhere while its editor is open behaves as it does today.

## What the architect checked (2026-12-30)

On a throwaway prototype of the five editors in the bug:

- `openingAndSavingKeepsOtherDeviceChanges` passes for all five without `withKnownIssue`, and so does the rest of the package suite.
- D7 saves the note with both ingredient lines. Without the rule it throws.
- The other eight fail on `main`, on exactly the fields the other device changed: title and days (menu), title (grocery list, Serve
  With), title and policy (pantry), task (both prep steps), group (label), body (log entry).
- Not run: the merge in those eight, and the app target.

## Tests

- `SyncGuardTests.openingAndSavingKeepsOtherDeviceChanges`: remove `withKnownIssue`, pass the opened row, and add the eight editors.
- D3: opening and saving with no change leaves the row as it was, `dateModified` included.
- D4: you change a grocery unit while the quantity changes elsewhere → both come from your form.
- D5: notes saved on a dish another device moved → it keeps the new day and order. Notes saved on a dish whose recipe was archived
  → no error. A dish that became a note elsewhere keeps its ingredient lines when you save new notes.
- D6: a line added on each side → both are there.
- D7, both ways.
- App: one test per model that builds an editor context (`MenuLibraryModel`, `MealCalendarModel`, `GroceryLibraryModel`): open, change
  the row underneath, save, and both edits are there.

**Verification:** `scripts/verify`.

**Done when:** the tests above pass, no `withKnownIssue("small-forms-stale")` is left, and closeout has run. No device gate: the tests
cover the merge, and recipe-editor-saves-what-changed's gate covers two real devices.

## Out of scope

- The variation editor. It has a related problem with a different fix (`docs/bugs.md` **variation-editor-stale**).
- Editors that save one field (renames, guest notes, a learning).
- Telling you that something changed while you were editing.
