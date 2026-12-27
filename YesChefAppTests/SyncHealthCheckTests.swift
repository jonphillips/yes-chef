import CloudKit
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
    var startFails = true
    var reports: [String] = []
    try await withDependencies {
      try $0.bootstrapDatabase()
    } operation: {
      let model = SyncHealthModel(
        startReader: { startFails ? .failed("start failed") : .started },
        syncEnabled: { true },
        engineSignals: { .init(running: true, sending: false, fetching: false) },
        reportReader: { _, _, _, cache in
          if shouldFail { throw Failure.unavailable }
          return (SyncFailureReport(notUploaded: [], notAppliedCount: 0), cache)
        },
        reportCheckIssue: { reports.append($0) },
        accountStatusReader: { .available }
      )
      await model.refresh()
      let message = try #require(model.syncFailureReportError)
      #expect(message.contains("unavailable"))
      await model.refresh()
      #expect(reports == [message])
      #expect(model.displayStatus == .checkFailed(message))
      await model.tryAgainButtonTapped()
      #expect(model.displayStatus == .error("start failed"))
      shouldFail = false
      await model.refresh()
      #expect(model.syncFailureReportError == nil)
      #expect(model.displayStatus == .error("start failed"))
      startFails = false
      await model.tryAgainButtonTapped()
      #expect(model.displayStatus == .upToDate)
    }
  }
}
