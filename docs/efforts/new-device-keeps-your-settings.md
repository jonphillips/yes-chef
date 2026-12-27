# Effort — A new device doesn't undo your labels and AI preferences

Status: Ready
Summary: Turning on sync on a new or reinstalled device no longer un-renames or un-hides labels everywhere, or blanks the taste profile and AI preferences. A sync check that fails says why, in orange, and isn't shown as a sync error. No schema change.

Takes `docs/bugs.md` **fresh-device-labels**, **fresh-device-ai-settings** and **sync-check-red**. After
[current-claude-model](archive/current-claude-model.md) S2, which also changes `AISettingsModel`.
Related: [2026-12-24 bug hunt](../reviews/2026-12-24-bug-hunt.md) (see its harness note),
[pantry-seed-collision](archive/pantry-seed-collision.md), galavant #286.

## Why

A new device writes the starter labels at launch, before you can turn sync on. They have the same IDs as the ones in
iCloud. SQLiteData keeps the newer value of each field, so the new device's defaults beat a rename you made months ago.
AI Settings is one shared row and works the same way, and its Save writes every field.

## Decisions

*Decisions 1, 2, 3 and 5 were replaced on 2026-12-27, after Codex showed on #617 that one time for the whole row can't
tell an edited field from an untouched default. Two early edits on two devices undid each other, and hiding a label
before the first sync undid a rename.*

1. **A default this device made up is older than any real edit, field by field.** SQLiteData sends a row by starting from
   `sqlitedata_icloud_metadata._lastKnownServerRecordAllFields` and giving the row's edit time only to fields that differ
   from it. A row iCloud has never sent has nothing there, so every field gets that time. After the data pass seeds facets
   and labels (`audit.seededFacetIDs`, `seededCategoryIDs`), store a **baseline** there in the same write: a `CKRecord` of
   the row as saved, every field at time **0**, only where `lastKnownServerRecord` is null. iCloud then wins every field you
   haven't touched, an edit made before the first sync sends only that field, and a label iCloud lacks still uploads.
2. **The first start leaves the baseline alone.** `SyncEngine.start()` on a store that has never synced touches every row,
   which is harmless now: unchanged fields still match the baseline. But it also copies the stored record over the local
   row (`updateLocalFromSchemaChange`), which would undo an early edit. In jon-platform's SQLiteData copy, make that step
   skip rows with no `lastKnownServerRecord`, and make `CKRecord.update(with:userModificationTime:columns:)` public so the
   baseline is written by the same code that sends rows. Nothing wraps `engine.start()`.
3. **AI Settings gets the same treatment.** The pass also inserts the default row when there is none, with a baseline.
4. **Save writes only what you changed.** `AISettingsRepository.save(_:opened:in:now:)` reads the row again, takes the
   preferences that differ from the opened copy (`savedPreferences`), and writes nothing if none do. `AISettingsModel`
   uses it, then takes the saved row as its new opened copy. Picking a model, a device-local choice, no longer touches the
   synced row.
5. **A preference typed before the first sync is an ordinary edit.** It has its real time and the newest edit wins, as
   after the first sync. If a save finds no row yet, it writes the default row and its baseline first.
6. Keep the SQL in one small type with a comment saying what it relies on. If the metadata table isn't there (previews,
   most tests), it does nothing.
7. **A restored backup is unaffected.** It has no baselines, so its rows still go up as the newest, as a restore should.

### The sync check

8. In `SyncHealthModel`, pass `lastError: lastStartError` and `checkError: syncFailureReportError`. The message becomes
   "Couldn’t check which records have synced: [error]", with `String(describing:)`, sent to `reportIssue` once per
   distinct message, as in galavant #286. `.checkFailed` gets the orange dot. The detail screen already shows the
   message.

## What the architect checked (2026-12-26)

On a throwaway prototype, against the review's two-device harness:

- 2026-12-27, a prototype of the baseline on #617's head: both devices editing a different preference before their first
  sync, and a label hidden on a new device before its first sync after a rename elsewhere, each send-first and
  fetch-first; an edit after a second start and before the first send; and the first device's defaults arriving whole on an
  empty one. `YesChefPackage` (1,039 tests) and the vendored SQLiteData (408) pass. Without D2's skip, the early edits are lost.
- 2026-12-26, with the row marks D1–D5 first had: `freshDevice…` and `savingAIModel…` fail on `main` and pass.
- Also passing: a label renamed on the new device after its first sync reaches the other; a preference typed after
  the first sync arrives, and so does one typed before it when iCloud has no edit to that preference, and neither blanks
  anything; the very first device's preferences upload; a stale AI Settings screen
  saves only its own change.
- **Not proven:** the harness assumes real CloudKit answers `serverRecordChanged` when a record already exists. The pantry
  collision points that way, but nobody has measured it. If iCloud's copy arrives first, it wins today and still does.
- Not run: the app target, and D8.

## Tests

- In `TwoDeviceSyncTests`: `freshDevice…`, its control and `savingAIModel…` from the review, the last through the new
  save, plus each case listed above. The harness's `launch()` calls `engine.start()`.
- The four 2026-12-27 cases above. In jon-platform, a first start keeps a local edit to a row that has a stored record and no
  `lastKnownServerRecord`; it fails without the skip.
- A row that has been sent never gets a new baseline (compare the stored record). A store with no metadata table seeds normally.
- `DataPassesTests` and `KitchenKnowledgeTests` make their own metadata table: add the columns the baseline reads and writes.
- App: `AISettingsModel`: saving after only a model change writes no settings row; a preference changed elsewhere while
  the screen is open survives a save. `SyncHealthModel`: a failing report read gives `.checkFailed` with the error in it,
  a start error still gives `.error`, and a later good read clears it. Inject the report read as the model's other
  closures are.

**Verification:** `scripts/verify`; in jon-platform, `swift test` in `Vendor/sqlite-data`. The jon-platform PR merges first.

**Done when:** the tests above pass, and closeout has run.

## Out of scope

- Changing SQLiteData's first start to leave edit times alone. The baseline makes it unnecessary.
- Renames and hides already lost. Nothing records them.
- An empty second Groceries list from a new device: [two-devices-one-row](archive/two-devices-one-row.md) keeps the older list as
  the default.

## Device gate (Jon)

- **new-device-keeps-your-settings:** (risk) Next time you set up or reinstall a device, not before. First, on the iPad, note one renamed or hidden label and your taste profile. On the new device, install from TestFlight → Settings → turn on sync → wait for it to finish → on both devices the label and the taste profile are as you noted.
