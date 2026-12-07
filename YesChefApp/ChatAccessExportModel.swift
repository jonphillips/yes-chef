import ChatAccessKit
import Dependencies
import Foundation
import Observation
import YesChefCore

@Observable
@MainActor
final class ChatAccessExportModel {
  @ObservationIgnored private let lifecycle: ChatAccessExportRefresh

  private(set) var errorMessage: String?

  var lastExportDate: Date? { lifecycle.lastExport?.date }
  var lastExportSize: Int? { lifecycle.lastExport?.size }
  var isRefreshing: Bool { lifecycle.isRefreshing }

  init(defaults: UserDefaults = .standard) {
    @Dependency(\.defaultDatabase) var database
    @Dependency(\.chatAccessFolderClient) var folderClient
    @Dependency(\.uuid) var uuid
    @Dependency(\.date) var date
    let writer = ChatAccessExportWriter(defaults: defaults, makeUUID: { uuid() })
    let resolveFolder = folderClient.resolveFolder
    self.lifecycle = ChatAccessExportRefresh(
      writer: writer,
      resolveFolder: resolveFolder,
      isEnabled: { true },
      fingerprintedBuild: { generatedAt, device, checkCancellation in
        let export = try await database.read { db in
          try ChatAccessExportBuilder.build(in: db, generatedAt: generatedAt, device: device)
        }
        try checkCancellation()
        return ChatAccessExportFingerprintBuild(
          data: try ChatAccessExportCoding.encode(export),
          fingerprint: try ChatAccessExportCoding.fingerprint(export)
        )
      },
      now: { date.now }
    )
  }

  func appDidEnterBackground() async {
    await lifecycle.appDidEnterBackground()
    updateErrorMessage()
  }

  func refresh() async {
    errorMessage = nil
    await lifecycle.refresh()
    updateErrorMessage()
  }

  private func updateErrorMessage() {
    switch lifecycle.lastOutcome {
    case .written:
      errorMessage = nil
    case .throttled:
      errorMessage = "The Yes Chef export wasn't written because this refresh was throttled. Try Refresh again."
    case .alreadyWriting:
      errorMessage = "A Yes Chef export is already being written. Try Refresh again."
    case .couldNotStartBackgroundTask:
      errorMessage = "The Yes Chef export couldn't start a background task. Try Refresh again."
    case let .failed(error):
      errorMessage = error.localizedDescription
    case nil:
      errorMessage = nil
    }
  }
}
