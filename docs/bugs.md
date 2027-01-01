# Bugs

Open bugs, one line each, until a fix or a brief takes them (jon-platform `docs/agent-collaboration.md` § Conventions, "A found bug has one home").

## Open

- **variation-section-rename:** Renaming an ingredient section in a recipe moves the ingredients a variation added there to the recipe's first section. The variation stores the section's name, not its ID (`RecipeIngredientDelta.add`), and a name it can't find falls back to the first section. Reproduced in a package test (found briefing [variation-editor-saves-what-changed](efforts/archive/variation-editor-saves-what-changed.md), 2027-01-01)
- **variation-repair-drops-edits:** In the variation editor, ingredient and step text typed before you repair an anchor is lost when the repair finishes. `RecipeVariationEditorModel.repairAnchor` replaces the whole edited copy. Found by reading the code, not reproduced (same briefing, 2027-01-01)
