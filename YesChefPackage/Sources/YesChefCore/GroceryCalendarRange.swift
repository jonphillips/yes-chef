import Foundation
import SQLiteData

public enum GroceryCalendarRange {
  public static func title(from: Date, to: Date) -> String {
    let format = Date.FormatStyle.dateTime.month(.abbreviated).day()
    let first = from.formatted(format)
    return Calendar.current.isDate(from, inSameDayAs: to) ? first : "\(first) – \(to.formatted(format))"
  }

  /// Selects shoppable dishes while retaining each placement's provenance.
  public static func rows(from: Date, to: Date, in db: Database) throws -> [MealPlanItemRowData] {
    let calendar = Calendar.current
    let start = calendar.startOfDay(for: from)
    let end = calendar.startOfDay(for: to)
    return try MealCalendarProjection.rows(in: db).filter {
      let day = calendar.startOfDay(for: $0.item.scheduledDate)
      let shoppable = ($0.item.kind == .recipe && $0.item.recipeID != nil)
        || ($0.item.kind == .note && !$0.noteIngredientLines.isEmpty)
      return day >= start && day <= end && shoppable
    }
  }

  public static func neededByDayOffsets(
    from: Date, rows: [MealPlanItemRowData], prepSteps: [PrepPlanStepRecord]
  ) -> [Recipe.ID: Int] {
    var result: [Recipe.ID: Int] = [:]
    for row in rows {
      guard let recipeID = row.item.recipeID else { continue }
      let offset = neededDayOffset(for: row, from: from, prepSteps: prepSteps)
      result[recipeID] = min(result[recipeID] ?? offset, offset)
    }
    return result
  }

  public static func neededByNoteDayOffsets(
    from: Date, rows: [MealPlanItemRowData], prepSteps: [PrepPlanStepRecord]
  ) -> [NoteIngredientParent: Int] {
    var result: [NoteIngredientParent: Int] = [:]
    for row in rows where row.item.kind == .note {
      let parent: NoteIngredientParent = row.menuItem.map { .menu($0.id) } ?? .mealPlan(row.item.id)
      let offset = neededDayOffset(for: row, from: from, prepSteps: prepSteps)
      result[parent] = min(result[parent] ?? offset, offset)
    }
    return result
  }

  private static func neededDayOffset(
    for row: MealPlanItemRowData, from: Date, prepSteps: [PrepPlanStepRecord]
  ) -> Int {
    let calendar = Calendar.current
    var needed = row.item.scheduledDate
    if let item = row.menuItem, let placement = row.menuPlacement {
      let dates = prepSteps.filter { $0.menuID == item.menuID && $0.sourceDish == item.id }
        .compactMap(\.workDayOffset)
        .compactMap { MenuPlacementDay.date(for: $0, from: placement) }
      needed = dates.min() ?? needed
    }
    return calendar.dateComponents([.day], from: calendar.startOfDay(for: from),
      to: calendar.startOfDay(for: needed)).day ?? 0
  }
}

public enum GroceryCoverage {
  /// Intentionally projects source rows to the titles of lists covering each calendar dish.
  public static func listTitles(
    for rows: [MealPlanItemRowData],
    sources: [GroceryItemSource],
    lists: [GroceryList],
    items: [GroceryItem]
  ) -> [MealPlanItemRowID: [String]] {
    let listTitles = Dictionary(uniqueKeysWithValues: lists.map { ($0.id, $0.title) })
    let titles = Dictionary(uniqueKeysWithValues: items.compactMap { item in
      listTitles[item.groceryListID].map { (item.id, $0) }
    })
    let result = sources.reduce(into: [MealPlanItemRowID: Set<String>]()) { result, source in
      guard let title = titles[source.groceryItemID] else { return }
      for row in rows where matches(row, source: source) {
        result[row.id, default: []].insert(title)
      }
    }
    return result.mapValues { $0.sorted() }
  }

  public static func matches(_ row: MealPlanItemRowData, source: GroceryItemSource) -> Bool {
    guard row.item.kind == .recipe || row.item.kind == .note else { return false }
    if let item = row.menuItem, let placement = row.menuPlacement {
      return source.menuItemID == item.id
        && (source.menuPlacementID == nil || source.menuPlacementID == placement.id)
    }
    return source.mealPlanItemID == row.item.id
  }
}

public struct GroceryCoverageIndex: Equatable, Sendable {
  private struct Placement: Hashable, Sendable {
    let item: MenuItem.ID
    let placement: MenuPlacement.ID
  }

  private var calendarItems: Set<MealPlanItem.ID> = []
  private var placements: Set<Placement> = []
  private var wholeMenus: Set<MenuItem.ID> = []

  public init(sources: [GroceryItemSource]) {
    for source in sources {
      if let id = source.mealPlanItemID { calendarItems.insert(id) }
      if let id = source.menuItemID {
        if let placement = source.menuPlacementID {
          placements.insert(Placement(item: id, placement: placement))
        } else {
          wholeMenus.insert(id)
        }
      }
    }
  }

  public func contains(_ row: MealPlanItemRowData) -> Bool {
    guard row.item.kind == .recipe || row.item.kind == .note else { return false }
    if let item = row.menuItem, let placement = row.menuPlacement {
      return wholeMenus.contains(item.id) || placements.contains(Placement(item: item.id, placement: placement.id))
    }
    return calendarItems.contains(row.item.id)
  }
}

public struct GroceryCoverageRequest: FetchKeyRequest {
  public init() {}

  public func fetch(_ db: Database) throws -> GroceryCoverageIndex {
    GroceryCoverageIndex(sources: try GroceryItemSource.fetchAll(db))
  }
}
