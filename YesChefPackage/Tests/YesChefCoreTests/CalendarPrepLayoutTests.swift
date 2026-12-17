import Foundation
import Testing
import YesChefCore

struct CalendarPrepLayoutTests {
  @Test func groupsCalendarAndMenusAndShowsOpenAheadAndTomorrow() {
    let day = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 819_000_000))
    func date(_ offset: Int) -> Date { PlanningHandoffParser.date(offset: offset, from: day) }
    let menu = Menu(id: UUID(), title: "Holiday", dayCount: 2, dateCreated: day, dateModified: day)
    let placement = MenuPlacement(id: UUID(), menuID: menu.id, startDate: day, dateCreated: day, dateModified: day)
    let dish = MealPlanItem(id: UUID(), kind: .note, title: "Soup", scheduledDate: date(3), mealSlot: .dinner,
      sortOrder: 0, dateCreated: day, dateModified: day)
    let calendarSteps = [
      CalendarPrepStepRecord(id: UUID(), workDate: day, sortOrder: 0, session: "Morning", task: "Today"),
      CalendarPrepStepRecord(id: UUID(), workDate: date(-1), sortOrder: 1, session: "Morning", task: "Open"),
      CalendarPrepStepRecord(id: UUID(), workDate: date(-1), sortOrder: 2, session: "Morning", task: "Done", completedAt: day),
      CalendarPrepStepRecord(id: UUID(), workDate: nil, sortOrder: 3, session: "Flexible", task: "Ahead", sourceDish: dish.id),
      CalendarPrepStepRecord(id: UUID(), workDate: date(1), sortOrder: 4, session: "Morning", task: "Tomorrow"),
    ]
    let menuSteps = [
      PrepPlanStepRecord(id: UUID(), menuID: menu.id, sortOrder: 0, session: "Morning", task: "Menu today", workDayOffset: 0),
      PrepPlanStepRecord(id: UUID(), menuID: menu.id, sortOrder: 1, session: "Flexible", task: "Menu ahead"),
    ]
    let sections = CalendarPrepLayout.make(date: day, calendarSteps: calendarSteps, menuSteps: menuSteps,
      menus: [menu], placements: [placement], dishes: [dish])
    #expect(sections.map(\.id) == ["open:" + String(date(-1).timeIntervalSinceReferenceDate), "today", "ahead", "tomorrow"])
    let today = sections.first { $0.id == "today" }
    #expect(today?.groups.map(\.title) == [nil, "Holiday"])
    #expect(today?.groups.map { $0.entries.count } == [1, 1])
    #expect(sections.first?.groups.flatMap(\.entries).count == 1)
    #expect(sections.first { $0.id == "ahead" }?.groups.map { $0.entries.count } == [1, 1])
  }

  @Test func menuCompletionFollowsEachPlacement() {
    let day = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 819_000_000))
    func date(_ offset: Int) -> Date { PlanningHandoffParser.date(offset: offset, from: day) }
    let menu = Menu(id: UUID(), title: "Sunday", dayCount: 1, dateCreated: day, dateModified: day)
    let placements = [-20, 0].map {
      MenuPlacement(id: UUID(), menuID: menu.id, startDate: date($0), dateCreated: day, dateModified: day)
    }
    let step = PrepPlanStepRecord(id: UUID(), menuID: menu.id, sortOrder: 0, session: "Morning", task: "Chop",
      workDayOffset: 0, completedAt: date(-20))
    func done(on offset: Int) -> Bool? {
      CalendarPrepLayout.make(date: date(offset), calendarSteps: [], menuSteps: [step],
        menus: [menu], placements: placements, dishes: [])
        .first { $0.id == "today" }?.groups.first?.entries.first?.done
    }
    #expect(done(on: -20) == true)
    #expect(done(on: 0) == false)
  }
}
