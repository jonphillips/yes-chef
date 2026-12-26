# Effort — Claude moves to Opus 5.6, and Settings shows when a model is out of date

Status: Ready
Summary: The shared Claude default moves from Opus 4.8 to Opus 5.6, after `LLMClientKit` learns what the newer models
need: schemas sent natively instead of through a forced tool, and room for thinking on top of each call's token limit.
AI Settings then lists the provider's models, says when a newer Claude exists, and Curate in Yes Chef gets an enforced
format. No schema change.

Implements: jon-platform [ADR-0004 Amendment 1](../../../../jon-platform/docs/adr/0004-structured-output-seam.md#amendment-1--native-schemas-on-anthropic-room-for-thinking-and-visible-model-defaults-2026-12-25).
Read it first. Takes jon-platform `docs/bugs.md` **anthropic-forced-tool**. Origin: Jon, 2026-12-25: "I have no visibility
on what model is being used and therefore how out of date we are", and "I think default should be opus 5.6". **No
persistent model change.** Runs after `tip-lines-return` S1. Two slices, package PR first (jon-platform
`docs/agent-collaboration.md` § Dispatches whose code lands in jon-platform).

## What the architect checked (2026-12-25, Anthropic's docs; nothing was run against the API)

- `claude-opus-5-6` is the current Opus: $4 in and $20 out per million tokens, against $5 and $25 for Opus 4.8. Every ID
  is a pinned snapshot. No alias means "latest Opus".
- **It rejects forced tools** (`tool_choice` type `tool`) with a 400. That's how `AnthropicWire` sends a schema today.
- **Thinking is always on, and counts toward `max_tokens`.** Our requests leave `thinking` out, which means no thinking on
  Opus 4.8. Several calls allow 256 to 700 tokens in all (Galavant's hours and evaluation extractors, Bright Lights'
  labels, Vinyl Fever's recipe runner), so thinking could use up the reply.
- `output_config.format` is supported by every model we could pick, 4.8 included.
- Every schema the apps send today passes its rules: `additionalProperties` is `false` on each object, and none uses an
  unsupported keyword.
- **Leaving all thinking blocks out of a tool loop isn't an error.** The model loses that reasoning. Galavant's chat does
  this, and it keeps working. See Out.
- Cockpit names its own model (`claude-sonnet-5`), so the new default doesn't reach it. S1's wire change does.

## S1 — `LLMClientKit` (jon-platform PR)

1. **Native schemas.** For `.jsonSchema`, `AnthropicWire.requestData` sends
   `"output_config": {"format": {"type": "json_schema", "schema": <schema>}}` and no `tool_choice`. Delete
   `ToolChoice` and `structuredOutputTool`. Caller tools and web search are still left out of a schema request, as today.
2. **Read the JSON from text.** `response(from:)` and `StreamAggregator.response` drop their schema branches' tool lookup.
   For a schema request, `text` is the **last** `text` block. `thinking` blocks are ignored by type on both paths, and a
   `thinking_delta` never reaches `text`.
3. **Say when the schema wasn't met.** On a schema request, `responseFormatStatus` is `.structured` only when `stop_reason`
   is `end_turn`, otherwise `.fellBack`. That covers `max_tokens`, `refusal` and the new `schema_enforcement_failed`, on
   both `complete` and `completeStreaming`.
4. **Room for thinking.** `ModelRequest.maxTokens` means the reply. `AnthropicWire` sends `maxTokens + 16_000`, from one
   named constant, so no caller changes. Update the doc comment on `maxTokens`. OpenAI's wire is unchanged.
5. **Send effort.** When a request sets `reasoningEffort`, send it as `output_config.effort` (`none` becomes `low`). When it
   doesn't, send nothing, and the model's default applies (`medium` on Opus 5.6). `format` and `effort` share the one
   `output_config` object, which is left out when it would be empty.
6. **The default.** `AnthropicWire.defaultModel` is `claude-opus-5-6`. Remove the model name from the comments in
   `AnthropicWire` and `AnthropicModelClient`, which restate it, and "Ignores `reasoningEffort` for now" from
   `docs/ios/ai-model-access.md`.
7. **A model list.** Add `ProviderModel` (`id`, `displayName`, `createdAt`, `line: String?`, `isDeprecated`, `retiresAt:
   Date?`) and a `ModelCatalogClient` dependency: `models(provider)` reads the key from `apiKeyStore` and calls
   `GET /v1/models`, newest first.
   - **Anthropic:** `limit=1000`. Keep a model only when `capabilities.structured_outputs` and `capabilities.effort.xhigh`
     are supported, because this wire sends both. `isDeprecated` comes from `lifecycle`. Every field but `id` decodes as
     optional.
   - **OpenAI:** the response has only an `id` and a `created` time, so keep IDs that start with `gpt-`, with the ID as the
     name and `line` nil. Check the shape against OpenAI's current docs first.
   - `ProviderModel.newer(than:in:)`, pure: the newest model in the list that isn't deprecated, has the same non-nil `line`
     as the given ID, and has a later `createdAt`. It's nil when the ID isn't in the list. Never read a line out of an ID.
8. Remove **anthropic-forced-tool** from `docs/bugs.md`.

**Tests** (wire fixtures, no network): the schema request body, with and without effort, has no `tool_choice` or `tools`. A
response of `thinking` then `text` returns only the text, streamed and not. Each non-`end_turn` stop reason gives
`.fellBack`. `max_tokens` on the wire is the caller's plus the constant. The catalog decodes both providers' lists and
filters them as above. `newer` ignores other lines, deprecated models and older ones, and returns nil for an unknown ID.

**Verify:** jon-platform `docs/verification.md`: the package's tests, its iOS compile, and `scripts/build` for each app that
uses `LLMClientKit`, since the public API grows.

## S2 — Yes Chef (companion PR, after S1 merges)

1. **AI Settings lists real models.** In "Frontier models", each provider with a stored key loads its list when the screen
   opens. The picker reads **Default ([name])**, then the list by display name, then **Custom model ID**. Choosing one saves
   its ID through `frontierModelPreference`, exactly as a typed ID does now, so an ID already saved still works, and shows
   as its name when it's in the list. With no key, or if the list doesn't load, the picker is today's, and a failed load
   adds the footnote "Couldn't load the model list."
2. **Say when it's old.** Under a provider's picker, for the model in use:
   - `newer` finds one: "Claude Opus 5.7 is newer." with **Use it**, which selects it. Save Preferences still commits it.
   - It's deprecated: "Being retired on [date].", or "Being retired." with no date.
   - Nothing for OpenAI, whose list doesn't say which models replace which.
3. The logic is in `AISettingsModel`, and the view only shows it.
4. **Curate in Yes Chef gets its format enforced.** This is `tip-lines-return` S2. Attach
   `.jsonSchema(name: "reader_feedback_tips", …)` and finish through `complete(using:decodingResponseFormat:)`, as
   `LabelProposer` does. The root is an object with a required `tips` array of objects with `text` (string), `kind` (enum
   of the two provenance values), `supportCount` (integer) and `commentNumbers` (array of integers), all required, with
   `additionalProperties` false. The prompt asks for that object instead of a bare array. `ReaderFeedbackCurationError`
   conforms to `ModelCallResponseFormatFailure`. Archive `tip-lines-return`.

**Tests:** in `YesChefTests`, on `AISettingsModel` with a stub catalog: the list fills the picker, a newer model shows and
**Use it** then Save stores its ID, a deprecated model shows its date, and a failed load leaves the default and custom
choices working. In Core: the curation request carries the schema, and its record says `.structuredHit`.

**Verify:** `scripts/verify`.

## Out

- **An automatic "always latest".** Rejected in the amendment.
- **Sending thinking blocks back in Galavant's chat.** It would let the model keep its reasoning between tool calls, which
  it never had on Opus 4.8. It also needs the system prompt to stay fixed for the whole loop: `runToolLoop` rebuilds it
  each time, and once blocks are sent back a changed prompt is a 400.
- **Schemas for Yes Chef's other JSON calls**, and Cockpit's own model choice.

## Done when

- Both slices' tests pass, and the records are closed out in S2's PR.
- **Jon's device gate**, on the iPad with a Claude key: Settings → AI shows Default (Claude Opus 5.6) and a list of
  models. With Claude chosen, load an NYT recipe's comments and tap Curate in Yes Chef: tips appear. In Galavant, ask
  the chat to add a place: it does, and the reply isn't cut off.
