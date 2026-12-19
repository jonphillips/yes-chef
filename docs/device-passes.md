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
- **create-recipe-calendar-review-fixes S1 + S2 + S3 (one PR) (risk):** TestFlight, iPhone. Ask ChatGPT to stage two recipes → in From Chat, tap the blank space between a row's buttons in a few places → nothing happens. **Discard** the first → only it goes. Tap **Open** on the second several times fast → it opens in Create Recipe and is never discarded. ([brief](efforts/archive/create-recipe-calendar-review-fixes.md))
- **kitchen-knowledge-promotion (risk):** TestFlight build 1375 or later, iPad. Groceries → **Name Fixes** → the "plain greek yogurt" fix is gone. Add "plain greek yogurt" and "plain whole milk greek yogurt" to a list → they merge into one item. ([brief](efforts/archive/kitchen-knowledge-promotion.md))
- **family-cookbooks S5 visiting polish (risk):** TestFlight, your iPad and Wendy's phone. Share My Recipes with her → with Yes Chef force-quit on her phone she accepts from Messages → it opens on your cookbook; remove and re-add her, and she accepts with the app running on another tab → the same. She copies a recipe with a photo → **Open** on the toast → her copy's hero is the full photo, not a blurry thumbnail. She copies a recipe whose related or serve-with recipes she doesn't have → **Copy Them Too** → those links in her copy open her copies. ([brief](efforts/archive/family-cookbooks.md))
- **chat-access-export-refresh (Part 1 in jon-platform, then Part 2 here) (risk):** TestFlight, iPhone then iPad. On iPhone, after Settings → Chat Access shows a last export more than 15 minutes old, background Yes Chef and ask ChatGPT to find a recipe → it answers from an export from just now; Settings → **Refresh** → a new Last export time and size. On iPad, **Refresh** → in the same ChatGPT conversation, ask it to open a recipe from its first search → it refuses the old ref as stale and answers from the newer export. Tell the architect "evict", then ask ChatGPT about a recipe → it answers within a minute (the architect reads the helper log's `chat-access export materialize=` line). ([brief](efforts/archive/chat-access-export-refresh.md))
- **shared-icloud-folder Dispatch 1 (risk):** TestFlight, iPhone, then the Mac. Files → iCloud Drive → **jon-platform** holds Fit Happens and Yes Chef, and there's no top-level Yes Chef folder. Settings → **Back Up Now** → the Save sheet opens in `jon-platform/Yes Chef/Backups` → Save. **Restore…** → opens there too → Cancel. On the Mac, Finder → iCloud Drive → no top-level Yes Chef folder. ([brief](efforts/archive/shared-icloud-folder.md))
- **chat-export-on-change Dispatch 1 (jon-platform package PR, then the Yes Chef PR) (risk):** TestFlight, iPhone. Refresh Chat Access, save a new recipe and switch to ChatGPT at once → chat finds it, and the export age is about 0 minutes. Switch away and back without edits → Last export time is unchanged. ([brief](efforts/archive/chat-export-on-change.md))
- **chat-recipe-claim-on-save Dispatch 1 (one Yes Chef PR) (risk):** TestFlight, iPhone then iPad. Stage a recipe from ChatGPT and **Open** it from From Chat → the row reads In Create Recipe. Swipe Yes Chef away in the app switcher and reopen → the row is back without the mark, and **Open** stages it again. **Save** → the row leaves From Chat, and From Chat on iPad no longer lists it. ([brief](efforts/archive/chat-recipe-claim-on-save.md))
- **chat-grocery-add (risk):** TestFlight, iPhone then iPad. With Yes Chef closed, ask ChatGPT to add 2 lemons and a wedge of parmesan to the grocery list → open Yes Chef on iPhone → toast says two items were added; both are on the default list; long-press shows From Chat → open iPad → no toast or From Chat item; each item appears once. ([brief](efforts/archive/chat-grocery-add.md))
- **overwrite-sync-loss S2 (jon-platform #292, Yes Chef #560), on a TestFlight build after #560 (risk):** On the iPhone, Settings → Sync → Check iCloud lists the Spanish Croquetas rows (about 58) under "On this device, never sent to iCloud". Tap Copy Details and paste the report to the architect: its reasons are the evidence for upstream. Tap Re-upload. After a sync, Spanish Croquetas is whole on the iPad, and Settings → Sync reads 0 couldn't be saved here on both devices. ([brief](efforts/overwrite-sync-loss.md))
- **chat-labels-and-images: S2 (a real photo). (feel):** Test the current app on iPad Pro 13-inch (M5) and iPhone 17 Pro. In ChatGPT, request a recipe from a published page → confirm it calls get_labels, stages the page photo and vocabulary labels, and Create Recipe shows existing labels accepted, new labels off, and the photo source with Remove. Request an invented recipe → confirm it arrives with labels and no photo. ([brief](efforts/archive/chat-labels-and-images.md))
- **guests-on-the-calendar: S2 (UI: the guest sheet, the agenda line, the Guests screen). (risk):** TestFlight, iPad then iPhone. On the calendar select Sat Dec 12 → Add → Guests… → Dinner → add Beth and Tony → Done → see With Beth, Tony and the guest glyph. Add Beth to a future dinner with no dishes → see the agenda line. Open Guests → Beth → confirm the upcoming dinner, past dishes, and recipe navigation. Add a note to Tony → confirm the same guests and note after sync on iPhone. ([brief](efforts/archive/guests-on-the-calendar.md))
- **ingredient-parser-misses (feel):** Installed build, iPad. Open the ginger, chicken breast and garlic recipes → their ingredient lines read correctly and remain unchanged; add one to a grocery list → the items read ginger, chicken breast and garlic and each gets a store area; in Name Fixes delete cloves garlic → clove and 6 tablespoon → unsalted butter → both fixes are no longer needed. ([brief](efforts/archive/ingredient-parser-misses.md))
- **make-ahead-advance-trip (feel):** iPad. Open Thanksgiving Week 2026 → Groceries → Add Ingredients → Split into two trips → Fresh trip on reads Day 4 · Wed Nov 25; early prep dishes appear on Advance with Needed Day labels; a shared ingredient appears on both lists; change Fresh to Day 2 and confirm fewer lines are on Advance; cancel. ([brief](efforts/archive/make-ahead-advance-trip.md))
- **suspend-shared-store (risk):** TestFlight, iPhone 17 Pro and iPad. On iPad, edit a recipe, adding a note and an instruction step, then background and lock the iPhone within seconds → the edits arrive; do it three times. Share and save two web pages in a row, switching away immediately after each save, and once with Yes Chef force-quit → each recipe is there and reaches the other device. Leave Yes Chef unopened on iPhone for a day of normal iPad edits → the iPad edits appear on iPhone, there are no new YesChef 0xdead10cc reports, and Settings → Sync shows no start error. ([brief](efforts/archive/suspend-shared-store.md))
- **calendar-reorder-and-range-groceries (risk):** Installed build, iPad then iPhone. Open Thu Dec 24 on Calendar → drag potatoes above pork → switch days and return → order persists on both devices. Groceries → From Dec 19, To Dec 27 → loose and Christmas menu dishes appear. Split into two trips → Fresh trip on Wed Dec 23, Trip name Christmas → Add → Christmas — Advance and Christmas — Fresh exist and Dec 24 dishes show carts. Add Dec 22–28 → covered dishes start unchecked under Already on a list. In a ChatGPT complement hand-off chat, request a new recipe → it appears under From Chat for review. ([brief](efforts/archive/calendar-reorder-and-range-groceries.md))
- **calendar-drag-one-list (feel):** On iPad, open a calendar day with three loose dinner dishes and a placed menu dish in the same dinner. Drag the middle dish → rows keep their height and one gap opens at the destination. Drop it first, switch days and return → order holds and the menu dish stays last and cannot drag. In a menu, drag a dish within a day → the gap is the row’s height with no extra divider. ([brief](efforts/archive/calendar-drag-one-list.md))
- **planning-handoff-and-calendar-prep (risk):** TestFlight, iPad then iPhone. On Calendar select Dec 22 → AI › Hand off › Days… → Dec 22–27 → Copy Prompt → plan dishes, a new recipe and prep in ChatGPT. AI › Paste a return → accept → the recipe appears in From Chat and the dishes on their dates. Open Prep on Dec 23 → check a step → it's checked on iPhone. Add a step to a dish, then delete the dish → its steps disappear. In the Christmas menu hand off Menu and paste dishes and prep → both appear in the menu. ([brief](efforts/archive/planning-handoff-and-calendar-prep.md))
- **handoff-paste-errors (feel):** On iPad, in Browser capture a recipe with comments, choose Curate and Copy Prompt, then paste a return with a commentNumbers list missing its brackets → the alert identifies invalid JSON and its line and column without mentioning a contract marker. Fix the brackets and paste everything on one line → the tips appear for review. ([brief](efforts/archive/handoff-paste-errors.md))
- **bring-in-places-by-time (feel):** On iPad, in the Christmas menu (multi-day, timed prep), Add Menu a menu whose prep has a time on one of those days → the copied step sits at its time among that day's steps, not at the bottom. In an Adjust hand-off, paste a brief that lists three changes → the review shows all three. ([brief](efforts/archive/bring-in-places-by-time.md))
- **serve-with-edits-survive (risk):** TestFlight after the CloudKit deploy, iPhone then iPad. On a recipe with suggested Serve With items, edit a suggestion’s title → it reads Suggested, edited. Regenerate Serve With → the edited item keeps your words and unedited suggestions are replaced. Open the recipe on iPad → the edited item matches. ([brief](efforts/archive/serve-with-edits-survive.md))
- **note-item-ingredients S1 + S2 (risk):** TestFlight after the CloudKit deploy, iPhone then iPad. On tonight’s calendar add a note “Roast broccolini” with 1 bunch broccolini and 1/4 cup sliced almonds → Add the day to Groceries → both appear with the note’s title as source. Remove the note’s contribution → both go. Open the note on iPad → the same lines appear. Then ask ChatGPT in a calendar planning hand-off for a note dish with two Shop lines → accept it → both ingredients are on the calendar; add the day to groceries → both appear with the note title as their source. ([brief](efforts/archive/note-item-ingredients.md))
- **calendar-day-tools-and-range-prep S1 + S2 (feel):** TestFlight build 1375 or later, iPad Pro 13-inch (M5) then iPhone 17 Pro. Open Week for Dec 20–26 → the cells have no hand-off button and weekday labels are readable. Select Dec 25 → Cook these, Prep, Groceries and AI appear without wrapping; the toolbar shows Today, Guests and Add. AI › Ask now → the Dec 25 chat opens, and tapping it again closes it. Groceries → the From/To sheet opens on Dec 25. Prep → the single-day sections. Select Dec 20–26 → days with steps appear, Christmas menu steps sit under the menu title, and Get ahead comes last; tap next → Dec 27–Jan 2. Move a Dec 23 calendar step to Dec 20 → it's last on Dec 20 and gone from Dec 23. Add a dish-linked step with Any time before the dish → it appears in Get ahead. On iPhone, scroll below the Month grid → the same controls fit. ([brief](efforts/archive/calendar-day-tools-and-range-prep.md))
- **Check iCloud across devices (risk):** Build from main after #597 (not in build 1375), on iPad and iPhone. Close Yes Chef on iPhone and change several grocery items on iPad. Open Yes Chef on iPhone and immediately run Check iCloud → new rows appear under Not on this device yet or are absent, and never appear above Delete from iCloud. Check again a minute later → No missing or leftover records found. ([brief](efforts/archive/leftover-check-unfetched-records.md))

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

Rewritten 2026-12-19 against `main` at 4486de9, replacing the 2026-12-09 sheet. TestFlight build 1375 (ebfa89c)
carries the code for every gate above except Check iCloud across devices, which needs a build after #597. Each
sitting names its gates. Run each gate's line as written, in the order given; a gate clears when its line passes.
Report a sitting as "all pass", or give the gates that didn't, with a screenshot. The architect then deletes the
cleared lines in a plan PR, with a DONE-LOG note.

**Leave Spanish Croquetas (Master Recipe) alone on both devices** until overwrite-sync-loss S2 has run. Its rows are
that gate's evidence. **Never install a Debug build from before #526** on either device: SQLiteData 1.13.0's
metadatabase migrations make older Debug builds assert on launch.

**1 · iPhone and ChatGPT** (about 30 minutes; force-quit Yes Chef on both devices 15 minutes before, and keep the
iPad's closed). chat-access-export-refresh (its iPhone half; keep that ChatGPT conversation for sitting 2),
chat-export-on-change, chat-grocery-add, chat-recipe-claim-on-save, create-recipe-calendar-review-fixes,
overwrite-sync-loss S2 (its iPhone half).

**2 · The iPad, then the iPhone** (about 75 minutes, after sitting 1). Open the iPad first: chat-grocery-add's and
chat-recipe-claim-on-save's iPad halves, chat-access-export-refresh's Refresh and "evict" steps, and overwrite-sync-loss
S2's "whole on the iPad" check. Then kitchen-knowledge-promotion, guests-on-the-calendar, calendar-reorder-and-range-groceries,
planning-handoff-and-calendar-prep, note-item-ingredients S1 + S2, serve-with-edits-survive and
calendar-day-tools-and-range-prep S1 + S2, each finishing on the iPhone. Then shared-icloud-folder on the iPhone and the Mac.

**3 · iPad only, any time** (about 30 minutes): ingredient-parser-misses, make-ahead-advance-trip, calendar-drag-one-list,
handoff-paste-errors, bring-in-places-by-time, chat-labels-and-images.

**4 · With Wendy** (her phone and your iPad, about 20 minutes): family-cookbooks S5. If she isn't a tester yet, add
her to the internal group first.

**5 · Over a day, and after the next build.** suspend-shared-store runs over a normal day of edits. Check iCloud across
devices needs the first TestFlight build after #597.
