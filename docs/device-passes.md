# Device passes & held ops

Jon's checklist: real-device passes owed by merged work, and held ops steps. `NEXT_UP.md`'s **Owed** line
points here. The executor never reads this file; it only appends its own gate through `closeout`.

- **Adding:** `closeout` puts a new gate at the end of **Owed now**, so that list runs oldest to newest. Don't add
  at the top.
- **Clearing:** when a pass clears, the architect or Jon deletes its line and adds a note to `DONE-LOG.md`. The
  DONE-LOG's earlier "Owed" line stays, because it's history. Telling the architect what cleared is enough.
- **Held:** waiting on an ops step or on other work. Move a line to **Owed now** when it can be run.

**Standing state (not a task):** Yes Chef runs on CloudKit Production on both physical devices (`iPad Pro 13-inch
(M5)` and `iPhone 17 Pro`) since the cut finished on 2026-11-01 (`PROD-CUTOVER.md`). Debug builds install as Yes Chef
Dev, on CloudKit Development.

## Owed now
- **create-recipe-calendar-review-fixes S1 + S2 + S3 (one PR):** On iPad Pro 13-inch (M5) (16GB) and iPhone 17 Pro, confirm From Chat Open, Copy, Discard, and whitespace isolation; save edited multi-paragraph Calendar complements with the keyboard up and reopen Edit; repeat the exact proposal-review edit and order from the original text-loss report, because that report is unconfirmed and isn't resolved until this passes (if the text disappears, note where you typed, how many proposals there were, and which button you tapped); edit Source in Create Recipe and an existing recipe, return using Back and swipe-back, and confirm the editor stays put with edits intact; tap the blank part of the Source row, between the text and the chevron, and confirm it opens Source. ([brief](efforts/archive/create-recipe-calendar-review-fixes.md))
- **ChatAccessKit export adoption:** Reinstall the helper and restart the tunnel. In Settings, Refresh updates the export time and size. Backgrounding within 15 minutes doesn't write a new export. From ChatGPT, `search_recipes` and `get_recipe` return content with the export's age. An evicted export reads back inside the 60-second bound, and the helper log shows `chat-access export materialize=…`. After a forced Refresh on the other device, the tools use the newer export and refuse the older ref as stale.
- **kitchen-knowledge-promotion:** The export and the first promotion are done (2026-12-12, version 2, PR on `knowledge/promotion-2026-12-12`). Your export had no mint fix, so the check uses a Greek yogurt fix instead. Install a build with that promotion and confirm the "plain greek yogurt" fix is gone from Name Fixes while "plain greek yogurt" and "plain whole milk greek yogurt" still merge into one item. ([brief](efforts/archive/kitchen-knowledge-promotion.md))
- **dogfood-polish-2026-11-13:** On iPad and iPhone, check dated sorting and new menu selection; menu title scrolling; Fresh rapid-add visibility and focus; Same As labels; rounded grocery quantities; and recipe sharing to Messages and Notes. ([brief](efforts/archive/dogfood-polish-2026-11-13.md))
- **family-cookbooks S5 visiting polish:** On iPad and iPhone, accept an invitation while the app is force-quit and running and confirm it opens the cookbook; check In My Recipes in the list, Power Browser, and Lens shelves; open a recipe from a Lens shelf and from its See all, and confirm it opens the cookbook's recipe; tap Open on the copy toast; verify a copied full-size photo; use Copy Them Too and follow related and serve-with links; and confirm Focus hides the list while keeping the screen awake. ([brief](efforts/archive/family-cookbooks.md))
- **SQLiteData 1.13.0 rebase (patch 1 only; no app schema change):** Before installing, back up the iPad and note the Sync screen's "couldn't be saved here" count. On the first build with it, installed as an update on both devices: the library opens with counts unchanged, the parked count settles to 0, and an edit on each device (including a new recipe note and an instruction step, which are single-parent rows) arrives on the other. With the app force-quit, save a recipe from the share extension and confirm it uploads on next launch. Afterwards, don't install a Debug build from before this PR on either device: SQLiteData's metadatabase gains two migrations, and older Debug builds assert on launch (Release tolerates it). ([PATCH.md](https://github.com/jonphillips/jon-platform/blob/main/Vendor/sqlite-data/PATCH.md), now in jon-platform)
- **lenses-tab LT the Lenses tab:** On iPad, build a Lens with three suggested shelves and a custom shelf, then check Lens-scoped counts and Everything else shrinking. Save a Lens from Power Browser and confirm it opens in edit mode. On iPhone or as a cookbook viewer, browse cookbook Lenses, open a shelf recipe, copy a shelf, and build a Lens from copied recipes. ([brief](efforts/archive/lenses-tab.md))
- **grocery-move-items MV move selected grocery items to another list:** On iPhone 17 Pro and iPad Pro 13-inch, verify Select Items, selection across purchased and assumed pantry rows, Move to merging matching lines, and Done and list-switch behavior. ([brief](efforts/archive/grocery-move-items.md))
- **chat-access-export-refresh (Part 1 in jon-platform, then Part 2 here):** On iPhone, after Settings → Chat Access shows a last export more than 15 minutes old, background Yes Chef and confirm chat reads an export from just now; Settings → Refresh then shows a new Last export time. ([brief](efforts/archive/chat-access-export-refresh.md))
- **shared-icloud-folder Dispatch 1:** After the architect moves the old backups on the Mac, verify Files shows jon-platform with Fit Happens and Yes Chef, the old automatic backups are in jon-platform/Yes Chef/Backups, Back Up Now and Restore open there, and the top-level Yes Chef folder is gone on iPhone and Mac. ([brief](efforts/archive/shared-icloud-folder.md))
- **chat-export-on-change Dispatch 1 (jon-platform package PR, then the Yes Chef PR):** On iPhone, refresh Chat Access, save a new recipe and switch to ChatGPT immediately; confirm chat finds it and export age is about 0 minutes. Then switch away and back without edits; confirm Last export time is unchanged. ([brief](efforts/archive/chat-export-on-change.md))
- **chat-recipe-claim-on-save Dispatch 1 (one Yes Chef PR):** On iPhone, stage a recipe from ChatGPT and Open it in From Chat. Confirm the row reads In Create Recipe. Swipe Yes Chef away in the app switcher and reopen: the row returns without the mark, and Open stages the recipe again. Save it: the row leaves From Chat, and From Chat on iPad no longer lists it. ([brief](efforts/archive/chat-recipe-claim-on-save.md))
- **chat-grocery-add:** TestFlight, iPhone then iPad. With Yes Chef closed, ask ChatGPT to add 2 lemons and a wedge of parmesan to the grocery list → open Yes Chef on iPhone → toast says two items were added; both are on the default list; long-press shows From Chat → open iPad → no toast or From Chat item; each item appears once. ([brief](efforts/archive/chat-grocery-add.md))
- **sync-not-applied-diagnosis (jon-platform #290, Yes Chef #556), on a TestFlight build after #556:** On the iPad (Settings → Sync): confirm the parked row names its recipe; tap Check iCloud and confirm the parent state appears; tap Copy Details and confirm the report copies. Paste the report to the architect: it's the readout for the fix. On the iPhone with no parked records: confirm the section is absent. ([brief](efforts/archive/sync-not-applied-diagnosis.md))
- **overwrite-sync-loss S2 (jon-platform #292, Yes Chef #560), on a TestFlight build after #560:** On the iPhone, Settings → Sync → Check iCloud lists the Spanish Croquetas rows (about 58) under "On this device, never sent to iCloud". Tap Copy Details and paste the report to the architect: its reasons are the evidence for upstream. Tap Re-upload. After a sync, Spanish Croquetas is whole on the iPad, and Settings → Sync reads 0 couldn't be saved here on both devices. ([brief](efforts/overwrite-sync-loss.md))
- **chat-labels-and-images: S2 (a real photo).:** Test the current app on iPad Pro 13-inch (M5) and iPhone 17 Pro. In ChatGPT, request a recipe from a published page → confirm it calls get_labels, stages the page photo and vocabulary labels, and Create Recipe shows existing labels accepted, new labels off, and the photo source with Remove. Request an invented recipe → confirm it arrives with labels and no photo. ([brief](efforts/archive/chat-labels-and-images.md))
- **guests-on-the-calendar: S2 (UI: the guest sheet, the agenda line, the Guests screen).:** TestFlight, iPad then iPhone. On the calendar select Sat Dec 12 → Add → Guests… → Dinner → add Beth and Tony → Done → see With Beth, Tony and the guest glyph. Add Beth to a future dinner with no dishes → see the agenda line. Open Guests → Beth → confirm the upcoming dinner, past dishes, and recipe navigation. Add a note to Tony → confirm the same guests and note after sync on iPhone. ([brief](efforts/archive/guests-on-the-calendar.md))
- **ingredient-parser-misses:** Installed build, iPad. Open the ginger, chicken breast and garlic recipes → their ingredient lines read correctly and remain unchanged; add one to a grocery list → the items read ginger, chicken breast and garlic and each gets a store area; in Name Fixes delete cloves garlic → clove and 6 tablespoon → unsalted butter → both fixes are no longer needed. ([brief](efforts/archive/ingredient-parser-misses.md))
- **make-ahead-advance-trip:** iPad. Open Thanksgiving Week 2026 → Groceries → Add Ingredients → Split into two trips → Fresh trip on reads Day 4 · Wed Nov 25; early prep dishes appear on Advance with Needed Day labels; a shared ingredient appears on both lists; change Fresh to Day 2 and confirm fewer lines are on Advance; cancel. ([brief](efforts/archive/make-ahead-advance-trip.md))
- **suspend-shared-store:** On iPhone 17 Pro and iPad, edit a recipe on iPad, background and lock the iPhone within seconds three times, and confirm edits arrive. Share and save two web pages in a row, switching away immediately after each save. Leave Yes Chef unopened for a day of normal iPad edits. Confirm no new YesChef 0xdead10cc reports, the iPad edits appear on iPhone, and Settings → Sync shows no start error. ([brief](efforts/archive/suspend-shared-store.md))
- **calendar-reorder-and-range-groceries:** Installed build, iPad then iPhone. Open Thu Dec 24 on Calendar → drag potatoes above pork → switch days and return → order persists on both devices. Groceries → From Dec 19, To Dec 27 → loose and Christmas menu dishes appear. Split into two trips → Fresh trip on Wed Dec 23, Trip name Christmas → Add → Christmas — Advance and Christmas — Fresh exist and Dec 24 dishes show carts. Add Dec 22–28 → covered dishes start unchecked under Already on a list. In a ChatGPT complement hand-off chat, request a new recipe → it appears under From Chat for review. ([brief](efforts/archive/calendar-reorder-and-range-groceries.md))
- **calendar-drag-one-list:** On iPad, open a calendar day with three loose dinner dishes and a placed menu dish in the same dinner. Drag the middle dish → rows keep their height and one gap opens at the destination. Drop it first, switch days and return → order holds and the menu dish stays last and cannot drag. In a menu, drag a dish within a day → the gap is the row’s height with no extra divider. ([brief](efforts/archive/calendar-drag-one-list.md))
- **planning-handoff-and-calendar-prep:** TestFlight after the CloudKit deploy, iPad then iPhone. On Calendar choose AI › Hand off › Days… for Dec 22–27 and copy the prompt → plan dishes, a new recipe and prep in ChatGPT. Paste and accept → the recipe appears in From Chat and dishes appear on their dates. Open Prep on Dec 23 → calendar and menu steps appear together. Check a step → it syncs to iPhone. Add a step and delete its dish → its steps disappear. In the Christmas menu hand off Menu and paste dishes and prep → both appear in the menu. ([brief](efforts/archive/planning-handoff-and-calendar-prep.md))
- **handoff-paste-errors:** On iPad, in Browser capture a recipe with comments, choose Curate and Copy Prompt, then paste a return with a commentNumbers list missing its brackets → the alert identifies invalid JSON and its line and column without mentioning a contract marker. Fix the brackets and paste everything on one line → the tips appear for review. ([brief](efforts/archive/handoff-paste-errors.md))
- **bring-in-places-by-time:** On iPad, in the Christmas menu (multi-day, timed prep), Add Menu a menu whose prep has a time on one of those days → the copied step sits at its time among that day's steps, not at the bottom. In an Adjust hand-off, paste a brief that lists three changes → the review shows all three. ([brief](efforts/archive/bring-in-places-by-time.md))
- **serve-with-edits-survive:** TestFlight after the CloudKit deploy, iPhone then iPad. On a recipe with suggested Serve With items, edit a suggestion’s title → it reads Suggested, edited. Regenerate Serve With → the edited item keeps your words and unedited suggestions are replaced. Open the recipe on iPad → the edited item matches. ([brief](efforts/archive/serve-with-edits-survive.md))
- **note-item-ingredients S1:** TestFlight after the CloudKit deploy, iPhone then iPad. On tonight’s calendar add a note “Roast broccolini” with 1 bunch broccolini and 1/4 cup sliced almonds → Add the day to Groceries → both appear with the note’s title as source. Remove the note’s contribution → both go. Open the note on iPad → the same lines appear. ([brief](efforts/archive/note-item-ingredients.md))
- **note-item-ingredients S2:** TestFlight after the CloudKit deploy, iPhone. Ask ChatGPT in a calendar planning handoff for a note dish with two Shop lines → accept it and see both ingredients on the calendar. Add the day to groceries → both appear with the note title as their source. ([brief](efforts/archive/note-item-ingredients.md))
- **calendar-day-tools-and-range-prep S1:** On iPad then iPhone, open Week for Dec 20–26 and confirm the cells have no hand-off button and weekday labels are readable. Select Dec 25 → Cook these, Prep, Groceries and AI appear without wrapping; the toolbar shows Today, Guests and Add. AI › Hand off › Days… → Dec 22–27 → Copy Prompt, then AI › Paste a return → review opens. AI › Ask now opens the Dec 25 chat and toggles it closed. Groceries opens the From/To sheet on Dec 25. On iPhone, scroll below the Month grid and confirm the same controls fit. ([brief](efforts/archive/calendar-day-tools-and-range-prep.md))
- **calendar-day-tools-and-range-prep S2:** Build from main after #595 on iPad Pro 13-inch (M5) (16GB), then iPhone 17 Pro. Open Prep on Dec 25 → the single-day sections appear. Select Dec 20–26 → days with steps appear, Christmas menu steps sit under the menu title, and Get ahead comes last. Tap next → Dec 27–Jan 2. Return and move a Dec 23 calendar step to Dec 20 → it is last on Dec 20 and gone from Dec 23. Add a dish-linked step with Any time before the dish → it appears in Get ahead. ([brief](efforts/archive/calendar-day-tools-and-range-prep.md))
- **Check iCloud across devices:** Build from main after this PR merges, on iPad and iPhone. Close Yes Chef on iPhone and change several grocery items on iPad. Open Yes Chef on iPhone and immediately run Check iCloud → new rows appear under Not on this device yet or are absent, and never appear above Delete from iCloud. Check again a minute later → No missing or leftover records found. ([brief](efforts/archive/leftover-check-unfetched-records.md))

## Held

- **Cockpit Find handoff — the two-app round trip ([ADR-0058](decisions/ADR-0058-cockpit-find-referral-transport.md), PRs [#322](https://github.com/jonphillips/yes-chef/pull/322) + [#325](https://github.com/jonphillips/yes-chef/pull/325)), no schema.** This is Cockpit's S-join, so it is owed **after Cockpit S-c2** (verdict drain) lands; until then, Yes
  Chef's half can only be seen in `AppLog.handoff`. On device:
  - Send a multi-recipe email from Cockpit; Create Recipe opens with its provenance.
  - Save two candidates from one multi-recipe email; the Find shows both admitted, with no id seen and no hop.
  - Kill Yes Chef between the two saves; on relaunch, confirm Cockpit receives the first admission rather than a dismissal (the transient review session itself is not restored).
  - Glance back at Cockpit mid-review; the referral is **not** dismissed, and a later save still admits it.
  - Kill Yes Chef mid-review; the next launch dismisses it.
  - The Shortcuts "Capture a Recipe from Text" action shows only its text field.
- **[ADR-0030](decisions/ADR-0030-local-backup-and-restore.md) S2 — deliberately held.** The export → restore → re-enable-sync round-trip **passed on two simulators 2026-07-29** (isolated test
  container), which also closed OQ1. OQ6 is now diagnosed (Amendment 3): a naive real-device restore can be
  **silently clobbered by any peer's in-flight delete**, so **hold the real-device pass until the enforced restore
  procedure gates it** (quiesce peers → restore on one → reinstall peers). When it runs, follow that procedure —
  and **Undo Last Restore** is untested at all and rode the same broken binding as restore, so exercise it too.
  `PROD-CUTOVER.md` Step 9 has since run a real-device restore; Undo Last Restore still has no recorded pass.

## Run sheet

The 14 gates above, as four sittings and a later one, written 2026-12-09 against `main` at f2d5f68. TestFlight build
1333 (352d2d3) carries the code for every gate in sittings 1–4, so they need no new build. sync-not-applied-diagnosis
(#556, merged after) needs a newer build, so it's in sitting 5. Each step
ends with the gates it serves, and a gate clears once every step that names it passes. Report a sitting as "all
pass", or give the step numbers that didn't, with a screenshot. The architect then deletes the cleared lines in a
plan PR, with a DONE-LOG note. Steps are written as paragraphs, not a list, so `jon-todo` counts only the gates.

**Already done, so skip it in any gate above.** Checked on the mini, 2026-12-09:
- The cookbook container's Production schema matches Development (`cktool`), and builds 1310–1333 processed with its
  entitlement, so the Held "family-cookbooks §S3 publish" entry is gone.
- The old automatic backups are already in `jon-platform/Yes Chef/Backups` (Oct 27 onward), so shared-icloud-folder's
  "after the architect moves the old backups" is met.
- The helper was reinstalled on 2026-12-08, after #553, and the tunnel is running. That covers ChatAccessKit's
  "reinstall the helper and restart the tunnel" and chat-grocery-add's "the tool is live".
- SQLiteData 1.13.0 first shipped in build 1307 (2026-11-15), and both devices have installed every build since, so
  its "back up first" and "first build, installed as an update" parts are past. Its warning still stands: never
  install a Debug build from before #526.

**Leave Spanish Croquetas (Master Recipe) alone on both devices.** Its ingredient section is the iPad's one record
that "couldn't be saved here", and [sync-not-applied-diagnosis](efforts/archive/sync-not-applied-diagnosis.md) needs it as
it is. That's why SQLiteData's "parked count settles to 0" is in sitting 5.

### 1 · iPhone and ChatGPT (about 30 minutes, iPad's Yes Chef closed)

Before you start, force-quit Yes Chef on both devices and leave it for 15 minutes. Don't open it on the iPad until
sitting 2.

**1.1** Open Yes Chef on the iPhone → Settings → Chat Access → Last export is more than 15 minutes old. Send Yes Chef
to the background, then ask ChatGPT to find a recipe you have → it answers from an export about 0 minutes old. Back
in Yes Chef → Settings → Chat Access → **Refresh** → Last export time and size change at once. Keep this ChatGPT
conversation for 2.3. *(chat-access-export-refresh, ChatAccessKit export adoption)*

**1.2** Create Recipe → a recipe titled "Run Sheet Soup" with one ingredient → **Save**. Switch to ChatGPT at once
and ask it to find Run Sheet Soup → it finds it, and the export age is about 0 minutes. Back in Yes Chef, change
nothing, switch away and back → Settings → Chat Access shows the same Last export time as after the save.
*(chat-export-on-change, ChatAccessKit export adoption)*

**1.3** Swipe Yes Chef away in the app switcher. Ask ChatGPT to "add 2 lemons and a wedge of parmesan to my grocery
list". Open Yes Chef → within a few seconds a toast says two items were added; both are on the default list; a
long-press on one shows **From Chat**. *(chat-grocery-add)*

**1.4** Ask ChatGPT to stage three recipes in Yes Chef. From Chat → **Open** the first → it's in Create Recipe. Back
in From Chat → its row reads "In Create Recipe". Swipe Yes Chef away and reopen → the row is back without the mark,
and **Open** puts it in Create Recipe again. **Save** → the row leaves From Chat. *(chat-recipe-claim-on-save)*

**1.5** On the second row: tap **Copy** → the row stays and nothing opens. Tap the blank space between the buttons in
a few places → nothing happens. **Discard** the third → only it goes. Tap **Open** on the second several times fast
→ it opens in Create Recipe and is never discarded. If a chat return row is in From Chat, repeat Copy and the blank
space on it. *(create-recipe-calendar-review-fixes)*

**1.6** In that Create Recipe draft, open **Source** and edit it → **Back** → you stay in the editor with the edit
kept. Open Source again, edit, swipe back → the same. Tap the blank part of the Source row, between the text and the
chevron → Source opens. Cancel the draft. On an existing recipe, **Edit** → Source → the same Back and swipe-back
checks → **Cancel** → its Source is unchanged. *(create-recipe-calendar-review-fixes)*

**1.7** Open any recipe except the croquetas → add a note and an instruction step. Force-quit Yes Chef. In Safari,
share a recipe page to Yes Chef and save it from the share sheet. Open Yes Chef → the recipe is there. Sitting 2
checks all three arrived. *(SQLiteData 1.13.0 rebase)*

### 2 · The iPad (about 60 minutes, after sitting 1)

**2.1** Open Yes Chef → no grocery toast and no grocery item in From Chat. The default list has lemons and parmesan,
once each. From Chat doesn't list 1.4's saved recipe. Run Sheet Soup, the shared recipe, and 1.7's note and step
are all here. Settings → Sync → note what it says: "1 couldn't be saved here" is the croquetas. More than 1 →
screenshot. *(chat-grocery-add, chat-recipe-claim-on-save, SQLiteData 1.13.0 rebase)*

**2.2** On another recipe, add a note and an instruction step. Sitting 3 checks them on the iPhone. *(SQLiteData
1.13.0 rebase)*

*Chat, from the iPad's side*

**2.3** Settings → Chat Access → **Refresh**. On the iPhone, in 1.1's ChatGPT conversation, ask it to open one of the
recipes from its first search → it refuses the old ref as stale and answers from the newer export. *(ChatAccessKit
export adoption)*

**2.4** Tell the architect "evict", or on the mini run `brctl evict` on the newest file in
`~/Library/Mobile Documents/iCloud~com~jonphillips~yeschef/MCP/Exports`. Ask ChatGPT about a recipe → it answers
within a minute, and the last line of `~/Library/Logs/mcp-tunnel/yeschef.err.log` is a new `chat-access export
materialize=` under 60 seconds. *(ChatAccessKit export adoption)*

*Menus and groceries*

**2.5** Menus opens on **Dated**, newest first. **Undated** is alphabetical. Add a menu → it lands in Undated,
selected. Open Thanksgiving Week → its title sits above Day 1 and scrolls away with the dishes, and nothing draws
under the toolbar. Delete the new menu. *(dogfood-polish-2026-11-13)*

**2.6** On a menu day, **Hand off · Complement** (or **Paste · Complement**) for two or more proposals. In the review,
add two paragraphs to one proposal's note. With the keyboard still up, add it → open that item's **Edit** → both
paragraphs are there. Then do exactly what you did when the text went missing originally: the same edit, in the same
order. If text disappears, note where you typed, how many proposals there were, and which button you tapped.
*(create-recipe-calendar-review-fixes)*

**2.7** Groceries → the Thanksgiving Fresh list → its name shows without pulling down. Rapid-add three items in a row
→ the field stays put and focused. **Same As…** on minced fresh mint → it's under Matching, not in the list. Rebuild
the Fresh list → parsley reads `1 ⅛ cup` and mint `½ cup`. If the Thanksgiving lists are gone, skip the rebuild and
say so. *(dogfood-polish-2026-11-13)*

**2.8** Add lemons to a second list. Back on the default list → List Actions → **Select Items** → a square checkbox
replaces each purchase circle. Tap a purchased row and an assumed-pantry row → they select and nothing checks off.
Select the lemons and parmesan → **Move to** the second list → the lemons merge into its lemons line, and the
parmesan arrives as it was. Select something, then switch lists → Select ends. Select again → **Done** → it ends with
nothing moved. *(grocery-move-items)*

**2.9** On the souvlaki → ⋯ → **Share Recipe…** → Messages (to yourself), then Notes → each reads cleanly, with its
sections and steps. *(dogfood-polish-2026-11-13)*

*Lenses, the editor, knowledge*

**2.10** Lenses → **New Lens** → add three suggested shelves and one custom shelf → the tray, the Lens-scoped counts,
and Everything else getting smaller as shelves go in. Power Browser → a query → **Save as Lens** → it opens in edit
mode. *(lenses-tab)*

**2.11** Repeat 1.6 (Source, new and existing recipe). *(create-recipe-calendar-review-fixes)*

**2.12** Done 2026-12-12: you exported, and the architect promoted it.

### 3 · iPhone again (about 25 minutes, after sitting 2)

**3.1** 2.2's note and step are here. Settings → Sync → note what it says. *(SQLiteData 1.13.0 rebase)*

**3.2** Repeat 2.5 (Menus), 2.6 (one complement edit, keyboard up), 2.7 (without the rebuild), 2.8 (Select Items
and Move to) and 2.9 (Share Recipe) → the same, and nothing is cut off or under the toolbar.
*(dogfood-polish-2026-11-13, create-recipe-calendar-review-fixes, grocery-move-items)*

**3.3** Files → iCloud Drive → **jon-platform** holds **Fit Happens** and **Yes Chef**, and
`jon-platform/Yes Chef/Backups` has the old automatic backups. There's no top-level Yes Chef folder. Settings →
**Back Up Now** → the Save sheet opens in `jon-platform/Yes Chef/Backups` → Save. **Restore…** opens there too →
Cancel. On the Mac, Finder → iCloud Drive → no top-level Yes Chef folder. *(shared-icloud-folder)*

### 4 · With Wendy (her phone and your iPad, about 25 minutes)

**4.1** If Wendy isn't a Yes Chef tester yet, add her to the internal group, and she installs build 1333 and opens it
once. On the iPad → Settings → Family Cookbook → **Share My Recipes** → in the sharing sheet, remove her if she's
there, then add her. With Yes Chef force-quit on her phone, she accepts from Messages → it opens on your cookbook
while the first fetch counts up. Remove and re-add her once more; she accepts with the app running, on another tab →
the same. *(family-cookbooks S5)*

**4.2** She copies a recipe with a photo → taps **Open** on the toast → her copy opens, and its hero is the full
photo, not the blurry thumbnail. *(family-cookbooks S5)*

**4.3** That recipe shows **In My Recipes** in the cookbook's list, in the Power Browser and on a Lens shelf. She
copies another → its row gets the mark without leaving the cookbook. *(family-cookbooks S5)*

**4.4** She copies a recipe whose related or serve-with recipes she doesn't have → **Copy Them Too** → in the copy,
the related and serve-with links open her copies. *(family-cookbooks S5)*

**4.5** Lenses tab → your cookbook's Lenses, from the Lenses tab and from the cookbook. Open a shelf recipe, and one
from its **See all** → each opens the cookbook's recipe. **Copy shelf**, then build a Lens of her own from the copied
recipes. *(lenses-tab, family-cookbooks S5)*

**4.6** Focus in a cookbook needs an iPad that's invited to a cookbook. If Wendy has one: open a cookbook recipe →
**Focus** → the list hides and the screen stays awake. If no iPad can, tell the architect. *(family-cookbooks S5)*

### 5 · Later

**5.1** When the next TestFlight build installs (it carries the 2026-12-12 promotion): Groceries → **Name Fixes** →
the "plain greek yogurt" fix is gone. Add "plain greek yogurt" and "plain whole milk greek yogurt" to a list → they
merge into one item. *(kitchen-knowledge-promotion)*

**5.2** When a TestFlight build after #556 installs, on the iPad: Settings → Sync shows **Couldn't save here** with one
row, named Spanish Croquetas (Master Recipe). Tap **Check iCloud**: the row gains its parent's iCloud state. Tap **Copy
Details** and paste the report to the architect. On the iPhone, the section isn't there. *(sync-not-applied-diagnosis)*

**5.3** When [overwrite-sync-loss](efforts/overwrite-sync-loss.md) ships (5.2's report specified it): Settings → Sync reads 0 couldn't be saved here on both
devices. *(SQLiteData 1.13.0 rebase)*
