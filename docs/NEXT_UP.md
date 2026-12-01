# Next Up — Yes Chef's files move under iCloud Drive's `jon-platform` folder · Dispatch 1

**Slices:** shared-icloud-folder Dispatch 1
**Briefs:** docs/efforts/shared-icloud-folder.md
**Done when:** per the brief. Backups and Kitchen Knowledge go to `jon-platform/Yes Chef/`, Back Up Now and Restore open there, Yes Chef stops publishing its own container, and `promote-knowledge` reads the new path, clean through `scripts/check-drift.sh`. Closeout (ADR-0005 D16) adds the device gate and leaves `NEXT_UP.md` empty.
**Owed:** see [device-passes.md](device-passes.md)
**Notes:** jon-platform ADR-0013 Rollout step 2. The old backups move on the Mac, by the architect, after merge and before Jon installs; nothing in this PR does that.
