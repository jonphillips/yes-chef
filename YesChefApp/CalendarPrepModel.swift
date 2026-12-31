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
  var from: Date
  var to: Date
  var errorMessage: String?

  init(date: Date) {
    let day = Calendar.current.startOfDay(for: date)
    from = day
    to = day
  }

  var sections: [CalendarPrepSection] {
    CalendarPrepLayout.make(from: from, to: to, calendarSteps: data.calendarSteps, menuSteps: data.menuSteps,
      menus: data.menus, placements: data.placements, dishes: data.dishes)
  }

  var nearbyDishes: [MealPlanItem] {
    guard let lower = Calendar.current.date(byAdding: .day, value: -7, to: from),
      let upper = Calendar.current.date(byAdding: .day, value: 7, to: to) else { return [] }
    return data.dishes.filter { Calendar.current.startOfDay(for: $0.scheduledDate) >= lower
      && Calendar.current.startOfDay(for: $0.scheduledDate) <= upper }
      .sorted { $0.scheduledDate < $1.scheduledDate }
  }

  var newStepDraft: PrepPlanStepEditorDraft {
    let today = Calendar.current.startOfDay(for: now)
    var draft = PrepPlanStepEditorDraft()
    draft.calendarWorkDate = (from...to).contains(today) ? today : from
    return draft
  }

  func setRange(from: Date, to: Date) {
    self.from = Calendar.current.startOfDay(for: from)
    self.to = max(self.from, Calendar.current.startOfDay(for: to))
  }

  func moveRange(_ direction: Int) {
    let calendar = Calendar.current
    let length = (calendar.dateComponents([.day], from: from, to: to).day ?? 0) + 1
    guard let start = calendar.date(byAdding: .day, value: direction * length, to: from),
      let end = calendar.date(byAdding: .day, value: direction * length, to: to) else { return }
    setRange(from: start, to: end)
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
    let value = CalendarPrepStep(workDate: draft.calendarWorkDate, session: step.session, task: step.task,
      serves: step.serves, makeAheadWindow: step.makeAheadWindow, timeOfDay: draft.timeOfDay, sourceDish: step.sourceDish)
    write { db in
      if let opened = draft.openedCalendar { try CalendarPrepRepository.update(opened: opened, draft: value, in: db) }
      else { try CalendarPrepRepository.create(value, in: db, uuid: { uuid() }) }
    }
  }
}

