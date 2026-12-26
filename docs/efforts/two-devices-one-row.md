# Effort — Two devices adding the same thing don't crash or drop it

Status: Ready
Summary: Adding a source to one recipe on two devices no longer crashes Chat Access exports and cookbook publishing, adding a guest no longer drops another one, and both devices agree on the default grocery list. No schema change.

Takes `docs/bugs.md` **two-sources-crash**, **guest-dropped** and **two-default-lists**.
Related: [2026-12-24 bug hunt](../reviews/2026-12-24-bug-hunt.md) (tests and the two-device harness), jon-platform
`docs/ios/persistence-and-sync.md` law 3, [guests-on-the-calendar](archive/guests-on-the-calendar.md).

## Why

Synced tables can't have unique constraints, so two offline devices can each add a row for the same thing. Reads then
crash on the second row, take whichever comes first, or lose the ID the cook picked.

## Decisions

### Sources

1. **One reader rule.** Add `RecipeSource.shown(in:)`, the lowest ID, and `shownByRecipeID(_:)`. Use them wherever a
   recipe's one source is read: `ChatAccessExportBuilder`, `CookbookPayload` (five places, including the per-recipe
   `fetchOne`), `RecipeRepository.fetchDetail`, `RecipeListRequest`, `MealCalendarCore` (two), and
   `WorkbenchRepository+DogfoodPolish`. Grep `RecipeSource` for others. Searches that match *any* source of a recipe
   (`RecipeBrowser`, cookbook-copy matching, the Paprika supplement) stay as they are.
2. **A changed source is a new row, never an edit in place.** Name, link, author, publication, book, page and notes
   say one thing together. Sync merges a row field by field and doesn't re-stamp a field that didn't change, so two
   offline edits of one row can pair one device's link with the other's author. In `sourceFromDraft`: if the seven fields
   equal the shown source's, keep that row. Otherwise build one with a fresh `uuid()`, carrying `importedFrom` and
   `dateImported`. Only ask for the `uuid()` in that case. `replaceSource` already deletes the recipe's other rows.
3. **Accepted:** two different offline changes leave two whole rows, and both devices show the same one, until the next
   save of that recipe clears the other. Which one shows is arbitrary, because the table has no date.
4. This is a deliberate exception to guardrail 4 (stable child IDs), which protects rows other rows point at. Nothing
   points at a source's ID.

### Two more crashes of the same kind (found while briefing, both reproduced)

5. `RecipeFacetCoverage.init` builds a dictionary keyed by facet *name*: two devices each making a "Season" facet
   crash it. Keep the first in `sortedFacets` order.
6. `RecipeRepository.reconcileCategories` keys a recipe's label rows by label: the same label added on two devices
   crashes the next import or cookbook copy over that recipe. Keep the lowest ID. Its `deleteMissing…` clears the other.

### Guests

7. `convergeDuplicateNames` returns which guest each merged one became. `setGuests`, `rename`, `updateNotes` and
   `delete` look their guest IDs up in it before using them. Today the last three silently do nothing for a merged one.
8. **The guest sheet saves what you changed.** `setGuests` also takes the set the sheet opened with, and applies the adds
   and removes to the guests on the meal now. Otherwise Done removes a guest another device added while the sheet was
   open. `GuestSheetModel.selectMeal` sets the opened set. A guest added by typing counts as an add.

### Default list

9. `areGroceryListsInIncreasingOrder` breaks ties by `dateCreated`, then `id.uuidString`. The older list wins, so a new
   device's empty list never takes over.

### The shared-cause companion

10. **replaced-draft-unlinked** and **moved-groceries-sources** belong to jon-platform `sync-updates-first`, whose
    library fix (jon-platform #403) repairs both with no app change. Its brief calls for a companion PR here. If #403
    has merged and that PR hasn't, copy its four tests (`movingGroceries…`, its control, `replacingAWorkingRecipe…`,
    `swappingADish…`) into this slice's test file and delete the two lines. If #403 hasn't merged, leave both alone.
    If a test still fails on the merged library, ask (`question-for-architect`). Don't work around it here.

## What the architect checked (2026-12-26)

On a throwaway prototype, with the hunt's tests:

- On `main`, `addingASourceOnTwoDevices…`, `chatAccessExportSurvives…`, `twoDevicesPick…` and `addingAGuestKeeps…` all
  fail as the review says. With D1–D9 they pass, D3's count aside. So do both crashes in D5 and D6, which trap on `main`.
- Two offline source changes, with and without an existing source: two whole rows, none mixed, the same one shown on
  both, and one row after the next change. Export, publish and identity keys run in that state.
- The four companion tests pass against #403's library with no app change. Three of them fail on `main`; the fourth is
  the control.
- The full package suite: the one test that changed meaning is listed below.
- The newest backup of the real library has no recipe with two sources, no label twice on a recipe, no two facets or
  guests with one name, and one grocery list. Nothing needs cleaning up.
- Not run: the app target, and `GuestSheetModel`.

## Tests

- **Set up `YesChefCoreTests/TwoDeviceSyncTests.swift`** with the review's `Hunt1Device` (call it `SyncTestDevice`), its
  notes about the mock, and `hunt1Database`. Later briefs add to it. If the companion PR has landed a harness, use that.
  The mock hands each deletion out once: use `sync(thenFetch: false)` when the other device must see it.
- From the review: `addingASourceOnTwoDevices…`, now expecting **two** rows and the same shown source on both devices,
  then one row after another change; `chatAccessExportSurvives…`; `twoDevicesPick…`; `addingAGuestKeeps…`.
- Two offline source changes over an existing one: no row mixes the two. A save that leaves the source alone writes no
  source, and removes the same duplicate on both devices.
- `CookbookPayload.bundles`, `bundle(for:)` and `identityKeys` with two sources on a recipe. D5 and D6, as exit tests.
- Renaming, noting and deleting a guest by the merged ID. A guest added elsewhere while the sheet is open stays, and one
  you removed goes.
- **Changes meaning:** `savePreservesUnchangedChildIDsAndNonGeneralNotes` edits the source, so its source ID changes.
  Assert a new ID with `importedFrom` kept, and an unchanged source keeping its ID.
- App (`GuestViewModelTests`): the sheet passes the opened set, also after switching meals.

**Verification:** `scripts/verify`.

**Done when:** the tests above pass, no `Dictionary(uniqueKeysWithValues:)` in the app or package is keyed by anything
two devices can each create (list the ones you checked in the PR), and closeout has run.

## Out of scope

- Merging two facets that share a name, or two lists that share a title.
- Derived IDs for label rows. `promoteNamespaceRootsToFacets` moves a row to another label and keeps its ID, so a
  derived ID could already be taken.

## Device gate (Jon)

- **two-devices-one-row:** (risk) TestFlight on the iPad and iPhone, a scratch recipe with no source that both have. Put the iPhone in Airplane mode → add a source to the recipe on each, with different names → turn the network back on → within a minute both show the same source. On the iPhone, Settings → Chat Access → **Refresh** → a new Last export time, and no crash.
