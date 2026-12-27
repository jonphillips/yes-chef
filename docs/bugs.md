# Bugs

Open bugs, one line each, until a fix or a brief takes them (jon-platform `docs/agent-collaboration.md` § Conventions, "A found bug has one home").

## Open

- **small-forms-stale:** The smaller editors have open-editor-stale's gap: menu dish, menu note, calendar dish, calendar note, and grocery item. Each saves every field from the copy it opened with (`MenuRepository.updateNoteItem`, `MealCalendarRepository.updateRecipeItem`, `GroceryRepository.updateItem` and their siblings), so an edit another device made meanwhile is undone. The rule to copy is in [recipe-editor-saves-what-changed](efforts/archive/recipe-editor-saves-what-changed.md). By reading, no test (found briefing the 2026-12-24 hunt, 2026-12-26)
