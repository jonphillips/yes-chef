import CustomDump
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Testing
import YesChefCore

@Suite(
  .serialized,
  .dependencies {
    try $0.bootstrapDatabase()
  }
)
struct PastedHandoffReturnTests {
  private let handoffID = UUID(uuidString: "5D7A4A74-D38B-4CFB-94DE-8E97763E8B49")!
  private let captureID = SampleUUIDSequence.uuid(38_180)
  private let now = Date(timeIntervalSinceReferenceDate: 840_000_000)

  private func fixture() throws -> String {
    let url = try #require(Bundle.module.url(forResource: "reader-feedback-pasted-return", withExtension: "txt"))
    return try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func corrected(_ text: String) -> String {
    [
      ("4, 8, 12, 21, 23, 36", "[4, 8, 12, 21, 23, 36]"),
      ("“commentNumbers”: 1, 2", "“commentNumbers”: [1, 2]"),
      ("“commentNumbers”: 3, 5", "“commentNumbers”: [3, 5]"),
      ("“commentNumbers”: 6, 7", "“commentNumbers”: [6, 7]"),
      ("“commentNumbers”: 9, 10", "“commentNumbers”: [9, 10]"),
      ("“commentNumbers”: 11, 13", "“commentNumbers”: [11, 13]"),
    ].reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
  }

  private func createCaptureHandoff(in db: Database) throws {
    try AIHandoffRepository.create(
      AIHandoff(
        id: handoffID, sourceType: .capture, sourceID: captureID,
        taskType: .readerFeedbackCuration, createdAt: now, exportedPrompt: ""
      ),
      in: db
    )
  }

  @Test
  func malformedPastedJSONReportsTheJSONErrorWithoutImporting() throws {
    @Dependency(\.defaultDatabase) var database
    let original = try fixture()
    let oneLine = original.components(separatedBy: .newlines).joined(separator: " ")
    let withoutToken = original.components(separatedBy: .newlines).dropFirst().joined(separator: "\n")

    try database.write { db in
      try createCaptureHandoff(in: db)
      for result in [original, oneLine, withoutToken] {
        do {
          _ = try AIHandoffIntentImport.stageReaderFeedbackReview(
            handoffID: handoffID, result: result, captureID: captureID, in: db, now: now
          )
          Issue.record("Malformed JSON should fail.")
        } catch {
          #expect(error is AIHandoffIntentImportError)
          let message = error.localizedDescription
          #expect(message.contains("tips aren't valid JSON"))
          #expect(message.contains("line"))
          #expect(message.contains("column"))
          #expect(!message.contains("contract marker"))
        }
        #expect(try AIHandoffRepository.handoff(id: handoffID, in: db)?.status == .awaitingReturn)
      }
    }
  }

  @Test
  func escapedReaderFeedbackJSONFailsAtTheImportBoundary() throws {
    @Dependency(\.defaultDatabase) var database
    let url = try #require(Bundle.module.url(forResource: "reader-feedback-escaped-return", withExtension: "txt"))
    let payload = try String(contentsOf: url, encoding: .utf8)
    try database.write { db in
      try createCaptureHandoff(in: db)
      do {
        _ = try AIHandoffIntentImport.stageReaderFeedbackReview(
          handoffID: handoffID,
          result: "YC-HANDOFF: \(handoffID.uuidString)\n\(AIHandoffReturnContract.marker)\n\(payload)",
          captureID: captureID, in: db, now: now
        )
        Issue.record("Escaped JSON should fail.")
      } catch let error as AIHandoffIntentImportError {
        guard case .unreadableReaderFeedbackJSON = error else {
          Issue.record("Expected unreadable JSON, got \(error).")
          return
        }
      }
      #expect(try AIHandoffRepository.handoff(id: handoffID, in: db)?.status == .awaitingReturn)
    }
  }

  @Test(arguments: ["No tips", "NO TIPS.", "[]"])
  func emptyReaderFeedbackLeavesTheHandoffWaiting(deliverable: String) throws {
    @Dependency(\.defaultDatabase) var database
    try database.write { db in
      try createCaptureHandoff(in: db)
      #expect(throws: AIHandoffIntentImportError.noReaderFeedbackTips) {
        try AIHandoffIntentImport.stageReaderFeedbackReview(
          handoffID: handoffID,
          result: """
          YC-HANDOFF: \(handoffID.uuidString)
          \(AIHandoffReturnContract.marker)
          \(deliverable)
          """,
          captureID: captureID, in: db, now: now
        )
      }
      #expect(try AIHandoffRepository.handoff(id: handoffID, in: db)?.status == .awaitingReturn)
    }
  }

  @Test(arguments: [false, true])
  func correctedPastedJSONKeepsEveryTipAndItsBackingComments(oneLine: Bool) throws {
    @Dependency(\.defaultDatabase) var database
    let fixed = corrected(try fixture())
    let result = oneLine ? fixed.components(separatedBy: .newlines).joined(separator: " ") : fixed
    let comments = (1...36).map { RawComment(text: "Comment \($0)", helpfulCount: 37 - $0) }

    try database.write { db in
      try createCaptureHandoff(in: db)
      let staged = try AIHandoffIntentImport.stageReaderFeedbackReview(
        handoffID: handoffID, result: result, captureID: captureID, comments: comments, in: db, now: now
      )
      #expect(staged.warning == nil)
      #expect(staged.review.tips.count == 7)
      expectNoDifference(
        staged.review.tips.map { $0.backingComments.map(\.commentNumber) },
        [[4, 8, 12, 21, 23, 36], [1, 2], [3, 5], [6, 7], [9, 10], [11, 13], [14]]
      )
      #expect(try AIHandoffRepository.handoff(id: handoffID, in: db)?.status == .imported)
    }
  }

  @Test(arguments: [false, true])
  func joinedHeadersPreserveOrdinaryHandoffBodyAndRejectNewerVersions(leadingBlankLine: Bool) throws {
    @Dependency(\.defaultDatabase) var database
    let recipeID = SampleUUIDSequence.uuid(38_181)
    try database.write { db in
      try Recipe.insert { Recipe(id: recipeID, title: "Beans", dateCreated: now, dateModified: now) }.execute(db)
      try AIHandoffRepository.create(
        AIHandoff(
          id: handoffID, sourceType: .recipe, sourceID: recipeID,
          taskType: .recipeMakeAhead, createdAt: now, exportedPrompt: ""
        ),
        in: db
      )
      let body = "Make the chile sauce up to two days ahead."
      let prefix = leadingBlankLine ? "\n  " : ""
      let result = "\(prefix)YC-HANDOFF: \(handoffID.uuidString) YC-CONTRACT: v3 \(body)"
      let contract = try AIHandoffReturnContract.strippingMarker(from: result)
      #expect(contract.warning == nil)
      let review = try AIHandoffIntentImport.stageReview(
        handoffID: nil, result: contract.text, in: db, now: now
      )
      guard case let .recipeMakeAhead(recipe) = review else {
        Issue.record("Expected a make-ahead review.")
        return
      }
      #expect(recipe.handoffID == handoffID)
      #expect(recipe.makeAhead == body)
      #expect(throws: AIHandoffReturnContractError.instructionsOutOfDate) {
        try AIHandoffReturnContract.strippingMarker(from: "YC-HANDOFF: \(handoffID.uuidString) YC-CONTRACT: v4 \(body)")
      }
    }
  }
}
