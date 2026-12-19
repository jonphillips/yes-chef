# Verification

What every Yes Chef dispatch runs before it hands off, and what the architect reruns at the PR head.
The house rules for running it are jon-platform's and aren't restated here: noisy commands go through
`quiet-run`, builds and tests run elevated from the first attempt, a failure from an elevated run is
pasted and stops the work (`AGENTS.md` § Token discipline; `agent-collaboration.md` § The loop, "A
brief's verification stanza is lean"), and no agent drives or screenshots a simulator ("A runtime check
is either a UI test or Jon's"). An elevated build that can't reach the compiler is an architect gate,
not a pass.

## The commands

Run line 1, plus each later line the diff matches.

1. **Always:** `scripts/check-drift.sh`. It regenerates the Xcode project, runs SwiftLint, the
   bundle-id and scheme guards, `swift test` for `YesChefPackage` and `YesChefMCP`, and
   `build-for-testing` for the `YesChefTests` app target (compiled and linked, not run).
2. **A change in `YesChefApp/`, `YesChefShareExtension/` or `project.yml`:** the generic app build,
   which is the only device-SDK evidence for the app target:
   `scripts/xcodebuild-summary.sh -scheme YesChef -destination 'generic/platform=iOS' -skipMacroValidation CODE_SIGNING_ALLOWED=NO build`
3. **A change to `YesChefApp/` model code** (an `@Observable` model, its extensions, or a display
   model; not a view-only or copy change): `YESCHEF_RUN_APP_TESTS=1 scripts/check-drift.sh` in place
   of line 1. It runs the `YesChefTests` target on a simulator, the one sanctioned simulator use. It
   runs tests and drives no UI. Nothing else executes that target, so it rots unseen without this
   (2026-08-06: five tests had been red on `main` for a while). This is the only way to run it; the
   hand-typed `simctl` one-liner this doc used to give is retired.

Jon does the device pass on `iPad Pro 13-inch (M5) (16GB)` and `iPhone 17 Pro`.

## Where a test goes

- **`YesChefPackage/Tests/` by default.** It runs on every dispatch, with no flag and no simulator.
- **The app target when the defect lives in a model and its bindings put together.** Core tests
  certify the parts. Two shipped defects lived in that gap (ADR-0030's restore, dead through three
  reviews and a green Core suite, and V4c's inserted-step section drift), so a fix to a model-level
  defect wants its regression test in `YesChefAppTests/`. Say in the PR that you ran line 3.
- **Keep pure logic out of the app layer.** Formatting, serialization and parsing belong in
  `YesChefPackage`, where the package build catches them (#185's break was `HandoffIntents.swift`
  calling `date: .full`).

## Yes Chef gotchas

- **The Xcode project is generated from `project.yml` and never committed;** only
  `project.xcworkspace/xcshareddata/swiftpm/Package.resolved` is tracked (jon-platform
  `docs/ios/drift-control.md`). The git hooks (`git config core.hooksPath .githooks`),
  `check-drift.sh` and `xcodebuild-summary.sh` regenerate it. Edit `project.yml`, never the `pbxproj`.
  `project.yml` globs the source folders, so a new `.swift` file is invisible to the app target until
  the project regenerates. A green app build that omits new files never ran (ADR-0021 V4a, PR #285).
- **The scheme's test target is `YesChefTests`; its folder is `YesChefAppTests/`.**
  `-only-testing:YesChefAppTests/…` fails with a misleading "isn't a member of the specified test plan
  or scheme".
- **The app-test teardown hangs after a failed run.** `quiet-run` kills it 60 seconds after the failed
  verdict and exits 1: read the `✘` lines and fix the test.
- **If the `Ld … SQLiteData.framework` undefined-symbols wall returns, `xcodebuild clean` first.**
  SQLiteData links `StructuredQueriesCore` through Swift autolinking against the `PackageFrameworks`
  search path, not a declared dependency, so it's build-order sensitive, and a stale eager-linking TBD
  looks identical.
- **Codex's sandbox can't run the `YesChefTests` target** (no CoreSimulator), so its "couldn't run the
  app tests" is structural. It once hid two genuinely red tests, so the architect reruns line 3 at the
  PR head whenever the diff matches it.
