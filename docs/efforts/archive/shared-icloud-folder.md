# Effort — Yes Chef's files move under iCloud Drive's `jon-platform` folder

Status: Ready
Summary: Yes Chef's backups and Kitchen Knowledge exports go to `jon-platform/Yes Chef/` in the shared `iCloud.com.jonphillips.platform` container, Back Up Now and Restore open there, and Yes Chef stops publishing its own container, so the *Yes Chef* folder leaves the top of iCloud Drive. No schema, sync, or sharing change.

**Implements:** jon-platform [ADR-0013](../../../../jon-platform/docs/adr/0013-one-jon-platform-folder-in-icloud-drive.md)
Rollout step 2. Read the ADR first, D4 especially. `CloudSyncKit` already has everything this needs (jon-platform
#226). Fit Happens went first and passed its gate (fit-happens #46, its DONE-LOG 2026-12-01); this follows the same
shape. Fit Happens' gate found one gap, so item 4 below is new here.

## The old backups move on the Mac, not the phone

Yes Chef's old `Documents/Backups/` holds 16 snapshots, 3.9 GB. The kit's one-time move downloads a file before
moving it, so on the phone that would mean 3.9 GB of downloads. On the Mac, moving a file iCloud hasn't
downloaded between containers is a rename that downloads nothing (tried on 2026-12-01 with a Fit Happens backup).
So **after this PR merges and before Jon installs the build, the architect moves them on the mini**: every file in
`iCloud~com~jonphillips~yeschef/Documents/Backups/`, `manifest.json` included, into
`iCloud~com~jonphillips~platform/Documents/Yes Chef/Backups/`, with plain `mv`, skipping any name already there.
The app's own move then finds at most the day or two its old build wrote in the meantime. Nothing in this PR does
the Mac move.

## The work

1. **Entitlements** (`YesChefApp/YesChef.entitlements` and `YesChefApp/YesChef-Dev.entitlements`): add
   `iCloud.com.jonphillips.platform` to both `com.apple.developer.icloud-container-identifiers` and
   `com.apple.developer.ubiquity-container-identifiers`. Keep `iCloud.com.jonphillips.yeschef` (CloudKit sync and
   chat access's `MCP/`) and `iCloud.com.jonphillips.yeschef.cookbook`.
2. **`project.yml` → `NSUbiquitousContainers`:** add the shared container exactly as ADR-0013 D1 gives it
   (`jon-platform`, public, `Any`), identical to Fit Happens'. Set `iCloud.com.jonphillips.yeschef`'s
   `NSUbiquitousContainerIsDocumentScopePublic` to `false`.
3. **Backups:** `YesChefCloudSync.databaseBackupConfiguration` passes
   `sharedBackupLocation: .platform(folderName: "Yes Chef")`.
4. **Back Up Now and Restore open in that folder** (`SettingsViews.swift`, the `.fileExporter` and
   `.fileImporter` around line 211). Resolve the folder the way Fit Happens' `BackupFolderModel` does: the
   container from the configuration's `backupContainerIdentifier`, then `backupDirectory(in:)`, off the main
   actor. Pass it to both with `.fileDialogDefaultDirectory(_:)` (ADR-0013 D4). Without it, iOS opens the Save
   sheet in the last folder used, which after the move is the old, hidden one.
5. **Kitchen Knowledge** (`KitchenKnowledgeExportModel.swift`): write to
   `<shared container>/Documents/Yes Chef/Knowledge` (`Knowledge-Dev` for dev builds, as now), with the container
   from `SharedBackupLocation.platformContainerIdentifier`. No old exports exist to move.
6. **`scripts/promote-knowledge`:** `ICLOUD` becomes
   `~/Library/Mobile Documents/iCloud~com~jonphillips~platform/Documents/Yes Chef/Knowledge`, and its tests follow.

**Verification:** `scripts/check-drift.sh` and the `promote-knowledge` tests, per `docs/verification.md`. What
Files shows, the move, and where the Save sheet opens are device-only. Name them in the PR as unverified.

## Device gate (Jon, TestFlight build on the iPhone, after the architect's Mac move)

1. Open Yes Chef. In Files, **jon-platform** holds both **Fit Happens** and **Yes Chef** (ADR-0013's second open
   question: two apps declaring the container keep one folder and its name).
2. `jon-platform/Yes Chef/Backups` holds the old automatic backups.
3. Settings → **Back Up Now**: the Save sheet opens in `jon-platform/Yes Chef/Backups`. Save. **Restore…** opens
   there too. Cancel.
4. The top-level **Yes Chef** folder is gone, on the iPhone and in Finder on the Mac.

## Done when

The PR builds clean through `check-drift.sh` with the `promote-knowledge` tests passing, and closeout runs
(ADR-0005 D16) and adds the gate above to `device-passes.md`.
