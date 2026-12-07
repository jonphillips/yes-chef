# Effort — A recipe from chat stays in From Chat until it's saved

Status: Dispatched
Summary: Opening a recipe from From Chat no longer uses up the item. It stays in the list, marked In Create Recipe,
until a recipe from it is saved. So when iOS ends the app in the background, the chat's recipe is still there to
reopen. No schema, sync, contract, or helper change.

Implements: [ADR-0060 Amendment 7](../../decisions/ADR-0060-chat-access-over-mcp.md#amendment-7--a-recipe-from-chat-stays-in-from-chat-until-its-saved-2026-12-06).
Queued after [chat-export-on-change](chat-export-on-change.md) (#547). Keeps [ADR-0053](../../decisions/ADR-0053-create-recipe-destination.md)
D4 as it is: the draft is still never persisted.

## Why

Jon opens a recipe from chat, leaves Yes Chef to find a photo, and comes back to a blank Create Recipe and an empty
From Chat list. Open claims the file before anything is written (`ChatAccessInboxModel.open(_: Row)` →
`openAndClaim`), and the draft lives only in memory, so when iOS ends the app nothing is left to reopen. Menus, menu
days and prep plans already claim only after their write. This makes recipes do the same.

## One dispatch, one Yes Chef PR

1. **Open doesn't claim** (Amd 7-D1). For a `json` row, `open(_: Row)` reads the file (`fileClient.read`) and stages
   it. The row stays in `rows`. For a `.ycreturn` whose staged review is `.recipeNew`, `open(_: ReturnRow)` stages as
   now and skips `claim(row, in:)`. Every other `.ycreturn` review still claims at Open, unchanged.
   `ChatAccessInboxFileClient.openAndClaim` then has no caller. Remove it.
2. **The Create Recipe session carries a link to the item** whose text is in its compose box. Staging from From Chat
   sets it. A later paste, an intent, or an accepted incoming offer that replaces the compose text replaces the link
   (with the new item's link) or clears it (with none). A declined offer leaves it. Clear (`reset()`) clears it.
   You choose where it lives and what it holds (the file URL, plus `superseded` for a `.ycreturn`). The constraints:
   - `CreateRecipeModel` doesn't depend on `ChatAccessInboxModel` or the file client;
   - the claim itself runs in `ChatAccessInboxModel`, reusing its claim and `forget` paths, so the row leaves the
     list exactly as a Discard does.
3. **The first successful Save claims the linked item** and clears the link. A later save in the same session has
   nothing left to claim. `alreadyClaimed` is quiet. Any other claim failure leaves the recipe saved and puts
   "Recipe saved, but this item couldn't be cleared: … Discard it." on the row, as `createMenu` does.
4. **The row shows it's open** (Amd 7-D2). While this device's session links to a row, the row reads
   "In Create Recipe" beside its time, and Open switches to Create Recipe without staging again. Discard still works
   on the row. If it's the linked one, it clears the link but leaves the draft alone.
5. **Docs:** mark Amendment 7 accepted and built in the ADR's header and its section.

**Tests:**
- `ChatAccessInboxModelTests`:
  - opening a `json` row stages its text and claims nothing; the row is still listed;
  - a save from the linked session claims that file once, and the row leaves the list;
  - a second save in the same session claims nothing more;
  - Clear, then a save of typed text, claims nothing;
  - opening a second row and accepting the offer, then saving, claims the second and leaves the first listed;
    declining it, then saving, claims the first;
  - Open on the linked row doesn't stage again;
  - `alreadyClaimed` at save is quiet; another claim error leaves the row with the message;
  - a `.ycreturn` `.recipeNew` is claimed (with its superseded files) at save, not at Open; a `.ycreturn` with any
    other review is still claimed at Open.
- A fresh `ChatAccessInboxModel` fed the same unclaimed snapshot (the relaunch case) lists the row again with no
  "In Create Recipe" mark.

**Verification:** `scripts/check-drift.sh`, per `docs/verification.md`.

**Done when:** the tests above pass, `openAndClaim` is gone, Amendment 7 is marked built, and closeout runs
(ADR-0005 D16), appending the device gate below.

## Device gate (Jon)

On the iPhone, stage a recipe from ChatGPT and Open it in From Chat. Back in From Chat, the row reads
"In Create Recipe". Switch to the app switcher and swipe Yes Chef away, then reopen it: the row is back without the
mark, and Open puts the recipe in Create Recipe again. Save it: the row leaves From Chat, and the iPad's From Chat no
longer lists it.
