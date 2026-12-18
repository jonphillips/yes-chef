# Effort — Check iCloud never offers to delete records this device hasn't fetched yet

Status: Ready
Summary: On 2026-12-18 the iPhone's Check iCloud listed about two hours of the iPad's work as leftovers, with
**Delete from iCloud…** under them: a recipe, its children, the new grocery list and its items. The phone simply hadn't
fetched them yet; a fetch a few minutes later brought in all 268 rows. A record is a leftover only if it's older than
the last fetch this device saw finish. Anything newer is listed as "not on this device yet", with no delete.

Origin: Jon, 2026-12-18. Related: [missing-from-icloud-check](archive/missing-from-icloud-check.md) (added the two-way
check) · [sync-activity-log](archive/sync-activity-log.md) (the ledger this uses) ·
[overwrite-sync-loss](overwrite-sync-loss.md) · jon-platform
`packages/CloudSyncKit/Sources/CloudSyncKit/CloudSyncLeftoverCheck.swift` (`leftoverCheck`, about line 357) · Yes Chef
`SyncHealthModel.checkForLeftovers` (about line 637) and `SyncStatusSection` (the iCloud check section, about line 229).

Schema-free. Changes CloudSyncKit's public API (jon-platform first), and only Yes Chef calls `leftoverCheck`.

## What we know (architect, 2026-12-18, `origin/main` 84cefc8, jon-platform 71495e1)

- **What happened.** Jon spent the morning on groceries on the iPad. The iPhone said up to date, but its grocery list
  was missing most of it. Check iCloud on the iPhone listed the missing rows as **leftovers** under Categories,
  Grocery Items, Grocery Item Sources, Grocery Lists, Grocery Trip and Area Assignments, Meal Plan Items, Meal Plan Item
  Ingredients, a Recipe (`5E237B70…`, "Wicked Good Boston Cream Pie", created on the iPad at about 14:10Z) and its
  children. The **Delete from iCloud…** button was under them. One tap would have deleted the iPad's morning.
- **The iPhone's activity log.** Its last fetch before then ended at 13:43:51Z. Launches at 15:50:57Z and 15:51:39Z
  fetched nothing. The check ran between 15:51 and 15:58 with no fetch recorded. Then at 15:59:14Z a fetch brought in
  268 rows: 59 grocery items, 77 grocery sources, 1 list, 27 trip assignments, 43 area assignments, 8 meal plan items,
  8 meal plan item ingredients, and the Boston Cream Pie.
- **Nothing was lost.** The Chat Access exports, the iPad's at 15:58Z and the iPhone's at 16:02Z, have the same
  49,751 rows across recipes, meal plan and menus, with zero differences. The iPhone's grocery list looked right after
  that.
- **Why the check called them leftovers.** `checkForLeftovers` sets `fetchStartedAt = .now`, calls
  `syncEngine.fetchChanges()`, and then treats any record in the zone listing with no local row, no metadata and a
  `modificationDate` before `fetchStartedAt` as a leftover. That assumes `fetchChanges()` actually brought everything
  down. Here it didn't, and no engine fetch was recorded. SQLiteData's `fetchChanges` returns without fetching when
  its engines aren't set up (`guard let privateSyncEngine, let sharedSyncEngine else { return }`), but we haven't
  proven that's what happened. **The fix doesn't depend on the cause.** The check must not treat a fetch it didn't see
  as a fetch.
- **The evidence we already keep.** `SyncActivityRecorder` polls `syncEngine.isFetchingChanges` every second and writes
  `fetchStarted` and `fetchEnded` entries to the persisted `SyncActivityLedger` (YesChefCore). A `fetchStarted`
  followed by a `fetchEnded` is a fetch this device saw run to the end. Every record modified before that fetch began
  is on this device, unless the fetch failed to apply it, and that is exactly what a leftover means.

## Slice 1 — jon-platform `CloudSyncKit`

**`leftoverCheck` gains `fetchedThrough: Date?`**, with no default, so a caller must decide. It's the start of the
latest engine fetch this device saw finish, less a margin; the caller works it out. `fetchStartedAt` stays as it is,
for `missing` and `untracked`, because those compare local edit times.

- **A header becomes a leftover candidate only when** it has no local row, no metadata and isn't parked (all as today),
  and its `modificationDate` is earlier than both `fetchedThrough` and `fetchStartedAt`.
- **Every other header with no local row, no metadata and no parked record goes to a new
  `notYetFetched: [CloudSyncRecordHeader]`**, with `notYetFetchedCountsByTable`. That covers a `modificationDate` at or
  after the cutoff, no `modificationDate`, and every such header when `fetchedThrough` is `nil`. These are never
  fetched in full, and never part of `leftovers`.
- `deleteLeftovers` doesn't change. It already deletes only the IDs the caller passes.
- Document both parameters on `leftoverCheck`. `fetchedThrough` answers "which server records must this device already
  have?", and `fetchStartedAt` answers "which local edits are too new to judge?"

### Tests (`CloudSyncLeftoverCheckTests`, fake client)

- An absent header modified before the cutoff is a leftover, and it's fetched in full as today.
- An absent header modified at or after the cutoff is in `notYetFetched`, isn't in `leftovers`, and isn't passed to
  the fake client's `fetchRecords`.
- With `fetchedThrough` nil, every absent header is in `notYetFetched`, and `leftovers` is empty.
- An absent header with no `modificationDate` is in `notYetFetched`.
- A header whose row exists locally is in neither list.
- `missing` and `untracked` give the same results whatever `fetchedThrough` is.

## Slice 2 — Yes Chef

- **Where the cutoff comes from.** `SyncActivityLedger` gains `lastCompletedFetchStart: Date?`: the date of the latest
  `fetchStarted` entry that a later `fetchEnded` follows. A trailing `fetchStarted` with no end doesn't count. If the
  ledger has no complete pair, it's `nil`. Neighbouring code already walks these pairs (`SyncActivityLedger.swift`,
  about line 67); share it rather than writing a second walk.
- **The margin.** `checkForLeftovers` passes `fetchedThrough = lastCompletedFetchStart - 60 seconds`, or `nil`. The
  minute covers the recorder's one-second poll, which records a start late, and the server's own ordering. Name the
  constant and give its reason in a comment.
- **Read it after `fetchChanges()` returns, and don't wait.** If the recorder caught the check's own fetch, that fetch
  is the cutoff. If it missed it, because the fetch was under a second or didn't run, an earlier complete fetch is the
  cutoff. That's more conservative, and it's safe: rows the device has aren't candidates anyway.
- **A new sync session clears the cutoff.** Turning sync off and on, or restoring a backup, starts a new engine whose
  earlier fetches don't count. Clear what the cutoff reads in the same places the missing-row store is cleared
  (`clearMissingRowsAfterRestore` and sync off). Either mark the ledger, or keep the session start beside it and ignore
  fetches that began before it. The executor picks one and says which in the PR.
- **The results.** The iCloud check gets a group, **Not on this device yet**, after the leftover groups. It shows one
  line per table with a count, and the footnote "These are in iCloud but haven't downloaded here yet, usually because
  they're new from another device. Give sync a minute, then check again." It has no button. **No missing or leftover
  records found** shows only when this group is empty too. **Delete from iCloud…** and `leftoverCount` cover
  `report.leftovers` only, as now.
- The section footer's existing sentence about reviewing leftovers stays. Add "Records that haven't downloaded yet
  are never offered for deletion."

### Tests

- **`YesChefCoreTests` (`SyncActivityLedgerTests`):** a start then an end gives that start. An end, then a later start
  with no end, gives the earlier pair's start. No pair gives nil. Two complete pairs give the later one's start.
- **`YesChefTests` (the Sync model):**
  - **This morning, as a regression test.** The ledger's last complete fetch started at 13:43:40Z, and the fake
    client's listing has absent headers modified at 14:10Z. The model shows them under Not on this device yet,
    `leftoverCount` is 0, and **Delete from iCloud…** isn't offered.
  - An absent header modified well before the cutoff is still a leftover.
  - Clearing on restore and on sync off: after either one, the cutoff is nil, so nothing is a leftover until a new
    fetch completes.

## Out of scope

- **Why the iPhone didn't fetch** at two launches, or during the check's `fetchChanges()`. If it happens again, the
  ledger shows it, and that's the time to look at SQLiteData's start-up path. Push and launch timing belong to
  CKSyncEngine.
- A **Download** action for not-yet-fetched records. The engine brings them down by itself.
- A "last fetched" line in the status row. The Sync screen already shows **Last rows arrived**.

## Done when

- Slice 1 is merged in jon-platform with its `CloudSyncKit` tests passing, and Galavant still builds against it.
- Slice 2 is merged with the app build, `YesChefCoreTests` and `YesChefTests`, per
  [`verification.md`](../verification.md), and closeout (ADR-0005 D16).
- **Jon's device gate:** with Yes Chef closed on the iPhone, change several grocery items on the iPad. Open Yes Chef
  on the iPhone and run **Check iCloud** at once. Pass if the iPad's new rows are either under **Not on this device
  yet** or not listed at all, and never above **Delete from iCloud…**. Running it again a minute later reads "No
  missing or leftover records found."

## Dispatch ledger

- [ ] Slice 1 — CloudSyncKit: `fetchedThrough` and `notYetFetched`
- [ ] Slice 2 — Yes Chef: the cutoff from the activity ledger, and the Not on this device yet group
