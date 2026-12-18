import Foundation
import SQLiteData

public enum PlanningScope: Equatable, Sendable {
  case calendar(from: Date, to: Date)
  case menu(Menu.ID, dayOffset: Int?, dayCount: Int)

  public var dayCount: Int {
    switch self {
    case let .calendar(from, to):
      return (Calendar.current.dateComponents([.day], from: from, to: to).day ?? 0) + 1
    case let .menu(_, _, count): return count
    }
  }
}

public struct PlanningDish: Equatable, Sendable {
  public var title: String
  public var recipeID: Recipe.ID?
  public var dayOffset: Int
  public var mealSlot: MealPlanItemSlot
  public var notes: String?
  public var ingredients: [String]
  public var requestedRecipe: Bool
  public var rejectedShopLines: [String]
  public var warning: String?

  public var editableText: String {
    let kind = requestedRecipe ? "Recipe" : "Note"
    return (["\(kind): \(title)", "Day \(dayOffset + 1) - \(mealSlot.title)"]
      + (notes.map { [$0] } ?? []) + ingredients.map { "Shop: \($0)" } + rejectedShopLines)
      .joined(separator: "\n")
  }
}

/// Review-dependent parsing keeps declared shopping lines separate from prose.
enum PlanningShopLines {
  static func split(_ lines: [String], allowIngredients: Bool) -> (notes: String?, ingredients: [String], rejected: [String]) {
    var notes: [String] = []
    var ingredients: [String] = []
    var rejected: [String] = []
    for line in lines {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.lowercased().hasPrefix("shop:") {
        let ingredient = trimmed.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
        if allowIngredients && !ingredient.isEmpty {
          ingredients.append(ingredient)
        } else {
          rejected.append(trimmed)
        }
      } else {
        notes.append(line)
      }
    }
    let note = notes.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    return (note.isEmpty ? nil : note, ingredients, rejected)
  }
}

public struct AIHandoffPlanningDishesReview: Equatable, Sendable {
  public var handoffID: AIHandoff.ID
  public var scope: PlanningScope
  public var dishes: [PlanningDish]
  public var unparsed: [String]
}

public struct AIHandoffCalendarPrepReview: Equatable, Sendable {
  public var handoffID: AIHandoff.ID
  public var from: Date
  public var to: Date
  public var looseItemIDs: Set<MealPlanItem.ID>
  public var steps: [CalendarPrepStep]
  public var unparsed: [String]
  public var warnings: [String]
  public var replacementCount: Int
}

public struct AIHandoffPlanningLearnings: Equatable, Sendable {
  public var handoffID: AIHandoff.ID
  public var sourceType: AIHandoffSourceType
  public var sourceID: UUID
  public var texts: [String]
}

public enum AIHandoffLabeledBlocks {
  public static func split(_ text: String) -> [(String, String)] {
    let regex = try? NSRegularExpression(pattern: "(?m)^YC-[A-Z0-9-]+:")
    let matches = regex?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
    guard let first = matches.first, let firstRange = Range(first.range, in: text) else {
      return [("", text.trimmingCharacters(in: .whitespacesAndNewlines))]
    }
    var blocks: [(String, String)] = []
    let prefix = String(text[..<firstRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    if !prefix.isEmpty { blocks.append(("", prefix)) }
    for (index, match) in matches.enumerated() {
      guard let range = Range(match.range, in: text) else { continue }
      let end = index + 1 < matches.count
        ? Range(matches[index + 1].range, in: text)?.lowerBound ?? text.endIndex : text.endIndex
      blocks.append((String(text[range]), String(text[range.upperBound..<end]).trimmingCharacters(in: .whitespacesAndNewlines)))
    }
    return blocks
  }
}

public enum PlanningHandoffParser {
  /// Review-dependent. Unrecognized blocks and disallowed shopping lines remain visible for review.
  public static func dishes(_ text: String, dayCount: Int, recipes: [Recipe]) -> ([PlanningDish], [String]) {
    let blocks = text.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    var dishes: [PlanningDish] = []
    var unparsed: [String] = []
    for block in blocks {
      let lines = block.components(separatedBy: .newlines)
      guard lines.count >= 2, let colon = lines[0].firstIndex(of: ":") else { unparsed.append(block); continue }
      let kind = lines[0][..<colon].trimmingCharacters(in: .whitespaces).lowercased()
      let title = lines[0][lines[0].index(after: colon)...].trimmingCharacters(in: .whitespaces)
      let placement = lines[1].components(separatedBy: " - ")
      guard ["recipe", "note"].contains(kind), !title.isEmpty, placement.count == 2,
        placement[0].lowercased().hasPrefix("day "),
        let day = Int(placement[0].dropFirst(4)), (1...max(1, dayCount)).contains(day),
        let slot = MealPlanItemSlot.allCases.first(where: { $0.title.lowercased() == placement[1].lowercased() })
      else { unparsed.append(block); continue }
      let recipe = kind == "recipe" ? recipes.first { !$0.archived && $0.title.caseInsensitiveCompare(title) == .orderedSame } : nil
      let content = PlanningShopLines.split(Array(lines.dropFirst(2)), allowIngredients: kind == "note")
      var warnings: [String] = []
      if kind == "recipe" && recipe == nil {
        warnings.append("No library recipe matches \(title). It will be added as a note.")
      }
      if !content.rejected.isEmpty {
        warnings.append("Shopping lines are only allowed on notes and must name an ingredient. Review: \(content.rejected.joined(separator: "; "))")
      }
      dishes.append(PlanningDish(title: recipe?.title ?? title, recipeID: recipe?.id, dayOffset: day - 1, mealSlot: slot,
        notes: content.notes, ingredients: content.ingredients, requestedRecipe: kind == "recipe",
        rejectedShopLines: content.rejected, warning: warnings.isEmpty ? nil : warnings.joined(separator: "\n")))
    }
    return (dishes, unparsed)
  }

  public static func date(offset: Int, from: Date) -> Date {
    Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: from)) ?? from
  }
}

public struct CalendarRangeHandoffContext: Equatable, Sendable {
  public var from: Date
  public var to: Date
  public var rows: [MealPlanItemRowData]
  public var steps: [CalendarPrepStepRecord]
  public var menuSteps: [PrepPlanStepRecord]
  public var groceryCoverage: GroceryCoverageIndex
  public var guests: [MealGuestsRow]

  public init(from: Date, to: Date, rows: [MealPlanItemRowData], steps: [CalendarPrepStepRecord],
    menuSteps: [PrepPlanStepRecord], groceryCoverage: GroceryCoverageIndex, guests: [MealGuestsRow]) {
    self.from = Calendar.current.startOfDay(for: from)
    self.to = Calendar.current.startOfDay(for: to)
    self.rows = rows
    self.steps = steps
    self.menuSteps = menuSteps
    self.groceryCoverage = groceryCoverage
    self.guests = guests
  }

  public static func load(from: Date, to: Date, in db: Database) throws -> Self {
    let start = Calendar.current.startOfDay(for: from)
    let end = Calendar.current.startOfDay(for: to)
    let rows = try MealCalendarProjection.rows(in: db).filter { (start...end).contains($0.item.scheduledDate) }
    return Self(from: start, to: end, rows: rows,
      steps: try CalendarPrepRepository.steps(from: start, to: end, in: db),
      menuSteps: try PrepPlanStepRecord.fetchAll(db),
      groceryCoverage: GroceryCoverageIndex(sources: try GroceryItemSource.fetchAll(db)),
      guests: try MealGuestsRequest().fetch(db))
  }

  public func prompt() -> String {
    let count = (Calendar.current.dateComponents([.day], from: from, to: to).day ?? 0) + 1
    var lines = ["Plan the selected calendar days."]
    for offset in 0..<max(1, count) {
      let date = PlanningHandoffParser.date(offset: offset, from: from)
      lines.append("Day \(offset + 1) = \(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))")
      let dayRows = rows.filter { Calendar.current.isDate($0.item.scheduledDate, inSameDayAs: date) }
        .sorted { $0.item.mealSlot.sortOrder == $1.item.mealSlot.sortOrder
          ? $0.item.sortOrder < $1.item.sortOrder : $0.item.mealSlot.sortOrder < $1.item.mealSlot.sortOrder }
      for row in dayRows {
        let context = MealPlanHandoffContext(title: date.formatted(date: .abbreviated, time: .omitted),
          rows: [row], recipeMethodLinesByID: [:])
        lines.append(context.serialized())
        if groceryCoverage.contains(row) { lines.append("On a grocery list") }
        if let item = row.menuItem, let menu = row.menu {
          lines.append("From the menu \(menu.title); its prep is in that menu's plan")
          lines += menuSteps.filter { $0.menuID == menu.id && $0.sourceDish == item.id }
            .map { "  \($0.session): \($0.task)" }
        } else if steps.contains(where: { $0.sourceDish == row.item.id }) {
          lines.append("Has prep steps")
        }
        if let group = guests.first(where: { Calendar.current.isDate($0.day, inSameDayAs: date) && $0.mealSlot == row.item.mealSlot }) {
          lines.append("Guests: " + group.guests.map(\.name).joined(separator: ", "))
        }
      }
    }
    let prep = steps.map { step in
      let offset = step.workDate.flatMap { Calendar.current.dateComponents([.day], from: from, to: $0).day }
      return PrepPlanStep(session: step.session, task: step.task, serves: step.serves,
        makeAheadWindow: step.makeAheadWindow, timeOfDay: step.timeOfDay, workDayOffset: offset)
    }
    lines.append("Existing calendar prep:\n" + MenuPrepPlan(steps: prep).editableReviewText(dayCount: max(2, count)))
    lines.append(Self.deliverables(hasDishes: !rows.isEmpty))
    return bounded(lines.joined(separator: "\n"))
  }

  public static func deliverables(hasDishes: Bool) -> String {
    """
    Discuss the plan freely. When the cook asks to finalize, return only the deliverables requested, prefixed by their labels.
    YC-NEW-RECIPE: Put a standalone schema.org Recipe JSON-LD object on its own after this label. Over the Yes Chef tools, stage each new recipe with stage_recipe instead.
    YC-DISHES: Separate blocks with a blank line. Begin with Recipe: <exact library title> or Note: <dish name>, then Day N - <Meal slot>, then an optional short note. For a Note only, add Shop: <one ingredient> lines for groceries. Use library recipes when available.
    YC-PREP: Return the whole plan for loose dishes and unattached work, leaving menu dishes to their menus. Use Day N · <session>: headers, with Day 0 and below for work before Day 1. Write - task → serves, with optional Keeps: and Time: (HH:mm) lines.
    \(MenuPrepPlanClient.makeAheadAndLeftoversGuidance)
    \(MenuPrepPlanClient.timeOfDayGuidance)
    \(hasDishes ? "YC-LEARNINGS: Only new durable constraints or rejected ideas." : "")
    """
  }
}

public struct CalendarPrepParseResult: Equatable, Sendable {
  public var steps: [CalendarPrepStep]
  public var unparsed: [String]
  public var warnings: [String]
}

public enum CalendarPrepReviewText {
  public static func render(_ steps: [CalendarPrepStep], from: Date, to: Date) -> String {
    let count = (Calendar.current.dateComponents([.day], from: from, to: to).day ?? 0) + 1
    let plan = steps.map { step in
      let offset = step.workDate.flatMap { Calendar.current.dateComponents([.day], from: from, to: $0).day }
      return PrepPlanStep(session: step.session, task: step.task, serves: step.serves,
        makeAheadWindow: step.makeAheadWindow, timeOfDay: step.timeOfDay, workDayOffset: offset)
    }
    return MenuPrepPlan(steps: plan).editableReviewText(dayCount: max(2, count))
  }

  public static func parse(_ text: String, from: Date, to: Date, rows: [MealPlanItemRowData],
    originals: [CalendarPrepStep] = []
  ) -> CalendarPrepParseResult {
    let count = (Calendar.current.dateComponents([.day], from: from, to: to).day ?? 0) + 1
    let parsed = MenuPrepPlan().parsingEditableReviewText(text, dayCount: max(2, count))
    guard parsed.outOfRangeDayCount == 0,
      !parsed.plan.steps.contains(where: { $0.workDayOffset.map { $0 >= count } ?? false })
    else {
      return .init(steps: [], unparsed: [text], warnings: ["A prep day is outside the selected range."])
    }
    let candidates = rows.filter { !$0.isFromMenu }.map { PrepPlanDishMatchCandidate(id: $0.item.id, title: $0.displayTitle) }
    let menuRows = rows.filter(\.isFromMenu)
    var remaining = originals
    var warnings: [String] = []
    let steps = parsed.plan.steps.map { step -> CalendarPrepStep in
      let priorIndex = remaining.firstIndex { $0.session == step.session && $0.task == step.task && $0.serves == step.serves }
      let prior = priorIndex.map { remaining.remove(at: $0) }
      let dish = prior?.sourceDish ?? PrepPlanDishMatcher.suggestedSourceDish(serves: step.serves, among: candidates)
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
    return .init(steps: steps, unparsed: parsed.unparsedLines, warnings: warnings)
  }
}

public extension AIHandoffReturn {
  static func menuPrepEvidence(
    proposed: MenuPrepPlan, current: MenuPrepPlan, intent: AIHandoffPrepPlanIntent, outOfRangeDayCount: Int
  ) -> [String] {
    let baseline = intent == .refine ? current : MenuPrepPlan()
    return omittedCurrentPrepStepEvidence(proposedPlan: proposed, currentPlan: baseline)
      + droppedSourceDishEvidence(proposedPlan: proposed, currentPlan: baseline)
      + (outOfRangeDayCount > 0
        ? ["\(outOfRangeDayCount) prep plan day header(s) fell outside this menu and were left Flexible."] : [])
  }
}
