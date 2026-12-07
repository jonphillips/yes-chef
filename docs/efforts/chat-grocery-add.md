# Effort — A chat adds items to the grocery list

Status: Ready
Summary: A new MCP tool, `add_to_grocery_list`, stages grocery lines that the next foregrounded device adds to the
default list on its own, with no review: a toast says what was added, and each item's source reads From Chat. No
schema, sync or export change.

Implements: [ADR-0060 Amendment 8](../decisions/ADR-0060-chat-access-over-mcp.md#amendment-8--a-chat-adds-items-to-the-grocery-list-with-no-review-2026-12-07).
Queued after [chat-recipe-claim-on-save](archive/chat-recipe-claim-on-save.md); it touches the same `ChatAccessInboxModel`.

## Why

Jon wants to say "add lemons and parmesan" in a chat and find them on the list, without a review screen. A grocery
line only adds and is undone with a swipe, so Amendment 8 lets it skip D3's review.

## One dispatch, one Yes Chef PR

1. **Core: the envelope and the ids.**
   - `ChatAccessStagedGroceryAdd` (beside the other staged envelopes): `version` and `lines: [String]`. A newer
     version fails to decode, as the others do.
   - `DeterministicID.chatGroceryItem(file:line:)` and `chatGrocerySource(file:line:)`, UUIDv5 from the staged file's
     name and the line's index (Amd 8-D2).
   - A pure Core function that applies an envelope to a `Database`: resolve the default list
     (`ensureDefaultList`); if the first line's item id already exists, return `.alreadyApplied`; otherwise add each
     line through the same path as rapid add (`GroceryRapidAddItem(line:)` → `addCustomItem`), with the derived ids,
     source title "From Chat", and the source's `ingredientText` set to the line exactly as sent. `addCustomItem`
     currently sets `ingredientText` to the parsed title and its source title to "Custom". Give it parameters for
     both, with today's values as defaults, rather than a second insert path. Return the list id and the count.
2. **Helper: the tool.** `add_to_grocery_list` in `YesChefMCPServer.stagingTools`, input `{ items: [string] }`,
   `readOnlyHint: false, destructiveHint: false`. Each line must parse with `GroceryRapidAddItem(line:)`; the first
   that doesn't fails the call with `isError: true`, naming it. An empty `items` fails too. On success, write one
   `.ycgrocery` file through the staging folder, and return: "Staged N items. Yes Chef adds them to the default
   grocery list the next time it's open on Jon's iPhone or iPad." Add the tool to the opening of
   `ChatAccessServerInstructions` (Amd 2-D6), with one sentence: use it when Jon asks to add something to his grocery
   list; it needs no review.
3. **App: apply on sight.**
   - `ChatAccessInboxFileClient`: a `ycgrocery` kind, `expiresUnclaimed: false, datesProcessedByClaim: false`.
   - `ChatAccessInboxModel`: when a snapshot holds a current (downloaded) `.ycgrocery` file that isn't claimed, read
     it, run the Core apply in one `database.write`, then claim it and `forget` it. `.alreadyApplied` claims without a
     toast. `alreadyClaimed` is quiet. A failed write leaves the file unclaimed; don't retry in a loop, the next
     snapshot or foreground is the retry. A file that fails to decode becomes a From Chat row, "Grocery add couldn't
     be read", with Discard only. Guard against applying the same file twice while one apply is in flight.
   - After a successful apply, post the grocery-add toast: "Added N items from chat to <list title>". Reuse
     `GroceryAddConfirmation` if it fits; where the toast center lives is your call.
4. **Help and docs.**
   - `AppHelp.groceries` › Adding ingredients gains a bullet: a chat with Yes Chef's tools can add items; they land on
     the default list the next time the app is open, with no review, and a long-press shows **From Chat**
     (standing guard: help page changes with the screen).
   - `docs/CHATGPT-SETUP.md` § Chat access over MCP lists the new tool.
   - Mark Amendment 8 accepted and built in the ADR's header and section.

**Tests:**
- Core apply: adds every line to the default list with parsed title, amount, unit and notes; the source title is
  "From Chat" and `ingredientText` is the line as sent; with no lists, it creates the default list; a second apply of
  the same envelope and file name adds nothing and returns `.alreadyApplied`; ids are stable across calls.
- `addCustomItem` with no new arguments behaves as before (source "Custom", `ingredientText` = title).
- Helper (`YesChefMCPTests`): a valid call writes one `.ycgrocery` file whose envelope round-trips; an unparseable line
  and an empty list each return `isError` and write nothing; the server instructions' opening names
  `add_to_grocery_list`.
- `ChatAccessInboxModelTests`: a downloaded `.ycgrocery` snapshot is applied once and claimed, and no row is listed;
  a still-downloading one waits; a failed write leaves it unclaimed; an undecodable one lists a row with Discard;
  `alreadyClaimed` is quiet.

**Verification:** `scripts/check-drift.sh`, per `docs/verification.md`; rebuild and reinstall the helper per
`CHATGPT-SETUP.md` § After a helper update.

**Done when:** the tests above pass, the tool is live in the installed helper, Amendment 8 is marked built, and
closeout runs (ADR-0005 D16), appending the device gate below.

## Device gate (Jon)

With Yes Chef closed on the iPhone and iPad, ask ChatGPT to "add 2 lemons and a wedge of parmesan to my grocery
list". Open Yes Chef on the iPhone: within a few seconds a toast says two items were added, both are on the default
list, and a long-press on one shows **From Chat**. Open the iPad: no toast, nothing in From Chat, and the list has
each item once.
