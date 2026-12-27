# Effort — The grocery list is on your phone before you open it

Status: Ready
Summary: A change made on one device downloads to the other while Yes Chef is closed there, when iOS delivers the push. A push briefly restarts sync, downloads, then stops it again. First, the shared sync engine stops listening to engines it has dropped, so restarting it can't lose records. No schema change.

Asked by Jon, 2026-12-27: a grocery list made on the iPad should be on the phone at the store. Shared code lands in
jon-platform first, then this repo (jon-platform `docs/agent-collaboration.md` § Dispatches whose code lands in
jon-platform). Related: [suspend-shared-store](archive/suspend-shared-store.md), galavant
`docs/efforts/archive/launch-lock-suspension.md`.

## Why

**The sending side works.** SQLiteData sends pending changes on `willResignActive`, and `DatabaseSuspensionController`
holds background time so the upload can finish. Don't change either.

**The receiving side has a gap.** About 30 seconds after Yes Chef leaves the screen, `expire()` stops the engine and
suspends the database, so iOS doesn't kill the app with `0xdead10cc`. If a push then wakes the suspended process, no
engine is there to fetch, and nothing restarts one until the app is opened. That's from reading the code.

**This changes an earlier rule.** Galavant's brief says "Don't add a remote-notification delegate", because a push
couldn't be bracketed and because a stopped engine can still write. Part 1 removes the second reason. The first was
about an engine that handles the push by itself. Here the engine is stopped when the push arrives, so our code decides
when the database resumes and when it's suspended again.

## Part 1: jon-platform, `Vendor/sqlite-data`

`SEAM-LEDGER.md`, "Patched SQLiteData", defect (3): `stop()` drops the engines, but a dropped engine's events are still
handled. If a fetched batch fails on a suspended database and the same engine later saves its state, those records are
never fetched again. Restarting on every push would make that more likely, so fix it first.

1. **Ignore dropped engines.** `handleEvent(_:syncEngine:)` returns without effect unless `syncEngine` is identical
   (`===`) to the stored private or shared engine. `nextRecordZoneChangeBatch` returns `nil` for one. Events that arrive
   while `start()` is storing new engines must still be handled.
2. **`stop()` resets the activity counts.** Once a dropped engine's `did…` events are ignored, a count left above zero
   would make every later expiration look busy. After a stop, `isSynchronizing` is false, and an event already in
   flight can't change the counts or take them below zero.
3. Add this as a patch in `PATCH.md`, with its exit condition. Update defect (3) in `SEAM-LEDGER.md`.

If an existing test depends on events from a dropped engine, say so in the PR before changing it.

## Part 2: jon-platform, `packages/CloudSyncKit`

Same PR as Part 1. Add a **wake** to `SyncSuspensionPlan`, `SyncStartGate` and `DatabaseSuspensionController`. As now,
the decisions are pure and the controller only performs them.

| When a push arrives | Do |
| --- | --- |
| App in the foreground | Nothing. The running engine handles it. |
| In the background, time not expired (including a cold launch) | Await `engine.fetchChanges()`. Leave the background task alone. |
| Expired while quiet (stopped and suspended) | Begin a background task, resume the database, start through the gate, await `fetchChanges()`, then finish. |
| Expired while busy (still running, not suspended) | Begin a background task, start only if a start was denied, await `fetchChanges()`, then finish. |
| Bootstrap expired | Nothing. The next launch or foreground recovers, as today. |

- **Begin the task before resuming the database.** If `beginBackgroundTask` returns `.invalid`, run the expiration
  path and don't resume.
- **Finish** uses the existing expiration path: quiet means stop, suspend, end the task. If the engine is busy, for
  example sending, leave the task to its expiration handler. Don't poll.
- **iOS's expiration can come first.** It runs the same path once, and the later finish does nothing.
- **Opening the app during a wake wins.** The finish must not stop or suspend anything after `enterForeground`, even
  if the app has gone to the background again by then.
- **Overlapping pushes:** each fetches, and only the last one finishes the wake.
- **Don't fetch inside `gate.run`.** `startSync` already uses it, and nesting deadlocks.
- The public entry point is async and returns whether it fetched, had nothing to do, or failed. It takes an optional
  start closure for wakes, which defaults to `startSync`.

Put the sequence behind injected closures, so it's tested on macOS without UIKit. The apps that don't call it behave as
before. Update the suspension row in `EXTRACTION-NOTES.md`.

## Part 3: Yes Chef

1. **Receive the push.** `CookbookAppDelegate` (`YesChefApp/CookbookSharing.swift`) implements
   `application(_:didReceiveRemoteNotification:fetchCompletionHandler:)`. For a CloudKit notification, it calls the
   controller and completes with `.newData`, `.noData` or `.failed`. It calls the handler exactly once, for anything
   else too.
2. **A wake doesn't purge.** `startIfManuallyEnabled` ends by starting `purgeRetiredRecordTypesWhenIdle`. The wake's
   start skips it; launch and foreground starts keep it.
3. **Show that it happened.** Settings → Sync's detail gets one row, **Last background check**: the time a push last
   led to a finished fetch in the background, `None yet`, or `Didn't finish` with the time when the latest one failed or
   ran out of time. Keep it in `UserDefaults` on this device, not in a synced table. This row is how Jon can tell a push
   that never came from a fetch that failed.

**Don't:** add a second CloudKit subscription, call `registerForRemoteNotifications`, change `UIBackgroundModes`, or
adopt this in Galavant or Bright Lights.

## What we don't know yet

Apple documents that `CKSyncEngine` subscribes to silent pushes, but not whether the app delegate also gets them when no
engine is running. Only a device shows it. iOS also delays or drops silent pushes, and sends none to a force-quit app,
so this improves the odds and doesn't guarantee the download.

If the device gate shows `None yet` every time, the follow-up is a `BGAppRefreshTask` that calls the same wake. Don't
build it here.

## Tests

- **SQLiteData:** a fetched batch fails on a suspended database, the engine is stopped, and its later state update isn't
  saved, so a new engine fetches the batch again. Show that the test fails without the patch. Also: a dropped engine
  gives no batch; counts are zero after a stop mid-fetch; events during `start()` are handled.
- **CloudSyncKit:** every row of the table, in effect order; finish while quiet and while busy; expiration before
  finish; an invalid task; foreground during a wake, then background again; two overlapping pushes; a failed fetch still
  finishes.
- **Yes Chef:** a wake's start doesn't purge and a foreground start does; the row's three states.

## Verify

jon-platform: `docs/verification.md`, plus the full `Vendor/sqlite-data` test suite, and `scripts/build` for each app
that uses CloudSyncKit except mothballed Urbane. Yes Chef: `scripts/verify`.

## Done when

- The jon-platform PR has merged, then the Yes Chef PR, with the tests above passing.
- Closeout files this gate:

**background-sync-on-push (risk):** TestFlight, iPad and iPhone. Open Yes Chef on the iPhone, go to the Home Screen
without force-quitting, lock it and wait 2 minutes. On the iPad, add a grocery item and close Yes Chef at once. Wait 10
minutes. Put the iPhone in Airplane Mode with Wi-Fi off, then open Yes Chef → the item is there, and Settings → Sync →
Last background check is later than the iPad edit. Try three times, since iOS may skip one → it works at least twice,
and over the next week there are no new YesChef 0xdead10cc reports. Tell the architect the result: a pass queues Galavant
and Bright Lights, and `None yet` queues the fallback.
