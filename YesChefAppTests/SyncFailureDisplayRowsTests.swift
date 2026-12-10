import CloudSyncKit
import CloudKit
import CustomDump
import Foundation
import GRDB
import Testing
@testable import YesChef

@Suite
struct SyncFailureDisplayRowsTests {
  @Test
  func recipeRowsUseTheirTitles() throws {
    let database = try makeDatabase()
    let firstID = uuid(1)
    let secondID = uuid(2)
    try seedRecipe(firstID, title: "Tomato Soup", in: database)
    try seedRecipe(secondID, title: "Roast Chicken", in: database)

    let report = SyncFailureReport(notUploaded: [NotUploadedRecordGroup(
      recordType: "recipes",
      count: 2,
      primaryKeys: [firstID.uuidString, secondID.uuidString]
    )], notAppliedCount: 0)
    let rows = try database.read { try SyncHealthModel.makeNotUploadedRows(from: report, in: $0) }

    expectNoDifference(rows, [
      NotUploadedDisplayRow(
        recordType: "recipes", primaryKeys: [firstID.uuidString], title: "Tomato Soup", detail: "Recipe"
      ),
      NotUploadedDisplayRow(
        recordType: "recipes", primaryKeys: [secondID.uuidString], title: "Roast Chicken", detail: "Recipe"
      ),
    ])
  }

  @Test
  func recipeChildrenGroupUnderTheirRecipe() throws {
    let database = try makeDatabase()
    let recipeID = uuid(10)
    let firstLineID = uuid(11)
    let secondLineID = uuid(12)
    try seedRecipe(recipeID, title: "Tomato Soup", in: database)
    try database.write { db in
      try db.execute(
        sql: "INSERT INTO ingredientLines (id, recipeID) VALUES (?, ?), (?, ?)",
        arguments: [firstLineID.uuidString, recipeID.uuidString, secondLineID.uuidString, recipeID.uuidString]
      )
    }

    let report = SyncFailureReport(notUploaded: [NotUploadedRecordGroup(
      recordType: "ingredientLines",
      count: 2,
      primaryKeys: [firstLineID.uuidString, secondLineID.uuidString]
    )], notAppliedCount: 0)
    let rows = try database.read { try SyncHealthModel.makeNotUploadedRows(from: report, in: $0) }

    expectNoDifference(rows, [NotUploadedDisplayRow(
      recordType: "ingredientLines",
      primaryKeys: [firstLineID.uuidString, secondLineID.uuidString],
      title: "Tomato Soup",
      detail: "2 ingredient lines"
    )])
  }

  @Test
  func childWithoutARecipeFallsBackToItsTable() throws {
    let database = try makeDatabase()
    let missingRecipeID = uuid(20)
    let stepID = uuid(21)
    try database.write { db in
      try db.execute(
        sql: "INSERT INTO instructionSteps (id, recipeID) VALUES (?, ?)",
        arguments: [stepID.uuidString, missingRecipeID.uuidString]
      )
    }

    let report = SyncFailureReport(notUploaded: [NotUploadedRecordGroup(
      recordType: "instructionSteps", count: 1, primaryKeys: [stepID.uuidString]
    )], notAppliedCount: 0)
    let rows = try database.read { try SyncHealthModel.makeNotUploadedRows(from: report, in: $0) }

    expectNoDifference(rows, [NotUploadedDisplayRow(
      recordType: "instructionSteps",
      primaryKeys: [stepID.uuidString],
      title: "1 row",
      detail: "Instruction Steps"
    )])
  }

  @Test
  func rowsPastTheReportKeyLimitAreShownWithoutRetryKeys() throws {
    let database = try makeDatabase()
    let recipeIDs = (1...50).map(uuid)
    try database.write { db in
      for (index, id) in recipeIDs.enumerated() {
        try db.execute(
          sql: "INSERT INTO recipes (id, title) VALUES (?, ?)",
          arguments: [id.uuidString, "Recipe \(index + 1)"]
        )
      }
    }

    let report = SyncFailureReport(notUploaded: [NotUploadedRecordGroup(
      recordType: "recipes",
      count: 60,
      primaryKeys: recipeIDs.map(\.uuidString)
    )], notAppliedCount: 0)
    let rows = try database.read { try SyncHealthModel.makeNotUploadedRows(from: report, in: $0) }

    expectNoDifference(rows.count, 51)
    expectNoDifference(rows.last, NotUploadedDisplayRow(
      recordType: "recipes",
      primaryKeys: [],
      title: "10 more recipes not listed",
      detail: "Retry the listed rows and reopen Sync to see the rest."
    ))
  }

  @Test
  func notAppliedRecipeChildUsesItsLocalRecipeTitle() throws {
    let database = try makeDatabase()
    let recipeID = uuid(30)
    try seedRecipe(recipeID, title: "Spanish Croquetas", in: database)
    let parent = MissingParent(
      column: "ingredientSectionID", parentTable: "ingredientSections",
      parentKey: uuid(31).uuidString.lowercased(), localState: .neverArrived
    )
    let report = notAppliedReport(record(
      type: "ingredientLines",
      key: uuid(32).uuidString.lowercased(),
      fields: ["recipeID": .string(recipeID.uuidString.lowercased())],
      parents: [parent]
    ))

    let rows = try database.read { try SyncHealthModel.makeNotAppliedRows(from: report, in: $0) }

    #expect(rows == [NotAppliedDisplayRow(
      recordType: "ingredientLines",
      primaryKey: uuid(32).uuidString.lowercased(),
      title: "Spanish Croquetas",
      detail: "Ingredient line · waiting for its ingredient section, which never arrived"
    )])
  }

  @Test
  func notAppliedRecipeChildFallsBackWhenItsRecipeIsNotLocal() throws {
    let database = try makeDatabase()
    let recipeID = uuid(40).uuidString.lowercased()
    let report = notAppliedReport(record(
      type: "instructionSteps",
      key: uuid(41).uuidString.lowercased(),
      fields: ["recipeID": .string(recipeID)]
    ))

    let rows = try database.read { try SyncHealthModel.makeNotAppliedRows(from: report, in: $0) }

    #expect(rows.first?.title == "A recipe not on this device")
  }

  @Test
  func undecodableNotAppliedRecordGetsAReadableDetail() throws {
    let database = try makeDatabase()
    let report = notAppliedReport(record(
      type: "ingredientLines",
      key: uuid(50).uuidString.lowercased(),
      fields: [:],
      isUndecodable: true
    ))

    let rows = try database.read { try SyncHealthModel.makeNotAppliedRows(from: report, in: $0) }

    #expect(rows.first?.detail == "Couldn't read the saved copy")
  }

  @Test
  func recordWithNoMissingParentsExplainsThatItShouldClear() throws {
    let database = try makeDatabase()
    let report = notAppliedReport(record(
      type: "ingredientLines",
      key: uuid(60).uuidString.lowercased(),
      fields: ["recipeID": .string(uuid(61).uuidString.lowercased())]
    ))

    let rows = try database.read { try SyncHealthModel.makeNotAppliedRows(from: report, in: $0) }

    #expect(rows.first?.detail == "Its parent has arrived; this should clear on the next sync")
  }

  @Test
  func notAppliedReportIncludesTwoParentsAndCheckedICloudState() {
    let first = MissingParent(
      column: "ingredientSectionID", parentTable: "ingredientSections",
      parentKey: uuid(70).uuidString.lowercased(), localState: .neverArrived
    )
    let second = MissingParent(
      column: "recipeID", parentTable: "recipes",
      parentKey: uuid(71).uuidString.lowercased(), localState: .deletedHere
    )
    let modifiedAt = Date(timeIntervalSince1970: 1_800_000_000)
    let report = notAppliedReport(record(
      type: "ingredientLines",
      key: uuid(72).uuidString.lowercased(),
      fields: ["recipeID": .string(second.parentKey), "title": .string("Béchamel")],
      parents: [first, second],
      modificationDate: modifiedAt
    ), count: 9)

    let text = SyncHealthModel.makeNotAppliedReportText(
      from: report,
      capturedAt: modifiedAt,
      deviceModel: "iPad",
      appVersion: "1.2.3",
      appBuild: "45",
      parentServerStates: [
        first: .onServer(modificationDate: modifiedAt),
        second: .unknown("Temporary failure"),
      ]
    )

    #expect(text.contains("Device model: iPad"))
    #expect(text.contains("App version: 1.2.3 (build 45)"))
    #expect(text.contains("Not applied count: 9"))
    #expect(text.contains("fields=recipeID=\(second.parentKey), title=Béchamel"))
    #expect(!text.contains("SQL("))
    #expect(text.contains("ingredientSectionID:ingredientSections/\(first.parentKey) never arrived (iCloud: in iCloud, modified 2027-01-15T08:00:00Z)"))
    #expect(text.contains("recipeID:recipes/\(second.parentKey) deleted here (iCloud: check failed: Temporary failure)"))
  }

  @Test
  func untrackedReportTextIncludesEachReason() {
    let capturedAt = Date(timeIntervalSince1970: 1_800_000_000)
    let rows = [
      CloudSyncUntrackedRow(recordType: "recipes", primaryKey: "recipe-1", reason: .noMetadata),
      CloudSyncUntrackedRow(recordType: "ingredientLines", primaryKey: "line-2", reason: .markedDeleted),
      CloudSyncUntrackedRow(recordType: "instructionSteps", primaryKey: "step-3", reason: .neverConfirmed),
    ]

    let text = SyncHealthModel.makeUntrackedReportText(
      rows: rows,
      capturedAt: capturedAt,
      deviceModel: "iPad",
      appVersion: "1.2.3",
      appBuild: "45"
    )

    #expect(text.contains("On this device, never sent to iCloud"))
    #expect(text.contains("Untracked count: 3"))
    #expect(text.contains("table=recipes; key=recipe-1; reason=noMetadata"))
    #expect(text.contains("table=ingredientLines; key=line-2; reason=markedDeleted"))
    #expect(text.contains("table=instructionSteps; key=step-3; reason=neverConfirmed"))
  }

  @Test
  func notAppliedDetailSpellsIrregularTableNames() throws {
    let database = try makeDatabase()
    let parent = MissingParent(
      column: "workbenchID", parentTable: "workbenches",
      parentKey: uuid(80).uuidString.lowercased(), localState: .neverArrived
    )
    let report = notAppliedReport(record(
      type: "workbenchCandidates", key: uuid(81).uuidString.lowercased(), fields: [:], parents: [parent]
    ))

    let rows = try database.read { try SyncHealthModel.makeNotAppliedRows(from: report, in: $0) }

    #expect(rows.first?.detail == "Workbench candidate · waiting for its workbench, which never arrived")
  }

  private func notAppliedReport(_ record: NotAppliedRecord, count: Int = 1) -> SyncFailureReport {
    SyncFailureReport(notUploaded: [], notAppliedCount: count, notApplied: [record])
  }

  private func record(
    type: String,
    key: String,
    fields: [String: NotAppliedFieldValue],
    parents: [MissingParent] = [],
    isUndecodable: Bool = false,
    modificationDate: Date? = nil
  ) -> NotAppliedRecord {
    NotAppliedRecord(
      recordType: type,
      primaryKey: key,
      modificationDate: modificationDate,
      fields: fields,
      missingParents: parents,
      isUndecodable: isUndecodable,
      zoneID: CKRecordZone.ID(zoneName: "private-zone", ownerName: CKCurrentUserDefaultName)
    )
  }

  private func makeDatabase() throws -> DatabaseQueue {
    let database = try DatabaseQueue()
    try database.write { db in
      try db.execute(sql: "CREATE TABLE recipes (id TEXT PRIMARY KEY, title TEXT NOT NULL)")
      try db.execute(sql: "CREATE TABLE ingredientLines (id TEXT PRIMARY KEY, recipeID TEXT NOT NULL)")
      try db.execute(sql: "CREATE TABLE instructionSteps (id TEXT PRIMARY KEY, recipeID TEXT NOT NULL)")
    }
    return database
  }

  private func seedRecipe(_ id: UUID, title: String, in database: DatabaseQueue) throws {
    try database.write { db in
      try db.execute(
        sql: "INSERT INTO recipes (id, title) VALUES (?, ?)",
        arguments: [id.uuidString, title]
      )
    }
  }

  private func uuid(_ value: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", value))!
  }
}
