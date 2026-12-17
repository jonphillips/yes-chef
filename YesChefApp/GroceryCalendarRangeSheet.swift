import SwiftUI
import YesChefCore

struct GroceryCalendarRangeSheet: View {
  let model: GroceryLibraryModel
  @State var from: Date
  @State var to: Date
  @State var presentation: GroceryIngredientSelectionPresentation
  @State var tripName: String = ""

  init(model: GroceryLibraryModel, from: Date, to: Date, initial: GroceryIngredientSelectionPresentation) {
    self.model = model
    _from = State(initialValue: from)
    _to = State(initialValue: to)
    _presentation = State(initialValue: initial)
    _tripName = State(initialValue: initial.context.tripListTitle)
  }

  private var endLimit: Date {
    Calendar.current.date(byAdding: .day, value: 30, to: from) ?? from
  }

  var body: some View {
    VStack {
      Form {
        DatePicker("From", selection: $from, displayedComponents: .date)
        DatePicker("To", selection: $to, in: from...max(from, endLimit), displayedComponents: .date)
        TextField("Trip name", text: $tripName)
      }
      .frame(height: 150)
      GroceryIngredientSelectionView(
        model: model,
        context: context,
        choices: presentation.choices,
        mealRows: presentation.calendarRows,
        pantryStaples: model.pantryStapleNames,
        calendarRows: presentation.calendarRows,
        neededBy: presentation.neededBy,
        coverage: presentation.coverage
      )
      .id(presentation.context)
    }
    .navigationTitle(presentation.context.title)
    .onChange(of: from) { _, value in to = min(max(to, value), endLimit) }
    .task(id: [from, to]) {
      guard let loaded = try? await model.calendarRangePresentation(from: from, to: to), !Task.isCancelled else { return }
      presentation = loaded
      tripName = loaded.context.tripListTitle
    }
  }

  private var context: GroceryIngredientSelectionContext {
    var context = presentation.context
    context.tripListTitle = tripName
    return context
  }
}
