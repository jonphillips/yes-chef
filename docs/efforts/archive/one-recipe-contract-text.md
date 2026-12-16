# Effort — Hand-offs carry the Recipe contract's own words, not a second wording of them

Status: Dispatched
Summary: The five hand-off prompts that can return a recipe embed `RecipeJSONLDContract.outputInstructions`, a
separately worded copy of the Recipe JSON-LD contract the Project already holds, with no test keeping them in step.
Split the contract's rules out of `projectSource` and embed those exact rules in the prompts instead, so there's one
text. The Project files don't change, so nothing is re-uploaded. No schema, sync, or UI change.

Implements: [ADR-0042 Amendment 7](../../decisions/ADR-0042-workbench-handoff-and-the-return-block.md#amendment-7--a-hand-off-carries-the-recipe-contracts-own-text-2026-12-15).

## Why

Jon asked (2026-12-15) whether the ChatGPT Project settings and the hand-off prompts repeat each other. The
hand-off return contract doesn't: `AIHandoffReturnContract.projectInstructions` stays out of every prompt by design.
The Recipe contract does. ADR-0042 Amd3-D2 keeps hand-offs self-contained, so they work outside the Project. That's
needed: with the plugin on, a hand-off pasted into any chat returns through `stage_handoff_return`, and ChatGPT
doesn't show the model the server instructions (ADR-0060 Amd 5-D6), so the prompt is that chat's only copy of the
rules. But the prompts embed `outputInstructions`, which says the same things as `projectSource` in different
words. Inside the Project the model reads both versions, and they've already drifted (`projectSource` explains why
`yesChef:ingredientSections` repeats the lines, forbids `commentary` and `application metadata`, and so on).
`ChatAccessInboxTests` pins `projectSource` to `docs/chatgpt/RECIPE-CONTRACT.md` and to the server instructions.
Nothing pins `outputInstructions`.

## The work

All in `YesChefPackage/Sources/YesChefCore/`.

1. **Split the contract's rules out of the Project source.** In `RecipeJSONLDContract.swift`, add
   `static let rules`: the text of `projectSource` after its heading and marker lines, from "Emit exactly one
   valid schema.org `Recipe` JSON-LD object" through "Do not include IDs, prices, rationale, commentary, or
   other application metadata." Rebuild `projectSource` as the heading line, the marker line, a blank line, then
   `rules`. `projectSource` must come out byte-for-byte as it is now: the existing test against
   `docs/chatgpt/RECIPE-CONTRACT.md` proves it. Don't change a word of the contract.
2. **Embed `rules` where `outputInstructions` was, and delete `outputInstructions`.** There are five uses:
   `WorkbenchChatContext.swift` (the compare, experiments, and draft hand-off prompts) and `AIHandoffContext.swift`
   (the recipe hand-off and the adjust-recipe hand-off). The text around each stays as it is. It already says
   where the object goes and what follows it (the `YC-NEW-RECIPE:` label, the rationale block), and `rules`'
   "Do not … emit any text outside the JSON object" reads the same way `outputInstructions`' "and nothing else" did.
3. **Leave the rest alone.** These stay as they are, and say so in the PR if a test or reviewer suggests otherwise:
   - `ChatAccessServerInstructions` keeps both full texts. A client that shows the model the server instructions
     has no Project, so that's its only copy.
   - The reader-feedback prompt's straight-quotes and no-learnings lines. The configured-model call uses the same
     text, and it has no Project.
   - The experiments prompt's "do not return learnings". It's one sentence and it's the task's own rule.
   - `captureRequest` stays thin (ADR-0042 Amd3-D2).

## Tests

In `CreateRecipeExtractionTests` or `ChatAccessInboxTests`, wherever the contract tests sit:
- `projectSource` ends with `rules`, and starts with the heading and `marker`;
- each of the five prompts contains `RecipeJSONLDContract.rules` verbatim. Build each from the smallest fixture the
  existing prompt tests use.

Update any existing test that matched `outputInstructions`' wording.

## Verify

`scripts/check-drift.sh` (`docs/verification.md`). The change is package-only, so there's no app build or app test
target run. No device gate: the Project's own text is unchanged, and hand-offs now carry the wording the Project
already uses.

## Done when

- `outputInstructions` is gone, the five prompts embed `rules`, and `projectSource` and `RECIPE-CONTRACT.md` are
  unchanged;
- the tests above pass;
- closeout (ADR-0005 D16).
