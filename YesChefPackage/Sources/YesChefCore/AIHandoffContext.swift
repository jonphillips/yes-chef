import Dependencies
import Foundation

public enum RecipeReturnLabels {
  public static let deliverableLines = """
    YC-REVISION: \(RecipeHandoffContext.revisionFormat)
    YC-MAKE-AHEAD: \(RecipeHandoffContext.makeAheadFormat)
    YC-CHEF-IT-UP: \(RecipeHandoffContext.lineListFormat("upgrade"))
    YC-SERVE-WITH: \(RecipeHandoffContext.serveWithFormat)
    YC-LEARNINGS: Only new durable constraints or rejected ideas, not changes already in the brief.
    """
}

public struct RecipeHandoffContext: Equatable, Sendable {
  public let recipe: RecipeChatRecipeContext

  public init(detail: RecipeDetailData) throws {
    self.recipe = try RecipeChatRecipeContext(detail: detail)
  }

  public init(recipe: RecipeChatRecipeContext) {
    self.recipe = recipe
  }

  public func prompt(
    for section: PlaybookSectionKind,
    destination: AIHandoffPromptDestination = .outboard
  ) -> String {
    @Dependency(\.aiPromptPreferences) var preferences
    let settings = preferences.current()
    let context = bounded(recipe.serialized(excludingPlaybookSections: [section]))
    let knownLearnings = Self.knownLearningsBlock(recipe.learnings)

    switch section {
    case .makeAhead:
      return Self.makeAheadPrompt(
        context: context,
        knownLearnings: knownLearnings,
        tasteProfile: settings.tasteProfile,
        makeAheadPreference: AISettingsRepository.preference(in: settings, for: .makeAheadPrepPlan),
        destination: destination
      )
    case .chefItUp:
      return Self.chefItUpPrompt(
        context: context,
        knownLearnings: knownLearnings,
        tasteProfile: settings.tasteProfile,
        chefItUpPreference: AISettingsRepository.preference(in: settings, for: .chefItUp),
        destination: destination
      )
    case .serveWith:
      return Self.serveWithPrompt(
        context: context,
        knownLearnings: knownLearnings,
        tasteProfile: settings.tasteProfile,
        serveWithPreference: AISettingsRepository.preference(in: settings, for: .serveWith),
        destination: destination
      )
    }
  }

  /// The opening user message for an onboard discussion of one Playbook section.
  /// It deliberately shares the external hand-off's `.discuss` wording, without its routing token.
  public func discussAsk(for section: PlaybookSectionKind) -> String {
    AIHandoffToken.discussAsk(
      context: prompt(for: section, destination: .onboard),
      deliverableFormat: section.deliverableFormat,
      destination: .onboard
    )
  }

  /// Recipe-body hand-offs have a different return shape from Playbook sections: they outboard
  /// deliberation, then bring back prose that the in-app extractor resolves against live rows.
  public func prompt(forTask task: AIHandoffTaskType) -> String {
    precondition(task == .adjustRecipe || task == .recipe, "Unsupported recipe task.")

    @Dependency(\.aiPromptPreferences) var preferences
    let settings = preferences.current()
    if task == .recipe {
      return """
      Discuss this recipe freely. When the cook asks to finalize, return only the deliverables requested.
      If the request is ambiguous, ask one short question. Prefix each deliverable with its label on a line:
      YC-NEW-RECIPE: A standalone schema.org Recipe JSON-LD for a different dish. Put the YC-NEW-RECIPE: label
      on its own line first, followed by the JSON-LD object. The following object-only rule applies after the label:
      \(RecipeJSONLDContract.rules)
      \(RecipeReturnLabels.deliverableLines)
      A new recipe must stand alone, without any other deliverable or learnings. If a revision travels with
      section notes, those notes describe the recipe as revised. The Playbook sections below are currently
      saved; the cook may want them replaced instead of refined.

      Taste profile: \(settings.tasteProfile)
      Make-ahead preferences: \(AISettingsRepository.preference(in: settings, for: .makeAheadPrepPlan))
      Chef It Up preferences: \(AISettingsRepository.preference(in: settings, for: .chefItUp))
      Serve With preferences: \(AISettingsRepository.preference(in: settings, for: .serveWith))
      \(Self.knownLearningsBlock(recipe.learnings))
      \(bounded(recipe.serialized()))
      """
    }
    return Self.recipeAdjustmentPrompt(
      context: bounded(recipe.serialized()),
      knownLearnings: Self.knownLearningsBlock(recipe.learnings),
      tasteProfile: settings.tasteProfile
    )
  }

  private static func knownLearningsBlock(_ learnings: [String]) -> String {
    let items = learnings
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    guard !items.isEmpty else { return "" }
    return """

    Already-captured learnings for this recipe — do NOT repeat these; in the learnings section return only \
    genuinely new, durable learnings established this session that are not already listed:
    \(items.map { "- \($0)" }.joined(separator: "\n"))
    """
  }

  /// The blob sections are rendered as a flat list, so the return has to *be* a flat list. `.discuss` mode —
  /// which every Playbook hand-off uses — the retired per-verb examples never shaped these prompts, so the shape
  /// contract has to live here in the section prompt, the way Serve With's already does. Without it the model
  /// returns a report with headings and nested bullets, and the section renders it as bulleted nonsense.
  fileprivate static func lineListFormat(_ itemNoun: String) -> String {
    """
    Return format: one \(itemNoun) per line, each a single concrete action the cook can take. No headings, no \
    section titles, no nested or Markdown bullets, no emphasis, no introduction, and no assessment of what the \
    recipe already does well. Six lines at most — fewer if there is less worth saying.
    """
  }

  fileprivate static let makeAheadFormat = """
    Return format: one make-ahead step per line as `When: task` — a timing label, a colon, then a single \
    concrete action the cook can take before cooking or serving. Order steps from earliest to just before \
    serving, and use only these timing labels, exactly: \(MakeAheadTiming.canonicalLabelList) (replace N with \
    a number). No bullets, no Markdown emphasis, no introduction, and no assessment of what the recipe already \
    does well. Six steps at most — fewer if there is less worth saying.
    """

  fileprivate static let serveWithFormat = """
    Return one suggestion per line, exactly as `title: note` (or `title` when no note is useful). Do not use \
    bullets, Markdown emphasis, an introduction, JSON, or any other text.
    """

  fileprivate static let revisionFormat = """
    revision brief: plain prose stating what to change and why, in a cook's language, one change per line, in the
    order the change happens. Refer to ingredients and steps by their existing wording. Return only the brief
    itself, with no title or summary. Do not return a rewritten recipe, an ingredient list, JSON, IDs, or any
    structured format for a revision.
    """

  private static func makeAheadPrompt(
    context: String,
    knownLearnings: String,
    tasteProfile: String,
    makeAheadPreference: String,
    destination: AIHandoffPromptDestination
  ) -> String {
    """
    You are preparing practical make-ahead notes for one recipe. Preserve the recipe's authored method and
    ingredients as context; suggest only work that can happen before cooking or serving. Do not rewrite the
    recipe or turn the response into a merged mega-recipe.

    \(makeAheadFormat)

    Taste profile:
    \(tasteProfile)

    Make-ahead preferences:
    \(makeAheadPreference)

    The return must be plain, paste-ready review text — not JSON — because the cook reviews and edits it in
    Yes Chef before it is saved.
    \(knownLearnings)\(subjectContext(context, destination: destination))
    """
  }

  private static func chefItUpPrompt(
    context: String,
    knownLearnings: String,
    tasteProfile: String,
    chefItUpPreference: String,
    destination: AIHandoffPromptDestination
  ) -> String {
    """
    You are preparing practical Chef It Up notes for one recipe. Suggest concrete technique and flavor upgrades;
    do not rewrite the recipe or turn the response into a merged mega-recipe.

    \(lineListFormat("upgrade"))

    Taste profile:
    \(tasteProfile)

    Chef It Up preferences:
    \(chefItUpPreference)

    The return must be plain, paste-ready review text — not JSON — because the cook reviews and edits it in
    Yes Chef before it is saved.
    \(knownLearnings)\(subjectContext(context, destination: destination))
    """
  }

  private static func serveWithPrompt(
    context: String,
    knownLearnings: String,
    tasteProfile: String,
    serveWithPreference: String,
    destination: AIHandoffPromptDestination
  ) -> String {
    """
    You are suggesting accompaniments for one recipe. Do not rewrite the recipe or turn the response into a
    merged mega-recipe.

    \(serveWithFormat)

    Taste profile:
    \(tasteProfile)

    Serve With preferences:
    \(serveWithPreference)

    The cook reviews and edits the returned lines in Yes Chef before saving them.
    \(knownLearnings)\(subjectContext(context, destination: destination))
    """
  }

  private static func subjectContext(
    _ context: String,
    destination: AIHandoffPromptDestination
  ) -> String {
    switch destination {
    case .outboard: "\n\(context)"
    case .onboard: ""
    }
  }

  private static func recipeAdjustmentPrompt(
    context: String,
    knownLearnings: String,
    tasteProfile: String
  ) -> String {
    """
    You are helping rethink one recipe. Discuss it freely: argue, push back, ask
    questions, and change your mind.

    When the cook asks you to finalize, produce exactly one of two things, and nothing
    else. Decide which from the conversation; if it is genuinely ambiguous, ask one short
    question before you emit anything. Never emit both.

    1. A REVISION of this recipe — targeted changes to the recipe as it stands. Return a
    \(revisionFormat)
    Return only the brief itself — nothing before it, nothing after it, no title, no
    summary of the discussion. Like this:

    Take the butter to 120g and brown it before creaming — more nutty depth, less spread.
    Move the salt into the flour instead of the wet mix so it distributes evenly.
    Rest the dough 20 minutes before shaping so the flour hydrates.

    Yes Chef derives the structured edit from your brief itself, and the cook reviews that edit side by side
    against the current recipe before anything is saved.

    2. A NEW RECIPE — only when you and the cook have riffed into a substantially different
    dish that deserves to stand on its own rather than edit this one. Return it as
    structured schema.org Recipe JSON-LD, following these rules exactly:

    \(RecipeJSONLDContract.rules)

    A revision is never a rewritten full recipe; a new recipe is never prose.

    In the learnings section, record only what was considered and rejected, or established
    as a constraint on this dish — never restate a change that already appears in a brief.
    Skip the learnings section entirely for a new recipe.

    Taste profile:
    \(tasteProfile)
    \(knownLearnings)
    \(context)
    """
  }
}

public struct MealPlanHandoffContext: Equatable, Sendable {
  public let title: String
  public let rows: [MealPlanItemRowData]
  public let recipeMethodLinesByID: [Recipe.ID: [String]]

  public init(
    title: String,
    rows: [MealPlanItemRowData],
    recipeMethodLinesByID: [Recipe.ID: [String]]
  ) {
    self.title = title
    self.rows = rows
    self.recipeMethodLinesByID = recipeMethodLinesByID
  }

  public func makeAheadPrompt() -> String {
    @Dependency(\.aiPromptPreferences) var preferences
    let settings = preferences.current()
    return Self.makeAheadPrompt(
      context: bounded(serialized()),
      tasteProfile: settings.tasteProfile,
      makeAheadPreference: AISettingsRepository.preference(in: settings, for: .makeAheadPrepPlan)
    )
  }

  public func complementPrompt() -> String {
    @Dependency(\.aiPromptPreferences) var preferences
    let settings = preferences.current()
    return """
    You are suggesting dishes that complement this one meal-plan day. Keep every accepted suggestion on this fixed
    date; choose only its meal slot. Return a small number of concrete dishes that improve the day as a whole.

    Return format: one blank-line-separated block per suggestion:
    Note: short dish name
    Date - Meal slot
    optional short reason the dish fits this meal, plus any useful ingredient or method detail

    `Meal slot` must be Breakfast, Lunch, Dinner, or Snack. Do not return dates, recipe IDs, JSON, headings,
    Markdown bullets, or a merged meal plan. Return no blocks when nothing usefully complements the day.

    Do not include `YC-LEARNINGS:`. These are untested suggestions, not durable findings.

    Taste profile:
    \(settings.tasteProfile)

    Complement preferences:
    \(AISettingsRepository.preference(in: settings, for: .complements))

    \(bounded(serialized()))
    """
  }

  public func serialized() -> String {
    var lines = ["The user is looking at this meal-plan day:", "- Date: \(title)"]
    let sortedRows = rows.sorted { lhs, rhs in
      if lhs.item.mealSlot.sortOrder != rhs.item.mealSlot.sortOrder {
        return lhs.item.mealSlot.sortOrder < rhs.item.mealSlot.sortOrder
      }
      return lhs.item.sortOrder < rhs.item.sortOrder
    }
    guard !sortedRows.isEmpty else {
      lines.append("Meal plan items: none included.")
      return lines.joined(separator: "\n")
    }

    lines.append("Meal plan item summaries:")
    for row in sortedRows {
      lines.append("- \(row.displayTitle.isEmpty ? "(untitled)" : row.displayTitle)")
      lines.append("  - Meal slot: \(row.item.mealSlot.title)")
      lines.append("  - Kind: \(row.item.kind.title)")
      if let recipe = row.recipe {
        if let prepTimeMinutes = recipe.prepTimeMinutes {
          lines.append("  - Prep time: \(prepTimeMinutes) minutes")
        }
        if let cookTimeMinutes = recipe.cookTimeMinutes {
          lines.append("  - Cook time: \(cookTimeMinutes) minutes")
        }
        if let totalTimeMinutes = recipe.totalTimeMinutes {
          lines.append("  - Total time: \(totalTimeMinutes) minutes")
        }
      }
      let ingredients = row.recipeIngredientLines + row.noteIngredientLines
      if !ingredients.isEmpty {
        lines.append("  - Ingredients:")
        lines.append(contentsOf: ingredients.map { "    - \($0)" })
      }
      if let recipeID = row.recipe?.id, let method = recipeMethodLinesByID[recipeID], !method.isEmpty {
        lines.append("  - Method:")
        lines.append(contentsOf: method.map { "    - \($0)" })
      }
      if let makeAhead = row.recipe?.makeAhead {
        lines.append("  - Existing recipe make-ahead note, verbatim:")
        lines.append(makeAhead)
      }
      if let notes = row.item.notes {
        lines.append("  - Meal plan item notes: \(notes)")
      }
    }
    return lines.joined(separator: "\n")
  }

  private static func makeAheadPrompt(
    context: String,
    tasteProfile: String,
    makeAheadPreference: String
  ) -> String {
    """
    You are preparing a day-scoped make-ahead strategy for this meal plan. Compose a short sequence of
    distinct prep tasks across the day's dishes. Keep recipe instructions with their recipes; do not create
    choreography or a merged mega-recipe.

    Taste profile:
    \(tasteProfile)

    Make-ahead preferences:
    \(makeAheadPreference)

    The return must be plain, paste-ready review text — not JSON — because the cook reviews and edits it in
    Yes Chef before it is saved. Use this deliverable format:
    Make-ahead strategy - Dinner
    Two days ahead: Make the sauce.

    \(context)
    """
  }
}

public struct MenuHandoffContext: Equatable, Sendable {
  public let menu: MenuChatContext

  public init(detail: MenuDetailData) {
    self.menu = MenuChatContext(detail: detail)
  }

  public init(menu: MenuChatContext) {
    self.menu = menu
  }

  public func complementPrompt() -> String {
    @Dependency(\.aiPromptPreferences) var preferences
    let settings = preferences.current()
    return """
    You are suggesting dishes that complement this multi-day menu. Return a small number of concrete, freeform
    dish ideas that fill real gaps without replacing the menu's existing dishes.

    Return format: one blank-line-separated block per suggestion:
    Note: short dish name
    Day N - Meal slot
    optional short reason the dish fits this meal, plus any useful ingredient or method detail

    `N` must be an existing menu day and `Meal slot` must be Breakfast, Lunch, Dinner, or Snack. Keep any optional
    detail specific to that one dish. Do not return recipe IDs, JSON, headings, Markdown bullets, or a merged menu.
    Return no blocks when nothing usefully complements the menu.

    Do not include `YC-LEARNINGS:`. These are untested suggestions, not durable findings.

    Taste profile:
    \(settings.tasteProfile)

    Complement preferences:
    \(AISettingsRepository.preference(in: settings, for: .complements))

    \(menu.serialized(for: .frontierPreferred))
    """
  }
}

public extension MenuChatContext {
  /// The opening user message for an onboard discussion of this menu's prep plan.
  /// It deliberately shares the external hand-off's `.discuss` wording, without its routing token.
  func discussAsk() -> String {
    AIHandoffToken.discussAsk(
      context: prepPrompt(destination: .onboard),
      deliverableFormat: .menuPrepPlan,
      destination: .onboard
    )
  }
}

public struct ReaderFeedbackHandoffContext: Equatable, Sendable {
  public let captureID: UUID
  public let comments: [RawComment]
  public let sourceURL: URL?

  public init(captureID: UUID, comments: [RawComment], sourceURL: URL?) {
    self.captureID = captureID
    self.comments = comments
    self.sourceURL = sourceURL
  }

  public func prompt() -> String {
    @Dependency(\.aiPromptPreferences) var preferences
    let settings = preferences.current()
    return ReaderFeedbackCurationClient.handoffPrompt(
      comments: comments,
      sourceURL: sourceURL,
      preference: AISettingsRepository.preference(in: settings, for: .readerFeedback)
    )
  }
}

func bounded(_ context: String) -> String {
  let budget = MenuChatContext.frontierSerializedCharacterBudget
  guard context.count > budget else { return context }
  let end = context.index(context.startIndex, offsetBy: budget)
  return String(context[..<end])
    .trimmingCharacters(in: .whitespacesAndNewlines)
    + "\n\nContext was truncated at Yes Chef's frontier handoff budget."
}
