# Bugs

Open bugs, one line each, until a fix or a brief takes them (jon-platform `docs/agent-collaboration.md` § Conventions, "A found bug has one home").

## Open

- **replaced-draft-unlinked:** Replace Working Recipe leaves the workbench with no working recipe on the other device, and an edit there sends the blank back. A dish swapped to another recipe loses its link the same way if the old recipe is deleted before the other device syncs. No brief here on purpose: jon-platform `sync-updates-first` (jon-platform #403) fixes it in the library, and its Yes Chef companion PR adds the tests and deletes this line. Checked 2026-12-26: they pass on #403 with no app change. Tests `replacingAWorkingRecipe…`, `swappingADish…` · [2026-12-24 bug hunt](reviews/2026-12-24-bug-hunt.md) (found in the 2026-12-24 hunt)
- **moved-groceries-sources:** Moving groceries to another list and deleting the old one strips where they came from on the other device. No brief here on purpose, for the same reason as replaced-draft-unlinked. Test `movingGroceriesThenDeletingTheList…` · [2026-12-24 bug hunt](reviews/2026-12-24-bug-hunt.md) (found in the 2026-12-24 hunt)
- **small-forms-stale:** The smaller editors have open-editor-stale's gap: menu dish, menu note, calendar dish, calendar note, and grocery item. Each saves every field from the copy it opened with (`MenuRepository.updateNoteItem`, `MealCalendarRepository.updateRecipeItem`, `GroceryRepository.updateItem` and their siblings), so an edit another device made meanwhile is undone. The rule to copy is in [recipe-editor-saves-what-changed](efforts/recipe-editor-saves-what-changed.md). By reading, no test (found briefing the 2026-12-24 hunt, 2026-12-26)
