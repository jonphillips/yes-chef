# Effort — The variation editor saves only what you changed

Status: Dispatched
Summary: Saving a variation you had open no longer undoes what another device changed meanwhile, in the recipe or in the variation. Covers the editor and saving a chat's changes to a variation. No schema change.

Takes `docs/bugs.md` **variation-editor-stale**. Related: [small-forms-save-what-changed](archive/small-forms-save-what-changed.md)
and [recipe-editor-saves-what-changed](archive/recipe-editor-saves-what-changed.md) (the same rule),
[ADR-0021](../decisions/ADR-0021-recipe-variations.md) (Amd1-D1: operations are derived from the edited recipe, never authored).

## Why

`RecipeRepository.saveEditedVariation` compares the copy on screen with the recipe **as it is now**. So whatever another device
changed in the recipe since you opened the editor looks like your edit:

| Changed elsewhere | What Save does today |
| --- | --- |
| "1 egg" → "2 eggs" | the variation swaps it back to "1 egg" |
| A new line, "salt" | the variation removes it |
| Lines reordered | Save refuses, and offers Split Off |
| The variation's name, note or operations | all overwritten |

`HandoffReviewCoordinator.saveScopedVariationButtonTapped` calls the same function, and its review can stay open for a long time.

## Decisions

1. **`saveEditedVariation` takes `opened: OpenedRecipeVariation` in place of the ID:** the stored variation, and the recipe
   (`RecipeDetailData`) it was applied to. It isn't optional, and the old signature goes. Never re-read either at save.
2. **Your edit is the difference between two derivations on the opened recipe:** `derivingVariation` of the opened variation, and of
   the edited copy. Whether the edit can be kept in a variation is judged there too, so a change elsewhere never causes a Split Off.
3. **If those two are equal, `deltas` isn't touched.** Compare payloads, never `Data`: the JSON key order isn't stable.
4. **Otherwise merge your edit into the stored operations.** Derive the stored variation on the opened recipe as well, so all three
   use the same rows and section names. Then:
   - **Ingredient lines:** one operation per line ID (remove, substitute or scale). Yours if you changed it, otherwise the stored one.
   - **Steps:** the same, one per step ID. Replace and remove are two states of one step, so a merge never leaves both.
   - **Added ingredients:** merged as a list for each section name.
   - **Inserted steps:** merged as a list for each anchor and section.
   - **The list merge** is the one inside `mergeText`. Split it out to take `[String]`. Don't join step text with a separator, because a
     step can contain newlines.
5. **An inserted step whose anchor ends up removed moves to the nearest earlier step that stays** (or to the head), after that
   step's own inserts. Without this it vanishes: `applyingStepStructuralOps` drops an insert after a removed step and reports nothing.
6. **Stored operations on rows the opened recipe doesn't have are carried over as they are.** Then `backfillingAnchors` runs against the
   recipe as it is now. An operation whose row was deleted elsewhere stays, and shows the repair notice, as it does today.
7. **Name and note** are each written only if they differ from the opened ones, cleaned up the way they are now.
8. **If nothing differs from the stored variation, write nothing,** not even `dateModified`.
9. **The editor model** keeps one `opened` value, set where `hasLoaded` is set. After an anchor repair, `opened` takes the repaired
   `deltas` and the recipe they were applied to, and **keeps its first name and note**. Otherwise a name changed elsewhere would look
   like your edit.
10. **The chat review** carries one optional `OpenedRecipeVariation` in `RecipeAdjustmentReviewState`, in place of `variationID`,
    `variationName` and `variationNote`. The name is never an edit. The note is one only when the proposal has a method note.

## What the architect checked (2027-01-01)

On a throwaway prototype in `YesChefCore`:

- Each row of the table above happens on `main`, except the overwritten operations, which follow from the code.
- With D1–D8, all of them keep both sides, and the 89 variation, recipe-editor and small-editor tests pass.
- Both devices editing one variation: you remove step B and add an ingredient, they insert a step after B, change the egg line and add
  an ingredient. Everything is kept, and their step lands after step A (D5).
- Not run: the app target, and D9 and D10.

## Tests

Package:

- `SyncGuardTests.openingAndSavingKeepsOtherDeviceChanges`: add the variation. Elsewhere changes its name and one line; you change its note and another line.
- A recipe line changed, added and reordered elsewhere while you change another line → each is there, and the edit is representable.
- D3 and D8: save with no change, on a variation holding a `.scale` operation → the stored row is identical.
- D4: both devices edit one variation, as in the architect's check. Also: they remove a step you rewrote → your text stays. A multi-line
  inserted step survives the merge whole.
- D5: both ways round (you remove the anchor; they do).
- D6: they add a recipe line and substitute it in the variation → your save keeps the substitution.

App (`YesChefAppTests`):

- The editor model: open, change the recipe and the variation's name underneath, edit a line, save → both sides are there.
- D9: the name changes elsewhere, you repair an anchor and save → the new name stays.
- D10: a chat review saved after the recipe changed underneath → both sides are there.

**Verification:** `scripts/verify`.

**Done when:** the tests above pass and closeout has run. No device gate: the tests cover the merge.

## Out of scope

- **Split Off.** The new recipe is what was on your screen, as today.
- New operations. The vocabulary is closed (`docs/standing-guards.md`).
- `docs/bugs.md` **variation-section-rename** and **variation-repair-drops-edits**, both found while briefing this.
- Telling you that something changed while you were editing.
