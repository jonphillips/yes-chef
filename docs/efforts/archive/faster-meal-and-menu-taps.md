# Effort — Planning a meal and changing a recipe stop waiting on the whole library

Status: Ready
Summary: The calendar and menu screens read only the recipes they show, so planning a meal, archiving a recipe or changing its scale responds sooner. Closed menus stop running in the background. No schema change.

Takes `docs/bugs.md` **occasion-reads-the-library**, **meal-calendar-reads-the-library**, **recipe-browser-runs-twice** and
**closed-occasions-stay-alive**, from the [live-query audit](https://github.com/jonphillips/jon-platform/blob/main/docs/reviews/2026-12-30-live-query-cost.md)
(findings 2 and 6). Related: [ADR-0029](../../decisions/ADR-0029-main-thread-write-and-fetch-cost.md).

## Decisions

1. **`MenuDetailRequest` reads only its menu's rows.** Fetch the menu's items first. Then fetch recipes, photos, ingredient lines,
   instruction sections and steps with `recipeID.in(…)`, and note ingredients with `menuItemID.in(…)`. Archived recipes still show.
2. **`MealCalendarRequest` reads only planned recipes:** those on calendar items, plus those on items of menus that are placed.
   Recipes, ingredient lines, sources and photos all use that set. Fetch items, menu items and placements once and pass them down.
3. **The calendar stops reading `displayData`.** A photo with no thumbnail would show the placeholder, as ADR-0029 S2 accepted for the
   list. **Jon's library has none** (2,157 photos, 2026-12-30 backup).
4. **`confirmDeleteItemButtonTapped` stops fetching the calendar inside its write.** It never uses the rows. Leave the other five:
   they need the saved row, and the fetch is now cheap.
5. **A request's default day is the end of today, never `Date()`.** One helper in Core, used by `RecipeBrowserDataRequest`,
   `RecipeLastCookedAtRequest`, `GuestListRequest` and `GuestHistoryRequest`. Two copies made the same day then have the same key, and
   SQLiteData runs one.
   - Planned days are stored as local midnight, so "on or before now" and "by the end of today" match the same meals.
   - They can differ by a day while you're in another time zone, as they already do today. Accept it.
6. **`MenuDishList`'s closures stop capturing the view.** On an iPad, SwiftUI keeps the closed screen's drop closure, which holds the
   view and so its model and query. Give all four closures (`onPreferenceChange`, `reorderContainer`, `onDropSessionUpdated`,
   `dropDestination`) explicit captures. Narrowing `dropDestination` alone doesn't help:

   ```swift
   .dropDestination(for: MenuDraggedRecipe.self) {
     [model, menu, frames = $dayFrames, hovered = $hoveredDay, expansion = $dayExpansionOverrides] recipes, session -> Void in
   ```

   Say why in a comment, so nobody tidies the captures away.

## What the architect checked (2026-12-30)

On a throwaway prototype, with a copy of Jon's library (2,286 recipes, 106 of them planned), in a debug build on the Mac:

| Query | `main` | Narrowed |
| --- | ---: | ---: |
| Calendar, 136 rows | 385 ms | 25 ms |
| Menus, 4 to 25 dishes | 520–1,161 ms | 2–7 ms |

- **The rows are identical,** thumbnails included, for the calendar and all four menus. The package suite passes.
- `RecipeBrowserDataRequest` gives the same result for now and for the end of today.
- **Closed menus, iPad simulator:** open six in turn, then close. Six models stay alive on `main`, and with D6 none do. An iPhone
  simulator doesn't keep them.
- Not run: D4, and dragging a recipe onto a day with D6.

## Tests

- **Each narrowed request returns what it did.** A library with an archived recipe, a recipe planned nowhere, one on a menu that isn't
  placed, a reference-document photo, and a dish with two instruction sections. Assert the rows for the calendar and the menu.
- **Neither reads the rest.** Trace the SQL of each fetch: every statement on `recipes`, `ingredientLines`, `recipePhotos`,
  `instructionSections` and `instructionSteps` has a `WHERE`, and the calendar's never names `displayData`.
- `RecipeBrowserDataRequest() == RecipeBrowserDataRequest()`, and the same for `GuestListRequest`. Both fail on `main`.
- A meal planned for today counts as cooked, and one planned for tomorrow doesn't.
- App: deleting a calendar item removes its row.
- **No test for D6.** It shows only on an iPad, `scripts/app-tests` runs on an iPhone, and counting models needs a hook in the app.

**Verification:** `scripts/verify`.

**Done when:** the tests above pass, and closeout has run.

## Out of scope

- `RecipeListRequest`'s thumbnails (audit finding 9). Do it only if a device still feels slow.
- An index on `recipePhotos.recipeID`. The numbers above are without one.

## Device gate (Jon)

- **faster-meal-and-menu-taps:** (feel) TestFlight, iPad. Calendar → add a recipe to a day → it appears at once, with its photo. Open a menu → Add Recipes → drag a recipe onto another day → that day highlights and the dish lands there.
