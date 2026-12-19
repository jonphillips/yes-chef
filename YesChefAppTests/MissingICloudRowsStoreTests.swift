import CloudSyncKit
import Foundation
import Testing
@testable import YesChef

@Suite
@MainActor
struct MissingICloudRowsStoreTests {
  @Test
  func findingsArePresentedAndSurviveANewModel() {
    let defaults = makeDefaults()
    let rows = [
      CloudSyncMissingRow(recordType: "recipes", primaryKey: "recipe-1"),
      CloudSyncMissingRow(recordType: "recipeSources", primaryKey: "source-1"),
    ]
    let model = SyncHealthModel(defaults: defaults)
    model.recordMissingRows(rows)

    #expect(model.missingCount == 2)
    #expect(model.missingRows == rows)
    let reopened = SyncHealthModel(defaults: defaults)
    #expect(reopened.missingRows == rows)
    #expect(reopened.health.missingFromICloudCount == 2)
  }

  @Test
  func uploadAgainQueuesTheFindingAndClearsIt() async {
    let defaults = makeDefaults()
    let rows = [CloudSyncMissingRow(recordType: "recipes", primaryKey: "recipe-1")]
    var queued: [CloudSyncMissingRow] = []
    let model = SyncHealthModel(defaults: defaults, missingRowsReuploader: { values in
      queued = values
      return values.count
    }, accountStatusReader: { .available })
    model.recordMissingRows(rows)

    await model.reuploadMissingRows()

    #expect(queued == rows)
    #expect(model.missingRows.isEmpty)
    #expect(model.missingReuploadSummary == "Queued 1 record to upload again.")
    #expect(SyncHealthModel(defaults: defaults).missingRows.isEmpty)
  }

  @Test
  func reuploadQueuesBothKindsOfFindingAndClearsThem() async {
    let defaults = makeDefaults()
    let missing = [CloudSyncMissingRow(recordType: "recipes", primaryKey: "recipe-1")]
    let untracked = [CloudSyncUntrackedRow(recordType: "ingredientLines", primaryKey: "line-1", reason: .noMetadata)]
    var queuedMissing: [CloudSyncMissingRow] = []
    var queuedUntracked: [CloudSyncUntrackedRow] = []
    let model = SyncHealthModel(
      defaults: defaults,
      missingRowsReuploader: { values in
        queuedMissing = values
        return values.count
      },
      untrackedRowsReregistrar: { values in
        queuedUntracked = values
        return values.count
      },
      accountStatusReader: { .available }
    )
    model.recordMissingRows(missing)
    model.recordUntrackedRows(untracked)

    await model.reuploadMissingRows()

    #expect(queuedMissing == missing)
    #expect(queuedUntracked == untracked)
    #expect(model.missingRows.isEmpty)
    #expect(model.untrackedRows.isEmpty)
    #expect(model.health.missingFromICloudCount == 0)
    #expect(model.missingReuploadSummary == "Queued 2 records to upload again.")
    let reopened = SyncHealthModel(defaults: defaults)
    #expect(reopened.missingRows.isEmpty)
    #expect(reopened.untrackedRows.isEmpty)
  }

  @Test
  func untrackedFindingsSurviveReopeningAndRestoreClearsThem() async {
    let defaults = makeDefaults()
    let model = SyncHealthModel(defaults: defaults)
    let rows = [CloudSyncUntrackedRow(recordType: "recipes", primaryKey: "recipe-1", reason: .markedDeleted)]
    model.recordUntrackedRows(rows)

    #expect(model.untrackedCount == 1)
    #expect(model.health.missingFromICloudCount == 1)
    #expect(SyncHealthModel(defaults: defaults).untrackedRows == rows)

    let (recorder, url) = makeRecorder()
    defer { try? FileManager.default.removeItem(at: url) }
    await model.clearMissingRowsAfterRestore(activityRecorder: recorder)
    #expect(model.untrackedRows.isEmpty)
    #expect(SyncHealthModel(defaults: defaults).untrackedRows.isEmpty)
  }

  @Test
  func cleanCheckAndRestoreClearTheFinding() async {
    let defaults = makeDefaults()
    let model = SyncHealthModel(defaults: defaults)
    model.recordMissingRows([CloudSyncMissingRow(recordType: "recipes", primaryKey: "recipe-1")])

    model.recordMissingRows([])
    #expect(SyncHealthModel(defaults: defaults).missingRows.isEmpty)

    model.recordMissingRows([CloudSyncMissingRow(recordType: "recipes", primaryKey: "recipe-2")])
    let (recorder, url) = makeRecorder()
    defer { try? FileManager.default.removeItem(at: url) }
    await model.clearMissingRowsAfterRestore(activityRecorder: recorder)
    #expect(model.missingRows.isEmpty)
    #expect(SyncHealthModel(defaults: defaults).missingRows.isEmpty)
  }

  private func makeDefaults() -> UserDefaults {
    let name = "MissingICloudRowsStoreTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
  }

  private func makeRecorder() -> (SyncActivityRecorder, URL) {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
    return (SyncActivityRecorder(ledgerURL: url), url)
  }
}
