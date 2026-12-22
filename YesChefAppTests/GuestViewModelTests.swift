import Dependencies
import Foundation
import SQLiteData
import Testing
import YesChefCore
@testable import YesChef

@Suite
@MainActor
struct GuestViewModelTests {
  @Test
  func calendarShowsGuestNamesAndKeepsGuestOnlyDinner() async throws {
    let day = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 900_650_000))
    let future = try #require(Calendar.current.date(byAdding: .day, value: 7, to: day))
    let beth = SampleUUIDSequence.uuid(131_001), tony = SampleUUIDSequence.uuid(131_002)
    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = day
      $0.uuid = .incrementing
    } operation: {
      @Dependency(\.defaultDatabase) var database
      try await database.write { db in
        try Guest.insert { Guest(id: beth, name: "Beth", dateCreated: day, dateModified: day) }.execute(db)
        try Guest.insert { Guest(id: tony, name: "Tony", dateCreated: day, dateModified: day) }.execute(db)
        try GuestRepository.setGuests([beth, tony], day: day, mealSlot: .dinner, in: db, now: day)
        try GuestRepository.setGuests([beth], day: future, mealSlot: .dinner, in: db, now: day)
      }
      let calendar = MealCalendarModel(selectedDate: day)
      try await calendar.$guestRows.load()
      #expect(calendar.guests(on: day, mealSlot: .dinner).map(\.name) == ["Beth", "Tony"])
      #expect(calendar.rows(on: future).isEmpty)
      #expect(calendar.guests(on: future, mealSlot: .dinner).map(\.name) == ["Beth"])
      #expect(calendar.occupiedMealSlots(on: future).contains(.dinner))
    }
  }

  @Test
  func pickerSearchesAddsAndSavesAttendanceAsASet() async throws {
    let now = Date(timeIntervalSinceReferenceDate: 900_650_000)
    let day = Calendar.current.startOfDay(for: now)
    let bethID = SampleUUIDSequence.uuid(91_001)

    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = now
      $0.uuid = .incrementing
    } operation: {
      @Dependency(\.defaultDatabase) var database
      try await database.write { db in
        try Guest.insert { Guest(id: bethID, name: "Beth", dateCreated: now, dateModified: now) }.execute(db)
      }

      let model = GuestSheetModel(day: day)
      await model.load()
      model.search = "be"
      #expect(model.matchingGuests.map(\.guest.name) == ["Beth"])
      model.toggle(bethID)
      model.search = "Bethany"
      #expect(!model.exactGuestExists)
      model.addTypedGuest()
      model.save()

      let guests = try await database.read { db in try Guest.fetchAll(db) }
      let attendance = try await database.read { db in try MealGuest.fetchAll(db) }
      #expect(guests.count == 2)
      #expect(attendance.count == 2)
      #expect(Set(attendance.map(\.guestID)) == Set(guests.map(\.id)))
      #expect(attendance.allSatisfy { $0.day == day && $0.mealSlot == .dinner })
    }
  }

  @Test
  func guestOnlyMealOccupiesCalendarSlotAndDeletePreservesCalendarRows() async throws {
    let now = Date(timeIntervalSinceReferenceDate: 900_660_000)
    let day = Calendar.current.startOfDay(for: now)
    let guestID = SampleUUIDSequence.uuid(91_101)
    let itemID = SampleUUIDSequence.uuid(91_102)

    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = now
      $0.uuid = .incrementing
    } operation: {
      @Dependency(\.defaultDatabase) var database
      try await database.write { db in
        try Guest.insert { Guest(id: guestID, name: "Tony", dateCreated: now, dateModified: now) }.execute(db)
        _ = try MealCalendarRepository.addNoteItem(
          title: "Dinner note", notes: nil, on: day, mealSlot: .dinner,
          in: db, now: now, uuid: { itemID }
        )
        try GuestRepository.setGuests([guestID], day: day, mealSlot: .lunch, in: db, now: now)
      }

      let calendar = MealCalendarModel(selectedDate: day)
      await calendar.reloadAfterExternalChange()
      #expect(calendar.occupiedMealSlots(on: day) == [.lunch, .dinner])

      let detail = GuestDetailModel(guestID: guestID, today: now)
      await detail.load()
      detail.delete()

      #expect(try await database.read { db in try Guest.fetchAll(db).isEmpty })
      #expect(try await database.read { db in try MealGuest.fetchAll(db).isEmpty })
      #expect(try await database.read { db in try MealPlanItem.find(itemID).fetchOne(db) != nil })
    }
  }

  @Test
  func guestSheetDefaultsToTheDaysOnlyOccupiedSlotElseDinner() async throws {
    let now = Date(timeIntervalSinceReferenceDate: 900_680_000)
    let day = Calendar.current.startOfDay(for: now)
    let nextDay = Calendar.current.date(byAdding: .day, value: 1, to: day)!

    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = now
      $0.uuid = .incrementing
    } operation: {
      @Dependency(\.defaultDatabase) var database
      try await database.write { db in
        _ = try MealCalendarRepository.addNoteItem(
          title: "Picnic", notes: nil, on: day, mealSlot: .lunch,
          in: db, now: now, uuid: { SampleUUIDSequence.uuid(91_301) }
        )
      }
      let calendar = MealCalendarModel(selectedDate: day)
      await calendar.reloadAfterExternalChange()

      calendar.editGuests(day: day)
      #expect(calendar.destination?.guestAttendance?.mealSlot == .lunch)
      calendar.editGuests(day: day, mealSlot: .breakfast)
      #expect(calendar.destination?.guestAttendance?.mealSlot == .breakfast)
      calendar.editGuests(day: nextDay)
      #expect(calendar.destination?.guestAttendance?.mealSlot == .dinner)
    }
  }

  @Test
  func guestPageWritesOnlyEditedFieldsAndExplainsRenameErrors() async throws {
    let now = Date(timeIntervalSinceReferenceDate: 900_690_000)
    let earlier = now.addingTimeInterval(-86_400)
    let tonyID = SampleUUIDSequence.uuid(91_401)

    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = now
      $0.uuid = .incrementing
    } operation: {
      @Dependency(\.defaultDatabase) var database
      try await database.write { db in
        try Guest.insert {
          Guest(id: tonyID, name: "Tony", notes: "No shellfish", dateCreated: earlier, dateModified: earlier)
        }.execute(db)
      }

      let detail = GuestDetailModel(guestID: tonyID, today: now)
      detail.leave()  // Before the first load the fields are blank; leaving must not write them.
      await detail.load()
      detail.leave()  // Loaded and unchanged: still no write.
      var tony = try await database.read { db in try Guest.find(tonyID).fetchOne(db) }
      #expect(tony?.notes == "No shellfish")
      #expect(tony?.dateModified == earlier)

      detail.name = "  "
      detail.saveName()
      #expect(detail.errorMessage == "A guest needs a name.")

      detail.name = "Anthony"
      detail.notes = "Brings wine"
      detail.leave()
      tony = try await database.read { db in try Guest.find(tonyID).fetchOne(db) }
      #expect(detail.errorMessage == nil)
      #expect(tony?.name == "Anthony")
      #expect(tony?.notes == "Brings wine")
      #expect(tony?.dateModified == now)
    }
  }
}
