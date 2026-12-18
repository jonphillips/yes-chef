# Effort — A note item carries ingredients to the grocery list

Status: Ready
Summary: A calendar or menu note item can hold ingredient lines that go on the grocery list like a recipe's. Two new
synced tables and one new grocery-source column, which need a Production deploy. Two slices.

Implements: [ADR-0074](../../decisions/ADR-0074-note-items-carry-ingredients.md). Read it whole: D1–D6 are the spec, and
this brief only orders the work. **Persistent model change**, explained in the ADR. One PR per slice.

## S1 — Schema, editor, grocery list, copies

1. **Schema (D1, D3).** One appended migration creates `mealPlanItemIngredients` and `menuItemIngredients` (`STRICT`,
   UUID primary key, parent FK `ON DELETE CASCADE`, an index on parent + `sortOrder`, following `recipeServeWith`). It
   also adds `ALTER TABLE "groceryItemSources" ADD COLUMN "noteIngredientID" TEXT`. Bump `declaredSchemaVersion`, add
   the migration to `migrationIdentifiersMatchShippedOrder`, add both tables to `YesChefCloudSync.syncedTables`, and add every new field to `cloudkit-expected-fields.txt`.
2. **Repository (D1, D2, D4).** Pure functions taking a `Database`: read a note's lines, save a note's lines from
   text with row identity preserved, and delete them when the item's kind changes from `.note` (`MealCalendarCore`
   about line 483, `MenuCore` about lines 538 and 602).
3. **Grocery list (D3).** Every add path in `GroceryRepository+Generation.swift` includes note items that have lines.
   Sources set `noteIngredientID`, and `generatedMeasure` and `noteParts` (`GroceryCore.swift`,
   `GroceryRepository+Editing.swift`) resolve it. Replace `includedIngredientLineIDs: Set<IngredientLine.ID>` with a
   set of the line enum, and update the add sheet to list note lines under their note's title.
4. **Copies (D5).** `MenuBringIn.copyMenuContents` and `bringIn` copy lines with new IDs. Then
   `grep -rn "MenuItem(\|MealPlanItem(" YesChefPackage/Sources YesChefApp` and handle every other copy the same way.
5. **Editor and display (D4).** Add an Ingredients field to the menu and calendar note editors (`MenuModels`,
   `MealCalendarModels`, and their views), and show the lines under a note item's row.
6. **Promote (D2).** `makeRecipeFromNoteButtonTapped` (`MenuModels.swift` about line 589) seeds the draft's
   ingredients from the note's lines when there are any.

**Tests (Core):**

- The migration runs on a database at the previous schema with calendar, menu and grocery-source rows in it. Those
  rows are unchanged and read `noteIngredientID == nil`.
- Saving a note's lines parses them, keeps `originalText`, and keeps row IDs for unchanged lines across an edit that
  adds, removes and reorders lines.
- Changing a note to a recipe deletes its lines. Deleting a note item cascades.
- Adding a calendar day, a menu, and a single note item puts the lines on the list with the right source. A note line
  and a recipe line for the same ingredient merge their measures. Removing the note's contribution removes its
  groceries. A note with no lines adds nothing, and a single note item with none reports `noShoppableIngredients`.
- Menu → menu copy and calendar → menu bring-in copy a note's lines with new IDs.

## S2 — ChatGPT sends them (D6)

1. `ChatAccessStagedItems` note items take an optional `ingredients: [String]`, and staging writes them through S1's
   repository function. `ChatAccessExport` includes a note's lines.
2. `PlanningHandoff`'s `YC-DISHES` parser accepts `Shop: <ingredient>` lines in a `Note:` block, the prompt documents
   them, and the hand-off review (`HandoffPlanningReview.swift`) shows them. A `Shop:` line in a `Recipe:` block is a
   visible warning, not an ingredient.

**Tests (Core):** staging a note with ingredients stores parsed lines. The export round-trips them. A `YC-DISHES` return
with `Shop:` lines gives a note with those lines, and one with a `Shop:` line under a `Recipe:` block gives the warning.

## Verify

`scripts/check-drift.sh`, the generic iOS build, `swift test` for the package and for `YesChefMCP` (S2), and
`YesChefTests` ([`verification.md`](../../verification.md)).

## Done when

- S1's tests pass. Its closeout appends a **Held** line for the CloudKit deploy, modeled on the `editedAt` one: the
  architect imports `mealPlanItemIngredients`, `menuItemIngredients` and `groceryItemSources noteIngredientID` to
  Development with `cktool`, Jon deploys them to Production, and no TestFlight build with S1 uploads before that. It
  also appends S1's device gate.
- S2's tests pass. Its closeout marks ADR-0074 built and appends S2's device gate.
- **Jon's device gate, S1**, on iPhone after the deploy: on tonight's calendar, add a note "Roast broccolini" with the
  lines `1 bunch broccolini` and `1/4 cup sliced almonds`. Add the day to groceries → both appear with the note's
  title as their source. Remove the note's contribution → both go. On iPad, the note shows the same lines.
- **Jon's device gate, S2:** in ChatGPT, stage a note dish with two ingredients → after accepting, it's on the calendar
  with both lines, and adding the day puts them on the list.
