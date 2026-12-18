import SwiftUI
import YesChefCore

struct GroceryIngredientSelectionView: View {
  @Environment(\.dismiss) private var dismiss
  @State private var selectedIngredientLineIDs: Set<GroceryIngredientLineID>
  @State private var tripModel: GroceryIngredientSelectionModel
  @State private var coveredSelections: [MealPlanItemRowID: Set<GroceryIngredientLineID>] = [:]

  let model: GroceryLibraryModel
  let context: GroceryIngredientSelectionContext
  let choices: [GroceryIngredientChoice]
  let mealRows: [MealPlanItemRowData]
  let pantryStaples: [String]
  let coverage: [MealPlanItemRowID: [String]]
  let calendarRows: [MealPlanItemRowData]
  let range: GroceryCalendarRangeModel?

  init(
    model: GroceryLibraryModel,
    context: GroceryIngredientSelectionContext,
    choices: [GroceryIngredientChoice],
    mealRows: [MealPlanItemRowData],
    pantryStaples: [String],
    tripPlanning: GroceryMenuTripPlanning? = nil,
    calendarRows: [MealPlanItemRowData] = [],
    neededBy: [Recipe.ID: Int] = [:],
    noteNeededBy: [NoteIngredientParent: Int] = [:],
    coverage: [MealPlanItemRowID: [String]] = [:],
    range: GroceryCalendarRangeModel? = nil
  ) {
    self.model = model
    self.context = context
    self.choices = choices
    self.mealRows = mealRows
    self.pantryStaples = pantryStaples
    self.coverage = coverage
    self.calendarRows = calendarRows
    self.range = range
    let dates: (Date?, Date?) = if case let .calendarRange(from, to) = context.source { (from, to) } else { (nil, nil) }
    _tripModel = State(initialValue: GroceryIngredientSelectionModel(
      choices: choices,
      fixes: model.ingredientFixes,
      planning: tripPlanning, calendarFrom: dates.0, calendarTo: dates.1, calendarNeededBy: neededBy,
      noteNeededBy: noteNeededBy, rows: calendarRows
    ))
    _selectedIngredientLineIDs = State(initialValue: GroceryCalendarSelection.initialLines(
      choices: choices, rows: calendarRows, coverage: coverage, pantryStaples: pantryStaples, fixes: model.ingredientFixes
    ))
  }

  private var isAddDisabled: Bool {
    let pendingRange = range.map { $0.presentation.context.source != .calendarRange(from: $0.from, to: $0.to) } ?? false
    return pendingRange || allSelectedLineIDs.isEmpty || (tripModel.isSplitIntoTrips && !tripModel.didLoadTrips)
  }

  var body: some View {
    // Keep the empty state outside the List; replacing the last row in place can raise a batch-update error.
    Group {
      if choices.isEmpty && range == nil {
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
          var currentContext = context
          if let range {
            let trimmed = range.tripName.trimmingCharacters(in: .whitespacesAndNewlines)
            currentContext.tripListTitle = trimmed.isEmpty ? context.title : trimmed
          }
          if model.confirmIngredientSelectionButtonTapped(
            context: currentContext,
            selectedIngredientLineIDs: allSelectedLineIDs,
            mealRows: mealRows,
            choices: choices,
            tripByLineID: splitAdd?.tripByLineID,
            switches: splitAdd?.switches ?? [:],
            calendarSelections: calendarSelections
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

  private var showsRecipeTitle: Bool { Set(choices.map(\.title)).count > 1 }

  private var ingredientList: some View {
    List {
      if let range {
        Section {
          DatePicker("From", selection: Binding(get: { range.from }, set: { range.fromChanged($0) }),
            displayedComponents: .date)
          DatePicker("To", selection: Binding(get: { range.to }, set: { range.toChanged($0) }),
            in: range.from...(Calendar.current.date(byAdding: .day, value: 30, to: range.from) ?? range.from),
            displayedComponents: .date)
        }
      }
      if canSplitIntoTrips {
        Section {
          Toggle("Split into two trips", isOn: $tripModel.isSplitIntoTrips)
          if tripModel.isSplitIntoTrips, let range {
            TextField("Trip name", text: Binding(get: { range.tripName }, set: { range.tripName = $0 }))
          }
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
      ForEach(coveredRows) { row in
        let titles = (coverage[row.id] ?? []).joined(separator: ", ")
        GroceryIngredientChoiceSection(
          title: "Already on a list · \(row.displayTitle) · \(titles)",
          choices: choices.filter { $0.matches(row) },
          selectedIngredientLineIDs: Binding(
            get: { coveredSelections[row.id] ?? [] },
            set: { coveredSelections[row.id] = $0 }
          ),
          showsRecipeTitle: false,
          scale: context.displayScale,
          tripByLineID: tripModel.isSplitIntoTrips ? tripModel.tripByLineID : nil,
          switchTrip: tripModel.isSplitIntoTrips ? { tripModel.switchTrip(for: $0) } : nil
        )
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
          tripModel.neededDayLabel(for: choice.lineID).map { (choice.lineID, $0) }
        })
      : nil
    let ingredientNames = Dictionary(uniqueKeysWithValues: choices.map { choice in
      let canonicalName = choice.line.canonicalIngredientName
        .flatMap { model.ingredientFixes.canonicalName($0) }
      return (choice.lineID, canonicalName ?? choice.line.item ?? "ingredient")
    })
    let switcher: ((GroceryIngredientLineID) -> Void)? = showsTripTags ? { tripModel.switchTrip(for: $0) } : nil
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

  private var coveredRows: [MealPlanItemRowData] {
    calendarRows.filter { !(coverage[$0.id] ?? []).isEmpty }
  }

  private var allSelectedLineIDs: Set<GroceryIngredientLineID> {
    coveredSelections.values.reduce(into: selectedIngredientLineIDs) { $0.formUnion($1) }
  }

  private var calendarSelections: [MealPlanItemRowID: Set<GroceryIngredientLineID>]? {
    guard !calendarRows.isEmpty else { return nil }
    return GroceryCalendarSelection.linesByRow(
      rows: calendarRows, choices: choices, coverage: coverage,
      selected: selectedIngredientLineIDs, coveredSelections: coveredSelections
    )
  }

  /// Lines whose dish is only in covered rows live in their **Already on a list** sections.
  private func isInUncoveredRow(_ choice: GroceryIngredientChoice) -> Bool {
    calendarRows.isEmpty || calendarRows.contains {
      choice.matches($0) && (coverage[$0.id] ?? []).isEmpty
    }
  }

  private var regularChoices: [GroceryIngredientChoice] {
    choices.filter { choice in
      isInUncoveredRow(choice)
        && !choice.isAssumedPantryStaple(pantryStaples: pantryStaples, fixes: model.ingredientFixes)
    }
  }

  private var pantryStapleChoices: [GroceryIngredientChoice] {
    choices.filter { choice in
      isInUncoveredRow(choice)
        && choice.isAssumedPantryStaple(pantryStaples: pantryStaples, fixes: model.ingredientFixes)
    }
  }

  private var canSplitIntoTrips: Bool {
    switch context.source {
    case .menu, .menuDay, .calendarRange: true
    case .recipe: false
    }
  }

  private func tripChoices(for trip: GroceryTrip) -> [GroceryIngredientChoice] {
    regularChoices.filter { tripModel.trip(for: $0.lineID) == trip }
  }

  private var isEverythingSelected: Bool {
    selectedIngredientLineIDs.isSuperset(of: choices.filter(isInUncoveredRow).map(\.lineID))
      && coveredRows.allSatisfy { row in
        (coveredSelections[row.id] ?? []).isSuperset(of: choices.filter { $0.matches(row) }.map(\.lineID))
      }
  }

  private var selectionToggleTitle: String {
    isEverythingSelected ? "Clear" : "All"
  }

  private func selectionToggleButtonTapped() {
    if isEverythingSelected {
      selectedIngredientLineIDs.removeAll()
      coveredSelections.removeAll()
    } else {
      selectedIngredientLineIDs = Set(choices.map(\.lineID))
      for row in coveredRows {
        coveredSelections[row.id] = Set(choices.filter { $0.matches(row) }.map(\.lineID))
      }
    }
  }
}
