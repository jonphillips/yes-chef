import Dependencies
import Foundation
import LLMClientKit
import Testing
import YesChefCore

@Suite
struct ReaderFeedbackLineTests {
  private func fixture(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "txt"))
    return try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  @Test
  func labelsSurviveCopyFormatting() throws {
    let labeled = try fixture("reader-feedback-labeled-return")
    let comments = (1...30).map { RawComment(text: "Comment \($0)", helpfulCount: 31 - $0) }
    let oneLine = labeled.components(separatedBy: .newlines).joined(separator: " ")
    let escaped = oneLine.replacingOccurrences(of: "2, 30", with: #"\[2, 30\]"#)
    let bold = labeled.replacingOccurrences(of: "Tip:", with: "- **Tip:**")
      .replacingOccurrences(of: "Comments:", with: "1. **Comments:**")
    let decoratedJoined = bold.components(separatedBy: .newlines).joined(separator: " ")
    let headers = "YC-HANDOFF: 5D7A4A74-D38B-4CFB-94DE-8E97763E8B49 YC-CONTRACT: v3 "
    let expected = AIHandoffReturn.readerFeedbackReturn(from: labeled, comments: comments)
    #expect(expected.tips.map { $0.backingComments.map(\.commentNumber) } == [[2, 30], [5, 7], [5]])
    #expect(expected.tips.map(\.provenanceKind) == [.consensusDistilled, .consensusDistilled, .singularPreserved])
    for variant in [oneLine, escaped, bold, headers + oneLine, headers + decoratedJoined] {
      let result = AIHandoffReturn.readerFeedbackReturn(from: variant, comments: comments)
      #expect(result.tips == expected.tips)
      #expect(result.unparsedLines.isEmpty)
    }
  }

  @Test
  func wrappedAndMalformedListsKeepTheirEvidence() {
    let result = AIHandoffReturn.readerFeedbackReturn(
      from: """
      Tip: Cook until “jammy”. Pro tip: use a lid
      to retain moisture.
      Comments: 1 and 1, 2.
      Tip: Bad list.
      Comments: 4-8
      Tip: Rest before serving.
      Comment: 2
      """,
      comments: [RawComment(text: "First", helpfulCount: 2), RawComment(text: "Second", helpfulCount: 1)]
    )
    #expect(result.tips.map(\.text) == ["Cook until “jammy”. Pro tip: use a lid to retain moisture.", "Rest before serving."])
    #expect(result.tips.first?.supportCount == 2)
    #expect(result.unparsedLines.joined(separator: " ").contains("Comments: 4-8"))
  }

  @Test
  func preservesProseAndWrappedNumbersAndCarriageReturns() {
    let result = AIHandoffReturn.readerFeedbackReturn(
      from: "Tip: Don’t trust the comments: use a lid.\rComments: 1\r\rTip: Add salt in Step\r1.\rComments: 1"
    )
    #expect(result.tips.map(\.text) == ["Don’t trust the comments: use a lid.", "Add salt in Step 1."])
    #expect(result.unparsedLines.isEmpty)
    let empty = AIHandoffReturn.readerFeedbackReturn(from: "Tip:\nTip: Use a lid.")
    #expect(empty.unparsedLines == ["Tip:"])
  }

  @Test
  func jsonDoesNotRouteOnLabelsInsideStringsOrRewriteUnicode() throws {
    let text = "[{\"text\":\"Comments: 1 Tip: Rest\u{2028}before slicing.\"}]"
    let result = AIHandoffReturn.readerFeedbackReturn(from: text)
    #expect(result.tips.first?.text == "Comments: 1 Tip: Rest\u{2028}before slicing.")
  }

  @Test
  func jsonIsValidatedWithoutChangingValidText() throws {
    let returned = AIHandoffReturn.readerFeedbackReturn(from: try fixture("reader-feedback-escaped-return"))
    #expect(returned.jsonError != nil)
    #expect(returned.unparsedLines.isEmpty)
    let valid = try ReaderFeedbackCurationClient.parseJSONReturnReportingErrors(
      #"[{"text":"Cook until “jammy”."}]"#
    )
    #expect(valid.first?.text == "Cook until “jammy”.")
    #expect(throws: (any Error).self) {
      try ReaderFeedbackCurationClient.parseJSONReturnReportingErrors(#"{"feedback":[]}"#)
    }
    #expect(throws: (any Error).self) {
      try ReaderFeedbackCurationClient.parseJSONReturnReportingErrors(#"[{"text":" "}]"#)
    }
  }

  @Test
  func unreadableLiveReplyThrowsAndEmptyArraySucceeds() async throws {
    for reply in ["unreadable", "[]"] {
      try await withDependencies {
        $0.apiKeyStore = readerFeedbackAPIKeyStore([.anthropic: "sk-anthropic"])
        $0.modelClient = StubModelClient { _ in ModelResponse(text: reply) }
      } operation: {
        if reply == "[]" {
          let tips = try await ReaderFeedbackCurationClient.liveValue(
            comments: [RawComment(text: "Use a lid.", helpfulCount: 1)], sourceURL: nil
          )
          #expect(tips.isEmpty)
        } else {
          await #expect(throws: ReaderFeedbackCurationError.responseUnreadable) {
            try await ReaderFeedbackCurationClient.liveValue(
              comments: [RawComment(text: "Use a lid.", helpfulCount: 1)], sourceURL: nil
            )
          }
        }
      }
    }
  }

  private let comments = (1...12).map { RawComment(text: "Comment \($0)", helpfulCount: 13 - $0) }

  @Test(arguments: ["4, 8, and 12", "4, 8 and 12", "[4, 8, and 12]"])
  func commentListsAcceptAnOxfordComma(list: String) {
    let result = AIHandoffReturn.readerFeedbackReturn(
      from: "Tip: Use a lid. Comments: \(list) Tip: Rest it. Comments: 1", comments: comments
    )
    #expect(result.tips.map { $0.backingComments.map(\.commentNumber) } == [[4, 8, 12], [1]])
    #expect(result.unparsedLines.isEmpty)
  }

  @Test(arguments: [
    "Here are the tips:\n[{\"text\": \"Use a lid.\"}]",
    "[{\"text\": \"Use a lid.\"}]\n\nThese were the strongest points.",
    "```json\r\n[{\"text\": \"Use a lid.\"}]\r\n```",
  ])
  func repliesWithProseAroundTheListStillParse(reply: String) throws {
    let tips = try ReaderFeedbackCurationClient.parseJSONReturnReportingErrors(reply)
    #expect(tips.map(\.text) == ["Use a lid."])
  }

  @Test
  func wrongShapeExplainsItselfInsideThePasteMessage() throws {
    let detail = try #require(AIHandoffReturn.readerFeedbackReturn(from: #"{"feedback": []}"#).jsonError)
    #expect(!detail.contains("Try again"))
  }

  @Test
  func copiedPromptNamesNoFieldsTheLineFormatLacks() {
    let prompt = ReaderFeedbackCurationClient.handoffPrompt(comments: comments, sourceURL: nil, preference: "")
    #expect(!prompt.contains("consensusDistilled"))
    #expect(!prompt.contains("singularPreserved"))
    #expect(!prompt.contains("support count"))
  }

  @Test
  func noTipsMayKeepItsBackticks() {
    #expect(AIHandoffReturn.readerFeedbackReturn(from: "`No tips`").isEmptyResponse)
  }
}
