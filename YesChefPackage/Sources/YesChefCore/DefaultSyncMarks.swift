import GRDB
import Foundation
import SQLiteData

/// SQLiteData 1.x copies the metadata row's userModificationTime onto each changed
/// CloudKit field. Zero denotes a locally seeded default, and one a preference edited
/// before its first sync. Real edits retain SQLiteData's timestamp. Never mark a row
/// that already has a server record.
enum DefaultSyncMarks {
  struct Mark: Sendable {
    let key: String
    let type: String
    let time: Int64
  }

  static func isAvailable(in db: Database) throws -> Bool {
    try Int.fetchOne(db, sql: """
      SELECT count(*) FROM pragma_table_info('sqlitedata_icloud_metadata')
      WHERE name = 'userModificationTime'
      """) == 1
  }

  static func markSeeded(_ ids: [UUID], table: String, in db: Database) throws {
    guard try isAvailable(in: db) else { return }
    for id in ids {
      try db.execute(sql: """
        UPDATE sqlitedata_icloud_metadata SET userModificationTime = 0
        WHERE recordType = ? AND recordPrimaryKey = ? AND lastKnownServerRecord IS NULL
        """, arguments: [table, id.uuidString.lowercased()])
    }
  }

  static func isUnsentDefault(_ id: UUID, table: String, in db: Database) throws -> Bool {
    guard try isAvailable(in: db) else { return false }
    return try Int.fetchOne(db, sql: """
      SELECT count(*) FROM sqlitedata_icloud_metadata
      WHERE recordType = ? AND recordPrimaryKey = ? AND lastKnownServerRecord IS NULL
        AND userModificationTime IN (0, 1)
      """, arguments: [table, id.uuidString.lowercased()]) == 1
  }

  static func markEditedDefault(_ id: UUID, table: String, in db: Database) throws {
    guard try isAvailable(in: db) else { return }
    try db.execute(sql: """
      UPDATE sqlitedata_icloud_metadata SET userModificationTime = 1
      WHERE recordType = ? AND recordPrimaryKey = ? AND lastKnownServerRecord IS NULL
      """, arguments: [table, id.uuidString.lowercased()])
  }

  static func marks(in db: Database) throws -> [Mark] {
    guard try isAvailable(in: db) else { return [] }
    return try Row.fetchAll(db, sql: """
      SELECT recordPrimaryKey, recordType, userModificationTime FROM sqlitedata_icloud_metadata
      WHERE lastKnownServerRecord IS NULL AND userModificationTime IN (0, 1)
      """).map { Mark(key: $0["recordPrimaryKey"], type: $0["recordType"], time: $0["userModificationTime"]) }
  }

  static func restore(_ marks: [Mark], in db: Database) throws {
    for mark in marks {
      try db.execute(sql: """
        UPDATE sqlitedata_icloud_metadata SET userModificationTime = ?
        WHERE recordPrimaryKey = ? AND recordType = ? AND lastKnownServerRecord IS NULL
        """, arguments: [mark.time, mark.key, mark.type])
    }
  }

  /// The first engine start touches every row, including defaults. Preserve their
  /// marks across that touch so the first upload respects existing server fields.
  static func start(in database: any DatabaseWriter, engine: () async throws -> Void) async throws {
    let marks = try await database.read { try Self.marks(in: $0) }
    do {
      try await engine()
    } catch {
      try await database.write { try restore(marks, in: $0) }
      throw error
    }
    if !marks.isEmpty {
      try await database.write { try restore(marks, in: $0) }
    }
  }
}
