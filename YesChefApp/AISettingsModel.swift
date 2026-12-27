import Dependencies
import Foundation
import LLMClientKit
import Observation
import YesChefCore

enum FrontierModelSelection: Hashable {
  case defaultModel
  case listed(String)
  case custom
}

@MainActor
@Observable
final class AISettingsModel {
  var keyInputs: [FrontierProvider: String] = [:]
  var customModelInputs: [FrontierProvider: String] = [:]
  var usesDefaultModel: [FrontierProvider: Bool] = [:]
  var tasteProfile = ""
  var chefItUpPreference = ""
  var serveWithPreference = ""
  var makeAheadPrepPlanPreference = ""
  var complementsPreference = ""
  var captureToNotePreference = AISettingsRepository.defaultCaptureToNotePreference
  var readerFeedbackPreference = ""
  var errorMessage: String?
  var isShowingError = false

  private(set) var storedProviders: Set<FrontierProvider> = []
  private(set) var keyPreviews: [FrontierProvider: String] = [:]
  private(set) var catalogRevision = 0
  private var editingCustom: Set<FrontierProvider> = []
  private(set) var catalogs: [FrontierProvider: [ProviderModel]] = [:]
  private(set) var failedCatalogs: Set<FrontierProvider> = []
  private var savedModels: [FrontierProvider: String] = [:]
  private var savedPreferences = AISettingsRepository.defaultSettings(
    now: Date(timeIntervalSinceReferenceDate: 0)
  )

  @ObservationIgnored @Dependency(\.modelCatalogClient) private var catalogClient
  @ObservationIgnored @Dependency(\.apiKeyStore) private var apiKeyStore
  @ObservationIgnored @Dependency(\.frontierModelPreference) private var modelPreference
  @ObservationIgnored @Dependency(\.date.now) private var now
  @ObservationIgnored @Dependency(\.defaultDatabase) private var database

  let providers = FrontierProvider.allCases

  func onAppear() {
    refresh()
    loadModels()
    loadPreferences()
  }

  func loadCatalogs() async {
    let client = catalogClient
    let providers = providers.filter { hasStoredKey($0) }
    await withTaskGroup(of: (FrontierProvider, [ProviderModel]?).self) { group in
      for provider in providers {
        group.addTask {
          (provider, try? await client.models(provider))
        }
      }
      for await (provider, models) in group {
        guard !Task.isCancelled, hasStoredKey(provider) else { continue }
        catalogs[provider] = models
        if models == nil {
          failedCatalogs.insert(provider)
        } else {
          failedCatalogs.remove(provider)
        }
      }
    }
  }

  func selection(for provider: FrontierProvider) -> FrontierModelSelection {
    if isUsingDefaultModel(provider) { return .defaultModel }
    if editingCustom.contains(provider) { return .custom }
    let id = customModelInputs[provider] ?? ""
    return catalogs[provider]?.contains(where: { $0.id == id }) == true ? .listed(id) : .custom
  }

  func select(_ selection: FrontierModelSelection, for provider: FrontierProvider) {
    editingCustom.remove(provider)
    switch selection {
    case .defaultModel:
      usesDefaultModel[provider] = true
    case .listed(let id):
      usesDefaultModel[provider] = false
      customModelInputs[provider] = id
    case .custom:
      editingCustom.insert(provider)
      usesDefaultModel[provider] = false
    }
  }

  func modelNotice(for provider: FrontierProvider) -> (newer: ProviderModel?, retiring: ProviderModel?) {
    guard let models = catalogs[provider] else { return (nil, nil) }
    let id = configuredModel(for: provider)
    let current = models.first { $0.id == id }
    return (ProviderModel.newer(than: id, in: models), current?.isDeprecated == true ? current : nil)
  }

  var hasUnsavedPreferenceChanges: Bool {
    tasteProfile != savedPreferences.tasteProfile
      || chefItUpPreference != savedPreferences.chefItUpPreference
      || serveWithPreference != savedPreferences.serveWithPreference
      || makeAheadPrepPlanPreference != savedPreferences.makeAheadPrepPlanPreference
      || complementsPreference != savedPreferences.complementsPreference
      || captureToNotePreference != savedPreferences.captureToNotePreference
      || readerFeedbackPreference != savedPreferences.readerFeedbackPreference
      || providers.contains { preferenceToSave(for: $0) != savedModels[$0] }
  }

  var hasInvalidCustomModel: Bool {
    providers.contains {
      !isUsingDefaultModel($0)
        && configuredModel(for: $0).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
  }

  func hasStoredKey(_ provider: FrontierProvider) -> Bool {
    storedProviders.contains(provider)
  }

  func keyPreview(for provider: FrontierProvider) -> String? {
    keyPreviews[provider]
  }

  func keyInput(for provider: FrontierProvider) -> String {
    keyInputs[provider] ?? ""
  }

  func setKeyInput(_ value: String, for provider: FrontierProvider) {
    keyInputs[provider] = value
  }

  func configuredModel(for provider: FrontierProvider) -> String {
    isUsingDefaultModel(provider) ? provider.defaultModel : (customModelInputs[provider] ?? "")
  }

  private func preferenceToSave(for provider: FrontierProvider) -> String? {
    isUsingDefaultModel(provider) ? nil : customModelInputs[provider]
  }

  func isUsingDefaultModel(_ provider: FrontierProvider) -> Bool {
    usesDefaultModel[provider] ?? true
  }

  func defaultModelName(for provider: FrontierProvider) -> String {
    let id = provider.defaultModel
    return catalogs[provider]?.first { $0.id == id }?.displayName ?? id
  }

  func setCustomModel(_ model: String, for provider: FrontierProvider) {
    // Typing an ID can pass through a listed one ("gpt-5" on the way to "gpt-5-mini").
    editingCustom.insert(provider)
    customModelInputs[provider] = model.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  func canSave(_ provider: FrontierProvider) -> Bool {
    !keyInput(for: provider).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  func save(_ provider: FrontierProvider) {
    apiKeyStore.setKey(keyInputs[provider], for: provider)
    keyInputs[provider] = ""
    refresh()
    catalogs[provider] = nil
    failedCatalogs.remove(provider)
    catalogRevision += 1
  }

  func clear(_ provider: FrontierProvider) {
    apiKeyStore.setKey(nil, for: provider)
    keyInputs[provider] = ""
    refresh()
    catalogs[provider] = nil
    failedCatalogs.remove(provider)
    catalogRevision += 1
  }

  func savePreferencesButtonTapped() {
    guard !hasInvalidCustomModel else { return }
    var settings = savedPreferences
    settings.tasteProfile = tasteProfile
    settings.chefItUpPreference = chefItUpPreference
    settings.serveWithPreference = serveWithPreference
    settings.makeAheadPrepPlanPreference = makeAheadPrepPlanPreference
    settings.complementsPreference = complementsPreference
    settings.captureToNotePreference = captureToNotePreference
    settings.readerFeedbackPreference = readerFeedbackPreference
    let opened = savedPreferences
    let edited = settings
    let date = now
    do {
      let saved = try database.write { db in
        try AISettingsRepository.save(edited, opened: opened, in: db, now: date)
      }
      for provider in providers where preferenceToSave(for: provider) != savedModels[provider] {
        modelPreference.set(preferenceToSave(for: provider), provider)
      }
      apply(saved)
      editingCustom.removeAll()
      updateSavedModels()
    } catch {
      errorMessage = String(describing: error)
      isShowingError = true
    }
  }

  private func refresh() {
    storedProviders = Set(providers.filter { apiKeyStore.key($0) != nil })
    keyPreviews = Dictionary(
      uniqueKeysWithValues: providers.compactMap { provider in
        apiKeyStore.maskedKey(provider).map { (provider, $0) }
      })
  }

  private func loadModels() {
    editingCustom.removeAll()
    for provider in providers {
      if let model = modelPreference.current(provider) {
        usesDefaultModel[provider] = false
        customModelInputs[provider] = model
      } else {
        usesDefaultModel[provider] = true
      }
    }
    updateSavedModels()
  }

  private func updateSavedModels() {
    savedModels = Dictionary(uniqueKeysWithValues: providers.compactMap { provider in
      preferenceToSave(for: provider).map { (provider, $0) }
    })
  }

  private func loadPreferences() {
    do {
      let settings = try database.read { db in
        try AISettingsRepository.currentSettings(in: db, now: now)
      }
      apply(settings)
    } catch {
      errorMessage = String(describing: error)
      isShowingError = true
    }
  }

  private func apply(_ settings: AISettingsRecord) {
    savedPreferences = settings
    tasteProfile = settings.tasteProfile
    chefItUpPreference = settings.chefItUpPreference
    serveWithPreference = settings.serveWithPreference
    makeAheadPrepPlanPreference = settings.makeAheadPrepPlanPreference
    complementsPreference = settings.complementsPreference
    captureToNotePreference = settings.captureToNotePreference
    readerFeedbackPreference = settings.readerFeedbackPreference
  }
}
