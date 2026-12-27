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

1. **A default this device made up is older than any real edit.** SQLiteData stores a row's edit time in
   `sqlitedata_icloud_metadata.userModificationTime` and copies it onto each field it sends. After the data pass seeds
   facets and labels (`audit.seededFacetIDs`, `seededCategoryIDs`), set it to **0** for those rows, in the same write and
   only where `lastKnownServerRecord` is null. iCloud then wins every field it has, and a label iCloud lacks still
   uploads. `RecipeSyncRepair` already updates this table the same way.
2. **Keep the mark through the first start.** `SyncEngine.start()` on a store that has never synced runs
   `UPDATE … SET id = id` on every table, which stamps every row as new. So in `YesChefCloudSync`, wrap both places that
   call `engine.start()` (`startIfManuallyEnabled` and the redrain): read the rows still marked, start, then mark those
   same rows again in one write. On a device that has synced there are none, and it does nothing.
3. **AI Settings gets the same treatment.** The pass also inserts the default row when there is none, marked 0. A later
   edit to one preference then sends only that field.
4. **Save writes only what you changed.** `AISettingsRepository.save(_:opened:in:now:)` reads the row again, takes the
   preferences that differ from the opened copy (`savedPreferences`), and writes nothing if none do. `AISettingsModel`
   uses it, then takes the saved row as its new opened copy. Picking a model, a device-local choice, no longer touches the
   synced row.
5. **A preference typed before the first sync** marks the row **1**, not a real time: above a default, below any real
   edit. Without this, one typed preference would carry the other six defaults over iCloud's.
6. Keep the SQL in one small type with a comment saying what it relies on. If the metadata table isn't there (previews,
   most tests), it does nothing.
7. **A restored backup is unaffected.** It has no marks, so its rows still go up as the newest, as a restore should.

### The sync check

8. In `SyncHealthModel`, pass `lastError: lastStartError` and `checkError: syncFailureReportError`. The message becomes
   "Couldn’t check which records have synced: [error]", with `String(describing:)`, sent to `reportIssue` once per
   distinct message, as in galavant #286. `.checkFailed` gets the orange dot. The detail screen already shows the
   message.

## What the architect checked (2026-12-26)

On a throwaway prototype, against the review's two-device harness:

- `freshDevice…` and `savingAIModel…` fail on `main` and pass with D1–D5. The first design, D1 without D2, failed them:
  that's how the `start()` re-stamp was found.
- Also passing: a label renamed on the new device after its first sync reaches the other; a preference typed after
  the first sync arrives, and so does one typed before it when iCloud has no edit to that preference, and neither blanks
  anything; the very first device's preferences upload; a stale AI Settings screen
  saves only its own change.
- **Not proven:** the harness assumes real CloudKit answers `serverRecordChanged` when a record already exists. The pantry
  collision points that way, but nobody has measured it. If iCloud's copy arrives first, it wins today and still does.
- **Not tested:** a send that starts between the engine's touch and the re-mark in D2. That gap is one local write, and
  CloudKit must create the zone before it sends any records.
- Not run: the app target, and D8.

## Tests

- In `TwoDeviceSyncTests`: `freshDevice…`, its control and `savingAIModel…` from the review, the last through the new
  save, plus each case listed above. The harness's `launch()` calls the wrapped start.
- A marked row that has been sent is never marked again. A store with no metadata table seeds normally.
- `DataPassesTests` and `KitchenKnowledgeTests` make their own metadata table: add `userModificationTime` to it.
- App: `AISettingsModel`: saving after only a model change writes no settings row; a preference changed elsewhere while
  the screen is open survives a save. `SyncHealthModel`: a failing report read gives `.checkFailed` with the error in it,
  a start error still gives `.error`, and a later good read clears it. Inject the report read as the model's other
  closures are.

**Verification:** `scripts/verify`.

**Done when:** the tests above pass, and closeout has run.

## Out of scope

- Changing SQLiteData's first start to leave edit times alone. Worth raising upstream, but the app doesn't need it.
- Renames and hides already lost. Nothing records them.
- An empty second Groceries list from a new device: [two-devices-one-row](archive/two-devices-one-row.md) keeps the older list as
  the default.

## Device gate (Jon)

- **new-device-keeps-your-settings:** (risk) Next time you set up or reinstall a device, not before. First, on the iPad, note one renamed or hidden label and your taste profile. On the new device, install from TestFlight → Settings → turn on sync → wait for it to finish → on both devices the label and the taste profile are as you noted.
