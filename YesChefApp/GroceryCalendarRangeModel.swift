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
