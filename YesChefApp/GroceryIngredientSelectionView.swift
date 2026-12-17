import SwiftUI
import YesChefCore

struct GroceryIngredientSelectionView: View {
  @Environment(\.dismiss) private var dismiss
  @State private var selectedIngredientLineIDs: Set<IngredientLine.ID>
  @State private var tripModel: GroceryIngredientSelectionModel

  let model: GroceryLibraryModel
  let context: GroceryIngredientSelectionContext
  let choices: [GroceryIngredientChoice]
  let mealRows: [MealPlanItemRowData]
  let pantryStaples: [String]
  let coverage: [MealPlanItemRowID: [String]]
  let calendarRows: [MealPlanItemRowData]

  init(
    model: GroceryLibraryModel,
    context: GroceryIngredientSelectionContext,
    choices: [GroceryIngredientChoice],
    mealRows: [MealPlanItemRowData],
    pantryStaples: [String],
    tripPlanning: GroceryMenuTripPlanning? = nil,
    calendarRows: [MealPlanItemRowData] = [],
    neededBy: [Recipe.ID: Int] = [:],
    coverage: [MealPlanItemRowID: [String]] = [:]
  ) {
    self.model = model
    self.context = context
    self.choices = choices
    self.mealRows = mealRows
    self.pantryStaples = pantryStaples
    self.coverage = coverage
    self.calendarRows = calendarRows
    let dates: (Date?, Date?) = if case let .calendarRange(from, to) = context.source { (from, to) } else { (nil, nil) }
    _tripModel = State(initialValue: GroceryIngredientSelectionModel(
      choices: choices,
      fixes: model.ingredientFixes,
      planning: tripPlanning, calendarFrom: dates.0, calendarTo: dates.1, calendarNeededBy: neededBy, rows: calendarRows
    ))
    _selectedIngredientLineIDs = State(
      initialValue: Set(
        choices
          .filter { choice in
            !choice.isAssumedPantryStaple(pantryStaples: pantryStaples, fixes: model.ingredientFixes)
              && !calendarRows.contains { $0.item.recipeID == choice.recipe.id && !(coverage[$0.id] ?? []).isEmpty }
          }
          .map(\.line.id)
      )
    )
  }

  private var isAddDisabled: Bool {
    selectedIngredientLineIDs.isEmpty || (tripModel.isSplitIntoTrips && !tripModel.didLoadTrips)
  }

  var body: some View {
    // Keep the empty state outside the List; replacing the last row in place can raise a batch-update error.
    Group {
      if choices.isEmpty {
        ContentUnavailableView {
          Label("No Shoppable Ingredients", symbol: .groceries)
        }
      } else {
        ingredientList
      }
    }
    .navigationTitle(context.title)
    .navigationBarTitleDisplayMode(.inline)
    .task(id: tripModel.isSplitIntoTrips) {
      guard tripModel.isSplitIntoTrips, !tripModel.didLoadTrips else { return }
      do {
        tripModel.loadTrips(try await model.groceryTrips(for: choices))
      } catch {
        model.errorMessage = String(describing: error)
        model.isShowingError = true
        tripModel.isSplitIntoTrips = false
      }
    }
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Cancel") { dismiss() }
      }
      ToolbarItem(placement: .confirmationAction) {
        Button("Add") {
          let splitAdd = tripModel.splitAdd
          if model.confirmIngredientSelectionButtonTapped(
            context: context,
            selectedIngredientLineIDs: selectedIngredientLineIDs,
            mealRows: mealRows,
            choices: choices,
            tripByLineID: splitAdd?.tripByLineID,
            switches: splitAdd?.switches ?? [:]
          ) {
            dismiss()
          }
        }
        .disabled(isAddDisabled)
      }
      if !choices.isEmpty {
        ToolbarItem(placement: .secondaryAction) {
          Button(selectionToggleTitle, action: selectionToggleButtonTapped)
        }
      }
    }
  }

  private var showsRecipeTitle: Bool { Set(choices.map(\.recipe.id)).count > 1 }

  private var ingredientList: some View {
    List {
      if canSplitIntoTrips {
        Section {
          Toggle("Split into two trips", isOn: $tripModel.isSplitIntoTrips)
          if tripModel.isSplitIntoTrips && tripModel.supportsFreshDay {
            Picker("Fresh trip on", selection: $tripModel.freshDayOffset) {
              ForEach(tripModel.freshDayOptions, id: \.self) { dayOffset in
                Text(tripModel.freshDayTitle(dayOffset)).tag(dayOffset)
              }
            }
          }
        }
      }
      if tripModel.isSplitIntoTrips {
        tripSection(.advance)
        tripSection(.fresh)
      } else if !regularChoices.isEmpty {
        choiceSection(title: "Ingredients", choices: regularChoices)
      }
      ForEach(coveredRecipes, id: \.self) { recipeID in
        let rows = calendarRows.filter { $0.item.recipeID == recipeID }
        let titles = Set(rows.flatMap { coverage[$0.id] ?? [] }).sorted().joined(separator: ", ")
        choiceSection(title: "Already on a list · \(rows.first?.displayTitle ?? "") · \(titles)",
          choices: choices.filter { $0.recipe.id == recipeID })
      }
      if !pantryStapleChoices.isEmpty {
        choiceSection(title: "Skipped Pantry Staples", choices: pantryStapleChoices, showsTripTags: tripModel.isSplitIntoTrips)
      }
    }
  }

  private func tripSection(_ trip: GroceryTrip) -> some View {
    choiceSection(title: trip.title, choices: tripChoices(for: trip), showsTripTags: true)
  }

  private func choiceSection(
    title: String,
    choices: [GroceryIngredientChoice],
    showsTripTags: Bool = false
  ) -> some View {
    let assignments = showsTripTags ? tripModel.tripByLineID : nil
    let neededDayLabels = showsTripTags
      ? Dictionary(uniqueKeysWithValues: choices.compactMap { choice in
          tripModel.neededDayLabel(for: choice.line.id).map { (choice.line.id, $0) }
        })
      : nil
    let ingredientNames = Dictionary(uniqueKeysWithValues: choices.map { choice in
      let canonicalName = choice.line.canonicalIngredientName
        .flatMap { model.ingredientFixes.canonicalName($0) }
      return (choice.line.id, canonicalName ?? choice.line.item ?? "ingredient")
    })
    let switcher: ((IngredientLine.ID) -> Void)? = showsTripTags ? { tripModel.switchTrip(for: $0) } : nil
    return GroceryIngredientChoiceSection(
      title: title,
      choices: choices,
      selectedIngredientLineIDs: $selectedIngredientLineIDs,
      showsRecipeTitle: showsRecipeTitle,
      scale: context.displayScale,
      tripByLineID: assignments,
      neededDayLabelsByLineID: neededDayLabels,
      ingredientNamesByLineID: ingredientNames,
      switchTrip: switcher
    )
  }

  private var coveredRecipes: [Recipe.ID] {
    Array(Set(calendarRows.filter { !(coverage[$0.id] ?? []).isEmpty }.compactMap(\.item.recipeID)))
      .sorted { $0.uuidString < $1.uuidString }
  }

  private var regularChoices: [GroceryIngredientChoice] {
    choices.filter {
      !coveredRecipes.contains($0.recipe.id)
        && !$0.isAssumedPantryStaple(pantryStaples: pantryStaples, fixes: model.ingredientFixes)
    }
  }

  private var pantryStapleChoices: [GroceryIngredientChoice] {
    choices.filter { $0.isAssumedPantryStaple(pantryStaples: pantryStaples, fixes: model.ingredientFixes) }
  }

  private var canSplitIntoTrips: Bool {
    switch context.source {
    case .menu, .menuDay, .calendarRange: true
    case .recipe: false
    }
  }

  private func tripChoices(for trip: GroceryTrip) -> [GroceryIngredientChoice] {
    regularChoices.filter { tripModel.trip(for: $0.line.id) == trip }
  }

  private var selectionToggleTitle: String {
    selectedIngredientLineIDs.count == choices.count ? "Clear" : "All"
  }

  private func selectionToggleButtonTapped() {
    if selectedIngredientLineIDs.count == choices.count {
      selectedIngredientLineIDs.removeAll()
    } else {
      selectedIngredientLineIDs = Set(choices.map(\.line.id))
    }
  }
}
