# Effort — A variation's rows stay where you put them

Status: Dispatched
Summary: Renaming an ingredient section no longer moves the ingredients a variation added there, and repairing a variation can't drop what you typed first. Variations store one more optional value. No schema change.

Takes `docs/bugs.md` **variation-section-rename** and **variation-repair-drops-edits**. Related:
[variation-editor-saves-what-changed](archive/variation-editor-saves-what-changed.md),
[ADR-0021](../decisions/ADR-0021-recipe-variations.md).

## Why

- **Rename:** `RecipeIngredientDelta.add` stores its section's name. Rename the section and the name matches nothing, so the line
  falls back to the recipe's first section. An inserted step already stores its section's ID.
- **Repair:** `RecipeVariationEditorModel.repairAnchor` resolves the variation again, which replaces the rows on screen and
  whatever you typed in them.

## Decisions

1. **`.add` gains an optional `sectionID`, and keeps `sectionName`.** The line goes to the section with that ID, else the one with
   that name, else the first. A missing section is still not an unresolved anchor.
2. **The stored data:** one optional key inside the `deltas` JSON. No column, migration or CloudKit deploy. Older builds ignore the key
   and read the name; if one saves that variation, the ID is dropped until the next backfill.
3. **The ID is written** when an edit is derived and when a chat proposal is kept as a variation. The model still writes only a name.
4. **Existing variations** get it from `backfillVariationAnchors`, which also refreshes the name after a rename. It writes only on a
   match: an unmatched or missing name is left alone, because a section may not have synced yet. `YesChefDataPasses.codeVersion` goes
   up, or the pass never runs again. Every pass is already safe to repeat.
5. **A line a past rename already moved isn't moved back.** Nothing records where it was.
6. **Merging two devices' edits** groups added lines by section ID and name.
7. **Copying a cookbook recipe** maps the ID to the copy's section, or drops it.
8. **The editor locks ingredient and step rows until every anchor is repaired.** Save is already blocked until then, and the anchors are
   known when the editor opens, so nothing typed can be lost. Name and note stay editable. The model refuses the edits too, not only
   the view. Carrying typed rows through a repair was the alternative: a second merge, for text nobody has to type first.

## Tests

Package: a rename (to another name, and to none) after the backfill; the backfill leaves an unmatched name alone and settles after one
write; a rename on another device while the editor is open; a line added to the second of two unnamed sections; a deleted section;
decoding in both directions between the old and new shapes; the cookbook copy.

App: rows refuse edits before the repair, and accept and save them after it.

**Verification:** `scripts/verify`.

**Done when:** the tests above pass and closeout has run. No device gate: the tests cover both fixes.

## Out of scope

- New operations. The vocabulary is closed (`docs/standing-guards.md`).
- Repairing an added line whose section was deleted.

## What the architect checked (2027-01-01)

A prototype of all of this passes the package tests for variations, cookbooks, data passes and the recipe editor. It becomes the PR.
