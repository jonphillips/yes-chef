import CloudKit
import CloudSyncKit
import Dependencies
import Foundation
import SQLiteData
import Testing
import YesChefCore
@testable import YesChef

private actor LeftoverCheckClient: CloudSyncLeftoverClient {
  let headers: [CloudSyncRecordHeader]
  private(set) var fetched: [CKRecord.ID] = []

  init(headers: [CloudSyncRecordHeader]) {
    self.headers = headers
  }

  func recordHeaders(in zoneID: CKRecordZone.ID) async throws -> [CloudSyncRecordHeader] {
    headers.filter { $0.recordID.zoneID == zoneID }
  }

  func fetchRecords(with recordIDs: [CKRecord.ID]) async throws -> CloudSyncRecordFetchResult {
    fetched += recordIDs
    return .init(records: recordIDs.map { CKRecord(recordType: "recipes", recordID: $0) }, failures: [:])
  }

  func deleteRecords(with recordIDs: [CKRecord.ID]) async throws -> [CKRecord.ID: Result<Void, CloudSyncDeleteFailure>] {
    [:]
  }
}

@Suite
@MainActor
struct SyncLeftoverCheckTests {
  private let lastFetch = Date(timeIntervalSince1970: 1_797_601_420) // 13:43:40Z on December 18.

  @Test
  func recordsFromAnotherDeviceSinceTheLastFetchAreNotOfferedForDeletion() async throws {
    let client = makeClient(modifiedAt: [lastFetch.addingTimeInterval(1_580)]) // 14:10Z.
    let ledger = completedLedger()

    try await withCheckDatabase {
      let model = self.makeModel()
      await model.checkForLeftovers(
        activityLedger: { ledger }, client: client, fetchChanges: {}, syncState: { (true, 0, false) }
      )
      #expect(model.leftoverCheckError == nil)
      let report = try #require(model.leftoverReport)
      #expect(report.notYetFetchedCountsByTable == ["recipes": 1])
      #expect(model.leftoverCount == 0)
      #expect(await client.fetched.isEmpty)
    }
  }

  @Test
  func onlyRecordsBeforeTheMarginAreLeftovers() async throws {
    let client = makeClient(modifiedAt: [
      lastFetch.addingTimeInterval(-61), lastFetch.addingTimeInterval(-60), lastFetch.addingTimeInterval(-59),
    ])
    var ledger = SyncActivityLedger()
    try await withCheckDatabase {
      let model = self.makeModel()
      await model.checkForLeftovers(
        activityLedger: { ledger }, client: client, fetchChanges: { ledger = self.completedLedger() },
        syncState: { (true, 0, false) }
      )
      let report = try #require(model.leftoverReport)
      #expect(model.leftoverCount == 1)
      #expect(report.notYetFetchedCountsByTable == ["recipes": 2])
      #expect(await client.fetched == report.leftovers.map { $0.record.recordID })
    }
  }

  @Test
  func restoreAndSyncOffInvalidateTheCutoffUntilAnotherFetchCompletes() async throws {
    for restore in [true, false] {
      let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
      defer { try? FileManager.default.removeItem(at: url) }
      try SyncActivityLedgerFile.save(completedLedger(), to: url)
      var enabled = true
      var fetching = false
      let recorder = SyncActivityRecorder(
        source: .init(isEnabled: { enabled }, isFetching: { fetching }, counts: { [:] }), ledgerURL: url
      )
      let model = makeModel()
      if restore {
        await model.clearMissingRowsAfterRestore(activityRecorder: recorder)
      } else {
        enabled = false
        await recorder.poll(now: .now)
        enabled = true
      }
      #expect(recorder.ledger.lastCompletedFetchStart == nil)
      #expect(try SyncActivityLedgerFile.load(from: url).lastCompletedFetchStart == nil)

      let client = makeClient(modifiedAt: [lastFetch.addingTimeInterval(-600)])
      try await withCheckDatabase {
        await model.checkForLeftovers(
          activityLedger: { recorder.ledger }, client: client, fetchChanges: {}, syncState: { (true, 0, false) }
        )
        let report = try #require(model.leftoverReport)
        #expect(model.leftoverCount == 0)
        #expect(report.notYetFetchedCountsByTable == ["recipes": 1])
        #expect(await client.fetched.isEmpty)
      }

      let start = Date.now.addingTimeInterval(1)
      await recorder.poll(now: start)
      fetching = true
      await recorder.poll(now: start.addingTimeInterval(1))
      fetching = false
      await recorder.poll(now: start.addingTimeInterval(2))
      #expect(recorder.ledger.lastCompletedFetchStart == start.addingTimeInterval(1))
      await recorder.flushPendingSave()
    }
  }

  private func completedLedger() -> SyncActivityLedger {
    SyncActivityLedger(entries: [
      .init(date: lastFetch, kind: .fetchStarted, tableCounts: [:]),
      .init(date: lastFetch.addingTimeInterval(2), kind: .fetchEnded, tableCounts: [:]),
    ])
  }

  private func makeClient(modifiedAt dates: [Date]) -> LeftoverCheckClient {
    let zone = CKRecordZone(zoneName: "co.pointfree.SQLiteData.defaultZone").zoneID
    return LeftoverCheckClient(headers: dates.enumerated().map { index, date in
      let key = String(format: "00000000-0000-0000-0000-%012d:recipes", index + 1)
      return .init(recordID: CKRecord.ID(recordName: key, zoneID: zone), recordType: "recipes", modificationDate: date)
    })
  }

  private func makeModel() -> SyncHealthModel {
    SyncHealthModel(defaults: UserDefaults(suiteName: "SyncLeftoverCheckTests.\(UUID().uuidString)")!,
      accountStatusReader: { .available })
  }

  private func withCheckDatabase(_ operation: @MainActor () async throws -> Void) async throws {
    try await withDependencies {
      try $0.bootstrapDatabase()
    } operation: {
      @Dependency(\.defaultDatabase) var database
      try await database.write { db in
        try db.execute(sql: """
          CREATE TABLE sqlitedata_icloud.sqlitedata_icloud_metadata (
            recordPrimaryKey TEXT NOT NULL, recordType TEXT NOT NULL, lastKnownServerRecord BLOB,
            userModificationTime INTEGER NOT NULL, _isDeleted INTEGER NOT NULL DEFAULT 0,
            zoneName TEXT NOT NULL, ownerName TEXT NOT NULL, PRIMARY KEY(recordPrimaryKey, recordType))
          """)
        try db.execute(sql: """
          CREATE TABLE sqlitedata_icloud.sqlitedata_icloud_unsyncedRecordIDs (
            recordName TEXT NOT NULL, zoneName TEXT NOT NULL, ownerName TEXT NOT NULL)
          """)
      }
      try await operation()
    }
  }
}
