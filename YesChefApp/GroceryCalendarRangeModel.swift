import Foundation
import Observation
import YesChefCore

@Observable
@MainActor
final class GroceryCalendarRangeModel {
  private weak var groceries: GroceryLibraryModel?
  private(set) var from: Date
  private(set) var to: Date
  var tripName: String
  private(set) var presentation: GroceryIngredientSelectionPresentation

  init(groceries: GroceryLibraryModel, from: Date, to: Date, presentation: GroceryIngredientSelectionPresentation) {
    self.groceries = groceries
    self.from = from
    self.to = to
    self.presentation = presentation
    tripName = presentation.context.title
  }

  @discardableResult
  func fromChanged(_ date: Date) -> Task<Void, Never> {
    from = date
    to = min(max(to, from), endLimit)
    return reload()
  }

  @discardableResult
  func toChanged(_ date: Date) -> Task<Void, Never> {
    to = min(max(date, from), endLimit)
    return reload()
  }

  private var endLimit: Date {
    Calendar.current.date(byAdding: .day, value: 30, to: from) ?? from
  }

  private func reload() -> Task<Void, Never> {
    let start = from
    let end = to
    return Task {
      guard let groceries else { return }
      do {
        let loaded = try await groceries.calendarRangePresentation(from: start, to: end)
        guard from == start, to == end else { return }
        presentation = loaded
        tripName = loaded.context.title
      } catch {
        guard from == start, to == end else { return }
        groceries.errorMessage = String(describing: error)
        groceries.isShowingError = true
      }
    }
  }
}

extension GroceryLibraryModel {
  func calendarRangePresentation(from: Date, to: Date) async throws -> GroceryIngredientSelectionPresentation {
    try await database.read { db in
      let rows = try GroceryCalendarRange.rows(from: from, to: to, in: db)
      let choices = try GroceryIngredientChoiceRequest(rows: rows).fetch(db)
      let title = GroceryCalendarRange.title(from: from, to: to)
      let prepSteps = try PrepPlanStepRecord.fetchAll(db)
      return GroceryIngredientSelectionPresentation(
        context: .init(source: .calendarRange(from: from, to: to), title: title, subtitle: "Meal Calendar"),
        choices: choices,
        calendarRows: rows,
        neededBy: GroceryCalendarRange.neededByDayOffsets(from: from, rows: rows, prepSteps: prepSteps),
        noteNeededBy: GroceryCalendarRange.neededByNoteDayOffsets(from: from, rows: rows, prepSteps: prepSteps),
        coverage: GroceryCoverage.listTitles(for: rows, sources: try GroceryItemSource.fetchAll(db),
          lists: try GroceryList.fetchAll(db), items: try GroceryItem.fetchAll(db))
      )
    }
  }
}
