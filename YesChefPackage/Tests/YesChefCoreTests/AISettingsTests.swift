import CustomDump
import Dependencies
import Foundation
import LLMClientKit
import SQLiteData
import Testing
import YesChefCore

extension RecipeCoreTests {
  @Suite
  struct AISettingsTests {
    @Test
    func savingAnExistingNonSingletonRowDoesNotInsertABlankSingleton() throws {
      @Dependency(\.defaultDatabase) var database
      try database.write { db in
        let existing = AISettingsRecord(id: UUID(), tasteProfile: "Smoky", dateModified: .distantPast)
        try AISettingsRepository.save(existing, in: db)
        let opened = try AISettingsRepository.currentSettings(in: db)
        var edited = opened
        edited.serveWithPreference = "Greens"
        _ = try AISettingsRepository.save(edited, opened: opened, in: db, now: .now)
        let saved = try AISettingsRepository.currentSettings(in: db)
        #expect(saved.id == existing.id)
        #expect(saved.tasteProfile == "Smoky")
        #expect(saved.serveWithPreference == "Greens")
        #expect(try AISettingsRecord.fetchCount(db) == 1)
      }
    }

    @Test
    func legacyCustomInstructionsMigrateToSyncedTasteProfile() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 820_000_000)

      try database.write { db in
        try AISettingsRepository.migrateLegacyTasteProfileIfNeeded(
          "  Bold, high-acid food.  ",
          in: db,
          now: now
        )
      }

      let settings = try database.read { db in
        try AISettingsRepository.currentSettings(in: db)
      }

      expectNoDifference(settings.id, AISettingsRepository.singletonID)
      expectNoDifference(settings.tasteProfile, "Bold, high-acid food.")
      expectNoDifference(settings.dateModified, now)
    }

    @Test
    func modelPromptPreferencesMapProfileAndTaskPreference() {
      let settings = AISettingsRecord(
        id: AISettingsRepository.singletonID,
        tasteProfile: "I like bold flavors.",
        chefItUpPreference: "Favor restaurant technique.",
        serveWithPreference: "",
        makeAheadPrepPlanPreference: "",
        complementsPreference: "",
        dateModified: Date(timeIntervalSinceReferenceDate: 820_100_000)
      )
      let request = ModelRequest(
        prompt: "x",
        promptPreferenceKey: AIPromptPreferenceKind.chefItUp.rawValue
      )

      withDependencies {
        $0.aiPromptPreferences = AIPromptPreferencesClient { settings }
      } operation: {
        expectNoDifference(
          YesChefAIPromptPreferences.modelPromptPreferences(for: request),
          ModelPromptPreferences(
            tasteProfile: "I like bold flavors.",
            taskPreference: "Favor restaurant technique."
          )
        )
      }
    }

    @Test
    func readerFeedbackPreferenceRoundTripsAndMaps() {
      let preference = "Prize technique and temperature fixes; ignore taste-only raves."

      var mutated = AISettingsRepository.defaultSettings(
        now: Date(timeIntervalSinceReferenceDate: 820_200_000)
      )
      AISettingsRepository.setPreference(preference, for: .readerFeedback, in: &mutated)
      expectNoDifference(
        AISettingsRepository.preference(in: mutated, for: .readerFeedback),
        preference
      )

      let settings = mutated
      let request = ModelRequest(
        prompt: "x",
        promptPreferenceKey: AIPromptPreferenceKind.readerFeedback.rawValue
      )

      withDependencies {
        $0.aiPromptPreferences = AIPromptPreferencesClient { settings }
      } operation: {
        expectNoDifference(
          YesChefAIPromptPreferences.modelPromptPreferences(for: request),
          ModelPromptPreferences(tasteProfile: "", taskPreference: preference)
        )
      }
    }

    @Test
    func captureToNotePreferenceRoundTripsAndMaps() {
      let preference = "Use an Ingredients section and numbered Method steps when the source supports them."

      var mutated = AISettingsRepository.defaultSettings(
        now: Date(timeIntervalSinceReferenceDate: 820_300_000)
      )
      AISettingsRepository.setPreference(preference, for: .captureToNote, in: &mutated)
      expectNoDifference(
        AISettingsRepository.preference(in: mutated, for: .captureToNote),
        preference
      )

      let request = ModelRequest(
        prompt: "x",
        promptPreferenceKey: AIPromptPreferenceKind.captureToNote.rawValue
      )

      let settings = mutated
      withDependencies {
        $0.aiPromptPreferences = AIPromptPreferencesClient { settings }
      } operation: {
        expectNoDifference(
          YesChefAIPromptPreferences.modelPromptPreferences(for: request),
          ModelPromptPreferences(tasteProfile: "", taskPreference: preference)
        )
      }
    }

    @Test
    func configuredFrontierModelOverridesTheProviderDefault() {
      withDependencies {
        $0.frontierModelPreference = FrontierModelPreference(
          current: { provider in provider == .openai ? "gpt-custom" : nil },
          set: { _, _ in }
        )
      } operation: {
        expectNoDifference(YesChefAIPromptPreferences.model(for: .openai), "gpt-custom")
        expectNoDifference(
          YesChefAIPromptPreferences.model(for: .anthropic),
          FrontierProvider.anthropic.defaultModel
        )
      }
    }
  }
}
