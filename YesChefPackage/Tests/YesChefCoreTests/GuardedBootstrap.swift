import CloudSyncKit
import CloudSyncTestSupport
import Dependencies
import SQLiteData
@testable import YesChefCore

/// The engine supplies the table list only. Keep it off the databases under test.
private enum GuardTables {
  static let engine: Result<SyncEngine, any Error> = Result {
    try withDependencies { $0.context = .test } operation: {
      var dependencies = DependencyValues()
      try dependencies.bootstrapDatabase()
      return try YesChefCloudSync.makeSyncEngine(for: dependencies.defaultDatabase, startImmediately: false)
    }
  }
}

extension DependencyValues {
  mutating func guardedBootstrap(path: String? = nil, syncMode: YesChefCloudSync.BootstrapMode = .disabled) throws {
    try bootstrapDatabase(path: path, syncMode: syncMode)
    try SyncWriteGuard(engine: GuardTables.engine.get()).install(in: defaultDatabase)
  }
}
