import CloudKit
import Foundation
import GRDB
import SQLiteData
import StructuredQueriesCore

/// SQLiteData starts outgoing records from its all-fields snapshot and stamps only
/// changed fields. Seed that snapshot at time zero without claiming a server record.
enum SeedSyncBaseline {
  static func isAvailable(in db: Database) throws -> Bool {
    try Int.fetchOne(db, sql: """
      SELECT count(*) FROM pragma_table_xinfo('sqlitedata_icloud_metadata')
      WHERE name IN ('recordName', 'zoneName', 'ownerName', '_lastKnownServerRecordAllFields',
                     'lastKnownServerRecord')
      """) == 5
  }

  static func store<T: PrimaryKeyedTable>(_ row: T, id: UUID, in db: Database) throws {
    guard try isAvailable(in: db) else { return }
    let key = id.uuidString.lowercased()
    guard let metadata = try Row.fetchOne(db, sql: """
      SELECT recordName, zoneName, ownerName FROM sqlitedata_icloud_metadata
      WHERE recordType = ? AND recordPrimaryKey = ? AND lastKnownServerRecord IS NULL
        AND _lastKnownServerRecordAllFields IS NULL
      """, arguments: [T.tableName, key]) else { return }
    let zone = CKRecordZone.ID(zoneName: metadata["zoneName"], ownerName: metadata["ownerName"])
    let record = CKRecord(recordType: T.tableName, recordID: CKRecord.ID(recordName: metadata["recordName"], zoneID: zone))
    record.update(with: row, userModificationTime: 0)
    try SyncMetadata.where {
      $0.recordType.eq(T.tableName) && $0.recordPrimaryKey.eq(key) && !$0.hasLastKnownServerRecord
        && $0._lastKnownServerRecordAllFields.is(nil)
    }.update {
      $0._lastKnownServerRecordAllFields = #bind(record)
    }.execute(db)
  }
}
