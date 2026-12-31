# Bugs

Open bugs, one line each, until a fix or a brief takes them (jon-platform `docs/agent-collaboration.md` § Conventions, "A found bug has one home").

## Open

- **variation-editor-stale:** Saving a variation you had open undoes a recipe edit another device made meanwhile, inside that variation. `RecipeRepository.saveEditedVariation` compares the copy the editor opened with to the recipe as it is now, so "1 egg" changed elsewhere to "2 eggs" is saved as a swap back to "1 egg". The recipe itself is fine. The variation's name and note are overwritten too. Reproduced in a package test (found briefing [small-forms-save-what-changed](efforts/archive/small-forms-save-what-changed.md), 2026-12-30)
