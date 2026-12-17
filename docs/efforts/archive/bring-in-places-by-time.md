# Effort — Copied prep steps land in time order, plus three cleanups

Status: Ready
Summary: When Add Menu or Bring In copies prep steps into a multi-day menu, each timed step lands at its time on its
day, not after every step the menu already has. The same PR does three cleanups that were waiting for a passing
dispatch: import-review warnings that share a message, ingredient name-fix arguments that silently default to
`.empty`, and an Adjust prompt that frames a decided brief as a conversation. No schema change.

Implements: no ADR (a defect fix in ADR-0073's menus and three follow-ups). Origin: the architect's review of #490
(2026-11-11), #31 (2026-06-29), #502 (2026-11-12), and the Adjust extractor note in `open-questions.md`. Jon chose
them on 2026-12-17, so the fix lands before the Christmas menus are combined. **No persistent model change.** One
slice, one PR.

## S1

### 1. Copied steps are placed by time

Two paths append copied steps after everything the target menu already has, in
`YesChefPackage/Sources/YesChefCore/MenuBringIn.swift`:

- `copyMenuContents` (used by **Add Menu** and by **Bring In** for a contained placement) inserts each source step at
  `nextStepOrder + stepIndex`.
- `bringIn`'s loose-dish loop moves each `CalendarPrepStepRecord` in at `order`, the target's current count.

Each placement decision is already made in one place, `PrepPlanPlacement.insertionIndex` (`MenuPrepPlan.swift`), and
`PrepPlanStepRepository.create` and `replace` use it. Route both copy paths through it:

- Add one repository function, for example `PrepPlanStepRepository.insertPlaced(_ records: [PrepPlanStepRecord],
  into menuID:, in db:)`. It reads the target's current steps and the menu's `dayCount`. For each record, in source
  order, it takes `insertionIndex(of:into:dayCount:fallbackIndex:)` with the end of the list as the fallback, and
  inserts the record there. Then it writes the whole list's `sortOrder`: existing rows through `writeSortOrder`, and new
  rows by insert, as `create` does.
- Both paths build their records as they do now (the IDs, `workDayOffset` mapping, `sourceDish` remapping, and the
  moved calendar step's own ID and `completedAt` all stay) and hand them to it.
- An untimed step, or any step in a one-day menu, still goes at the end, because that's what `insertionIndex` already
  returns for it. Placement doesn't change for anything else.

### 2. Import-review warnings don't drop rows

`YesChefApp/PaprikaImportReviewView.swift` lists warnings with `ForEach(…, id: \.message)` (lines 90 and 116), and
parse warnings with `id: \.reviewTitle`. Neither message names its recipe, so two collisions in one export share an ID
and SwiftUI drops rows. Each list is a value you get once and never edit, so key rows by position
(`Array(….enumerated())`, `id: \.offset`). The Identity Warnings section also shows the recipe's `title` before the
message, so two identical messages can be told apart.

In `RecipeRepository.rollbackImportedRecipes` (`RecipeRepository+Import.swift`, about line 282), the category loop calls
`RecipeCategory.fetchAll(db)` once per category. Read the remaining links once after the recipe deletes, and add a
comment there saying "batch-created" means `importDates.contains(category.dateCreated)`.

### 3. Name-fix arguments have no default

ADR-0069 D6 renamed `canonicalName` so the compiler would find every key comparison. But eight YesChefCore functions
still take `fixes: IngredientNameFixes = .empty` (`grep -rn "fixes: IngredientNameFixes = .empty"`), so a new caller
that leaves the argument out compiles and skips the cook's fixes. Remove every one of those defaults. Every production
caller then passes its fixes explicitly, as all of them do today (the #502 review checked each one). Tests that mean
"no fixes" pass `.empty`.

### 4. A decided brief is framed as a decision

`HandoffReviewCoordinator.draftRecipeAdjustment` (`YesChefApp/HandoffReviewCoordinator+AdjustmentDraft.swift`) wraps a
finished revision brief as one `.user` chat message. `RecipeAdjustmentClient`'s instructions and prompt
(`RecipeAdjustment.swift`, about line 952) say "from a cooking conversation", and end with "the edit the user is asking
to review". So a decided brief reads as an ask still in progress, and a three-change brief can come back as two ops,
which looks like a shorter answer rather than an error.

Keep one client. Give its input a source: `.conversation(selection:messages:)` for the chat path (today's prompt,
unchanged) and `.decidedBrief(String)` for the hand-off path. The brief's prompt says the cook has already decided
on these changes, and to extract every concrete change it lists, one op per change, leaving nothing out. Shared rules
(the JSON shape, the IDs, op kinds) stay in the one `instructions` string. The chat path's prompt text doesn't change.

## Tests

- **Core, Bring In:** a three-day target menu with timed steps on day 1 (08:00, 14:00). **Add Menu** with a source
  whose step lands on day 1 at 10:00 places it between them, and an untimed copied step goes last. **Bring In** of a
  loose dish whose calendar step is on that day at 12:00 places it between 08:00 and 14:00, keeps its ID and
  `completedAt`, and deletes the calendar row. A one-day target keeps today's append order.
- **Core, rollback:** the existing rollback tests pass, plus one where two imported categories, one still linked to a
  surviving recipe, end with only the unlinked one deleted.
- **Core, Adjust:** the decided-brief prompt contains the brief and the "already decided / every change" framing and
  not "Conversation so far". The conversation prompt is byte-for-byte what it was (snapshot it before you change
  anything).
- The name-fix change is checked by the compiler. No test needs to assert it.

## Verify

`scripts/check-drift.sh`, the generic iOS build, `swift test` for the package, and `YesChefTests`, because
`HandoffReviewCoordinator` is app model code ([`verification.md`](../../verification.md)).

## Done when

- The tests above pass.
- **Jon's device gate**, on the iPad: in a multi-day menu with timed prep (Christmas), **Add Menu** a menu whose prep
  has a time on one of those days. The copied step sits at its time among that day's steps, not at the bottom. In an
  Adjust hand-off, paste a brief that lists three changes: the review shows all three.
