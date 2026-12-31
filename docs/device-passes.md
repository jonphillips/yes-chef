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
- **create-recipe-calendar-review-fixes S1 + S2 + S3 (one PR) (risk):** TestFlight, iPhone. Ask ChatGPT to stage two recipes → in From Chat, tap the blank space between a row's buttons in a few places → nothing happens. ([brief](efforts/archive/create-recipe-calendar-review-fixes.md))
- **family-cookbooks S5 visiting polish (risk):** TestFlight, your iPad and Wendy's phone. Share My Recipes with her → with Yes Chef force-quit on her phone she accepts from Messages → it opens on your cookbook; remove and re-add her, and she accepts with the app running on another tab → the same. She copies a recipe with a photo → **Open** on the toast → her copy's hero is the full photo, not a blurry thumbnail. She copies a recipe whose related or serve-with recipes she doesn't have → **Copy Them Too** → those links in her copy open her copies. ([brief](efforts/archive/family-cookbooks.md))
- **chat-access-export-refresh and chat-export-on-change:** (risk) TestFlight, iPhone then iPad. On iPhone, save a new recipe and switch to ChatGPT at once → chat finds it; Settings → **Refresh** → a new Last export time and size. On iPad, **Refresh** → in the same ChatGPT conversation, ask it to open a recipe from its first search → it refuses the old ref as stale and answers from the newer export. Tell the architect "evict", then ask ChatGPT about a recipe → it answers within a minute (the architect reads the helper log's `chat-access export materialize=` line). ([brief](efforts/archive/chat-access-export-refresh.md))
- **shared-icloud-folder Dispatch 1 (risk):** TestFlight, iPhone, then the Mac. Files → iCloud Drive → **jon-platform** holds Fit Happens and Yes Chef, and there's no top-level Yes Chef folder. Settings → **Back Up Now** → the Save sheet opens in `jon-platform/Yes Chef/Backups` → Save. **Restore…** → opens there too → Cancel. On the Mac, Finder → iCloud Drive → no top-level Yes Chef folder. ([brief](efforts/archive/shared-icloud-folder.md))
- **chat-recipe-claim-on-save Dispatch 1 (one Yes Chef PR) (risk):** TestFlight, iPhone then iPad. Stage a recipe from ChatGPT, **Open** it from From Chat and **Save** → From Chat on iPad no longer lists it. ([brief](efforts/archive/chat-recipe-claim-on-save.md))
- **chat-grocery-add (risk):** TestFlight, iPhone then iPad. With Yes Chef closed, ask ChatGPT to add 2 lemons and a wedge of parmesan to the grocery list → open Yes Chef on iPhone → toast says two items were added; both are on the default list; long-press shows From Chat → open iPad → no toast or From Chat item; each item appears once. ([brief](efforts/archive/chat-grocery-add.md))
- **overwrite-sync-loss S2 (jon-platform #292, Yes Chef #560), on a TestFlight build after #560 (risk):** On the iPhone, Settings → Sync → Check iCloud lists the Spanish Croquetas rows (about 58) under "On this device, never sent to iCloud". Tap Copy Details and paste the report to the architect: its reasons are the evidence for upstream. Tap Re-upload. After a sync, Spanish Croquetas is whole on the iPad, and Settings → Sync reads 0 couldn't be saved here on both devices. ([brief](efforts/overwrite-sync-loss.md))
- **chat-labels-and-images: S2 (a real photo). (feel):** iPad Pro 13-inch (M5). In ChatGPT, request a recipe from a published page → Create Recipe shows the page's real photo. (The architect checks the helper log for the get_labels call.) ([brief](efforts/archive/chat-labels-and-images.md))
- **guests-on-the-calendar: S2 (UI: the guest sheet, the agenda line, the Guests screen). (risk):** TestFlight, iPad then iPhone. On the calendar add Beth and Tony to a dinner → the With line and guest glyph look right. Open Guests → Beth → tap a past dish → its recipe opens. Add a note to Tony → the same guests and note appear on iPhone after sync. ([brief](efforts/archive/guests-on-the-calendar.md))
- **suspend-shared-store:** (risk) TestFlight, iPhone 17 Pro and iPad. On iPad, edit a recipe, adding a note and an instruction step, then background and lock the iPhone within seconds → the edits arrive; do it three times. Share and save two web pages in a row, switching away immediately after each save, and once with Yes Chef force-quit → each recipe is there and reaches the other device. Leave Yes Chef unopened on iPhone for a day of normal iPad edits, then open it with a connection → the iPad edits appear within a minute, there are no new YesChef 0xdead10cc reports, and Settings → Sync shows no start error. ([brief](efforts/archive/suspend-shared-store.md))
- **calendar-drag-one-list:** (risk) TestFlight, iPad then iPhone. On iPad, open a calendar day with three loose dinner dishes and a placed menu dish. Drag the middle dish → rows keep their height and one gap opens at the destination; drop it first → the order holds on iPhone. In a menu, drag a dish within a day → the gap is the row's height with no extra divider. ([brief](efforts/archive/calendar-drag-one-list.md))
- **planning-handoff-and-calendar-prep (risk):** TestFlight, iPad then iPhone. On Calendar select Dec 22 → AI › Hand off › Days… → Dec 22–27 → Copy Prompt → plan dishes, a new recipe and prep in ChatGPT → the recipe appears in From Chat. AI › Paste a return → accept → the dishes are on their dates. Open Prep on Dec 23 → check a step → it's checked on iPhone. ([brief](efforts/archive/planning-handoff-and-calendar-prep.md))
- **serve-with-edits-survive (risk):** TestFlight after the CloudKit deploy, iPhone then iPad. Edit a suggested Serve With title on iPhone → on iPad the item has your words and reads Suggested, edited. ([brief](efforts/archive/serve-with-edits-survive.md))
- **note-item-ingredients S1 + S2 (risk):** TestFlight after the CloudKit deploy, iPhone then iPad. On tonight's calendar add a note with two ingredient lines on iPhone → open the note on iPad → the same lines. Ask ChatGPT in a calendar planning hand-off for a note dish with two Shop lines → accept it → both ingredients are on the calendar. ([brief](efforts/archive/note-item-ingredients.md))
- **calendar-day-tools-and-range-prep S1 + S2 (feel):** TestFlight build 1375 or later, iPad Pro 13-inch (M5) then iPhone 17 Pro. Open Week for Dec 20–26 → the cells have no hand-off button and weekday labels are readable. Select Dec 25 → Cook these, Prep, Groceries and AI appear without wrapping, and the toolbar shows Today, Guests and Add. AI › Ask now → the Dec 25 chat opens, and tapping it again closes it. Groceries → From and To both read Dec 25. On iPhone, scroll below the Month grid → the same controls fit. ([brief](efforts/archive/calendar-day-tools-and-range-prep.md))
- **Check iCloud across devices (risk):** Build from main after #597 (not in build 1375), on iPad and iPhone. Close Yes Chef on iPhone and change several grocery items on iPad. Open Yes Chef on iPhone and immediately run Check iCloud → new rows appear under Not on this device yet or are absent, and never appear above Delete from iCloud. Check again a minute later → No missing or leftover records found. ([brief](efforts/archive/leftover-check-unfetched-records.md))
- **tip-lines-return S1 (risk):** iPad, Browser, NYT recipe. Load Comments → Capture → Copy Prompt → paste into ChatGPT → copy reply and paste back → tips open for review without a missing-tag prompt and a multi-comment tip shows its comments. ([brief](efforts/archive/tip-lines-return.md))
- **current-claude-model S1:** (risk) iPad with a Claude key. Open Settings → AI → Frontier models → Default (Claude Opus 5.6) and a list of models appear. In Browser load NYT recipe comments and tap Curate in Yes Chef → tips appear. In Galavant, ask the chat to add a place → it does, and the reply isn't cut off. ([brief](efforts/archive/current-claude-model.md))
- **two-devices-one-row:** (risk) TestFlight on iPad and iPhone with a shared scratch recipe with no source. Put the iPhone in Airplane mode, add a different source on each device, then reconnect. Within a minute both show the same source. On iPhone open Settings → Chat Access → Refresh and confirm a new Last export time without a crash. ([brief](efforts/archive/two-devices-one-row.md))
- **recipe-editor-saves-what-changed:** (risk) TestFlight iPad and iPhone: open the recipe editor on iPad, add an ingredient and favorite on iPhone, then change the title and save on iPad → both devices show the title, ingredient and favorite. Power Browser Rating 1 or more → both devices show the same increased count. ([brief](efforts/archive/recipe-editor-saves-what-changed.md))
- **new-device-keeps-your-settings:** (risk) Next time you set up or reinstall a device, use the TestFlight build. On the iPad, note a renamed or hidden label and your taste profile → the current values are visible. Install on the new device and turn on sync in Settings → sync finishes. Check both devices → the label and taste profile match the values you noted. ([brief](efforts/archive/new-device-keeps-your-settings.md))
- **captured-pages-read-right:** (risk) TestFlight, iPhone. In Safari, share a recipe whose title or ingredients contain `&` to Yes Chef → the review shows `&`, not a code, and the photo is there. ([brief](efforts/archive/captured-pages-read-right.md))
- **background-sync-on-push:** (risk) TestFlight, iPad and iPhone. Open Yes Chef on the iPhone, go to the Home Screen without force-quitting, lock it and wait 2 minutes. On the iPad, add a grocery item and close Yes Chef at once. Wait 10 minutes. Put the iPhone in Airplane Mode with Wi-Fi off, then open Yes Chef. The item is there, and Settings → Sync → Last background check is later than the iPad edit. Try three times, since iOS may skip one. It works at least twice, and over the next week there are no new YesChef 0xdead10cc reports. Tell the architect the result. ([brief](efforts/archive/background-sync-on-push.md))
- **grocery-already-matched (one slice, one PR):** (feel) On TestFlight iPhone or iPad: open groceries with large red onion and thinly sliced red onion → the rows sit together. Long-press one → Same As… → tap the other under Already Matched → one red onion row shows both amounts and recipe sources clearly. ([brief](efforts/archive/grocery-already-matched.md))
- **faster-meal-and-menu-taps:** (feel) TestFlight, iPad. Calendar → add a recipe to a day → it appears at once, with its photo. Open a menu → Add Recipes → drag a recipe onto another day → that day highlights and the dish lands there. ([brief](efforts/archive/faster-meal-and-menu-taps.md))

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
chat-grocery-add, chat-recipe-claim-on-save, create-recipe-calendar-review-fixes,
overwrite-sync-loss S2 (its iPhone half).

**2 · The iPad, then the iPhone** (about 75 minutes, after sitting 1). Open the iPad first: chat-grocery-add's and
chat-recipe-claim-on-save's iPad halves, chat-access-export-refresh's Refresh and "evict" steps, and overwrite-sync-loss
S2's "whole on the iPad" check. Then guests-on-the-calendar, calendar-drag-one-list,
planning-handoff-and-calendar-prep, note-item-ingredients S1 + S2, serve-with-edits-survive and
calendar-day-tools-and-range-prep S1 + S2, each finishing on the iPhone. Then shared-icloud-folder on the iPhone and the Mac.

**3 · iPad only, any time** (about 5 minutes): chat-labels-and-images.

**4 · With Wendy** (her phone and your iPad, about 20 minutes): family-cookbooks S5. If she isn't a tester yet, add
her to the internal group first.

**5 · Over a day, and after the next build.** suspend-shared-store runs over a normal day of edits. Check iCloud across
devices needs the first TestFlight build after #597.
