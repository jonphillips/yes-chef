import Dependencies
import Foundation
import SQLiteData
import Testing
import YesChefCore

extension RecipeCoreTests {
  @Suite(.serialized, .dependencies {
    $0.context = .live
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("YesChefGuestCoreTests-\(UUID().uuidString).sqlite").path
    try $0.bootstrapDatabase(path: path, syncMode: .disabled)
  })
  struct GuestCoreTests {
    @Test
    func namesAreNormalizedAndAttendanceIsAnIdempotentMealSet() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 900_900_000)
      let day = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 12)))
      let evening = day.addingTimeInterval(19 * 60 * 60)

      try database.write { db in
        let bethID = try GuestRepository.addGuest(named: "Beth", in: db, now: now, uuid: { SampleUUIDSequence.uuid(91_001) })
        #expect(try GuestRepository.addGuest(named: " beth  ", in: db, now: now, uuid: { SampleUUIDSequence.uuid(91_002) }) == bethID)
        let tonyID = try GuestRepository.addGuest(named: "Tony", in: db, now: now, uuid: { SampleUUIDSequence.uuid(91_003) })
        #expect(throws: GuestRepositoryError.duplicateName) {
          try GuestRepository.rename(tonyID, to: "bEtH", in: db, now: now)
        }

        try GuestRepository.setGuests([bethID, tonyID], day: evening, mealSlot: .dinner, in: db, now: now)
        try GuestRepository.setGuests([bethID, tonyID], day: evening, mealSlot: .dinner, in: db, now: now)
        #expect(try MealGuest.fetchAll(db).count == 2)
        #expect(try MealGuest.fetchAll(db).allSatisfy { $0.day == day })

        try GuestRepository.setGuests([bethID], day: day, mealSlot: .dinner, in: db, now: now)
        #expect(try MealGuest.fetchAll(db).map(\.guestID) == [bethID])
      }
    }

    @Test(arguments: [false, true])
    func duplicateNamesReadWithoutMutationAndConvergeWithAttendanceAndNotes(reversed: Bool) throws {
      @Dependency(\.defaultDatabase) var database
      let today = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 13)))
      let earlierDay = Calendar.current.date(byAdding: .day, value: -1, to: today)!
      let now = today.addingTimeInterval(12 * 60 * 60)
      let earlier = SampleUUIDSequence.uuid(91_010)
      let later = SampleUUIDSequence.uuid(91_011)
      let guests = [
        Guest(id: later, name: " beth ", notes: "No shellfish", dateCreated: now, dateModified: now),
        Guest(id: earlier, name: "Beth", dateCreated: earlierDay, dateModified: earlierDay),
      ]

      try database.write { db in
        let inserted = reversed ? Array(guests.reversed()) : guests
        try Guest.insert { inserted }.execute(db)
        try MealGuest.insert {
          MealGuest(
            id: SampleUUIDSequence.uuid(91_012), guestID: earlier, day: earlierDay, mealSlot: .dinner,
            dateCreated: earlierDay
          )
        }.execute(db)
        try MealGuest.insert {
          MealGuest(
            id: SampleUUIDSequence.uuid(91_013), guestID: later, day: today, mealSlot: .lunch,
            dateCreated: today
          )
        }.execute(db)

        let readRows = try GuestListRequest(today: today).fetch(db)
        #expect(readRows.count == 1)
        #expect(readRows[0].guest.id == earlier)
        #expect(readRows[0].mealCount == 2)
        #expect(try Guest.fetchAll(db).count == 2)
        let readHistory = try GuestHistoryRequest(guestID: earlier, today: today).fetch(db)
        #expect(readHistory.upcoming.map(\.day) == [today])
        #expect(readHistory.past.map(\.day) == [earlierDay])
        #expect(readHistory.upcoming.first?.otherGuestNames == [])

        try GuestRepository.rename(earlier, to: "Beth", in: db, now: now)
        let converged = try Guest.fetchAll(db)
        #expect(converged.count == 1)
        #expect(converged[0].id == earlier)
        #expect(converged[0].notes == "No shellfish")
        let attendance = try MealGuest.fetchAll(db)
        #expect(attendance.count == 2)
        #expect(attendance.allSatisfy { $0.guestID == earlier })
        #expect(Set(attendance.map(\.id)).count == 2)
      }
    }

    @Test
    func historyIncludesGuestOnlyMealsAndCalendarRows() throws {
      @Dependency(\.defaultDatabase) var database
      let today = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 13)))
      let past = Calendar.current.date(byAdding: .day, value: -1, to: today)!
      let menuStart = Calendar.current.date(byAdding: .day, value: -4, to: today)!
      let menuDinner = Calendar.current.date(byAdding: .day, value: 1, to: menuStart)!
      let future = Calendar.current.date(byAdding: .day, value: 2, to: today)!
      let guestID = SampleUUIDSequence.uuid(91_020)
      let otherID = SampleUUIDSequence.uuid(91_021)
      let now = today
      let dishID = SampleUUIDSequence.uuid(91_022)
      let menuID = SampleUUIDSequence.uuid(91_026)
      let placementID = SampleUUIDSequence.uuid(91_027)
      let otherMenuItemID = SampleUUIDSequence.uuid(91_028)
      let menuDinnerItemID = SampleUUIDSequence.uuid(91_029)

      try database.write { db in
        try Guest.insert {
          Guest(id: guestID, name: "Beth", dateCreated: now, dateModified: now)
        }.execute(db)
        try Guest.insert {
          Guest(id: otherID, name: "Tony", dateCreated: now, dateModified: now)
        }.execute(db)
        for (id, owner, day) in [
          (SampleUUIDSequence.uuid(91_023), guestID, past),
          (SampleUUIDSequence.uuid(91_024), otherID, past),
          (SampleUUIDSequence.uuid(91_025), guestID, future),
          (SampleUUIDSequence.uuid(91_030), guestID, menuDinner),
        ] {
          try MealGuest.insert {
            MealGuest(id: id, guestID: owner, day: day, mealSlot: .dinner, dateCreated: now)
          }.execute(db)
        }
        try MealPlanItem.insert {
          MealPlanItem(
            id: dishID, kind: .note, title: "Bring wine", scheduledDate: past, mealSlot: .dinner,
            sortOrder: 0, dateCreated: now, dateModified: now
          )
        }.execute(db)
        let recipeIDs = [SampleUUIDSequence.uuid(91_031), SampleUUIDSequence.uuid(91_032)]
        for (recipeID, title) in zip(recipeIDs, ["Roast chicken", "Green salad"]) {
          try Recipe.insert {
            Recipe(id: recipeID, title: title, dateCreated: now, dateModified: now)
          }.execute(db)
        }
        var uuids = SampleUUIDSequence(start: 91_100)
        let recipeItemIDs = try MealCalendarRepository.addRecipeItems(
          recipeIDs: recipeIDs, on: past, mealSlot: .dinner, notes: nil, in: db, now: now, uuid: { uuids.next() }
        )
        try Menu.insert {
          Menu(id: menuID, title: "Two Day Dinner", dayCount: 2, dateCreated: now, dateModified: now)
        }.execute(db)
        for item in [
          MenuItem(
            id: otherMenuItemID, menuID: menuID, kind: .note, title: "First day dish", dayOffset: 0,
            mealSlot: .dinner, sortOrder: 0, dateCreated: now, dateModified: now
          ),
          MenuItem(
            id: menuDinnerItemID, menuID: menuID, kind: .note, title: "Second day dish", dayOffset: 1,
            mealSlot: .dinner, sortOrder: 0, dateCreated: now, dateModified: now
          ),
        ] {
          try MenuItem.insert { item }.execute(db)
        }
        try MenuPlacement.insert {
          MenuPlacement(
            id: placementID, menuID: menuID, startDate: menuStart, dateCreated: now, dateModified: now
          )
        }.execute(db)

        let history = try GuestHistoryRequest(guestID: guestID, today: today).fetch(db)
        #expect(history.upcoming.count == 1)
        #expect(history.upcoming[0].rows.isEmpty)
        #expect(history.past.count == 2)
        #expect(history.past[0].otherGuestNames == ["Tony"])
        #expect(Set(history.past[0].rows.map(\.item.id)) == Set([dishID] + recipeItemIDs))
        #expect(history.past[0].rows.count == 3)
        #expect(history.past[1].day == menuDinner)
        #expect(history.past[1].rows.map(\.item.id) == [menuDinnerItemID])

        try MenuPlacement.find(placementID).update {
          $0.startDate = #bind(Calendar.current.date(byAdding: .day, value: -5, to: today)!)
        }.execute(db)
        let movedMenuHistory = try GuestHistoryRequest(guestID: guestID, today: today).fetch(db)
        #expect(movedMenuHistory.past[1].day == menuDinner)
        #expect(movedMenuHistory.past[1].rows.isEmpty)

        try GuestRepository.delete(guestID, in: db, now: now)
        #expect(try Guest.find(guestID).fetchOne(db) == nil)
        #expect(try MealGuest.fetchAll(db).map(\.guestID) == [otherID])
        #expect(try MealPlanItem.find(dishID).fetchOne(db) != nil)
      }
    }
  }
}
