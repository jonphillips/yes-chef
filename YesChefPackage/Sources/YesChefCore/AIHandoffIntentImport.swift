import Foundation
import SQLiteData

public extension AIHandoffIntentImport {
  /// Capture has no durable recipe target until the cook saves the draft. Its
  /// in-app transport stages tips back into that open editor.
  static func stageReaderFeedbackReview(
    handoffID: AIHandoff.ID,
    result: String,
    captureID: UUID,
    comments: [RawComment] = [],
    allowUnmatchedToken: Bool = false,
    in db: Database,
    now: Date
  ) throws -> AIHandoffReaderFeedbackResult {
    let markedResult = try AIHandoffReturnContract.strippingMarker(from: result)
    let payload: String
    if let routedText = AIHandoffToken.stripping(from: markedResult.text) {
      guard
        routedText.handoffID == handoffID || allowUnmatchedToken
      else {
        throw AIHandoffIntentImportError.wrongTask
      }
      payload = routedText.payload
    } else {
      // Reader-feedback curation is the one copied prompt whose deliverable is strict JSON.
      // Its capture-local transport can therefore accept the JSON directly after it has selected
      // this durable handoff by the prompt it just copied. Keep ordinary handoff returns on the
      // contract-marker route, and keep legacy `Tip:` returns there as well.
      guard
        ReaderFeedbackCurationClient.parseJSONReturn(
          markedResult.text,
          comments: ReaderFeedbackCurationClient.preparedComments(comments)
        ) != nil
      else { throw AIHandoffReturnContractError.instructionsOutOfDate }
      payload = markedResult.text
    }
    guard
      let handoff = try AIHandoffRepository.handoff(id: handoffID, in: db),
      handoff.sourceType == .capture,
      handoff.sourceID == captureID,
      handoff.taskType == .readerFeedbackCuration,
      handoff.status == .awaitingReturn,
      handoff.importedAt == nil
    else { throw AIHandoffIntentImportError.wrongTask }

    let returned = AIHandoffReturn.readerFeedbackReturn(from: payload, comments: comments)
    guard !returned.tips.isEmpty else {
      if !returned.unparsedLines.isEmpty {
        throw AIHandoffIntentImportError.unparsedReaderFeedbackLines(returned.unparsedLines)
      }
      throw AIHandoffIntentImportError.emptyPlan
    }
    try AIHandoffRepository.markImported(id: handoffID, at: now, in: db)
    return AIHandoffReaderFeedbackResult(
      review: AIHandoffReaderFeedbackReview(
        handoffID: handoffID,
        tips: returned.tips,
        unparsedLines: returned.unparsedLines
      ),
      warning: markedResult.warning
    )
  }

  static func stageMenuPrepPlanReview(
    handoffID: AIHandoff.ID?,
    result: String,
    in db: Database,
    now: Date
  ) throws -> AIHandoffMenuPrepPlanReview {
    guard case let .menuPrepPlan(review) = try stageReview(
      handoffID: handoffID,
      result: result,
      in: db,
      now: now
    ) else { throw AIHandoffIntentImportError.wrongTask }
    return review
  }

  /// - Parameter allowRestage: A pasted return marks its handoff `.imported` the instant its review is
  ///   *staged*, before the cook commits anything. Backing out of that review strands the handoff — the
  ///   in-memory review is gone and re-pasting the same result would otherwise fail as a `.duplicate`.
  ///   The in-app paste transports pass `true` so a re-paste simply re-opens the review: re-staging is a
  ///   pure read that rebuilds the review from current rows, so repeating it is safe. Strict callers (and
  ///   the typed menu wrapper) leave it `false`, preserving the double-import guard.
  static func stageReview(
    handoffID: AIHandoff.ID?,
    result: String,
    in db: Database,
    now: Date,
    allowRestage: Bool = false
  ) throws -> AIHandoffReview {
    let routedText = AIHandoffToken.stripping(from: result)
    guard let id = handoffID ?? routedText?.handoffID else {
      throw AIHandoffIntentImportError.missingHandoffID
    }
    guard let handoff = try AIHandoffRepository.handoff(id: id, in: db) else {
      throw AIHandoffIntentImportError.handoffNotFound(id)
    }
    let alreadyImported = handoff.status != .awaitingReturn || handoff.importedAt != nil
    guard allowRestage || !alreadyImported || (handoff.taskType.acceptsRepeatReturns && handoff.status == .imported) else {
      throw AIHandoffIntentImportError.duplicate
    }
    let review = try AIHandoffReviewStager.stage(
      handoff: handoff,
      payload: routedText?.payload ?? result,
      in: db
    )
    if !alreadyImported { try AIHandoffRepository.markImported(id: handoff.id, at: now, in: db) }
    return review
  }

  /// Stages a terminal response from an in-app discussion. The discussion has no exported
  /// handoff row or routing token, but its result must still flow through the same return parsers
  /// and review states as a pasted handoff.
  ///
  /// An onboard model may include the external contract marker because it learned the convention
  /// during a discussion. It is optional here: the app, rather than a copied external project,
  /// owns this transport.
  static func stageOnboardReview(
    handoff: AIHandoff,
    result: String,
    in db: Database
  ) throws -> AIHandoffReviewResult {
    let contract = try AIHandoffReturnContract.strippingMarker(from: result)
    let review = try AIHandoffReviewStager.stage(handoff: handoff, payload: contract.text, in: db)
    return AIHandoffReviewResult(review: review, warning: contract.warning)
  }
}

private enum AIHandoffReviewStager {
  static func stage(handoff: AIHandoff, payload: String, in db: Database) throws -> AIHandoffReview {
    switch handoff.sourceType {
    case .menu: try menuReview(handoff: handoff, payload: payload, in: db)
    case .recipe: try recipeReview(handoff: handoff, payload: payload, in: db)
    case .calendarRange: try planningReview(handoff: handoff, payload: payload, in: db)
    case .mealPlan: try mealPlanReview(handoff: handoff, payload: payload, in: db)
    case .workbench: try workbenchReview(handoff: handoff, payload: payload, in: db)
    case .capture: throw AIHandoffIntentImportError.wrongTask
    }
  }

  private static func planningReview(handoff: AIHandoff, payload: String, in db: Database) throws -> AIHandoffReview {
    guard handoff.taskType == .planning else { throw AIHandoffIntentImportError.wrongTask }
    let scope: PlanningScope
    let dayCount: Int
    let looseRows: [MealPlanItemRowData]
    let menuRows: [MealPlanItemRowData]
    let menu: Menu?
    let from: Date?
    let to: Date?
    switch handoff.sourceType {
    case .calendarRange:
      guard let start = handoff.rangeStart, let end = handoff.rangeEnd, start <= end else {
        throw AIHandoffIntentImportError.wrongTask
      }
      scope = .calendar(from: start, to: end)
      dayCount = (Calendar.current.dateComponents([.day], from: start, to: end).day ?? 0) + 1
      let rows = try MealCalendarProjection.rows(in: db).filter { $0.item.scheduledDate >= start && $0.item.scheduledDate <= end }
      looseRows = rows.filter { !$0.isFromMenu }
      menuRows = rows.filter(\.isFromMenu)
      menu = nil
      from = start
      to = end
    case .menu:
      guard let found = try Menu.find(handoff.sourceID).fetchOne(db) else {
        throw AIHandoffIntentImportError.wrongTask
      }
      menu = found
      scope = .menu(found.id, dayOffset: handoff.dayOffset, dayCount: found.dayCount)
      dayCount = found.dayCount
      looseRows = []
      menuRows = []
      from = nil
      to = nil
    default: throw AIHandoffIntentImportError.wrongTask
    }
    let blocks = AIHandoffLabeledBlocks.split(payload)
    if blocks.contains(where: { $0.0 == "YC-NEW-RECIPE:" }) {
      guard blocks.count == 1, let text = blocks.first?.1 else { throw AIHandoffIntentImportError.newRecipeMustStandAlone }
      guard try RecipeAdjustmentFinalize.classify(payload: text) == .newRecipe else {
        throw AIHandoffIntentImportError.invalidNewRecipe
      }
      return .recipeNew(handoffID: handoff.id, text: text)
    }
    var items: [AIHandoffReview] = []
    for (label, text) in blocks where !text.isEmpty {
      switch label {
      case "YC-DISHES:":
        var (dishes, unparsed) = PlanningHandoffParser.dishes(text, dayCount: dayCount, recipes: try Recipe.fetchAll(db))
        if menu != nil, let day = handoff.dayOffset {
          dishes = dishes.map { var dish = $0; dish.dayOffset = day; return dish }
        }
        items.append(.planningDishes(.init(handoffID: handoff.id, scope: scope, dishes: dishes, unparsed: unparsed)))
      case "YC-PREP:":
        let parsed = MenuPrepPlan().parsingEditableReviewText(text, dayCount: menu == nil ? max(2, dayCount) : dayCount)
        if let from, let to {
          let candidates = looseRows.map { PrepPlanDishMatchCandidate(id: $0.item.id, title: $0.displayTitle) }
          var warnings: [String] = []
          let steps = parsed.plan.steps.compactMap { step -> CalendarPrepStep? in
            if let offset = step.workDayOffset, offset + 1 > dayCount {
              warnings.append("Prep outside the selected range: \(step.task)")
              return nil
            }
            let dish = PrepPlanDishMatcher.suggestedSourceDish(serves: step.serves, among: candidates)
            if dish == nil, let row = menuRows.first(where: {
              guard let serves = step.serves else { return false }
              return serves.localizedCaseInsensitiveContains($0.displayTitle)
            }) {
              warnings.append("Kept unattached. \(row.displayTitle) belongs to \(row.menu?.title ?? "a menu").")
            }
            let date = step.workDayOffset.map { PlanningHandoffParser.date(offset: $0, from: from) }
            return CalendarPrepStep(workDate: date ?? (dish == nil ? from : nil), session: step.session,
              task: step.task, serves: step.serves, makeAheadWindow: step.makeAheadWindow,
              timeOfDay: step.timeOfDay, sourceDish: dish)
          }
          let ids = Set(looseRows.map(\.item.id))
          let count = try CalendarPrepRepository.scopedSteps(from: from, to: to, looseItemIDs: ids, in: db).count
          items.append(.calendarPrep(.init(handoffID: handoff.id, from: from, to: to, looseItemIDs: ids,
            steps: steps, unparsed: parsed.unparsedLines, warnings: warnings, replacementCount: count)))
        } else if let menu {
          let current = try PrepPlanStepRepository.steps(for: menu.id, in: db)
          var plan = parsed.plan
          if let day = handoff.dayOffset {
            plan.steps = plan.steps.map { var step = $0; step.workDayOffset = day; return step }
          }
          items.append(.menuPrepPlan(.init(handoffID: handoff.id, menuID: menu.id, plan: plan,
            learnings: [], unparsedPlanLines: parsed.unparsedLines, advisoryNotes: [],
            prepPlanIntent: handoff.prepPlanIntent,
            replacementStepCount: current.filter { handoff.dayOffset == nil || $0.workDayOffset == handoff.dayOffset }.count,
            dayCount: menu.dayCount, scopedDayOffset: handoff.dayOffset)))
        }
      case "YC-LEARNINGS:":
        let anchor: (AIHandoffSourceType, UUID)?
        if let menu { anchor = (.menu, menu.id) }
        else if let first = looseRows.sorted(by: { $0.item.scheduledDate < $1.item.scheduledDate }).first {
          anchor = (.mealPlan, first.item.id)
        } else if let first = menuRows.first?.menu { anchor = (.menu, first.id) }
        else { anchor = nil }
        if let anchor {
          items.append(.planningLearnings(.init(handoffID: handoff.id, sourceType: anchor.0, sourceID: anchor.1,
            texts: AIHandoffReturn.learnings(from: text).learnings)))
        }
      default:
        items.append(.planningUnfiled(handoffID: handoff.id, text: label.isEmpty ? text : label + "\n" + text))
      }
    }
    guard !items.isEmpty else { throw AIHandoffIntentImportError.emptyPlan }
    return .planningItems(handoffID: handoff.id, items: items)
  }

  private static func menuReview(handoff: AIHandoff, payload: String, in db: Database) throws -> AIHandoffReview {
    guard let menu = try Menu.find(handoff.sourceID).fetchOne(db) else {
      throw AIHandoffIntentImportError.wrongTask
    }
    switch handoff.taskType {
    case .planning: return try planningReview(handoff: handoff, payload: payload, in: db)
    case .prepPlan, .learning:
      let steps = try PrepPlanStepRepository.steps(for: menu.id, in: db)
      let currentPlan = MenuPrepPlan(steps: steps.map(PrepPlanStep.init))
      let returned = AIHandoffReturn.menuPrepPlan(from: payload, currentPlan: currentPlan, dayCount: menu.dayCount)
      let baseline: MenuPrepPlan
      switch handoff.prepPlanIntent {
      case .refine:
        baseline = currentPlan
      case .regenerate:
        baseline = MenuPrepPlan()
      }
      let advisoryNotes = AIHandoffReturn.omittedCurrentPrepStepEvidence(
        proposedPlan: returned.plan,
        currentPlan: baseline
      ) + AIHandoffReturn.droppedSourceDishEvidence(
        proposedPlan: returned.plan,
        currentPlan: baseline
      )
      + (returned.outOfRangeDayCount > 0
        ? ["\(returned.outOfRangeDayCount) prep plan day header(s) fell outside this menu and were left Flexible."]
        : [])
      guard !returned.plan.steps.isEmpty || !returned.learnings.isEmpty else {
        throw AIHandoffIntentImportError.emptyPlan
      }
      return .menuPrepPlan(AIHandoffMenuPrepPlanReview(
        handoffID: handoff.id, menuID: menu.id, plan: returned.plan,
        learnings: returned.learnings, unparsedPlanLines: returned.unparsedLines,
        advisoryNotes: advisoryNotes,
        prepPlanIntent: handoff.prepPlanIntent,
        replacementStepCount: currentPlan.steps.count,
        dayCount: menu.dayCount
      ))
    case .menuComplement:
      let returned = AIHandoffReturn.menuComplement(from: payload, dayCount: menu.dayCount)
      guard !returned.plan.items.isEmpty else { throw AIHandoffIntentImportError.emptyPlan }
      let plan = handoff.dayOffset.map { dayOffset in
        MenuComplementPlan(items: returned.plan.items.map { suggestion in
          var suggestion = suggestion
          suggestion.dayOffset = dayOffset
          return suggestion
        })
      } ?? returned.plan
      return .menuComplement(AIHandoffMenuComplementReview(
        handoffID: handoff.id, menuID: menu.id, plan: plan, unparsedBlocks: returned.unparsedBlocks
      ))
    case .recipe, .recipeMakeAhead, .chefItUp, .serveWith, .adjustRecipe, .mealPlanMakeAheadStrategy,
      .mealPlanComplement, .readerFeedbackCuration, .workbenchCompare, .workbenchExperiments,
      .workbenchDraft:
      throw AIHandoffIntentImportError.wrongTask
    }
  }

  private static func recipeReview(handoff: AIHandoff, payload: String, in db: Database) throws -> AIHandoffReview {
    guard let recipe = try Recipe.find(handoff.sourceID).fetchOne(db), !recipe.archived else {
      throw AIHandoffIntentImportError.wrongTask
    }
    if handoff.taskType == .recipe {
      return try labeledRecipeReview(handoff: handoff, recipe: recipe, payload: payload, in: db)
    }
    if handoff.taskType == .adjustRecipe,
      try RecipeAdjustmentFinalize.classify(payload: payload) == .newRecipe {
      return .recipeNew(handoffID: handoff.id, text: payload)
    }
    let returned = AIHandoffReturn.plainText(from: payload)
    guard !returned.deliverable.isEmpty || !returned.learnings.isEmpty else {
      throw AIHandoffIntentImportError.emptyPlan
    }
    switch handoff.taskType {
    case .recipeMakeAhead, .learning:
      return .recipeMakeAhead(AIHandoffRecipeMakeAheadReview(
        handoffID: handoff.id, recipeID: recipe.id, makeAhead: returned.deliverable,
        currentMakeAhead: recipe.makeAhead, learnings: returned.learnings
      ))
    case .chefItUp:
      return .recipeChefItUp(AIHandoffRecipeSectionReview(
        handoffID: handoff.id, recipeID: recipe.id, section: .chefItUp,
        text: returned.deliverable, currentText: recipe.chefItUp, learnings: returned.learnings
      ))
    case .serveWith:
      return .recipeServeWith(AIHandoffRecipeSectionReview(
        handoffID: handoff.id, recipeID: recipe.id, section: .serveWith,
        text: returned.deliverable,
        currentServeWith: try RecipeServeWithRepository.serveWith(for: recipe.id, in: db).map(\.item),
        learnings: returned.learnings
      ))
    case .adjustRecipe:
      guard !returned.deliverable.isEmpty else { throw AIHandoffIntentImportError.emptyPlan }
      return .recipeAdjustmentBrief(AIHandoffRecipeAdjustmentBriefReview(
        handoffID: handoff.id,
        recipeID: recipe.id,
        variationID: handoff.variationID,
        brief: returned.deliverable,
        learnings: returned.learnings
      ))
    case .planning, .recipe, .prepPlan, .mealPlanMakeAheadStrategy, .mealPlanComplement, .menuComplement,
      .readerFeedbackCuration, .workbenchCompare, .workbenchExperiments, .workbenchDraft:
      throw AIHandoffIntentImportError.wrongTask
    }
  }

  private static func labeledRecipeReview(
    handoff: AIHandoff, recipe: Recipe, payload: String, in db: Database
  ) throws -> AIHandoffReview {
    let blocks = AIHandoffLabeledBlocks.split(payload)
    guard blocks.contains(where: { !$0.1.isEmpty }) else { throw AIHandoffIntentImportError.emptyPlan }
    if blocks.contains(where: { $0.0 == "YC-NEW-RECIPE:" }) {
      guard blocks.count == 1, let block = blocks.first else {
        throw AIHandoffIntentImportError.newRecipeMustStandAlone
      }
      guard try RecipeAdjustmentFinalize.classify(payload: block.1) == .newRecipe else {
        throw AIHandoffIntentImportError.invalidNewRecipe
      }
      return .recipeNew(handoffID: handoff.id, text: block.1)
    }
    let learnings = blocks.filter { $0.0 == "YC-LEARNINGS:" }
      .flatMap { AIHandoffReturn.learnings(from: $0.1).learnings }
    var items: [AIHandoffReview] = []
    var brief: AIHandoffReview?
    for (label, text) in blocks where label != "YC-LEARNINGS:" && !text.isEmpty {
      switch label {
      case "YC-MAKE-AHEAD:":
        items.append(.recipeMakeAhead(.init(handoffID: handoff.id, recipeID: recipe.id, makeAhead: text,
          currentMakeAhead: recipe.makeAhead, learnings: [])))
      case "YC-CHEF-IT-UP:":
        items.append(.recipeChefItUp(.init(handoffID: handoff.id, recipeID: recipe.id, section: .chefItUp,
          text: text, currentText: recipe.chefItUp, learnings: [])))
      case "YC-SERVE-WITH:":
        items.append(.recipeServeWith(.init(handoffID: handoff.id, recipeID: recipe.id, section: .serveWith,
          text: text, currentServeWith: try RecipeServeWithRepository.serveWith(for: recipe.id, in: db).map(\.item),
          learnings: [])))
      case "YC-REVISION:":
        let item = AIHandoffReview.recipeAdjustmentBrief(.init(handoffID: handoff.id, recipeID: recipe.id,
          variationID: handoff.variationID, brief: text, learnings: []))
        if let previous = brief { items.append(previous) }
        brief = item
      default:
        items.append(.recipeUnfiled(handoffID: handoff.id, recipeID: recipe.id,
          text: label.isEmpty ? text : label + "\n" + text))
      }
    }
    if !learnings.isEmpty {
      items.append(.recipeMakeAhead(.init(handoffID: handoff.id, recipeID: recipe.id, makeAhead: "",
        currentMakeAhead: recipe.makeAhead, learnings: learnings)))
    }
    if let brief { items.append(brief) }
    guard !items.isEmpty else { throw AIHandoffIntentImportError.emptyPlan }
    return .recipeItems(handoffID: handoff.id, items: items)
  }

  private static func mealPlanReview(handoff: AIHandoff, payload: String, in db: Database) throws -> AIHandoffReview {
    guard let item = try MealPlanItem.find(handoff.sourceID).fetchOne(db) else {
      throw AIHandoffIntentImportError.wrongTask
    }
    switch handoff.taskType {
    case .mealPlanMakeAheadStrategy, .learning:
      let returned = AIHandoffReturn.plainText(from: payload)
      let parsed = MealPlanMakeAheadStrategy.parsingEditableReviewText(returned.deliverable)
      guard !parsed.strategy.steps.isEmpty || !returned.learnings.isEmpty else {
        throw AIHandoffIntentImportError.emptyPlan
      }
      return .mealPlanMakeAhead(AIHandoffMealPlanMakeAheadReview(
        handoffID: handoff.id, mealPlanItemID: item.id, scheduledDate: item.scheduledDate,
        strategy: parsed.strategy, learnings: returned.learnings,
        unparsedStrategyLines: parsed.unparsedLines
      ))
    case .mealPlanComplement:
      let returned = AIHandoffReturn.mealPlanComplement(from: payload)
      guard !returned.plan.items.isEmpty else { throw AIHandoffIntentImportError.emptyPlan }
      return .mealPlanComplement(AIHandoffMealPlanComplementReview(
        handoffID: handoff.id, mealPlanItemID: item.id, scheduledDate: item.scheduledDate,
        plan: returned.plan, unparsedBlocks: returned.unparsedBlocks
      ))
    case .planning, .recipe, .prepPlan, .recipeMakeAhead, .chefItUp, .serveWith, .adjustRecipe, .menuComplement,
      .readerFeedbackCuration, .workbenchCompare, .workbenchExperiments, .workbenchDraft:
      throw AIHandoffIntentImportError.wrongTask
    }
  }

  private static func workbenchReview(handoff: AIHandoff, payload: String, in db: Database) throws -> AIHandoffReview {
    guard try Workbench.find(handoff.sourceID).fetchOne(db) != nil else {
      throw AIHandoffIntentImportError.wrongTask
    }
    let recipeReview = workbenchRecipeReview(handoff: handoff, payload: payload)
    switch handoff.taskType {
    case .workbenchCompare:
      if let recipeReview { return recipeReview }
      let returned = AIHandoffReturn.plainText(from: payload)
      guard !returned.deliverable.isEmpty || !returned.learnings.isEmpty else {
        throw AIHandoffIntentImportError.emptyPlan
      }
      return .workbenchCompare(AIHandoffWorkbenchCompareReview(
        handoffID: handoff.id, workbenchID: handoff.sourceID,
        comparison: returned.deliverable, learnings: returned.learnings
      ))
    case .workbenchExperiments:
      if let recipeReview { return recipeReview }
      let returned = AIHandoffReturn.workbenchExperiments(from: payload)
      guard returned.unparsedBlocks.isEmpty else {
        throw AIHandoffIntentImportError.unparsedExperimentBlocks(returned.unparsedBlocks)
      }
      guard !returned.experiments.isEmpty else { throw AIHandoffIntentImportError.emptyPlan }
      return .workbenchExperiments(AIHandoffWorkbenchExperimentsReview(
        handoffID: handoff.id, workbenchID: handoff.sourceID, experiments: returned.experiments
      ))
    case .workbenchDraft:
      // Extraction, not synthesis (ADR-0042 Amd 2): the outboard's schema.org JSON-LD is parsed for
      // free by the deterministic extractor into the existing draft. A declined/empty draft degrades
      // to a loud `.emptyPlan` rather than promoting an empty recipe into review.
      let returned = AIHandoffReturn.workbenchDraft(from: payload, capturedAt: handoff.createdAt)
      // `fromJSONLD` returns nil only for the ADR declined case (no ingredients and no
      // instructions); a missing rationale is not a decline, so do not gate on `isEmpty` (which is
      // rationale-sensitive) — the review sheet fills an empty rationale.
      guard let draftRecipe = returned.draftRecipe else {
        throw AIHandoffIntentImportError.emptyPlan
      }
      return .workbenchDraft(AIHandoffWorkbenchDraftReview(
        handoffID: handoff.id, workbenchID: handoff.sourceID,
        draftRecipe: draftRecipe, learnings: returned.learnings
      ))
    case .planning, .recipe, .prepPlan, .learning, .recipeMakeAhead, .chefItUp, .serveWith, .adjustRecipe,
      .mealPlanMakeAheadStrategy, .mealPlanComplement, .menuComplement, .readerFeedbackCuration:
      throw AIHandoffIntentImportError.wrongTask
    }
  }

  private static func workbenchRecipeReview(handoff: AIHandoff, payload: String) -> AIHandoffReview? {
    let returned = AIHandoffReturn.workbenchDraft(from: payload, capturedAt: handoff.createdAt)
    guard let draftRecipe = returned.draftRecipe else { return nil }
    return .workbenchDraft(AIHandoffWorkbenchDraftReview(
      handoffID: handoff.id,
      workbenchID: handoff.sourceID,
      draftRecipe: draftRecipe,
      learnings: returned.learnings
    ))
  }
}
