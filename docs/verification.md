# Verification

Run `scripts/verify` before handing off. It picks its checks from the paths the slice changed:

- **Always:** `scripts/check-drift.sh`. It regenerates the project, runs SwiftLint and the repo's
  guards, `swift test` for `YesChefPackage` and `YesChefMCP`, and compiles the app test target.
- **`YesChefApp/`, `YesChefShareExtension/`, `YesChefPackage/Sources/` or `project.yml`:** the
  generic iOS build, the only device-SDK evidence for the app.
- **`YesChefApp/`, `YesChefAppTests/` or `project.yml`:** `scripts/app-tests`, which runs the
  `YesChefTests` target on a simulator and drives no UI.

Use `scripts/verify --list` to inspect the selection, and `ran --required` to check the
record (closeout runs it). The nightly run uses `scripts/verify --full` for every check.
While iterating, run the narrowest relevant test. Builds and tests run through `quiet-run`
and elevated from the first attempt. Jon performs device passes; agents do not drive or
screenshot a simulator.

## Where a test goes

- **`YesChefPackage/Tests/` by default.** It runs on every dispatch, with no flag and no simulator.
- **The app target when the defect lives in a model and its bindings put together.** Core tests
  certify the parts. Two shipped defects lived in that gap (ADR-0030's restore, dead through three
  reviews and a green Core suite, and V4c's inserted-step section drift), so a fix to a model-level
  defect wants its regression test in `YesChefAppTests/`.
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
