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
  private let linesByID: [GroceryIngredientLineID: LineInfo]
  private let lineIDsByName: [String: [GroceryIngredientLineID]]
  private let defaultFreshDayOffset: Int

  var isSplitIntoTrips = false
  var didLoadTrips = false
  var freshDayOffset: Int {
    didSet { updatePlacements() }
  }
  private(set) var placementsByLineID: [GroceryIngredientLineID: GroceryTripLinePlacement] = [:]
  private(set) var switchedTripsByCanonicalName: [String: GroceryTrip] = [:]
  private var loadedTripsByCanonicalName: [String: GroceryTrip] = [:]
  private var temporaryLineTrips: [GroceryIngredientLineID: GroceryTrip] = [:]

  init(
    choices: [GroceryIngredientChoice],
    fixes: IngredientNameFixes,
    planning: GroceryMenuTripPlanning?,
    calendarFrom: Date? = nil,
    calendarTo: Date? = nil,
    calendarNeededBy: [Recipe.ID: Int] = [:],
    noteNeededBy: [NoteIngredientParent: Int] = [:],
    rows: [MealPlanItemRowData] = []
  ) {
    let neededByRecipeID = planning.map {
      GroceryTripPlanning.neededByDayOffsets(menu: $0.menu, dishes: $0.dishes, prepSteps: $0.prepSteps)
    } ?? calendarNeededBy
    let lines = choices.reduce(into: [GroceryIngredientLineID: LineInfo]()) { result, choice in
      let noteDay = choice.noteParent.flatMap { noteNeededBy[$0] }
        ?? Self.neededDay(for: choice, planning: planning, from: calendarFrom, rows: rows)
      result[choice.lineID] = LineInfo(
        canonicalName: fixes.canonicalName(choice.line.canonicalIngredientName),
        neededByDayOffset: choice.recipe.flatMap { neededByRecipeID[$0.id] } ?? noteDay
      )
    }
    linesByID = lines
    var idsByName: [String: [GroceryIngredientLineID]] = [:]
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
    let noteItemIDs = Set(choices.compactMap { choice -> MenuItem.ID? in
      guard case let .menu(id)? = choice.noteParent else { return nil }
      return id
    })
    defaultFreshDayOffset = planning.flatMap {
      GroceryTripPlanning.defaultFreshDayOffset(menu: $0.menu, dishes: $0.dishes, noteItemIDs: noteItemIDs)
    } ?? max(0, (rows.compactMap { row in
      calendarFrom.flatMap { Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: $0),
        to: Calendar.current.startOfDay(for: row.item.scheduledDate)).day }
    }.max() ?? 0) - 1)
    freshDayOffset = defaultFreshDayOffset
  }

  private static func neededDay(
    for choice: GroceryIngredientChoice, planning: GroceryMenuTripPlanning?, from: Date?, rows: [MealPlanItemRowData]
  ) -> Int? {
    guard let parent = choice.noteParent else { return nil }
    if case let .menu(id) = parent, let planning {
      guard planning.menu.dayCount > 1 else { return nil }
      let dishDay = planning.dishes.first { $0.id == id }?.dayOffset
      let workDay = planning.prepSteps.filter { $0.sourceDish == id }.compactMap(\.workDayOffset).min()
      return workDay ?? dishDay
    }
    guard let from else { return nil }
    let calendar = Calendar.current
    let start = calendar.startOfDay(for: from)
    return rows.filter { choice.matches($0) }.compactMap { row in
      calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: row.item.scheduledDate)).day
    }.min()
  }

  func loadTrips(_ trips: [String: GroceryTrip]) {
    loadedTripsByCanonicalName = trips
    didLoadTrips = true
    updatePlacements()
  }

  func trip(for lineID: GroceryIngredientLineID) -> GroceryTrip? {
    temporaryLineTrips[lineID] ?? placementsByLineID[lineID]?.trip
  }

  var tripByLineID: [GroceryIngredientLineID: GroceryTrip] {
    Dictionary(uniqueKeysWithValues: placementsByLineID.keys.compactMap { lineID in
      trip(for: lineID).map { (lineID, $0) }
    })
  }

  var splitAdd: (tripByLineID: [GroceryIngredientLineID: GroceryTrip], switches: [String: GroceryTrip])? {
    guard isSplitIntoTrips, didLoadTrips else { return nil }
    return (tripByLineID, switchedTripsByCanonicalName)
  }

  func neededDayLabel(for lineID: GroceryIngredientLineID) -> String? {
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

  func switchTrip(for lineID: GroceryIngredientLineID) {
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
  ) -> Set<GroceryIngredientLineID> {
    Set(choices.filter { choice in
      !choice.isAssumedPantryStaple(pantryStaples: pantryStaples, fixes: fixes)
        && (rows.isEmpty || rows.contains {
          choice.matches($0) && (coverage[$0.id] ?? []).isEmpty
        })
    }.map(\.lineID))
  }

  static func linesByRow(
    rows: [MealPlanItemRowData],
    choices: [GroceryIngredientChoice],
    coverage: [MealPlanItemRowID: [String]],
    selected: Set<GroceryIngredientLineID>,
    coveredSelections: [MealPlanItemRowID: Set<GroceryIngredientLineID>]
  ) -> [MealPlanItemRowID: Set<GroceryIngredientLineID>] {
    Dictionary(uniqueKeysWithValues: rows.map { row in
      let selection = (coverage[row.id] ?? []).isEmpty ? selected : coveredSelections[row.id] ?? []
      let lines = Set(choices.filter { $0.matches(row) }.map(\.lineID))
      return (row.id, selection.intersection(lines))
    })
  }
}
