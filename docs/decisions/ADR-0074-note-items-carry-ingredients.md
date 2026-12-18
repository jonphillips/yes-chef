# ADR-0074 — A note item can carry ingredients, and they go on the grocery list

> **One-line:** A calendar or menu note item ("Roast broccolini with sliced almonds") can hold its own short list of
> ingredient lines. They're parsed like a recipe's ingredients and go on the grocery list like one, without anyone
> making a real recipe. Markup in the note's prose (asterisks) was rejected.

Status: **Accepted** — 2026-12-17, on the merge of plan PR [#589](https://github.com/jonphillips/yes-chef/pull/589).
Built in [#590](https://github.com/jonphillips/yes-chef/pull/590) (S1) and [#591](https://github.com/jonphillips/yes-chef/pull/591) (S2).
Brief: [`note-item-ingredients`](../efforts/archive/note-item-ingredients.md).
Origin: Jon, 2026-12-17. Some dishes are a note, not a recipe, including note items ChatGPT stages. He wanted to roast
broccolini with sliced almonds, put that on the calendar as a note, and still have the broccolini and almonds go on the
grocery list. He chose a per-note ingredient list over asterisks, and note items only for now.
Builds on: [ADR-0036](ADR-0036-promote-note-to-recipe.md) (note → recipe) ·
[ADR-0063](ADR-0063-menus-absorb-calendar-days.md) (bring-in) ·
[ADR-0068](ADR-0068-two-trip-grocery-split.md) (the add sheet) ·
[ADR-0069](ADR-0069-ingredient-name-fixes.md) (name fixes) ·
[ADR-0060](ADR-0060-chat-access-over-mcp.md) and [ADR-0073](ADR-0073-the-calendar-plans-by-range.md) D6 (staging and
the planning hand-off).

## Context

Calendar items (`mealPlanItems`) and menu items (`menuItems`) have three kinds: `.recipe`, `.note` and
`.reservation`. Grocery generation skips everything but `.recipe` (`GroceryRepository+Generation.swift`,
`guard item.kind == .recipe`). So a note dish never reaches the list, and the cook adds its groceries by hand. Grocery
sources already record the calendar or menu item they came from, so removing an item can remove its groceries. Measure
merging and grocery notes look up the recipe's `IngredientLine` through `groceryItemSources.ingredientLineID`
(`generatedMeasure`, `noteParts`).

## Decisions

### D1 — Two child tables, one per parent

A note item's ingredients are rows: `mealPlanItemIngredients` (FK `mealPlanItemID`) and `menuItemIngredients` (FK
`menuItemID`), both `ON DELETE CASCADE`. There are two tables because a synced row has exactly one real FK (jon-platform
`persistence-and-sync.md` § CloudKit laws, law 2). Both have the same columns and one Swift shape: `id`, the parent FK,
`originalText`, the parsed `quantity`, `quantityText`, `unit`, `item`, `canonicalName`, `preparation`, `comment`, and
`sortOrder`. `IngredientParser.parse` fills the parsed fields on save, the same way a recipe line is parsed, and
`originalText` is always kept. There's no `isOptional`, `doNotShop` or `isHeader`: a line here exists to be bought.

**Rejected:** asterisks or other markup in the note (ChatGPT's Markdown puts `*` everywhere, it's awkward to type on
iPhone, and it hides structure in prose; Jon's call). A newline-separated text column (an opaque blob, against
`standing-guards.md`'s decompose-into-typed-homes direction, and with nothing for a grocery source to point at). Reusing
`IngredientLine` (it requires a recipe and a section). Extracting from the prose at add time (nothing is remembered).

### D2 — Only a note item has them

A `.recipe` or `.reservation` item never has ingredient rows. Every write that changes an item's kind away from `.note`
deletes that item's rows in the same transaction (`MealCalendarCore` and `MenuCore` `kind = .recipe`). Making a recipe
from a note (ADR-0036) seeds the draft's ingredients from the note's lines when it has any, ahead of the parsed prose.

### D3 — The grocery list treats a note with ingredients like a recipe

Adding a calendar day, range, menu, menu day, placement, or single item adds a note item's lines the way it adds a
recipe's. They go through the same draft path, so name fixes, pantry assumptions, store areas, the two-trip split, and
the item's `scale` all apply. A note with no lines contributes nothing, as today. Its sources keep today's origins
(`.calendarItem`, `.menu`, `.menuPlacement`), `recipeID` is nil, the note's title stands where a recipe's
title would (`sourceTitle` on a calendar item, `sourceSubtitle` on a menu dish), and a new nullable, loose
`groceryItemSources.noteIngredientID` names the line. Measure merging and grocery notes resolve a source through
either column. The add sheet lists note lines beside recipe lines, so line selection names either kind
of line. In Swift that's an enum, not two optional IDs.

### D4 — The note editor owns the list

The calendar and menu note editors get an Ingredients field, one line per ingredient. A save keeps a line's row ID when
the line is unchanged, inserts new lines, and deletes removed ones. That's guardrail 4, with the recipe editor's
ingredient save as the model. A note item's row shows its lines, quietly, under the note.

### D5 — Copies carry them

Every write that copies a note item copies its lines with new IDs: menu → menu (`MenuBringIn.copyMenuContents`),
calendar → menu bring-in (`MenuBringIn.bringIn`), and any other `MenuItem(` or `MealPlanItem(` built from an existing
item. Menu placements point at menu items, so nothing is copied for them.

### D6 — ChatGPT can send them

A staged note item over MCP takes an optional `ingredients: [String]`, and the export includes a note's lines. The
planning hand-off's `YC-DISHES` contract lets a `Note:` block add `Shop: <one ingredient>` lines after its placement
line. This is a declared field, parsed deterministically, not a guess from prose. The hand-off review shows the lines
before they're accepted.

## Persistent model change

- **What changes:** two new synced tables (D1) and one new nullable column, `groceryItemSources.noteIngredientID`
  (D3), in one appended migration.
- **Existing data:** untouched. No note has lines until the cook adds some, and existing sources read
  `noteIngredientID == nil`.
- **Sync:** two new record types and one new field. The architect imports them to Development with `cktool` at
  review, and Jon deploys them to Production before any TestFlight build with S1.
- **Simpler alternatives:** listed under D1.

## Deferred

Finding groceries in existing prose, and ingredients mentioned in a real recipe's notes ("serve with crème fraîche"),
are a later helper. Jon scoped this ADR to note items.
