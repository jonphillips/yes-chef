import Dependencies
import Foundation
import Testing
import YesChefCore
@testable import YesChef

@Suite
@MainActor
struct CalendarPrepModelTests {
  @Test func rangeMovesByItsLengthAndDefaultsNewStepsToToday() throws {
    let calendar = Calendar.current
    let today = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 900_700_000))
    let from = try #require(calendar.date(byAdding: .day, value: -2, to: today))
    let to = try #require(calendar.date(byAdding: .day, value: 1, to: today))
    try withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = today
      $0.uuid = .incrementing
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let model = CalendarPrepModel(date: from)
      model.setRange(from: from, to: to)
      var draft = model.newStepDraft
      #expect(draft.calendarWorkDate == today)
      draft.task = "Chop"
      model.save(draft)
      let savedDate = try database.read { db in try CalendarPrepStepRecord.fetchAll(db).first?.workDate }
      #expect(savedDate == today)
      model.moveRange(1)
      #expect(model.from == calendar.date(byAdding: .day, value: 4, to: from))
      #expect(model.to == calendar.date(byAdding: .day, value: 4, to: to))
      #expect(model.newStepDraft.calendarWorkDate == model.from)
      model.moveRange(-1)
      #expect(model.from == from)
      #expect(model.to == to)
      let dec20 = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 20)))
      let dec26 = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 26)))
      model.setRange(from: dec20, to: dec26)
      model.moveRange(1)
      #expect(model.from == calendar.date(from: DateComponents(year: 2026, month: 12, day: 27)))
      #expect(model.to == calendar.date(from: DateComponents(year: 2027, month: 1, day: 2)))
      #expect(model.errorMessage == nil)
    }
  }
}
