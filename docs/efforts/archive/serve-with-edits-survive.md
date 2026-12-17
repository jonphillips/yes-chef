# Effort — An edited Serve With suggestion survives regeneration

Status: Ready
Summary: Editing a suggested Serve With side records the edit in a new nullable `editedAt` column, and regenerating
Serve With keeps that row instead of deleting it. One new synced column, which needs a Production deploy.

Implements: [ADR-0062 Amendment 1](../../decisions/ADR-0062-serve-with-recipe-links.md#amendment-1--an-edited-suggestion-survives-regeneration-2026-12-17).
Read it, and ADR-0062 D4 (the linked-row rule this extends). Origin: Jon decided on 2026-11-15 that an edit protects the
row. On 2026-12-17 he chose the column over flipping `provenance`. **Persistent model change**, explained below. One
slice, one PR.

## The model change

- **What changes:** `recipeServeWith` gains `editedAt`, a nullable date stored like `dateModified` (`TEXT`), through a
  new appended migration (`ALTER TABLE "recipeServeWith" ADD COLUMN "editedAt" TEXT`). `RecipeServeWith` gains
  `editedAt: Date?`, defaulting to `nil` in its `init`. The model follows the precedent of ADR-0062's `linkedRecipeID`
  (migration "Add Serve With recipe link").
- **Existing data:** untouched. Every row starts `nil`, and nothing is backfilled. A recipe bundle, backup, or
  `originalSnapshot` written before this decodes with `editedAt == nil`: the synthesized `Codable` reads a missing
  optional as `nil`.
- **Sync:** one new CloudKit field, `recipeServeWith editedAt` and its `sqlitedata_icloud_userModificationTime_editedAt`.
  Add both to `cloudkit-expected-fields.txt` in the slice. The architect imports them to Development at review, and Jon
  deploys them to Production before any TestFlight build of this PR (jon-platform `persistence-and-sync.md` § Adding a
  synced table or column).
- **Simpler alternatives, rejected:** see the amendment.

## S1

1. **Record the edit.** `RecipeServeWithRepository.update` (`RecipeEnrichment.swift`, about line 612) sets
   `editedAt = now` when the row's `provenance` is `.model` and the title or the note actually differs from the stored
   value. A save with no change doesn't set it. `setLink` and `reorder` never set it. Nothing clears it.
2. **Keep the edited row.** In `replaceModelSuggestions` (about line 568), an edited row is treated as a linked row
   already is: it's a match candidate by title (before the `.model` title-and-note match), and the final delete loop
   skips it. So regeneration never deletes an edited row, and a returned suggestion with the edited row's current
   title doesn't add a duplicate. Update the doc comment to say so.
3. **Carry it everywhere a row is copied.** The cookbook copy (`RecipeRepository+CookbookCopy.swift`, about line 221)
   builds rows field by field: pass `editedAt` through. Check every other `RecipeServeWith(` init call the same way
   (`grep -rn "RecipeServeWith(" YesChefPackage/Sources YesChefApp`). Recipe clone, bundles and backup carry it through
   `Codable`.
4. **Show it.** `RecipePlaybookView.swift` (about line 534) labels a row "Hand-authored" or "Suggested". An edited
   row reads "Suggested, edited" and keeps the sparkles symbol.

The model, hand-off prompts and return contract don't change. Suggestions stay text (ADR-0062 D5).

## Tests (Core)

- Editing a `.model` row's title sets `editedAt`. Saving the same title and note leaves it `nil`. Editing a
  hand-authored row, linking, and reordering leave it `nil`.
- `replaceModelSuggestions` with suggestions that leave out an edited row keeps it with its ID, title, note and
  `sortOrder`. An unedited, unlinked `.model` row that isn't returned is still deleted. A returned suggestion whose
  title equals the edited row's title adds no new row.
- A recipe bundle decoded from JSON without `editedAt` gives `nil`. An edited row survives an encode-decode round trip
  and the cookbook copy with its `editedAt`.
- The migration adds the column to a database at the previous schema with rows in it, and those rows read `nil`.

## Verify

`scripts/check-drift.sh` (it checks `cloudkit-expected-fields.txt`), the generic iOS build, `swift test` for the
package, and `YesChefTests` ([`verification.md`](../../verification.md)).

## Done when

- The tests above pass. Closeout marks ADR-0062 Amendment 1 built, and appends:
  - a **Held** line for the `recipeServeWith editedAt` deploy, modeled on the guests one: the architect imports the
    field to Development with `cktool`, Jon deploys it to Production in the Console, and no TestFlight build with this
    PR uploads before that;
  - the device gate below.
- **Jon's device gate**, iPhone then iPad, after the deploy: on a recipe with suggested Serve With items, edit one
  suggestion's title. It reads "Suggested, edited". Regenerate Serve With: the edited item is still there with your
  words, and unedited suggestions are replaced. On the iPad, the edited item shows the same.
