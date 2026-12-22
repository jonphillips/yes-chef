# Effort — Owed device passes become tests where no device is needed

**Status:** Ready · **Summary:** Sixteen of the 23 owed device passes include steps that pass or fail on one device with
local data. Each such step gets a test that asserts it, or cites one that already does. As each line's steps are
covered, that line shrinks to what only a device in Jon's hand proves, or goes. No app code changes. Expected
result: 23 lines become 18, and 11 of the 18 are shorter.

**Implements:** jon-platform `docs/agent-collaboration.md` § Device gates, Keeping the list short ("A runtime check
is either a UI test or Jon's", jon-platform #251). Branch `effort/gates-to-tests`. One PR.
**Origin:** Jon, 2026-12-21: "I don't want us to artificially prune device passes that need doing … let's see how
many passes we can eliminate with tests." Yes Chef owes 23, over the 20-line limit.

## Why

Every slice adds a gate, and before jon-platform #251 a slice's pass/fail check on the running app went to Jon's
gate instead of a test. Those checks stay owed until Jon has an hour with two devices, and they prove nothing
afterwards. A test proves the same claim tonight and every night after, because `scripts/verify --full` runs on
the mini. Steps that need sync between devices, Wendy, a real ChatGPT round trip, iCloud Drive, background timing
or a look stay Jon's.

## Decisions pinned in this plan

1. **Model and package tests, no XCUITest target.** Every claim below is model or logic behavior. Put each test
   where `docs/verification.md` § Where a test goes says: `YesChefPackage/Tests/` by default, `YesChefAppTests/` when
   the claim lives in a model and its bindings. The few UI-only steps (hit areas, drag visuals, layout) stay in
   Jon's lines. A UI-test target isn't worth adding for them.
2. **Cite or write, claim by claim.** For each lettered claim in the table, either cite an existing test whose
   assertion is that claim (file and line), or write one. A test that covers the area but doesn't assert the claim
   doesn't count. Use the gate's own data where it names some, such as Beth and Tony, "plain greek yogurt", and
   ginger, chicken breast and garlic. For the parser lines, take the real ingredient text from the archived brief.
   A seeded menu shaped like the gate's (Thanksgiving Week's four days, the Christmas menu's timed prep) stands in
   for Jon's data.
3. **A claim the code fails is a finding, not a fix.** If a new test fails against `main`, the behavior the gate
   checks is broken. Don't change app code. Leave that test out of the diff, keep the whole gate line unchanged,
   and list the claim under **Findings** in the PR body with the failure. The architect briefs the fix.
4. **A line changes only when all of its claims are covered.** Then replace it with the **Remaining** text below,
   exactly, or delete it where the table says **retire**. A line with any uncovered claim stays exactly as it is.
   Add one `DONE-LOG.md` entry that lists each retired or shortened line and the tests that cover it.
5. **Seeding stays small.** If reaching a claim's state needs more than test-local seeding (a new launch argument,
   a fixture importer, a change to app code), treat that claim as uncovered. Keep its line and say why in the PR.

## The lines

Numbers are positions in **Owed now** on `main` at this plan's merge. Match lines by their bold name, not their
number.

| # | Line | Claims a test must assert | Result |
| --- | --- | --- | --- |
| 1 | create-recipe-calendar-review-fixes | (a) Discard on one of two staged recipes removes only that one. (b) Open called repeatedly on a staged recipe opens it in Create Recipe once and never discards it. | Remaining A |
| 2 | kitchen-knowledge-promotion | (a) The promotion step removes a user Name Fix for "plain greek yogurt" that the promoted knowledge makes redundant. (b) "plain greek yogurt" and "plain whole milk greek yogurt" added to one list merge into one item. | retire |
| 3 | family-cookbooks S5 | — (sharing with Wendy) | unchanged |
| 4 | chat-access-export-refresh | — (ChatGPT, background, the helper) | unchanged |
| 5 | shared-icloud-folder | — (iCloud Drive) | unchanged |
| 6 | chat-export-on-change | (a) Saving a recipe triggers an export, and the export age reads about 0 minutes. (b) Reactivating the scene with no edits doesn't export, and Last export time is unchanged. | Remaining B |
| 7 | chat-recipe-claim-on-save | (a) Open marks the row In Create Recipe. (b) A fresh model over the same database (a relaunch) shows the row without the mark, and Open stages it again. (c) Save removes the row from From Chat. | Remaining C |
| 8 | chat-grocery-add | — (the helper writing while the app is closed, and the second device) | unchanged |
| 9 | overwrite-sync-loss S2 | — (Jon's real data) | unchanged |
| 10 | chat-labels-and-images S2 | (a) A staged recipe carrying existing and new vocabulary labels opens in Create Recipe with existing labels accepted and new labels off. (b) A staged page photo shows its source with Remove. (c) A staged recipe without a photo arrives with labels and no photo. | Remaining D |
| 11 | guests-on-the-calendar S2 | (a) Adding Beth and Tony to a dinner gives "With Beth, Tony". (b) Beth on a future dinner with no dishes gives the agenda line. (c) Guests → Beth lists the upcoming dinner and past dishes. | Remaining E |
| 12 | ingredient-parser-misses | (a) The ginger, chicken breast and garlic recipes' ingredient lines parse as the brief expects. (b) Added to a grocery list, they read ginger, chicken breast and garlic, and each gets a store area. (c) The Name Fixes cloves garlic → clove and 6 tablespoon → unsalted butter are no longer needed: without them, the same names result. | retire |
| 13 | make-ahead-advance-trip | On a seeded four-day menu shaped like Thanksgiving Week: (a) Split into two trips defaults Fresh to Day 4. (b) Early-prep dishes are on Advance with Needed Day labels. (c) A shared ingredient is on both lists. (d) Fresh on Day 2 puts fewer lines on Advance. | retire |
| 14 | suspend-shared-store | — (background, lock, two devices) | unchanged |
| 15 | calendar-reorder-and-range-groceries | (a) Moving one calendar dish above another persists after a reload. (b) Groceries From Dec 19 To Dec 27 includes loose and menu dishes. (c) Split with Fresh on Dec 23 and trip name Christmas creates "Christmas — Advance" and "Christmas — Fresh", and the Dec 24 dishes read as on a list. (d) A Dec 22–28 range starts covered dishes unchecked under Already on a list. | Remaining F |
| 16 | calendar-drag-one-list | (a) A dropped loose dish's new order persists after a reload. (b) A placed menu dish stays last in its meal and can't be moved. | Remaining G |
| 17 | planning-handoff-and-calendar-prep | (a) Pasting a Days return creates its new recipe in From Chat and its dishes on their dates. (b) Deleting a dish deletes its prep steps. (c) A Menu hand-off return adds its dishes and prep to the menu. | Remaining H |
| 18 | handoff-paste-errors | (a) A Curate return whose commentNumbers list is missing its brackets gives an error naming invalid JSON with its line and column, and no contract marker. (b) The corrected return pasted on one line gives the tips for review. | retire |
| 19 | bring-in-places-by-time | (a) Bringing in a menu whose prep step has a time on a shared day places the copied step at its time among that day's steps. (b) An Adjust return listing three changes shows all three in the review. | retire |
| 20 | serve-with-edits-survive | (a) Editing a suggested Serve With title marks it edited. (b) Regenerate keeps the edited item's words and replaces unedited suggestions. | Remaining I |
| 21 | note-item-ingredients S1 + S2 | (a) A calendar note with two ingredient lines, added to Groceries, adds both with the note's title as source. (b) Removing the note's contribution removes both. (c) An accepted planning return with a note dish and two Shop lines puts both ingredients on the calendar, and adding that day to Groceries adds them with the note title as source. | Remaining J |
| 22 | calendar-day-tools-and-range-prep S1 + S2 | (a) Groceries from a selected Dec 25 defaults From and To to Dec 25. (b) Prep for Dec 20–26 groups steps by day, puts menu steps under the menu title, and puts Get ahead last. (c) Next moves the range to Dec 27–Jan 2. (d) Moving a Dec 23 calendar step to Dec 20 makes it last on Dec 20 and removes it from Dec 23. (e) A dish-linked step with Any time before the dish appears in Get ahead. | Remaining K |
| 23 | Check iCloud across devices | — (two devices, sync) | unchanged |

## Remaining text

Each replaces its whole line. The brief link stays as the line's last part, as written in the original line.

- **A:** `- **create-recipe-calendar-review-fixes S1 + S2 + S3 (one PR) (risk):** TestFlight, iPhone. Ask ChatGPT to stage two recipes → in From Chat, tap the blank space between a row's buttons in a few places → nothing happens.`
- **B:** `- **chat-export-on-change Dispatch 1 (jon-platform package PR, then the Yes Chef PR) (risk):** TestFlight, iPhone. Save a new recipe and switch to ChatGPT at once → chat finds it.`
- **C:** `- **chat-recipe-claim-on-save Dispatch 1 (one Yes Chef PR) (risk):** TestFlight, iPhone then iPad. Stage a recipe from ChatGPT, **Open** it from From Chat and **Save** → From Chat on iPad no longer lists it.`
- **D:** `- **chat-labels-and-images: S2 (a real photo). (feel):** iPad Pro 13-inch (M5). In ChatGPT, request a recipe from a published page → Create Recipe shows the page's real photo. (The architect checks the helper log for the get_labels call.)`
- **E:** `- **guests-on-the-calendar: S2 (UI: the guest sheet, the agenda line, the Guests screen). (risk):** TestFlight, iPad then iPhone. On the calendar add Beth and Tony to a dinner → the With line and guest glyph look right. Open Guests → Beth → tap a past dish → its recipe opens. Add a note to Tony → the same guests and note appear on iPhone after sync.`
- **F:** `- **calendar-reorder-and-range-groceries (risk):** Installed build, iPad then iPhone. Open Thu Dec 24 on Calendar → drag potatoes above pork → the order holds on iPhone. In a ChatGPT complement hand-off chat, request a new recipe → it appears under From Chat for review.`
- **G:** `- **calendar-drag-one-list (feel):** On iPad, open a calendar day with three loose dinner dishes and a placed menu dish. Drag the middle dish → rows keep their height and one gap opens at the destination. In a menu, drag a dish within a day → the gap is the row's height with no extra divider.`
- **H:** `- **planning-handoff-and-calendar-prep (risk):** TestFlight, iPad then iPhone. On Calendar select Dec 22 → AI › Hand off › Days… → Dec 22–27 → Copy Prompt → plan dishes, a new recipe and prep in ChatGPT → AI › Paste a return → accept → the dishes are on their dates. Open Prep on Dec 23 → check a step → it's checked on iPhone.`
- **I:** `- **serve-with-edits-survive (risk):** TestFlight after the CloudKit deploy, iPhone then iPad. Edit a suggested Serve With title on iPhone → on iPad the item has your words and reads Suggested, edited.`
- **J:** `- **note-item-ingredients S1 + S2 (risk):** TestFlight after the CloudKit deploy, iPhone then iPad. On tonight's calendar add a note with two ingredient lines on iPhone → open the note on iPad → the same lines. Ask ChatGPT in a calendar planning hand-off for a note dish with two Shop lines → accept it → both ingredients are on the calendar.`
- **K:** `- **calendar-day-tools-and-range-prep S1 + S2 (feel):** TestFlight build 1375 or later, iPad Pro 13-inch (M5) then iPhone 17 Pro. Open Week for Dec 20–26 → the cells have no hand-off button and weekday labels are readable. Select Dec 25 → Cook these, Prep, Groceries and AI appear without wrapping, and the toolbar shows Today, Guests and Add. AI › Ask now → the Dec 25 chat opens, and tapping it again closes it. On iPhone, scroll below the Month grid → the same controls fit.`

## Done when

- The PR body has a table with one row per lettered claim: the line, the claim, the test (`file:line`), and
  **existing** or **new**. Uncovered claims and **Findings** (D3) follow it.
- `device-passes.md` reflects D4 exactly, and `DONE-LOG.md` has the entry.
- `scripts/verify` passed, and `ran --required` passes (closeout runs it).
- No file under `YesChefApp/`, `YesChefShareExtension/` or `YesChefPackage/Sources/` changed.

## Out of scope

- Fixing anything a finding exposes. That gets its own brief.
- Lapsing feel lines by age. Jon wants passes that need doing kept, so this effort removes only steps a test now
  proves.
- A UI-test target (D1).
