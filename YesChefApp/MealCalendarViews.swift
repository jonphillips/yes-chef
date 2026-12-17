import LLMHandoffUI
import SwiftUI
import UIKit
import YesChefCore

struct MealCalendarWorkspaceView: View {
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  let model: MealCalendarModel
  var onMenuSelected: ((CoreMenu.ID) -> Void)?
  var onRecipeSelected: ((RecipeDetailPresentation) -> Void)?
  var onCookSessionRequested: ((CookSessionPresentation) -> Void)?
  var isFocusActive = false
  var focusButtonTapped: (() -> Void)?
  @State private var chatModel: RecipeChatModel?
  @State private var handoffTransport = HandoffInAppTransport()

  var body: some View {
    calendarContent
    .recipeChatInspector(
      chatModel: $chatModel,
      isEnabled: isChatInspectorEnabled
    ) { panelModel in
      .calendarWorkspaceInspector(
        content: .init(applyActions: model.applyActionCatalog(for: panelModel)),
        onDismiss: { chatModel = nil }
      )
    }
    .sheet(item: isChatInspectorEnabled ? .constant(nil) : $chatModel) { panelModel in
      NavigationStack {
        RecipeChatPanel(
          chatModel: panelModel,
          surface: .calendarCompactSheet(
            content: .init(applyActions: model.applyActionCatalog(for: panelModel)),
            onDismiss: { chatModel = nil }
          )
        )
      }
    }
    .onAppear { handoffTransport.toastCenter = model.toastCenter }
    .onAppear { model.onRecipeSelected = onRecipeSelected }
    // Inside the calendar tab's NavigationStack: a navigationDestination above the stack is ignored.
    .navigationDestination(isPresented: Binding(
      get: { if case .guests? = model.destination { true } else { false } },
      set: { if !$0, case .guests? = model.destination { model.destination = nil } }
    )) { GuestsView(calendarModel: model) }
    .handoffTransportAlert(handoffTransport)
    .onChange(of: mealPlanChatContext) { _, context in
      chatModel?.updateContext(context)
    }
    .navigationTitle("Meal Calendar")
    .toolbar {
      ToolbarItemGroup(placement: .topBarLeading) {
        if horizontalSizeClass != .compact, let focusButtonTapped {
          FocusToolbarButton(isActive: isFocusActive, action: focusButtonTapped)
        }
      }
      MealCalendarNavigationToolbar(
        model: model,
        chatButtonTapped: chatButtonTapped,
        handoffTransport: handoffTransport,
        isChatOpen: chatModel != nil
      )
    }
  }

  private var calendarContent: some View {
    GeometryReader { geometry in
      if geometry.size.width >= 840 && model.displayMode != .day {
        MealCalendarWideWorkspace(
          model: model,
          agendaWidth: agendaWidth(for: geometry.size.width),
          weekCellMinHeight: weekCellHeight(for: geometry.size.height),
          onMenuSelected: onMenuSelected,
          onRecipeSelected: onRecipeSelected,
          onCookSessionRequested: onCookSessionRequested
        )
      } else {
        MealCalendarStackedContent(
          model: model,
          showsSelectedDayAgenda: true,
          monthCellMinHeight: 104,
          weekCellMinHeight: 260,
          maxContentWidth: 1120,
          onMenuSelected: onMenuSelected,
          onRecipeSelected: onRecipeSelected,
          onCookSessionRequested: onCookSessionRequested
        )
      }
    }
  }

  private var mealPlanChatContext: RecipeChatContext {
    .mealPlan(
      MealPlanChatContext(
        title: model.selectedDateTitle,
        subjectDate: model.selectedDate,
        rows: model.selectedDayRows
      )
    )
  }

  private var isChatInspectorEnabled: Bool {
    WideLayout.isEnabled(horizontalSizeClass: horizontalSizeClass)
  }

  private func chatButtonTapped() {
    if chatModel != nil {
      chatModel = nil
    } else {
      chatModel = RecipeChatModel(context: mealPlanChatContext)
    }
  }

  private func agendaWidth(for workspaceWidth: CGFloat) -> CGFloat {
    let baselineWidth = min(max(workspaceWidth * 0.34, 360), 460)
    return baselineWidth * 0.85
  }

  private func weekCellHeight(for workspaceHeight: CGFloat) -> CGFloat {
    min(max(workspaceHeight - 210, 320), 520)
  }
}

private struct MealCalendarWideWorkspace: View {
  let model: MealCalendarModel
  let agendaWidth: CGFloat
  let weekCellMinHeight: CGFloat
  var onMenuSelected: ((CoreMenu.ID) -> Void)?
  var onRecipeSelected: ((RecipeDetailPresentation) -> Void)?
  var onCookSessionRequested: ((CookSessionPresentation) -> Void)?

  var body: some View {
    HStack(spacing: 0) {
      MealCalendarStackedContent(
        model: model,
        showsSelectedDayAgenda: false,
        monthCellMinHeight: 118,
        weekCellMinHeight: weekCellMinHeight,
        maxContentWidth: nil,
        onMenuSelected: onMenuSelected,
        onRecipeSelected: onRecipeSelected,
        onCookSessionRequested: onCookSessionRequested
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      Divider()

      MealCalendarAgendaRail(
        model: model,
        onMenuSelected: onMenuSelected,
        onRecipeSelected: onRecipeSelected,
        onCookSessionRequested: onCookSessionRequested
      )
        .frame(width: agendaWidth)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

private struct MealCalendarStackedContent: View {
  let model: MealCalendarModel
  var showsSelectedDayAgenda: Bool
  var monthCellMinHeight: CGFloat
  var weekCellMinHeight: CGFloat
  var maxContentWidth: CGFloat?
  var onMenuSelected: ((CoreMenu.ID) -> Void)?
  var onRecipeSelected: ((RecipeDetailPresentation) -> Void)?
  var onCookSessionRequested: ((CookSessionPresentation) -> Void)?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        MealCalendarToolbar(model: model)

        MealCalendarCalendarBody(
          model: model,
          monthCellMinHeight: monthCellMinHeight,
          weekCellMinHeight: weekCellMinHeight,
          onMenuSelected: onMenuSelected,
          onRecipeSelected: onRecipeSelected,
          onCookSessionRequested: onCookSessionRequested
        )

        if showsSelectedDayAgenda, model.displayMode != .day {
          Divider()
          MealCalendarDayAgendaView(
            model: model,
            showsHeader: true,
            onMenuSelected: onMenuSelected,
            onRecipeSelected: onRecipeSelected,
            onCookSessionRequested: onCookSessionRequested
          )
        }
      }
      .padding()
      .frame(maxWidth: maxContentWidth, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .swipeActionsContainer()
  }
}

private struct MealCalendarCalendarBody: View {
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  let model: MealCalendarModel
  var monthCellMinHeight: CGFloat
  var weekCellMinHeight: CGFloat
  var onMenuSelected: ((CoreMenu.ID) -> Void)?
  var onRecipeSelected: ((RecipeDetailPresentation) -> Void)?
  var onCookSessionRequested: ((CookSessionPresentation) -> Void)?

  var body: some View {
    switch model.displayMode {
    case .month:
      MealCalendarMonthGrid(model: model, cellMinHeight: monthCellMinHeight)
    case .week:
      // The 7-across week grid needs ~552pt and can't tap through to a recipe.
      // On compact width it overflows the phone, so fall back to a vertical day
      // list that reuses the agenda rows (which already carry onRecipeSelected).
      if horizontalSizeClass == .compact {
        MealCalendarWeekList(
          model: model,
          onMenuSelected: onMenuSelected,
          onRecipeSelected: onRecipeSelected
        )
      } else {
        MealCalendarWeekGrid(model: model, cellMinHeight: weekCellMinHeight)
      }
    case .day:
      MealCalendarDayAgendaView(
        model: model,
        showsHeader: true,
        onMenuSelected: onMenuSelected,
        onRecipeSelected: onRecipeSelected,
        onCookSessionRequested: onCookSessionRequested
      )
    }
  }
}

private struct MealCalendarAgendaRail: View {
  let model: MealCalendarModel
  var onMenuSelected: ((CoreMenu.ID) -> Void)?
  var onRecipeSelected: ((RecipeDetailPresentation) -> Void)?
  var onCookSessionRequested: ((CookSessionPresentation) -> Void)?

  var body: some View {
    ScrollView {
      MealCalendarDayAgendaView(
        model: model,
        showsHeader: true,
        onMenuSelected: onMenuSelected,
        onRecipeSelected: onRecipeSelected,
        onCookSessionRequested: onCookSessionRequested
      )
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .swipeActionsContainer()
    .background(.background)
  }
}

private struct MealCalendarNavigationToolbar: ToolbarContent {
  let model: MealCalendarModel
  let chatButtonTapped: () -> Void
  let handoffTransport: HandoffInAppTransport
  var isChatOpen: Bool

  var body: some ToolbarContent {
    ToolbarItemGroup(placement: .primaryAction) {
      Button {
        model.todayButtonTapped()
      } label: {
        Label("Today", systemImage: "calendar.badge.clock")
      }
      Button { model.guestsButtonTapped() } label: {
        Label("Guests", symbol: .guest)
      }
      HandoffMenu(
        paste: { performHandoff(paste: true) },
        isAskActive: Binding(
          get: { isChatOpen },
          set: { if $0 != isChatOpen { chatButtonTapped() } }
        )
      ) {
        Button("Make-ahead") { performHandoff(paste: false) }
        Button("Complement") { performHandoff(paste: false, complement: true) }
      }
      Menu {
        Button {
          model.addItemButtonTapped(kind: .recipe)
        } label: {
          Label("Recipe", symbol: MealPlanItemKind.recipe.symbol)
        }
        Button {
          model.addItemButtonTapped(kind: .note)
        } label: {
          Label("Note", symbol: MealPlanItemKind.note.symbol)
        }
        Button { model.editGuests(day: model.selectedDate) } label: {
          Label("Guests…", symbol: .guest)
        }
      } label: {
        Label("Add", systemImage: "plus")
      }
    }
  }

  private func performHandoff(paste: Bool, complement: Bool = false) {
    guard let sources = HandoffExportSource.mealPlanSources(on: model.selectedDate, rows: model.selectedDayRows) else {
      handoffTransport.errorMessage = "No meals on this day to hand off."
      handoffTransport.isShowingError = true
      return
    }
    let source = complement ? sources.complement : sources.makeAhead
    if paste {
      let results = UIPasteboard.general.string.map { [$0] } ?? []
      Task { await handoffTransport.pastedResultsReceived(results, source: source) }
    } else {
      Task { await handoffTransport.copyPrompt(for: source) }
    }
  }
}

struct MealCalendarDayAgendaView: View {
  let model: MealCalendarModel
  var showsHeader: Bool
  var onMenuSelected: ((CoreMenu.ID) -> Void)?
  var onRecipeSelected: ((RecipeDetailPresentation) -> Void)?
  var onCookSessionRequested: ((CookSessionPresentation) -> Void)?

  private var occupiedMealSlots: [MealPlanItemSlot] {
    model.occupiedMealSlots(on: model.selectedDate)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if showsHeader {
        MealCalendarDayHeader(
          model: model,
          cookSession: cookSessionAction
        )
      }

      if model.selectedDayRows.isEmpty && occupiedMealSlots.isEmpty {
        ContentUnavailableView {
          Label("No Meals Scheduled", symbol: .plan)
        } description: {
          Text("Add a recipe or note to \(model.selectedDateShortTitle).")
        } actions: {
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
              addRecipeButton
              addNoteButton
            }

            VStack(spacing: 8) {
              addRecipeButton
              addNoteButton
            }
          }
        }
        .frame(maxWidth: .infinity, minHeight: 220)
      } else {
        VStack(alignment: .leading, spacing: 18) {
          ForEach(occupiedMealSlots, id: \.self) { mealSlot in
            MealPlanSlotSection(
              model: model,
              mealSlot: mealSlot,
              day: model.selectedDate,
              rows: model.rows(on: model.selectedDate, mealSlot: mealSlot),
              isReorderable: true,
              onMenuSelected: onMenuSelected,
              onRecipeSelected: onRecipeSelected
            )
          }
        }
        .reorderContainer(for: MealPlanItemRowData.self, in: MealPlanItemSlot.self) { difference in
          let before: MealPlanItemRowID? = switch difference.destination.position {
          case let .before(id): id
          case .end: nil
          }
          model.reorderItems(difference.sources, slot: difference.destination.collectionID, before: before)
        }
      }
    }
  }

  private var cookSessionPresentation: CookSessionPresentation? {
    CookSessionPresentation(plannerTitle: model.selectedDateTitle, rows: model.selectedDayRows)
  }

  private var addRecipeButton: some View {
    Button {
      model.addItemButtonTapped(kind: .recipe)
    } label: {
      Label("Add Recipe", symbol: MealPlanItemKind.recipe.symbol)
    }
    .buttonStyle(.borderedProminent)
  }

  private var addNoteButton: some View {
    Button {
      model.addItemButtonTapped(kind: .note)
    } label: {
      Label("Add Note", symbol: MealPlanItemKind.note.symbol)
    }
    .buttonStyle(.bordered)
  }

  private var cookSessionAction: (() -> Void)? {
    guard cookSessionPresentation != nil else { return nil }
    return cookSessionButtonTapped
  }

  private func cookSessionButtonTapped() {
    guard let cookSessionPresentation else { return }
    onCookSessionRequested?(cookSessionPresentation)
  }

}

struct MealPlanItemEditorView: View {
  @Environment(\.dismiss) private var dismiss
  @State private var kind: MealPlanItemKind
  @State private var scheduledDate: Date
  @State private var mealSlot: MealPlanItemSlot
  @State private var selectedRecipeIDs: Set<Recipe.ID>
  @State private var noteTitle = ""
  @State private var notes = ""
  @State private var recipeSearchText = ""

  let model: MealCalendarModel
  private let context: MealPlanItemDraftContext

  init(model: MealCalendarModel, context: MealPlanItemDraftContext) {
    self.model = model
    self.context = context
    let initialKind = context.kind == .reservation ? MealPlanItemKind.note : context.kind
    _kind = State(wrappedValue: initialKind)
    _scheduledDate = State(wrappedValue: context.date)
    _mealSlot = State(wrappedValue: context.mealSlot)
    _selectedRecipeIDs = State(wrappedValue: Set([context.recipeID].compactMap(\.self)))
    _noteTitle = State(wrappedValue: context.title)
    _notes = State(wrappedValue: context.notes)
  }

  private var filteredRecipeRows: [RecipeListRowData] {
    let query = recipeSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else { return model.availableRecipeRows }
    return model.availableRecipeRows.filter { row in
      RecipeSearchMatcher.matches(
        query: query,
        in: [row.recipe.title, row.recipe.subtitle, row.recipe.summary]
          .compactMap(\.self) + row.categoryNames
      )
    }
  }

  private var isSaveDisabled: Bool {
    switch kind {
    case .recipe:
      selectedRecipeIDs.isEmpty
    case .note, .reservation:
      noteTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
  }

  private var allowsMultipleRecipeSelection: Bool {
    !context.isEditing && !context.locksRecipeSelection
  }

  private var selectedRecipeRow: RecipeListRowData? {
    guard let recipeID = context.recipeID else { return nil }
    return model.availableRecipeRows.first { $0.recipe.id == recipeID }
  }

  var body: some View {
    Form {
      Section("What") {
        Picker("Type", selection: $kind) {
          Text(MealPlanItemKind.recipe.title)
            .tag(MealPlanItemKind.recipe)
          Text(MealPlanItemKind.note.title)
            .tag(MealPlanItemKind.note)
        }
        .pickerStyle(.segmented)
      }

      Section("When") {
        DatePicker("Date", selection: $scheduledDate, displayedComponents: .date)

        Picker("Meal", selection: $mealSlot) {
          ForEach(MealPlanItemSlot.allCases, id: \.self) { mealSlot in
            Label(mealSlot.title, systemImage: mealSlot.systemImage)
              .tag(mealSlot)
          }
        }
      }

      switch kind {
      case .recipe:
        Section("Recipe") {
          if context.locksRecipeSelection, let selectedRecipeRow {
            MealPlanRecipeSelectionRow(
              row: selectedRecipeRow,
              isSelected: true,
              allowsMultipleSelection: false
            )
          } else if context.locksRecipeSelection {
            ContentUnavailableView {
              Label("Recipe Not Found", symbol: .recipe)
            }
          } else if model.availableRecipeRows.isEmpty {
            ContentUnavailableView {
              Label("No Recipes", symbol: .recipe)
            }
          } else {
            StackedTextField(title: "Find Recipes", text: $recipeSearchText)
              .textInputAutocapitalization(.never)

            if filteredRecipeRows.isEmpty {
              ContentUnavailableView.search(text: recipeSearchText)
            } else {
              ForEach(filteredRecipeRows) { row in
                Button {
                  recipeSelectionButtonTapped(row.recipe.id)
                } label: {
                  MealPlanRecipeSelectionRow(
                    row: row,
                    isSelected: selectedRecipeIDs.contains(row.recipe.id),
                    allowsMultipleSelection: allowsMultipleRecipeSelection
                  )
                }
                .foregroundStyle(.primary)
              }
            }
          }
        }

        Section("Notes") {
          StackedTextEditor(
            title: "Serving Notes",
            text: $notes,
            minHeight: 80
          )
        }
      case .note, .reservation:
        Section("Note") {
          StackedTextField(title: "Title", text: $noteTitle, prompt: "Leftovers, guests, prep reminder")
          StackedTextEditor(
            title: "Details",
            text: $notes,
            minHeight: 120
          )
        }
      }
    }
    .navigationTitle(context.isEditing ? "Edit Meal" : "Add Meal")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Cancel") {
          dismiss()
        }
      }
      ToolbarItem(placement: .confirmationAction) {
        Button("Save") {
          saveButtonTapped()
        }
        .disabled(isSaveDisabled)
      }
    }
  }

  private func saveButtonTapped() {
    switch kind {
    case .recipe:
      if context.locksRecipeSelection {
        guard let recipeID = context.recipeID else { return }
        if model.saveRecipeItemButtonTapped(
          recipeID: recipeID,
          date: scheduledDate,
          mealSlot: mealSlot,
          notes: notes
        ) {
          dismiss()
        }
      } else if context.isEditing {
        guard let selectedRecipeID = selectedRecipeIDs.first else { return }
        if model.saveRecipeItemButtonTapped(
          itemID: context.itemID,
          recipeID: selectedRecipeID,
          date: scheduledDate,
          mealSlot: mealSlot,
          notes: notes
        ) {
          dismiss()
        }
      } else {
        if model.saveRecipeItemsButtonTapped(
          recipeIDs: selectedRecipeIDs,
          date: scheduledDate,
          mealSlot: mealSlot,
          notes: notes
        ) {
          dismiss()
        }
      }
    case .note, .reservation:
      if model.saveNoteItemButtonTapped(
        itemID: context.itemID,
        title: noteTitle,
        notes: notes,
        date: scheduledDate,
        mealSlot: mealSlot
      ) {
        dismiss()
      }
    }
  }

  private func recipeSelectionButtonTapped(_ recipeID: Recipe.ID) {
    if allowsMultipleRecipeSelection {
      if selectedRecipeIDs.contains(recipeID) {
        selectedRecipeIDs.remove(recipeID)
      } else {
        selectedRecipeIDs.insert(recipeID)
      }
    } else {
      selectedRecipeIDs = [recipeID]
    }
  }
}

private struct MealCalendarToolbar: View {
  let model: MealCalendarModel

  var body: some View {
    @Bindable var model = model

    VStack(alignment: .leading, spacing: 12) {
      Picker("Calendar View", selection: $model.displayMode) {
        ForEach(MealCalendarDisplayMode.allCases) { mode in
          Text(mode.title)
            .tag(mode)
        }
      }
      .pickerStyle(.segmented)

      HStack(spacing: 12) {
        Button {
          model.previousPeriodButtonTapped()
        } label: {
          Label("Previous", systemImage: "chevron.left")
            .labelStyle(.iconOnly)
        }
        .accessibilityLabel("Previous \(model.displayMode.title)")

        Text(model.periodTitle)
          .font(.title2.weight(.semibold))
          .frame(maxWidth: .infinity)
          .lineLimit(1)
          .minimumScaleFactor(0.75)

        Button {
          model.nextPeriodButtonTapped()
        } label: {
          Label("Next", systemImage: "chevron.right")
            .labelStyle(.iconOnly)
        }
        .accessibilityLabel("Next \(model.displayMode.title)")
      }
    }
  }
}

private struct MealCalendarMonthGrid: View {
  let model: MealCalendarModel
  var cellMinHeight: CGFloat

  private var columns: [GridItem] {
    Array(repeating: GridItem(.flexible(minimum: 36), spacing: 6), count: 7)
  }

  var body: some View {
    VStack(spacing: 8) {
      LazyVGrid(columns: columns, spacing: 6) {
        ForEach(model.weekdaySymbols, id: \.self) { weekday in
          Text(weekday)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
        }
      }

      LazyVGrid(columns: columns, spacing: 6) {
        ForEach(model.visibleMonthSummaries) { summary in
          MealCalendarMonthCell(
            summary: summary,
            isSelected: model.isSelectedDate(summary.date),
            isToday: model.isToday(summary.date),
            minHeight: cellMinHeight
          ) {
            model.selectDateButtonTapped(summary.date)
          }
        }
      }
    }
  }
}

private struct MealCalendarWeekGrid: View {
  let model: MealCalendarModel
  var cellMinHeight: CGFloat

  private var columns: [GridItem] {
    Array(repeating: GridItem(.flexible(minimum: 72), spacing: 8), count: 7)
  }

  var body: some View {
    LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
      ForEach(model.visibleWeekSummaries) { summary in
          MealCalendarWeekCell(
            summary: summary,
            isSelected: model.isSelectedDate(summary.date),
            isToday: model.isToday(summary.date),
            minHeight: cellMinHeight,
            toastCenter: model.toastCenter
          ) {
            model.selectDateButtonTapped(summary.date)
          }
      }
    }
  }
}

private struct MealCalendarWeekList: View {
  let model: MealCalendarModel
  var onMenuSelected: ((CoreMenu.ID) -> Void)?
  var onRecipeSelected: ((RecipeDetailPresentation) -> Void)?

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      ForEach(model.visibleWeekSummaries) { summary in
        MealCalendarWeekDaySection(
          model: model,
          summary: summary,
          onMenuSelected: onMenuSelected,
          onRecipeSelected: onRecipeSelected
        )
      }
    }
  }
}

private struct MealCalendarWeekDaySection: View {
  let model: MealCalendarModel
  let summary: MealCalendarDaySummary
  var onMenuSelected: ((CoreMenu.ID) -> Void)?
  var onRecipeSelected: ((RecipeDetailPresentation) -> Void)?

  private var isToday: Bool { model.isToday(summary.date) }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Button {
        model.selectDateButtonTapped(summary.date)
      } label: {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(summary.date, format: .dateTime.weekday(.wide))
            .font(.title3.weight(.semibold))
            .foregroundStyle(isToday ? Color.accentColor : Color.primary)
          Text(summary.date, format: .dateTime.month(.abbreviated).day())
            .font(.subheadline)
            .foregroundStyle(.secondary)
          Spacer(minLength: 0)
        }
        .contentShape(.rect)
      }
      .buttonStyle(.plain)

      if summary.mealSlots.isEmpty {
        Text("No meals scheduled")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      } else {
        ForEach(summary.mealSlots, id: \.self) { mealSlot in
          MealPlanSlotSection(
            model: model,
            mealSlot: mealSlot,
            day: summary.date,
            rows: summary.rows.filter { $0.item.mealSlot == mealSlot },
            onMenuSelected: onMenuSelected,
            onRecipeSelected: onRecipeSelected
          )
        }
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(summary.date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
  }
}

private struct MealCalendarMonthCell: View {
  let summary: MealCalendarDaySummary
  let isSelected: Bool
  let isToday: Bool
  let minHeight: CGFloat
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          Text(summary.date, format: .dateTime.day())
            .font(.callout.weight(isToday ? .bold : .medium))
            .foregroundStyle(isToday ? Color.accentColor : Color.primary)
          Spacer(minLength: 0)
          if summary.hasGuests { Image(symbol: .guest).font(.caption2).foregroundStyle(.secondary) }
        }

        ForEach(summary.rows.prefix(3)) { row in
          MealCalendarChip(row: row)
        }

        if summary.rows.count > 3 {
          Text("+\(summary.rows.count - 3) more")
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
        }

        Spacer(minLength: 0)
      }
      .padding(6)
      .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
      .opacity(summary.isInDisplayedMonth ? 1 : 0.42)
      .background(isSelected ? Color.accentColor.opacity(0.12) : Color(uiColor: .secondarySystemGroupedBackground))
      .clipShape(.rect(cornerRadius: 8))
      .overlay {
        RoundedRectangle(cornerRadius: 8)
          .stroke(isSelected ? Color.accentColor : Color(uiColor: .separator), lineWidth: isSelected ? 1.5 : 0.5)
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(accessibilityLabel)
  }

  private var accessibilityLabel: String {
    let mealCount = summary.rows.count == 1 ? "1 item" : "\(summary.rows.count) items"
    return "\(summary.date.formatted(.dateTime.weekday(.wide).month(.wide).day())), \(mealCount)"
  }
}

private struct MealCalendarWeekCell: View {
  let summary: MealCalendarDaySummary
  let isSelected: Bool
  let isToday: Bool
  let minHeight: CGFloat
  let toastCenter: AppToastCenter?
  let action: () -> Void
  @State private var handoffTransport = HandoffInAppTransport()

  private var handoffSources: HandoffExportSource.MealPlanSources? {
    HandoffExportSource.mealPlanSources(on: summary.date, rows: summary.rows)
  }

  var body: some View {
    ZStack(alignment: .topTrailing) {
      Button(action: action) {
        VStack(alignment: .leading, spacing: 8) {
          HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
              Text(summary.date, format: .dateTime.weekday(.abbreviated))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
              Text(summary.date, format: .dateTime.day())
                .font(.title3.weight(.bold))
                .foregroundStyle(isToday ? Color.accentColor : Color.primary)
            }
            Spacer(minLength: handoffSources == nil ? 0 : 32)
            if summary.hasGuests { Image(symbol: .guest).font(.caption).foregroundStyle(.secondary) }
          }

          if summary.rows.isEmpty {
            Text("Open")
              .font(.caption)
              .foregroundStyle(.secondary)
          } else {
            ForEach(summary.rows.prefix(5)) { row in
              MealCalendarChip(row: row, titleLineLimit: 3)
            }
          }

          Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
        .background(isSelected ? Color.accentColor.opacity(0.12) : Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: 8))
        .overlay {
          RoundedRectangle(cornerRadius: 8)
            .stroke(isSelected ? Color.accentColor : Color(uiColor: .separator), lineWidth: isSelected ? 1.5 : 0.5)
        }
      }
      .buttonStyle(.plain)

      if let sources = handoffSources {
        Menu {
          HandoffMenuActions(
            handoffSource: sources.makeAhead,
            complementHandoffSource: sources.complement,
            transport: handoffTransport,
            prepLabel: "Hand off · Make-ahead",
            pastePrepLabel: "Paste · Make-ahead",
            complementLabel: "Hand off · Complement",
            pasteComplementLabel: "Paste · Complement"
          )
        } label: {
          Label("Hand off", systemImage: HandoffSymbol.handOff)
        }
        .padding(8)
        .accessibilityLabel("Hand off actions for \(summary.date.formatted(.dateTime.weekday(.wide).month(.wide).day()))")
      }
    }
    .handoffTransportAlert(handoffTransport)
    .onAppear { handoffTransport.toastCenter = toastCenter }
  }
}

private struct MealCalendarChip: View {
  let row: MealPlanItemRowData
  var titleLineLimit = 1

  var body: some View {
    Label {
      Text(row.displayTitle)
        .lineLimit(titleLineLimit)
        .fixedSize(horizontal: false, vertical: true)
    } icon: {
      Image(symbol: row.isFromMenu ? .menu : row.item.kind.symbol)
    }
    .font(.caption2.weight(.medium))
    .labelStyle(.titleAndIcon)
    .foregroundStyle(.primary)
    .padding(.horizontal, 5)
    .padding(.vertical, 3)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      row.isFromMenu
        ? Color(uiColor: .tertiarySystemFill)
        : Color.accentColor.opacity(row.item.kind == .recipe ? 0.12 : 0.08)
    )
    .clipShape(.rect(cornerRadius: 5))
  }
}

private extension CookSessionPresentation {
  init?(plannerTitle: String, rows: [MealPlanItemRowData]) {
    let items = rows.compactMap(CookSessionItem.init(mealPlanRow:))
    guard !items.isEmpty else { return nil }
    self.init(title: plannerTitle, items: items)
  }
}

private extension CookSessionItem {
  init?(mealPlanRow row: MealPlanItemRowData) {
    guard row.item.kind == .recipe, let recipeID = row.recipe?.id else { return nil }
    self.init(
      recipeID: recipeID,
      scaleContext: row.menuItem.map { .menuItem($0.id) } ?? .mealPlanItem(row.item.id),
      title: row.displayTitle
    )
  }
}

private struct MealPlanSlotSection: View {
  let model: MealCalendarModel
  let mealSlot: MealPlanItemSlot
  var day: Date
  let rows: [MealPlanItemRowData]
  var isReorderable = false
  var onMenuSelected: ((CoreMenu.ID) -> Void)?
  var onRecipeSelected: ((RecipeDetailPresentation) -> Void)?

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label(mealSlot.title, systemImage: mealSlot.systemImage)
        .font(.title3.weight(.semibold))

      let guests = model.guests(on: day, mealSlot: mealSlot)
      if !guests.isEmpty {
        Button { model.editGuests(day: day, mealSlot: mealSlot) } label: {
          Label("With \(guests.map(\.name).joined(separator: ", "))", symbol: .guest)
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
      }

      VStack(spacing: 0) {
        if isReorderable {
          let parts = MealPlanItemRowData.partitionForDayAgenda(rows)
          let lastID = parts.menu.last?.id ?? parts.loose.last?.id
          ForEach(parts.loose) { row in
            rowContent(row, lastID: lastID)
          }
          .reorderable(collectionID: mealSlot)

          ForEach(parts.menu) { row in
            rowContent(row, lastID: lastID)
          }
        } else {
          ForEach(rows) { row in
            rowContent(row, lastID: rows.last?.id)
          }
        }
      }
      .background(.background)
      .clipShape(.rect(cornerRadius: 8))
      .overlay {
        RoundedRectangle(cornerRadius: 8)
          .stroke(.quaternary)
      }
    }
  }

  private func rowContent(_ row: MealPlanItemRowData, lastID: MealPlanItemRowID?) -> some View {
    MealPlanItemRowView(
      row: row,
      isOnGroceryList: model.isOnGroceryList(row),
      editAction: row.isFromMenu ? nil : { model.editButtonTapped(itemID: row.item.id) },
      deleteAction: row.isFromMenu ? nil : { model.deleteButtonTapped(itemID: row.item.id) },
      sourceAction: sourceAction(for: row),
      primaryAction: recipeAction(for: row)
    )
    .overlay(alignment: .bottom) {
      if row.id != lastID {
        Divider().padding(.leading, 72)
      }
    }
  }

  private func recipeAction(for row: MealPlanItemRowData) -> (() -> Void)? {
    guard let recipeID = row.recipe?.id, let onRecipeSelected else { return nil }
    return {
      onRecipeSelected(
        RecipeDetailPresentation(
          recipeID: recipeID,
          scaleContext: scaleContext(for: row)
        )
      )
    }
  }

  private func scaleContext(for row: MealPlanItemRowData) -> ScaleContext {
    if let menuItem = row.menuItem {
      return .menuItem(menuItem.id)
    }
    return .mealPlanItem(row.item.id)
  }

  private func sourceAction(for row: MealPlanItemRowData) -> (() -> Void)? {
    guard let menuID = row.menu?.id, let onMenuSelected else { return nil }
    return {
      onMenuSelected(menuID)
    }
  }
}
