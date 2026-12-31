import Foundation
import SQLiteData

@Table("calendarPrepSteps")
public struct CalendarPrepStepRecord: Codable, Identifiable, Equatable, Sendable {
  public let id: UUID
  public var workDate: Date?
  public var sortOrder: Int
  public var session: String
  public var task: String
  public var serves: String?
  public var makeAheadWindow: String?
  public var timeOfDay: Int?
  public var sourceDish: MealPlanItem.ID?
  public var completedAt: Date?

  public init(
    id: UUID, workDate: Date?, sortOrder: Int, session: String, task: String,
    serves: String? = nil, makeAheadWindow: String? = nil, timeOfDay: Int? = nil,
    sourceDish: MealPlanItem.ID? = nil, completedAt: Date? = nil
  ) {
    self.id = id
    self.workDate = workDate
    self.sortOrder = sortOrder
    self.session = session
    self.task = task
    self.serves = serves
    self.makeAheadWindow = makeAheadWindow
    self.timeOfDay = timeOfDay
    self.sourceDish = sourceDish
    self.completedAt = completedAt
  }
}

public struct CalendarPrepStep: Equatable, Sendable {
  public var workDate: Date?
  public var session: String
  public var task: String
  public var serves: String?
  public var makeAheadWindow: String?
  public var timeOfDay: Int?
  public var sourceDish: MealPlanItem.ID?

  public init(
    workDate: Date?, session: String, task: String, serves: String? = nil,
    makeAheadWindow: String? = nil, timeOfDay: Int? = nil, sourceDish: MealPlanItem.ID? = nil
  ) {
    self.workDate = workDate
    self.session = session
    self.task = task
    self.serves = serves
    self.makeAheadWindow = makeAheadWindow
    self.timeOfDay = timeOfDay
    self.sourceDish = sourceDish
  }

  public init(_ record: CalendarPrepStepRecord) {
    self.init(
      workDate: record.workDate, session: record.session, task: record.task, serves: record.serves,
      makeAheadWindow: record.makeAheadWindow, timeOfDay: record.timeOfDay, sourceDish: record.sourceDish
    )
  }

  fileprivate var contents: Contents {
    Contents(workDate: workDate, session: session, task: task, serves: serves, makeAheadWindow: makeAheadWindow,
      timeOfDay: timeOfDay, sourceDish: sourceDish)
  }

  fileprivate struct Contents: Hashable {
    var workDate: Date?
    var session: String
    var task: String
    var serves: String?
    var makeAheadWindow: String?
    var timeOfDay: Int?
    var sourceDish: MealPlanItem.ID?
  }

  fileprivate func record(id: UUID, order: Int, completedAt: Date?) throws -> CalendarPrepStepRecord {
    guard workDate != nil || sourceDish != nil else { throw CalendarPrepError.missingWorkDate }
    return CalendarPrepStepRecord(
      id: id, workDate: workDate, sortOrder: order, session: session, task: task, serves: serves,
      makeAheadWindow: makeAheadWindow, timeOfDay: timeOfDay, sourceDish: sourceDish, completedAt: completedAt
    )
  }
}

public enum CalendarPrepError: Error, Equatable, Sendable {
  case missingWorkDate
}

public enum CalendarPrepRepository {
  public static func create(_ draft: CalendarPrepStep, in db: Database, uuid: () -> UUID) throws {
    let order = try nextOrder(on: draft.workDate, in: db)
    let record = try draft.record(id: uuid(), order: order, completedAt: nil)
    try CalendarPrepStepRecord.insert { record }.execute(db)
  }

  static func update(id: UUID, draft: CalendarPrepStep, in db: Database) throws {
    guard let existing = try CalendarPrepStepRecord.find(id).fetchOne(db) else { return }
    let samePlacement = draft.workDate == existing.workDate && draft.timeOfDay == existing.timeOfDay
    let order = try samePlacement ? existing.sortOrder : nextOrder(on: draft.workDate, in: db)
    _ = try draft.record(id: id, order: order, completedAt: existing.completedAt)
    try CalendarPrepStepRecord.find(id).update {
      $0.workDate = #bind(draft.workDate)
      $0.sortOrder = #bind(order)
      $0.session = #bind(draft.session)
      $0.task = #bind(draft.task)
      $0.serves = #bind(draft.serves)
      $0.makeAheadWindow = #bind(draft.makeAheadWindow)
      $0.timeOfDay = #bind(draft.timeOfDay)
      $0.sourceDish = #bind(draft.sourceDish)
    }.execute(db)
  }

  private static func nextOrder(on date: Date?, in db: Database) throws -> Int {
    try CalendarPrepStepRecord.fetchAll(db)
      .filter { $0.workDate == date }.map(\.sortOrder).max().map { $0 + 1 } ?? 0
  }

  public static func delete(id: UUID, in db: Database) throws {
    try CalendarPrepStepRecord.find(id).delete().execute(db)
  }

  public static func delete(for dish: MealPlanItem.ID, in db: Database) throws {
    try CalendarPrepStepRecord.where { $0.sourceDish.eq(dish) }.delete().execute(db)
  }

  public static func setCompleted(id: UUID, at date: Date?, in db: Database) throws {
    try CalendarPrepStepRecord.find(id).update { $0.completedAt = #bind(date) }.execute(db)
  }

  public static func reorder(id: UUID, direction: MenuItemMoveDirection, in db: Database) throws {
    guard let step = try CalendarPrepStepRecord.find(id).fetchOne(db) else { return }
    var rows = try CalendarPrepStepRecord.fetchAll(db).filter { $0.workDate == step.workDate }
      .sorted { $0.sortOrder == $1.sortOrder ? $0.id.uuidString < $1.id.uuidString : $0.sortOrder < $1.sortOrder }
    guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
    let neighbor = direction == .earlier ? index - 1 : index + 1
    guard rows.indices.contains(neighbor) else { return }
    rows.swapAt(index, neighbor)
    for (order, row) in rows.enumerated() {
      try CalendarPrepStepRecord.find(row.id).update { $0.sortOrder = #bind(order) }.execute(db)
    }
  }

  public static func steps(from: Date, to: Date, in db: Database) throws -> [CalendarPrepStepRecord] {
    let dishes = Dictionary(uniqueKeysWithValues: try MealPlanItem.fetchAll(db).map { ($0.id, $0.scheduledDate) })
    return try CalendarPrepStepRecord.fetchAll(db).filter { step in
      let date = step.workDate ?? step.sourceDish.flatMap { dishes[$0] }
      return date.map { $0 >= from && $0 <= to } ?? false
    }.sorted {
      if $0.workDate != $1.workDate { return ($0.workDate ?? .distantFuture) < ($1.workDate ?? .distantFuture) }
      return $0.sortOrder == $1.sortOrder ? $0.id.uuidString < $1.id.uuidString : $0.sortOrder < $1.sortOrder
    }
  }

  /// The steps `replace` owns (ADR-0073 Amendment 1-A4): those for one of `looseItemIDs`, plus those with no
  /// dish, or a dish that no longer exists, whose `workDate` is in the range.
  public static func scopedSteps(
    from: Date, to: Date, looseItemIDs: Set<MealPlanItem.ID>, in db: Database
  ) throws -> [CalendarPrepStepRecord] {
    let existingDishes = Set(try MealPlanItem.fetchAll(db).map(\.id))
    return try CalendarPrepStepRecord.fetchAll(db).filter { step in
      if let dish = step.sourceDish, existingDishes.contains(dish) { return looseItemIDs.contains(dish) }
      return step.workDate.map { $0 >= from && $0 <= to } ?? false
    }
  }

  public static func replace(
    _ drafts: [CalendarPrepStep], from: Date, to: Date, looseItemIDs: Set<MealPlanItem.ID>,
    in db: Database, uuid: () -> UUID
  ) throws {
    let scoped = try scopedSteps(from: from, to: to, looseItemIDs: looseItemIDs, in: db)
    var candidates = Dictionary(grouping: scoped) { CalendarPrepStep($0).contents }
    var survivors = Set<UUID>()
    for (order, draft) in drafts.enumerated() {
      var matches = candidates[draft.contents] ?? []
      let match = matches.isEmpty ? nil : matches.removeFirst()
      candidates[draft.contents] = matches
      let row = try draft.record(id: match?.id ?? uuid(), order: order, completedAt: match?.completedAt)
      survivors.insert(row.id)
      try CalendarPrepStepRecord.upsert { row }.execute(db)
    }
    for row in scoped where !survivors.contains(row.id) {
      try CalendarPrepStepRecord.find(row.id).delete().execute(db)
    }
  }
}

public struct CalendarPrepEntry: Equatable, Identifiable, Sendable {
  public enum Source: Equatable, Sendable {
    case calendar(CalendarPrepStepRecord)
    case menu(PrepPlanStepRecord, MenuPlacement, Menu)
  }

  public var source: Source
  public var done: Bool
  public var id: String {
    switch source {
    case let .calendar(step): return step.id.uuidString
    case let .menu(step, placement, _): return step.id.uuidString + placement.id.uuidString
    }
  }
}

public struct CalendarPrepSection: Equatable, Identifiable, Sendable {
  public var id: String
  public var title: String
  public var groups: [Group]

  public struct Group: Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String?
    public var entries: [CalendarPrepEntry]
  }
}

public enum CalendarPrepLayout {
  public static func make(from: Date, to: Date, calendarSteps: [CalendarPrepStepRecord], menuSteps: [PrepPlanStepRecord],
    menus: [Menu], placements: [MenuPlacement], dishes: [MealPlanItem], calendar: Calendar = .current
  ) -> [CalendarPrepSection] {
    let day = calendar.startOfDay(for: from)
    let end = max(day, calendar.startOfDay(for: to))
    let isRange = day != end
    let lower = calendar.date(byAdding: .day, value: -7, to: day) ?? day
    let upper = calendar.date(byAdding: .day, value: 7, to: end) ?? end
    let tomorrow = calendar.date(byAdding: .day, value: 1, to: day) ?? day
    let dishDates = Dictionary(uniqueKeysWithValues: dishes.map { ($0.id, $0.scheduledDate) })
    var sections: [String: [String: CalendarPrepSection.Group]] = [:]
    var groupOrder: [String] = ["calendar"]
    func section(for work: Date?, dishDate: Date?, done: Bool) -> String? {
      if let work {
        let work = calendar.startOfDay(for: work)
        if work >= lower && work < day && !done {
          return isRange ? "open" : "open:" + String(work.timeIntervalSinceReferenceDate)
        }
        if isRange, work >= day, work <= end { return "day:" + String(work.timeIntervalSinceReferenceDate) }
        if work == day { return "today" }
        if work == tomorrow { return "tomorrow" }
      } else if let dishDate {
        let dishDay = calendar.startOfDay(for: dishDate)
        if isRange ? (dishDay >= day && dishDay <= end) : (dishDate >= tomorrow && dishDate <= upper) {
          return "ahead"
        }
      }
      return nil
    }
    func add(_ entry: CalendarPrepEntry, section: String, group: String, title: String?) {
      var groups = sections[section] ?? [:]
      if groups[group] == nil { groups[group] = .init(id: group, title: title, entries: []) }
      groups[group]?.entries.append(entry)
      sections[section] = groups
    }
    for step in calendarSteps.sorted(by: { $0.sortOrder < $1.sortOrder }) {
      let done = step.completedAt != nil
      guard let key = section(for: step.workDate, dishDate: step.sourceDish.flatMap { dishDates[$0] }, done: done) else { continue }
      add(.init(source: .calendar(step), done: done), section: key, group: "calendar", title: nil)
    }
    let menuByID = Dictionary(uniqueKeysWithValues: menus.map { ($0.id, $0) })
    for placement in placements.sorted(by: {
      $0.startDate == $1.startDate ? $0.id.uuidString < $1.id.uuidString : $0.startDate < $1.startDate
    }) {
      let start = calendar.startOfDay(for: placement.startDate)
      guard start >= lower, start <= upper, let menu = menuByID[placement.menuID] else { continue }
      let steps = menuSteps.filter { $0.menuID == menu.id }.sorted { $0.sortOrder < $1.sortOrder }
      let menuPlacements = placements.filter { $0.menuID == menu.id }
      let group = placement.id.uuidString
      groupOrder.append(group)
      let lastDay = calendar.date(byAdding: .day, value: max(menu.dayCount, 1) - 1,
        to: start) ?? start
      for step in steps {
        let work = step.workDayOffset.flatMap { MenuPlacementDay.date(for: $0, from: placement, calendar: calendar) }
        let done = PrepPlanProgress.doneStepIDs(steps: steps, dayCount: menu.dayCount, placements: menuPlacements,
          today: isRange ? (work ?? max(day, start)) : day, calendar: calendar).contains(step.id)
        let key = work == nil
          ? (lastDay >= day && (!isRange || start <= end) ? "ahead" : nil)
          : section(for: work, dishDate: nil, done: done)
        guard let key else { continue }
        add(.init(source: .menu(step, placement, menu), done: done), section: key, group: group, title: menu.title)
      }
    }
    let open = isRange ? ["open"] : sections.keys.filter { $0.hasPrefix("open:") }.sorted {
      (Double($0.dropFirst(5)) ?? 0) < (Double($1.dropFirst(5)) ?? 0)
    }
    let days = sections.keys.filter { $0.hasPrefix("day:") }.sorted {
      (Double($0.dropFirst(4)) ?? 0) < (Double($1.dropFirst(4)) ?? 0)
    }
    let keys = isRange ? open + days + ["ahead"] : open + ["today", "ahead", "tomorrow"]
    return keys.compactMap { key in
      guard let groups = sections[key], !groups.isEmpty else { return nil }
      let title: String
      switch key {
      case "today": title = calendar.isDateInToday(day) ? "Today" : day.formatted(date: .abbreviated, time: .omitted)
      case "ahead": title = "Get ahead"
      case "tomorrow": title = "Tomorrow"
      case "open": title = "Still open · before " + day.formatted(date: .abbreviated, time: .omitted)
      default:
        if key.hasPrefix("day:") {
          let date = Date(timeIntervalSinceReferenceDate: Double(key.dropFirst(4)) ?? 0)
          title = calendar.isDateInToday(date) ? "Today" : date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        } else {
          let date = Date(timeIntervalSinceReferenceDate: Double(key.dropFirst(5)) ?? 0)
          title = "Still open · " + date.formatted(date: .abbreviated, time: .omitted)
        }
      }
      return CalendarPrepSection(id: key, title: title, groups: groupOrder.compactMap { groups[$0] })
    }
  }
}
