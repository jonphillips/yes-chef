import Foundation
import SQLiteData

public enum GuestRepositoryError: Error, Equatable, Sendable {
  case emptyName
  case duplicateName
}

public enum GuestRepository {
  public static func normalizedName(_ name: String) -> String {
    name.split(whereSeparator: \.isWhitespace)
      .map(String.init)
      .joined(separator: " ")
      .folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
  }

  @discardableResult
  public static func addGuest(
    named name: String,
    in db: Database,
    now: Date,
    uuid: () -> UUID
  ) throws -> Guest.ID {
    try convergeDuplicateNames(in: db, now: now)
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalized = normalizedName(trimmedName)
    guard !normalized.isEmpty else { throw GuestRepositoryError.emptyName }
    if let existing = try Guest.fetchAll(db).first(where: { normalizedName($0.name) == normalized }) {
      return existing.id
    }
    let guest = Guest(id: uuid(), name: trimmedName, dateCreated: now, dateModified: now)
    try Guest.insert { guest }.execute(db)
    return guest.id
  }

  public static func rename(_ guestID: Guest.ID, to name: String, in db: Database, now: Date) throws {
    let merged = try convergeDuplicateNames(in: db, now: now)
    let guestID = merged[guestID] ?? guestID
    guard try Guest.find(guestID).fetchOne(db) != nil else { return }
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalized = normalizedName(trimmedName)
    guard !normalized.isEmpty else { throw GuestRepositoryError.emptyName }
    guard try !Guest.fetchAll(db).contains(where: {
      $0.id != guestID && normalizedName($0.name) == normalized
    }) else { throw GuestRepositoryError.duplicateName }
    try Guest.find(guestID).update {
      $0.name = #bind(trimmedName)
      $0.dateModified = #bind(now)
    }.execute(db)
  }

  public static func updateNotes(_ guestID: Guest.ID, notes: String?, in db: Database, now: Date) throws {
    let merged = try convergeDuplicateNames(in: db, now: now)
    let guestID = merged[guestID] ?? guestID
    guard try Guest.find(guestID).fetchOne(db) != nil else { return }
    try Guest.find(guestID).update {
      $0.notes = #bind(notes)
      $0.dateModified = #bind(now)
    }.execute(db)
  }

  public static func delete(_ guestID: Guest.ID, in db: Database, now: Date) throws {
    let merged = try convergeDuplicateNames(in: db, now: now)
    let guestID = merged[guestID] ?? guestID
    // The delete relies on SQLite foreign keys being enabled so mealGuests cascade with the guest.
    try Guest.find(guestID).delete().execute(db)
  }

  public static func setGuests(
    _ guestIDs: Set<Guest.ID>,
    openedWith openedGuestIDs: Set<Guest.ID>? = nil,
    day: Date,
    mealSlot: MealPlanItemSlot,
    in db: Database,
    now: Date
  ) throws {
    let normalizedDay = Calendar.current.startOfDay(for: day)
    let merged = try convergeDuplicateNames(in: db, now: now)
    let validIDs = Set(try Guest.fetchAll(db).map(\.id))
    func resolved(_ ids: Set<Guest.ID>) -> Set<Guest.ID> {
      Set(ids.map { merged[$0] ?? $0 }).intersection(validIDs)
    }
    let existing = try MealGuest.fetchAll(db).filter { $0.day == normalizedDay && $0.mealSlot == mealSlot }
    let existingGuestIDs = Set(existing.map(\.guestID))
    let selected = resolved(guestIDs)
    let desired: Set<Guest.ID>
    if let openedGuestIDs {
      let opened = resolved(openedGuestIDs)
      desired = existingGuestIDs.subtracting(opened.subtracting(selected)).union(selected.subtracting(opened))
    } else {
      desired = selected
    }
    for row in existing where !desired.contains(row.guestID) {
      try MealGuest.find(row.id).delete().execute(db)
    }
    for guestID in desired.subtracting(existingGuestIDs) {
      let attendance = MealGuest(
        id: DeterministicID.mealGuest(guestID: guestID, day: normalizedDay, mealSlot: mealSlot),
        guestID: guestID,
        day: normalizedDay,
        mealSlot: mealSlot,
        dateCreated: now
      )
      try MealGuest.upsert { attendance }.execute(db)
    }
  }

  /// Reads stay non-mutating. Any write touching guests performs the convergence instead.
  @discardableResult
  public static func convergeDuplicateNames(in db: Database, now: Date) throws -> [Guest.ID: Guest.ID] {
    var merged: [Guest.ID: Guest.ID] = [:]
    let guests = try Guest.fetchAll(db)
    let groups = Dictionary(grouping: guests) { normalizedName($0.name) }
    for (_, group) in groups where group.count > 1 {
      let ordered = group.sorted(by: guestOrder)
      guard let survivor = ordered.first else { continue }
      let losers = Array(ordered.dropFirst())
      let allAttendance = try MealGuest.fetchAll(db)
      let losingIDs = Set(losers.map(\.id))
      let survivorAttendance = allAttendance.filter { $0.guestID == survivor.id }
      var attendanceByMeal: [MealKey: Date] = [:]
      for row in survivorAttendance + allAttendance.filter({ losingIDs.contains($0.guestID) }) {
        let key = MealKey(day: row.day, mealSlot: row.mealSlot)
        if let current = attendanceByMeal[key] {
          attendanceByMeal[key] = min(current, row.dateCreated)
        } else {
          attendanceByMeal[key] = row.dateCreated
        }
      }
      for (meal, createdAt) in attendanceByMeal {
        let attendanceID = DeterministicID.mealGuest(guestID: survivor.id, day: meal.day, mealSlot: meal.mealSlot)
        let attendance = MealGuest(
          id: attendanceID,
          guestID: survivor.id,
          day: meal.day,
          mealSlot: meal.mealSlot,
          dateCreated: createdAt
        )
        try MealGuest.upsert { attendance }.execute(db)
        for oldRow in survivorAttendance where oldRow.day == meal.day && oldRow.mealSlot == meal.mealSlot
          && oldRow.id != attendanceID {
          try MealGuest.find(oldRow.id).delete().execute(db)
        }
      }

      let mergedNotes = mergedNotes(from: ordered)
      if mergedNotes != survivor.notes {
        try Guest.find(survivor.id).update {
          $0.notes = #bind(mergedNotes)
          $0.dateModified = #bind(now)
        }.execute(db)
      }
      for loser in losers {
        merged[loser.id] = survivor.id
        // This delete relies on foreign keys being on for the attendance cascade.
        try Guest.find(loser.id).delete().execute(db)
      }
    }
    return merged
  }

  private static func guestOrder(_ lhs: Guest, _ rhs: Guest) -> Bool {
    if lhs.dateCreated != rhs.dateCreated { return lhs.dateCreated < rhs.dateCreated }
    return lhs.id.uuidString < rhs.id.uuidString
  }

  private static func mergedNotes(from guests: [Guest]) -> String? {
    var lines: [String] = []
    for note in guests.compactMap(\.notes) {
      let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty && !lines.contains(trimmed) { lines.append(trimmed) }
    }
    return lines.isEmpty ? nil : lines.joined(separator: "\n")
  }
}

private struct MealKey: Hashable {
  var day: Date
  var mealSlot: MealPlanItemSlot
}

public struct GuestListRow: Equatable, Sendable, Identifiable {
  public var guest: Guest
  public var mealCount: Int
  public var mostRecentPastMealDay: Date?
  public var id: Guest.ID { guest.id }
}

public struct GuestListRequest: FetchKeyRequest {
  public var search: String?
  public var today: Date

  public init(search: String? = nil, today: Date = RecipeCookingHistory.endOfToday()) {
    self.search = search
    self.today = today
  }

  public func fetch(_ db: Database) throws -> [GuestListRow] {
    let guests = try Guest.fetchAll(db)
    let rowsByName = Dictionary(grouping: guests) { GuestRepository.normalizedName($0.name) }
    let attendance = try MealGuest.fetchAll(db)
    let startOfToday = Calendar.current.startOfDay(for: today)
    let query = search.map(GuestRepository.normalizedName)
    var result: [GuestListRow] = []
    for group in rowsByName.values {
      guard let guest = group.min(by: guestDisplayOrder) else { continue }
      if let query, !GuestRepository.normalizedName(guest.name).contains(query) { continue }
      let ids = Set(group.map(\.id))
      var meals: Set<MealKey> = []
      var mostRecentPastMealDay: Date?
      for row in attendance where ids.contains(row.guestID) {
        meals.insert(MealKey(day: row.day, mealSlot: row.mealSlot))
        if row.day < startOfToday, mostRecentPastMealDay.map({ row.day > $0 }) ?? true {
          mostRecentPastMealDay = row.day
        }
      }
      result.append(GuestListRow(guest: guest, mealCount: meals.count, mostRecentPastMealDay: mostRecentPastMealDay))
    }
    result.sort(by: guestListOrder)
    return result
  }
}

private func guestDisplayOrder(_ lhs: Guest, _ rhs: Guest) -> Bool {
  if lhs.dateCreated != rhs.dateCreated { return lhs.dateCreated < rhs.dateCreated }
  return lhs.id.uuidString < rhs.id.uuidString
}

private func guestListOrder(_ lhs: GuestListRow, _ rhs: GuestListRow) -> Bool {
  if let left = lhs.mostRecentPastMealDay {
    if let right = rhs.mostRecentPastMealDay, left != right { return left > right }
    if rhs.mostRecentPastMealDay == nil { return true }
  } else if rhs.mostRecentPastMealDay != nil {
    return false
  }
  return GuestRepository.normalizedName(lhs.guest.name) < GuestRepository.normalizedName(rhs.guest.name)
}

public struct MealGuestsRow: Equatable, Sendable, Identifiable {
  public var day: Date
  public var mealSlot: MealPlanItemSlot
  public var guests: [Guest]
  public var id: String { "\(day.timeIntervalSinceReferenceDate):\(mealSlot.rawValue)" }
}

public struct MealGuestsRequest: FetchKeyRequest {
  public init() {}

  public func fetch(_ db: Database) throws -> [MealGuestsRow] {
    let guestsByID = Dictionary(uniqueKeysWithValues: try Guest.fetchAll(db).map { ($0.id, $0) })
    let groups = Dictionary(grouping: try MealGuest.fetchAll(db)) { MealKey(day: $0.day, mealSlot: $0.mealSlot) }
    var result: [MealGuestsRow] = []
    for (meal, rows) in groups {
      let attendingGuests = rows.compactMap { guestsByID[$0.guestID] }
      let guestsByName = Dictionary(grouping: attendingGuests) { GuestRepository.normalizedName($0.name) }
      let guests = guestsByName.values.compactMap { $0.min(by: guestDisplayOrder) }
      result.append(MealGuestsRow(
        day: meal.day,
        mealSlot: meal.mealSlot,
        guests: guests.sorted(by: guestNameOrder)
      ))
    }
    result.sort(by: mealGuestsOrder)
    return result
  }
}

private func guestNameOrder(_ lhs: Guest, _ rhs: Guest) -> Bool {
  GuestRepository.normalizedName(lhs.name) < GuestRepository.normalizedName(rhs.name)
}

private func mealGuestsOrder(_ lhs: MealGuestsRow, _ rhs: MealGuestsRow) -> Bool {
  if lhs.day != rhs.day { return lhs.day < rhs.day }
  return lhs.mealSlot.sortOrder < rhs.mealSlot.sortOrder
}

public struct GuestHistoryMeal: Equatable, Sendable, Identifiable {
  public var day: Date
  public var mealSlot: MealPlanItemSlot
  public var otherGuestNames: [String]
  public var rows: [MealPlanItemRowData]
  public var id: String { "\(day.timeIntervalSinceReferenceDate):\(mealSlot.rawValue)" }
}

public struct GuestHistory: Equatable, Sendable {
  public var upcoming: [GuestHistoryMeal]
  public var past: [GuestHistoryMeal]

  public init(upcoming: [GuestHistoryMeal], past: [GuestHistoryMeal]) {
    self.upcoming = upcoming
    self.past = past
  }
}

public struct GuestHistoryRequest: FetchKeyRequest {
  public var guestID: Guest.ID
  public var today: Date

  public init(guestID: Guest.ID, today: Date = RecipeCookingHistory.endOfToday()) {
    self.guestID = guestID
    self.today = today
  }

  public func fetch(_ db: Database) throws -> GuestHistory {
    let attendance = try MealGuest.fetchAll(db)
    let guestsByID = Dictionary(uniqueKeysWithValues: try Guest.fetchAll(db).map { ($0.id, $0) })
    let rowsByMeal = Dictionary(grouping: try MealCalendarProjection.rows(in: db)) {
      MealKey(day: Calendar.current.startOfDay(for: $0.item.scheduledDate), mealSlot: $0.item.mealSlot)
    }
    // Group unconverged duplicates by normalized name, as GuestListRequest does, so the page and
    // the list agree before the next write converges them.
    let sameGuestIDs: Set<Guest.ID> = guestsByID[guestID].map { guest in
      let name = GuestRepository.normalizedName(guest.name)
      return Set(guestsByID.values.filter { GuestRepository.normalizedName($0.name) == name }.map(\.id))
    } ?? [guestID]
    var guestMealKeys: Set<MealKey> = []
    for row in attendance where sameGuestIDs.contains(row.guestID) {
      guestMealKeys.insert(MealKey(day: row.day, mealSlot: row.mealSlot))
    }
    var meals: [GuestHistoryMeal] = []
    for key in guestMealKeys {
      var otherGuestsByID: [Guest.ID: Guest] = [:]
      for row in attendance where row.day == key.day && row.mealSlot == key.mealSlot && !sameGuestIDs.contains(row.guestID) {
        if let guest = guestsByID[row.guestID] { otherGuestsByID[guest.id] = guest }
      }
      let othersByName = Dictionary(grouping: otherGuestsByID.values) { GuestRepository.normalizedName($0.name) }
      let otherGuests = othersByName.values.compactMap { $0.min(by: guestDisplayOrder) }
      let otherNames = otherGuests.sorted(by: guestNameOrder).map(\.name)
      var rows = rowsByMeal[key] ?? []
      rows.sort(by: areMealPlanRowsInIncreasingOrder)
      meals.append(GuestHistoryMeal(day: key.day, mealSlot: key.mealSlot, otherGuestNames: otherNames, rows: rows))
    }
    let startOfToday = Calendar.current.startOfDay(for: today)
    var upcoming = meals.filter { $0.day >= startOfToday }
    var past = meals.filter { $0.day < startOfToday }
    upcoming.sort(by: upcomingMealOrder)
    past.sort(by: pastMealOrder)
    return GuestHistory(
      upcoming: upcoming,
      past: past
    )
  }
}

private func upcomingMealOrder(_ lhs: GuestHistoryMeal, _ rhs: GuestHistoryMeal) -> Bool {
  if lhs.day != rhs.day { return lhs.day < rhs.day }
  return lhs.mealSlot.sortOrder < rhs.mealSlot.sortOrder
}

private func pastMealOrder(_ lhs: GuestHistoryMeal, _ rhs: GuestHistoryMeal) -> Bool {
  if lhs.day != rhs.day { return lhs.day > rhs.day }
  return lhs.mealSlot.sortOrder < rhs.mealSlot.sortOrder
}
