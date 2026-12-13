# Effort — A chat reads the label vocabulary, stages labels in it, and may send a real photo

Status: Ready
Summary: `get_labels` gives a chat the facets and labels in use; the recipe contract carries `yesChef:labels`, which
`stage_recipe` checks against the vocabulary; Create Recipe shows them as suggestion chips and runs the label proposer
only when a recipe has none. Then an optional `image`, only the published recipe page's own photo. No schema change.

Implements: [ADR-0060 Amendment 6](../../decisions/ADR-0060-chat-access-over-mcp.md#amendment-6--a-chat-reads-the-label-vocabulary-stages-labels-in-it-and-may-send-a-real-photo-2026-11-30),
under jon-platform ADR-0007 Amendment 2. `chat-access-export-refresh`, which changed the same export code, closed on
2026-11-30, so this is Ready.

## Where things are (architect, 2026-12-12, `origin/main` 5f74701)

**Core (`YesChefPackage/Sources/YesChefCore/`)**
- `LabelProposer.swift`: `LabelVocabulary` (line 32) is built from `Facet` and `Category` rows and has no recipe
  counts yet. `SuggestedLabel` (line 48: `existingCategory`, `newChild`, `loose`, `namespace`) and
  `SuggestionSource` (line 164).
- `ChatAccessExport.swift`: the export struct (line 7) and its builder, which ends at line 223. The export is
  fingerprinted since chat-export-on-change (`ChatAccessExportCoding.fingerprint`, called from
  `YesChefApp/ChatAccessExportModel.swift` line 36). The new `labels` key is part of the fingerprint, so a label edit
  writes a fresh export. That's intended.
- `RecipeJSONLDContract.swift`: `marker` (line 10) and the output template (line 69), with `recipeCuisine` and
  `recipeCategory` as free text.
- `WebRecipeCapture/RecipeJSONLDExtractor.swift`: reads `recipeCuisine` (line 169) and `image` (line 171) already.
- `WebRecipeCapture/WebRecipeCaptureClient.swift`: `fetchImageData` (line 60), injected in `YesChefApp.swift` line 38.

**Helper (`YesChefMCP/Sources/YesChefMCPServer/`)**
- `ChatAccessReadTools.swift`: the read tools (`search_recipes` line 135 … `get_meal_plan` line 188). `get_labels`
  joins them.
- `YesChefMCPServer.swift`: `stage_recipe` (line 187). `ChatAccessServerInstructions.swift`: the instructions. The
  512-character head is enforced by jon-platform `MCPServerKit` (`MCPServer.swift` line 16), which logs when the head
  doesn't fit.

**App**
- `CreateRecipeModel.swift`: `proposeLabels(for:)` (line 329) is called unconditionally at line 283. D4 makes that
  call conditional on the extraction carrying no labels.

**Prior art, read only.** Bright Lights built the same check for places in its M7 S2:
`bright-lights/BrightLightsLibrary/Sources/BrightLightsPlaces/BLPlacesLabelCheck.swift` (origin/main a80983e) and its
`get_vocabulary` tool. Match its result's shape (matched, new with the closest existing, unknown facet) so the two
chats read alike. Don't import or extract it: the shape is a `SEAM-LEDGER.md` row ("Facets as rows, loose labels…")
whose trigger hasn't fired.

## S1 — Labels

1. **The vocabulary in the export.** `ChatAccessExport` gains an optional `labels` key built from `LabelVocabulary`
   (Amd 6-D1): facets in order, each with its labels as paths and recipe counts, then loose labels with counts. The
   export's `version` stays 1.
2. **`get_labels`** in `ChatAccessReadTools`, read-only, returning that key. It says plainly when the export has no
   vocabulary yet (an older app wrote it).
3. **The contract.** `RecipeJSONLDContract`'s project source and output instructions gain `yesChef:labels` and its
   rules (Amd 6-D2). The JSON-LD extractor reads it into the extraction, keeping facet, path, or loose label. When it's
   absent, `recipeCuisine` and `recipeCategory` are read as Cuisine and Course labels.
4. **The check in `stage_recipe`** (Amd 6-D3): matched, new with the closest existing label, and a rejected unknown
   facet with the list of facets. The recipe is staged either way, except for an unknown facet, which is an error.
5. **Create Recipe** (Amd 6-D4): labels from the extraction map to `SuggestedLabel`s deterministically. Existing ones
   start accepted, new ones off. `SuggestionSource.chat` is added. `LabelProposer` runs only when there are none.
6. **Instructions.** The 512-character opening names `get_labels` (Amd 2-D6), and the instructions tell the chat to
   call it before staging a recipe.

### Tests

- The parser ignores an unknown key in a v2 recipe (the reason the marker stays v2), and reads `yesChef:labels` in
  all three shapes.
- The export round-trips `labels`, and a v1 export without it still decodes.
- `get_labels` from a fixture export, and from one without the key.
- `stage_recipe`'s report: an exact match, a match ignoring case and accents, a new label with a close existing one,
  a new loose label, and an unknown facet.
- Create Recipe's mapping: existing labels accepted, new ones off, the proposer skipped when labels are present and
  called when they aren't, and `recipeCuisine` used when `yesChef:labels` is absent.
- The 512-character opening test includes `get_labels`.

## S2 — A real photo

1. **The contract** gains `image` with Amd 6-D5's rule, next to `url`.
2. **Create Recipe** fetches it through `fetchImageData`, as web capture's hero is fetched, and shows it with its
   source and **Remove**. Save keeps it as the recipe's photo. A failed fetch is reported in the review, and the recipe
   saves without a photo.

### Tests

- The extractor reads `image` from a staged recipe.
- Create Recipe with a stub `fetchImageData`: a fetched photo is saved, a removed one isn't, and a failure reports and
  still saves.

## Done when

- Both slices as above, in one PR or two (the executor's call). Verification per
  [`verification.md`](../../verification.md), including the generic app build and `YesChefTests`. Then closeout
  (ADR-0005 D16).
- The PR body gives Jon the install order: the app on both devices first (it writes the new export key), then the
  helper. And it reminds him to re-upload the Project source to the ChatGPT Project.
- **Jon's device gate:** in ChatGPT, ask for a recipe from a published page. The chat calls `get_labels`, stages the
  recipe with labels from the vocabulary and the page's photo, and Create Recipe shows existing labels accepted, any
  new one off, and the photo with its source. Then ask for an invented recipe, and check that it arrives with labels
  and no photo.
