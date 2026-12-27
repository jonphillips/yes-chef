import CloudSyncKit
import Dependencies
import Foundation
import Testing
import YesChefCore
@testable import YesChef

@Suite
@MainActor
struct SyncHealthCheckTests {
  private enum Failure: Error {
    case unavailable
  }

  @Test func failedCheckReportsOnceAndRecovers() async throws {
    var shouldFail = true
    var reports: [String] = []
    try await withDependencies {
      try $0.bootstrapDatabase()
    } operation: {
      let model = SyncHealthModel(
        reportReader: { _, _, _, cache in
          if shouldFail { throw Failure.unavailable }
          return (SyncFailureReport(notUploaded: [], notAppliedCount: 0), cache)
        },
        reportCheckIssue: { reports.append($0) }
      )
      _ = await model.currentSyncFailureReport(isEngineRunning: false)
      let message = try #require(model.syncFailureReportError)
      #expect(message.contains("unavailable"))
      _ = await model.currentSyncFailureReport(isEngineRunning: false)
      #expect(reports == [message])
      let health = SyncHealth(isManuallyEnabled: true, account: .available, isEngineRunning: true,
        pendingChangeCount: 0, lastError: "start failed", checkError: message)
      #expect(health.displayStatus == .error("start failed"))
      var checked = health
      checked.lastError = nil
      #expect(checked.displayStatus == .checkFailed(message))
      shouldFail = false
      _ = await model.currentSyncFailureReport(isEngineRunning: false)
      #expect(model.syncFailureReportError == nil)
    }
  }
}
