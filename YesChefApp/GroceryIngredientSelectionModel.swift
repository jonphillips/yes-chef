import Foundation
import Observation
import YesChefCore

@Observable
@MainActor
final class GroceryIngredientSelectionModel {
  private struct LineInfo {
    var canonicalName: String?
    var neededByDayOffset: Int?
  }

  let supportsFreshDay: Bool
  let freshDayOptions: [Int]
  private let menuPlacement: MenuPlacement?
  private let calendarFrom: Date?
  private let linesByID: [IngredientLine.ID: LineInfo]
  private let lineIDsByName: [String: [IngredientLine.ID]]
  private let defaultFreshDayOffset: Int

  var isSplitIntoTrips = false
  var didLoadTrips = false
  var freshDayOffset: Int {
    didSet { updatePlacements() }
  }
  private(set) var placementsByLineID: [IngredientLine.ID: GroceryTripLinePlacement] = [:]
  private(set) var switchedTripsByCanonicalName: [String: GroceryTrip] = [:]
  private var loadedTripsByCanonicalName: [String: GroceryTrip] = [:]
  private var temporaryLineTrips: [IngredientLine.ID: GroceryTrip] = [:]

  init(
    choices: [GroceryIngredientChoice],
    fixes: IngredientNameFixes,
    planning: GroceryMenuTripPlanning?,
    calendarFrom: Date? = nil,
    calendarTo: Date? = nil,
    calendarNeededBy: [Recipe.ID: Int] = [:],
    rows: [MealPlanItemRowData] = []
  ) {
    let neededByRecipeID = planning.map {
      GroceryTripPlanning.neededByDayOffsets(menu: $0.menu, dishes: $0.dishes, prepSteps: $0.prepSteps)
    } ?? calendarNeededBy
    let lines = choices.reduce(into: [IngredientLine.ID: LineInfo]()) { result, choice in
      result[choice.line.id] = LineInfo(
        canonicalName: fixes.canonicalName(choice.line.canonicalIngredientName),
        neededByDayOffset: neededByRecipeID[choice.recipe.id]
      )
    }
    linesByID = lines
    var idsByName: [String: [IngredientLine.ID]] = [:]
    for (id, info) in lines {
      guard let name = info.canonicalName else { continue }
      idsByName[name, default: []].append(id)
    }
    lineIDsByName = idsByName
    self.calendarFrom = calendarFrom
    let dayCount = calendarFrom.flatMap { start in calendarTo.map {
      (Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: start), to: Calendar.current.startOfDay(for: $0)).day ?? 0) + 1
    } } ?? 1
    supportsFreshDay = planning.map { $0.menu.dayCount > 1 } ?? (dayCount > 1)
    freshDayOptions = planning.map { Array(0..<$0.menu.dayCount) } ?? Array(0..<max(1, dayCount))
    menuPlacement = planning?.placement
    defaultFreshDayOffset = planning.flatMap {
      GroceryTripPlanning.defaultFreshDayOffset(menu: $0.menu, dishes: $0.dishes)
    } ?? max(0, (rows.compactMap { row in
      calendarFrom.flatMap { Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: $0),
        to: Calendar.current.startOfDay(for: row.item.scheduledDate)).day }
    }.max() ?? 0) - 1)
    freshDayOffset = defaultFreshDayOffset
  }

  func loadTrips(_ trips: [String: GroceryTrip]) {
    loadedTripsByCanonicalName = trips
    didLoadTrips = true
    updatePlacements()
  }

  func trip(for lineID: IngredientLine.ID) -> GroceryTrip? {
    temporaryLineTrips[lineID] ?? placementsByLineID[lineID]?.trip
  }

  var tripByLineID: [IngredientLine.ID: GroceryTrip] {
    Dictionary(uniqueKeysWithValues: placementsByLineID.keys.compactMap { lineID in
      trip(for: lineID).map { (lineID, $0) }
    })
  }

  var splitAdd: (tripByLineID: [IngredientLine.ID: GroceryTrip], switches: [String: GroceryTrip])? {
    guard isSplitIntoTrips, didLoadTrips else { return nil }
    return (tripByLineID, switchedTripsByCanonicalName)
  }

  func neededDayLabel(for lineID: IngredientLine.ID) -> String? {
    guard let dayOffset = placementsByLineID[lineID]?.neededByDayOffset else { return nil }
    return "Needed Day \(dayOffset + 1)"
  }

  func freshDayTitle(_ dayOffset: Int) -> String {
    if let calendarFrom, let date = Calendar.current.date(byAdding: .day, value: dayOffset, to: calendarFrom) {
      return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
    let day = "Day \(dayOffset + 1)"
    guard let placement = menuPlacement,
          let date = MenuPlacementDay.date(for: dayOffset, from: placement)
    else { return day }
    return "\(day) · \(date.formatted(.dateTime.weekday(.abbreviated))) \(date.formatted(.dateTime.month(.abbreviated).day()))"
  }

  func switchTrip(for lineID: IngredientLine.ID) {
    guard let currentTrip = trip(for: lineID), let info = linesByID[lineID] else { return }
    let nextTrip = currentTrip.other
    if placementsByLineID[lineID]?.wasPlacedByDay == true {
      temporaryLineTrips[lineID] = nextTrip
      return
    }
    guard let name = info.canonicalName else {
      temporaryLineTrips[lineID] = nextTrip
      return
    }
    switchedTripsByCanonicalName[name] = nextTrip
    for matchingLineID in lineIDsByName[name, default: []]
      where placementsByLineID[matchingLineID]?.wasPlacedByDay != true {
      temporaryLineTrips[matchingLineID] = nil
      if var placement = placementsByLineID[matchingLineID] {
        placement.trip = nextTrip
        placementsByLineID[matchingLineID] = placement
      }
    }
  }

  private func updatePlacements() {
    let lineInputs = linesByID.map { id, info in
      GroceryTripLine(id: id, canonicalName: info.canonicalName, neededByDayOffset: info.neededByDayOffset)
    }
    var trips = loadedTripsByCanonicalName
    for (name, trip) in switchedTripsByCanonicalName { trips[name] = trip }
    let updated = GroceryTripPlanning.placements(
      for: lineInputs,
      freshDayOffset: freshDayOffset,
      tripsByCanonicalName: trips
    )
    var merged = updated
    for (lineID, trip) in temporaryLineTrips {
      if var placement = updated[lineID] {
        placement.trip = trip
        merged[lineID] = placement
      }
    }
    placementsByLineID = merged
  }
}

enum GroceryCalendarSelection {
  static func initialLines(
    choices: [GroceryIngredientChoice],
    rows: [MealPlanItemRowData],
    coverage: [MealPlanItemRowID: [String]],
    pantryStaples: [String],
    fixes: IngredientNameFixes
  ) -> Set<IngredientLine.ID> {
    Set(choices.filter { choice in
      !choice.isAssumedPantryStaple(pantryStaples: pantryStaples, fixes: fixes)
        && (rows.isEmpty || rows.contains {
          $0.item.recipeID == choice.recipe.id && (coverage[$0.id] ?? []).isEmpty
        })
    }.map(\.line.id))
  }

  static func linesByRow(
    rows: [MealPlanItemRowData],
    choices: [GroceryIngredientChoice],
    coverage: [MealPlanItemRowID: [String]],
    selected: Set<IngredientLine.ID>,
    coveredSelections: [MealPlanItemRowID: Set<IngredientLine.ID>]
  ) -> [MealPlanItemRowID: Set<IngredientLine.ID>] {
    Dictionary(uniqueKeysWithValues: rows.map { row in
      let selection = (coverage[row.id] ?? []).isEmpty ? selected : coveredSelections[row.id] ?? []
      let lines = Set(choices.filter { $0.recipe.id == row.item.recipeID }.map(\.line.id))
      return (row.id, selection.intersection(lines))
    })
  }
}
