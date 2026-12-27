import CloudKit
import CloudSyncKit
import Dependencies
import Foundation
import GRDB
import IssueReporting
import Observation
import SQLiteData
import UIKit
import YesChefCore

/// The thin observable shell that feeds the pure `SyncHealth` reducer live signals
/// (jon-platform ADR-0003, closing the silent-degradation gap Yes Chef still carried).
/// It reads the gate, the iCloud account status, the `SyncEngine`'s observable running
/// state, and the pending-change count, folds them into a `SyncHealth`, and exposes the
/// folded `displayStatus` for the Settings row. All the decision logic lives in the
/// tested value type; this only gathers and orchestrates.
@MainActor
@Observable
final class SyncHealthModel {
  let backgroundCheck: BackgroundCheckStore
  private(set) var health: SyncHealth
  /// True while a start attempt (Try again / Enable) is in flight — drives the
  /// button's progress affordance.
  private(set) var isStarting = false
  private var isRefreshing = false
  private var refreshRequestedWhileRefreshing = false

  /// Rows that CloudSyncKit can name as not uploaded, grouped into user-readable
  /// retry actions for the Sync detail sheet.
  private(set) var notUploadedRows: [NotUploadedDisplayRow] = []
  private(set) var notAppliedRows: [NotAppliedDisplayRow] = []
  private(set) var notAppliedParentServerStates: [MissingParent: ParentServerState] = [:]
  private(set) var isRetryingRows: Set<String> = []
  private(set) var retryError: String?
  private var syncFailureVerdictCache = SyncFailureVerdictCache()
  private var latestSyncFailureReport: SyncFailureReport?
  private var lastLoggedNotAppliedKeys: Set<String>?
  private var lastLoggedNotAppliedParentStates: [String: ParentServerState] = [:]
  private var lastLoggedUntrackedRows: Set<CloudSyncUntrackedRow>?

  private(set) var isCheckingLeftovers = false
  private(set) var isDeletingLeftovers = false
  private(set) var leftoverReport: CloudSyncLeftoverReport?
  private(set) var leftoverDisplayGroups: [LeftoverDisplayGroup] = []
  private(set) var leftoverCheckError: String?
  private(set) var leftoverDeleteSummary: String?
  private(set) var missingRows: [CloudSyncMissingRow]
  private(set) var untrackedRows: [CloudSyncUntrackedRow]
  private(set) var isReuploadingMissing = false
  private(set) var missingReuploadSummary: String?
  private let missingRowsStore: MissingICloudRowsStore
  private let untrackedRowsStore: UntrackedICloudRowsStore
  private let missingRowsReuploader: (@MainActor ([CloudSyncMissingRow]) async throws -> Int)?
  private let untrackedRowsReregistrar: (@MainActor ([CloudSyncUntrackedRow]) async throws -> Int)?
  private let startReader: @MainActor () async -> YesChefCloudSync.StartResult
  private let syncEnabled: @MainActor () -> Bool
  private let readEngineSignals: (@MainActor () -> EngineSignals)?
  private let reportReader: @MainActor (Bool, Bool, Bool, SyncFailureVerdictCache) async throws -> (SyncFailureReport, SyncFailureVerdictCache)
  private let reportCheckIssue: @MainActor (String) -> Void
  private let accountStatusReader: @Sendable () async throws -> CKAccountStatus

  #if DEBUG
  private(set) var isDiagnosingSyncFailure = false
  private(set) var syncFailureDiagnosisReadout: String?
  private(set) var syncFailureDiagnosisError: String?
  #endif

  /// The last error from a *start attempt* (launch is discarded; Try again / Enable
  /// capture theirs). Held separately so a routine `refresh()` — which only reads
  /// live account/pending signals — never clobbers it, and so it survives until the
  /// next start attempt supersedes it.
  private var lastStartError: String?

  @ObservationIgnored @Dependency(\.defaultDatabase) private var database
  @ObservationIgnored @Dependency(\.defaultSyncEngine) private var syncEngine

  init(
    defaults: UserDefaults = .standard,
    missingRowsReuploader: (@MainActor ([CloudSyncMissingRow]) async throws -> Int)? = nil,
    untrackedRowsReregistrar: (@MainActor ([CloudSyncUntrackedRow]) async throws -> Int)? = nil,
    startReader: @escaping @MainActor () async -> YesChefCloudSync.StartResult = { await YesChefCloudSync.startIfManuallyEnabled() },
    syncEnabled: @escaping @MainActor () -> Bool = { YesChefCloudSync.isManuallyEnabled() },
    engineSignals: (@MainActor () -> EngineSignals)? = nil,
    reportReader: @escaping @MainActor (Bool, Bool, Bool, SyncFailureVerdictCache) async throws -> (SyncFailureReport, SyncFailureVerdictCache) = {
      running, sending, fetching, cache in
      @Dependency(\.defaultDatabase) var database
      let result = try await YesChefCloudSync.syncFailureReport(in: database, isEngineRunning: running,
        isSendingChanges: sending, isFetchingChanges: fetching, verdictCache: cache)
      return (result.report, result.verdictCache)
    },
    reportCheckIssue: @escaping @MainActor (String) -> Void = { reportIssue($0) },
    accountStatusReader: @escaping @Sendable () async throws -> CKAccountStatus = {
      try await CKContainer(identifier: YesChefCloudSync.containerIdentifier).accountStatus()
    }
  ) {
    backgroundCheck = BackgroundCheckStore(defaults: defaults)
    let store = MissingICloudRowsStore(defaults: defaults)
    missingRowsStore = store
    let untrackedStore = UntrackedICloudRowsStore(defaults: defaults)
    untrackedRowsStore = untrackedStore
    self.missingRowsReuploader = missingRowsReuploader
    self.untrackedRowsReregistrar = untrackedRowsReregistrar
    self.startReader = startReader
    self.syncEnabled = syncEnabled
    self.readEngineSignals = engineSignals
    self.reportCheckIssue = reportCheckIssue
    self.reportReader = reportReader
    self.accountStatusReader = accountStatusReader
    missingRows = store.rows
    untrackedRows = untrackedStore.rows
    health = SyncHealth(
      isManuallyEnabled: syncEnabled(),
      account: .couldNotDetermine,
      isEngineRunning: false,
      pendingChangeCount: 0,
      missingFromICloudCount: store.rows.count + untrackedStore.rows.count
    )
  }

  var displayStatus: SyncDisplayStatus { health.displayStatus }

  /// Live-observed sync activity. Reading the `SyncEngine`'s observable getter from
  /// the view lets a `.onChange` drive a `refresh()` the moment a sync cycle finishes,
  /// so the row flips from "Syncing…" to "Up to date" as the pending count drains.
  var isSynchronizing: Bool { syncEngine.isSynchronizing }

  /// Gather the live signals and fold them into `health`. Overlapping calls coalesce
  /// into one follow-up refresh so status events don't decode the library concurrently.
  func refresh() async {
    if isRefreshing {
      refreshRequestedWhileRefreshing = true
      return
    }
    isRefreshing = true
    defer { isRefreshing = false }

    repeat {
      refreshRequestedWhileRefreshing = false
      await refreshOnce()
    } while refreshRequestedWhileRefreshing
  }

  private func refreshOnce() async {
    let isManuallyEnabled = syncEnabled()
    if !isManuallyEnabled {
      missingRowsStore.clear()
      missingRows = []
      untrackedRowsStore.clear()
      untrackedRows = []
    } else {
      missingRows = missingRowsStore.rows
      untrackedRows = untrackedRowsStore.rows
    }
    let signals = engineSignals
    let isEngineRunning = signals.running
    // The download counterpart to the pending (upload) count: true while the engine is
    // pulling changes down. Without it a fresh device pulling a large library reads
    // "Up to date" the instant the first batch lands (ADR-0028). Only meaningful while
    // running.
    let isFetchingChanges = isEngineRunning && signals.fetching
    let account = await currentAccountStatus()
    // The pending-changes table only exists once sync has run; querying it while the
    // gate is off can throw "no such table", so skip it — the status is `.disabled`
    // regardless.
    let pending = isManuallyEnabled ? await currentPendingCount() : 0

    let failureReport: SyncFailureReport?
    if isManuallyEnabled, isEngineRunning {
      failureReport = await currentSyncFailureReport(isEngineRunning: true)
    } else {
      failureReport = nil
      syncFailureReportError = nil
    }
    // Every finished sync cycle refreshes this screen. A Check iCloud result stays true
    // while the same records are parked, so it's dropped only when that set changes.
    if Self.notAppliedKeys(failureReport) != Self.notAppliedKeys(latestSyncFailureReport) {
      notAppliedParentServerStates = [:]
    }
    if let failureReport {
      notUploadedRows = (try? await database.read { db in
        try Self.makeNotUploadedRows(from: failureReport, in: db)
      }) ?? Self.fallbackNotUploadedRows(from: failureReport)
      let parentServerStates = notAppliedParentServerStates
      notAppliedRows = (try? await database.read { db in
        try Self.makeNotAppliedRows(from: failureReport, in: db, parentServerStates: parentServerStates)
      }) ?? []
    } else {
      notUploadedRows = []
      notAppliedRows = []
    }
    latestSyncFailureReport = failureReport
    logNotAppliedRecordsIfChanged(failureReport)

    health = SyncHealth(
      isManuallyEnabled: isManuallyEnabled,
      account: account,
      isEngineRunning: isEngineRunning,
      pendingChangeCount: pending,
      isFetchingChanges: isFetchingChanges,
      notUploadedCount: failureReport?.notUploadedCount ?? 0,
      notAppliedCount: failureReport?.notAppliedCount ?? 0,
      missingFromICloudCount: missingRows.count + untrackedRows.count,
      lastError: lastStartError,
      checkError: syncFailureReportError
    )
  }

  private(set) var syncFailureReportError: String?

  /// Retry only the selected row or group. CloudSyncKit re-queues it through
  /// SQLiteData's metadata triggers; the engine handles the next send normally.
  func retry(_ row: NotUploadedDisplayRow) async {
    guard !row.primaryKeys.isEmpty else { return }
    guard isRetryingRows.insert(row.id).inserted else { return }
    retryError = nil
    defer { isRetryingRows.remove(row.id) }

    do {
      let result = try await YesChefCloudSync.requeue(
        recordType: row.recordType,
        primaryKeys: row.primaryKeys,
        in: database,
        verdictCache: syncFailureVerdictCache
      )
      syncFailureVerdictCache = result.verdictCache
      await refresh()
    } catch {
      retryError = "Couldn’t retry \(row.title): \(error.localizedDescription)"
    }
  }

  /// Delete only the record IDs present in the report the user reviewed and confirmed.
  func deleteConfirmedLeftovers() async {
    guard !isDeletingLeftovers, let report = leftoverReport else { return }
    isDeletingLeftovers = true
    leftoverCheckError = nil
    defer { isDeletingLeftovers = false }

    let recordIDs = report.leftovers.map { $0.record.recordID }
    let client = CloudKitLeftoverClient(
      database: CKContainer(identifier: YesChefCloudSync.containerIdentifier).privateCloudDatabase
    )
    do {
      let result = try await YesChefCloudSync.deleteLeftovers(recordIDs, using: client)
      let failedIDs = Set(result.failures.keys)
      var remainingReport = report
      remainingReport.leftovers = report.leftovers.filter { failedIDs.contains($0.record.recordID) }
      remainingReport.countsByTable = Dictionary(
        remainingReport.leftovers.map { ($0.tableName, 1) },
        uniquingKeysWith: +
      )
      let reportAfterDelete = remainingReport
      leftoverReport = reportAfterDelete
      let displayGroups = try await database.read { db in
        try Self.makeLeftoverDisplayGroups(from: reportAfterDelete, in: db)
      }
      leftoverDisplayGroups = displayGroups

      var lines = ["Deleted \(result.deletedCount) of \(recordIDs.count) records from iCloud."]
      if !result.failures.isEmpty {
        lines.append("\(result.failures.count) failed:")
        lines += result.failures.keys.sorted { $0.recordName < $1.recordName }.map { recordID in
          "\(recordID.recordName): \(result.failures[recordID] ?? "Unknown error")"
        }
      }
      leftoverDeleteSummary = lines.joined(separator: "\n")
    } catch {
      leftoverCheckError = "Couldn’t delete confirmed records from iCloud: \(error.localizedDescription)"
    }
  }

  nonisolated static func makeLeftoverDisplayGroups(
    from report: CloudSyncLeftoverReport,
    in db: Database
  ) throws -> [LeftoverDisplayGroup] {
    var recipeTitles: [String: String] = [:]
    for leftover in report.leftovers where leftover.tableName == "recipes" {
      if let title = leftover.record["title"] as? String {
        recipeTitles[leftover.primaryKey] = title
      }
    }
    let recipeIDs = Set(report.leftovers.compactMap { leftover in
      leftover.tableName == "recipes" ? nil : Self.stringValue(leftover.record["recipeID"])
    })
    for recipeID in recipeIDs where recipeTitles[recipeID] == nil {
      if let title = try String.fetchOne(
        db,
        sql: "SELECT \"title\" FROM \"recipes\" WHERE \"id\" = ?",
        arguments: [recipeID]
      ) {
        recipeTitles[recipeID] = title
      }
    }

    var rowsByTitle: [String: [LeftoverDisplayRow]] = [:]
    for leftover in report.leftovers {
      let recipeID = Self.stringValue(leftover.record["recipeID"])
      let recipeTitle = leftover.tableName == "recipes"
        ? (recipeTitles[leftover.primaryKey] ?? "Recipe")
        : recipeID.flatMap { recipeTitles[$0] }
      let title = recipeTitle ?? Self.readableTableName(leftover.tableName)
      rowsByTitle[title, default: []].append(LeftoverDisplayRow(
        id: leftover.record.recordID.recordName,
        kind: Self.leftoverKind(for: leftover.tableName),
        detail: Self.leftoverContent(for: leftover),
        tableName: leftover.tableName
      ))
    }
    return rowsByTitle.keys.sorted().map { title in
      LeftoverDisplayGroup(
        title: title,
        rows: (rowsByTitle[title] ?? []).sorted {
          $0.tableName == $1.tableName ? $0.id < $1.id : $0.tableName < $1.tableName
        }
      )
    }
  }

  nonisolated private static func stringValue(_ value: CKRecordValue?) -> String? {
    if let value = value as? String { return value }
    if let value = value as? UUID { return value.uuidString.lowercased() }
    return nil
  }

  nonisolated private static func leftoverKind(for tableName: String) -> String {
    switch tableName {
    case "recipes": "Recipe"
    case "instructionSteps": "Step"
    case "instructionSections": "Instruction section"
    case "ingredientLines": "Ingredient"
    case "ingredientSections": "Ingredient section"
    case "recipeNotes": "Note"
    default: readableTableName(tableName)
    }
  }

  nonisolated private static func leftoverContent(for leftover: CloudSyncLeftover) -> String {
    let record = leftover.record
    let keys: [String]
    switch leftover.tableName {
    case "recipes": keys = ["title"]
    case "instructionSteps": keys = ["text"]
    case "instructionSections", "ingredientSections": keys = ["name"]
    case "ingredientLines": keys = ["originalText"]
    case "recipeNotes": keys = ["text"]
    default: keys = ["title", "name", "text", "originalText", "item", "label", "url"]
    }
    for key in keys {
      if let value = record[key] as? String, !value.isEmpty { return value }
    }
    return leftover.primaryKey
  }

  #if DEBUG
  /// Decode the metadatabase and bounded CloudKit samples away from the main actor.
  func diagnoseSyncFailure() async {
    guard !isDiagnosingSyncFailure else { return }
    isDiagnosingSyncFailure = true
    syncFailureDiagnosisError = nil
    syncFailureDiagnosisReadout = nil
    defer { isDiagnosingSyncFailure = false }

    let database = database
    let engineRunning = syncEngine.isRunning
    let sending = engineRunning && syncEngine.isSendingChanges
    let fetching = engineRunning && syncEngine.isFetchingChanges
    let capturedAt = Date.now
    let deviceModel = UIDevice.current.model
    let verdictCache = syncFailureVerdictCache
    let result: Result<SyncFailureDiagnosis, Error> = await Task.detached(priority: .utility) {
      do {
        return .success(try await YesChefCloudSync.syncFailureDiagnosis(
          in: database,
          isEngineRunning: engineRunning,
          isSendingChanges: sending,
          isFetchingChanges: fetching,
          now: capturedAt,
          verdictCache: verdictCache
        ))
      } catch {
        return .failure(error)
      }
    }.value
    switch result {
    case let .success(diagnosis):
      syncFailureVerdictCache = diagnosis.verdictCache
      syncFailureDiagnosisReadout = Self.format(
        diagnosis,
        capturedAt: capturedAt,
        deviceModel: deviceModel,
        isEngineRunning: engineRunning,
        isSendingChanges: sending,
        isFetchingChanges: fetching
      )
    case let .failure(error):
      syncFailureDiagnosisError = "Couldn’t diagnose sync status: \(error.localizedDescription)"
    }
  }

  nonisolated private static func format(
    _ diagnosis: SyncFailureDiagnosis,
    capturedAt: Date,
    deviceModel: String,
    isEngineRunning: Bool,
    isSendingChanges: Bool,
    isFetchingChanges: Bool
  ) -> String {
    let counts = diagnosis.reasons
    let formatter = ISO8601DateFormatter()
    var lines = [
      "Sync failure diagnosis",
      "Device model: \(deviceModel)",
      "Captured at: \(formatter.string(from: capturedAt))",
      "Engine state: running=\(isEngineRunning), sending=\(isSendingChanges), fetching=\(isFetchingChanges)",
      "Rows considered: \(diagnosis.consideredCount)",
      "Confirmed: \(counts.confirmed)",
      "No server record: \(counts.noServerRecord)",
      "Undecodable: \(counts.undecodable)",
      "No change tag: \(counts.noChangeTag)",
      "Unsent edits: \(counts.unsentEdit)",
      "Stamp-only rows: \(counts.stampOnly)",
      "Elapsed: \(diagnosis.elapsed) seconds",
      "All-fields decoded: \(diagnosis.decodedRowCount)",
      "Verdicts cached: \(diagnosis.cachedRowCount)",
    ]
    if let delta = diagnosis.localEditDelta {
      lines += [
        "Local edit delta seconds (min / median / max): \(delta.minimum) / \(delta.median) / \(delta.maximum)",
        "Delta histogram: under 1 h \(delta.underOneHour), 1 h–1 d \(delta.oneHourToOneDay), 1–7 d \(delta.oneToSevenDays), over 7 d \(delta.overSevenDays)",
      ]
    }
    lines.append("By record type:")
    for type in diagnosis.byRecordType {
      let reason = type.reasons
      lines.append("  \(type.recordType): confirmed \(reason.confirmed), no record \(reason.noServerRecord), undecodable \(reason.undecodable), no tag \(reason.noChangeTag), unsent edit \(reason.unsentEdit), stamp-only \(reason.stampOnly)")
    }
    lines.append("Samples:")
    for sample in diagnosis.samples {
      let serverModified = sample.serverModificationDate.map(formatter.string(from:)) ?? "none"
      let serverCreated = sample.serverCreationDate.map(formatter.string(from:)) ?? "none"
      let sentStamp = sample.serverUserModificationTime.map(formatter.string(from:)) ?? "none"
      lines.append("  \(sample.recordType)/\(sample.primaryKey): reason=\(reasonDescription(sample.reason)), local=\(formatter.string(from: sample.userModificationTime)), serverModified=\(serverModified), serverCreated=\(serverCreated), changeTag=\(sample.hasChangeTag), sentUserModificationTime=\(sentStamp), differingColumns=\(sample.differingColumns.joined(separator: ","))")
    }
    return lines.joined(separator: "\n")
  }

  nonisolated private static func reasonDescription(_ reason: SyncFailureReason) -> String {
    switch reason {
    case .confirmed: "confirmed"
    case .noServerRecord: "no server record"
    case .undecodable: "undecodable"
    case .noChangeTag: "no change tag"
    case let .unsentEdit(delta): "unsent edit by \(delta) seconds"
    case let .stampOnly(delta): "stamp-only by \(delta) seconds"
    }
  }
  #endif

  /// Turn the gate on (the row is the enable affordance when sync is off), start the
  /// engine, then refresh.
  func enableSyncButtonTapped() async {
    YesChefCloudSync.setManuallyEnabled(true)
    await start()
  }

  /// Re-run the same start the app runs at launch, capturing its error, then refresh.
  func tryAgainButtonTapped() async {
    await start()
  }

  private func currentSyncFailureReport(isEngineRunning: Bool) async -> SyncFailureReport? {
    do {
      let signals = engineSignals
      let result = try await reportReader(
        isEngineRunning, isEngineRunning && signals.sending,
        isEngineRunning && signals.fetching, syncFailureVerdictCache
      )
      syncFailureVerdictCache = result.1
      syncFailureReportError = nil
      return result.0
    } catch {
      // A failed signal read must not make the Settings row claim “Up to date.”
      let message = "Couldn’t check which records have synced: \(String(describing: error))"
      if syncFailureReportError != message { reportCheckIssue(message) }
      syncFailureReportError = message
      return nil
    }
  }

  nonisolated static func makeNotUploadedRows(
    from report: SyncFailureReport,
    in db: Database
  ) throws -> [NotUploadedDisplayRow] {
    var rows: [NotUploadedDisplayRow] = []
    for group in report.notUploaded {
      let keys = group.primaryKeys
      if group.recordType == "recipes" {
        for key in keys {
          let title = try String.fetchOne(
            db,
            sql: "SELECT \"title\" FROM \"recipes\" WHERE \"id\" = ?",
            arguments: [key]
          )
          rows.append(NotUploadedDisplayRow(
            recordType: group.recordType,
            primaryKeys: [key],
            title: title ?? "Recipe on this device",
            detail: title == nil ? "Couldn’t read its title" : "Recipe"
          ))
        }
      } else if isRecipeChildRecordType(group.recordType) {
        var keysByRecipeID: [String: [String]] = [:]
        var titlesByRecipeID: [String: String] = [:]
        for key in keys {
          let row = try Row.fetchOne(
            db,
            sql: """
              SELECT child.\"recipeID\" AS recipeID, recipe.\"title\" AS title
              FROM \"\(group.recordType)\" AS child
              LEFT JOIN \"recipes\" AS recipe ON recipe.\"id\" = child.\"recipeID\"
              WHERE child.\"id\" = ?
              """,
            arguments: [key]
          )
          guard let row,
                let recipeID = row["recipeID"] as String?,
                let title = row["title"] as String?
          else { continue }
          keysByRecipeID[recipeID, default: []].append(key)
          titlesByRecipeID[recipeID] = title
        }
        let recipeIDs = keysByRecipeID.keys.sorted {
          let leftTitle = titlesByRecipeID[$0, default: ""]
          let rightTitle = titlesByRecipeID[$1, default: ""]
          return leftTitle == rightTitle ? $0 < $1 : leftTitle < rightTitle
        }
        for recipeID in recipeIDs {
          let recipeKeys = keysByRecipeID[recipeID] ?? []
          rows.append(NotUploadedDisplayRow(
            recordType: group.recordType,
            primaryKeys: recipeKeys,
            title: titlesByRecipeID[recipeID] ?? "Recipe on this device",
            detail: "\(recipeKeys.count) \(pluralizedTableName(group.recordType))"
          ))
        }
        let resolvedKeys = Set(keysByRecipeID.values.flatMap { $0 })
        let missingKeys = keys.filter { !resolvedKeys.contains($0) }
        if !missingKeys.isEmpty {
          rows.append(aggregateRow(for: group, keys: missingKeys))
        }
      } else {
        rows.append(aggregateRow(for: group, keys: keys))
      }

      let unlistedCount = group.count - keys.count
      if unlistedCount > 0 {
        rows.append(NotUploadedDisplayRow(
          recordType: group.recordType,
          primaryKeys: [],
          title: "\(unlistedCount) more \(pluralizedTableName(group.recordType)) not listed",
          detail: "Retry the listed rows and reopen Sync to see the rest."
        ))
      }
    }
    return rows
  }

  nonisolated private static func fallbackNotUploadedRows(
    from report: SyncFailureReport
  ) -> [NotUploadedDisplayRow] {
    report.notUploaded.flatMap { group in
      var rows = [aggregateRow(for: group, keys: group.primaryKeys)]
      let unlistedCount = group.count - group.primaryKeys.count
      if unlistedCount > 0 {
        rows.append(NotUploadedDisplayRow(
          recordType: group.recordType,
          primaryKeys: [],
          title: "\(unlistedCount) more \(pluralizedTableName(group.recordType)) not listed",
          detail: "Retry the listed rows and reopen Sync to see the rest."
        ))
      }
      return rows
    }
  }

  nonisolated static func aggregateRow(
    for group: NotUploadedRecordGroup,
    keys: [String]
  ) -> NotUploadedDisplayRow {
    let count = keys.count == group.primaryKeys.count ? group.count : keys.count
    let tableName = readableTableName(group.recordType)
    return NotUploadedDisplayRow(
      recordType: group.recordType,
      primaryKeys: keys,
      title: "\(count) \(count == 1 ? "row" : "rows")",
      detail: tableName
    )
  }

  nonisolated private static func readableTableName(_ name: String) -> String {
    let spaced = name.replacingOccurrences(
      of: "([a-z0-9])([A-Z])",
      with: "$1 $2",
      options: .regularExpression
    )
    return spaced.prefix(1).uppercased() + spaced.dropFirst()
  }

  nonisolated private static func pluralizedTableName(_ name: String) -> String {
    let label = readableTableName(name).lowercased()
    return label.hasSuffix("s") ? label : "\(label) rows"
  }

  nonisolated private static func isRecipeChildRecordType(_ recordType: String) -> Bool {
    recipeChildRecordTypes.contains(recordType)
  }

  nonisolated private static let recipeChildRecordTypes: Set<String> = [
    "recipeSources", "recipeImportRef", "ingredientSections", "ingredientLines",
    "instructionSections", "instructionSteps", "recipeNotes", "recipePhotos",
    "recipeServeWith", "recipeCategories",
    "recipeVariations", "recipeActiveVariations", "recipeRelatedRecipes",
    "recipeDeliberationLog",
  ]

  private func currentAccountStatus() async -> SyncAccountStatus {
    do {
      return SyncAccountStatus(try await accountStatusReader())
    } catch {
      // A thrown status read is itself "couldn't determine" — the reducer shows it as
      // local-only, which is the honest thing to say.
      return .couldNotDetermine
    }
  }

  private func currentPendingCount() async -> Int {
    (try? await YesChefCloudSync.pendingRecordZoneChangeCount(in: database)) ?? 0
  }
}

extension SyncHealthModel {
  private func start() async {
    isStarting = true
    defer { isStarting = false }
    switch await startReader() {
    case let .failed(message):
      lastStartError = message
    case .started, .disabled, .unavailable:
      // A clean start (or a still-unavailable account, which the reducer surfaces as
      // local-only) clears any stale start error.
      lastStartError = nil
    }
    await refresh()
  }

  private var engineSignals: EngineSignals {
    if let readEngineSignals { return readEngineSignals() }
    return EngineSignals(running: syncEngine.isRunning, sending: syncEngine.isSendingChanges,
      fetching: syncEngine.isFetchingChanges)
  }
}

extension SyncHealthModel {
  // The recorder polls once per second, so its observed start can be late.
  // Allow a minute for that delay and CloudKit's ordering of server timestamps.
  private static let fetchOrderingMargin: TimeInterval = 60

  /// Fetch remote changes first, then compare the private zones with this device's
  /// rows. This is intentionally an on-demand network operation; zone scans are large.
  func checkForLeftovers(activityRecorder: SyncActivityRecorder) async {
    let client = CloudKitLeftoverClient(
      database: CKContainer(identifier: YesChefCloudSync.containerIdentifier).privateCloudDatabase
    )
    await checkForLeftovers(
      activityLedger: { activityRecorder.ledger },
      client: client,
      fetchChanges: { try await self.syncEngine.fetchChanges() },
      syncState: {
        let running = self.syncEngine.isRunning
        return (running, await self.currentPendingCount(), running && self.syncEngine.isSendingChanges)
      }
    )
  }

  func checkForLeftovers(
    activityLedger: @MainActor () -> SyncActivityLedger,
    client: any CloudSyncLeftoverClient,
    fetchChanges: @MainActor () async throws -> Void,
    syncState: @MainActor () async -> (running: Bool, pending: Int, sending: Bool)
  ) async {
    guard !isCheckingLeftovers, !isDeletingLeftovers else { return }
    isCheckingLeftovers = true
    leftoverCheckError = nil
    leftoverDeleteSummary = nil
    leftoverReport = nil
    leftoverDisplayGroups = []
    defer { isCheckingLeftovers = false }

    let fetchStartedAt = Date.now
    var shouldRefreshAfterLeftoverCheck = false
    do {
      try await fetchChanges()
      let fetchedThrough = activityLedger().lastCompletedFetchStart?
        .addingTimeInterval(-Self.fetchOrderingMargin)
      let state = await syncState()
      switch try await YesChefCloudSync.leftoverCheck(
        in: database,
        client: client,
        isEngineRunning: state.running,
        pendingChangeCount: state.pending,
        isSendingChanges: state.sending,
        fetchStartedAt: fetchStartedAt,
        fetchedThrough: fetchedThrough
      ) {
      case .notIdle:
        leftoverCheckError = "Sync has pending changes. Wait for it to finish, then check again."
      case let .completed(report):
        let groups = try await database.read { db in
          try Self.makeLeftoverDisplayGroups(from: report, in: db)
        }
        leftoverReport = report
        leftoverDisplayGroups = groups
        recordMissingRows(report.missing)
        recordUntrackedRows(report.untracked)
        logUntrackedRows(report.untracked)
        shouldRefreshAfterLeftoverCheck = true
      }
    } catch {
      leftoverCheckError = "Couldn’t check iCloud for leftovers: \(error.localizedDescription)"
    }
    if shouldRefreshAfterLeftoverCheck {
      await refresh()
    }
    await checkNotAppliedParents(using: client)
  }

  func isRetrying(_ row: NotUploadedDisplayRow) -> Bool {
    isRetryingRows.contains(row.id)
  }

  var notAppliedReportText: String? {
    guard let report = latestSyncFailureReport, !report.notApplied.isEmpty else { return nil }
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
    let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "Unknown"
    return Self.makeNotAppliedReportText(
      from: report,
      capturedAt: .now,
      deviceModel: UIDevice.current.model,
      appVersion: version,
      appBuild: build,
      parentServerStates: notAppliedParentServerStates
    )
  }

  var untrackedReportText: String? {
    guard !untrackedRows.isEmpty else { return nil }
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
    let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "Unknown"
    return Self.makeUntrackedReportText(
      rows: untrackedRows,
      capturedAt: .now,
      deviceModel: UIDevice.current.model,
      appVersion: version,
      appBuild: build
    )
  }

  private func checkNotAppliedParents(using client: any CloudSyncLeftoverClient) async {
    guard let report = latestSyncFailureReport, !report.notApplied.isEmpty else { return }
    let states = await CloudSync.checkNotAppliedParents(report.notApplied, using: client)
    notAppliedParentServerStates = states
    notAppliedRows = (try? await database.read { db in
      try Self.makeNotAppliedRows(from: report, in: db, parentServerStates: states)
    }) ?? notAppliedRows
    logNotAppliedParentCheck(states, for: report.notApplied)
  }

  nonisolated private static func notAppliedKeys(_ report: SyncFailureReport?) -> Set<String> {
    Set((report?.notApplied ?? []).map { "\($0.recordType):\($0.primaryKey)" })
  }

  private func logNotAppliedRecordsIfChanged(_ report: SyncFailureReport?) {
    let records = report?.notApplied ?? []
    let keys = Self.notAppliedKeys(report)
    guard keys != lastLoggedNotAppliedKeys else { return }
    lastLoggedNotAppliedKeys = keys
    for record in records {
      let line = Self.notAppliedRecordLine(record, parentServerStates: notAppliedParentServerStates)
      AppLog.sync.notice("\(line, privacy: .public)")
    }
  }

  private func logNotAppliedParentCheck(
    _ states: [MissingParent: ParentServerState],
    for records: [NotAppliedRecord]
  ) {
    for record in records {
      var changed = false
      for parent in record.missingParents {
        guard let state = states[parent] else { continue }
        let key = "\(record.recordType):\(record.primaryKey)|\(parent.column):\(parent.parentTable):\(parent.parentKey)"
        guard lastLoggedNotAppliedParentStates[key] != state else { continue }
        lastLoggedNotAppliedParentStates[key] = state
        changed = true
      }
      guard changed else { continue }
      let line = Self.notAppliedRecordLine(record, parentServerStates: states)
      AppLog.sync.notice("\(line, privacy: .public)")
    }
  }

  private func logUntrackedRows(_ rows: [CloudSyncUntrackedRow]) {
    let rowSet = Set(rows)
    guard rowSet != lastLoggedUntrackedRows else { return }
    lastLoggedUntrackedRows = rowSet
    for row in rows.sorted(by: Self.untrackedRowOrder) {
      AppLog.sync.notice(
        "Untracked local record table=\(row.recordType, privacy: .public); key=\(row.primaryKey, privacy: .public); reason=\(row.reason.rawValue, privacy: .public)"
      )
    }
  }

  nonisolated private static func untrackedRowOrder(
    _ lhs: CloudSyncUntrackedRow,
    _ rhs: CloudSyncUntrackedRow
  ) -> Bool {
    lhs.recordType == rhs.recordType
      ? lhs.primaryKey < rhs.primaryKey
      : lhs.recordType < rhs.recordType
  }

  nonisolated static func makeNotAppliedRows(
    from report: SyncFailureReport,
    in db: Database,
    parentServerStates: [MissingParent: ParentServerState] = [:]
  ) throws -> [NotAppliedDisplayRow] {
    try report.notApplied.map { record in
      let title: String
      if record.recordType == "recipes" {
        title = record.fields["title"]?.stringValue ?? "Untitled recipe"
      } else if isRecipeChildRecordType(record.recordType) {
        if let recipeID = record.fields["recipeID"]?.stringValue,
           let recipeTitle = try String.fetchOne(
             db,
             sql: "SELECT \"title\" FROM \"recipes\" WHERE \"id\" = ?",
             arguments: [recipeID]
           ) {
          title = recipeTitle
        } else {
          title = "A recipe not on this device"
        }
      } else {
        title = notAppliedTableName(record.recordType)
      }
      return NotAppliedDisplayRow(
        recordType: record.recordType,
        primaryKey: record.primaryKey,
        title: title,
        detail: notAppliedDetail(for: record, parentServerStates: parentServerStates)
      )
    }
  }

  nonisolated static func makeNotAppliedReportText(
    from report: SyncFailureReport,
    capturedAt: Date,
    deviceModel: String,
    appVersion: String,
    appBuild: String,
    parentServerStates: [MissingParent: ParentServerState] = [:]
  ) -> String {
    let formatter = ISO8601DateFormatter()
    var lines = [
      "Couldn't save here",
      "Date: \(formatter.string(from: capturedAt))",
      "Device model: \(deviceModel)",
      "App version: \(appVersion) (build \(appBuild))",
      "Not applied count: \(report.notAppliedCount)",
      "Records:",
    ]
    lines += report.notApplied.map {
      notAppliedRecordLine($0, parentServerStates: parentServerStates, formatter: formatter)
    }
    return lines.joined(separator: "\n")
  }

  nonisolated static func makeUntrackedReportText(
    rows: [CloudSyncUntrackedRow],
    capturedAt: Date,
    deviceModel: String,
    appVersion: String,
    appBuild: String
  ) -> String {
    let formatter = ISO8601DateFormatter()
    var lines = [
      "On this device, never sent to iCloud",
      "Date: \(formatter.string(from: capturedAt))",
      "Device model: \(deviceModel)",
      "App version: \(appVersion) (build \(appBuild))",
      "Untracked count: \(rows.count)",
      "Records:",
    ]
    lines += rows.sorted(by: untrackedRowOrder).map { row in
      "- table=\(row.recordType); key=\(row.primaryKey); reason=\(row.reason.rawValue)"
    }
    return lines.joined(separator: "\n")
  }

  nonisolated private static func notAppliedRecordLine(
    _ record: NotAppliedRecord,
    parentServerStates: [MissingParent: ParentServerState],
    formatter: ISO8601DateFormatter = ISO8601DateFormatter()
  ) -> String {
    let fields = record.fields.keys.sorted().compactMap { key -> String? in
      guard let value = record.fields[key] else { return nil }
      return "\(key)=\(notAppliedFieldText(value, formatter: formatter))"
    }.joined(separator: ", ")
    let parents = record.missingParents.map { parent in
      var line = "\(parent.column):\(parent.parentTable)/\(parent.parentKey) \(parentLocalStateText(parent.localState))"
      if let state = parentServerStates[parent] {
        line += " (iCloud: \(parentServerStateText(state, formatter: formatter)))"
      }
      return line
    }.joined(separator: ", ")
    let modified = record.modificationDate.map(formatter.string(from:)) ?? "unknown"
    let parentText = record.isUndecodable ? "unavailable" : (parents.isEmpty ? "none" : parents)
    let decodeText = record.isUndecodable ? "; Couldn't read the saved copy" : ""
    return "- table=\(record.recordType); key=\(record.primaryKey); modified=\(modified); fields=\(fields.isEmpty ? "none" : fields); parents=\(parentText)\(decodeText)"
  }

  nonisolated private static func notAppliedFieldText(
    _ value: NotAppliedFieldValue,
    formatter: ISO8601DateFormatter
  ) -> String {
    switch value {
    case let .string(string):
      string.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
    case let .number(number): number
    case let .date(date): formatter.string(from: date)
    }
  }

  nonisolated private static func notAppliedDetail(
    for record: NotAppliedRecord,
    parentServerStates: [MissingParent: ParentServerState]
  ) -> String {
    if record.isUndecodable { return "Couldn't read the saved copy" }
    guard !record.missingParents.isEmpty else {
      return "Its parent has arrived; this should clear on the next sync"
    }
    let tableName = notAppliedTableName(record.recordType)
    let parentClauses = record.missingParents.map { parent in
      var clause = "waiting for its \(notAppliedTableName(parent.parentTable).lowercased()), \(parentLocalStateDescription(parent.localState))"
      if let state = parentServerStates[parent] {
        clause += " · \(parentServerStateDescription(state))"
      }
      return clause
    }
    return ([tableName] + parentClauses).joined(separator: " · ")
  }

  nonisolated private static func parentLocalStateDescription(_ state: MissingParentLocalState) -> String {
    switch state {
    case .neverArrived: "which never arrived"
    case .deletedHere: "which was deleted on this device"
    case .parkedToo: "which couldn't be saved either"
    }
  }

  nonisolated private static func parentLocalStateText(_ state: MissingParentLocalState) -> String {
    switch state {
    case .neverArrived: "never arrived"
    case .deletedHere: "deleted here"
    case .parkedToo: "parked too"
    }
  }

  nonisolated private static func parentServerStateDescription(_ state: ParentServerState) -> String {
    switch state {
    case .onServer: "in iCloud"
    case .notOnServer: "deleted from iCloud"
    case .unknown: "iCloud check failed"
    }
  }

  /// The report keeps what the row summarizes: when iCloud last changed the parent, and
  /// the error a failed check returned (a throttle reads as one, not as an outcome).
  nonisolated private static func parentServerStateText(
    _ state: ParentServerState,
    formatter: ISO8601DateFormatter
  ) -> String {
    switch state {
    case let .onServer(modificationDate):
      "in iCloud, modified \(modificationDate.map(formatter.string(from:)) ?? "unknown")"
    case .notOnServer: "deleted from iCloud"
    case let .unknown(message): "check failed: \(message)"
    }
  }

  nonisolated private static func notAppliedTableName(_ name: String) -> String {
    if let irregular = irregularSingularTableNames[name] { return irregular }
    let readable = readableTableName(name)
    let lowercased = readable.lowercased()
    let singular: String
    if lowercased.hasSuffix("ies") {
      singular = String(readable.dropLast(3)) + "y"
    } else if lowercased.hasSuffix("s") {
      singular = String(readable.dropLast())
    } else {
      singular = readable
    }
    return singular.prefix(1).uppercased() + singular.dropFirst().lowercased()
  }

  /// Tables the suffix rule above would misspell ("lense", "workbenche", "shelve").
  nonisolated private static let irregularSingularTableNames: [String: String] = [
    "recipeLenses": "Recipe lens",
    "recipeLensShelves": "Recipe lens shelf",
    "workbenches": "Workbench",
  ]
}

extension SyncHealthModel {
  /// Queue the latest finding, then let the ordinary not-uploaded report own status.
  func reuploadMissingRows() async {
    guard !isReuploadingMissing, !missingRows.isEmpty || !untrackedRows.isEmpty else { return }
    isReuploadingMissing = true
    missingReuploadSummary = nil
    defer { isReuploadingMissing = false }
    do {
      var count = 0
      if !missingRows.isEmpty {
        if let missingRowsReuploader {
          count += try await missingRowsReuploader(missingRows)
        } else {
          count += try await YesChefCloudSync.reuploadMissing(missingRows, in: database).changedCount
        }
      }
      if !untrackedRows.isEmpty {
        if let untrackedRowsReregistrar {
          count += try await untrackedRowsReregistrar(untrackedRows)
        } else {
          count += try await YesChefCloudSync.reregisterUntracked(untrackedRows, in: database).changedCount
        }
      }
      recordMissingRows([])
      recordUntrackedRows([])
      if var report = leftoverReport {
        report.missing = []
        report.missingCountsByTable = [:]
        report.untracked = []
        report.untrackedCountsByTable = [:]
        leftoverReport = report
      }
      missingReuploadSummary = "Queued \(count) \(count == 1 ? "record" : "records") to upload again."
      await refresh()
    } catch {
      leftoverCheckError = "Couldn’t upload the missing records again: \(error.localizedDescription)"
    }
  }

  func clearMissingRowsAfterRestore(activityRecorder: SyncActivityRecorder) async {
    recordMissingRows([])
    recordUntrackedRows([])
    await activityRecorder.invalidateFetchHistory()
  }

  func recordMissingRows(_ rows: [CloudSyncMissingRow]) {
    missingRows = rows
    missingRowsStore.replace(with: rows)
    health.missingFromICloudCount = rows.count + untrackedRows.count
  }

  func recordUntrackedRows(_ rows: [CloudSyncUntrackedRow]) {
    untrackedRows = rows
    untrackedRowsStore.replace(with: rows)
    health.missingFromICloudCount = missingRows.count + rows.count
  }
}

/// One synced table's local row count, for the Sync detail diagnostics list.
struct RecordCount: Identifiable, Sendable {
  let name: String
  let count: Int
  var id: String { name }
}

struct NotUploadedDisplayRow: Identifiable, Equatable, Sendable {
  let recordType: String
  let primaryKeys: [String]
  let title: String
  let detail: String

  var id: String { "\(recordType):\(primaryKeys.joined(separator: ","))" }
}

struct NotAppliedDisplayRow: Identifiable, Equatable, Sendable {
  let recordType: String
  let primaryKey: String
  let title: String
  let detail: String

  var id: String { "\(recordType):\(primaryKey)" }
}

private extension NotAppliedFieldValue {
  var stringValue: String? {
    guard case let .string(value) = self else { return nil }
    return value
  }
}

struct LeftoverDisplayGroup: Identifiable, Sendable {
  let title: String
  let rows: [LeftoverDisplayRow]
  var id: String { title }
}

struct LeftoverDisplayRow: Identifiable, Sendable {
  let id: String
  let kind: String
  let detail: String
  let tableName: String
}
