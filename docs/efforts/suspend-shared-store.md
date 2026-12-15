# Effort — Yes Chef lets go of its database before iOS suspends it

Status: Dispatched
Summary: iOS kills Yes Chef with `0xdead10cc` when it suspends the app while the sync engine holds a lock on the
App Group store. Adopt CloudSyncKit's `DatabaseSuspensionController` and `SyncStartGate`, as Galavant and Bright
Lights did, and have the share extension release the store before it finishes. No schema, sync-format, or UI change.

Implements: jon-platform `EXTRACTION-NOTES.md`, the CloudSyncKit suspension row ("Yes Chef's store is also in an app
group … the same exposure, with no crash recorded. Adopting it is Yes Chef's call."). Jon made the call on
2026-12-15. Background and design: galavant `docs/efforts/archive/launch-lock-suspension.md` and bright-lights
`docs/efforts/archive/app-group-store.md` § A. Code lands only in this repo; CloudSyncKit isn't changed.

## Why

A TestFlight crash on 2026-12-15 (build 1353, iPhone 17 Pro): RunningBoard sent `SIGKILL` with
`0xdead10cc` five seconds after launch, with the main thread idle. The GRDB writer queue was inside a write,
unpacking `CKServerTimestamp` system fields, which is SQLiteData's sync engine saving fetched changes. The likely
path is a CloudKit push (`remote-notification` background mode) waking the app, the engine fetching, and iOS
suspending the app mid-write. iOS kills any app suspended while it holds a lock on a file in a shared container. The
store is in `group.com.jonphillips.yeschef` (`YesChefDatabaseStorage`), and nothing in Yes Chef requests background
time, stops the engine, or posts `Database.suspendNotification`.

## The work

Follow Bright Lights' adoption: `BrightLights/BrightLightsApp.swift` (`init`, `startSyncIfEnabled`,
`BrightLightsIOSDelegate`) and `BrightLightsSchema/Database.swift` (`bootstrapBrightLightsDatabase`).

1. **Observe suspension.** In `bootstrapDatabase(path:syncMode:eraseDatabaseOnSchemaChange:)`
   (`YesChefCore/Schema.swift`), set `configuration.observesSuspensionNotifications` for a live store. This one
   bootstrap serves the app, the share extension, and restore candidates. Restore candidates
   (`migrateRestoreCandidate`) are opened and closed in the foreground, so either setting is fine there. Say which
   you chose in the PR.
2. **Mark the engine available.** The controller reads `\.syncEngineAvailable`, whose live value is `false`. Set it
   `false` before `makeSyncEngine` and `true` after it, as Bright Lights' bootstrap does. Without this the controller
   never sees the engine: it never stops it, and treats a busy engine as quiet.
3. **One gate.** Create a `SyncStartGate` in `YesChefApp.init` and put it in `\.syncStartGate` inside
   `prepareDependencies`, before `bootstrapDatabase()`. After opening the live store, call
   `repeatBootstrapSuspensionIfExpired` and post `Database.suspendNotification` from it, as Bright Lights does.
4. **Expiring bootstrap.** Run the app's bootstrap (the `prepareDependencies` block's database steps: bootstrap,
   the AI settings migration, the sample seed) inside `syncStartGate.performExpiringBootstrap`. If it throws and
   `shouldExitBootstrap(for:)` is true, log and `exit(0)`. Otherwise fail as today. The share extension keeps its
   own bootstrap.
5. **Gate every start and stop.** Every path that starts or stops the engine runs inside `gate.run`, and every
   `engine.start()` inside `gate.start`:
   - `YesChefCloudSync.startIfManuallyEnabled()`, used at launch and by `SyncHealthModel`'s enable and Try Again,
     through CloudSyncKit's `startSyncEngine:` parameter;
   - `YesChefCloudSync.redrainPendingRecordZoneChangesIfManuallyEnabled()`, its stop and start, through
     `stopSyncEngine:` and `startSyncEngine:`.

   When `gate.start` refuses because background time expired, the controller restarts sync on the next foreground.
   Don't report that as `.started` to `SyncHealthModel` if a cheap way exists. If not, say so in the PR.
   `purgeRetiredRecordTypesWhenIdle` already returns when the engine isn't running. `SyncHealthModel`'s
   `fetchChanges()` doesn't start or stop the engine, so leave both alone.
6. **The controller.** Give `CookbookAppDelegate` (`YesChefApp/CookbookSharing.swift`)
   `application(_:didFinishLaunchingWithOptions:)`, which creates and keeps a `DatabaseSuspensionController` whose
   `startSync` calls the gated start from step 5. The delegate still returns its scene configuration as now.
7. **The share extension.** Before each `extensionContext?.completeRequest` in
   `YesChefShareExtension/ShareViewController.swift`, post `Database.suspendNotification`, as Galavant's
   `ShareViewController.finish()` does. There are three: the save, the discard, and the setup-required view. On save,
   keep the existing order and add the suspend just before completing: write, wait for the pending change, post the
   `DatabaseChangeBeacon`, suspend, complete.

Don't touch `CookbookMirror`. Its store is in the app's own Application Support, which iOS doesn't police. Leave
ChatAccessKit's export refresh alone as well: it already ends its background task and cancels on expiry.

## Tests

The plan and gate are tested in CloudSyncKit. Here, test the wiring that can go wrong without a device:
- the live bootstrap's configuration observes suspension, and the engine is available after bootstrap
  (`syncEngineAvailable` false before, true after);
- a gated start refused after expiry doesn't start the engine, and `startSyncEngine` isn't called;
- the redrain stop and start run inside one `gate.run`.

## Verify

`scripts/check-drift.sh`, the generic iOS build (app and share extension), and `swift test --package-path
YesChefPackage` (`docs/verification.md`). There's no simulator UI pass; the device gate covers it.

## Done when

- The tests above pass. Closeout files the device gate below and archives this brief.
- After merge, the architect updates the CloudSyncKit row in jon-platform `EXTRACTION-NOTES.md`: Yes Chef consumes
  the controller.
- **Jon's device gate**, on iPhone 17 Pro with the TestFlight build:
  1. Edit a recipe on the iPad. Within a few seconds, background Yes Chef on the iPhone, then lock it. Repeat three
     times.
  2. Share a web page into Yes Chef, save, and switch away at once.
  3. Leave Yes Chef unopened for a day of normal edits on the iPad.

  Afterwards, there are no new `YesChef` crash notifications and no `0xdead10cc` reports in Settings → Privacy &
  Security → Analytics Data. Opening Yes Chef on the iPhone shows the iPad's edits, and Settings → Sync shows no
  start error.
