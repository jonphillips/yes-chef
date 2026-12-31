import CasePaths
import Dependencies
import Foundation
import Observation
import SQLiteData
import SwiftUI
import YesChefCore

@Observable
@MainActor
final class MealCalendarModel {
  @CasePathable
  @dynamicMemberLookup
  enum Destination {
    case itemEditor(MealPlanItemDraftContext)
    case deleteItem(MealPlanItem.ID)
    case guestAttendance(GuestSheetModel)
    case guests
  }

  @ObservationIgnored
  @Dependency(\.date.now) private var now
  @ObservationIgnored
  @Dependency(\.defaultDatabase) private var database
  @ObservationIgnored
  @Dependency(\.uuid) private var uuid
  @ObservationIgnored
  @Fetch(MealCalendarRequest(), animation: .default) private var fetchedItemRows: [MealPlanItemRowData] = []
  @ObservationIgnored
  @Fetch(RecipeListRequest(), animation: .default) var recipeRows: [RecipeListRowData] = []
  @ObservationIgnored
  @Fetch(MealGuestsRequest(), animation: .default) var guestRows: [MealGuestsRow] = []

  @ObservationIgnored
  @Fetch(GroceryCoverageRequest(), animation: .default) private var groceryCoverage = GroceryCoverageIndex(sources: [])

  private var optimisticItemRowsByID: [MealPlanItem.ID: MealPlanItemRowData] = [:]
  private var optimisticDeletedItemIDs: Set<MealPlanItem.ID> = []

  var destination: Destination?
  var displayMode = MealCalendarDisplayMode.month
  var selectedDate: Date
  var errorMessage: String?
  var isShowingError = false
  var toastCenter: AppToastCenter?

  /// Wired by the app container to the grocery model's immediate add. Kept as a closure so the
  /// Meal Calendar can push a day into groceries without owning a reference to the grocery model
  /// (the grocery model already reaches the other way, pulling meal rows into its review sheet).
  @ObservationIgnored
  var onAddDayToGroceries: (@MainActor (Date) -> Void)?
  @ObservationIgnored var onRecipeSelected: ((RecipeDetailPresentation) -> Void)?

  init(selectedDate: Date = Date(), toastCenter: AppToastCenter? = nil) {
    self.selectedDate = Calendar.autoupdatingCurrent.startOfDay(for: selectedDate)
    self.toastCenter = toastCenter
  }

  var periodTitle: String {
    switch displayMode {
    case .month:
      return selectedMonthStart.formatted(.dateTime.month(.wide).year())
    case .week:
      guard let lastDate = visibleWeekDates.last else { return "" }
      return "\(selectedWeekStart.formatted(.dateTime.month(.abbreviated).day())) - \(lastDate.formatted(.dateTime.month(.abbreviated).day()))"
    case .day:
      return selectedDate.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }
  }

  var selectedDateTitle: String {
    selectedDate.formatted(.dateTime.weekday(.wide).month(.wide).day())
  }

  var selectedDateWeekdayTitle: String {
    selectedDate.formatted(.dateTime.weekday(.wide))
  }

  var selectedDateMonthDayTitle: String {
    selectedDate.formatted(.dateTime.month(.wide).day())
  }

  var selectedDateShortTitle: String {
    selectedDate.formatted(.dateTime.month(.abbreviated).day())
  }

  var weekdaySymbols: [String] {
    let symbols = calendar.shortStandaloneWeekdaySymbols
    let startIndex = calendar.firstWeekday - 1
    return Array(symbols[startIndex...]) + Array(symbols[..<startIndex])
  }

  var visibleMonthSummaries: [MealCalendarDaySummary] {
    visibleMonthDates.map { date in
      MealCalendarDaySummary(
        date: date,
        isInDisplayedMonth: isDateInDisplayedMonth(date),
        rows: rows(on: date),
        guestMealSlots: guestRows.filter { Calendar.current.isDate($0.day, inSameDayAs: date) }.map(\.mealSlot)
      )
    }
  }

  var visibleWeekSummaries: [MealCalendarDaySummary] {
    visibleWeekDates.map { date in
      MealCalendarDaySummary(
        date: date,
        isInDisplayedMonth: true,
        rows: rows(on: date),
        guestMealSlots: guestRows.filter { Calendar.current.isDate($0.day, inSameDayAs: date) }.map(\.mealSlot)
      )
    }
  }

  var selectedDayRows: [MealPlanItemRowData] {
    rows(on: selectedDate)
  }

  /// True when the grocery entry point is wired. The sheet picks a range, so a day with no
  /// recipes can still start one.
  var canAddSelectedDayToGroceries: Bool {
    onAddDayToGroceries != nil
  }

  func addSelectedDayToGroceriesButtonTapped() {
    onAddDayToGroceries?(selectedDate)
  }

  var itemRows: [MealPlanItemRowData] {
    let pendingItemRows = optimisticItemRowsByID.filter { itemID, row in
      fetchedItemRows.first { !$0.isFromMenu && $0.item.id == itemID } != row
    }
    let pendingDeletedItemIDs = optimisticDeletedItemIDs.filter { itemID in
      fetchedItemRows.contains { !$0.isFromMenu && $0.item.id == itemID }
    }
    guard !pendingItemRows.isEmpty || !pendingDeletedItemIDs.isEmpty else {
      return fetchedItemRows
    }

    var rows = fetchedItemRows.filter { row in
      guard !row.isFromMenu else { return true }
      return pendingItemRows[row.item.id] == nil
        && !pendingDeletedItemIDs.contains(row.item.id)
    }
    rows.append(contentsOf: pendingItemRows.values)
    return rows.sorted(by: areMealPlanRowsInIncreasingOrderForCalendarModel)
  }

  var availableRecipeRows: [RecipeListRowData] {
    recipeRows
      .filter { !$0.recipe.archived }
      .sorted {
        $0.recipe.title.localizedStandardCompare($1.recipe.title) == .orderedAscending
      }
  }

  func reloadAfterExternalChange() async {
    try? await $fetchedItemRows.load()
    try? await $recipeRows.load()
  }

  func selectDisplayMode(_ mode: MealCalendarDisplayMode) {
    displayMode = mode
  }

  func selectDateButtonTapped(_ date: Date) {
    selectedDate = startOfDay(date)
  }

  func previousPeriodButtonTapped() {
    moveSelectedDate(by: previousNextComponent, value: -1)
  }

  func nextPeriodButtonTapped() {
    moveSelectedDate(by: previousNextComponent, value: 1)
  }

  func todayButtonTapped() {
    selectedDate = startOfDay(now)
  }

  /// Opens the guest sheet on a meal: the one given, else the day's only occupied slot, else Dinner (ADR-0072 D4).
  func editGuests(day: Date, mealSlot: MealPlanItemSlot? = nil) {
    let day = startOfDay(day)
    let occupied = occupiedMealSlots(on: day)
    let slot = mealSlot ?? (occupied.count == 1 ? occupied[0] : .dinner)
    destination = .guestAttendance(GuestSheetModel(day: day, mealSlot: slot))
  }

  func guestsButtonTapped() { destination = .guests }

  func openGuestHistoryRecipe(_ row: MealPlanItemRowData) {
    guard let recipeID = row.recipe?.id else { return }
    let scaleContext: ScaleContext = row.menuItem.map { .menuItem($0.id) } ?? .mealPlanItem(row.item.id)
    onRecipeSelected?(RecipeDetailPresentation(recipeID: recipeID, scaleContext: scaleContext))
  }

  func guests(on day: Date, mealSlot: MealPlanItemSlot) -> [Guest] {
    guestRows.first { Calendar.current.isDate($0.day, inSameDayAs: day) && $0.mealSlot == mealSlot }?.guests ?? []
  }

  func occupiedMealSlots(on day: Date) -> [MealPlanItemSlot] {
    MealPlanItemSlot.allCases.filter { slot in
      !rows(on: day, mealSlot: slot).isEmpty || !guests(on: day, mealSlot: slot).isEmpty
    }
  }

  func addItemButtonTapped(
    kind: MealPlanItemKind = .recipe,
    mealSlot: MealPlanItemSlot = .dinner,
    recipeID: Recipe.ID? = nil
  ) {
    destination = .itemEditor(
      MealPlanItemDraftContext(
        kind: kind,
        recipeID: recipeID,
        date: startOfDay(selectedDate),
        mealSlot: mealSlot
      )
    )
  }

  func addRecipeToPlanButtonTapped(recipeID: Recipe.ID) {
    addItemButtonTapped(kind: .recipe, recipeID: recipeID)
  }

  func editButtonTapped(itemID: MealPlanItem.ID) {
    guard let row = itemRows.first(where: { $0.item.id == itemID }) else { return }
    destination = .itemEditor(
      MealPlanItemDraftContext(
        itemID: row.item.id,
        opened: row.item,
        kind: row.item.kind,
        recipeID: row.item.recipeID,
        title: row.displayTitle,
        notes: row.item.notes ?? "",
        ingredients: row.noteIngredientLines.joined(separator: "\n"),
        date: row.item.scheduledDate,
        mealSlot: row.item.mealSlot
      )
    )
  }

  func saveRecipeItemButtonTapped(
    opened: MealPlanItem? = nil,
    recipeID: Recipe.ID,
    date: Date,
    mealSlot: MealPlanItemSlot,
    notes: String
  ) -> Bool {
    do {
      let scheduledDate = startOfDay(date)
      let result = try database.write { db in
        let savedItemID: MealPlanItem.ID
        if let opened {
          try MealCalendarRepository.saveItem(opened: opened, kind: .recipe, recipeID: recipeID, title: "",
            on: scheduledDate, mealSlot: mealSlot, notes: notes, ingredients: "", openedIngredients: "",
            in: db, now: now, uuid: { uuid() })
          savedItemID = opened.id
        } else {
          savedItemID = try MealCalendarRepository.addRecipeItem(
            recipeID: recipeID,
            on: scheduledDate,
            mealSlot: mealSlot,
            notes: notes,
            in: db,
            now: now,
            uuid: { uuid() }
          )
        }
        return (savedItemID, try MealCalendarRequest().fetch(db))
      }
      applyOptimisticRows(result.1, updatedItemIDs: [result.0])
      selectedDate = scheduledDate
      if opened == nil {
        toastCenter?.postSuccess(
          MealPlanRecipeAddConfirmation(
            recipeTitle: title(forRecipe: recipeID),
            date: scheduledDate,
            mealSlot: mealSlot
          ).message
        )
      } else {
        destination = nil
      }
      return true
    } catch {
      errorMessage = String(describing: error)
      isShowingError = true
      return false
    }
  }

  func saveRecipeItemsButtonTapped(
    recipeIDs: Set<Recipe.ID>,
    date: Date,
    mealSlot: MealPlanItemSlot,
    notes: String
  ) -> Bool {
    let orderedRecipeIDs = availableRecipeRows
      .map(\.recipe.id)
      .filter { recipeIDs.contains($0) }
    guard !orderedRecipeIDs.isEmpty else {
      errorMessage = "Select at least one recipe."
      isShowingError = true
      return false
    }

    do {
      let scheduledDate = startOfDay(date)
      let result = try database.write { db in
        let itemIDs = try MealCalendarRepository.addRecipeItems(
          recipeIDs: orderedRecipeIDs,
          on: scheduledDate,
          mealSlot: mealSlot,
          notes: notes,
          in: db,
          now: now,
          uuid: { uuid() }
        )
        return (itemIDs, try MealCalendarRequest().fetch(db))
      }
      applyOptimisticRows(result.1, updatedItemIDs: Set(result.0))
      selectedDate = scheduledDate
      destination = nil
      return true
    } catch {
      errorMessage = String(describing: error)
      isShowingError = true
      return false
    }
  }

  func saveNoteItemButtonTapped(
    opened: MealPlanItem? = nil,
    openedIngredients: String = "",
    kind: MealPlanItemKind = .note,
    title: String,
    notes: String,
    ingredients: String = "",
    date: Date,
    mealSlot: MealPlanItemSlot
  ) -> Bool {
    do {
      let scheduledDate = startOfDay(date)
      let result = try database.write { db in
        let savedItemID: MealPlanItem.ID
        if let opened {
          try MealCalendarRepository.saveItem(opened: opened, kind: kind, recipeID: nil, title: title,
            on: scheduledDate, mealSlot: mealSlot, notes: notes, ingredients: ingredients,
            openedIngredients: openedIngredients, in: db, now: now, uuid: { uuid() })
          savedItemID = opened.id
        } else {
          savedItemID = try MealCalendarRepository.addNoteItem(
            title: title, notes: notes, on: scheduledDate, mealSlot: mealSlot, in: db, now: now, uuid: { uuid() })
          try NoteIngredientRepository.save(ingredients, for: .mealPlan(savedItemID), in: db, uuid: { uuid() })
        }
        return (savedItemID, try MealCalendarRequest().fetch(db))
      }
      applyOptimisticRows(result.1, updatedItemIDs: [result.0])
      selectedDate = scheduledDate
      destination = nil
      return true
    } catch {
      errorMessage = String(describing: error)
      isShowingError = true
      return false
    }
  }

  func deleteButtonTapped(itemID: MealPlanItem.ID) {
    destination = .deleteItem(itemID)
  }

  func confirmDeleteItemButtonTapped(itemID: MealPlanItem.ID) {
    destination = nil

    do {
      let updatedRows = try database.write { db in
        try MealCalendarRepository.deleteItem(itemID: itemID, in: db)
        return try MealCalendarRequest().fetch(db)
      }
      applyOptimisticRows(updatedRows, deletedItemIDs: [itemID])
    } catch {
      errorMessage = String(describing: error)
      isShowingError = true
    }
  }

  func title(for itemID: MealPlanItem.ID) -> String {
    itemRows.first { $0.item.id == itemID }?.displayTitle ?? "this item"
  }

  func title(forRecipe recipeID: Recipe.ID) -> String {
    recipeRows.first { $0.recipe.id == recipeID }?.recipe.title ?? "this recipe"
  }

  func rows(on date: Date) -> [MealPlanItemRowData] {
    let day = startOfDay(date)
    return itemRows.filter { $0.item.scheduledDate == day }
  }

  func rows(on date: Date, mealSlot: MealPlanItemSlot) -> [MealPlanItemRowData] {
    rows(on: date).filter { $0.item.mealSlot == mealSlot }
  }

  func applyActionCatalog(for chatModel: RecipeChatModel) -> [AnyChatApplyAction] {
    @Dependency(\.mealPlanComplementClient) var mealPlanComplementClient
    @Dependency(\.mealPlanMakeAheadStrategyClient) var mealPlanMakeAheadStrategyClient

    let context = chatModel.context.serialized()
    let dayTitle = selectedDateTitle
    let scheduledDate = selectedDate
    let complementAction = ChatApplyAction<MealPlanComplementPlan>(
      title: "What complements this day? -> Meal plan items",
      extractingTitle: "Finding complements...",
      reviewTitle: "Review complement",
      commitTitle: "Add to Meal Plan",
      committingTitle: "Adding to meal plan...",
      committedTitle: "Added to Meal Plan",
      extract: { selection, messages in
        try await mealPlanComplementClient(
          selection: selection,
          messages: messages,
          context: context,
          tier: chatModel.activeTier
        )
      },
      commit: { _ in
      }
    )
    let makeAheadAction = ChatApplyAction<MealPlanMakeAheadStrategy>(
      title: "Build make-ahead strategy -> Meal plan note",
      extractingTitle: "Building make-ahead strategy...",
      reviewTitle: "Review make-ahead strategy",
      commitTitle: "Add Strategy Note",
      committingTitle: "Adding strategy note...",
      committedTitle: "Added Strategy Note",
      extract: { selection, messages in
        try await mealPlanMakeAheadStrategyClient(
          selection: selection,
          messages: messages,
          context: context,
          tier: chatModel.activeTier
        )
      },
      commit: { _ in
      }
    )

    return [
      AnyChatApplyAction(complementAction) { [weak self] plan in
        plan.items.map { suggestion in
          let originalEditableText = suggestion.editableReviewText(dayTitle: dayTitle)
          return ChatApplyReviewItem(
            title: suggestion.title,
            summary: suggestion.rendered(dayTitle: dayTitle),
            editableTitle: "Complement",
            editableText: originalEditableText,
            commitTitle: complementAction.commitTitle,
            committingTitle: complementAction.committingTitle,
            committedTitle: complementAction.committedTitle,
            validateText: { suggestion.editableReviewValidationMessage($0, dayTitle: dayTitle) },
            commit: { editedText in
              let approved = editedText == originalEditableText
                ? suggestion
                : suggestion.applyingEditableReviewText(editedText, dayTitle: dayTitle)
              try self?.commitComplementSuggestion(
                approved,
                on: scheduledDate
              )
            }
          )
        }
      },
      AnyChatApplyAction(makeAheadAction) { [weak self] strategy in
        let summary = strategy.rendered().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !summary.isEmpty else { return [] }
        return [
          ChatApplyReviewItem(
            title: strategy.title,
            summary: summary,
            editableTitle: "Make-ahead strategy",
            editableText: summary,
            commitTitle: makeAheadAction.commitTitle,
            committingTitle: makeAheadAction.committingTitle,
            committedTitle: makeAheadAction.committedTitle,
            commit: { editedText in
              let approved = editedText == summary
                ? strategy
                : strategy.applyingEditableReviewText(editedText)
              try self?.commitMakeAheadStrategy(
                approved,
                on: scheduledDate
              )
            }
          )
        ]
      }
    ]
  }

  func isSelectedDate(_ date: Date) -> Bool {
    calendar.isDate(startOfDay(date), inSameDayAs: selectedDate)
  }

  func isToday(_ date: Date) -> Bool {
    calendar.isDate(startOfDay(date), inSameDayAs: now)
  }

  private var calendar: Calendar {
    Calendar.autoupdatingCurrent
  }

  private var selectedMonthStart: Date {
    let components = calendar.dateComponents([.year, .month], from: selectedDate)
    return calendar.date(from: components).map(startOfDay) ?? selectedDate
  }

  private var selectedWeekStart: Date {
    weekStart(containing: selectedDate)
  }

  private var visibleMonthDates: [Date] {
    let gridStart = weekStart(containing: selectedMonthStart)
    return (0..<42).compactMap { offset in
      calendar.date(byAdding: .day, value: offset, to: gridStart).map(startOfDay)
    }
  }

  private var visibleWeekDates: [Date] {
    (0..<7).compactMap { offset in
      calendar.date(byAdding: .day, value: offset, to: selectedWeekStart).map(startOfDay)
    }
  }

  private var previousNextComponent: Calendar.Component {
    switch displayMode {
    case .month: .month
    case .week: .weekOfYear
    case .day: .day
    }
  }

  private func moveSelectedDate(by component: Calendar.Component, value: Int) {
    guard let date = calendar.date(byAdding: component, value: value, to: selectedDate) else { return }
    selectedDate = startOfDay(date)
  }

  private func weekStart(containing date: Date) -> Date {
    let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
    return calendar.date(from: components).map(startOfDay) ?? startOfDay(date)
  }

  private func isDateInDisplayedMonth(_ date: Date) -> Bool {
    calendar.isDate(date, equalTo: selectedMonthStart, toGranularity: .month)
  }

  private func startOfDay(_ date: Date) -> Date {
    calendar.startOfDay(for: date)
  }

  private func commitComplementSuggestion(
    _ suggestion: MealPlanComplementSuggestion,
    on scheduledDate: Date
  ) throws {
    let result = try database.write { db in
      let itemID = try MealCalendarRepository.addComplementItem(
        suggestion,
        on: startOfDay(scheduledDate),
        in: db,
        now: now,
        uuid: { uuid() }
      )
      return (itemID, try MealCalendarRequest().fetch(db))
    }
    applyOptimisticRows(result.1, updatedItemIDs: [result.0])
  }

  private func commitMakeAheadStrategy(
    _ strategy: MealPlanMakeAheadStrategy,
    on scheduledDate: Date
  ) throws {
    let result = try database.write { db in
      let itemID = try MealCalendarRepository.addMakeAheadStrategyNote(
        strategy,
        on: startOfDay(scheduledDate),
        in: db,
        now: now,
        uuid: { uuid() }
      )
      return (itemID, try MealCalendarRequest().fetch(db))
    }
    applyOptimisticRows(result.1, updatedItemIDs: [result.0])
  }

  private func applyOptimisticRows(
    _ rows: [MealPlanItemRowData],
    updatedItemIDs: Set<MealPlanItem.ID> = [],
    deletedItemIDs: Set<MealPlanItem.ID> = []
  ) {
    optimisticItemRowsByID = optimisticItemRowsByID.filter { itemID, row in
      fetchedItemRows.first { !$0.isFromMenu && $0.item.id == itemID } != row
    }
    optimisticDeletedItemIDs = optimisticDeletedItemIDs.filter { itemID in
      fetchedItemRows.contains { !$0.isFromMenu && $0.item.id == itemID }
    }

    for itemID in updatedItemIDs {
      if let row = rows.first(where: { !$0.isFromMenu && $0.item.id == itemID }) {
        optimisticItemRowsByID[itemID] = row
        optimisticDeletedItemIDs.remove(itemID)
      }
    }
    for itemID in deletedItemIDs {
      optimisticItemRowsByID[itemID] = nil
      optimisticDeletedItemIDs.insert(itemID)
    }
  }
}

enum MealCalendarDisplayMode: String, CaseIterable, Identifiable {
  case month
  case week
  case day

  var id: Self { self }

  var title: String {
    switch self {
    case .month: "Month"
    case .week: "Week"
    case .day: "Day"
    }
  }
}

struct MealPlanItemDraftContext: Hashable, Sendable {
  var opened: MealPlanItem?
  var itemID: MealPlanItem.ID?
  var kind: MealPlanItemKind
  var recipeID: Recipe.ID?
  var title: String
  var notes: String
  var ingredients: String
  var date: Date
  var mealSlot: MealPlanItemSlot

  init(
    itemID: MealPlanItem.ID? = nil,
    opened: MealPlanItem? = nil,
    kind: MealPlanItemKind,
    recipeID: Recipe.ID? = nil,
    title: String = "",
    notes: String = "",
    ingredients: String = "",
    date: Date,
    mealSlot: MealPlanItemSlot
  ) {
    self.opened = opened
    self.itemID = itemID
    self.kind = kind
    self.recipeID = recipeID
    self.title = title
    self.notes = notes
    self.ingredients = ingredients
    self.date = date
    self.mealSlot = mealSlot
  }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.itemID == rhs.itemID && lhs.kind == rhs.kind && lhs.recipeID == rhs.recipeID
      && lhs.title == rhs.title && lhs.notes == rhs.notes && lhs.ingredients == rhs.ingredients
      && lhs.date == rhs.date && lhs.mealSlot == rhs.mealSlot
  }

  func hash(into hasher: inout Hasher) {
    hasher.combine(itemID)
    hasher.combine(kind)
    hasher.combine(recipeID)
    hasher.combine(title)
    hasher.combine(notes)
    hasher.combine(ingredients)
    hasher.combine(date)
    hasher.combine(mealSlot)
  }

  var isEditing: Bool {
    itemID != nil
  }

  var locksRecipeSelection: Bool {
    !isEditing && recipeID != nil
  }
}

struct MealPlanRecipeAddConfirmation: Identifiable, Hashable, Sendable {
  var recipeTitle: String
  var date: Date
  var mealSlot: MealPlanItemSlot

  var id: String {
    "\(recipeTitle)|\(date.timeIntervalSinceReferenceDate)|\(mealSlot.rawValue)"
  }

  var message: String {
    "Added \"\(recipeTitle)\" to \(mealSlot.title) on \(date.formatted(.dateTime.month(.wide).day().year()))."
  }
}

struct MealCalendarDaySummary: Identifiable, Equatable {
  var date: Date
  var isInDisplayedMonth: Bool
  var rows: [MealPlanItemRowData]
  var guestMealSlots: [MealPlanItemSlot] = []

  var id: Date { date }

  var mealSlots: [MealPlanItemSlot] {
    MealPlanItemSlot.allCases.filter { slot in
      rows.contains { $0.item.mealSlot == slot } || guestMealSlots.contains(slot)
    }
  }

  var hasGuests: Bool { !guestMealSlots.isEmpty }
}

private func areMealPlanRowsInIncreasingOrderForCalendarModel(
  _ lhs: MealPlanItemRowData,
  _ rhs: MealPlanItemRowData
) -> Bool {
  if lhs.item.scheduledDate != rhs.item.scheduledDate {
    return lhs.item.scheduledDate < rhs.item.scheduledDate
  }
  if lhs.item.mealSlot.sortOrder != rhs.item.mealSlot.sortOrder {
    return lhs.item.mealSlot.sortOrder < rhs.item.mealSlot.sortOrder
  }
  if lhs.item.sortOrder != rhs.item.sortOrder {
    return lhs.item.sortOrder < rhs.item.sortOrder
  }
  if lhs.isFromMenu != rhs.isFromMenu {
    return !lhs.isFromMenu
  }
  let titleComparison = lhs.displayTitle.localizedStandardCompare(rhs.displayTitle)
  if titleComparison != .orderedSame {
    return titleComparison == .orderedAscending
  }
  return lhs.id.rawValue < rhs.id.rawValue
}

extension MealCalendarModel {
  func reorderItems(_ ids: [MealPlanItemRowID], slot: MealPlanItemSlot, before: MealPlanItemRowID?) {
    let rows = selectedDayRows
    let moved = ids.compactMap { id in rows.first { $0.id == id && !$0.isFromMenu }?.item.id }
    guard moved.count == ids.count else { return }
    let target = before.flatMap { id -> MealPlanItem.ID? in
      guard let index = rows.firstIndex(where: { $0.id == id }) else { return nil }
      return rows[index...].first { !$0.isFromMenu && $0.item.mealSlot == slot && !moved.contains($0.item.id) }?.item.id
    }
    do {
      try database.write { db in
        try MealCalendarRepository.reorderItems(
          itemIDs: moved, destinationDay: selectedDate, destinationSlot: slot, before: target, in: db, now: now
        )
      }
    } catch {
      errorMessage = String(describing: error)
      isShowingError = true
    }
  }

  func isOnGroceryList(_ row: MealPlanItemRowData) -> Bool {
    groceryCoverage.contains(row)
  }

}
