import Dependencies
import Foundation
import LLMClientKit
import SQLiteData

public let legacyRecipeChatCustomInstructionsKey = "recipeChatCustomInstructions"
public let recipeChatFrontierProviderKey = "recipeChatFrontierProvider"
public let recipeChatUseFrontierKey = "recipeChatUseFrontier"

public func frontierModelPreferenceKey(for provider: FrontierProvider) -> String {
  "frontierModel.\(provider.rawValue)"
}

public struct FrontierModelPreference: Sendable {
  public var current: @Sendable (FrontierProvider) -> String?
  public var set: @Sendable (String?, FrontierProvider) -> Void

  public init(
    current: @escaping @Sendable (FrontierProvider) -> String?,
    set: @escaping @Sendable (String?, FrontierProvider) -> Void
  ) {
    self.current = current
    self.set = set
  }
}

extension FrontierModelPreference: DependencyKey {
  public static let liveValue = FrontierModelPreference(
    current: { provider in
      guard let model = UserDefaults.standard.string(forKey: frontierModelPreferenceKey(for: provider)) else {
        return nil
      }
      return model.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
    },
    set: { model, provider in
      let key = frontierModelPreferenceKey(for: provider)
      let model = model?.trimmingCharacters(in: .whitespacesAndNewlines)
      if let model, !model.isEmpty {
        UserDefaults.standard.set(model, forKey: key)
      } else {
        UserDefaults.standard.removeObject(forKey: key)
      }
    }
  )

  public static let testValue = FrontierModelPreference(current: { _ in nil }, set: { _, _ in })
  public static let previewValue = testValue
}

extension DependencyValues {
  public var frontierModelPreference: FrontierModelPreference {
    get { self[FrontierModelPreference.self] }
    set { self[FrontierModelPreference.self] = newValue }
  }
}

public enum AIPromptPreferenceKind: String, CaseIterable, Identifiable, Sendable {
  case chefItUp
  case serveWith
  case makeAheadPrepPlan
  case complements
  case captureToNote
  case readerFeedback

  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .chefItUp: "Chef It Up"
    case .serveWith: "Serve With"
    case .makeAheadPrepPlan: "Make-ahead & Prep Plans"
    case .complements: "Complements"
    case .captureToNote: "Capture to Note"
    case .readerFeedback: "Reader Feedback"
    }
  }
}

public struct AISettingsRequest: FetchKeyRequest {
  public init() {}

  public func fetch(_ db: Database) throws -> [AISettingsRecord] {
    try AISettingsRecord.fetchAll(db)
      .sorted(by: AISettingsRepository.areSettingsInDeterministicOrder)
  }
}

public enum AISettingsRepository {
  public static let singletonID = UUID(uuidString: "00000000-0000-0000-0000-000000000095")!
  public static let defaultCaptureToNotePreference = """
    Format each captured note like a compact recipe: use a clear dish title, an Ingredients section when ingredients are stated, and numbered Method steps when method details are present. Preserve the source's quantities and wording where possible; do not add unstated ingredients or steps.
    """

  public static func defaultSettings(now: Date) -> AISettingsRecord {
    AISettingsRecord(id: singletonID, dateModified: now)
  }

  public static func currentSettings(in db: Database, now: Date = Date()) throws -> AISettingsRecord {
    try AISettingsRecord.fetchAll(db)
      .sorted(by: areSettingsInDeterministicOrder)
      .first ?? defaultSettings(now: now)
  }

  public static func save(_ settings: AISettingsRecord, in db: Database) throws {
    try AISettingsRecord.upsert { settings }.execute(db)
  }

  /// Merge the fields changed in this editor into the latest row. This keeps
  /// changes made elsewhere while Settings was open.
  public static func save(
    _ settings: AISettingsRecord,
    opened: AISettingsRecord,
    in db: Database,
    now: Date
  ) throws -> AISettingsRecord {
    let existing = try currentSettings(in: db, now: now)
    var merged = existing
    if settings.tasteProfile != opened.tasteProfile { merged.tasteProfile = settings.tasteProfile }
    for kind in AIPromptPreferenceKind.allCases where preference(in: settings, for: kind) != preference(in: opened, for: kind) {
      setPreference(preference(in: settings, for: kind), for: kind, in: &merged)
    }
    guard merged != existing else { return existing }
    let hasRow = try AISettingsRecord.find(singletonID).fetchOne(db) != nil
    let isDefault = try DefaultSyncMarks.isUnsentDefault(singletonID, table: AISettingsRecord.tableName, in: db)
    merged.dateModified = now
    try save(merged, in: db)
    if isDefault || !hasRow {
      try DefaultSyncMarks.markEditedDefault(singletonID, table: AISettingsRecord.tableName, in: db)
    }
    return merged
  }

  public static func migrateLegacyTasteProfileIfNeeded(
    _ tasteProfile: String?,
    in db: Database,
    now: Date
  ) throws {
    let trimmed = tasteProfile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !trimmed.isEmpty else { return }
    var settings = try currentSettings(in: db, now: now)
    guard settings.tasteProfile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return
    }
    settings = AISettingsRecord(
      id: singletonID,
      tasteProfile: trimmed,
      chefItUpPreference: settings.chefItUpPreference,
      serveWithPreference: settings.serveWithPreference,
      makeAheadPrepPlanPreference: settings.makeAheadPrepPlanPreference,
      complementsPreference: settings.complementsPreference,
      captureToNotePreference: settings.captureToNotePreference,
      readerFeedbackPreference: settings.readerFeedbackPreference,
      dateModified: now
    )
    try save(settings, in: db)
  }

  public static func preference(
    in settings: AISettingsRecord,
    for kind: AIPromptPreferenceKind
  ) -> String {
    switch kind {
    case .chefItUp: settings.chefItUpPreference
    case .serveWith: settings.serveWithPreference
    case .makeAheadPrepPlan: settings.makeAheadPrepPlanPreference
    case .complements: settings.complementsPreference
    case .captureToNote: settings.captureToNotePreference
    case .readerFeedback: settings.readerFeedbackPreference
    }
  }

  public static func setPreference(
    _ value: String,
    for kind: AIPromptPreferenceKind,
    in settings: inout AISettingsRecord
  ) {
    switch kind {
    case .chefItUp: settings.chefItUpPreference = value
    case .serveWith: settings.serveWithPreference = value
    case .makeAheadPrepPlan: settings.makeAheadPrepPlanPreference = value
    case .complements: settings.complementsPreference = value
    case .captureToNote: settings.captureToNotePreference = value
    case .readerFeedback: settings.readerFeedbackPreference = value
    }
  }

  public static func areSettingsInDeterministicOrder(
    _ lhs: AISettingsRecord,
    _ rhs: AISettingsRecord
  ) -> Bool {
    if lhs.id == singletonID { return true }
    if rhs.id == singletonID { return false }
    return lhs.id.uuidString < rhs.id.uuidString
  }
}

public struct AIPromptPreferencesClient: Sendable {
  public var current: @Sendable () -> AISettingsRecord

  public init(current: @escaping @Sendable () -> AISettingsRecord) {
    self.current = current
  }
}

extension AIPromptPreferencesClient: DependencyKey {
  public static var liveValue: AIPromptPreferencesClient {
    @Dependency(\.defaultDatabase) var database
    return AIPromptPreferencesClient {
      (try? database.read { db in
        try AISettingsRepository.currentSettings(in: db)
      }) ?? AISettingsRepository.defaultSettings(now: Date())
    }
  }

  public static let testValue = AIPromptPreferencesClient {
    AISettingsRepository.defaultSettings(now: Date(timeIntervalSinceReferenceDate: 0))
  }

  public static let previewValue = testValue
}

extension DependencyValues {
  public var aiPromptPreferences: AIPromptPreferencesClient {
    get { self[AIPromptPreferencesClient.self] }
    set { self[AIPromptPreferencesClient.self] = newValue }
  }
}

public enum YesChefAIPromptPreferences {
  public static func model(for provider: FrontierProvider) -> String {
    @Dependency(\.frontierModelPreference) var modelPreference
    return modelPreference.current(provider) ?? provider.defaultModel
  }

  public static func modelPromptPreferences(for request: ModelRequest) -> ModelPromptPreferences {
    @Dependency(\.aiPromptPreferences) var preferences
    let settings = preferences.current()
    return ModelPromptPreferences(
      tasteProfile: settings.tasteProfile,
      taskPreference: request.promptPreferenceKey
        .flatMap(AIPromptPreferenceKind.init(rawValue:))
        .map { AISettingsRepository.preference(in: settings, for: $0) }
    )
  }
}

private extension String {
  var nonEmpty: String? { isEmpty ? nil : self }
}
