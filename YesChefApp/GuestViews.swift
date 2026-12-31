import Dependencies
import Observation
import SQLiteData
import SwiftUI
import YesChefCore

@Observable
@MainActor
final class GuestSheetModel: Identifiable {
  @ObservationIgnored @Dependency(\.defaultDatabase) private var database
  @ObservationIgnored @Dependency(\.date.now) private var now
  @ObservationIgnored @Dependency(\.uuid) private var uuid
  @ObservationIgnored @Fetch(GuestListRequest(), animation: .default) private var guests: [GuestListRow] = []
  @ObservationIgnored @Fetch(MealGuestsRequest(), animation: .default) private var meals: [MealGuestsRow] = []

  let day: Date
  let id = UUID()
  var mealSlot: MealPlanItemSlot
  var search = ""
  var selectedGuestIDs: Set<Guest.ID>
  private(set) var openedGuestIDs: Set<Guest.ID> = []
  var errorMessage: String?
  var isDismissed = false

  init(day: Date, mealSlot: MealPlanItemSlot = .dinner) {
    self.day = Calendar.current.startOfDay(for: day)
    self.mealSlot = mealSlot
    self.selectedGuestIDs = []
  }

  var trimmedSearch: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

  var matchingGuests: [GuestListRow] {
    let query = GuestRepository.normalizedName(search)
    return guests.filter { query.isEmpty || GuestRepository.normalizedName($0.guest.name).contains(query) }
  }

  var selectedGuests: [GuestListRow] {
    guests.filter { selectedGuestIDs.contains($0.id) }
  }

  var exactGuestExists: Bool {
    let query = GuestRepository.normalizedName(search)
    return !query.isEmpty && guests.contains { GuestRepository.normalizedName($0.guest.name) == query }
  }

  func selectMeal(_ slot: MealPlanItemSlot) {
    mealSlot = slot
    let meal = meals.first { Calendar.current.isDate($0.day, inSameDayAs: day) && $0.mealSlot == slot }
    selectedGuestIDs = Set(meal?.guests.map(\.id) ?? [])
    openedGuestIDs = selectedGuestIDs
  }

  func load() async {
    try? await $guests.load()
    try? await $meals.load()
    selectMeal(mealSlot)
  }

  func addTypedGuest() {
    do {
      let (id, merged) = try database.write { db in
        let merged = try GuestRepository.convergeDuplicateNames(in: db, now: now)
        let id = try GuestRepository.addGuest(named: search, in: db, now: now, uuid: { uuid() })
        return (id, merged)
      }
      selectedGuestIDs = Set(selectedGuestIDs.map { merged[$0] ?? $0 })
      openedGuestIDs = Set(openedGuestIDs.map { merged[$0] ?? $0 })
      selectedGuestIDs.insert(id)
      search = ""
      errorMessage = nil
    } catch { errorMessage = String(describing: error) }
  }

  func toggle(_ id: Guest.ID) {
    if selectedGuestIDs.contains(id) { selectedGuestIDs.remove(id) }
    else { selectedGuestIDs.insert(id) }
  }

  func save() {
    do {
      try database.write { try GuestRepository.setGuests(selectedGuestIDs, openedWith: openedGuestIDs, day: day, mealSlot: mealSlot, in: $0, now: now) }
      isDismissed = true
    } catch { errorMessage = String(describing: error) }
  }
}

struct GuestSheet: View {
  @Environment(\.dismiss) private var dismiss
  @Bindable var model: GuestSheetModel

  var body: some View {
    List {
      Picker("Meal", selection: Binding(get: { model.mealSlot }, set: model.selectMeal)) {
        ForEach(MealPlanItemSlot.allCases, id: \.self) { Text($0.title).tag($0) }
      }
      if !model.selectedGuestIDs.isEmpty {
        Section("Going") {
          ScrollView(.horizontal) {
            HStack(spacing: 8) {
              ForEach(model.selectedGuests) { row in
                HStack(spacing: 6) {
                  Text(row.guest.name)
                  Button { model.toggle(row.id) } label: {
                    Image(systemName: "xmark.circle.fill")
                      .accessibilityLabel("Remove \(row.guest.name)")
                  }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.quaternary, in: Capsule())
              }
            }
          }
          .listRowSeparator(.hidden)
        }
      }
      Section("Guests") {
        StackedTextField(title: "Search guests", text: $model.search, prompt: "Name")
          .textInputAutocapitalization(.words)
        if !model.trimmedSearch.isEmpty && !model.exactGuestExists {
          Button { model.addTypedGuest() } label: { Label("Add \u{201C}\(model.trimmedSearch)\u{201D} as a guest", systemImage: "plus") }
        }
        ForEach(model.matchingGuests) { row in
          Button { model.toggle(row.id) } label: {
            HStack { Text(row.guest.name); Spacer(); if model.selectedGuestIDs.contains(row.id) { Image(systemName: "checkmark") } }
          }.foregroundStyle(.primary)
        }
      }
    }
    .navigationTitle("Guests · \(model.day.formatted(.dateTime.month(.abbreviated).day()))")
    .toolbar {
      ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
      ToolbarItem(placement: .confirmationAction) { Button("Done") { model.save() } }
    }
    .alert("Couldn't save guests", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
      Button("OK") { model.errorMessage = nil }
    } message: { Text(model.errorMessage ?? "") }
    .onChange(of: model.isDismissed) { _, dismissed in if dismissed { dismiss() } }
    .task { await model.load() }
  }
}

struct GuestsView: View {
  @Dependency(\.date.now) private var now
  let calendarModel: MealCalendarModel
  @State private var search = ""
  @Fetch(GuestListRequest(), animation: .default) private var guestRows: [GuestListRow] = []

  private var rows: [GuestListRow] {
    let query = GuestRepository.normalizedName(search)
    return guestRows.filter { query.isEmpty || GuestRepository.normalizedName($0.guest.name).contains(query) }
  }

  var body: some View {
    List(rows) { row in
      NavigationLink {
        // End of today, not `now`: this is rebuilt whenever the list changes, and a new `now` would
        // be a new query key, reading the calendar again.
        GuestDetailView(
          guestID: row.id,
          today: RecipeCookingHistory.endOfToday(now: now),
          calendarModel: calendarModel
        )
      } label: {
        HStack(spacing: 6) {
          Text(row.guest.name)
          Text("· ^[\(row.mealCount) meal](inflect: true) · \(row.mostRecentPastMealDay?.formatted(.dateTime.month(.abbreviated).day()) ?? "No visits")")
            .foregroundStyle(.secondary)
        }
      }
    }
    .searchable(text: $search, prompt: "Find a guest")
    .navigationTitle("Guests")
  }
}

@Observable
@MainActor
final class GuestDetailModel {
  @ObservationIgnored @Dependency(\.defaultDatabase) private var database
  @ObservationIgnored @Dependency(\.date.now) private var now
  @ObservationIgnored @Fetch(GuestListRequest(), animation: .default) private var guests: [GuestListRow] = []
  @ObservationIgnored @Fetch private var history: GuestHistory

  private(set) var guestID: Guest.ID
  private let today: Date
  var name: String
  var notes: String
  var errorMessage: String?
  var isDeleted = false
  /// The stored name and notes as last loaded or saved; nothing is written before the first load
  /// or when the field still matches, so a visit doesn't touch `dateModified` (and sync).
  private var saved: (name: String, notes: String)?

  init(guestID: Guest.ID, today: Date) {
    self.guestID = guestID
    self.today = today
    self.name = ""
    self.notes = ""
    self._history = Fetch(
      wrappedValue: GuestHistory(upcoming: [], past: []),
      GuestHistoryRequest(guestID: guestID, today: today),
      animation: .default
    )
  }

  var guest: Guest? { guests.first { $0.id == guestID }?.guest }
  var upcoming: [GuestHistoryMeal] { history.upcoming }
  var past: [GuestHistoryMeal] { history.past }

  func load() async {
    try? await $guests.load()
    try? await $history.load()
    guard let guest else { return }
    name = guest.name
    notes = guest.notes ?? ""
    saved = (guest.name, notes)
  }

  func saveName() {
    guard let saved, !isDeleted else { return }
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmedName != saved.name else { errorMessage = nil; return }
    do {
      let previousID = guestID
      let result = try database.write { db in
        let otherNotes = try duplicateNotes(in: db)
        let merged = try GuestRepository.convergeDuplicateNames(in: db, now: now)
        let id = merged[guestID] ?? guestID
        try GuestRepository.rename(id, to: trimmedName, in: db, now: now)
        let storedNotes = try Guest.find(id).fetchOne(db)?.notes ?? ""
        return (id, storedNotes, otherNotes)
      }
      retarget(to: result.0, previousID: previousID)
      if notes == saved.notes { notes = result.1 }
      else { notes = combinedNotes(notes, with: result.2) }
      self.saved = (trimmedName, result.1)
      errorMessage = nil
    } catch GuestRepositoryError.emptyName {
      errorMessage = "A guest needs a name."
    } catch GuestRepositoryError.duplicateName {
      errorMessage = "A guest with that name already exists."
    } catch {
      errorMessage = String(describing: error)
    }
  }

  func saveNotes() {
    guard let saved, !isDeleted, notes != saved.notes else { return }
    do {
      let stored = notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : notes
      let previousID = guestID
      let result = try database.write { db in
        let otherNotes = try duplicateNotes(in: db)
        let merged = try GuestRepository.convergeDuplicateNames(in: db, now: now)
        let id = merged[guestID] ?? guestID
        let combined = combinedNotes(stored ?? "", with: otherNotes)
        try GuestRepository.updateNotes(id, notes: combined.isEmpty ? nil : combined, in: db, now: now)
        return (id, combined)
      }
      retarget(to: result.0, previousID: previousID)
      notes = result.1
      self.saved?.notes = notes
    } catch {
      errorMessage = String(describing: error)
    }
  }

  private func duplicateNotes(in db: Database) throws -> [String] {
    guard let current = try Guest.find(guestID).fetchOne(db) else { return [] }
    let name = GuestRepository.normalizedName(current.name)
    return try Guest.fetchAll(db)
      .filter { $0.id != current.id && GuestRepository.normalizedName($0.name) == name }
      .sorted {
        if $0.dateCreated != $1.dateCreated { return $0.dateCreated < $1.dateCreated }
        return $0.id.uuidString < $1.id.uuidString
      }
      .compactMap(\.notes)
      .filter { $0 != saved?.notes }
  }

  private func combinedNotes(_ text: String, with others: [String]) -> String {
    var parts: [String] = []
    for note in [text] + others {
      let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty && !parts.contains(note) { parts.append(note) }
    }
    return parts.joined(separator: "\n")
  }

  private func retarget(to id: Guest.ID, previousID: Guest.ID) {
    guestID = id
    guard id != previousID else { return }
    _history = Fetch(
      wrappedValue: GuestHistory(upcoming: [], past: []),
      GuestHistoryRequest(guestID: id, today: today),
      animation: .default
    )
  }

  /// Leaving the page saves an edited name and notes, as Done would.
  func leave() {
    saveName()
    saveNotes()
  }

  func delete() {
    do {
      try database.write { try GuestRepository.delete(guestID, in: $0, now: now) }
      isDeleted = true
    } catch {
      errorMessage = String(describing: error)
    }
  }
}

private struct GuestDetailView: View {
  @Environment(\.dismiss) private var dismiss
  @State private var model: GuestDetailModel
  let calendarModel: MealCalendarModel
  @State private var confirmingDelete = false

  init(guestID: Guest.ID, today: Date, calendarModel: MealCalendarModel) {
    _model = State(initialValue: GuestDetailModel(guestID: guestID, today: today))
    self.calendarModel = calendarModel
  }

  var body: some View {
    Form {
      Section("Guest") {
        StackedTextField(title: "Name", text: $model.name, onSubmit: model.saveName)
        if let error = model.errorMessage { Text(error).foregroundStyle(.red) }
        StackedTextEditor(title: "Notes", text: $model.notes, minHeight: 90)
      }
      if !model.upcoming.isEmpty {
        Section("Upcoming") { ForEach(model.upcoming) { GuestHistoryRow(meal: $0, calendarModel: calendarModel) } }
      }
      if !model.past.isEmpty {
        Section("Past") { ForEach(model.past) { GuestHistoryRow(meal: $0, calendarModel: calendarModel) } }
      }
    }
    .navigationTitle(model.guest?.name ?? "Guest")
    .toolbar {
      ToolbarItem(placement: .primaryAction) {
        Button("Delete Guest", role: .destructive) { confirmingDelete = true }
      }
    }
    .confirmationDialog("Delete guest?", isPresented: $confirmingDelete, titleVisibility: .visible) {
      Button("Delete Guest", role: .destructive) { model.delete() }
    } message: {
      Text("Removes \(model.guest?.name ?? "this guest") from ^[\(model.past.count + model.upcoming.count) meal](inflect: true). The dishes stay on the calendar.")
    }
    .task { await model.load() }
    .onDisappear { model.leave() }
    .onChange(of: model.isDeleted) { _, deleted in if deleted { dismiss() } }
  }
}

private struct GuestHistoryRow: View {
  let meal: GuestHistoryMeal
  let calendarModel: MealCalendarModel
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text("\(meal.day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) · \(meal.mealSlot.title)\(meal.otherGuestNames.isEmpty ? "" : " · with \(meal.otherGuestNames.formatted())")")
      ForEach(meal.rows) { row in
        let title = row.menu.map { "\(row.displayTitle) · \($0.title)" } ?? row.displayTitle
        if row.recipe != nil {
          Button { calendarModel.openGuestHistoryRecipe(row) } label: {
            Text(title).font(.subheadline).foregroundStyle(.secondary).padding(.leading, 8)
          }.buttonStyle(.plain)
        } else {
          Text(title).font(.subheadline).foregroundStyle(.secondary).padding(.leading, 8)
        }
      }
    }
  }
}
