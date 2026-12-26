# Effort — Pasted reader tips survive ChatGPT's copy

Status: Blocked on jon-platform (S1 complete; S2 blocked)
Summary: Copy Prompt for NYT comments asks ChatGPT for plain `Tip:` and `Comments:` lines instead of JSON, and Yes Chef
reads them by label, so quotes, brackets and line breaks lost in copying do no harm. Curate in Yes Chef reports an
unreadable reply instead of showing nothing. No schema change.

Implements: [ADR-0025 Amendment 2](../decisions/ADR-0025-reader-comment-ingestion.md#amendment-2--a-copied-prompt-returns-labeled-lines-not-json-2026-12-25).
Read it first. Origin: Jon, 2026-12-25, on the iPad: a pasted curation failed with "Each tip must begin with `Tip:`"
followed by JSON. Follows [handoff-paste-errors](archive/handoff-paste-errors.md) (2026-12-17), whose "no bracket
repair" rule stands. **No persistent model change.** S1 is one PR.

## What's wrong (architect's read, `main` c0eeffa)

All in `YesChefPackage/Sources/YesChefCore/` unless named.

1. **JSON doesn't survive the trip.** Jon's paste is the first fixture below. `ReaderFeedbackCurationClient.handoffPrompt`
   sends the in-app call's JSON instructions word for word.
2. **It got the wrong error.** `AIHandoffReturn.readerFeedbackReturn` (`ReaderFeedbackCuration.swift`) calls a payload
   JSON-shaped only when it starts with `[` or `{`. This one starts with `\[`, so it fell through to the `Tip:` lines.
3. **Straightening quotes breaks valid JSON.** `normalizingTypographicJSONQuotes` runs on every return, and replaces
   curly quotes inside a tip's text too. `[{"text": "Cook until “jammy”.", "commentNumbers": [3]}]` parses before it and
   fails after it (the architect ran this). Both routes go through it.
4. **The in-app route hides a bad reply.** `liveValue` ends in `parse`, which is `parseJSONReturn(…) ?? []`, so an
   unreadable reply shows nothing at all. Valid JSON of the wrong shape (`{"feedback": […]}`) also reads as zero tips.
5. **A one-line paste misses its own token.** `HandoffInAppTransport.pastedReaderFeedbackResults`
   (`YesChefApp/HandoffInAppTransport.swift`) looks for the token in the raw text. `stageReview`, just above it, runs
   `AIHandoffReturnContract.strippingMarker` first, which is what splits a run-together header. So when a copy loses its
   line breaks, the right return gets the "missing its tag or does not match this capture" prompt.

## S1 — Labeled lines, and both routes loud

### 1. The copied prompt asks for lines

Split `instructions` into the curation rules both routes share (selectivity, atomic points, precision over recall, no
`YC-LEARNINGS:`) and each route's return format. `prompt(comments:sourceURL:)` ends with JSON wording too
(`consensusDistilled`, "Return JSON only"), so move that into the in-app format. The in-app wording doesn't change. The
copied prompt mentions JSON nowhere, and its format reads:

```
Return each point as two labeled lines, with a blank line between points:

Tip: one atomic reader-feedback point, in plain text
Comments: 4, 8, 12

`Comments:` lists the number of every comment that supports the point. When several comments converge on the same
change, write one point and list them all. When one specific comment is worth keeping largely intact, list only its
number. Plain text only: no JSON, bullets, bold, or code block. If no comment clears the bar, return the single line
`No tips`.
```

Keep the sentence that puts the deliverable after the `YC-HANDOFF:` and `YC-CONTRACT:` lines, without the word JSON.
`AIHandoffReturnContract` and its version don't change.

### 2. Tips are found by label

Rewrite the `Tip:` half of `readerFeedbackReturn` as a small parser of its own, in Core:

- **Labels** are `Tip:` and `Comments:` (or `Comment:`), in any case. A list marker (`-`, `*`, `•`, `1.`) before a label
  and `**` around it are allowed and dropped.
- **A tip starts** at a `Tip:` that begins a line, or that directly follows a finished comment list. Nowhere else, so
  "Pro tip: use a lid" inside a tip stays in its text.
- **A tip ends** at its comment list: `Comments:` and whole numbers separated by commas or `and`, with optional brackets,
  escaped or not (`4, 8`, `[4, 8]`, `\[4, 8\]`), and an optional final period. The text between the two labels is the
  tip, with any line breaks in it turned into spaces and nothing else changed. Curly quotes stay.
- **A tip with no comment list** before the next line-starting `Tip:`, or the end, is its own line only, as today. The
  other lines go to `unparsedLines`.
- **A comment list that can't be read** (`Comments: 4-8`): the whole stretch, `Tip:` included, goes to `unparsedLines`,
  never into a tip's text.
- **Provenance** comes from the numbers. Drop repeats, resolve them against `preparedComments` as the JSON path does,
  and ignore a number no comment has. The support count is the number of comments resolved, at least 1. More than one
  is `.consensusDistilled`, otherwise `.singularPreserved`.
- Repeated tip text is still dropped, ignoring case.

**Choosing the route:** if any line starts with a `Tip:` label, use this parser. **Check that before trying JSON:**
`jsonSlice` would otherwise cut `[4, 8]` out of a `Comments: [4, 8]` line, parse it, and report zero tips.

### 3. JSON is still read, and its errors are right

- A payload is JSON-shaped when it starts with `[`, `{`, `\[` or `\{`, after an optional code-fence line. If it doesn't
  parse, the error is `unreadableReaderFeedbackJSON`. **Don't unescape or repair it.**
- Parse the text as it came first. Straighten curly quotes only if that fails, and report the second failure.
- The top level must be a list of objects, or an object with a `tips` list of objects. Anything else is an error, and
  so is a non-empty list from which no tip can be read. An empty list is a valid "nothing worth keeping".
- `unreadableReaderFeedbackJSON`'s message stops asking for strict JSON, because a new prompt no longer returns it: "The
  returned tips aren't valid JSON ([detail]). Copy the prompt again and paste the new reply, or fix that spot and paste
  again."
- `No tips` (any case, optional period) and `[]` both throw a new `AIHandoffIntentImportError.noReaderFeedbackTips`: "The
  chat found no comments worth keeping." Today `[]` gets "needs a deliverable or at least one learning". The hand-off
  stays `awaitingReturn`.

In `stageReaderFeedbackReview` (`AIHandoffIntentImport.swift`), drop the no-token branch's JSON-only check, so a return
that lost its token can also be tip lines. The transport still asks before importing one.

### 4. The transport reads a one-line paste

`pastedReaderFeedbackResults` runs `AIHandoffReturnContract.strippingMarker` before it looks for the token, as
`stageReview` does. It still passes the original `result` to `stageReaderFeedbackReview`, which needs the marker for its
warning.

### 5. The in-app route is loud

`liveValue` throws a new `ReaderFeedbackCurationError.responseUnreadable` when the reply can't be read under the rules in
3. Make `ReaderFeedbackCurationError` a `LocalizedError`, since `responseTruncated` has no text today either:

- `responseUnreadable`: "The curated tips could not be read. Try again."
- `responseTruncated`: "The curated tips ran out of room before they finished. Try again."

Remove `parse`, whose `?? []` is the bug, and move its tests to the throwing parse. An empty list still returns no tips
and no error. **Don't attach a `responseFormat` here:** that's S2.

## Tests

**Fixtures** in `YesChefPackage/Tests/YesChefCoreTests/Fixtures/`. The first is the readable part of Jon's paste, on one
line. The closing `\]` is the architect's, because the screenshot cut off in the fourth tip:

```
\[ { "text": "When substituting dried beans for canned, cook them completely before incorporating them at Step 4. Approximately 1/2 pound of dried beans yields the 3 cups of cooked, drained beans needed to replace two cans.", "kind": "consensusDistilled", "supportCount": 2, "commentNumbers": \[2, 30\] }, { “text”: “When cooking beans from dried, reserve their cooking liquid and use it to replace some or all of the chicken broth for additional flavor and body.”, “kind”: “consensusDistilled”, “supportCount”: 2, “commentNumbers”: 5, 7 }, { “text”: “For a vegetarian version that retains the texture of ground chicken, grate or crumble extra-firm tofu and brown it before proceeding with the recipe.”, “kind”: “singularPreserved”, “supportCount”: 1, “commentNumbers”: 5 } \]
```

The second is the same three tips as labeled lines.

**Core:**

- Jon's paste, with its token and marker, throws `unreadableReaderFeedbackJSON`, never `unparsedReaderFeedbackLines`.
- The labeled fixture gives the same three tips with backing comments `[2, 30]`, `[5, 7]` and `[5]`, and kinds consensus,
  consensus, single. It does so in each of these forms: as written; all on one line with its headers; with
  `\[2, 30\]`; with bullets and bold labels; and with curly quotes inside a tip, which are kept.
- "Pro tip:" inside a tip doesn't split it. A tip wrapped over two lines before its `Comments:` is one tip.
  `Comments: 4-8` lands in `unparsedLines`, and the tips around it still import. A repeated number counts once.
- `No tips` and `[]` throw `noReaderFeedbackTips` and leave the hand-off `awaitingReturn`.
- Valid JSON with curly quotes inside a tip parses and keeps them. Curly quotes as delimiters still parse. `{"feedback": []}`
  is an error.
- The copied prompt contains `Tip:`, `Comments:` and `No tips`, and doesn't contain "JSON" or "commentNumbers". The in-app
  instructions still ask for JSON. This replaces `handoffPromptExplainsThatJSONFollowsTheTransportHeaders`.
- `liveValue`, with a stub reply: unreadable text throws `responseUnreadable`, and `[]` returns no tips.
- The existing `Tip:`-only, corrected-JSON and newer-marker tests keep passing.

**App (`BrowserReaderFeedbackRoutingTests`):** a labeled return pasted on one line, with its token and marker, reaches the
review with no "missing its tag" prompt. An unreadable in-app reply sets `isShowingError`, and the comments stay staged.

## S2 — The provider enforces the in-app format (Blocked)

Attach `responseFormat: .jsonSchema(name: "reader_feedback_tips", …)` to the in-app call and finish it through
`ModelCall.complete(using:decodingResponseFormat:)`, as `LabelProposer` does. The schema's root is an object with a
`tips` array, because OpenAI's strict mode needs an object root. The parser already accepts that shape.

**Blocked on** jon-platform `docs/bugs.md`, **anthropic-forced-tool**. `LLMClientKit` enforces a schema on Anthropic by
forcing a tool call, and Claude Opus 5.5, Sonnet 5.5, Fable 5.1 and Fable 5.2 reject forced tools with a 400. The package default, Opus 4.8,
accepts them, but AI Settings takes any model name. Attaching the schema today could break curation that works. The
architect writes S2's steps when that's fixed.

## Out

- **An MCP tool for tips,** and JSON repair: rejected in the amendment.
- **Recipe JSON-LD returns.** They mostly come back through `stage_recipe` now, and no failure has been reported.
- **The other in-app JSON calls.** They could take the same schema once S2's blocker is gone.

## Verify

`scripts/verify` ([verification.md](../verification.md)).

## Done when

- S1's tests pass. The brief stays live for S2: closeout sets its Status to `Blocked` and the index row to match.
- **Jon's device gate**, on the iPad: in Browser, open an NYT recipe → Load Comments → Capture → Copy Prompt → paste it into
  ChatGPT → copy the reply → paste it back. The tips open for review with no error and no "missing its tag" prompt, and
  a tip with several comments shows them.
