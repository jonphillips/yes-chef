import Dependencies
import Foundation
import LLMClientKit
import SQLiteData

/// The rows a person can address and edit in a menu's prep plan. `sourceDish` is a
/// loose ID: this synced child already has its one CloudKit-compatible parent FK,
/// `menuID`.
@Table("prepPlanSteps")
public struct PrepPlanStepRecord: Codable, Identifiable, Equatable, Sendable {
  public let id: UUID
  public var menuID: Menu.ID
  public var sortOrder: Int
  public var session: String
  public var task: String
  public var serves: String?
  public var makeAheadWindow: String?
  public var timeOfDay: Int?
  public var sourceDish: MenuItem.ID?
  public var workDayOffset: Int?
  public var completedAt: Date?

  public init(
    id: UUID,
    menuID: Menu.ID,
    sortOrder: Int,
    session: String,
    task: String,
    serves: String? = nil,
    makeAheadWindow: String? = nil,
    timeOfDay: Int? = nil,
    sourceDish: MenuItem.ID? = nil,
    workDayOffset: Int? = nil,
    completedAt: Date? = nil
  ) {
    self.id = id
    self.menuID = menuID
    self.sortOrder = sortOrder
    self.session = session
    self.task = task
    self.serves = serves
    self.makeAheadWindow = makeAheadWindow?.cleanedPrepPlanText
    self.timeOfDay = timeOfDay
    self.sourceDish = sourceDish
    self.workDayOffset = workDayOffset
    self.completedAt = completedAt
  }

}

public enum PrepPlanTime {
  public static func minutes(from value: String) -> Int? {
    guard let match = value.range(of: #"^(\d{1,2}):(\d{2})$"#, options: .regularExpression) else { return nil }
    let pieces = value[match].split(separator: ":")
    guard pieces.count == 2, let hour = Int(pieces[0]), let minute = Int(pieces[1]), hour < 24, minute < 60 else { return nil }
    return hour * 60 + minute
  }

  public static func string(from minutes: Int) -> String? {
    guard (0..<1440).contains(minutes) else { return nil }
    return String(format: "%02d:%02d", minutes / 60, minutes % 60)
  }
}

/// The picker vocabulary for new human-authored prep-plan rows. Existing and
/// custom labels remain valid through the explicit `.other` escape hatch.
public enum PrepPlanSessionBand: String, CaseIterable, Identifiable, Sendable {
  case flexible
  case earlierInWeek
  case dayBefore
  case dayOf
  case atService
  case other

  public var id: Self { self }

  public var title: String {
    switch self {
    case .flexible: "Flexible / get ahead"
    case .earlierInWeek: "Earlier in the week"
    case .dayBefore: "The day before"
    case .dayOf: "The day of"
    case .atService: "At service"
    case .other: "Other session"
    }
  }

  /// Maps legacy and model-authored session prose onto a display band without
  /// changing the persisted session label.
  public init?(matching session: String) {
    let normalized = session.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if normalized.contains("anytime")
      || normalized.contains("flexible")
      || normalized.contains("get ahead") {
      self = .flexible
      return
    }
    guard let band = Self.allCases.first(where: { $0.title.lowercased() == normalized }) else {
      return nil
    }
    self = band
  }
}

public struct PrepPlanStep: Codable, Equatable, Sendable {
  public var session: String
  public var task: String
  public var serves: String?
  public var makeAheadWindow: String?
  public var timeOfDay: Int?
  public var sourceDish: MenuItem.ID?
  public var workDayOffset: Int?

  public init(
    session: String,
    task: String,
    serves: String? = nil,
    makeAheadWindow: String? = nil,
    timeOfDay: Int? = nil,
    sourceDish: MenuItem.ID? = nil,
    workDayOffset: Int? = nil
  ) {
    self.session = session
    self.task = task
    self.serves = serves
    self.makeAheadWindow = makeAheadWindow?.cleanedPrepPlanText
    self.timeOfDay = timeOfDay
    self.sourceDish = sourceDish
    self.workDayOffset = workDayOffset
  }

  public init(_ record: PrepPlanStepRecord) {
    self.init(
      session: record.session,
      task: record.task,
      serves: record.serves,
      makeAheadWindow: record.makeAheadWindow,
      timeOfDay: record.timeOfDay,
      sourceDish: record.sourceDish,
      workDayOffset: record.workDayOffset
    )
  }

  private enum CodingKeys: String, CodingKey {
    case session
    case when
    case task
    case serves
    case makeAheadWindow
    case time
    case sourceDish
    case workDay
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    session = try container.decodeIfPresent(String.self, forKey: .session)
      ?? container.decode(String.self, forKey: .when)
    task = try container.decode(String.self, forKey: .task)
    serves = try container.decodeIfPresent(String.self, forKey: .serves)
    makeAheadWindow = try container.decodeIfPresent(String.self, forKey: .makeAheadWindow)?.cleanedPrepPlanText
    if let rawTime = try? container.decode(String.self, forKey: .time) {
      timeOfDay = PrepPlanTime.minutes(from: rawTime)
    } else {
      timeOfDay = nil
    }
    sourceDish = try container.decodeIfPresent(MenuItem.ID.self, forKey: .sourceDish)
    workDayOffset = try container.decodeIfPresent(Int.self, forKey: .workDay).map { $0 - 1 }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(session, forKey: .session)
    try container.encode(task, forKey: .task)
    try container.encodeIfPresent(serves, forKey: .serves)
    try container.encodeIfPresent(makeAheadWindow, forKey: .makeAheadWindow)
    try container.encodeIfPresent(timeOfDay.flatMap(PrepPlanTime.string(from:)), forKey: .time)
    try container.encodeIfPresent(sourceDish, forKey: .sourceDish)
    try container.encodeIfPresent(workDayOffset.map { $0 + 1 }, forKey: .workDay)
  }
}

public struct MenuPrepPlan: Equatable, Sendable {
  public struct EditableReviewParseResult: Equatable, Sendable {
    public var plan: MenuPrepPlan
    public var unparsedLines: [String]
    public var outOfRangeDayCount: Int

    public init(plan: MenuPrepPlan, unparsedLines: [String], outOfRangeDayCount: Int = 0) {
      self.plan = plan
      self.unparsedLines = unparsedLines
      self.outOfRangeDayCount = outOfRangeDayCount
    }
  }

  public var steps: [PrepPlanStep]
  public var outOfRangeDayCount: Int

  public init(steps: [PrepPlanStep] = [], outOfRangeDayCount: Int = 0) {
    self.steps = steps
    self.outOfRangeDayCount = outOfRangeDayCount
  }

  public func rendered() -> String {
    editableReviewText()
  }

  public func editableReviewText(dayCount: Int = 1) -> String {
    var lines: [String] = []
    var previousGroup: (day: Int?, session: String)?
    for step in steps {
      let day = dayCount > 1 ? step.workDayOffset.map { $0 + 1 } : nil
      let group = (day: day, session: step.session)
      if previousGroup?.day != group.day || previousGroup?.session != group.session {
        let header = day.map { "Day \($0) · \(step.session)" } ?? step.session
        lines.append("\(header):")
        previousGroup = group
      }
      lines.append("- \(step.renderedEditableReviewLine)")
      if let makeAheadWindow = step.makeAheadWindow {
        lines.append("  Keeps: \(makeAheadWindow)")
      }
      if let timeOfDay = step.timeOfDay, let time = PrepPlanTime.string(from: timeOfDay) {
        lines.append("  Time: \(time)")
      }
    }
    return lines.joined(separator: "\n")
  }

  public func applyingEditableReviewText(_ text: String, dayCount: Int = 1) -> MenuPrepPlan {
    parsingEditableReviewText(text, dayCount: dayCount).plan
  }

  public func parsingEditableReviewText(_ text: String, dayCount: Int = 1) -> EditableReviewParseResult {
    var session: String?
    var workDayOffset: Int?
    var revisedSteps: [PrepPlanStep] = []
    var unparsedLines: [String] = []
    var outOfRangeDayCount = 0
    var previousLineWasStep = false

    for rawLine in text.components(separatedBy: .newlines) {
      let line = rawLine.cleanedEditablePrepPlanLine
      guard !line.isEmpty else {
        previousLineWasStep = false
        continue
      }

      if rawLine.isEditablePrepPlanSessionHeader, let parsedHeader = line.editablePrepPlanHeader(dayCount: dayCount) {
        session = parsedHeader.session
        workDayOffset = parsedHeader.workDayOffset
        if dayCount > 1, workDayOffset == nil, line.hasOutOfRangeWorkDayHeader(dayCount: dayCount) {
          outOfRangeDayCount += 1
        }
        previousLineWasStep = false
        continue
      }

      guard let session else {
        unparsedLines.append(rawLine)
        previousLineWasStep = false
        continue
      }
      guard rawLine.isEditablePrepPlanBullet else {
        if previousLineWasStep,
          line.hasPrefix("Keeps:"),
          let window = String(line.dropFirst("Keeps:".count)).cleanedPrepPlanText,
          !revisedSteps.isEmpty {
          revisedSteps[revisedSteps.count - 1].makeAheadWindow = window
          previousLineWasStep = true
          continue
        }
        if previousLineWasStep, line.hasPrefix("Time:"), !revisedSteps.isEmpty {
          let rawTime = String(line.dropFirst("Time:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
          if let time = PrepPlanTime.minutes(from: rawTime) {
            if revisedSteps[revisedSteps.count - 1].workDayOffset != nil {
              revisedSteps[revisedSteps.count - 1].timeOfDay = time
            }
            previousLineWasStep = true
            continue
          }
        }
        unparsedLines.append(rawLine)
        previousLineWasStep = false
        continue
      }
      guard let parsedLine = PrepPlanStep.editableReviewLine(line) else {
        unparsedLines.append(rawLine)
        previousLineWasStep = false
        continue
      }
      revisedSteps.append(
        PrepPlanStep(
          session: session,
          task: parsedLine.task,
          serves: parsedLine.serves,
          makeAheadWindow: nil,
          timeOfDay: nil,
          workDayOffset: workDayOffset
        )
      )
      previousLineWasStep = true
    }

    return EditableReviewParseResult(
      plan: MenuPrepPlan(steps: revisedSteps),
      unparsedLines: unparsedLines,
      outOfRangeDayCount: outOfRangeDayCount
    )
  }

}

private extension String {
  func editablePrepPlanHeader(dayCount: Int) -> (session: String, workDayOffset: Int?)? {
    guard dayCount > 1 else {
      guard let session = editablePrepPlanSession else { return nil }
      return (session, nil)
    }
    let header = trimmingCharacters(in: CharacterSet(charactersIn: ":"))
    guard let range = header.range(of: #"^Day\s+(-?\d+)(?:(?:\s*[·—–\-:]\s*|\s+)(.*))?$"#, options: [.regularExpression, .caseInsensitive]) else {
      guard let session = editablePrepPlanSession else { return nil }
      return (session, nil)
    }
    let match = String(header[range])
    guard let dayRange = match.range(of: #"-?\d+"#, options: .regularExpression),
      let day = Int(match[dayRange]) else { return nil }
    let suffix = String(match[dayRange.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " ·—–-:"))
    let session = suffix.isEmpty ? "Any time" : suffix
    guard day >= -6, day <= dayCount else { return (session, nil) }
    return (session, day - 1)
  }

  func hasOutOfRangeWorkDayHeader(dayCount: Int) -> Bool {
    let header = trimmingCharacters(in: CharacterSet(charactersIn: ":"))
    guard let range = header.range(of: #"^Day\s+(-?\d+)(?:(?:\s*[·—–\-:]\s*|\s+).*)?$"#, options: [.regularExpression, .caseInsensitive]),
      let dayRange = header[range].range(of: #"-?\d+"#, options: .regularExpression),
      let day = Int(header[range][dayRange]) else { return false }
    return day < -6 || day > dayCount
  }
}

private extension PrepPlanStep {
  var renderedEditableReviewLine: String {
    guard let serves else { return task }
    return "\(task) → \(serves)"
  }

  static func editableReviewLine(_ line: String) -> (task: String, serves: String?)? {
    let pieces: [Substring]
    if line.contains("→") {
      pieces = line.split(separator: "→", maxSplits: 1, omittingEmptySubsequences: false)
    } else {
      pieces = line.split(separator: "->", maxSplits: 1, omittingEmptySubsequences: false)
    }
    guard let task = String(pieces[0]).cleanedPrepPlanText else { return nil }
    guard pieces.count == 2 else { return (task, nil) }
    guard let serves = String(pieces[1]).cleanedPrepPlanText else { return nil }
    return (task, serves)
  }
}

public enum MenuPrepPlanCoding {
  public static func decode(_ data: Data?) -> [PrepPlanStep] {
    guard let data else { return [] }
    return (try? JSONDecoder().decode([PrepPlanStep].self, from: data)) ?? []
  }
}

public struct MenuPrepPlanClient: Sendable {
  public static let makeAheadAndLeftoversGuidance = "When a dish keeps for days, schedule it so about 3 days of keeping remain after the meal it feeds: a sauce that keeps a week is made no more than 4 days before. Follow windows in hours, or of a few days or less, as written. The make-ahead preferences can change the 3 days."
  public static let timeOfDayGuidance = "Give every step on a work day an approximate start time, \"HH:mm\" in 24-hour time, for sorting the day; estimate from the meal's time when the menu doesn't state one. Keep the session as the label people read. Flexible steps get no time."

  public var extract: @Sendable (
    _ selection: String,
    _ messages: [RecipeChatMessage],
    _ context: String,
    _ dayCount: Int,
    _ tier: ModelTier
  ) async throws -> MenuPrepPlan

  public init(
    extract: @escaping @Sendable (
      _ selection: String,
      _ messages: [RecipeChatMessage],
      _ context: String,
      _ dayCount: Int,
      _ tier: ModelTier
    ) async throws -> MenuPrepPlan
  ) {
    self.extract = extract
  }

  public func callAsFunction(
    selection: String,
    messages: [RecipeChatMessage],
    context: String,
    dayCount: Int,
    tier: ModelTier
  ) async throws -> MenuPrepPlan {
    try await extract(selection, messages, context, dayCount, tier)
  }
}

extension MenuPrepPlanClient: DependencyKey {
  public static let liveValue = MenuPrepPlanClient { selection, messages, context, dayCount, tier in
    @Dependency(\.modelClient) var modelClient
    let call = ModelCall(
      surface: .menu,
      task: .prepPlan,
      tierResolution: .callerProvided,
      contextLayers: [.menu, .selection, .conversation],
      tier: tier,
      system: instructions,
      prompt: prompt(selection: selection, messages: messages, context: context),
      maxTokens: 4096,
      reasoningEffort: .high,
      promptPreferenceKey: AIPromptPreferenceKind.makeAheadPrepPlan.rawValue
    )
    let response = try await call.complete(using: modelClient)
    guard !response.wasBlockedByProvider else { throw StructuredModelResponseError.responseBlocked }
    guard !response.wasTruncated else { throw StructuredModelResponseError.responseTruncated }
    return parse(response.text, dayCount: dayCount)
  }

  public static let testValue = MenuPrepPlanClient { _, _, _, _, _ in
    MenuPrepPlan()
  }

  static let instructions = """
    You weave a staged prep plan for one multi-day menu from the current menu context and conversation.
    Return ONLY strict JSON:
    {"steps":[{"workDay":1,"time":"HH:mm or null","session":"time within that day","task":"concrete kitchen task","makeAheadWindow":"the recipe's own limit in a few words, e.g. Up to 3 days ahead, or null","serves":"human-readable meal or day this feeds, or null","sourceDish":"menu item UUID or null"}]}.
    Include workDay as a 1-based day number for scheduled work, or null for Flexible work. Day 0 and negative numbers mean
    days before Day 1; no more than 7 days before Day 1. Keep session as the time within that day. For one-day menus,
    omit workDay and keep using session bands.
    Emit separable, atomic, context-free tasks that stand on their own, such as "Salt the chicken Wednesday" or
    "Pull the beef to temp at 4." Do not generate choreography: never interleave recipe instructions, coordinate
    concurrent cooking, or turn the prep plan into a merged mega-recipe. The recipes hold the cooking.
    The menu context may include a Current prep plan. Treat it as the artifact being edited: preserve useful existing
    steps, apply the user's requested refinements, and return the full proposed replacement plan. Compose from stored
    per-recipe Make-Ahead notes when present, and invent grounded prep tasks and work sessions from the menu's dishes
    and conversation. Prefer the authored Make-Ahead notes when they are available.
    Group related work under free-form session labels such as "Anytime, get ahead" or "Wednesday evening". Set serves
    to the meal or day each step feeds when useful.
    For makeAheadWindow, use the dish's Make-Ahead note first, else the recipe; use null when neither grounds a window.
    \(makeAheadAndLeftoversGuidance)
    \(timeOfDayGuidance)
    Use sourceDish only when the step clearly comes from one menu item ID in the context; use null when a step spans
    dishes or the source is unclear. Return {"steps":[]} only when there is genuinely no prep plan to save.
    """

  static func prompt(selection: String, messages: [RecipeChatMessage], context: String) -> String {
    let conversation = messages.isEmpty
      ? "(No conversation yet.)"
      : messages.map { "\($0.role.promptLabel): \($0.text)" }.joined(separator: "\n")
    return """
      Menu context:
      \(context)

      User-selected subject:
      \(selection)

      Conversation so far:
      \(conversation)

      Refine the menu prep plan into a full replacement JSON object. Use any Current prep plan in the menu context as
      the starting artifact, and use the conversation only when it clarifies the requested edits or concrete tasks.
      """
  }

  public static func parse(_ text: String, dayCount: Int = 1) -> MenuPrepPlan {
    guard
      let json = jsonObjectSlice(text) ?? jsonArraySlice(text),
      let data = json.data(using: .utf8),
      let raw = try? JSONSerialization.jsonObject(with: data)
    else { return MenuPrepPlan() }

    let elements: [[String: Any]]
    if let object = raw as? [String: Any] {
      elements = object["steps"] as? [[String: Any]] ?? []
    } else {
      elements = raw as? [[String: Any]] ?? []
    }

    var outOfRangeDayCount = 0
    let steps = elements.compactMap { element -> PrepPlanStep? in
        guard
          let session = (element["session"] as? String)?.cleanedPrepPlanText
            ?? (element["when"] as? String)?.cleanedPrepPlanText,
          let task = (element["task"] as? String)?.cleanedPrepPlanText
        else { return nil }
        let workDay = element["workDay"] as? Int
        let isOutOfRange = dayCount > 1 && workDay.map { $0 < -6 || $0 > dayCount } == true
        if isOutOfRange { outOfRangeDayCount += 1 }
        let timeOfDay = (element["time"] as? String).flatMap(PrepPlanTime.minutes(from:))
        return PrepPlanStep(
          session: session,
          task: task,
          serves: (element["serves"] as? String)?.cleanedPrepPlanText,
          makeAheadWindow: (element["makeAheadWindow"] as? String)?.cleanedPrepPlanText,
          timeOfDay: dayCount > 1 && !isOutOfRange && workDay != nil ? timeOfDay : nil,
          sourceDish: (element["sourceDish"] as? String)
            .flatMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) },
          workDayOffset: dayCount > 1 && !isOutOfRange ? workDay.map { $0 - 1 } : nil
        )
      }
    return MenuPrepPlan(steps: steps, outOfRangeDayCount: outOfRangeDayCount)
  }

  private static func jsonObjectSlice(_ text: String) -> String? {
    guard let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close
    else { return nil }
    return String(text[open...close])
  }

  private static func jsonArraySlice(_ text: String) -> String? {
    guard let open = text.firstIndex(of: "["), let close = text.lastIndex(of: "]"), open < close
    else { return nil }
    return String(text[open...close])
  }
}

extension DependencyValues {
  public var menuPrepPlanClient: MenuPrepPlanClient {
    get { self[MenuPrepPlanClient.self] }
    set { self[MenuPrepPlanClient.self] = newValue }
  }
}

extension MenuRepository {
  public static func applyPrepPlan(
    _ plan: MenuPrepPlan,
    to menuID: Menu.ID,
    in db: Database,
    now: Date,
    uuid: () -> UUID
  ) throws {
    try PrepPlanStepRepository.replace(plan.steps, for: menuID, in: db, now: now, uuid: uuid)
  }

  public static func clearPrepPlan(menuID: Menu.ID, in db: Database, now: Date) throws {
    try Menu.find(menuID).update {
      $0.dateModified = now
    }
    .execute(db)
    try PrepPlanStepRecord
      .where { $0.menuID.eq(menuID) }
      .delete()
      .execute(db)
  }
}

public enum PrepPlanStepRepository {
  public static func create(
    _ draft: PrepPlanStep,
    for menuID: Menu.ID,
    in db: Database,
    now: Date,
    uuid: () -> UUID
  ) throws {
    let existingSteps = try steps(for: menuID, in: db)
    let menuDayCount = try Menu.find(menuID).fetchOne(db)?.dayCount ?? 1
    let newStep = PrepPlanStepRecord(
      id: uuid(), menuID: menuID, sortOrder: existingSteps.count, session: draft.session, task: draft.task,
      serves: draft.serves, makeAheadWindow: draft.makeAheadWindow, timeOfDay: draft.timeOfDay,
      sourceDish: draft.sourceDish, workDayOffset: draft.workDayOffset
    )
    var reordered = existingSteps
    let insertionIndex = PrepPlanPlacement.insertionIndex(of: newStep, into: reordered, dayCount: menuDayCount, fallbackIndex: reordered.count)
    reordered.insert(newStep, at: insertionIndex)
    try writeSortOrder(reordered, in: db)
    var inserted = newStep
    inserted.sortOrder = insertionIndex
    try PrepPlanStepRecord.insert { inserted }.execute(db)
    try Menu.find(menuID).update { $0.dateModified = #bind(now) }.execute(db)
  }

  static func insertPlaced(_ records: [PrepPlanStepRecord], into menuID: Menu.ID, in db: Database) throws {
    guard !records.isEmpty else { return }
    var placed = try steps(for: menuID, in: db)
    let existingIDs = Set(placed.map(\.id))
    let dayCount = try Menu.find(menuID).fetchOne(db)?.dayCount ?? 1
    for record in records {
      let index = PrepPlanPlacement.insertionIndex(of: record, into: placed, dayCount: dayCount, fallbackIndex: placed.count)
      placed.insert(record, at: index)
    }
    for index in placed.indices where !existingIDs.contains(placed[index].id) {
      placed[index].sortOrder = index
    }
    try writeSortOrder(placed, in: db)
    for step in placed where !existingIDs.contains(step.id) {
      try PrepPlanStepRecord.insert { step }.execute(db)
    }
  }

  public static func update(
    id: PrepPlanStepRecord.ID,
    session: String,
    task: String,
    serves: String?,
    makeAheadWindow: String? = nil,
    timeOfDay: Int? = nil,
    sourceDish: MenuItem.ID?,
    workDayOffset: Int?,
    in db: Database,
    now: Date
  ) throws {
    guard let existing = try PrepPlanStepRecord.find(id).fetchOne(db) else { return }
    var updated = existing
    updated.session = session
    updated.task = task
    updated.serves = serves?.cleanedPrepPlanText
    updated.makeAheadWindow = makeAheadWindow?.cleanedPrepPlanText
    updated.timeOfDay = timeOfDay
    updated.sourceDish = sourceDish
    updated.workDayOffset = workDayOffset
    let shouldReposition = existing.timeOfDay != timeOfDay || existing.workDayOffset != workDayOffset
    try PrepPlanStepRecord.find(id).update {
      $0.session = #bind(session)
      $0.task = #bind(task)
      $0.serves = #bind(serves?.cleanedPrepPlanText)
      $0.makeAheadWindow = #bind(makeAheadWindow?.cleanedPrepPlanText)
      $0.timeOfDay = #bind(timeOfDay)
      $0.sourceDish = #bind(sourceDish)
      $0.workDayOffset = #bind(workDayOffset)
    }
    .execute(db)
    if shouldReposition, let menu = try Menu.find(existing.menuID).fetchOne(db) {
      let allSteps = try steps(for: existing.menuID, in: db)
      let oldIndex = allSteps.firstIndex(where: { $0.id == id }) ?? allSteps.count
      var remaining = allSteps.filter { $0.id != id }
      let index = PrepPlanPlacement.insertionIndex(of: updated, into: remaining, dayCount: menu.dayCount, fallbackIndex: oldIndex)
      remaining.insert(updated, at: index)
      try writeSortOrder(remaining, in: db)
    }
    try Menu.find(existing.menuID).update { $0.dateModified = #bind(now) }.execute(db)
  }

  public static func delete(id: PrepPlanStepRecord.ID, in db: Database, now: Date) throws {
    guard let existing = try PrepPlanStepRecord.find(id).fetchOne(db) else { return }
    try PrepPlanStepRecord.find(id).delete().execute(db)
    try normalizeSortOrder(for: existing.menuID, in: db)
    try Menu.find(existing.menuID).update { $0.dateModified = #bind(now) }.execute(db)
  }

  public static func setCompleted(id: PrepPlanStepRecord.ID, at date: Date?, in db: Database) throws {
    try PrepPlanStepRecord.find(id).update { $0.completedAt = #bind(date) }.execute(db)
  }

  public static func uncheckAll(menuID: Menu.ID, in db: Database) throws {
    try PrepPlanStepRecord.where { $0.menuID.eq(menuID) }.update { $0.completedAt = #bind(nil as Date?) }.execute(db)
  }

  @discardableResult
  public static func reorder(
    id: PrepPlanStepRecord.ID,
    direction: MenuItemMoveDirection,
    in db: Database,
    now: Date
  ) throws -> Bool {
    guard let step = try PrepPlanStepRecord.find(id).fetchOne(db) else { return false }
    var steps = try steps(for: step.menuID, in: db)
    guard let menu = try Menu.find(step.menuID).fetchOne(db) else { return false }
    let bandSteps = menu.dayCount > 1 ? steps.filter { $0.workDayOffset == step.workDayOffset } : steps
    guard let band = bandSteps.firstIndex(where: { $0.id == id }) else { return false }
    let neighbor = direction == .earlier ? band - 1 : band + 1
    guard bandSteps.indices.contains(neighbor) else { return false }
    if menu.dayCount > 1 {
      var reorderedBand = bandSteps
      reorderedBand.swapAt(band, neighbor)
      var bandIndex = 0
      for index in steps.indices where steps[index].workDayOffset == step.workDayOffset {
        steps[index] = reorderedBand[bandIndex]
        bandIndex += 1
      }
    } else {
      steps.swapAt(band, neighbor)
    }
    try writeSortOrder(steps, in: db)
    try Menu.find(step.menuID).update { $0.dateModified = #bind(now) }.execute(db)
    return true
  }

  public static func replace(
    _ drafts: [PrepPlanStep],
    for menuID: Menu.ID,
    in db: Database,
    now: Date,
    uuid: () -> UUID
  ) throws {
    var existingByContents = Dictionary(grouping: try steps(for: menuID, in: db)) { step in
      Contents(step)
    }
    var survivors: [PrepPlanStepRecord] = []
    for draft in drafts {
      let contents = Contents(draft)
      var candidates = existingByContents[contents] ?? []
      let existing = candidates.isEmpty ? nil : candidates.removeFirst()
      existingByContents[contents] = candidates
      survivors.append(
        PrepPlanStepRecord(
          id: existing?.id ?? uuid(),
          menuID: menuID,
          sortOrder: survivors.count,
          session: draft.session,
          task: draft.task,
          serves: draft.serves,
          makeAheadWindow: draft.makeAheadWindow,
          timeOfDay: draft.timeOfDay,
          sourceDish: draft.sourceDish,
          workDayOffset: draft.workDayOffset,
          completedAt: existing?.completedAt
        )
      )
    }
    var placed: [PrepPlanStepRecord] = []
    let dayCount = try Menu.find(menuID).fetchOne(db)?.dayCount ?? 1
    for step in survivors {
      let fallbackIndex = min(placed.count, survivors.firstIndex(where: { $0.id == step.id }) ?? placed.count)
      let index = PrepPlanPlacement.insertionIndex(of: step, into: placed, dayCount: dayCount, fallbackIndex: fallbackIndex)
      placed.insert(step, at: index)
    }
    for (sortOrder, step) in placed.enumerated() {
      var ordered = step
      ordered.sortOrder = sortOrder
      try PrepPlanStepRecord.upsert { ordered }.execute(db)
    }
    let survivorIDs = Set(survivors.map(\.id))
    for remaining in existingByContents.values.flatMap({ $0 }) where !survivorIDs.contains(remaining.id) {
      try PrepPlanStepRecord.find(remaining.id).delete().execute(db)
    }
    try Menu.find(menuID).update { $0.dateModified = #bind(now) }.execute(db)
  }

  public static func steps(for menuID: Menu.ID, in db: Database) throws -> [PrepPlanStepRecord] {
    let statement = PrepPlanStepRecord.where { prepPlanSteps in
      prepPlanSteps.menuID.eq(menuID)
    }
    let fetched = try statement.fetchAll(db)
    return fetched.sorted { lhs, rhs in
      lhs.sortOrder == rhs.sortOrder ? lhs.id.uuidString < rhs.id.uuidString : lhs.sortOrder < rhs.sortOrder
    }
  }

  private static func normalizeSortOrder(for menuID: Menu.ID, in db: Database) throws {
    try writeSortOrder(steps(for: menuID, in: db), in: db)
  }

  private static func writeSortOrder(_ steps: [PrepPlanStepRecord], in db: Database) throws {
    for (sortOrder, step) in steps.enumerated() where step.sortOrder != sortOrder {
      try PrepPlanStepRecord.find(step.id).update { $0.sortOrder = #bind(sortOrder) }.execute(db)
    }
  }

  private struct Contents: Hashable {
    let session: String
    let task: String
    let serves: String?
    let sourceDish: MenuItem.ID?
    let workDayOffset: Int?

    init(_ step: PrepPlanStep) {
      self.init(
        session: step.session,
        task: step.task,
        serves: step.serves,
        sourceDish: step.sourceDish,
        workDayOffset: step.workDayOffset
      )
    }

    init(_ step: PrepPlanStepRecord) {
      self.init(
        session: step.session,
        task: step.task,
        serves: step.serves,
        sourceDish: step.sourceDish,
        workDayOffset: step.workDayOffset
      )
    }

    private init(session: String, task: String, serves: String?, sourceDish: MenuItem.ID?, workDayOffset: Int?) {
      self.session = session
      self.task = task
      self.serves = serves
      self.sourceDish = sourceDish
      self.workDayOffset = workDayOffset
    }
  }
}

public enum PrepPlanPlacement {
  public static func insertionIndex(
    of step: PrepPlanStepRecord,
    into steps: [PrepPlanStepRecord],
    dayCount: Int,
    fallbackIndex: Int
  ) -> Int {
    guard dayCount > 1, let day = step.workDayOffset, let time = step.timeOfDay else {
      return min(max(fallbackIndex, 0), steps.count)
    }
    if let laterIndex = steps.firstIndex(where: { $0.workDayOffset == day && ($0.timeOfDay.map { $0 > time } ?? false) }) {
      return laterIndex
    }
    if let lastDayIndex = steps.lastIndex(where: { $0.workDayOffset == day }) {
      return lastDayIndex + 1
    }
    return min(max(fallbackIndex, 0), steps.count)
  }
}

public struct PrepPlanDishMatchCandidate: Equatable, Sendable {
  public var id: MenuItem.ID
  public var title: String

  public init(id: MenuItem.ID, title: String) {
    self.id = id
    self.title = title
  }
}

/// Suggests one dish for a human to confirm; it never writes a prep-plan row.
public enum PrepPlanDishMatcher {
  public static func suggestedSourceDish(
    serves: String?,
    among candidates: [PrepPlanDishMatchCandidate]
  ) -> MenuItem.ID? {
    guard let serves = serves?.cleanedPrepPlanText else { return nil }

    let comparableServes = [serves, strippingDayAnchor(from: serves)]
      .filter { !$0.isEmpty }
    for candidateServes in comparableServes {
      let matches = matchingIDs(
        for: collapsedComparison(candidateServes),
        among: candidates,
        transform: collapsedComparison
      )
      if matches.count == 1 { return matches[0] }
      if !matches.isEmpty { return nil }
    }

    for candidateServes in comparableServes {
      let matches = matchingIDs(
        for: parentheticalComparison(candidateServes),
        among: candidates,
        transform: parentheticalComparison
      )
      if matches.count == 1 { return matches[0] }
      if !matches.isEmpty { return nil }
    }

    // A menu-item title may legitimately contain commas. Only treat a comma as compound after
    // trying the entire serves string against every title above.
    guard !serves.contains(",") else { return nil }
    return nil
  }

  private static func matchingIDs(
    for value: String,
    among candidates: [PrepPlanDishMatchCandidate],
    transform: (String) -> String
  ) -> [MenuItem.ID] {
    candidates.compactMap { candidate in
      transform(candidate.title) == value ? candidate.id : nil
    }
  }

  private static func collapsedComparison(_ value: String) -> String {
    value
      .split(whereSeparator: \.isWhitespace)
      .joined(separator: " ")
      .lowercased()
  }

  private static func parentheticalComparison(_ value: String) -> String {
    let collapsed = collapsedComparison(value)
    guard let range = collapsed.range(of: #"\s*\([^()]*\)\s*$"#, options: .regularExpression) else {
      return collapsed
    }
    return String(collapsed[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
  }

  private static func strippingDayAnchor(from serves: String) -> String {
    let pattern = #"^(?i:monday|tuesday|wednesday|thursday|friday|saturday|sunday)[’']s\s+"#
    guard let range = serves.range(of: pattern, options: .regularExpression) else { return serves }
    return String(serves[range.upperBound...])
  }
}

// ADR-0040 D3: row identity asks "is this the same row?" and includes `sourceDish`. This advisory
// comparison asks "did a human-visible step disappear?" and deliberately ignores it, so parsed text
// never re-derives hidden identity from matching prose.
struct PrepPlanStepVisibleContent: Hashable {
  let session: String
  let task: String
  let serves: String?
  let workDayOffset: Int?

  init(_ step: PrepPlanStep) {
    self.init(session: step.session, task: step.task, serves: step.serves, workDayOffset: step.workDayOffset)
  }

  init(_ step: PrepPlanStepRecord) {
    self.init(session: step.session, task: step.task, serves: step.serves, workDayOffset: step.workDayOffset)
  }

  private init(session: String, task: String, serves: String?, workDayOffset: Int?) {
    self.session = session
    self.task = task
    self.serves = serves
    self.workDayOffset = workDayOffset
  }
}

private extension RecipeChatMessage.Role {
  var promptLabel: String {
    switch self {
    case .user: "User"
    case .assistant: "Assistant"
    }
  }
}

private extension String {
  var isEditablePrepPlanBullet: Bool {
    let line = trimmingCharacters(in: .whitespacesAndNewlines)
    return line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ")
  }

  var cleanedEditablePrepPlanLine: String {
    var line = trimmingCharacters(in: .whitespacesAndNewlines)
    if line.hasPrefix("- ") || line.hasPrefix("* ") {
      line.removeFirst(2)
    } else if line.hasPrefix("• ") {
      line.removeFirst(2)
    }
    return line.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  var cleanedPrepPlanText: String? {
    let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  var editablePrepPlanSession: String? {
    if lowercased().hasPrefix("session:") {
      return String(dropFirst("session:".count)).cleanedPrepPlanText
    }
    guard hasSuffix(":") else { return nil }
    return String(dropLast()).cleanedPrepPlanText
  }

  var isEditablePrepPlanSessionHeader: Bool {
    let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
    return !trimmed.hasPrefix("- ")
      && !trimmed.hasPrefix("* ")
      && !trimmed.hasPrefix("• ")
      && editablePrepPlanSession != nil
  }
}
