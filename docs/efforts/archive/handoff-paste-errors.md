# Effort — A pasted hand-off return says what's actually wrong

Status: Ready
Summary: When a hand-off return's JSON can't be read, Yes Chef says the JSON can't be read, and where, instead of
claiming a "newer contract marker". The `YC-HANDOFF:` and `YC-CONTRACT:` lines still work when a copy runs them
together with the body on one line. No schema change.

Implements: no ADR (a bug fix inside ADR-0061's hand-off return path). Origin: Jon, 2026-12-17, on the iPad: curating NYT
Cooking comments from Browser capture, he pasted ChatGPT's return and got **Could Not Process Handoff: "This result uses
a newer Yes Chef contract marker. Re-copy the current project instructions…"**. The marker was `YC-CONTRACT: v3`, which
is current. **No persistent model change.** One slice, one PR.

## What happened (architect's read, `origin/main` b494d1e)

ChatGPT's JSON had two faults: curly quotes (already handled: `ReaderFeedbackCurationClient.normalizingTypographicJSONQuotes`)
and, in six of seven tips, `"commentNumbers": 4, 8, 12, 21, 23, 36` with no brackets. In Jon's message to the architect,
the token line, the marker line and the JSON also arrived on one line.

1. **The misleading message.** `AIHandoffIntentImport.stageReaderFeedbackReview`
   (`YesChefPackage/Sources/YesChefCore/AIHandoffIntentImport.swift`, lines 16–36) first strips the marker, then looks
   for the `YC-HANDOFF:` token as line 1 (`AIHandoffToken.stripping`, `AIHandoff.swift` line 621). Without one it falls
   back to reading bare JSON, and when that fails it throws `AIHandoffReturnContractError.instructionsOutOfDate`. That
   error was written for a marker newer than this build.
2. **The same fault behind a good token line gets a different wrong message.** `AIHandoffReturn.readerFeedbackReturn`
   (`AIHandoff.swift` line 887) tries `parseJSONReturn`, then falls back to `Tip:` lines, so broken JSON surfaces as
   "Each tip must begin with `Tip:`" followed by every JSON line.
3. **A run-together header loses data.** If the marker line is `YC-CONTRACT: v3 [ {…} ]`, LLMHandoffKit's
   `HandoffContractMarker.strippingMarker` sees a different-but-not-newer marker, warns, and **removes the whole line**, JSON
   included. If line 1 is `YC-HANDOFF: <uuid> YC-CONTRACT: v3 [ … ]`, the UUID doesn't parse and the token is lost.

## S1 — Say what's wrong, and split a run-together header

1. **A JSON error of its own.** Add `AIHandoffIntentImportError.unreadableReaderFeedbackJSON(String)`. Its message:
   "The returned tips aren't valid JSON (\<detail\>). Ask the chat to send them again as strict JSON, or fix that spot
   and paste again." The detail is `JSONSerialization`'s own description (it names a line and column). Give
   `ReaderFeedbackCurationClient` a parse that reports that detail; `parseJSONReturn`'s callers that only need the
   optional keep working.
2. **Throw it in both places.** In `stageReaderFeedbackReview`'s no-token branch, replace the `instructionsOutOfDate`
   throw with it. In `readerFeedbackReturn`, a deliverable whose first non-blank character is `[` or `{` is JSON-shaped:
   if it doesn't parse, the result carries the JSON error, never the `Tip:` fallback. Keep the `Tip:` path for returns
   that aren't JSON-shaped. `instructionsOutOfDate` is then thrown only by the marker check.
3. **Split a run-together header before the marker is stripped.** In `AIHandoffReturnContract.strippingMarker`
   (`AIHandoffContract.swift` line 41), the one funnel every paste path uses, normalize the head of the text first:
   - If the first non-blank line starts with `YC-HANDOFF:` and a well-formed UUID, followed by more text on that line,
     break the line after the UUID.
   - If a line starts with `YC-CONTRACT:` and a version (`v` then digits, optionally `.` and digits), followed by more
     text, break the line after the version.
   Only these two header lines are touched, and only at those exact points. The body is never rewritten. Do this in
   Yes Chef, not in LLMHandoffKit: Galavant shares that package, and this is one app's paste problem until it isn't.
4. **No bracket repair.** A bare number list after `commentNumbers` stays an error. Guessing at the model's intent is
   the thing the lossless-or-loud rule forbids; item 1 makes the error precise enough to fix by hand.

**Tests (Core, fixtures under `YesChefPackage/Tests/YesChefCoreTests/Fixtures/`):** add Jon's actual return as a fixture
(token, marker, curly quotes, unbracketed `commentNumbers`) in two forms, multi-line and all on one line. Each throws
`unreadableReaderFeedbackJSON`, never `instructionsOutOfDate` or `unparsedReaderFeedbackLines`. The same return with
brackets fixed imports all seven tips from both forms, keeping each tip's backing comment numbers. A one-line
`YC-HANDOFF: <uuid> YC-CONTRACT: v3 <body>` return on an ordinary (non-reader-feedback) hand-off routes to its handoff
with the marker accepted and the body intact. A `YC-CONTRACT: v4` marker still throws `instructionsOutOfDate`.

## Verify

`scripts/check-drift.sh`, the generic iOS build, `swift test` for the package, and `YesChefTests`
([`verification.md`](../../verification.md)).

## Done when

- The tests above pass.
- **Jon's device gate**, on the iPad: in Browser, capture a recipe with comments, **Curate → Copy Prompt**, and paste back
  a return with one `commentNumbers` list missing its brackets. The alert says the tips aren't valid JSON and names a
  line and column, with no mention of a contract marker. Fix the brackets, put everything on one line, and paste
  again: the tips appear for review.
