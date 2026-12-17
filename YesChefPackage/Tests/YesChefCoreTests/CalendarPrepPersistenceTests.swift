import Dependencies
import Foundation
import Testing
import YesChefCore

extension RecipeCoreTests {
  @Test func calendarPrepDeletionAndReplacementRespectDishScope() throws {
    @Dependency(\.defaultDatabase) var database
    let day = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 819_000_000))
    let later = PlanningHandoffParser.date(offset: 2, from: day)
    let first = MealPlanItem(id: UUID(), kind: .note, title: "Soup", scheduledDate: day, mealSlot: .dinner,
      sortOrder: 0, dateCreated: day, dateModified: day)
    let second = MealPlanItem(id: UUID(), kind: .note, title: "Salad", scheduledDate: day, mealSlot: .dinner,
      sortOrder: 1, dateCreated: day, dateModified: day)
    let keep = UUID()
    let other = UUID()
    let outside = UUID()
    try database.write { db in
      for item in [first, second] { try MealPlanItem.insert { item }.execute(db) }
      for step in [
        CalendarPrepStepRecord(id: keep, workDate: day, sortOrder: 0, session: "Morning", task: "Chop",
          sourceDish: first.id, completedAt: day),
        CalendarPrepStepRecord(id: other, workDate: day, sortOrder: 1, session: "Morning", task: "Toss",
          sourceDish: second.id),
        CalendarPrepStepRecord(id: outside, workDate: later, sortOrder: 0, session: "Morning", task: "Bake"),
      ] { try CalendarPrepStepRecord.insert { step }.execute(db) }
      try CalendarPrepRepository.replace([.init(workDate: day, session: "Morning", task: "Chop", sourceDish: first.id)],
        from: day, to: day, looseItemIDs: [first.id], in: db, uuid: { UUID() })
      #expect(try CalendarPrepStepRecord.find(keep).fetchOne(db)?.completedAt == day)
      #expect(try CalendarPrepStepRecord.find(other).fetchOne(db) != nil)
      #expect(try CalendarPrepStepRecord.find(outside).fetchOne(db) != nil)
      try MealCalendarRepository.deleteItem(itemID: first.id, in: db)
      #expect(try CalendarPrepStepRecord.find(keep).fetchOne(db) == nil)
      #expect(try CalendarPrepStepRecord.find(other).fetchOne(db) != nil)
      #expect(try CalendarPrepStepRecord.find(outside).fetchOne(db) != nil)
    }
  }

  @Test func bringingInMovesDatedAndUndatedCalendarPrep() throws {
    @Dependency(\.defaultDatabase) var database
    let day = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 819_000_000))
    let next = PlanningHandoffParser.date(offset: 1, from: day)
    let later = PlanningHandoffParser.date(offset: 5, from: day)
    let menu = Menu(id: UUID(), title: "Weekend", dayCount: 3, dateCreated: day, dateModified: day)
    let placement = MenuPlacement(id: UUID(), menuID: menu.id, startDate: day, dateCreated: day, dateModified: day)
    let dish = MealPlanItem(id: UUID(), kind: .note, title: "Soup", scheduledDate: next, mealSlot: .dinner,
      sortOrder: 0, dateCreated: day, dateModified: day)
    let other = MealPlanItem(id: UUID(), kind: .note, title: "Salad", scheduledDate: later, mealSlot: .dinner,
      sortOrder: 0, dateCreated: day, dateModified: day)
    let dated = UUID()
    let flexible = UUID()
    let untouched = UUID()
    try database.write { db in
      try Menu.insert { menu }.execute(db)
      try MenuPlacement.insert { placement }.execute(db)
      for item in [dish, other] { try MealPlanItem.insert { item }.execute(db) }
      for step in [
        CalendarPrepStepRecord(id: dated, workDate: day, sortOrder: 0, session: "Morning", task: "Chop",
          sourceDish: dish.id, completedAt: day),
        CalendarPrepStepRecord(id: flexible, workDate: nil, sortOrder: 1, session: "Flexible", task: "Stock",
          sourceDish: dish.id, completedAt: next),
        CalendarPrepStepRecord(id: untouched, workDate: day, sortOrder: 2, session: "Morning", task: "Toss",
          sourceDish: other.id),
      ] { try CalendarPrepStepRecord.insert { step }.execute(db) }
      _ = try MenuRepository.bringIn(menuID: menu.id, in: db, now: day, uuid: { UUID() })
      let moved = try #require(MenuItem.where { $0.menuID.eq(menu.id) }.fetchAll(db).first { $0.title == "Soup" })
      let steps = try PrepPlanStepRepository.steps(for: menu.id, in: db)
      let datedStep = try #require(steps.first { $0.id == dated })
      let flexibleStep = try #require(steps.first { $0.id == flexible })
      #expect(datedStep.sourceDish == moved.id)
      #expect(datedStep.workDayOffset == 0)
      #expect(datedStep.completedAt == day)
      #expect(flexibleStep.sourceDish == moved.id)
      #expect(flexibleStep.workDayOffset == nil)
      #expect(flexibleStep.completedAt == next)
      #expect(try CalendarPrepStepRecord.find(dated).fetchOne(db) == nil)
      #expect(try CalendarPrepStepRecord.find(flexible).fetchOne(db) == nil)
      #expect(try CalendarPrepStepRecord.find(untouched).fetchOne(db)?.sourceDish == other.id)
    }
  }
}

extension RecipeCoreTests {
  @Test
  func bringInPlacesCalendarPrepByTimeAndPreservesItsIdentity() throws {
    @Dependency(\.defaultDatabase) var database
    let start = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 819_000_000))
    let day = PlanningHandoffParser.date(offset: 1, from: start)
    let menu = Menu(id: UUID(), title: "Three days", dayCount: 3, dateCreated: start, dateModified: start)
    let placement = MenuPlacement(id: UUID(), menuID: menu.id, startDate: start, dateCreated: start, dateModified: start)
    let dish = MealPlanItem(id: UUID(), kind: .note, title: "Soup", scheduledDate: day, mealSlot: .dinner,
      sortOrder: 0, dateCreated: start, dateModified: start)
    let movedID = UUID()
    try database.write { db in
      try Menu.insert { menu }.execute(db)
      try MenuPlacement.insert { placement }.execute(db)
      try MealPlanItem.insert { dish }.execute(db)
      for step in [
        PrepPlanStepRecord(id: UUID(), menuID: menu.id, sortOrder: 0, session: "Day of", task: "Early",
          timeOfDay: 480, workDayOffset: 1),
        PrepPlanStepRecord(id: UUID(), menuID: menu.id, sortOrder: 1, session: "Day of", task: "Late",
          timeOfDay: 840, workDayOffset: 1),
      ] { try PrepPlanStepRecord.insert { step }.execute(db) }
      try CalendarPrepStepRecord.insert {
        CalendarPrepStepRecord(id: movedID, workDate: day, sortOrder: 0, session: "Day of", task: "Middle",
          timeOfDay: 720, sourceDish: dish.id, completedAt: start)
      }.execute(db)
      _ = try MenuRepository.bringIn(menuID: menu.id, in: db, now: start, uuid: { UUID() })
      let steps = try PrepPlanStepRepository.steps(for: menu.id, in: db)
      #expect(steps.map(\.task) == ["Early", "Middle", "Late"])
      #expect(steps[1].id == movedID)
      #expect(steps[1].completedAt == start)
      #expect(steps[1].sourceDish != dish.id)
      #expect(try CalendarPrepStepRecord.find(movedID).fetchOne(db) == nil)
      #expect(try MealPlanItem.find(dish.id).fetchOne(db) == nil)
    }
  }
}
