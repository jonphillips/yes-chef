import CloudKit
import CloudSyncKit
import CustomDump
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Synchronization
import Testing
@testable import YesChefCore

extension RecipeCoreTests {
  @Suite(.dependencies { $0.syncEngineAvailable = true })
  struct CloudSyncTests {
    @Test
    func syncedTableListMatchesCurrentModelTables() throws {
      let databaseURL = try temporaryCloudSyncDatabaseURL()
      let mainDatabase = try cloudSyncTestDatabase(at: databaseURL)
      _ = try YesChefCloudSync.makeSyncEngine(
        for: mainDatabase,
        startImmediately: false
      )

      let actualTableNames = try mainDatabase.write { db in
        try syncTriggerTableNames(in: db)
      }

      // Derive the expected set from the live schema, not a literal, so a new
      // @Table added to the schema but never wired into makeSyncEngine fails
      // here instead of silently staying local. Chat persistence is the explicit
      // local-only exception from ADR-0015.
      let modelTableNames = try mainDatabase.read { db in
        try schemaTableNames(in: db)
      }
      let localOnlyTableNames = [
        "aiHandoffs", "chatMessages", "chatThreads", "recipeActiveVariations", "recipeSyncRepairQueue", "localDataPassState",
      ]

      expectNoDifference(
        actualTableNames,
        modelTableNames.filter { !localOnlyTableNames.contains($0) }
      )
    }

    @Test
    func manualSyncGateDefaultsOff() throws {
      let defaults = try #require(UserDefaults(suiteName: "YesChefCloudSyncTests-\(UUID().uuidString)"))

      #expect(
        !YesChefCloudSync.isManuallyEnabled(
          defaults: defaults,
          environment: [:],
          arguments: []
        )
      )
      defaults.set(true, forKey: YesChefCloudSync.enabledDefaultsKey)
      #expect(
        YesChefCloudSync.isManuallyEnabled(
          defaults: defaults,
          environment: [:],
          arguments: []
        )
      )
    }

    @Test
    func restoreKeepsSyncOffUntilTheUserReenablesIt() throws {
      let defaults = try #require(
        UserDefaults(suiteName: "YesChefCloudSyncRestoreTests-\(UUID().uuidString)")
      )

      #expect(!YesChefCloudSync.isDisabledByRestore(defaults: defaults))
      YesChefCloudSync.disableForRestore(defaults: defaults)
      #expect(YesChefCloudSync.isDisabledByRestore(defaults: defaults))
      #expect(
        !YesChefCloudSync.isManuallyEnabled(
          defaults: defaults,
          environment: ["YES_CHEF_CLOUDKIT_SYNC_ENABLED": "1"],
          arguments: ["-YesChefCloudKitSyncEnabled"]
        )
      )

      YesChefCloudSync.persistManualEnablementFromLaunchEnvironment(
        defaults: defaults,
        environment: ["YES_CHEF_CLOUDKIT_SYNC_ENABLED": "1"],
        arguments: ["-YesChefCloudKitSyncEnabled"]
      )
      #expect(
        !YesChefCloudSync.isManuallyEnabled(
          defaults: defaults,
          environment: [:],
          arguments: []
        )
      )

      YesChefCloudSync.setManuallyEnabled(true, defaults: defaults)
      #expect(!YesChefCloudSync.isDisabledByRestore(defaults: defaults))
      #expect(
        YesChefCloudSync.isManuallyEnabled(
          defaults: defaults,
          environment: [:],
          arguments: []
        )
      )
    }

    @Test
    func bootstrapAttachesMetadatabase() throws {
      @Dependency(\.defaultDatabase) var database

      try database.read { db in
        let names = try #sql("SELECT name FROM pragma_database_list", as: String.self)
          .fetchAll(db)
        #expect(names.contains("sqlitedata_icloud"))
      }
    }

    @Test
    func menuSchemaRetiresTheLegacyPrepPlanBlob() throws {
      @Dependency(\.defaultDatabase) var database

      try database.read { db in
        let columnNames = try #sql(
          "SELECT name FROM pragma_table_info('menus')",
          as: String.self
        )
        .fetchAll(db)
        #expect(!columnNames.contains("prepPlan"))
      }
    }

    @Test
    func mainAppConnectionWritesRowsPickedUpBySyncTriggers() throws {
      let databaseURL = try temporaryCloudSyncDatabaseURL()
      let recipeID = SampleUUIDSequence.uuid(600)

      let mainDatabase = try cloudSyncTestDatabase(at: databaseURL)
      let syncEngine = try YesChefCloudSync.makeSyncEngine(
        for: mainDatabase,
        startImmediately: false
      )

      try mainDatabase.write { db in
        try Recipe.insert {
          Recipe(
            id: recipeID,
            title: "Main App Capture",
            dateCreated: Date(timeIntervalSinceReferenceDate: 813_000_000),
            dateModified: Date(timeIntervalSinceReferenceDate: 813_000_000)
          )
        }
        .execute(db)
      }

      try mainDatabase.read { db in
        let metadata = try SyncMetadata.fetchAll(db)
        #expect(
          metadata.contains {
            $0.recordType == Recipe.tableName
              && $0.recordPrimaryKey.caseInsensitiveCompare(recipeID.uuidString) == .orderedSame
          }
        )
      }
      #expect(!syncEngine.isRunning)
    }

    @Test
    func resettingPantryStaplesTwiceKeepsTheirSyncMetadataActive() throws {
      let database = try cloudSyncTestDatabase(at: temporaryCloudSyncDatabaseURL())
      let syncEngine = try YesChefCloudSync.makeSyncEngine(
        for: database,
        startImmediately: false
      )
      let firstResetAt = Date(timeIntervalSinceReferenceDate: 813_400_000)
      let secondResetAt = Date(timeIntervalSinceReferenceDate: 813_500_000)

      try database.write { db in
        _ = try PantryRepository.resetToDefaults(in: db, now: firstResetAt)
      }
      let dateCreatedByID = try database.read { db in
        try Dictionary(uniqueKeysWithValues: PantryItem.fetchAll(db).map { ($0.id, $0.dateCreated) })
      }

      try database.write { db in
        _ = try PantryRepository.resetToDefaults(in: db, now: secondResetAt)
      }

      try database.read { db in
        let pantryItems = try PantryItem.fetchAll(db)
        let pantryIDs = Set(pantryItems.map(\.id))
        let pantryMetadata = try SyncMetadata.fetchAll(db).filter { metadata in
          metadata.recordType == PantryItem.tableName
            && pantryIDs.contains { id in
              metadata.recordPrimaryKey.caseInsensitiveCompare(id.uuidString) == .orderedSame
            }
        }

        #expect(pantryMetadata.count == pantryItems.count)
        #expect(pantryMetadata.allSatisfy { !$0._isDeleted })
        #expect(pantryItems.allSatisfy { $0.dateCreated == dateCreatedByID[$0.id] })
        #expect(pantryItems.allSatisfy { $0.dateModified == secondResetAt })
      }
      #expect(!syncEngine.isRunning)
    }

    @Test
    func shareExtensionConnectionInstallsStoppedEngineTriggers() throws {
      let databaseURL = try temporaryCloudSyncDatabaseURL()
      let recipeID = SampleUUIDSequence.uuid(601)

      let extensionBootstrap = try cloudSyncTestShareExtensionBootstrap(at: databaseURL)

      try extensionBootstrap.database.write { db in
        try Recipe.insert {
          Recipe(
            id: recipeID,
            title: "Share Extension Capture",
            dateCreated: Date(timeIntervalSinceReferenceDate: 813_100_000),
            dateModified: Date(timeIntervalSinceReferenceDate: 813_100_000)
          )
        }
        .execute(db)
      }

      try extensionBootstrap.database.read { db in
        let metadata = try SyncMetadata.fetchAll(db)
        #expect(
          metadata.contains {
            $0.recordType == Recipe.tableName
              && $0.recordPrimaryKey.caseInsensitiveCompare(recipeID.uuidString) == .orderedSame
          }
        )
      }
      #expect(!extensionBootstrap.syncEngine.isRunning)
    }

    @Test
    func shareExtensionBootstrapSkipsPostEngineCategoryWrites() throws {
      let extensionBootstrap = try cloudSyncTestShareExtensionBootstrap(
        at: temporaryCloudSyncDatabaseURL()
      )

      try extensionBootstrap.database.read { db in
        expectNoDifference(try Category.fetchAll(db), [])
        expectNoDifference(try Facet.fetchAll(db), [])
      }
    }

    @Test
    func shareExtensionConnectionEnqueuesStoppedEnginePendingChanges() async throws {
      let databaseURL = try temporaryCloudSyncDatabaseURL()
      let recipeID = SampleUUIDSequence.uuid(602)

      let extensionBootstrap = try cloudSyncTestShareExtensionBootstrap(at: databaseURL)
      let pendingChangeCount = try await YesChefCloudSync.pendingRecordZoneChangeCount(
        in: extensionBootstrap.database
      )

      try await extensionBootstrap.database.write { db in
        try Recipe.insert {
          Recipe(
            id: recipeID,
            title: "Share Extension Pending Upload",
            dateCreated: Date(timeIntervalSinceReferenceDate: 813_200_000),
            dateModified: Date(timeIntervalSinceReferenceDate: 813_200_000)
          )
        }
        .execute(db)
      }

      let didEnqueue = try await YesChefCloudSync.waitForPendingRecordZoneChanges(
        in: extensionBootstrap.database,
        exceeding: pendingChangeCount,
        timeout: .seconds(1),
        pollInterval: .milliseconds(10)
      )
      let finalPendingChangeCount = try await YesChefCloudSync.pendingRecordZoneChangeCount(
        in: extensionBootstrap.database
      )

      #expect(didEnqueue)
      #expect(finalPendingChangeCount > pendingChangeCount)
      #expect(!extensionBootstrap.syncEngine.isRunning)
    }

    @Test
    func foregroundRedrainRestartsSyncOnlyWhenManualSyncEnabledAndPendingChangesExist() async throws {
      let defaults = try #require(UserDefaults(suiteName: "YesChefCloudSyncTests-\(UUID().uuidString)"))
      defaults.set(true, forKey: YesChefCloudSync.enabledDefaultsKey)
      let databaseURL = try temporaryCloudSyncDatabaseURL()
      let recipeID = SampleUUIDSequence.uuid(603)
      let extensionBootstrap = try cloudSyncTestShareExtensionBootstrap(at: databaseURL)
      let pendingChangeCount = try await YesChefCloudSync.pendingRecordZoneChangeCount(
        in: extensionBootstrap.database
      )

      try await extensionBootstrap.database.write { db in
        try Recipe.insert {
          Recipe(
            id: recipeID,
            title: "Share Extension Foreground Redrain",
            dateCreated: Date(timeIntervalSinceReferenceDate: 813_300_000),
            dateModified: Date(timeIntervalSinceReferenceDate: 813_300_000)
          )
        }
        .execute(db)
      }

      let didEnqueue = try await YesChefCloudSync.waitForPendingRecordZoneChanges(
        in: extensionBootstrap.database,
        exceeding: pendingChangeCount,
        timeout: .seconds(1),
        pollInterval: .milliseconds(10)
      )
      #expect(didEnqueue)

      let probe = SyncRestartProbe()
      let result = await YesChefCloudSync.redrainPendingRecordZoneChangesIfManuallyEnabled(
        defaults: defaults,
        environment: [:],
        arguments: [],
        database: extensionBootstrap.database,
        accountStatus: { .available },
        stopSyncEngine: { probe.stopCallCount += 1 },
        startSyncEngine: { probe.startCallCount += 1 }
      )

      #expect(result == .restarted)
      #expect(probe.stopCallCount == 1)
      #expect(probe.startCallCount == 1)

      let gate = SyncStartGate()
      let suiteName = "YesChefRedrainGateTests-\(UUID().uuidString)"
      let database = extensionBootstrap.database
      let deferred = await withDependencies {
        $0.context = .test
        $0.syncStartGate = gate
        $0.syncEngineAvailable = true
      } operation: {
        Task {
          let defaults = UserDefaults(suiteName: suiteName)!
          defaults.set(true, forKey: YesChefCloudSync.enabledDefaultsKey)
          return await YesChefCloudSync.redrainPendingRecordZoneChangesIfManuallyEnabled(
            defaults: defaults, environment: [:], arguments: [],
            database: database, accountStatus: { .available },
            stopSyncEngine: {
              #expect(!gate.expire(isSynchronizing: { false }, perform: { _ in }))
            },
            startSyncEngine: { Issue.record("Deferred redrain started the engine") }
          )
        }
      }.value
      if case .unavailable = deferred {} else { Issue.record("Expected a deferred redrain") }
    }

    @Test
    func foregroundRedrainSkipsRestartWhenThereAreNoPendingChanges() async throws {
      let defaults = try #require(UserDefaults(suiteName: "YesChefCloudSyncTests-\(UUID().uuidString)"))
      defaults.set(true, forKey: YesChefCloudSync.enabledDefaultsKey)
      let extensionBootstrap = try cloudSyncTestShareExtensionBootstrap(
        at: temporaryCloudSyncDatabaseURL()
      )
      let probe = SyncRestartProbe()

      let result = await YesChefCloudSync.redrainPendingRecordZoneChangesIfManuallyEnabled(
        defaults: defaults,
        environment: [:],
        arguments: [],
        database: extensionBootstrap.database,
        accountStatus: {
          Issue.record("Account status should not be checked without pending changes.")
          return .available
        },
        stopSyncEngine: { probe.stopCallCount += 1 },
        startSyncEngine: { probe.startCallCount += 1 }
      )

      #expect(result == .noPendingChanges)
      #expect(probe.stopCallCount == 0)
      #expect(probe.startCallCount == 0)
    }
  }
}

extension RecipeCoreTests.CloudSyncTests {
  @Test
  func backgroundWakeSkipsRetiredRecordPurge() async throws {
    let suiteName = "YesChefWakeTests-\(UUID().uuidString)"
    let bootstrap = try cloudSyncTestShareExtensionBootstrap(at: temporaryCloudSyncDatabaseURL())
    let purges = Mutex(0)
    await withDependencies {
      $0.context = .test
      $0.syncEngineAvailable = true
      $0.defaultDatabase = bootstrap.database
    } operation: {
      let defaults = UserDefaults(suiteName: suiteName)!
      defer { defaults.removePersistentDomain(forName: suiteName) }
      defaults.set(true, forKey: YesChefCloudSync.enabledDefaultsKey)
      let wake = await YesChefCloudSync.startForBackgroundWake(
        defaults: defaults, accountStatus: { .available }, startSyncEngine: {},
        schedulePurge: { purges.withLock { $0 += 1 } }
      )
      if case .started = wake {} else { Issue.record("Expected a successful wake") }
      #expect(purges.withLock { $0 } == 0)
      let foreground = await YesChefCloudSync.start(
        defaults: defaults, purpose: .foreground, accountStatus: { .available }, startSyncEngine: {},
        schedulePurge: { purges.withLock { $0 += 1 } }
      )
      if case .started = foreground {} else { Issue.record("Expected a successful start") }
      #expect(purges.withLock { $0 } == 1)
    }
  }

  @Test
  func disabledSyncDoesNotRequireAnAvailableEngine() async {
    let suiteName = "YesChefDisabledSyncTests-\(UUID().uuidString)"
    await withDependencies {
      $0.syncEngineAvailable = false
    } operation: {
      Task {
        let defaults = UserDefaults(suiteName: suiteName)!
        let start = await YesChefCloudSync.startIfManuallyEnabled(defaults: defaults)
        let redrain = await YesChefCloudSync.redrainPendingRecordZoneChangesIfManuallyEnabled(
          defaults: defaults, environment: [:], arguments: []
        )
        #expect(start == .disabled)
        #expect(redrain == .disabled)
      }
    }.value
  }

  @Test
  func liveBootstrapObservesSuspensionAndPublishesEngineAvailability() throws {
    let url = try temporaryCloudSyncDatabaseURL()
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try withDependencies {
      $0.context = .live
    } operation: {
      var dependencies = DependencyValues()
      try dependencies.bootstrapDatabase(path: url.path, syncMode: .disabled)
      #expect(dependencies.defaultDatabase.configuration.observesSuspensionNotifications)
      #expect(!dependencies.syncEngineAvailable)
    }
    try withDependencies {
      $0.context = .test
    } operation: {
      var dependencies = DependencyValues()
      try dependencies.bootstrapDatabase(path: nil, syncMode: .configured(startImmediately: false))
      #expect(dependencies.syncEngineAvailable)
    }
  }

  @Test
  func expiredGateDoesNotStartEngine() async throws {
    let suiteName = "YesChefCloudSyncTests-\(UUID().uuidString)"
    let bootstrap = try cloudSyncTestShareExtensionBootstrap(at: temporaryCloudSyncDatabaseURL())
    let gate = SyncStartGate()
    gate.bootstrapExpired(perform: {})
    await withDependencies {
      $0.context = .test
      $0.syncStartGate = gate
      $0.syncEngineAvailable = true
      $0.defaultDatabase = bootstrap.database
    } operation: {
      Task {
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.set(true, forKey: YesChefCloudSync.enabledDefaultsKey)
        let result = await YesChefCloudSync.startIfManuallyEnabled(
          defaults: defaults, accountStatus: { .available },
          startSyncEngine: { Issue.record("Deferred start ran the engine") }
        )
        if case .unavailable = result {} else { Issue.record("Expected a deferred start") }
      }
    }.value
  }
}

private final class SyncRestartProbe {
  var stopCallCount = 0
  var startCallCount = 0
}

private func temporaryCloudSyncDatabaseURL() throws -> URL {
  let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("YesChefCloudSyncTests-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  return directory.appendingPathComponent("SQLiteData.db", isDirectory: false)
}

private func cloudSyncTestDatabase(at url: URL) throws -> any DatabaseWriter {
  try FileManager.default.createDirectory(
    at: url.deletingLastPathComponent(),
    withIntermediateDirectories: true
  )

  return try withDependencies {
    $0.context = .live
  } operation: {
    var dependencies = DependencyValues()
    try dependencies.bootstrapDatabase(path: url.path)
    return dependencies.defaultDatabase
  }
}

private func cloudSyncTestShareExtensionBootstrap(
  at url: URL
) throws -> (database: any DatabaseWriter, syncEngine: SyncEngine) {
  try FileManager.default.createDirectory(
    at: url.deletingLastPathComponent(),
    withIntermediateDirectories: true
  )

  return try withDependencies {
    $0.context = .test
  } operation: {
    var dependencies = DependencyValues()
    try dependencies.bootstrapDatabaseForShareExtension(path: url.path)
    return (dependencies.defaultDatabase, dependencies.defaultSyncEngine)
  }
}

private func syncTriggerTableNames(in db: Database) throws -> [String] {
  let prefix = "sqlitedata_icloud_after_insert_on_"
  return try #sql(
    """
    SELECT "name" FROM "sqlite_temp_master"
    WHERE "type" = 'trigger' AND "name" LIKE 'sqlitedata_icloud_after_insert_on_%'
    """,
    as: String.self
  )
  .fetchAll(db)
  .compactMap { name in
    guard name.hasPrefix(prefix) else { return nil }
    return String(name.dropFirst(prefix.count))
  }
  .filter { !$0.hasPrefix("sqlitedata_icloud_") }
  .sorted()
}

private func schemaTableNames(in db: Database) throws -> [String] {
  try #sql(
    """
    SELECT "name" FROM "sqlite_master"
    WHERE "type" = 'table'
      AND "name" NOT LIKE 'sqlite_%'
      AND "name" != 'grdb_migrations'
    """,
    as: String.self
  )
  .fetchAll(db)
  .sorted()
}
