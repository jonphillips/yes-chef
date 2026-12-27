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
  func switchingMealsResetsTheOpenedSelectionAndPreservesConcurrentChanges() async throws {
    let now = Date(timeIntervalSinceReferenceDate: 900_650_000)
    let day = Calendar.current.startOfDay(for: now)
    let beth = SampleUUIDSequence.uuid(91_201)
    let tony = SampleUUIDSequence.uuid(91_202)
    let ann = SampleUUIDSequence.uuid(91_203)
    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = now
      $0.uuid = .incrementing
    } operation: {
      @Dependency(\.defaultDatabase) var database
      try await database.write { db in
        for (id, name) in [(beth, "Beth"), (tony, "Tony"), (ann, "Ann")] {
          try Guest.insert { Guest(id: id, name: name, dateCreated: now, dateModified: now) }.execute(db)
        }
        try GuestRepository.setGuests([beth], day: day, mealSlot: .dinner, in: db, now: now)
        try GuestRepository.setGuests([tony], day: day, mealSlot: .lunch, in: db, now: now)
      }
      let model = GuestSheetModel(day: day)
      await model.load()
      model.selectMeal(.lunch)
      #expect(model.openedGuestIDs == [tony])
      try await database.write { db in
        try GuestRepository.setGuests([tony, beth], day: day, mealSlot: .lunch, in: db, now: now)
      }
      model.toggle(tony)
      model.toggle(ann)
      model.save()
      let attendance = try await database.read { try MealGuest.fetchAll($0) }
      #expect(Set(attendance.filter { $0.mealSlot == .lunch }.map(\.guestID)) == [beth, ann])
      #expect(Set(attendance.filter { $0.mealSlot == .dinner }.map(\.guestID)) == [beth])
    }
  }

  @Test
  func addingATypedGuestPreservesRemovalAfterDuplicateConvergence() async throws {
    let now = Date(timeIntervalSinceReferenceDate: 900_650_000)
    let day = Calendar.current.startOfDay(for: now)
    let older = SampleUUIDSequence.uuid(91_301), newer = SampleUUIDSequence.uuid(91_302)
    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = now
      $0.uuid = .incrementing
    } operation: {
      @Dependency(\.defaultDatabase) var database
      try await database.write { db in
        try Guest.insert { Guest(id: newer, name: "Beth", dateCreated: now, dateModified: now) }.execute(db)
        try GuestRepository.setGuests([newer], day: day, mealSlot: .dinner, in: db, now: now)
      }
      let model = GuestSheetModel(day: day)
      await model.load()
      model.toggle(newer)
      try await database.write { db in
        try Guest.insert {
          Guest(id: older, name: "Beth", dateCreated: now.addingTimeInterval(-60), dateModified: now)
        }.execute(db)
      }
      model.search = "Tony"
      model.addTypedGuest()
      model.save()
      let names = try await database.read { try MealGuestsRequest().fetch($0).flatMap(\.guests).map(\.name) }
      #expect(names == ["Tony"])
    }
  }

  @Test
  func detailSavesNameAndNotesToTheSurvivingGuest() async throws {
    let now = Date(timeIntervalSinceReferenceDate: 900_650_000)
    let older = SampleUUIDSequence.uuid(91_401), newer = SampleUUIDSequence.uuid(91_402)
    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = now
    } operation: {
      @Dependency(\.defaultDatabase) var database
      try await database.write { db in
        try Guest.insert { Guest(id: newer, name: "Beth", notes: "Vegetarian", dateCreated: now, dateModified: now) }.execute(db)
      }
      let model = GuestDetailModel(guestID: newer, today: now)
      await model.load()
      try await database.write { db in
        try Guest.insert {
          Guest(id: older, name: "Beth", notes: "Peanut allergy", dateCreated: now.addingTimeInterval(-60), dateModified: now)
        }.execute(db)
        let day = Calendar.current.startOfDay(for: now)
        try MealGuest.insert {
          MealGuest(id: UUID(), guestID: newer, day: day, mealSlot: .dinner, dateCreated: now)
        }.execute(db)
      }
      model.name = "Bethany"
      model.notes = "No salt"
      model.leave()
      let guest = try await database.read { try Guest.find(older).fetchOne($0) }
      #expect(guest?.name == "Bethany")
      #expect(guest?.notes?.contains("No salt") == true)
      #expect(guest?.notes?.contains("Peanut allergy") == true)
      #expect(model.guestID == older)
      await model.load()
      #expect(model.upcoming.contains { Calendar.current.isDate($0.day, inSameDayAs: now) })
    }
  }

  @Test
  func editingIdenticalDuplicateNotesDoesNotRestoreTheOldText() async throws {
    let now = Date(timeIntervalSinceReferenceDate: 900_650_000)
    let older = SampleUUIDSequence.uuid(91_501), newer = SampleUUIDSequence.uuid(91_502)
    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = now
    } operation: {
      @Dependency(\.defaultDatabase) var database
      try await database.write { db in
        try Guest.insert { Guest(id: newer, name: "Beth", notes: "No dairy", dateCreated: now, dateModified: now) }.execute(db)
      }
      let model = GuestDetailModel(guestID: newer, today: now)
      await model.load()
      try await database.write { db in
        try Guest.insert {
          Guest(id: older, name: "Beth", notes: "No dairy", dateCreated: now.addingTimeInterval(-60), dateModified: now)
        }.execute(db)
      }
      model.notes = "    - Dairy is fine\n    - Check labels"
      model.saveNotes()
      let guest = try await database.read { try Guest.find(older).fetchOne($0) }
      #expect(guest?.notes == model.notes)
      #expect(guest?.notes == "    - Dairy is fine\n    - Check labels")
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
