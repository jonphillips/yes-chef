import ChatAccessKit
import Dependencies
import Foundation
import Testing
import YesChefCore
@testable import YesChef

@Suite(.serialized)
@MainActor
struct ChatAccessExportModelTests {
  @Test func backgroundRefreshSkipsUnchangedContentUntilTheExportIsDue() async throws {
    let temporary = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let folder = ChatAccessFolder(containerURL: temporary, isDevelopment: false)
    let suiteName = "ChatAccessExportModelTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    let generatedAt = Date(timeIntervalSince1970: 1_800_000_000)
    let now = LockIsolated(generatedAt)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: temporary)
    }

    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date = .init { now.value }
      $0.uuid = .incrementing
      $0.chatAccessFolderClient = ChatAccessFolderClient(
        resolveFolder: { folder },
        resolveAndCreateInbox: { folder }
      )
    } operation: {
      let model = ChatAccessExportModel(defaults: defaults)
      await model.refresh()

      let installationID = try #require(defaults.string(forKey: ChatAccessExportWriter.installationIDKey))
      let exportURL = folder.exportsURL.appending(path: "\(installationID).json")
      let initialData = try Data(contentsOf: exportURL)
      #expect(model.lastExportDate == generatedAt)

      now.setValue(generatedAt.addingTimeInterval(14 * 60))
      await model.appDidEnterBackground()
      let unchangedData = try Data(contentsOf: exportURL)
      #expect(unchangedData == initialData)
      #expect(model.lastExportDate == generatedAt)

      let dueDate = generatedAt.addingTimeInterval(15 * 60)
      now.setValue(dueDate)
      await model.appDidEnterBackground()

      #expect(model.errorMessage == nil)
      #expect(model.lastExportDate == dueDate)
      let writtenExport = try ChatAccessExportCoding.decode(Data(contentsOf: exportURL))
      #expect(writtenExport.generatedAt == dueDate)
    }
  }

  @Test func refreshWritesThroughInjectedFolderResolution() async throws {
    let temporary = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let folder = ChatAccessFolder(containerURL: temporary, isDevelopment: false)
    let suiteName = "ChatAccessExportModelTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer {
      defaults.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: temporary)
    }
    let generatedAt = Date(timeIntervalSince1970: 1_800_000_000)

    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = generatedAt
      $0.uuid = .incrementing
      $0.chatAccessFolderClient = ChatAccessFolderClient(
        resolveFolder: { folder },
        resolveAndCreateInbox: { folder }
      )
    } operation: {
      let model = ChatAccessExportModel(defaults: defaults)
      await model.refresh()

      #expect(model.errorMessage == nil)
      #expect(model.lastExportDate == generatedAt)
      #expect(model.lastExportSize != nil)
      let files = try FileManager.default.contentsOfDirectory(at: folder.exportsURL, includingPropertiesForKeys: nil)
      let url = try #require(files.first)
      let data = try Data(contentsOf: url)
      let export = try ChatAccessExportCoding.decode(data)
      #expect(export.device == "iPhone" || export.device == "iPad")
    }
  }

  @Test func backgroundRefreshWritesAChangedLibraryAndSkipsAnUnchangedLibrary() async throws {
    let temporary = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let folder = ChatAccessFolder(containerURL: temporary, isDevelopment: false)
    let suiteName = "ChatAccessExportModelTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    let generatedAt = Date(timeIntervalSince1970: 1_800_000_000)
    let now = LockIsolated(generatedAt)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: temporary)
    }

    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date = .init { now.value }
      $0.uuid = .incrementing
      $0.chatAccessFolderClient = ChatAccessFolderClient(
        resolveFolder: { folder },
        resolveAndCreateInbox: { folder }
      )
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let model = ChatAccessExportModel(defaults: defaults)
      await model.refresh()

      let installationID = try #require(defaults.string(forKey: ChatAccessExportWriter.installationIDKey))
      let exportURL = folder.exportsURL.appending(path: "\(installationID).json")
      let initialData = try Data(contentsOf: exportURL)
      let recipeID = UUID()
      try await database.write { db in
        try Recipe.insert {
          Recipe(id: recipeID, title: "Fresh beans", dateCreated: generatedAt, dateModified: generatedAt)
        }.execute(db)
      }

      let editedAt = generatedAt.addingTimeInterval(60)
      now.setValue(editedAt)
      await model.appDidEnterBackground()
      #expect(model.errorMessage == nil)
      let changedData = try Data(contentsOf: exportURL)
      #expect(changedData != initialData)
      #expect(try ChatAccessExportCoding.decode(changedData).recipes.first?.recipe.title == "Fresh beans")
      #expect(model.lastExportDate == editedAt)

      let lastExportDate = model.lastExportDate
      now.setValue(generatedAt.addingTimeInterval(120))
      await model.appDidEnterBackground()
      #expect(model.lastExportDate == lastExportDate)
      #expect(try Data(contentsOf: exportURL) == changedData)
    }
  }
}
