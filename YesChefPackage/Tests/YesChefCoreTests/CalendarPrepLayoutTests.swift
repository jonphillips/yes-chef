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
    let sections = CalendarPrepLayout.make(from: day, to: day, calendarSteps: calendarSteps, menuSteps: menuSteps,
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
      CalendarPrepLayout.make(from: date(offset), to: date(offset), calendarSteps: [], menuSteps: [step],
        menus: [menu], placements: placements, dishes: [])
        .first { $0.id == "today" }?.groups.first?.entries.first?.done
    }
    #expect(done(on: -20) == true)
    #expect(done(on: 0) == false)
  }

  @Test func rangeGroupsOpenDaysMenusAndAhead() throws {
    let day = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 22)))
    func date(_ offset: Int) -> Date { PlanningHandoffParser.date(offset: offset, from: day) }
    let menu = Menu(id: UUID(), title: "Christmas", dayCount: 1, dateCreated: day, dateModified: day)
    let placement = MenuPlacement(id: UUID(), menuID: menu.id, startDate: date(1), dateCreated: day, dateModified: day)
    let dish = MealPlanItem(id: UUID(), kind: .note, title: "Soup", scheduledDate: date(1), mealSlot: .dinner,
      sortOrder: 0, dateCreated: day, dateModified: day)
    let steps = [
      CalendarPrepStepRecord(id: UUID(), workDate: date(0), sortOrder: 0, session: "Morning", task: "Chop"),
      CalendarPrepStepRecord(id: UUID(), workDate: date(2), sortOrder: 0, session: "Morning", task: "Bake"),
      CalendarPrepStepRecord(id: UUID(), workDate: date(-2), sortOrder: 0, session: "Morning", task: "Open"),
      CalendarPrepStepRecord(id: UUID(), workDate: date(-1), sortOrder: 0, session: "Morning", task: "Done", completedAt: day),
      CalendarPrepStepRecord(id: UUID(), workDate: nil, sortOrder: 0, session: "Flexible", task: "Ahead", sourceDish: dish.id),
    ]
    let menuStep = PrepPlanStepRecord(id: UUID(), menuID: menu.id, sortOrder: 0, session: "Day of",
      task: "Serve", workDayOffset: 0)
    let sections = CalendarPrepLayout.make(from: day, to: date(2), calendarSteps: steps, menuSteps: [menuStep],
      menus: [menu], placements: [placement], dishes: [dish])
    func key(_ date: Date) -> String { "day:" + String(date.timeIntervalSinceReferenceDate) }
    #expect(sections.map(\.id) == ["open", key(day), key(date(1)), key(date(2)), "ahead"])
    #expect(sections[0].groups.flatMap(\.entries).map(\.id) == [steps[2].id.uuidString])
    #expect(sections[2].groups.map(\.title) == ["Christmas"])
    #expect(sections[2].groups[0].entries.map(\.id) == [menuStep.id.uuidString + placement.id.uuidString])
    #expect(sections[4].groups.flatMap(\.entries).map(\.id) == [steps[4].id.uuidString])

    let sameDay = CalendarPrepStepRecord(id: UUID(), workDate: date(1), sortOrder: 0, session: "Morning", task: "Peel")
    let mixed = CalendarPrepLayout.make(from: day, to: date(2), calendarSteps: steps + [sameDay], menuSteps: [menuStep],
      menus: [menu], placements: [placement], dishes: [dish])
    let dec23 = try #require(mixed.first { $0.id == key(date(1)) })
    #expect(dec23.groups.map(\.id) == ["calendar", placement.id.uuidString])

    let week = CalendarPrepLayout.make(from: date(-2), to: date(4), calendarSteps: steps, menuSteps: [menuStep],
      menus: [menu], placements: [placement], dishes: [dish])
    #expect(week.last?.id == "ahead")
    #expect(week.first { $0.id == key(date(1)) }?.groups.first?.title == "Christmas")
    #expect(week.last?.groups.flatMap(\.entries).contains { $0.id == steps[4].id.uuidString } == true)
  }
}
