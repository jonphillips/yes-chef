# Effort — Overwriting a recipe from chat must not lose its rows on other devices

Status: Blocked
Summary: Overwriting Spanish Croquetas from a chat proposal left the iPad with the recipe row and no ingredients, steps
or original note, while the iPhone keeps everything and reads "all good". Overwrite, its Undo, and Promote to Base
delete a recipe's children and re-insert them under the same IDs in one transaction. S1 writes them in place instead
and fixes the Copy Details text. S2 adds the repair that gets them uploaded again: the iPhone's Check iCloud can't
see them (S0). Nothing goes upstream until it reproduces against the real CKSyncEngine.

Origin: Jon, 2026-12-09, the readout of [sync-not-applied-diagnosis](archive/sync-not-applied-diagnosis.md) (device
pass 5.2). Related: jon-platform `docs/ios/persistence-and-sync.md` § Edits preserve row identity ·
[ADR-0028](../decisions/ADR-0028-multi-foreign-key-sync-loss.md) · upstream
[pointfreeco/sqlite-data#418](https://github.com/pointfreeco/sqlite-data/issues/418) (closed as fixed in 1.13.0 by
[#575](https://github.com/pointfreeco/sqlite-data/pull/575)).

## What we know (architect, 2026-12-09, `origin/main` ce47b4a, jon-platform 7faeaad)

- **The readout.** The iPad parks one record: ingredient line `e4b49843…`, modified 19:29:16Z, waiting for ingredient
  section `2efcc008…` ("Master béchamel"), which never arrived on the iPad (no table row, no metadata row).
- **The two Chat Access exports** (`MCP/Exports`, the iPad's at 20:54Z and the iPhone's at 00:49Z) differ in one
  recipe out of 2,254: Spanish Croquetas (Master Recipe), `3c380bf8…`. The iPhone has 7 ingredient sections, 35 lines,
  3 instruction sections, 13 steps and 2 notes. The iPad has the recipe row and 1 note. All 58 rows missing on the
  iPad are on the iPhone, and neither device has rows the other lacks.
- **Only what changed today reached the iPad:** the recipe row (`dateModified` 19:28Z), the new deliberation note
  `8c5a0734…`, and line `e4b49843…`. The original general note (`ee1c368b…`, "Consolidated from five America's Test
  Kitchen recipes…") and every section, line and step did not.
- **iCloud doesn't have them either.** On the iPad, Check iCloud reads "no missing or leftover records found". A
  leftover is any record in iCloud that has no row and no metadata here, so the 58 rows aren't in iCloud. On the
  iPhone, Settings → Sync reads all good: it doesn't know they're missing.
- **What Jon did:** a chat proposed a revision, and he chose **Overwrite** instead of keeping it as a variation.
  `RecipeRepository.overwriteRecipeWithAdjustmentProposal` (`RecipeAdjustment.swift`, about line 1195) calls
  `replaceEditableChildren` (about line 1750), which deletes every ingredient line, ingredient section, instruction
  step, instruction section and general note of the recipe, then inserts the proposed ones. Unchanged rows keep
  their IDs, so the same primary keys are deleted and re-inserted in one transaction.
  `restoreRecipeAdjustment` (Undo, about line 1494) and `promoteVariationToBase` (about line 1420) call the same
  function.
- **Why that loses rows is not proven.** SQLiteData's delete trigger queues a CloudKit delete, and the insert
  trigger queues a save for the same ID. Before 1.13.0 the delete won ([#418](https://github.com/pointfreeco/sqlite-data/issues/418)).
  1.13.0 (#575, in our vendor since jon-platform 0862f42 on 2026-11-15, and in builds 1333 and 1336) queues both,
  in order, and relies on `CKSyncEngine.State` dropping a delete when a save for the same ID follows it, as Apple
  documents. Upstream's mock copies that behavior. The architect added a delete-and-reinsert **in one transaction**
  (a list, and a child of a list) to upstream's `CloudKitTests` at 1.13.0, and both pass against the mock. So either
  the real engine doesn't behave as the mock does, or another step lost them. **The pattern still produced the data
  loss here, so we stop using it whatever upstream's cause turns out to be.**
- **Why the line is parked.** It was the one row of section `2efcc008…` whose content changed today. Its save went
  up, and the section's didn't.

## S0 — Jon, on the iPhone, now (no build)

Settings → Sync → **Check iCloud**. Its "missing" list names rows this device has uploaded before (their metadata has
a server change tag) that iCloud no longer has. Two outcomes:

- **It lists the croquetas rows** (about 58, across ingredient lines and sections, instruction steps and sections,
  and notes). Their metadata survived, so tap **Re-upload**, which touches each row's metadata parents-first. Within
  a sync, the iPad should show the full recipe and "Couldn't save here" should drop to 0. **S2 is then dropped.**
- **It lists nothing.** The metadata is gone, so the iPhone has no way to know these rows need uploading. S2 follows.

Tell the architect which happened.

**Result (Jon, 2026-12-09): it listed nothing.** The iPhone reads "no missing or leftover records found". Its 58
croquetas rows have no metadata row, or one with no server change tag, so nothing on the device knows they need
uploading. S2 is needed.

## S1 — Yes Chef: write in place, and fix the report text

1. **`replaceEditableChildren` reconciles by ID.** For each of ingredient sections, ingredient lines, instruction
   sections, instruction steps and general notes, upsert every proposed row. Then delete only the existing rows whose
   IDs aren't proposed: lines before their sections, steps before theirs. An ID that's both deleted and inserted in
   one write is the bug, so no ID may be both. `RecipeCore.saveEditableChildren` already does this for the editor
   (upsert, then `deleteMissingRows`); follow it. Overwrite, Undo and Promote to Base keep calling the one function.
2. **Look for the same pattern elsewhere.** `grep` for a `DELETE` on a synced table followed by an `insert` or
   `upsert` of rows that can carry the same IDs, in the same write. List each one in the PR. Fix it in this PR if the
   fix is the same reconcile. Otherwise label the PR `question-for-architect`.
3. **The Copy Details text.** In `SyncHealthModel.notAppliedRecordLine`, the `fields` closure returns string
   interpolations, and because the file imports GRDB, Swift infers `[SQL]` and `SQL.joined(separator:)`. The report
   then prints GRDB's debug dump (`fields=SQL(elements: [...`). Give the closure an explicit `String` return so it
   produces `canonicalName=…, confidence=…`. The console line reuses this text, so it's fixed too.

### Tests (`YesChefTests`)

- **Overwrite keeps IDs and deletes nothing it keeps.** Install a temporary `AFTER DELETE` trigger on each of the
  five tables that records the deleted IDs. Overwrite a recipe with a proposal that keeps some rows, changes some,
  adds some and drops some. Then: kept and changed rows keep their IDs, and no kept ID was ever deleted. Only the
  dropped rows were deleted, and the added ones exist (guardrails 4 and 7).
- The same for Undo after an overwrite, and for Promote to Base.
- **Out-of-scope rows are untouched.** Typed (non-general) notes, photos, variations other than the promoted one, and
  the recipe's source row are the same before and after an overwrite.
- **Report text.** The existing two-parent test also asserts a field reads `item=…`, and the text contains no
  `SQL(`.

## S2 — re-register rows SQLiteData isn't tracking

Ready, after S1. S0 showed the iPhone can't see the lost rows.

**jon-platform `CloudSyncKit` (additive).** `leftoverCheck`'s report gains `untracked: [CloudSyncUntrackedRow]`: rows in
a registered synced table that SQLiteData won't upload and that iCloud doesn't have. Each row carries its record type,
primary key and **why**: `.noMetadata` (no `sqlitedata_icloud_metadata` row), `.markedDeleted` (a metadata row with
`_isDeleted = 1` while the user row exists), or `.neverConfirmed` (a metadata row whose `lastKnownServerRecord` has no
server change tag, and the record isn't in the zone's header listing). They're grouped and counted per table like
`missing`. The reason is the evidence for upstream: it says which step lost the save. So Yes Chef's Copy Details
includes it, and the console logs each untracked row with it, `privacy: .public`. `reuploadMissing` (or a sibling, `reregisterUntracked`) takes them and gets SQLiteData to queue their
saves, parents first. The executor proposes the mechanism in the PR before building it. The candidates are inserting
the metadata row the way SQLiteData's own `afterInsert` trigger does (default zone, and parent fields for a
single-foreign-key table) so its metadata insert trigger queues the save, or SQLiteData's own re-upload entry point
if one exists. Any mechanism that deletes the user's row is out, because it cascades. Tests run on the CloudKit mock:
each of the three reasons is listed for an untracked child and parent, then both are uploaded parent-first. A tracked
row, and a row whose save is still pending, are never listed.

**Yes Chef.** Check iCloud's results list untracked rows under their own heading ("On this device, never sent to
iCloud"), named the way `missing` rows are, with the same **Re-upload** button.

## Upstream

**Nothing goes upstream until this reproduces against the real CKSyncEngine.** #418 is closed as fixed in the
version we run, and a passing mock test gives us nothing to show. Reproduce it in Yes Chef Dev built from `1efe8de`,
the last `main` before S1, so S1 doesn't wait on it (architect, 2026-12-09, PR #558: an agent can't sign a simulator in
to iCloud). Jon runs it, in two simulators signed in to his iCloud account: overwrite a recipe, keeping some rows, on
one simulator. Then check whether the other simulator and the
Development container's CloudKit Console still have those rows. If they don't, the architect comments on #418 with
the steps and the one-transaction test. Jon has cleared the post; the comment is short, plain, in the issue's own
register, and says what we saw. If it doesn't reproduce, note that in the PR. Then the cause is in our code or in
the iPhone's history, and S2's repair still covers the data.

## Out of scope

- A vendored SQLiteData patch. That comes only after an upstream cause is reproduced.
- Changing Overwrite's product behavior or wording.
- The not-applied report's other gaps (the iCloud parent state shows only after Check iCloud finishes). They're
  working as briefed.

## Done when

- S1 is merged, with the verification in [`verification.md`](../verification.md): the app build and `YesChefTests`.
- S2 is merged (jon-platform first) and closed out. On the iPhone, Check iCloud lists the croquetas rows as untracked,
  Copy Details shows why, and **Re-upload** sends them. Paste that report to the architect.
- The upstream step is reproduced and commented on, or noted as not reproducing.
- **Jon's device gate:** after the fix ships, overwrite a recipe from a chat proposal on one device, keeping most of
  its rows. The other device shows the whole recipe, and Settings → Sync reads 0 couldn't be saved here on both
  devices. Spanish Croquetas is whole on the iPad.

## Dispatch ledger

- [x] S0 — Jon, iPhone Check iCloud: nothing listed, so S2 is needed
- [x] S1 — Yes Chef, write in place and fix the report text (#558)
- [x] S2 — CloudSyncKit + Yes Chef, re-register untracked rows
- [ ] Upstream — Jon reproduces on the real engine from `1efe8de`; the architect comments on #418 if it does
