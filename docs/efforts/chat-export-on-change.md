# Effort — The chat export is written whenever the library changed

Status: Ready
Summary: Switching away from Yes Chef writes a fresh chat export whenever the library changed since the last one,
instead of at most once per 15 minutes. The kit's refresh type takes an optional content fingerprint, and Yes Chef
passes a hash of its export. No schema, sync, or export-format change.

Implements: [jon-platform ADR-0011 Amendment 1](../../../jon-platform/docs/adr/0011-chat-access-export-refresh.md#amendment-1--a-changed-library-skips-the-throttle-2026-12-06).
Follows [chat-access-export-refresh](archive/chat-access-export-refresh.md), which moved the lifecycle into
`ChatAccessKit`. Makes [ADR-0060](../decisions/ADR-0060-chat-access-over-mcp.md) Amendment 2-D5's "recipe first"
flow hold: Jon saves the recipe, switches to ChatGPT, and chat finds it.

## Why

`ChatAccessExportRefresh.appDidEnterBackground()` exports only when `ChatAccessExportWriter.isDue` says so (15
minutes). If Jon saves a recipe and switches to ChatGPT within 15 minutes of the last export, chat reads the old export
and can't find the recipe until he taps Settings → Chat Access → Refresh.

## Part 1 — jon-platform package PR (first)

Per jon-platform `docs/agent-collaboration.md` § Dispatches whose code lands in jon-platform. Title it for this effort
and link this brief.

1. **`ChatAccessExportRefresh` takes an optional fingerprinted build** (ADR-0011 Amd 1-D1). The build returns the
   encoded bytes and a fingerprint `String`. The existing `Build` and initializer keep compiling and behave exactly as
   now. You decide the names and shape (a second initializer, or a payload type), but keep it additive.
2. **With a fingerprint, `appDidEnterBackground()`**, when `isEnabled()`:
   - begins the background task and builds, even when the writer isn't due;
   - writes (forced past the throttle) when the fingerprint differs from the stored one, or none is stored, or the
     writer is due;
   - otherwise ends the background task with no write and **leaves `lastOutcome` unchanged**, so Yes Chef shows no
     throttled message after every switch.

   It keeps the one-run-at-a-time rule, cancellation checks, and expiry handling.
3. **`refresh()`** writes as now, and records the fingerprint when it has one.
4. **`ChatAccessExportWriter` stores the last written fingerprint** in its defaults, next to the date and size, only
   after a write succeeds. Taking it as a parameter of `write(…)` is fine.
5. **Tests in `ChatAccessKitTests`:**
   - unchanged and not due: no write, the background task begun and ended, `lastOutcome` unchanged;
   - changed and not due: writes;
   - unchanged and due: writes;
   - no stored fingerprint: writes;
   - `refresh()` stores the fingerprint, and an unchanged background call after it doesn't write;
   - disabled: no build and no background task;
   - expiry during a fingerprinted build cancels it and stores no fingerprint;
   - the existing tests pass unchanged.
6. **Housekeeping:** mark ADR-0011 Amendment 1 accepted and built in this PR, both in the ADR and in
   `docs/adr/README.md`.

**Verification, listed in the PR body:**
- `scripts/quiet-run swift test --package-path packages/ChatAccessKit`;
- an iOS compile of the package, from `packages/ChatAccessKit`:
  `../../scripts/quiet-run xcodebuild -scheme ChatAccessKit -destination 'generic/platform=iOS Simulator' build`;
- `scripts/build` for Yes Chef, Galavant, and Fit Happens. The change is additive, so they build unchanged.

## Part 2 — Yes Chef PR (after Part 1 merges)

1. **The fingerprint, in `YesChefCore`** beside `ChatAccessExportCoding`: SHA-256 (CryptoKit), hex-encoded, of
   `ChatAccessExportCoding.encode` applied to a copy of the export with `generatedAt` set to a fixed date and `device`
   set to `""`. The encoder already uses `.sortedKeys`, so unchanged data encodes to the same bytes. Build the export
   once, with the real `generatedAt` (the meal-plan window is relative to its day, so the fingerprint changes once a
   day, which is fine). Then encode twice: once normalized for the hash, once for the file.
2. **`ChatAccessExportModel`** passes the fingerprinted build. Everything else stays: the Settings surface, the
   wording, and `isEnabled: { true }`.
3. **Tests:**
   - `YesChefCoreTests`: on an unchanged database, the fingerprint is equal across different `generatedAt` times on
     the same day and different devices. It changes when a recipe's title changes, an ingredient line's text
     changes, a recipe note is added, a recipe is deleted, a menu item is added, or a meal-plan item in the window is
     added.
   - `YesChefAppTests/ChatAccessExportModelTests.swift`: after a write, an edit to the library followed by
     `appDidEnterBackground()` inside 15 minutes writes. With no edit, it doesn't.

**Verification:** `scripts/check-drift.sh`, per `docs/verification.md`.

**Done when:** the package PR is merged, Yes Chef passes the fingerprinted build, its tests pass, and closeout runs
(ADR-0005 D16), appending the device gate below.

## Device gate (Jon)

On the iPhone, open Settings → Chat Access, tap Refresh, and note the Last export time. Save a new recipe, switch to
ChatGPT at once, and ask it to find that recipe. It finds it, and the export age it reports is about 0 minutes. Back in
Yes Chef, change nothing, switch away and back, and check that Settings shows the same Last export time as after the
save.
