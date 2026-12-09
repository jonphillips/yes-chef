# Effort — Sync names what couldn't be saved here, and what each record is waiting for

Status: Dispatched
Summary: Settings → Sync says "1 couldn't be saved here" but not which record or why. CloudSyncKit reads each parked record's saved copy and reports its table, its row, and the parent it's waiting for (missing, deleted here, parked too, or present), with an on-demand iCloud check of that parent. Yes Chef lists them in Settings → Sync with Copy Details, and logs them to the console. Diagnostics only: no retry, no delete, no schema change.

Origin: Jon, 2026-12-09. A recipe revision staged from chat on the iPhone (Spanish Croquetas (Master Recipe):
a new "Master béchamel" ingredient section and its lines) left the iPad with **no ingredients** and Settings → Sync
reading **"1 item hasn't synced · 1 couldn't be saved here"**. The count survived turning Tailscale off and relaunching.
We can't say which record it is, so we can't fix it. Two PRs, jon-platform first (additive), then Yes Chef, the
shape of [`sync-failure-surfacing.md`](sync-failure-surfacing.md).

Related: [`sync-failure-surfacing.md`](sync-failure-surfacing.md) (introduced the not-applied count) ·
[`sqlite-data-parked-retry.md`](sqlite-data-parked-retry.md) (how parking works; the retry patch
was later dropped for upstream 1.13.0) · [`sync-activity-log.md`](sync-activity-log.md) (the
Release-build logging pattern) · [ADR-0028](../../decisions/ADR-0028-multi-foreign-key-sync-loss.md) · jon-platform
`docs/adr/0003-extract-cloud-sync-kit.md` Amendment 1 · jon-platform `docs/ios/persistence-and-sync.md`
§ "SQLiteData fails silently".

## What we know (architect, 2026-12-09, `origin/main` 352d2d3, jon-platform 7d9b60e)

- **"Couldn't be saved here" is the row count of `sqlitedata_icloud_unsyncedRecordIDs`**
  (`CloudSyncKit/SyncFailureReport.swift`, about line 443). Yes Chef shows it in `SyncStatusSection.detailLine`.
- **SQLiteData parks a record for one reason only:** its upsert failed with `SQLITE_CONSTRAINT_FOREIGNKEY`
  (vendored `Vendor/sqlite-data/Sources/SQLiteData/CloudKit/SyncEngine.swift`, the `catch` in the upsert, about
  line 2216). Any other error throws. So every parked record references a parent row this device doesn't have.
- **The parked row keeps the whole server record:** `UnsyncedRecordID` (`Internal/UnsyncedRecordID.swift`) has
  `recordName`, `zoneName`, `ownerName`, `assets`, and `record` (`CKRecord?._AllFieldsRepresentation`). Column
  values are in `record.encryptedValues[<column name>]` (`CloudKit+StructuredQueries.swift`).
- **Every fetched batch retries every parked record** from that saved copy (`SyncEngine.swift` about line 1603), so
  relaunching doesn't help: the retry fails the same way until the parent arrives.
- **`recordName` is `<primary key>:<table>`.** `SyncMetadata` has `_isDeleted` and `lastKnownServerRecord`, which tell
  us whether this device ever had the parent, and whether it deleted it.
- **CloudSyncKit can already** decode an archived `CKRecord` (`SyncFailureReport.decodeRecord`, about line 541), read
  foreign keys (`CloudSyncLeftoverCheck`, `PRAGMA foreign_key_list`, about line 403), and fetch records by ID
  (`CloudSyncLeftoverCheck`'s client, `fetchRecords(with:)`, about line 75).
- **Yes Chef already names not-uploaded rows** (`SyncHealthModel.makeNotUploadedRows`, about line 500: a recipe by
  title, a recipe child by its recipe's title) and shows them in `SyncStatusSection` (about line 85).

## Slice 1 — jon-platform `CloudSyncKit` (additive)

**`SyncFailureReport` gains `notApplied: [NotAppliedRecord]`**, at most 50 records, ordered by table then key.
`notAppliedCount` stays the full count. Build it in the same read as the count.

`NotAppliedRecord` holds:
- `recordType` and `primaryKey`, split from `recordName`;
- the saved record's `modificationDate`;
- `fields`: the record's non-asset `encryptedValues` that are `String`, a number or a `Date`. Strings are cut
  to 80 characters. The app needs `recipeID` and `title` to name the row; leave everything else to the report text;
- `missingParents: [MissingParent]`. For each `PRAGMA foreign_key_list` row of the record's table, read the
  column's value from the saved record. A `nil` value is skipped. If `SELECT 1 FROM <parent> WHERE <to> = ?`
  finds nothing, add a `MissingParent`;
- `isUndecodable`: `true` when `record` is `nil` or won't decode. Then `fields` and `missingParents` are empty.

`MissingParent` holds `column`, `parentTable`, `parentKey`, and `localState`:
- `.parkedToo`: the parent's own `recordName` is in `unsyncedRecordIDs`.
- `.deletedHere`: the parent has a `SyncMetadata` row with `_isDeleted = 1`, or a metadata row but no table row.
  This device deleted it.
- `.neverArrived`: no metadata row and no table row.

If `missingParents` is empty on a decodable record, the parent has arrived since the record was parked. The next
fetched batch should clear it. Report it as it is; don't guess further.

**`CloudSync.checkNotAppliedParents(_:)`**, async and on demand, never on refresh. For each distinct missing
parent that isn't `.parkedToo`, fetch its record ID (`<parentKey>:<parentTable>` in the child's zone) with the
existing `fetchRecords(with:)`. At most one 150-record request. Return a `ParentServerState` per parent:
- `.onServer(modificationDate:)`: iCloud has it, and this device never got it or deleted it.
- `.notOnServer`: `unknownItem`. The child points at a parent that was deleted everywhere.
- `.unknown(String)`: any other error, with its `localizedDescription`. A throttle isn't an outcome; say so.

This uses the same `CloudSyncLeftoverChecking` client, so tests use the existing mock.

**Tests** (`CloudSyncKitTests`), with a two-table fixture where a child has `NOT NULL REFERENCES parent`:
- a parked child whose parent never arrived → `.neverArrived`, with `fields` read back;
- the parent deleted on this device (a metadata row with `_isDeleted = 1`) → `.deletedHere`;
- the parent parked too → `.parkedToo` on the child, and the parent listed on its own;
- `record` is `nil` → `isUndecodable`, and still counted;
- 60 parked records → 50 in `notApplied` and `notAppliedCount` 60;
- `checkNotAppliedParents` against the mock: found, `unknownItem`, and another error.

Close out in jon-platform per its `docs/verification.md`. Yes Chef consumes it by path, so no version bump.

## Slice 2 — Yes Chef

**`SyncHealthModel` gains `notAppliedRows: [NotAppliedDisplayRow]`**, built next to `notUploadedRows` by a
`nonisolated static func makeNotAppliedRows(from:in:)`:
- **title:** for `recipes`, the record's own `title`. For a recipe child, the title of its `recipeID`'s recipe
  from the local `recipes` table, else "A recipe not on this device". Otherwise, the table's display name.
- **detail:** the table in words (reuse `makeNotUploadedRows`'s names, and add a small helper only for tables it
  doesn't cover), then one clause per missing parent, e.g. "Ingredient line · waiting for its ingredient section,
  which never arrived". For `.deletedHere`, "…which was deleted on this device". For `.parkedToo`, "…which couldn't
  be saved either". "Couldn't read the saved copy" when undecodable. "Its parent has arrived; this should clear on
  the next sync" when `missingParents` is empty.
- **the parent's iCloud state** after Check iCloud runs (below): "· in iCloud", "· deleted from iCloud", or
  "· iCloud check failed".

**`SyncStatusSection` gains a "Couldn't save here" section** under "Not uploaded", only when `notAppliedRows`
isn't empty:
- Each row shows its title and detail. **There's no Retry:** SQLiteData already retries on every fetch. **There's
  no Delete:** this effort is diagnosis.
- Footer: "These records came from iCloud but point at something this device doesn't have. Sync tries them again
  each time it downloads changes."
- **Copy Details** in the section copies a plain-text report to the pasteboard: the date, device model, app
  version and build, `notAppliedCount`, and then for each record the table, key, modification date, `fields`, and
  each missing parent (column, table, key, local state, iCloud state if checked). There are no assets and no long
  text, so it's safe to paste into a chat or a PR.

**The existing Check iCloud** button also runs `checkNotAppliedParents` when `notApplied` isn't empty, and keeps
the result on the model while the same records stay parked (a refresh after every sync cycle would
otherwise drop it before Copy Details). Don't add a second button, and don't change the leftover check.

**Logging.** Whenever a refresh finds a set of parked records (`recordType:primaryKey` keys) different from the
last one it logged, write one `AppLog.sync.notice` line per record, using the report text's line for it. Every
value is `privacy: .public`, because `.debug`/`.info` don't survive `log collect`, and Release redacts private
values (see [`sync-activity-log.md`](sync-activity-log.md)). Log the `checkNotAppliedParents`
outcome the same way. Keep it in memory: there's no ledger and no file.

**Tests** (`YesChefTests`): `makeNotAppliedRows` for a recipe child whose recipe is local, a child whose recipe
isn't, an undecodable record, and one whose parent has arrived. And the report text for a record with two missing
parents and a checked iCloud state.

## Out of scope

- Any fix: a retry button, deleting a parked record, re-fetching a parent, or a vendored SQLiteData change. The
  readout from this effort decides the fix.
- The not-uploaded path, and the leftover check's own behavior.
- iPhone-only or iPad-only layout work beyond the section above.

## Done when

- Both PRs are merged: jon-platform first, then Yes Chef. Verification per
  [`verification.md`](../../verification.md): `CloudSyncKit` tests, `check-drift.sh`, the app build, and
  `YesChefTests`. Then closeout (ADR-0005 D16).
- **Jon's device gate (iPad first, the device with the stuck record):**
  - Settings → Sync shows **Couldn't save here** with one row, named after the recipe if it belongs to one.
  - Check iCloud fills in the parent's iCloud state.
  - Copy Details pastes the report into this effort's PR, or to the architect. **That paste is the readout. It
    specifies the fix as a follow-up slice here.**
  - On the iPhone, with nothing parked, the section doesn't appear.

## Dispatch ledger

- [x] Slice 1 — CloudSyncKit API in jon-platform [PR #290](https://github.com/jonphillips/jon-platform/pull/290), merged.
- [x] Slice 2 — Yes Chef diagnosis in Yes Chef [PR #556](https://github.com/jonphillips/yes-chef/pull/556), ready for review.
