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
}
