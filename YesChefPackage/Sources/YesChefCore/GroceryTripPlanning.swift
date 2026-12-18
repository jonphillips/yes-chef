import Foundation

public struct GroceryTripLine: Equatable, Sendable {
  public var id: GroceryIngredientLineID
  public var canonicalName: String?
  public var neededByDayOffset: Int?

  public init(id: GroceryIngredientLineID, canonicalName: String?, neededByDayOffset: Int? = nil) {
    self.id = id
    self.canonicalName = canonicalName
    self.neededByDayOffset = neededByDayOffset
  }
}

public struct GroceryTripLinePlacement: Equatable, Sendable {
  public var trip: GroceryTrip
  public var neededByDayOffset: Int?

  public init(trip: GroceryTrip, neededByDayOffset: Int?) {
    self.trip = trip
    self.neededByDayOffset = neededByDayOffset
  }

  public var wasPlacedByDay: Bool { neededByDayOffset != nil }
}

public enum GroceryTripPlanning {
  /// Returns no day constraints for a one-day menu, where prep sessions aren't dated.
  public static func neededByDayOffsets(
    menu: Menu,
    dishes: [MenuItem],
    prepSteps: [PrepPlanStepRecord]
  ) -> [Recipe.ID: Int] {
    guard menu.dayCount > 1 else { return [:] }
    let recipeDishes = dishes.filter { $0.kind == .recipe && $0.recipeID != nil }
    var earliestWorkDayByDish: [MenuItem.ID: Int] = [:]
    for step in prepSteps {
      guard let dishID = step.sourceDish, let workDayOffset = step.workDayOffset else { continue }
      earliestWorkDayByDish[dishID] = min(earliestWorkDayByDish[dishID] ?? workDayOffset, workDayOffset)
    }
    var earliestDayByRecipe: [Recipe.ID: Int] = [:]
    for dish in recipeDishes {
      guard let recipeID = dish.recipeID else { continue }
      let neededDay = earliestWorkDayByDish[dish.id] ?? dish.dayOffset
      earliestDayByRecipe[recipeID] = min(earliestDayByRecipe[recipeID] ?? neededDay, neededDay)
    }
    return earliestDayByRecipe
  }

  /// The day before the last recipe dish, bounded to the menu's first day.
  public static func defaultFreshDayOffset(
    menu: Menu, dishes: [MenuItem], noteItemIDs: Set<MenuItem.ID> = []
  ) -> Int? {
    guard menu.dayCount > 1 else { return nil }
    let lastDishDay = dishes
      .filter { ($0.kind == .note && noteItemIDs.contains($0.id)) || ($0.kind == .recipe && $0.recipeID != nil) }
      .map(\.dayOffset)
      .max() ?? 0
    return max(0, lastDishDay - 1)
  }

  public static func placements(
    for lines: [GroceryTripLine],
    freshDayOffset: Int,
    tripsByCanonicalName: [String: GroceryTrip]
  ) -> [GroceryIngredientLineID: GroceryTripLinePlacement] {
    Dictionary(uniqueKeysWithValues: lines.map { line in
      let isNeededEarly = line.neededByDayOffset.map { $0 < freshDayOffset } ?? false
      let trip = isNeededEarly
        ? GroceryTrip.advance
        : line.canonicalName.flatMap { tripsByCanonicalName[$0] } ?? .fresh
      return (line.id, GroceryTripLinePlacement(
        trip: trip,
        neededByDayOffset: isNeededEarly ? line.neededByDayOffset : nil
      ))
    })
  }
}
