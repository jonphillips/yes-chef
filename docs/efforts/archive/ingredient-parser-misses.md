# Effort — The ingredient parser stops splitting at the first comma or parenthesis, and taught knowledge keys must be ingredient names

Status: Ready
Summary: 2,174 of the library's 28,057 ingredient lines have a number as their canonical name ("1", "2", "14 ounce"),
because the parser cuts a line at its first `,`, `;` or `(`. S1 fixes that split and a few related misses (glued
units, "cloves garlic", "leaves" → "leave"), then re-parses the stored lines in a post-engine data pass. S2 makes
Export What I've Taught and `promote-knowledge` refuse keys that aren't ingredient names. No schema change.

Origin: Jon's first kitchen knowledge promotion (2026-12-12, #561). The architect dropped 28 of its entries because
they were keyed on misparsed lines, not ingredients, and Jon asked for this effort (2026-12-12). Related:
[ADR-0069](../../decisions/ADR-0069-ingredient-name-fixes.md) (name fixes) ·
[ADR-0070](../../decisions/ADR-0070-what-you-teach-reaches-everyone.md) (promotion) ·
[archive/kitchen-knowledge-promotion.md](kitchen-knowledge-promotion.md) · the open-questions candidate
"Ingredient parser splits inside a parenthetical" (2026-11-12), which this replaces · AGENTS.md Data Preservation
Rules 2 and 6.

## What we know (architect, 2026-12-12, `origin/main` 5f74701, Jon's iPad backup of 2026-12-11)

**Why.** `IngredientParser.ingredientParts` (`IngredientParser.swift`, line 370) splits at the first of `,`, `;`
and `(`, and everything after it becomes `preparation`. The quantity and unit are then read from what's left. So:

| Original line | Stored item | Stored canonical name |
| --- | --- | --- |
| `1 (2-inch) piece ginger, peeled and thinly sliced` | — | `1` |
| `1 (4-pound) chicken, cut into 10 pieces, skin removed, …` | — | `1` |
| `3 ounces (85 g) breadcrumbs` | — | `3 ounce` |
| `6 tablespoons (90 ml) extra-virgin olive oil` | — | `6 tablespoon` |
| `6–8 (10-inch) wooden skewers soaked in water …` | — | `6–8` |
| `4 skinless, boneless chicken breasts (about 2 lb.)` | `skinless` | `skinless` |
| `1 tablespoon minced, peeled fresh ginger` | — | (empty) |
| `1 large, ripe heirloom tomato` | — | (empty) |

**How much.** In the 2026-12-11 backup (28,057 non-header lines):

| Miss | Lines | Example |
| --- | --- | --- |
| A canonical name that's a number or number + unit | 2,174 | the table above; 1,614 are a parenthetical right after the amount |
| A unit glued to its number | (inside the 2,174) | `25g oats`, `4lbs wings`, `8oz chocolate`, `120ml (½ Cup) Milk`, `5.9g (1 tsp) Kosher Salt` |
| A size written as a word before the noun | (inside the 2,174) | `1-inch piece ginger, finely grated`, `1 3-OUNCE CHUNK UNPEELED FRESH GINGER`, `½ 5-oz bag kettle-cooked potato chips` |
| A leading adjective cut off at a comma | 157 | `skinless`, `large`, `ripe`, `fresh` as the whole name |
| A count noun kept in front | 93 | `2 medium cloves garlic, minced` → `cloves garlic`; `3 ribs celery` → `ribs celery` |
| A bad singular | 525 | `cilantro leave` 58, `bay leave` 56, `mint leave` 40, `thyme leave` 39 …; `pomegranate molasse` 12 |
| A vague amount read as the name | 64 | `About 8 oz Japanese shokupan, …`, `Big handful of cilantro leaves`, `A few drops Champagne or cider vinegar, only if needed`, `Up to 1 teaspoon freshly squeezed lemon juice, optional` |
| Empty canonical name | 78 | the comma cases above, plus note lines in parentheses (left alone) |

**Why it matters.** Grocery matching, Consolidate List, Same As, learned store areas and trip switches all key on the
canonical name (`GroceryCore.swift` line 23, `GroceryRepository+Editing.swift` line 236). A ginger line and a whole
chicken both key as `1`, so they can merge, share a store area, and share a trip. Jon's own fixes worked around it:
`cloves garlic → clove` (which merges garlic with the spice) and `6 tablespoon → unsalted butter`.

**What's already there.**
- `IngredientParser.parse` (line 232) returns quantity, quantity text, unit, item, preparation, comment, and the
  parsing text. `IngredientAuthorNote` strips `JON:`-style author notes first.
- `CanonicalIngredient.baseName` (`CanonicalIngredient.swift` line 55) drops leading descriptors (line 10) and
  singularizes the last word, with `irregularSingulars` (line 180) for the chile spellings only.
- **The re-parse precedent:** `RecipeRepository.reparseIngredientRanges` (`IngredientRangeBackfill.swift`) re-parses
  lines from `originalText` in a post-engine data pass, writing only lines whose fields change, as ordinary synced
  upserts, and logs the changed IDs. `GroceryCanonicalNameCache.refreshStale` then recomputes canonical names on lines
  and grocery items. Both run from `YesChefDataPasses` (`Schema.swift` line 1498), whose `codeVersion` (line 1501)
  re-runs every pass when raised.

## S1 — Parse past the first comma and parenthesis, and re-parse what's stored

1. **The split.** A parenthetical directly after the amount (and its unit) is a size or a conversion, not the start
   of the preparation: `1 (2-inch) piece ginger`, `3 ounces (85 g) breadcrumbs`, `2 (15-ounce) cans chickpeas`,
   `6–8 (10-inch) wooden skewers`. Keep it as text (in `comment` or `preparation`, the executor's call, said in
   the PR) and read the item from what follows. A comma inside the leading adjectives (`4 skinless, boneless chicken
   breasts`, `1 large, ripe heirloom tomato`, `1 tablespoon minced, peeled fresh ginger`) doesn't end the item when
   what's before it is only descriptors or preparation words. The rule for where preparation starts is otherwise
   unchanged.
2. **Glued units.** `25g`, `4lbs`, `8oz`, `120ml`, `5.9g` read as quantity and unit.
3. **Sizes as words.** `1-inch piece ginger`, `1 3-OUNCE CHUNK … GINGER`, `½ 5-oz bag … potato chips`: the size and
   the container word (`piece`, `chunk`, `bag`, `can`) don't make up the name.
4. **Count nouns.** `cloves`, `ribs`, `stalks`, `sprigs`, `heads`, `ears` in front of the ingredient are units:
   `2 medium cloves garlic` → garlic, `3 ribs celery` → celery. (`clove` alone, the spice, stays the spice.)
5. **Singulars.** `leaves` → `leaf`, and `molasses`, `hummus` and `couscous` stay whole, in `irregularSingulars`.
   For herbs, `<herb> leaf` is the herb (`cilantro`, `mint`, `thyme`, `parsley`, `basil`, `sage`, `oregano`,
   `tarragon`): add these as leading-descriptor or alias rules, not as name fixes. `bay leaf`, `makrut lime leaf`
   and `curry leaf` stay as they are, because the leaf is the ingredient.
6. **Vague amounts.** `about`, `up to`, `a few drops`, `a handful of`, `a big handful of`, `a pinch of` at the start
   aren't part of the name. Keep the words in the quantity text where they fit, or in the comment.
7. **Out of scope:** lines whose name depends on a clause (`… for 4 cups strained stock, or about …`, `5 large eggs
   plus 2 large yolks`, `1 cup drained candied yams from 15-ounce can`), lines that are only a parenthetical note,
   and the ATK "Gather Your Ingredients" lines (Jon removes those by hand). They stay as they are: stored as text (Rule 6).
8. **The data pass.** A new pass, "ingredient re-parse", placed right after "ingredient ranges": for every
   non-header line, re-parse `originalText` and write the line only if a parsed field or its canonical name changes,
   the way `reparseIngredientRanges` does. `originalText` is never written. Raise `codeVersion`. Log the count, and
   the IDs at `.debug` only (there will be thousands). "canonical names" runs after it and refreshes grocery items.

**Ask first in the PR (`question-for-architect`)** if a rule above would change a line that's parsed correctly today,
rather than narrowing the rule quietly. The fixture test below is how to tell.

### Tests

- **A fixture file** of real lines with their expected item and canonical name, in
  `YesChefPackage/Tests/YesChefCoreTests/Fixtures/` (Testing Expectations: fixtures in a dedicated directory). Every
  line in the two tables above, every example in steps 1–6, and these, which must not change: `2 cloves`
  (the spice), `1 bay leaf`, `4 makrut lime leaves`, `2 tablespoons unsalted butter, softened`, and the existing
  ranges and hyphenated-size cases from `IngredientRangeBackfillTests`.
- **The pass:** a database with misparsed lines, a correct line and a header. After it, the misparsed lines carry the
  new fields, `originalText` is unchanged on every line, the correct line and the header weren't written (no new
  `dateModified`), and a second run writes nothing (guardrail 7).
- The existing parser, scaling, grocery and name-fix suites pass unchanged. If one changes, say why in the PR.

## S2 — Taught knowledge must be keyed on an ingredient name

1. **The export** (`KitchenKnowledgeExport.swift`, line 31 on) leaves out a name fix, area or trip whose key isn't
   its own `CanonicalIngredient.baseName`, or whose key starts with a digit or a fraction. Export What I've Taught
   shows how many it left out, beside the counts it shows now (`KitchenKnowledgeExportView.swift` line 25).
2. **`scripts/promote-knowledge`** refuses, with the entry named, any key that starts with a digit or a fraction,
   and any alias, area or trip key containing ` for `, ` plus `, ` from ` or `)`. That's a second line of defense for
   exports written by older builds; the app's check is the real one.
3. **Tests:** the export skips each kind of bad key and keeps a good one; the script's tests gain the refusals; and,
   next to `everySeedKeyIsCanonical`, the bundled file's trip keys are canonical too.

## Done when

- S1 and S2 merged (one PR or two), verified per [`verification.md`](../../verification.md), including `YesChefTests`
  because the data pass changes; then closeout (ADR-0005 D16).
- **The architect's check, after the build is installed on the iPad and an automatic backup has run:** on a copy of
  that backup, `SELECT count(*) FROM ingredientLines WHERE isHeader = 0 AND canonicalName GLOB '[0-9]*'` drops from
  2,174 to under 100, and `… WHERE canonicalName LIKE '%leave'` from 525 to 0. Record both in the DONE-LOG.
- **Jon's device gate:** open the ginger, chicken breast and garlic recipes from the tables above: each reads as
  before, and its ingredient lines are unchanged. Add one of them to a grocery list → the items read ginger, chicken
  breast and garlic, and each gets a store area. In Name Fixes, delete `cloves garlic → clove` and
  `6 tablespoon → unsalted butter`, which the fix makes dead.
