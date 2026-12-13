import Dependencies
import Foundation
import Observation
import YesChefCore

/// The Create Recipe destination's model (ADR-0053). It owns the **source material** — an ordered list
/// of what the cook supplied (D5) — and drives the two-tier text→recipe front-end into the shared
/// structured sink held by `editorModel` (D2). Nothing here is canonical until an explicit Save: the
/// session is transient, never persisted, never synced (D4). A failed extraction never destroys the
/// supplied material — the source stays in `sources` and the compose box, and a malformed model
/// response surfaces as a loud error rather than a partial recipe.
@Observable
@MainActor
final class CreateRecipeModel {
  struct ExtractionCandidate: Identifiable, Equatable {
    let id: UUID
    let extraction: RecipeExtraction
  }

  struct IncomingPastedText: Equatable {
    let content: String
    let referral: FindReferral?
    let chatItemLink: ChatItemLink?

    init(content: String, referral: FindReferral? = nil, chatItemLink: ChatItemLink? = nil) {
      self.content = content
      self.referral = referral
      self.chatItemLink = chatItemLink
    }
  }

  struct ChatItemLink: Equatable {
    let url: URL
    let superseded: [URL]
  }

  enum Destination: Equatable {
    case incomingPastedTextOffer(IncomingPastedText)
    case preview
  }

  @ObservationIgnored
  @Dependency(\.date.now) private var now
  @ObservationIgnored
  @Dependency(\.defaultDatabase) private var database
  @ObservationIgnored
  @Dependency(\.uuid) private var uuid
  @ObservationIgnored
  @Dependency(\.labelProposer) private var labelProposer
  @ObservationIgnored
  @Dependency(\.webRecipeCaptureClient) private var captureClient

  /// The structured half. A Create Recipe session opens with this immediately usable, so a cook typing
  /// a recipe from memory just starts typing (ADR-0053 D2 / OQ1).
  let editorModel = RecipeEditorModel(seededDraft: RecipeEditorDraft())

  /// The ordered source list (ADR-0053 D5). V1 records `pastedText` only; the list and the `kind` ship
  /// so images are an addition later, not a rewrite.
  private(set) var sources: [CreateRecipeSourceItem] = []
  var composeText = ""
  var isExtracting = false
  var extractionError: String?
  private(set) var extractionIssues: [RecipeExtractionIssue] = []
  private(set) var extractionCandidates: [ExtractionCandidate] = []
  private(set) var savedExtractionIDs: Set<UUID> = []
  private(set) var mostRecentlySavedRecipeID: Recipe.ID?
  private(set) var selectedExtractionID: UUID?
  private(set) var foundNoRecipe = false
  private(set) var referralProvenance: FindProvenance?
  private(set) var chatItemLink: ChatItemLink?
  private var composeSourceID: CreateRecipeSourceItem.ID?
  private var composeSourceIsLocked = false
  var destination: Destination?

  var isSaving = false
  var errorMessage: String?
  var isShowingError = false

  // Assisted labeling (ADR-0049), proposed pre-save from an extraction and accepted by the cook
  // (ADR-0053 OQ3). Selection stays pure until Save, exactly as capture does.
  private(set) var suggestedLabels: [SuggestedLabel] = []
  var acceptedSuggestedLabelIDs: Set<SuggestedLabel.ID> = []
  private(set) var isSuggestingLabels = false
  private(set) var labelProposalError: String?
  private var labelGeneration = 0
  private(set) var imageSourceURL: URL?
  private(set) var imageFetchError: String?
  private(set) var isFetchingImage = false
  private var imageGeneration = 0
  /// The in-flight photo fetch, held so a test can await it rather than spin.
  @ObservationIgnored private(set) var imageFetchTask: Task<Void, Never>?

  var canExtract: Bool {
    !composeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isExtracting && !isSaving
  }

  /// True when there is nothing for Clear to discard — an empty compose box, no recorded source, and a
  /// title-less draft. Drives whether the Clear affordance is enabled.
  var isEmpty: Bool {
    composeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && sources.isEmpty
      && editorModel.draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && editorModel.draft.ingredientSections.allSatisfy { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
      && editorModel.draft.instructionSections.allSatisfy { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  }

  /// Discards the whole in-progress session and returns to a blank form. The session is in-memory only
  /// (ADR-0053 D4), so this simply resets that memory — nothing persisted is touched.
  func reset() {
    composeText = ""
    sources = []
    isExtracting = false
    extractionError = nil
    extractionIssues = []
    extractionCandidates = []
    savedExtractionIDs = []
    mostRecentlySavedRecipeID = nil
    selectedExtractionID = nil
    foundNoRecipe = false
    referralProvenance = nil
    chatItemLink = nil
    composeSourceID = nil
    composeSourceIsLocked = false
    destination = nil
    editorModel.applyExtractedDraft(RecipeEditorDraft())
    suggestedLabels = []
    acceptedSuggestedLabelIDs = []
    labelProposalError = nil
    isSuggestingLabels = false
    labelGeneration += 1
    imageGeneration += 1
    imageSourceURL = nil
    imageFetchError = nil
    isFetchingImage = false
  }

  /// Save requires a title, matching the plain editor. The structured half is what gets saved, so its
  /// gate is authoritative.
  var isSavingDisabled: Bool {
    isSaving
      || isFetchingImage
      || editorModel.isSavingDisabled
      || (extractionCandidates.count > 1 && selectedExtractionID == nil)
      || selectedExtractionID.map(savedExtractionIDs.contains) == true
  }

  var hasUnsavedCandidates: Bool {
    extractionCandidates.contains { !savedExtractionIDs.contains($0.id) }
  }

  var isSessionComplete: Bool {
    !hasUnsavedCandidates
  }

  var hasLabelActivity: Bool {
    isSuggestingLabels || !suggestedLabels.isEmpty || labelProposalError != nil
  }

  var hasImageActivity: Bool {
    imageSourceURL != nil || imageFetchError != nil || isFetchingImage
  }

  func isSuggestedLabelAccepted(_ suggestion: SuggestedLabel) -> Bool {
    acceptedSuggestedLabelIDs.contains(suggestion.id)
  }

  func suggestedLabelTapped(_ suggestion: SuggestedLabel) {
    if acceptedSuggestedLabelIDs.contains(suggestion.id) {
      acceptedSuggestedLabelIDs.remove(suggestion.id)
    } else {
      acceptedSuggestedLabelIDs.insert(suggestion.id)
    }
  }

  /// Records text entered into the compose field as typed source material. The value stays in the transient
  /// source list even if extraction fails. Before an extraction attempt, edits update that item rather than
  /// creating a row per keystroke; after an attempt, it is frozen so later corrections cannot rewrite the
  /// material that produced the reviewed draft (ADR-0053 D4/D5).
  func composeTextChanged() {
    guard !composeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

    if let composeSourceID,
      let index = sources.firstIndex(where: { $0.id == composeSourceID }) {
      if sources[index].content == composeText {
        return
      }
      if !composeSourceIsLocked {
        sources[index].content = composeText
        return
      }
    }

    let source = CreateRecipeSourceItem(id: uuid(), kind: .typedText, content: composeText)
    sources.append(source)
    composeSourceID = source.id
    composeSourceIsLocked = false
  }

  /// Accepts user-initiated clipboard text as its own pasted source item. Editing it remains possible in the
  /// compose field, but the source list preserves that it arrived through the paste path.
  func pastedTextReceived(_ strings: [String]) {
    pastedTextReceived(strings, chatItemLink: nil)
  }

  func pastedTextReceived(_ strings: [String], chatItemLink: ChatItemLink?) {
    guard let text = strings.first, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    let source = CreateRecipeSourceItem(id: uuid(), kind: .pastedText, content: text)
    sources.append(source)
    composeSourceID = source.id
    composeSourceIsLocked = false
    composeText = text
    self.chatItemLink = chatItemLink
  }

  /// Holds an App Intent payload until the cook decides whether to make it the next pasted source. This
  /// deliberately does not call `pastedTextReceived(_:)`: that method replaces the compose box, which is
  /// unsafe while another transient Create Recipe session is in progress (ADR-0053 Amd2-D4).
  func offerIncomingPastedText(_ text: String) {
    offerIncomingPastedText(text, referral: nil)
  }

  func offerIncomingPastedText(_ text: String, referral: FindReferral?, chatItemLink: ChatItemLink? = nil) {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    destination = .incomingPastedTextOffer(IncomingPastedText(content: text, referral: referral, chatItemLink: chatItemLink))
  }

  func acceptIncomingPastedText(_ text: String) {
    let referral: FindReferral?
    let incomingChatItemLink: ChatItemLink?
    if case let .incomingPastedTextOffer(incoming)? = destination {
      referral = incoming.referral
      incomingChatItemLink = incoming.chatItemLink
    } else {
      referral = nil
      incomingChatItemLink = nil
    }
    destination = nil
    beginReferral(referral)
    pastedTextReceived([text], chatItemLink: incomingChatItemLink)
  }

  func discardIncomingPastedText() {
    destination = nil
  }

  func clearChatItemLink() {
    chatItemLink = nil
  }

  func beginReferral(_ referral: FindReferral?) {
    referralProvenance = referral?.provenance
  }

  func selectExtraction(id: UUID) {
    guard !savedExtractionIDs.contains(id) else { return }
    guard let candidate = extractionCandidates.first(where: { $0.id == id }) else { return }
    selectedExtractionID = id
    applyExtraction(candidate.extraction)
  }

  /// Runs the two-tier front-end over the compose box (ADR-0051 D4): deterministic schema.org first,
  /// the faithful LLM engine otherwise. On success the structured half is (re)seeded and the source is
  /// recorded; on failure the material is preserved and the error is shown.
  func extractButtonTapped() async {
    let text = composeText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, !isExtracting else { return }
    composeTextChanged()
    composeSourceIsLocked = true
    isExtracting = true
    extractionError = nil
    foundNoRecipe = false
    extractionCandidates = []
    savedExtractionIDs = []
    selectedExtractionID = nil
    defer { isExtracting = false }

    do {
      let extractions = try await CreateRecipeExtraction.extractMany(text: text)
      extractionCandidates = extractions.map { ExtractionCandidate(id: uuid(), extraction: $0) }
      if extractions.isEmpty {
        foundNoRecipe = true
        suggestedLabels = []
        acceptedSuggestedLabelIDs = []
        labelProposalError = nil
        isSuggestingLabels = false
      } else if let candidate = extractionCandidates.first, extractionCandidates.count == 1 {
        selectedExtractionID = candidate.id
        applyExtraction(candidate.extraction)
      }
    } catch {
      extractionError = RecipeChatErrorText.describe(error)
    }
  }

  private func applyExtraction(_ extraction: RecipeExtraction) {
    let makeUUID = uuid
    let extractedDraft = extraction.editorDraft(uuid: { makeUUID() })
    editorModel.applyExtractedDraft(extractedDraft)
    extractionIssues = RecipeExtractionIssueDetector.issues(in: extraction)
    proposeLabels(for: extraction)
    fetchImage(for: extraction)
  }

  func removeFetchedImage() {
    imageGeneration += 1
    imageSourceURL = nil
    imageFetchError = nil
    isFetchingImage = false
    editorModel.heroPhotoRemoved()
  }

  /// Fetches the staged page photo off the extraction path, as `proposeLabels` runs: Extract and Save
  /// never wait on an image host. `isFetchingImage` holds Save until the photo lands or fails.
  private func fetchImage(for extraction: RecipeExtraction) {
    imageGeneration += 1
    let generation = imageGeneration
    imageSourceURL = nil
    imageFetchError = nil
    isFetchingImage = false
    guard let rawURL = extraction.imageURL,
      let url = URL(string: rawURL),
      let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
      url.host != nil
    else { return }

    imageSourceURL = url
    isFetchingImage = true
    imageFetchTask = Task { [weak self] in
      guard let self else { return }
      do {
        let data = try await captureClient.fetchImageData(url)
        guard imageGeneration == generation else { return }
        await editorModel.heroPhotoSelected(
          sourceData: data,
          sourcePath: url.absoluteString,
          source: .extracted
        )
        guard imageGeneration == generation else {
          if editorModel.pendingHeroPhoto?.originalSourcePath == url.absoluteString {
            editorModel.heroPhotoRemoved()
          }
          return
        }
      } catch is CancellationError {
      } catch {
        guard imageGeneration == generation else { return }
        imageFetchError = RecipeChatErrorText.describe(error)
      }
      if imageGeneration == generation {
        isFetchingImage = false
      }
    }
  }

  /// Commits the reviewed draft (`save(draft:)` — the app-authored identity class, ADR-0051 Amd 1) and
  /// applies the labels the cook accepted, both in one write so a save is all-or-nothing.
  func saveButtonTapped() async -> Recipe.ID? {
    guard !isSavingDisabled else { return nil }
    isSaving = true
    defer { isSaving = false }

    let draft = editorModel.draft
    let accepted = acceptedLabelSuggestions
    let saveDate = now
    let makeUUID = uuid

    do {
      let recipeID = try await database.write { db in
        let recipeID = try RecipeRepository.save(draft: draft, in: db, now: saveDate, uuid: { makeUUID() })
        try RecipeRepository.reconcileSuggestedLabels(
          accepted,
          recipeID: recipeID,
          in: db,
          now: saveDate,
          uuid: { makeUUID() }
        )
        return recipeID
      }
      if let selectedExtractionID {
        savedExtractionIDs.insert(selectedExtractionID)
        if let nextCandidate = extractionCandidates.first(where: { !savedExtractionIDs.contains($0.id) }) {
          selectExtraction(id: nextCandidate.id)
        }
      }
      mostRecentlySavedRecipeID = recipeID
      return recipeID
    } catch {
      errorMessage = String(describing: error)
      isShowingError = true
      return nil
    }
  }

  private var acceptedLabelSuggestions: [SuggestedLabel] {
    suggestedLabels.filter { acceptedSuggestedLabelIDs.contains($0.id) }
  }

  private func proposeLabels(for extraction: RecipeExtraction) {
    suggestedLabels = []
    acceptedSuggestedLabelIDs = []
    labelProposalError = nil
    isSuggestingLabels = true
    labelGeneration += 1
    let generation = labelGeneration
    let proposalRecipe = LabelProposalRecipe(
      title: extraction.title?.nonEmptyValue ?? "Untitled Recipe",
      summary: extraction.summary,
      publisherName: extraction.publisherName,
      ingredientLines: extraction.ingredientSections.flatMap(\.lines)
    )

    Task { [weak self] in
      guard let self else { return }
      do {
        let vocabulary = try await database.read { db in
          LabelVocabulary(
            facets: try Facet.fetchAll(db),
            categories: try Category.fetchAll(db)
          )
        }
        var chatLabels = extraction.labels
        if chatLabels == nil {
          var standardLabels: [RecipeExtraction.Label] = []
          if let cuisine = extraction.cuisine,
            let facet = vocabulary.facets.first(where: { $0.name.compare("Cuisine", options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
            standardLabels.append(.facet(name: facet.name, path: [cuisine]))
          }
          if let course = extraction.course,
            let facet = vocabulary.facets.first(where: { $0.name.compare("Course", options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
            standardLabels.append(.facet(name: facet.name, path: [course]))
          }
          chatLabels = standardLabels
        }

        let proposal: LabelProposal
        if let chatLabels, !chatLabels.isEmpty {
          proposal = LabelProposer.mapChatLabels(chatLabels, vocabulary: vocabulary)
        } else {
          proposal = try await labelProposer(recipe: proposalRecipe, vocabulary: vocabulary)
        }
        guard labelGeneration == generation else { return }
        suggestedLabels = proposal.accepted
        acceptedSuggestedLabelIDs = Set(proposal.accepted.compactMap { suggestion in
          if proposal.sources[suggestion.id] == .chat, case .existingCategory = suggestion { return suggestion.id }
          return nil
        })
        if !proposal.rejected.isEmpty {
          labelProposalError = proposal.rejected.map { "\($0.raw): \($0.reason)" }.joined(separator: "; ")
        }
      } catch is CancellationError {
      } catch {
        guard labelGeneration == generation else { return }
        labelProposalError = RecipeChatErrorText.describe(error)
      }
      if labelGeneration == generation {
        isSuggestingLabels = false
      }
    }
  }
}

private extension String {
  var nonEmptyValue: String? {
    let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }
}
