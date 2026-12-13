# Effort — America's Test Kitchen's "Gather Your Ingredients" leaves the library

Status: Designed
Summary: 99 ingredient lines and 69 ingredient section names read "Gather Your Ingredients", page chrome from ATK,
Cook's Illustrated and Cook's Country captures. Any of those recipes on a menu puts "Gather your ingredient" on the
grocery list. Capture stops keeping it, and a post-engine data pass deletes the lines and clears the section names.
No schema change.

Origin: P1 of the July effort `import-text-normalization` (2026-07-28), parked by Jon on 2026-11-15 until after
Thanksgiving and scheduled by him on 2026-12-12. This file is that brief restored and restated; its P2 (Milk Street's
all-caps lines) stays declined and its P3 (all-caps section names) stays parked, and their analysis is in this
file's history (`git log --follow`). Related: jon-platform `persistence-and-sync.md` § "Data migrations write
*behind* the sync engine's back" · [ADR-0030](../../decisions/ADR-0030-local-backup-and-restore.md) (backups) ·
[ingredient-parser-misses](../ingredient-parser-misses.md), which leaves these lines alone.

## What we know (architect, 2026-12-12, `origin/main` 5f74701, Jon's iPad backup of 2026-12-11)

- **99 ingredient lines** read exactly `Gather Your Ingredients` (case aside), one in each of 99 recipes. Each is
  `isHeader = 0` and `doNotShop = 0`, so it's shoppable, and each is the first line of its section.
- **69 ingredient sections** are named `GATHER YOUR INGREDIENTS`. 68 are their recipe's first section. In the
  other, Dan Dan Mian (Sichuan Noodles with Chili Sauce and Pork), it's the second of two sections and holds 20 real
  lines.
- **No recipe has both.** No `groceryItemSources` row points at any of the 99 lines, no grocery item has the title,
  none of the affected recipes has a variation, and no instruction step contains the phrase. Jon has deleted a few by
  hand since July (101 → 99, 70 → 69).
- **`ingredientLines.sectionID` cascades on delete.** Deleting a section deletes its lines. So the sections keep
  their rows and lose only their names.
- **The capture still keeps it.** Nothing in `WebRecipeCapture/` drops the phrase. Lines reach the extraction
  through `RecipeParseBuilder.addIngredient` (line 56) and `addIngredientSection(name:lines:)` (line 74).
- **Where the repair runs.** `YesChefDataPasses` (`Schema.swift` line 1498) runs after the sync engine is installed,
  so its writes and deletes are ordinary synced changes. A repair in the migrator would delete rows that never upload
  and would come back on the next full fetch. Raising `codeVersion` (line 1501) re-runs the passes.

## S1 — Capture drops it

In `RecipeParseBuilder`, an ingredient line whose trimmed text is exactly "gather your ingredients"
(case-insensitive) isn't added, and an ingredient section with that name gets no name. Exact match only: a line or
step that merely contains "gather" is untouched. Every web extractor goes through the builder, so one guard covers
them all.

## S2 — The pass

A new data pass, "gather your ingredients", in `YesChefDataPasses` before "canonical names":

1. Delete every ingredient line whose trimmed `originalText` is exactly "gather your ingredients" (case-insensitive)
   and that has no `groceryItemSources` row pointing at it. Log a line with a source as a finding and leave it.
2. Set `name` to `nil` on every ingredient section with exactly that name. Don't delete it, and don't touch its
   lines.
3. Log the counts. The pass is idempotent: a second run finds nothing.

Raise `codeVersion`. If [ingredient-parser-misses](../ingredient-parser-misses.md) has already raised it, raise it again.

### Tests

- Capture: an ATK-shaped fixture page (a line, and in a second fixture a section, named "Gather Your Ingredients")
  extracts without them, and a fixture whose instruction says "gather the dough" keeps it.
- The pass: a database with a junk line, a junk section holding real lines, a real line that contains "gather", and
  a junk line with a grocery source. After it, the first is gone, the section has no name and keeps every line, the
  "gather" line is untouched, the sourced line is kept and logged, and a second run changes nothing.

## Done when

- S1 and S2 merged in one PR, verified per [`verification.md`](../../verification.md) including `YesChefTests`, then
  closeout (ADR-0005 D16).
- **Before installing the build:** Jon runs Settings → **Back Up Now** on the iPad.
- **Jon's device gate:** with the build on both devices, open Dan Dan Mian and two other ATK recipes on each device:
  no "Gather Your Ingredients" line or section heading, and every real ingredient is there. Put one on a menu and
  add its groceries → no "Gather your ingredient" item.
- **The architect's check** on a copy of the next automatic backup: both counts above are 0.
