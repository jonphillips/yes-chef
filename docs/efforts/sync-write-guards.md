# Effort — Tests catch a write that would undo another device's changes

Status: Dispatched
Summary: A shared test-support target catches the three sync mistakes behind the 2026-12-24 bug hunt: a row deleted and re-inserted in one write, an editor saving fields you didn't change, and a new device sending its defaults as edits. Tests only: no app behavior or schema change.

Related: [2026-12-24 bug hunt](../reviews/2026-12-24-bug-hunt.md) ("A gap in the guards") ·
[overwrite-sync-loss](overwrite-sync-loss.md) · [recipe-editor-saves-what-changed](archive/recipe-editor-saves-what-changed.md) ·
[new-device-keeps-your-settings](archive/new-device-keeps-your-settings.md) · `docs/bugs.md` **small-forms-stale** ·
jon-platform `docs/ios/persistence-and-sync.md` § Edits preserve row identity.

## Is a shared target justified?

Yes. Each guard has two real consumers today:

| Guard | Consumers |
| --- | --- |
| 1. No key deleted and inserted in one write | Yes Chef (`installRecipeChildDeleteTracking`, 5 tables typed by hand) and Galavant (`installDayDesignDeleteTracking`, 2 tables). The two are the same code apart from names. Cockpit has four hand-written versions. |
| 2. An editor saves only what changed | Yes Chef and Galavant, one two-device test per editor. Cockpit lists the columns by hand (`editingOnlyWritesChangedFields`). |
| 3. A new device's defaults don't win | Yes Chef (labels, AI Settings) and Cockpit (starter feeds). **Not Galavant:** its one default row, `TravelParty`, gets a random ID. |

**The two-device harness is not lifted.** There are three (`SyncTestDevice`, Galavant's `Device`, Cockpit's `HuntDevice`), and
they differ on purpose. Galavant's devices share one mock server and take its answers. The other two answer
`serverRecordChanged` for a record that already exists, and Cockpit also keeps each device's undelivered deletions. None of the
three guards needs a second device, so the harness gets a ledger row instead.

## Decisions

1. **A new product, `CloudSyncTestSupport`, in jon-platform's `packages/CloudSyncKit`.** Only test targets depend on it. It imports
   SQLiteData with `@testable`, as all three harnesses do, so wrap its source and its tests in `#if DEBUG`. Without that, a
   release build of the whole package fails.
2. **The table list is `engine.tables`.** Nobody types it, so a table added to the engine is guarded the same day.
3. **`SyncWriteGuard(engine:)`, then `install(in: database)`.** It adds TEMP triggers for every synced table on the writer
   connection. They log deleted keys, inserted keys, and each column whose value changed. The database doesn't need an engine of
   its own: most Yes Chef suites have none.
4. **Guard 1 throws at the bad insert.** The insert trigger raises when the same key was deleted earlier in the same
   transaction. Every test that uses a guarded database checks this without asking, which is how a new write path gets caught.
   - A transaction observer counts commits and rollbacks, and a SQL function gives triggers the current number.
   - The function returns NULL while `SyncEngine.isSynchronizing`, and triggers skip NULL. The engine itself deletes and reapplies
     rows when it fetches, by design.
   - Insert then delete is allowed.
5. **Guard 2 is `SyncWriteGuard.editsUndone(in:ignoring:open:elsewhere:save:)`.** It opens the editor's copy, runs the other device's
   write, then saves the opened copy. It returns every field both writes changed, every row the save deleted that the other
   write added, and every row it re-added that the other write deleted. `ignoring` defaults to `["dateModified"]`. It **throws**
   if either write changed nothing, so a check can't pass by doing nothing.
6. **Guard 3 is `defaultsSentAsEdits(launch:)`.** It launches two empty stores. A row both of them make has an ID iCloud may
   already hold. It reads the first send from `nextRecordZoneChangeBatch` and returns how many such rows there are, plus each of
   their fields sent with an edit time above 0.
7. **The guards return values or throw.** The target doesn't import Testing. `SyncWriteGuard.mark(_:)` and `changes(since:in:)` are
   public, so a test can also ask which rows a write deleted.

The trigger that makes guard 1 work, for one table:

```sql
CREATE TEMP TRIGGER "syncGuard_insert_<table>" AFTER INSERT ON main."<table>" WHEN syncGuardWrite() IS NOT NULL
BEGIN
  SELECT RAISE(ABORT, 'SyncWriteGuard: <table> row deleted and inserted under the same key in one write')
    WHERE EXISTS (SELECT 1 FROM syncGuardLog WHERE key = lower(NEW."<pk>") AND tbl = '<table>'
      AND op = 'delete' AND txn = syncGuardWrite());
  INSERT INTO syncGuardLog (txn, op, tbl, key) SELECT syncGuardWrite(), 'insert', '<table>', lower(NEW."<pk>");
END
```

Index the log on `(key, tbl, op, txn)`. The update trigger has one `INSERT … WHERE OLD."<col>" IS NOT NEW."<col>"` per column.

## The jon-platform PR (first)

`start-dispatch --platform`. The target, its tests, and three doc edits. The prototype was 112 lines; if yours passes about 200, stop and ask.

**A guard counts only once it has failed on a broken write.** These stay as tests, on a two-table fixture (a parent and a cascading child):

- **Tables:** the guard's list equals the tables given to the engine.
- **Guard 1:** throws for a child deleted and re-inserted in one write, and for a parent deleted and re-inserted. Doesn't throw for the
  same thing across two writes, for an upsert of an existing row, or for a delete and an insert under a new key.
- **Guard 2:** an editor that upserts its opened copy is reported with the exact field. One that updates only its own field isn't.
  A save that writes nothing throws.
- **Guard 3:** a default row with a fixed ID is reported. The same row with a random ID isn't.

Docs:

- `persistence-and-sync.md` § Edits preserve row identity, at the end: "`CloudSyncTestSupport` checks this in tests: install
  `SyncWriteGuard` in every test database. The same target has `editsUndone`, for each editor of a synced row, and
  `defaultsSentAsEdits`, for an app that writes default rows at launch."
- `EXTRACTION-NOTES.md`: a row for the two delete trackers, moved from Yes Chef's and Galavant's tests.
- `SEAM-LEDGER.md`, two live rows:
  - **Galavant and Cockpit adoption of `CloudSyncTestSupport`.** Trigger: the next dispatch in either app that adds a synced table,
    an editor or a default row. Galavant's `installDayDesignDeleteTracking` goes then.
  - **The two-device sync harness.** Evidence: the three files and differences above. Trigger: a fix to one harness that
    another needs.

## The Yes Chef PR (after it merges)

1. **One helper, `guardedBootstrap(path:)`, in the package tests.** It bootstraps with sync disabled, then installs the guard. The engine
   that supplies the table list is built once, in the test context. Use it for every suite that calls `bootstrapDatabase`,
   and install the guard in `syncTestDatabase()`. Leave alone the suites that test the bootstrap itself: cloud sync, storage,
   backup, schema columns and expected CloudKit fields.
2. **Delete `installRecipeChildDeleteTracking` and `recipeChildDeleteIDs`.** Their three call sites use `mark` and `changes(since:)`. The
   promote-to-base test then also sees the promoted variation's own row deleted. That's correct: add it to the expected list.
3. **Split one test's write in two.** `oneConsolidateJoinsEveryTwinToACombinedItemBelowThem` deletes and re-inserts its own fixture
   rows in one write. It's the only test in the suite that trips the guard, and the app code it tests is fine.
4. **`SyncGuardTests`:**
   - The guard's tables equal `YesChefCloudSync.syncedTables.recordTypes`, the list typed by hand beside the engine's.
   - A grocery item deleted and re-inserted in one write throws. The old guard didn't cover groceries.
   - **The five small forms** (menu dish, menu note, calendar dish, calendar note, grocery item). In each, the other device changes
     every field the form holds except the notes, and the form saves new notes. For the menu note, it also adds an
     ingredient line.
   - The recipe editor, which already merges, as the control: nothing undone.
   - Defaults: more than 0 shared rows and no fields reported. With the stored baselines cleared before the engine starts, it
     reports `facets`, `categories` and `aiSettings`.
5. **The five forms fail today, and stay unfixed here.** Put only the final `#expect` inside `withKnownIssue("small-forms-stale")`, so a
   check that throws still fails the test. When the fix lands, `withKnownIssue` fails until it's removed. **Don't touch
   `docs/bugs.md`:** the bug stays open.

## What the architect checked (2026-12-30)

On a throwaway prototype against `main` in all four repos:

- The package's four self-tests pass, and so do `CloudSyncKit`'s own 113 tests. It compiles for iOS, and in release with `#if DEBUG`.
- **Guard 1, Yes Chef's whole package suite:** one hit in 1,066 tests, the fixture in step 3. With that split, nothing else trips it.
- **Guard 2:** all five forms fail, on exactly the fields the other device changed. The menu note also deletes the ingredient line
  the other device added. The recipe editor passes. In Galavant, `Idea.save` passes and a plain upsert of the opened copy fails.
- **Guard 3:** Yes Chef has 74 shared default rows and no fields reported. Without the baselines it reports 508 fields. Cockpit reports none as it
  is, and 64 when the starter feeds are written before the first download.
- **Cockpit's suite** passes with the guard installed in `HuntDevice` (648 tests).
- **Cost:** 5 to 9 more CPU seconds on a suite that takes about 57 to 73. The Mac was busy, so wall times mean little.
- Not run: `scripts/verify`, the app target, and Galavant's suites beyond `TwoDeviceSyncTests` and `DayMoveTests`.

## What it doesn't catch

- **A write no test runs.** Guard 1 covers new write paths only once something tests them. Guard 2 needs a case per editor.
- **`INSERT OR REPLACE` on a synced table.** SQLite doesn't fire delete triggers for it by default. No synced table in the three apps
  uses it today.
- **The app target's tests** (`YesChefAppTests`), which bootstrap their own databases.

**Verification:** jon-platform `docs/verification.md` for the package (tests and the iOS compile), then `scripts/verify` here.

**Done when:** every guard has a test where it fails on a broken write, both PRs' checks pass, no file under `Sources/` or `YesChefApp/`
changed in Yes Chef, and closeout has run. No device gate.

## Out of scope

- Fixing **small-forms-stale**. Its brief comes next, and its tests will be waiting.
- Adopting the guards in Galavant and Cockpit.
