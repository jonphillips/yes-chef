import AppIntents
import Dependencies
import Foundation
import SQLiteData
import YesChefCore

enum HandoffPromptMode: String, AppEnum {
  case discuss
  case immediate

  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Handoff Mode"
  static let caseDisplayRepresentations: [HandoffPromptMode: DisplayRepresentation] = [
    .discuss: "Discuss",
    .immediate: "Immediate",
  ]

  var promptMode: AIHandoffToken.PromptMode {
    switch self {
    case .discuss: .discuss
    case .immediate: .immediate
    }
  }
}

struct ExportHandoffContext: AppIntent {
  static let title: LocalizedStringResource = "Export Handoff Context"
  static let description = IntentDescription("Export a Yes Chef context for an external assistant.")
  static var allowedExecutionTargets: IntentExecutionTargets { .main }

  @Parameter(title: "Source", requestValueDialog: "What should Yes Chef hand off?")
  var source: HandoffSource

  // Defaults to `.immediate` because the Shortcuts surface exists for the headless
  // `Ask ChatGPT` chain; a discuss prompt sent headlessly comes back as prose the parser
  // cannot use. The in-app Copy Prompt button remains the discuss path.
  @Parameter(title: "Mode", default: .immediate)
  var mode: HandoffPromptMode

  init() {}

  init(source: HandoffSource, mode: HandoffPromptMode = .immediate) {
    self.source = source
    self.mode = mode
  }

  static var parameterSummary: some ParameterSummary {
    Summary("Export \(\.$mode) handoff context for \(\.$source)")
  }

  func perform() async throws -> some ReturnsValue<HandoffExport> & ProvidesDialog {
    let now = DependencyValues._current.date.now
    let database = DependencyValues._current.defaultDatabase
    let uuid = DependencyValues._current.uuid
    let handoff = try await HandoffAppOperations.export(
      source: HandoffExportSource(source),
      mode: mode.promptMode,
      in: database,
      now: now,
      handoffID: uuid()
    )
    return .result(
      value: handoff,
      dialog: "Handoff context is ready."
    )
  }
}

struct ImportHandoffResult: AppIntent {
  static let title: LocalizedStringResource = "Import Handoff Result"
  static let description = IntentDescription("Open a returned external-assistant handoff for review.")
  static var allowedExecutionTargets: IntentExecutionTargets { .main }

  @Parameter(title: "Handoff ID")
  var handoffID: String?

  @Parameter(title: "Result")
  var result: String

  init() {}

  init(handoffID: String? = nil, result: String) {
    self.handoffID = handoffID
    self.result = result
  }

  static var parameterSummary: some ParameterSummary {
    Summary("Import \(\.$result)")
  }

  func perform() async throws -> some OpensIntent & ProvidesDialog {
    let now = DependencyValues._current.date.now
    let database = DependencyValues._current.defaultDatabase
    let handoffReviewCoordinator = DependencyValues._current.handoffReviewCoordinator

    let parsedHandoffID: UUID?
    if let handoffID {
      guard let value = UUID(uuidString: handoffID) else {
        throw HandoffIntentSurfaceError.invalidHandoffID
      }
      parsedHandoffID = value
    } else {
      parsedHandoffID = nil
    }

    let staged = try await HandoffAppOperations.stageReview(
      handoffID: parsedHandoffID,
      result: result,
      in: database,
      now: now
    )
    await handoffReviewCoordinator.presentStaged(staged)
    return .result(opensIntent: OpenHandoffReviewIntent(), dialog: "Review the returned handoff in Yes Chef.")
  }
}

struct HandoffAppShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: ExportHandoffContext(),
      phrases: ["Export handoff context in \(.applicationName)"],
      shortTitle: "Export Handoff",
      systemImageName: "arrow.up.doc"
    )
    AppShortcut(
      intent: ImportHandoffResult(),
      phrases: ["Import handoff result in \(.applicationName)"],
      shortTitle: "Import Handoff",
      systemImageName: "arrow.down.doc"
    )
    AppShortcut(
      intent: CaptureRecipeFromText(),
      phrases: ["Capture a recipe from text in \(.applicationName)"],
      shortTitle: "Capture Recipe",
      // AppShortcut requires a compile-time literal; use .recipe's glyph because .addRecipes is custom.
      systemImageName: "richtext.page"
    )
  }
}

enum HandoffExportSource: Sendable {
  case recipe(Recipe.ID)
  case recipeSection(Recipe.ID, PlaybookSectionKind)
  case recipeAdjustment(Recipe.ID, variationID: RecipeVariation.ID? = nil)
  case calendarRange(from: Date, to: Date)
  case menuPlanning(Menu.ID, dayOffset: Int? = nil, regenerate: Bool = false)
  case menu(Menu.ID, prepPlanIntent: AIHandoffPrepPlanIntent = .refine)
  case menuComplement(Menu.ID)
  case menuDay(Menu.ID, dayOffset: Int)
  case menuDayComplement(Menu.ID, dayOffset: Int)
  case mealPlan(MealPlanItem.ID)
  case mealPlanComplement(MealPlanItem.ID)
  case readerFeedback(ReaderFeedbackHandoffContext)
  case workbench(Workbench.ID, task: WorkbenchHandoffTask, candidateIDs: [WorkbenchCandidate.ID]? = nil)

  init(_ source: HandoffSource) {
    switch source {
    case let .recipe(recipe): self = .recipe(recipe.id)
    case let .menu(menu): self = .menuPlanning(menu.id)
    case let .mealPlan(mealPlan): self = .calendarRange(from: mealPlan.scheduledDate, to: mealPlan.scheduledDate)
    case let .workbench(workbench): self = .workbench(workbench.id, task: .compare)
    }
  }
}

extension HandoffExportSource {
  func withCandidateIDs(_ candidateIDs: [WorkbenchCandidate.ID]) -> Self {
    guard case let .workbench(workbenchID, task, _) = self else { return self }
    return .workbench(workbenchID, task: task, candidateIDs: candidateIDs)
  }
}

extension HandoffExportSource {
  struct Metadata: Sendable {
    let sourceType: AIHandoffSourceType
    let sourceID: UUID
    let taskType: AIHandoffTaskType
    let dayOffset: Int?
    let variationID: RecipeVariation.ID?
    var rangeStart: Date? = nil
    var rangeEnd: Date? = nil
  }

  func metadata(handoffID: AIHandoff.ID) -> Metadata {
    switch self {
    case let .calendarRange(from, to):
      Metadata(sourceType: .calendarRange, sourceID: handoffID, taskType: .planning, dayOffset: nil,
        variationID: nil, rangeStart: Calendar.current.startOfDay(for: from), rangeEnd: Calendar.current.startOfDay(for: to))
    case let .menuPlanning(menuID, day, _):
      Metadata(sourceType: .menu, sourceID: menuID, taskType: .planning, dayOffset: day, variationID: nil)
    case let .recipe(recipeID):
      Metadata(sourceType: .recipe, sourceID: recipeID, taskType: .recipe, dayOffset: nil, variationID: nil)
    case let .recipeSection(recipeID, section):
      Metadata(
        sourceType: .recipe,
        sourceID: recipeID,
        taskType: section.handoffTaskType,
        dayOffset: nil,
        variationID: nil
      )
    case let .recipeAdjustment(recipeID, variationID):
      Metadata(
        sourceType: .recipe,
        sourceID: recipeID,
        taskType: .adjustRecipe,
        dayOffset: nil,
        variationID: variationID
      )
    case let .menu(menuID, _):
      Metadata(sourceType: .menu, sourceID: menuID, taskType: .prepPlan, dayOffset: nil, variationID: nil)
    case let .menuComplement(menuID):
      Metadata(sourceType: .menu, sourceID: menuID, taskType: .menuComplement, dayOffset: nil, variationID: nil)
    case let .menuDay(menuID, dayOffset):
      Metadata(sourceType: .menu, sourceID: menuID, taskType: .prepPlan, dayOffset: dayOffset, variationID: nil)
    case let .menuDayComplement(menuID, dayOffset):
      Metadata(sourceType: .menu, sourceID: menuID, taskType: .menuComplement, dayOffset: dayOffset, variationID: nil)
    case let .mealPlan(mealPlanID):
      Metadata(sourceType: .mealPlan, sourceID: mealPlanID, taskType: .mealPlanMakeAheadStrategy, dayOffset: nil, variationID: nil)
    case let .mealPlanComplement(mealPlanID):
      Metadata(sourceType: .mealPlan, sourceID: mealPlanID, taskType: .mealPlanComplement, dayOffset: nil, variationID: nil)
    case let .readerFeedback(context):
      Metadata(
        sourceType: .capture,
        sourceID: context.captureID,
        taskType: .readerFeedbackCuration,
        dayOffset: nil,
        variationID: nil
      )
    case let .workbench(workbenchID, task, _):
      Metadata(sourceType: .workbench, sourceID: workbenchID, taskType: task.handoffTaskType, dayOffset: nil, variationID: nil)
    }
  }

  var unmatchedSubject: String {
    switch self {
    case .calendarRange: "calendar days"
    case .menuPlanning: "menu"
    case .recipeSection: "recipe section"
    case .recipe, .recipeAdjustment: "recipe"
    case .menu: "menu"
    case .menuComplement: "menu"
    case .menuDay: "menu day"
    case .menuDayComplement: "menu day"
    case .mealPlan: "meal-plan day"
    case .mealPlanComplement: "meal-plan day"
    case .readerFeedback: "reader feedback"
    case .workbench: "workbench"
    }
  }

  func matches(_ handoff: AIHandoff) -> Bool {
    switch self {
    case let .readerFeedback(context):
      return handoff.sourceType == .capture
        && handoff.sourceID == context.captureID
        && handoff.taskType == .readerFeedbackCuration
    default:
      let metadata = metadata(handoffID: handoff.id)
      if case .calendarRange = self {
        return handoff.sourceType == .calendarRange
      }
      return handoff.sourceType == metadata.sourceType && handoff.sourceID == metadata.sourceID
    }
  }

  func matchesScope(_ handoff: AIHandoff) -> Bool {
    switch self {
    case let .readerFeedback(context):
      return handoff.sourceType == .capture
        && handoff.sourceID == context.captureID
        && handoff.taskType == .readerFeedbackCuration
    default:
      let metadata = metadata(handoffID: handoff.id)
      if case .calendarRange = self {
        return matches(handoff) && handoff.taskType == .planning && handoff.rangeStart == metadata.rangeStart
          && handoff.rangeEnd == metadata.rangeEnd
      }
      return handoff.matches(
        sourceType: metadata.sourceType,
        sourceID: metadata.sourceID,
        taskType: metadata.taskType,
        dayOffset: metadata.dayOffset,
        variationID: metadata.variationID
      )
    }
  }

  var prepPlanIntent: AIHandoffPrepPlanIntent {
    switch self {
    case let .menu(_, prepPlanIntent): prepPlanIntent
    case let .menuPlanning(_, _, regenerate): regenerate ? .regenerate : .refine
    case .calendarRange, .recipe, .recipeSection, .recipeAdjustment, .menuComplement, .menuDay, .menuDayComplement,
      .mealPlan, .mealPlanComplement, .readerFeedback, .workbench:
      .refine
    }
  }

  func applyingScope(to review: AIHandoffReview, resolvedHandoff: AIHandoff? = nil) -> AIHandoffReview {
    let dayOffset: Int?
    if let resolvedHandoff {
      dayOffset = resolvedHandoff.dayOffset
    } else if case let .menuDayComplement(_, doorDayOffset) = self {
      dayOffset = doorDayOffset
    } else {
      return review
    }
    guard let dayOffset, case let .menuComplement(complementReview) = review else { return review }

    let plan = MenuComplementPlan(items: complementReview.plan.items.map { suggestion in
      var suggestion = suggestion
      suggestion.dayOffset = dayOffset
      return suggestion
    })
    return .menuComplement(AIHandoffMenuComplementReview(
      handoffID: complementReview.handoffID,
      menuID: complementReview.menuID,
      plan: plan,
      unparsedBlocks: complementReview.unparsedBlocks
    ))
  }
}

enum WorkbenchHandoffTask: Sendable {
  case compare
  case experiments
  case draft

  var handoffTaskType: AIHandoffTaskType {
    switch self {
    case .compare: .workbenchCompare
    case .experiments: .workbenchExperiments
    case .draft: .workbenchDraft
    }
  }
}

enum HandoffAppOperations {
  private static func scopedMenuContext(
    detail: MenuDetailData,
    dayOffset: Int
  ) -> MenuChatContext {
    MenuChatContext(detail: detail).scoped(toDayOffset: dayOffset)
  }

  private static func menuDayPrepPlanHandoff(
    detail: MenuDetailData,
    dayOffset: Int,
    metadata: HandoffExportSource.Metadata,
    mode: AIHandoffToken.PromptMode,
    now: Date,
    handoffID: AIHandoff.ID
  ) -> AIHandoff {
    let context = scopedMenuContext(detail: detail, dayOffset: dayOffset)
    let prompt = AIHandoffToken.prompt(
      handoffID: handoffID,
      title: "\(metadata.taskType.title): \(detail.menu.title), Day \(dayOffset + 1)",
      context: """
      \(MenuDayHandoffScope.prepInstruction(
        dayOffset: dayOffset,
        placementStartDate: context.placementStartDate
      ))

      \(context.prepPrompt())
      """,
      mode: mode
    )
    return AIHandoff(
      id: handoffID,
      sourceType: metadata.sourceType,
      sourceID: metadata.sourceID,
      taskType: metadata.taskType,
      dayOffset: metadata.dayOffset,
      createdAt: now,
      exportedPrompt: prompt
    )
  }

  private static func menuPrepPlanHandoff(
    detail: MenuDetailData,
    metadata: HandoffExportSource.Metadata,
    mode: AIHandoffToken.PromptMode,
    now: Date,
    handoffID: AIHandoff.ID,
    prepPlanIntent: AIHandoffPrepPlanIntent
  ) -> AIHandoff {
    let prompt = AIHandoffToken.prompt(
      handoffID: handoffID,
      title: "\(metadata.taskType.title): \(detail.menu.title)",
      context: MenuChatContext(detail: detail).prepPrompt(),
      mode: mode
    )
    return AIHandoff(
      id: handoffID,
      sourceType: metadata.sourceType,
      sourceID: metadata.sourceID,
      taskType: metadata.taskType,
      createdAt: now,
      regenerates: prepPlanIntent == .regenerate,
      exportedPrompt: prompt
    )
  }

  private static func menuComplementHandoff(
    detail: MenuDetailData,
    metadata: HandoffExportSource.Metadata,
    mode: AIHandoffToken.PromptMode,
    now: Date,
    handoffID: AIHandoff.ID
  ) -> AIHandoff {
    let prompt = AIHandoffToken.prompt(
      handoffID: handoffID,
      title: "\(metadata.taskType.title): \(detail.menu.title)",
      context: MenuHandoffContext(detail: detail).complementPrompt(),
      mode: mode,
      deliverableFormat: .menuComplement
    )
    return AIHandoff(
      id: handoffID,
      sourceType: metadata.sourceType,
      sourceID: metadata.sourceID,
      taskType: metadata.taskType,
      createdAt: now,
      exportedPrompt: prompt
    )
  }

  private static func recipeSectionHandoff(
    detail: RecipeDetailData,
    section: PlaybookSectionKind,
    metadata: HandoffExportSource.Metadata,
    mode: AIHandoffToken.PromptMode,
    now: Date,
    handoffID: AIHandoff.ID
  ) throws -> AIHandoff {
    let prompt = AIHandoffToken.prompt(
      handoffID: handoffID,
      title: "\(metadata.taskType.title): \(detail.recipe.title)",
      context: try RecipeHandoffContext(detail: detail).prompt(for: section),
      mode: mode,
      deliverableFormat: section.deliverableFormat
    )
    return AIHandoff(
      id: handoffID,
      sourceType: metadata.sourceType,
      sourceID: metadata.sourceID,
      taskType: metadata.taskType,
      createdAt: now,
      exportedPrompt: prompt
    )
  }

  private static func recipeAdjustmentHandoff(
    detail: RecipeDetailData,
    variationID: RecipeVariation.ID?,
    metadata: HandoffExportSource.Metadata,
    mode: AIHandoffToken.PromptMode,
    now: Date,
    handoffID: AIHandoff.ID
  ) throws -> AIHandoff {
    // The recipe-body prompt is self-contained: it describes both finalize outcomes (revision brief
    // vs. new-recipe JSON-LD) itself, so it must NOT get the generic single-deliverable tail whose
    // `.menuPrepPlan` default was appending a stray "return a prep plan" line. `mode` is intentionally
    // unused here — a two-outcome conversation has no single immediate deliverable to nudge for.
    let prompt = AIHandoffToken.selfContainedPrompt(
      handoffID: handoffID,
      title: "\(metadata.taskType.title): \(detail.recipe.title)",
      body: try RecipeHandoffContext(detail: detail).prompt(forTask: metadata.taskType)
    )
    return AIHandoff(
      id: handoffID,
      sourceType: metadata.sourceType,
      sourceID: metadata.sourceID,
      taskType: metadata.taskType,
      variationID: variationID,
      createdAt: now,
      exportedPrompt: prompt
    )
  }

  private static func exportedRecipeAdjustmentHandoff(
    recipeID: Recipe.ID,
    variationID: RecipeVariation.ID?,
    metadata: HandoffExportSource.Metadata,
    mode: AIHandoffToken.PromptMode,
    in database: any DatabaseWriter,
    now: Date,
    handoffID: AIHandoff.ID
  ) async throws -> AIHandoff {
    guard let detail = try await database.read({ db in
      try RecipeDetailRequest(recipeID: recipeID).fetch(db)
    }) else {
      throw HandoffIntentSurfaceError.sourceNotFound
    }
    let scopedDetail: RecipeDetailData
    if let variationID {
      guard let variation = detail.variations.first(where: { $0.id == variationID }) else {
        throw HandoffIntentSurfaceError.sourceNotFound
      }
      let resolution = try detail.resolved(applying: variation)
      guard !resolution.requiresRepair else {
        throw HandoffIntentSurfaceError.variationNeedsRepair
      }
      scopedDetail = resolution.detail
    } else {
      scopedDetail = detail
    }
    return try recipeAdjustmentHandoff(
      detail: scopedDetail,
      variationID: variationID,
      metadata: metadata,
      mode: mode,
      now: now,
      handoffID: handoffID
    )
  }

  private static func menuDayComplementHandoff(
    detail: MenuDetailData,
    dayOffset: Int,
    metadata: HandoffExportSource.Metadata,
    mode: AIHandoffToken.PromptMode,
    now: Date,
    handoffID: AIHandoff.ID
  ) -> AIHandoff {
    let context = scopedMenuContext(detail: detail, dayOffset: dayOffset)
    let prompt = AIHandoffToken.prompt(
      handoffID: handoffID,
      title: "\(metadata.taskType.title): \(detail.menu.title), Day \(dayOffset + 1)",
      context: "\(MenuDayHandoffScope.complementInstruction(dayOffset: dayOffset))\n\n\(MenuHandoffContext(menu: context).complementPrompt())",
      mode: mode,
      deliverableFormat: .menuComplement
    )
    return AIHandoff(
      id: handoffID,
      sourceType: metadata.sourceType,
      sourceID: metadata.sourceID,
      taskType: metadata.taskType,
      dayOffset: metadata.dayOffset,
      createdAt: now,
      exportedPrompt: prompt
    )
  }

  private static func mealPlanHandoffContext(
    mealPlanID: MealPlanItem.ID,
    in database: any DatabaseWriter
  ) async throws -> (MealPlanItem, MealPlanHandoffContext) {
    try await database.read { db in
      guard let item = try MealPlanItem.find(mealPlanID).fetchOne(db) else {
        throw HandoffIntentSurfaceError.sourceNotFound
      }
      let rows = try MealCalendarRequest().fetch(db)
        .filter { $0.item.scheduledDate == item.scheduledDate }
      var recipeMethodLinesByID: [Recipe.ID: [String]] = [:]
      for recipeID in Set(rows.compactMap { $0.recipe?.id }) {
        guard let detail = try RecipeRepository.fetchDetail(recipeID: recipeID, in: db) else { continue }
        recipeMethodLinesByID[recipeID] = detail.instructionGroups
          .flatMap(\.steps)
          .map(\.text)
      }
      return (
        item,
        MealPlanHandoffContext(
          title: item.scheduledDate.formatted(date: .complete, time: .omitted),
          rows: rows,
          recipeMethodLinesByID: recipeMethodLinesByID
        )
      )
    }
  }

  private static func readerFeedbackHandoff(
    handoffID: AIHandoff.ID,
    metadata: HandoffExportSource.Metadata,
    context: ReaderFeedbackHandoffContext,
    mode: AIHandoffToken.PromptMode,
    now: Date
  ) -> AIHandoff {
    AIHandoff(
      id: handoffID,
      sourceType: metadata.sourceType,
      sourceID: metadata.sourceID,
      taskType: metadata.taskType,
      dayOffset: metadata.dayOffset,
      createdAt: now,
      exportedPrompt: AIHandoffToken.prompt(
        handoffID: handoffID,
        title: metadata.taskType.title,
        context: context.prompt(),
        mode: mode,
        deliverableFormat: .readerFeedbackCuration
      )
    )
  }

  static func export(
    source: HandoffExportSource,
    mode: AIHandoffToken.PromptMode,
    in database: any DatabaseWriter,
    now: Date,
    handoffID: AIHandoff.ID
  ) async throws -> HandoffExport {
    let handoff: AIHandoff
    let metadata = source.metadata(handoffID: handoffID)

    switch source {
    case .calendarRange, .menuPlanning:
      handoff = try await planningHandoff(source: source, metadata: metadata, mode: mode, in: database, now: now, handoffID: handoffID)
    case let .menu(menuID, prepPlanIntent):
      guard let detail = try await database.read({ db in
        try MenuDetailRequest(menuID: menuID).fetch(db)
      }) else {
        throw HandoffIntentSurfaceError.sourceNotFound
      }
      handoff = menuPrepPlanHandoff(
        detail: detail,
        metadata: metadata,
        mode: mode,
        now: now,
        handoffID: handoffID,
        prepPlanIntent: prepPlanIntent
      )

    case let .menuComplement(menuID):
      guard let detail = try await database.read({ db in
        try MenuDetailRequest(menuID: menuID).fetch(db)
      }) else {
        throw HandoffIntentSurfaceError.sourceNotFound
      }
      handoff = menuComplementHandoff(
        detail: detail,
        metadata: metadata,
        mode: mode,
        now: now,
        handoffID: handoffID
      )

    case let .menuDay(menuID, dayOffset):
      guard let detail = try await database.read({ db in
        try MenuDetailRequest(menuID: menuID).fetch(db)
      }) else {
        throw HandoffIntentSurfaceError.sourceNotFound
      }
      handoff = menuDayPrepPlanHandoff(
        detail: detail,
        dayOffset: dayOffset,
        metadata: metadata,
        mode: mode,
        now: now,
        handoffID: handoffID
      )

    case let .menuDayComplement(menuID, dayOffset):
      guard let detail = try await database.read({ db in
        try MenuDetailRequest(menuID: menuID).fetch(db)
      }) else {
        throw HandoffIntentSurfaceError.sourceNotFound
      }
      handoff = menuDayComplementHandoff(
        detail: detail,
        dayOffset: dayOffset,
        metadata: metadata,
        mode: mode,
        now: now,
        handoffID: handoffID
      )

    case let .recipeSection(recipeID, section):
      guard let detail = try await database.read({ db in
        try RecipeDetailRequest(recipeID: recipeID).fetch(db)
      }) else {
        throw HandoffIntentSurfaceError.sourceNotFound
      }
      handoff = try recipeSectionHandoff(
        detail: detail,
        section: section,
        metadata: metadata,
        mode: mode,
        now: now,
        handoffID: handoffID
      )

    case let .recipe(recipeID):
      handoff = try await exportedRecipeAdjustmentHandoff(recipeID: recipeID, variationID: nil,
        metadata: metadata, mode: mode, in: database, now: now, handoffID: handoffID)

    case let .recipeAdjustment(recipeID, variationID):
      handoff = try await exportedRecipeAdjustmentHandoff(
        recipeID: recipeID,
        variationID: variationID,
        metadata: metadata,
        mode: mode,
        in: database,
        now: now,
        handoffID: handoffID
      )

    case let .mealPlan(mealPlanID):
      let context = try await mealPlanHandoffContext(mealPlanID: mealPlanID, in: database)
      let prompt = AIHandoffToken.prompt(
        handoffID: handoffID,
        title: "\(metadata.taskType.title): \(context.0.title)",
        context: context.1.makeAheadPrompt(),
        mode: mode,
        deliverableFormat: .mealPlanMakeAheadStrategy
      )
      handoff = AIHandoff(
        id: handoffID,
        sourceType: metadata.sourceType,
        sourceID: metadata.sourceID,
        taskType: metadata.taskType,
        createdAt: now,
        exportedPrompt: prompt
      )

    case let .mealPlanComplement(mealPlanID):
      let context = try await mealPlanHandoffContext(mealPlanID: mealPlanID, in: database)
      let prompt = AIHandoffToken.prompt(
        handoffID: handoffID,
        title: "\(metadata.taskType.title): \(context.0.title)",
        context: context.1.complementPrompt(),
        mode: mode,
        deliverableFormat: .mealPlanComplement
      )
      handoff = AIHandoff(
        id: handoffID,
        sourceType: metadata.sourceType,
        sourceID: metadata.sourceID,
        taskType: metadata.taskType,
        createdAt: now,
        exportedPrompt: prompt
      )

    case let .readerFeedback(context):
      handoff = readerFeedbackHandoff(handoffID: handoffID, metadata: metadata, context: context, mode: mode, now: now)

    case let .workbench(workbenchID, task, candidateIDs):
      guard let workbenchContext = try await database.read({ db in
        try WorkbenchChatContextRequest(workbenchID: workbenchID).fetch(db)
      }) else {
        throw HandoffIntentSurfaceError.sourceNotFound
      }
      let context: String
      let deliverableFormat: AIHandoffToken.DeliverableFormat
      switch task {
      case .compare:
        context = workbenchContext.compareHandoffPrompt(candidateIDs: candidateIDs)
        deliverableFormat = .workbenchCompare
      case .experiments:
        context = workbenchContext.experimentsHandoffPrompt(candidateIDs: candidateIDs)
        deliverableFormat = .workbenchExperiments
      case .draft:
        context = workbenchContext.draftHandoffPrompt(candidateIDs: candidateIDs)
        deliverableFormat = .workbenchDraft
      }
      let prompt = AIHandoffToken.prompt(
        handoffID: handoffID,
        title: "\(metadata.taskType.title): \(workbenchContext.title)",
        context: context,
        mode: mode,
        deliverableFormat: deliverableFormat
      )
      handoff = AIHandoff(
        id: handoffID,
        sourceType: metadata.sourceType,
        sourceID: metadata.sourceID,
        taskType: metadata.taskType,
        createdAt: now,
        exportedPrompt: prompt
      )
    }

    try await database.write { db in
      try AIHandoffRepository.create(handoff, in: db)
    }
    return HandoffExport(
      id: handoff.id,
      prompt: handoff.exportedPrompt
    )
  }

  /// Staging for the in-app paste doors always allows a re-stage: pasting a return should re-open its
  /// review even if a prior paste already staged (and thus marked) the same handoff but the cook backed
  /// out. The caller's `present` then replaces whatever review was in process.
  static func stageReview(
    handoffID: AIHandoff.ID?,
    result: String,
    in database: any DatabaseWriter,
    now: Date,
    allowRestage: Bool = false
  ) async throws -> AIHandoffReviewResult {
    let contract = try AIHandoffReturnContract.strippingMarker(from: result)
    return try await database.write { db in
      let review = try AIHandoffIntentImport.stageReview(
        handoffID: handoffID,
        result: contract.text,
        in: db,
        now: now,
        allowRestage: allowRestage
      )
      return AIHandoffReviewResult(review: review, warning: contract.warning)
    }
  }

  static func stageUnmatchedReviewForKnownSource(
    source: HandoffExportSource,
    result: String,
    in database: any DatabaseWriter,
    now: Date,
    handoffID: AIHandoff.ID
  ) async throws -> (handoff: AIHandoff, result: AIHandoffReviewResult) {
    let contract = try AIHandoffReturnContract.strippingMarker(from: result)
    let payload = AIHandoffToken.stripping(from: contract.text)?.payload ?? contract.text
    let metadata = source.metadata(handoffID: handoffID)
    let handoff = AIHandoff(
      id: handoffID,
      sourceType: metadata.sourceType,
      sourceID: metadata.sourceID,
      taskType: metadata.taskType,
      dayOffset: metadata.dayOffset,
      variationID: metadata.variationID,
      createdAt: now,
      regenerates: source.prepPlanIntent == .regenerate,
      exportedPrompt: ""
    )
    let review = try await database.read { db in
      try AIHandoffIntentImport.stageOnboardReview(handoff: handoff, result: payload, in: db)
    }
    return (handoff, AIHandoffReviewResult(review: review.review, warning: contract.warning))
  }

  static func stageReaderFeedbackReviewForKnownSource(
    source: HandoffExportSource,
    result: String,
    in database: any DatabaseWriter,
    now: Date,
    handoffID: AIHandoff.ID
  ) async throws -> AIHandoffReaderFeedbackResult {
    guard case let .readerFeedback(context) = source else {
      throw AIHandoffIntentImportError.wrongTask
    }
    let metadata = source.metadata(handoffID: handoffID)
    let handoff = AIHandoff(
      id: handoffID,
      sourceType: metadata.sourceType,
      sourceID: metadata.sourceID,
      taskType: metadata.taskType,
      dayOffset: metadata.dayOffset,
      createdAt: now,
      exportedPrompt: ""
    )
    return try await database.write { db in
      try AIHandoffRepository.create(handoff, in: db)
      return try AIHandoffIntentImport.stageReaderFeedbackReview(
        handoffID: handoff.id,
        result: result,
        captureID: context.captureID,
        comments: context.comments,
        allowUnmatchedToken: true,
        in: db,
        now: now
      )
    }
  }

  private static func planningHandoff(
    source: HandoffExportSource, metadata: HandoffExportSource.Metadata, mode: AIHandoffToken.PromptMode,
    in database: any DatabaseWriter, now: Date, handoffID: UUID
  ) async throws -> AIHandoff {
    switch source {
    case let .calendarRange(from, to):
      let context = try await database.read { db in try CalendarRangeHandoffContext.load(from: from, to: to, in: db) }
      let title = context.from == context.to ? context.from.formatted(date: .abbreviated, time: .omitted)
        : "\(context.from.formatted(date: .abbreviated, time: .omitted)) – \(context.to.formatted(date: .abbreviated, time: .omitted))"
      let prompt = AIHandoffToken.prompt(handoffID: handoffID, title: "Plan: \(title)", context: context.prompt(),
        mode: mode, deliverableFormat: .planning)
      return AIHandoff(id: handoffID, sourceType: .calendarRange, sourceID: handoffID, taskType: .planning,
        rangeStart: context.from, rangeEnd: context.to, createdAt: now, exportedPrompt: prompt)
    case let .menuPlanning(menuID, day, regenerate):
      guard let detail = try await database.read({ db in try MenuDetailRequest(menuID: menuID).fetch(db) }) else {
        throw HandoffIntentSurfaceError.sourceNotFound
      }
      let context = day.map { MenuChatContext(detail: detail).scoped(toDayOffset: $0) } ?? MenuChatContext(detail: detail)
      let body = """
      \(day.map { MenuDayHandoffScope.complementInstruction(dayOffset: $0) } ?? "")
      \(context.serialized())
      \(regenerate ? "Generate a fresh prep plan." : "Refine the existing prep plan, preserving useful steps.")
      \(CalendarRangeHandoffContext.deliverables(hasDishes: !context.items.isEmpty))
      For menu dishes use Day N - <Meal slot>. Keep prep in this menu's plan.
      """
      let prompt = AIHandoffToken.prompt(handoffID: handoffID, title: "Plan: \(detail.menu.title)", context: body,
        mode: mode, deliverableFormat: .planning)
      return AIHandoff(id: handoffID, sourceType: .menu, sourceID: menuID, taskType: .planning,
        dayOffset: day, createdAt: now, regenerates: regenerate, exportedPrompt: prompt)
    default: throw HandoffIntentSurfaceError.sourceNotFound
    }
  }

  static func stageOnboardReview(
    source: HandoffExportSource,
    result: String,
    in database: any DatabaseWriter,
    now: Date,
    handoffID: AIHandoff.ID
  ) async throws -> AIHandoffReviewResult {
    let metadata = source.metadata(handoffID: handoffID)
    let handoff = AIHandoff(
      id: handoffID,
      sourceType: metadata.sourceType,
      sourceID: metadata.sourceID,
      taskType: metadata.taskType,
      dayOffset: metadata.dayOffset,
      rangeStart: metadata.rangeStart,
      rangeEnd: metadata.rangeEnd,
      createdAt: now,
      regenerates: source.prepPlanIntent == .regenerate,
      exportedPrompt: ""
    )
    return try await database.read { db in
      try AIHandoffIntentImport.stageOnboardReview(
        handoff: handoff,
        result: result,
        in: db
      )
    }
  }
}

struct OpenHandoffReviewIntent: AppIntent {
  static let title: LocalizedStringResource = "Review Handoff Result"
  static var openAppWhenRun: Bool { true }
  static var allowedExecutionTargets: IntentExecutionTargets { .main }

  init() {}

  func perform() async throws -> some IntentResult {
    .result()
  }
}

private enum HandoffIntentSurfaceError: Error, LocalizedError {
  case sourceNotFound
  case invalidHandoffID
  case variationNeedsRepair

  var errorDescription: String? {
    switch self {
    case .sourceNotFound:
      "Yes Chef could not find that source."
    case .invalidHandoffID:
      "The handoff ID must be a UUID."
    case .variationNeedsRepair:
      "This variation has changes that need repair. Open it in Yes Chef before handing it off."
    }
  }
}
