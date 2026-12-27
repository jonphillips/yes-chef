import Dependencies
import SQLiteData
import Foundation
import LLMClientKit
import Testing
import YesChefCore
@testable import YesChef

@Suite
@MainActor
struct AISettingsModelTests {
  private let older = ProviderModel(
    id: "older", displayName: "Older", createdAt: Date(timeIntervalSince1970: 1), line: "opus",
    isDeprecated: true, retiresAt: Date(timeIntervalSince1970: 100)
  )
  private let newer = ProviderModel(
    id: "newer", displayName: "Newer", createdAt: Date(timeIntervalSince1970: 2), line: "opus"
  )

  @Test func savingOnlyAModelLeavesTheSettingsRowUntouched() throws {
    try withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = Date(timeIntervalSince1970: 1000)
      $0.frontierModelPreference = FrontierModelPreference(current: { _ in nil }, set: { _, _ in })
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let model = AISettingsModel()
      model.onAppear()
      try database.write { db in
        try db.execute(sql: "CREATE TABLE settingsWrites (count INTEGER)")
        try db.execute(sql: """
          CREATE TRIGGER trackSettings AFTER INSERT ON aiSettings
          BEGIN INSERT INTO settingsWrites VALUES (1); END
          """)
        try db.execute(sql: """
          CREATE TRIGGER trackSettingsUpdate AFTER UPDATE ON aiSettings
          BEGIN INSERT INTO settingsWrites VALUES (1); END
          """)
      }
      model.select(.listed("another"), for: .anthropic)
      model.savePreferencesButtonTapped()
      #expect(try database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM settingsWrites") } == 0)
    }
  }

  @Test func savingAnOpenScreenPreservesOtherPreferences() throws {
    try withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = Date(timeIntervalSince1970: 1000)
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let model = AISettingsModel()
      model.onAppear()
      try database.write { db in
        var settings = try AISettingsRepository.currentSettings(in: db)
        settings.tasteProfile = "Smoky"
        try AISettingsRepository.save(settings, in: db)
      }
      model.serveWithPreference = "Greens"
      model.savePreferencesButtonTapped()
      let saved = try database.read { try AISettingsRepository.currentSettings(in: $0) }
      #expect(saved.tasteProfile == "Smoky")
      #expect(saved.serveWithPreference == "Greens")
      #expect(model.tasteProfile == "Smoky")
      #expect(!model.hasUnsavedPreferenceChanges)
    }
  }

  @Test func catalogSelectionNoticesAndSave() async throws {
    let models = [newer, older]
    let saved = LockIsolated<String?>("older")
    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = Date(timeIntervalSince1970: 1000)
      $0.apiKeyStore = APIKeyStore(read: { $0 == .anthropic ? "key" : nil }, write: { _, _ in })
      $0.modelCatalogClient = ModelCatalogClient { _ in models }
      $0.frontierModelPreference = FrontierModelPreference(
        current: { $0 == .anthropic ? saved.value : nil },
        set: { value, provider in if provider == .anthropic { saved.setValue(value) } }
      )
    } operation: {
      let model = AISettingsModel()
      model.onAppear()
      await model.loadCatalogs()
      #expect(model.selection(for: .anthropic) == .listed("older"))
      #expect(model.modelNotice(for: .anthropic).newer == models[0])
      #expect(model.modelNotice(for: .anthropic).retiring?.retiresAt == models[1].retiresAt)
      model.select(.listed("newer"), for: .anthropic)
      #expect(model.hasUnsavedPreferenceChanges)
      model.savePreferencesButtonTapped()
      #expect(saved.value == "newer")
    }
  }

  @Test func explicitDefaultPinAndCustomDraftSurviveSelectionChanges() throws {
    try withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = Date(timeIntervalSince1970: 1000)
      $0.frontierModelPreference = FrontierModelPreference(current: { _ in nil }, set: { _, _ in })
    } operation: {
      let model = AISettingsModel()
      model.onAppear()
      model.select(.listed(FrontierProvider.anthropic.defaultModel), for: .anthropic)
      #expect(model.hasUnsavedPreferenceChanges)
      model.select(.custom, for: .anthropic)
      model.setCustomModel("my-custom", for: .anthropic)
      model.select(.defaultModel, for: .anthropic)
      model.select(.custom, for: .anthropic)
      #expect(model.configuredModel(for: .anthropic) == "my-custom")
    }
  }

  @Test func typingACustomIDThroughAListedOneKeepsTheField() async throws {
    let models = [newer, older]
    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = Date(timeIntervalSince1970: 1000)
      $0.apiKeyStore = APIKeyStore(read: { $0 == .anthropic ? "key" : nil }, write: { _, _ in })
      $0.modelCatalogClient = ModelCatalogClient { _ in models }
      $0.frontierModelPreference = FrontierModelPreference(
        current: { $0 == .anthropic ? "unlisted" : nil }, set: { _, _ in }
      )
    } operation: {
      let model = AISettingsModel()
      model.onAppear()
      await model.loadCatalogs()
      #expect(model.selection(for: .anthropic) == .custom)
      model.setCustomModel("newer", for: .anthropic)
      #expect(model.selection(for: .anthropic) == .custom)
      model.setCustomModel("newer-mini", for: .anthropic)
      #expect(model.selection(for: .anthropic) == .custom)
      model.setCustomModel("newer", for: .anthropic)
      model.savePreferencesButtonTapped()
      #expect(model.selection(for: .anthropic) == .listed("newer"))
    }
  }

  @Test func failedCatalogKeepsDefaultAndCustomAvailable() async throws {
    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = Date(timeIntervalSince1970: 1000)
      $0.apiKeyStore = APIKeyStore(read: { $0 == .anthropic ? "key" : nil }, write: { _, _ in })
      $0.modelCatalogClient = ModelCatalogClient { _ in throw URLError(.notConnectedToInternet) }
      $0.frontierModelPreference = FrontierModelPreference(current: { _ in nil }, set: { _, _ in })
    } operation: {
      let model = AISettingsModel()
      model.onAppear()
      await model.loadCatalogs()
      #expect(model.failedCatalogs.contains(.anthropic))
      #expect(model.selection(for: .anthropic) == .defaultModel)
      model.select(.custom, for: .anthropic)
      model.setCustomModel("custom", for: .anthropic)
      #expect(model.configuredModel(for: .anthropic) == "custom")
      model.select(.defaultModel, for: .anthropic)
      #expect(model.isUsingDefaultModel(.anthropic))
    }
  }
}
