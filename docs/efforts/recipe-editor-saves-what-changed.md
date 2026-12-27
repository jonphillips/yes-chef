# Effort — The recipe editor saves only what you changed

Status: Ready
Summary: Saving a recipe you had open no longer deletes an ingredient, step or note another device added meanwhile, or undoes its favorite. A one-time repair puts back the 15 star ratings and 9 total times that editing erased before #608. No schema change.

Takes `docs/bugs.md` **open-editor-stale** and **lost-ratings-unrepaired**. After
[two-devices-one-row](archive/two-devices-one-row.md), which changes how a source is saved and sets up the two-device tests.
Related: [2026-12-24 bug hunt](../reviews/2026-12-24-bug-hunt.md), galavant's `forms-save-what-changed` (the same rule,
shipped in galavant #305), [recipe-editor-section-grain](archive/recipe-editor-section-grain.md), #608.

## Why

`RecipeRepository.save(draft:)` compares the draft with the rows as they are now. A row that arrived while the editor was
open isn't in the draft, so the save deletes it. A field changed elsewhere is in the draft with its old value, so the
save puts it back, and sync sends that out as the newest edit.

## Decisions

1. **Pass the opened copy.** `save(draft:opened:…)` takes the draft the editor opened with, `nil` for a new recipe.
   `RecipeEditorModel` passes `baselineDraft` when it has a `recipeID`.
2. **Start from the rows as they are now and lay your edits over them,** inside the write. A pure function in Core,
   `RecipeEditorDraft.merging(draft, opened:, current:)`, where `current` is `RecipeEditorDraft(detail:)` of the row just
   read. The rest of `save` then runs on the result. A field somebody forgets to list then loses your edit at once, on
   the device in your hand, and never silently reverts someone else's.
3. **Fields.** One you changed takes the draft's value. The rest keep the row's, including `originalSnapshot` and
   `dateCreated`. The total-time rule from #608 needs no change: compare the merged times with the row's.
4. **The source moves together.** If any of its seven fields changed, all seven come from the draft.
5. **Labels merge as adds and removes** of `selectedCategoryIDs`. Pending photos and "remove hero" are actions, so they
   come from the draft.
6. **Lists merge row by row:** sections, ingredient lines, steps and note paragraphs. If you didn't touch the list, take
   the current one. If nobody else did, take yours. Otherwise take your list and order, drop rows removed elsewhere that
   you left alone, and insert rows added elsewhere after the row they follow there.
   - Sections and ingredient lines are matched by ID. Read a section's lines from its text, matched to `lineDrafts` as
     `reconcileIngredientLines` does. A line you retyped already has a new ID, so a line in both copies takes the row's
     text.
   - Steps and note paragraphs have no IDs in the draft. Match them by text, telling repeats apart.
   - **Nothing typed or added is dropped.** If you both changed the same line, both versions stay. A section one side
     removed stays if the other added to it, holding only what was added.
   - A line you moved to another section appears once, where you put it.
7. **Write only rows that differ.** Skip the upsert of a line, step, section or note equal to the stored one. Today every
   save re-sends every row of the recipe. A kept note keeps its `dateModified`.
8. A recipe deleted elsewhere while the editor is open behaves as it does today. Don't add handling.

### The repair

9. **A new data pass, "values lost to editing",** in `YesChefDataPasses`, before "sync repair", which must stay last.
   Raise `codeVersion`. It fills only what the evidence proves:
   - **Rating:** the row has none, and its `originalSnapshot` has one.
   - **Total time:** the row's total equals prep + cook (no value counts as 0), prep and cook both equal the snapshot's,
     and the snapshot has a different total above 0.
   - Skip a snapshot whose `recipe.id` isn't the row's: that's a cookbook copy.
   - Update only that column, not `dateModified`. Log the two counts.
10. **It's safe to run on both devices, and again.** Both write the same value, and a second run finds nothing. No screen
    sets or clears a rating, or edits a saved total, so an empty rating is never a choice. Say so in a comment: whoever
    adds a rating control removes this pass.

## What the architect checked (2026-12-26)

On a throwaway prototype:

- `savingAnOpenEditor…` fails on `main`, and passes once it hands over the opened copy.
- Passing too: adds and removes on both sides of one list, a section removed on either side while the other added to it,
  a line moved here and retyped there, and #608's rating and total-time tests. With nothing changed elsewhere, a merged
  save gives the same recipe as today's.
- **The repair, on a copy of the newest backup** (2026-12-25, 2,274 recipes): 15 ratings, 3 of them archived, and 9 total
  times. A second run changed nothing. It took 1.6 s in a debug build on the Mac.
- Not run: the app target, the merge through `RecipeEditorModel`, and D7 for sections and notes.

## Tests

- From the review: `savingAnOpenEditor…`, passing the opened copy.
- `merging`, in Core: each case in D6; a change to one source field against another field changed elsewhere; a label added
  here and one removed there; rating, scale and cover photo changed elsewhere survive.
- **No forgotten field:** merge a fully edited draft over a blank opened copy and row, and an unedited draft over a full
  row. Both give the full one. Use `Mirror` to check that the full fixture differs from a blank draft in every property,
  so a new field fails this test until it's handled.
- An unrelated save writes no line, step, section or note (a temporary `AFTER UPDATE` trigger, as #558's tests use).
- Two devices (`TwoDeviceSyncTests`): the iPad's editor is open, the iPhone adds an ingredient, the iPad saves a new
  title → both have both.
- The repair: each rule in D9, both ways round, and a second run that writes nothing.
- App: `RecipeEditorModel` opened, the row changed underneath, then saved.

**Verification:** `scripts/verify`.

**Done when:** the tests above pass, and closeout has run.

## Out of scope

- The smaller editors, which have the same gap (`docs/bugs.md` **small-forms-stale**).
- Telling you that something changed while you were editing.
- Recipes with no snapshot (60 of 2,274). Nothing records what they lost.

## Device gate (Jon)

- **recipe-editor-saves-what-changed:** (risk) TestFlight on the iPad and iPhone, both on this build. On the iPad, open a recipe's editor and leave it open. On the iPhone, add an ingredient to that recipe and favorite it → wait a minute → on the iPad, change the title and Save → both devices show the new title, the ingredient and the favorite. In Power Browser, "Rating 1 or more" finds more recipes than before the update, with the same count on both devices.
