import Dependencies
import Foundation
import Observation
import SQLiteData
import YesChefCore

struct CalendarPrepRequest: FetchKeyRequest {
  struct Value: Equatable, Sendable {
    var calendarSteps: [CalendarPrepStepRecord] = []
    var menuSteps: [PrepPlanStepRecord] = []
    var menus: [CoreMenu] = []
    var placements: [MenuPlacement] = []
    var dishes: [MealPlanItem] = []
  }

  func fetch(_ db: Database) throws -> Value {
    try Value(calendarSteps: CalendarPrepStepRecord.fetchAll(db), menuSteps: PrepPlanStepRecord.fetchAll(db),
      menus: CoreMenu.fetchAll(db), placements: MenuPlacement.fetchAll(db), dishes: MealPlanItem.fetchAll(db))
  }
}

@Observable
@MainActor
final class CalendarPrepModel {
  @ObservationIgnored @Fetch(CalendarPrepRequest()) var data = CalendarPrepRequest.Value()
  @ObservationIgnored @Dependency(\.defaultDatabase) var database
  @ObservationIgnored @Dependency(\.date.now) var now
  @ObservationIgnored @Dependency(\.uuid) var uuid
  var date: Date
  var errorMessage: String?

  init(date: Date) { self.date = date }

  var sections: [CalendarPrepSection] {
    CalendarPrepLayout.make(date: date, calendarSteps: data.calendarSteps, menuSteps: data.menuSteps,
      menus: data.menus, placements: data.placements, dishes: data.dishes)
  }

  /// The dishes a step can serve: those within 7 days of the shown date.
  var nearbyDishes: [MealPlanItem] {
    let day = Calendar.current.startOfDay(for: date)
    guard let lower = Calendar.current.date(byAdding: .day, value: -7, to: day),
      let upper = Calendar.current.date(byAdding: .day, value: 7, to: day) else { return [] }
    return data.dishes.filter { $0.scheduledDate >= lower && $0.scheduledDate <= upper }
      .sorted { $0.scheduledDate < $1.scheduledDate }
  }

  func write(_ action: (Database) throws -> Void) {
    do { try database.write(action) } catch { errorMessage = String(describing: error) }
  }

  func check(_ entry: CalendarPrepEntry) {
    write { db in
      switch entry.source {
      case let .calendar(step): try CalendarPrepRepository.setCompleted(id: step.id, at: entry.done ? nil : now, in: db)
      case let .menu(step, _, _): try PrepPlanStepRepository.setCompleted(id: step.id, at: entry.done ? nil : now, in: db)
      }
    }
  }

  func save(_ draft: PrepPlanStepEditorDraft) {
    let step = draft.step
    let original = data.calendarSteps.first { $0.id == draft.stepID }
    let workDate = original?.workDate ?? (original == nil ? Calendar.current.startOfDay(for: date) : nil)
    let value = CalendarPrepStep(workDate: workDate, session: step.session, task: step.task,
      serves: step.serves, makeAheadWindow: step.makeAheadWindow, timeOfDay: step.timeOfDay, sourceDish: step.sourceDish)
    write { db in
      if let id = draft.stepID { try CalendarPrepRepository.update(id: id, draft: value, in: db) }
      else { try CalendarPrepRepository.create(value, in: db, uuid: { uuid() }) }
    }
  }
}

