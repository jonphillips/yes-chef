import LLMHandoffUI
import Dependencies
import Observation
import SwiftUI
import UIKit
import YesChefCore

@Observable
@MainActor
final class HandoffInAppTransport {
  @ObservationIgnored @Dependency(\.date.now) private var now
  @ObservationIgnored @Dependency(\.defaultDatabase) private var database
  @ObservationIgnored @Dependency(\.handoffReviewCoordinator) private var handoffReviewCoordinator
  @ObservationIgnored @Dependency(\.uuid) private var uuid

  var errorMessage: String?
  var errorTitle = "Could Not Process Handoff"
  var isShowingError = false
  var unmatchedResult: String?
  var unmatchedSource: HandoffExportSource?
  var workbenchPicker: WorkbenchHandoffPickerState?
  private var unmatchedHandoff: AIHandoff?
  private var unmatchedMessageText: String?
  var isShowingUnmatchedConfirmation = false
  @ObservationIgnored private var readerFeedbackReceive: ((AIHandoffReaderFeedbackResult) -> Void)?

  var unmatchedMessage: String {
    if case .readerFeedback? = unmatchedSource {
      return "This Reader Feedback response is missing its tag or does not match this capture. Import it anyway? Backing-comment numbering assumes it was curated against these comments."
    }
    if let unmatchedMessageText {
      return unmatchedMessageText
    }
    return "This pasted result has no handoff token, or its token has no stored handoff row, so it cannot be matched to this \(unmatchedSource?.unmatchedSubject ?? "item"). Review it against this item anyway — check it carefully before committing."
  }

  /// Optional: surfaces a confirmation toast when a prompt lands on the pasteboard, since a
  /// silent copy gives the cook no signal that anything happened. Settable so surfaces without a
  /// custom `init` (which cannot seed one `@State` from another) can assign it on appear.
  @ObservationIgnored var toastCenter: AppToastCenter?

  init(toastCenter: AppToastCenter? = nil) {
    self.toastCenter = toastCenter
  }

  func copyPrompt(for source: HandoffExportSource) async {
    if case let .workbench(workbenchID, task, candidateIDs) = source, candidateIDs == nil {
      do {
        guard let context = try await database.read({ db in
          try WorkbenchChatContextRequest(workbenchID: workbenchID).fetch(db)
        }) else { throw WorkbenchHandoffPickerError.sourceNotFound }
        if context.candidates.count > 1 {
          workbenchPicker = WorkbenchHandoffPickerState(
            source: .workbench(workbenchID, task: task),
            context: context,
            selectedCandidateIDs: Set(context.candidates.map(\.id))
          )
          return
        }
      } catch {
        present(error)
        return
      }
    }
    await exportPrompt(for: source)
  }

  func copySelectedWorkbenchPrompt(_ source: HandoffExportSource, candidateIDs: [WorkbenchCandidate.ID]) async {
    workbenchPicker = nil
    await exportPrompt(for: source.withCandidateIDs(candidateIDs))
  }

  func dismissWorkbenchPicker() {
    workbenchPicker = nil
  }

  private func exportPrompt(for source: HandoffExportSource) async {
    do {
      let handoff = try await HandoffAppOperations.export(
        source: source,
        mode: .discuss,
        in: database,
        now: now,
        handoffID: uuid()
      )
      UIPasteboard.general.string = handoff.prompt
      toastCenter?.postSuccess("Prompt copied.")
    } catch {
      present(error)
    }
  }

  /// Project-aware Recipe capture returns raw JSON-LD through Create Recipe, not the one-shot routed
  /// handoff importer. No database row or generic product envelope is needed for that independent path.
  func copyRecipeCaptureRequest() {
    UIPasteboard.general.string = RecipeJSONLDContract.captureRequest()
    toastCenter?.postSuccess("Recipe capture request copied.")
  }

  func stageReview(for result: String, source: HandoffExportSource) async {
    do {
      let contract = try AIHandoffReturnContract.strippingMarker(from: result)
      guard let routedText = AIHandoffToken.stripping(from: contract.text) else {
        presentUnmatched(result: result, source: source)
        return
      }
      guard let handoff = try await database.read({ db in
        try AIHandoffRepository.handoff(id: routedText.handoffID, in: db)
      }) else {
        presentUnmatched(result: result, source: source)
        return
      }
      guard source.matches(handoff) else {
        presentUnmatched(
          result: result,
          source: source,
          storedHandoff: handoff,
          message: await crossItemMessage(for: source, storedHandoff: handoff)
        )
        return
      }
      let staged = try await HandoffAppOperations.stageReview(
        handoffID: handoff.id,
        result: result,
        in: database,
        now: now,
        allowRestage: true
      )
      await handoffReviewCoordinator.presentStaged(.init(
        review: source.applyingScope(to: staged.review, resolvedHandoff: handoff), warning: staged.warning
      ), toastCenter: toastCenter)
      if case .recipeNew = staged.review {
        toastCenter?.postSuccess("New recipe sent to Create Recipe.")
        return
      }
      if let message = await scopeRedirectMessage(for: source, handoff: handoff) {
        toastCenter?.postSuccess(message)
      }
    } catch {
      present(error)
    }
  }

  func pastedResultsReceived(_ results: [String], source: HandoffExportSource) async {
    guard let result = results.first, !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      errorMessage = "No handoff result was pasted."
      isShowingError = true
      return
    }
    await stageReview(for: result, source: source)
  }

  func pastedReaderFeedbackResults(
    _ results: [String],
    source: HandoffExportSource,
    receive: @escaping (AIHandoffReaderFeedbackResult) -> Void
  ) async {
    guard let result = results.first, !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      errorMessage = "No handoff result was pasted."
      isShowingError = true
      return
    }

    do {
      guard let routedText = AIHandoffToken.stripping(from: result),
        let handoff = try await database.read({ db in
          try AIHandoffRepository.handoff(id: routedText.handoffID, in: db)
        }), source.matches(handoff)
      else {
        presentUnmatched(result: result, source: source, readerFeedbackReceive: receive)
        return
      }
      let importDate = now
      guard case let .readerFeedback(context) = source else {
        presentUnmatched(result: result, source: source, readerFeedbackReceive: receive)
        return
      }
      let staged = try await database.write { db in
        try AIHandoffIntentImport.stageReaderFeedbackReview(
          handoffID: handoff.id,
          result: result,
          captureID: context.captureID,
          comments: context.comments,
          in: db,
          now: importDate
        )
      }
      receive(staged)
    } catch {
      present(error)
    }
  }

  func reviewUnmatchedResult() async {
    guard let unmatchedResult, let unmatchedSource else { return }
    let readerFeedbackReceive = readerFeedbackReceive
    let storedHandoff = unmatchedHandoff
    dismissUnmatchedConfirmation()

    do {
      switch unmatchedSource {
      case .readerFeedback:
        guard let readerFeedbackReceive else {
          throw AIHandoffIntentImportError.wrongTask
        }
        let staged = try await HandoffAppOperations.stageReaderFeedbackReviewForKnownSource(
          source: unmatchedSource,
          result: unmatchedResult,
          in: database,
          now: now,
          handoffID: uuid()
        )
        readerFeedbackReceive(staged)
      default:
        let staged: AIHandoffReviewResult
        var pendingHandoff: AIHandoff?
        if let storedHandoff {
          staged = try await HandoffAppOperations.stageReview(
            handoffID: storedHandoff.id,
            result: unmatchedResult,
            in: database,
            now: now,
            allowRestage: true
          )
        } else {
          let unmatched = try await HandoffAppOperations.stageUnmatchedReviewForKnownSource(
            source: unmatchedSource,
            result: unmatchedResult,
            in: database,
            now: now,
            handoffID: uuid()
          )
          staged = unmatched.result
          pendingHandoff = unmatched.handoff
        }
        await handoffReviewCoordinator.presentStaged(
          .init(review: unmatchedSource.applyingScope(to: staged.review, resolvedHandoff: storedHandoff),
                warning: staged.warning), pendingHandoff: pendingHandoff, toastCenter: toastCenter
        )
        if case .recipeNew = staged.review {
          toastCenter?.postSuccess("New recipe sent to Create Recipe.")
        }
      }
    } catch {
      present(error)
    }
  }

  func dismissUnmatchedConfirmation() {
    unmatchedResult = nil
    unmatchedSource = nil
    unmatchedHandoff = nil
    unmatchedMessageText = nil
    readerFeedbackReceive = nil
    isShowingUnmatchedConfirmation = false
  }

  private func present(_ error: Error) {
    errorTitle = "Could Not Process Handoff"
    errorMessage = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    isShowingError = true
  }

  private func presentUnmatched(
    result: String,
    source: HandoffExportSource,
    storedHandoff: AIHandoff? = nil,
    message: String? = nil,
    readerFeedbackReceive: ((AIHandoffReaderFeedbackResult) -> Void)? = nil
  ) {
    unmatchedResult = result
    unmatchedSource = source
    unmatchedHandoff = storedHandoff
    unmatchedMessageText = message
    self.readerFeedbackReceive = readerFeedbackReceive
    isShowingUnmatchedConfirmation = true
  }

  private func scopeRedirectMessage(for source: HandoffExportSource, handoff: AIHandoff) async -> String? {
    guard !source.matchesScope(handoff) else { return nil }
    let variationName: String?
    if let variationID = handoff.variationID {
      variationName = try? await database.read { db in
        try RecipeVariation.find(variationID).fetchOne(db)?.name
      }
    } else {
      variationName = nil
    }
    if let variationName {
      return "Reviewing against the \"\(variationName)\" variation."
    }
    if let dayOffset = handoff.dayOffset {
      return "Reviewing against menu day \(dayOffset + 1)."
    }
    return "Reviewing \(handoff.taskType.title)."
  }

  private func crossItemMessage(
    for source: HandoffExportSource,
    storedHandoff: AIHandoff
  ) async -> String {
    let doorMetadata = source.metadata(handoffID: storedHandoff.id)
    let storedName = await itemName(sourceType: storedHandoff.sourceType, sourceID: storedHandoff.sourceID)
      ?? storedHandoff.sourceType.handoffSubject
    let doorName = await itemName(sourceType: doorMetadata.sourceType, sourceID: doorMetadata.sourceID)
      ?? source.unmatchedSubject
    return "This result belongs to \"\(storedName)\" (\(storedHandoff.sourceType.handoffSubject)), but it was pasted into \"\(doorName)\" (\(source.unmatchedSubject)). Review it anyway — check it carefully before committing."
  }

  private func itemName(sourceType: AIHandoffSourceType, sourceID: UUID) async -> String? {
    try? await database.read { db in
      switch sourceType {
      case .capture:
        nil
      case .recipe:
        try Recipe.find(sourceID).fetchOne(db)?.title
      case .menu:
        try Menu.find(sourceID).fetchOne(db)?.title
      case .calendarRange: nil
      case .mealPlan:
        try MealPlanItem.find(sourceID).fetchOne(db)?.title
      case .workbench:
        try Workbench.find(sourceID).fetchOne(db)?.title
      }
    }
  }
}

private enum WorkbenchHandoffPickerError: LocalizedError {
  case sourceNotFound

  var errorDescription: String? { "Yes Chef could not find that workbench." }
}

private extension AIHandoffSourceType {
  var handoffSubject: String {
    switch self {
    case .capture: "capture"
    case .recipe: "recipe"
    case .menu: "menu"
    case .calendarRange: "calendar days"
    case .mealPlan: "meal-plan day"
    case .workbench: "workbench"
    }
  }
}

/// The paired Copy/Paste door for a hand-off surface.
///
/// - Important: **Only safe in ordinary view content.** This uses `PasteButton`, which does not
///   render inside a `Menu` or a `ToolbarItemGroup(placement: .secondaryAction)` (which collapses
///   into the overflow menu) — the copy button survives and the paste control silently disappears,
///   leaving the surface unable to take a return. In a menu, use plain buttons that read
///   `UIPasteboard.general.string` directly, as the recipe toolbar does. ADR-0042 S4 records
///   why the recipe toolbar uses that approach.
struct HandoffCopyPasteControls: View {
  let source: HandoffExportSource
  let transport: HandoffInAppTransport
  var copyLabel = "Copy Prompt"

  var body: some View {
    HStack(spacing: 8) {
      Button {
        Task {
          await transport.copyPrompt(for: source)
        }
      } label: {
        Label(copyLabel, systemImage: HandoffSymbol.handOff)
      }

      PasteButton(payloadType: String.self) { results in
        Task {
          await transport.pastedResultsReceived(results, source: source)
        }
      }
      .accessibilityLabel("Paste \(copyLabel) Result")
    }
  }
}

struct HandoffMenuActions: View {
  let handoffSource: HandoffExportSource
  let complementHandoffSource: HandoffExportSource
  let transport: HandoffInAppTransport
  var prepLabel = "Hand off · Prep"
  var pastePrepLabel = "Paste · Prep"
  var complementLabel = "Hand off · Complement"
  var pasteComplementLabel = "Paste · Complement"

  var body: some View {
    Button {
      Task { await transport.copyPrompt(for: handoffSource) }
    } label: {
      Label(prepLabel, systemImage: HandoffSymbol.handOff)
    }
    Button {
      Task {
        await transport.pastedResultsReceived(
          [UIPasteboard.general.string ?? ""],
          source: handoffSource
        )
      }
    } label: {
      Label(pastePrepLabel, systemImage: HandoffSymbol.paste)
    }
    Button {
      Task { await transport.copyPrompt(for: complementHandoffSource) }
    } label: {
      Label(complementLabel, systemImage: HandoffSymbol.handOff)
    }
    Button {
      Task {
        await transport.pastedResultsReceived(
          [UIPasteboard.general.string ?? ""],
          source: complementHandoffSource
        )
      }
    } label: {
      Label(pasteComplementLabel, systemImage: HandoffSymbol.paste)
    }
  }
}

/// Reader feedback has no recipe row until the capture draft is saved. Its
/// return therefore goes straight back to that draft's existing per-tip review,
/// rather than into the global hand-off review coordinator.
struct ReaderFeedbackHandoffControls: View {
  let source: HandoffExportSource
  let transport: HandoffInAppTransport
  let receive: (AIHandoffReaderFeedbackResult) -> Void

  var body: some View {
    HStack(spacing: 8) {
      Button {
        Task { await transport.copyPrompt(for: source) }
      } label: {
        Label("Copy Curation Prompt", systemImage: HandoffSymbol.handOff)
      }

      Button {
        let results = UIPasteboard.general.string.map { [$0] } ?? []
        Task {
          await transport.pastedReaderFeedbackResults(
            results,
            source: source,
            receive: receive
          )
        }
      } label: {
        Label("Paste Curated Comments", systemImage: HandoffSymbol.paste)
      }
    }
  }
}

private struct HandoffTransportAlert: ViewModifier {
  let transport: HandoffInAppTransport

  func body(content: Content) -> some View {
    @Bindable var transport = transport

    content.sheet(item: $transport.workbenchPicker) { picker in
      NavigationStack {
        WorkbenchHandoffCandidatePicker(picker: picker, transport: transport)
      }
    }
    .alert(transport.errorTitle, isPresented: $transport.isShowingError) {
      Button("OK") {}
    } message: {
      Text(transport.errorMessage ?? "Something went wrong.")
    }
    .alert("Unmatched Handoff", isPresented: $transport.isShowingUnmatchedConfirmation) {
      Button("Review Anyway") {
        Task {
          await transport.reviewUnmatchedResult()
        }
      }
      Button("Cancel", role: .cancel) {
        transport.dismissUnmatchedConfirmation()
      }
    } message: {
      Text(transport.unmatchedMessage)
    }
  }
}

struct WorkbenchHandoffPickerState: Identifiable {
  let id = UUID()
  let source: HandoffExportSource
  let context: WorkbenchChatContext
  let selectedCandidateIDs: Set<WorkbenchCandidate.ID>
}

@Observable
@MainActor
final class WorkbenchHandoffCandidatePickerModel {
  let state: WorkbenchHandoffPickerState
  var selectedCandidateIDs: Set<WorkbenchCandidate.ID>

  init(state: WorkbenchHandoffPickerState) {
    self.state = state
    selectedCandidateIDs = state.selectedCandidateIDs
  }

  var orderedSelection: [WorkbenchCandidate.ID] {
    WorkbenchChatContext.candidatesInWorkbenchOrder(state.context.candidates)
      .filter { selectedCandidateIDs.contains($0.id) }
      .map(\.id)
  }

  var isCopyDisabled: Bool { selectedCandidateIDs.isEmpty }

  var serialization: WorkbenchChatSerializedContext {
    state.context.serializationResult(for: .frontierPreferred, candidateIDs: orderedSelection)
  }

  func fitDescription(using serialization: WorkbenchChatSerializedContext) -> String {
    let budgetOmissions = serialization.omittedCandidateIDs.filter { selectedCandidateIDs.contains($0) }
    guard !budgetOmissions.isEmpty else { return "All \(selectedCandidateIDs.count) fit" }
    let names = WorkbenchChatContext.candidatesInWorkbenchOrder(state.context.candidates)
      .filter { budgetOmissions.contains($0.id) }
      .map { $0.title.isEmpty ? "(untitled)" : $0.title }
    return "Too much to send: \(names.joined(separator: ", ")) would be left out"
  }
}

private struct WorkbenchHandoffCandidatePicker: View {
  @State private var model: WorkbenchHandoffCandidatePickerModel
  let transport: HandoffInAppTransport

  init(picker: WorkbenchHandoffPickerState, transport: HandoffInAppTransport) {
    _model = State(wrappedValue: WorkbenchHandoffCandidatePickerModel(state: picker))
    self.transport = transport
  }

  var body: some View {
    @Bindable var model = model
    let serialization = model.serialization
    List {
      Section {
        ForEach(WorkbenchChatContext.candidatesInWorkbenchOrder(model.state.context.candidates), id: \.id) { candidate in
          Toggle(candidate.title.isEmpty ? "(untitled)" : candidate.title, isOn: Binding(
            get: { model.selectedCandidateIDs.contains(candidate.id) },
            set: { isSelected in
              if isSelected { model.selectedCandidateIDs.insert(candidate.id) }
              else { model.selectedCandidateIDs.remove(candidate.id) }
            }
          ))
        }
      } footer: {
        VStack(alignment: .leading, spacing: 6) {
          Text(model.fitDescription(using: serialization))
          Text("\(serialization.includedReferenceIDs.count) references included · \(serialization.omittedReferenceIDs.count) left out · \(serialization.deduplicatedReferenceIDs.count) matched candidates")
        }
      }
    }
    .navigationTitle("Choose Candidates")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Cancel") { transport.dismissWorkbenchPicker() }
      }
      ToolbarItem(placement: .confirmationAction) {
        Button("Copy Prompt") {
          Task {
            await transport.copySelectedWorkbenchPrompt(model.state.source, candidateIDs: model.orderedSelection)
          }
        }
        .disabled(model.isCopyDisabled)
      }
    }
  }
}

extension View {
  func handoffTransportAlert(_ transport: HandoffInAppTransport) -> some View {
    modifier(HandoffTransportAlert(transport: transport))
  }
}
