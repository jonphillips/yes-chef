# Effort — Verify in tiers: `scripts/verify` runs what the slice touched

**Status:** Ready · **Summary:** A new `scripts/verify` turns verification.md's three lines into the slice and nightly
tiers Bright Lights has. Path rules replace line 3's judgment call, a new `scripts/app-tests` replaces
`YESCHEF_RUN_APP_TESTS=1`, and `scripts/verify --full` runs everything for jon-platform's nightly run on the mini. No
app code changes.

**Implements:** jon-platform [`docs/efforts/archive/verify-in-tiers.md`](https://github.com/jonphillips/jon-platform/blob/main/docs/efforts/archive/verify-in-tiers.md)
D1, and jon-platform `docs/ios/drift-control.md` § An app's `scripts/verify`. Branch `effort/verify-in-tiers`. One PR.
**Model:** Bright Lights' `scripts/verify`, `scripts/app-tests` and `scripts/tests/verify.sh`, which already follow
the contract. Copy their shape; the paths below are Yes Chef's.

## Why

The architect's review now reads the run record instead of rerunning (jon-platform #369), but only for an app whose
`scripts/verify` says what's required. Yes Chef's line 3 is a judgment ("model code, not a view-only change"), and
the record can't tell line 3's run from line 1's: both record `scripts/check-drift.sh`. The night on the mini runs
every opted-in app's `scripts/verify --full` on `main`, so the `YesChefTests` target stops depending on someone
remembering it (2026-08-06: five tests sat red on `main`).

## Decisions pinned in this plan

1. **`scripts/app-tests` runs the `YesChefTests` target on a simulator,** as `YESCHEF_RUN_APP_TESTS=1` does today,
   choosing the simulator the same way. It prints the executed-test count. `check-drift.sh` keeps building the target
   (`build-for-testing`) but no longer runs it: the flag and its block go, and `scripts/app-tests` is the one way to
   run it. The teardown-hang handling stays wherever `quiet-run` needs it.
2. **`scripts/verify` follows the drift-control contract.** `--list [<base>]` prints one command per line, exactly
   as `quiet-run` records it; the default base is the merge base with `origin/main`, counting tracked and untracked
   changes. Without `--list`, it runs the list through `quiet-run` in order and stops at the first failure. The list:
   - always `scripts/check-drift.sh`;
   - when anything under `YesChefApp/`, `YesChefShareExtension/`, `YesChefPackage/Sources/` or `project.yml`
     changed, line 2's generic iOS build, as one command;
   - when anything under `YesChefApp/`, `YesChefAppTests/` or `project.yml` changed, `scripts/app-tests`.

   `scripts/verify --full [--list]` ignores the diff and prints or runs all three.
3. **`docs/verification.md` describes the tiers.** "The commands" becomes: run `scripts/verify` before ready;
   `ran --required` checks the record (closeout runs it); while iterating, run the narrowest test. Name
   `scripts/verify --full`, which the nightly run uses. "Where a test goes" stays, with "Say in the PR that you ran
   line 3" removed (the record says it). The gotcha that Codex's sandbox can't run the target, and the architect
   reruns line 3, goes: Codex runs it escalated now, and the review reads the record.

## Tests

`scripts/tests/verify.sh`, bash 3.2-safe. In a fixture git repo with an `origin/main`, `scripts/verify --list` prints:

- only `scripts/check-drift.sh` for a docs-only change, and for a change in `YesChefMCP/` alone;
- that plus the generic build for a change in `YesChefPackage/Sources/` alone;
- that plus the generic build and `scripts/app-tests` for a change in `YesChefApp/`, one file untracked;
- `scripts/check-drift.sh` and `scripts/app-tests` for a change in `YesChefAppTests/` alone;
- all three for `project.yml`, and for `--full --list` whatever the diff.

## Done when

`scripts/tests/verify.sh` passes under both bashes. `scripts/verify --full` passes on the branch, and the PR body
gives `scripts/app-tests`' executed-test count. `scripts/verify` passes, and `ran --required` lists each command as
passed. `git grep -n YESCHEF_RUN_APP_TESTS -- ':!docs/DONE-LOG.md' ':!docs/**/archive/**'` prints nothing. No device gate.

**After merge (architect):** add `yes-chef` to jon-platform's `machine/nightly-verify.conf`.
