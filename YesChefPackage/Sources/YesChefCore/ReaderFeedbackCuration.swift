import Dependencies
import Foundation
import LLMClientKit

public struct ReaderFeedbackTip: Equatable, Sendable, Identifiable {
  public var id: String { text }
  public var text: String
  public var provenanceKind: ReaderFeedbackProvenanceKind
  public var supportCount: Int
  public var backingComments: [ReaderFeedbackBackingComment]

  public init(
    text: String,
    provenanceKind: ReaderFeedbackProvenanceKind = .singularPreserved,
    supportCount: Int = 1,
    backingComments: [ReaderFeedbackBackingComment] = []
  ) {
    self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    self.provenanceKind = provenanceKind
    self.supportCount = max(supportCount, backingComments.count, 1)
    self.backingComments = backingComments
  }
}

public enum ReaderFeedbackProvenanceKind: String, Equatable, Sendable {
  case consensusDistilled
  case singularPreserved

  public var displayName: String {
    switch self {
    case .consensusDistilled: "Consensus"
    case .singularPreserved: "Single Comment"
    }
  }
}

public struct ReaderFeedbackBackingComment: Equatable, Sendable, Identifiable {
  public var id: Int { commentNumber }
  public var commentNumber: Int
  public var text: String
  public var helpfulCount: Int

  public init(commentNumber: Int, text: String, helpfulCount: Int) {
    self.commentNumber = commentNumber
    self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    self.helpfulCount = helpfulCount
  }
}

public enum ReaderFeedbackCurationError: LocalizedError, Equatable, ModelCallResponseFormatFailure, Sendable {
  case responseUnreadable
  case responseTruncated

  public var errorDescription: String? {
    switch self {
    case .responseUnreadable: "The curated tips could not be read. Try again."
    case .responseTruncated: "The curated tips ran out of room before they finished. Try again."
    }
  }

  public var responseFormatOutcome: ModelCallResponseFormatOutcome {
    switch self {
    case .responseUnreadable: .unreadable
    case .responseTruncated: .truncated
    }
  }
}

public struct ReaderFeedbackCurationClient: Sendable {
  public var curate: @Sendable (_ comments: [RawComment], _ sourceURL: URL?) async throws -> [ReaderFeedbackTip]

  public init(
    curate: @escaping @Sendable (_ comments: [RawComment], _ sourceURL: URL?) async throws -> [ReaderFeedbackTip]
  ) {
    self.curate = curate
  }

  public func callAsFunction(comments: [RawComment], sourceURL: URL?) async throws -> [ReaderFeedbackTip] {
    try await curate(comments, sourceURL)
  }
}

extension ReaderFeedbackCurationClient: DependencyKey {
  public static let liveValue = ReaderFeedbackCurationClient { comments, sourceURL in
    // Bound the prompt: a full NYT "Most Helpful" load can be dozens of notes, which
    // overruns the frontier context window (input + max_output_tokens). Keep the most
    // helpful `maxComments`, stably (helpful desc, then original order) so the numbering
    // handed to `prompt` and `parse` stays aligned.
    let comments = preparedComments(comments)
    guard !comments.isEmpty else { return [] }
    @Dependency(\.modelClient) var modelClient
    @Dependency(\.apiKeyStore) var apiKeyStore
    @Dependency(\.recipeChatProviderPreference) var providerPreference
    @Dependency(\.recipeChatTierPreference) var tierPreference

    let availableProviders = FrontierProvider.allCases.filter { apiKeyStore.key($0) != nil }
    let resolvedTier = try resolveTier(
      useFrontier: tierPreference.current(),
      preferredProvider: providerPreference.current(),
      availableProviders: availableProviders,
      requirement: .frontierRequired
    )

    let call = ModelCall(
      surface: .reader,
      task: .feedbackCuration,
      tierResolution: resolvedTier.resolution,
      contextLayers: ModelCallContextLayers(
        included: [.readerComments],
        omitted: [.tasteProfile]
      ),
      tier: resolvedTier.tier,
      system: instructions + "\n\n" + jsonInstructions,
      prompt: prompt(comments: comments, sourceURL: sourceURL),
      maxTokens: maxTokens,
      reasoningEffort: .high,
      promptPreferenceKey: AIPromptPreferenceKind.readerFeedback.rawValue,
      responseFormat: .jsonSchema(name: "reader_feedback_tips", schema: responseSchema)
    )
    return try await call.complete(using: modelClient) { response in
      guard !response.wasBlockedByProvider else { throw StructuredModelResponseError.responseBlocked }
      guard !response.wasTruncated else { throw ReaderFeedbackCurationError.responseTruncated }
      do {
        return try parseJSONReturnReportingErrors(response.text, comments: comments)
      } catch {
        throw ReaderFeedbackCurationError.responseUnreadable
      }
    }
  }

  public static let testValue = ReaderFeedbackCurationClient { _, _ in [] }

  /// The most-helpful reader comments to curate in one pass. Bounds prompt input so a
  /// large "Show more" load can't overrun the frontier context window.
  static let maxComments = 40

  /// Output budget. On a high-effort reasoning model this also funds reasoning tokens,
  /// so it is deliberately generous — a single-user personal call, not a server path.
  static let maxTokens = 32_768

  static let instructions = """
    You curate reader comments for a recipe app. Your primary job is ruthless selectivity.
    Most comments are noise: praise, nostalgia, sourcing complaints, obvious substitutions, or taste-only notes.
    Keep only distinct, non-obvious, genuinely useful cooking tips: technique corrections, timing or temperature fixes,
    ratio tweaks, failure warnings, or result-changing improvements the recipe did not already make clear.

    Keep each point atomic. Synthesize within one point when several commenters converge on the same change,
    and keep distinct changes as separate entries. Do not blend separate changes into one paragraph.

    Bias toward precision over recall. Returning a few strong points is correct. Returning no points is correct
    when nothing clears the bar.

    Do not include `YC-LEARNINGS:`. This is curated source evidence awaiting the cook's review, not a new finding.
    """

  static let responseSchema: JSONValue = [
    "type": "object",
    "properties": [
      "tips": [
        "type": "array",
        "items": [
          "type": "object",
          "properties": [
            "text": ["type": "string"],
            "kind": ["type": "string", "enum": ["consensusDistilled", "singularPreserved"]],
            "supportCount": ["type": "integer"],
            "commentNumbers": ["type": "array", "items": ["type": "integer"]],
          ],
          "required": ["text", "kind", "supportCount", "commentNumbers"],
          "additionalProperties": .bool(false),
        ],
      ]
    ],
    "required": ["tips"],
    "additionalProperties": .bool(false),
  ]

  static let jsonInstructions = """
    Two provenance kinds are both first-class:
    - consensusDistilled: many comments support the same atomic point. Return one point with a support count.
    - singularPreserved: one rich, specific comment is worth preserving largely intact.

    When several comments say the same useful thing, emit one consensusDistilled point with the backing commentNumbers.
    When one comment has a useful specific contribution, emit one singularPreserved point.

    Return ONLY strict JSON:
    {"tips": [
      {
        "text": "one atomic reader-feedback point",
        "kind": "consensusDistilled or singularPreserved",
        "supportCount": 2,
        "commentNumbers": [1, 7]
      }
    ]}

    Use straight ASCII double-quote characters (`"`) for every JSON key and string delimiter. Never use
    typographic/smart quotes (`“` or `”`).
    """

  static func prompt(comments: [RawComment], sourceURL: URL?) -> String {
    let renderedComments = comments
      .enumerated()
      .map { index, comment in
        """
        Comment \(index + 1) (helpful count: \(comment.helpfulCount)):
        \(comment.text)
        """
      }
      .joined(separator: "\n\n")
    return """
      Source URL: \(sourceURL?.absoluteString ?? "(unknown)")

      Reader comments, already sorted by the site/playbook toward Most Helpful:
      \(renderedComments)

      Select only comments that carry durable, specific cooking value. Keep redundancy intact as the consensus signal:
      when several comments say the same useful thing, emit one point with the backing comment numbers.
      When one comment has a useful specific contribution, emit one point for it.
      """
  }

  /// The outboard hand-off returns labeled text that survives copying from chat.
  public static func handoffPrompt(
    comments: [RawComment],
    sourceURL: URL?,
    preference: String
  ) -> String {
    let comments = preparedComments(comments)
    return """
    \(instructions)

    Reader-feedback preferences:
    \(preference)

    \(prompt(comments: comments, sourceURL: sourceURL))

    Return each point as two labeled lines, with a blank line between points:

    Tip: one atomic reader-feedback point, in plain text
    Comments: 4, 8, 12

    `Comments:` lists the number of every comment that supports the point. When several comments converge on the same
    change, write one point and list them all. When one specific comment is worth keeping largely intact, list only
    its number. Plain text only: no bullets, bold, or code block. If no comment clears the bar, return the single line
    `No tips`.

    For a Yes Chef handoff return, put the deliverable after the required `YC-HANDOFF:`
    and `YC-CONTRACT:` routing lines.
    """
  }

  /// Applies the same selection, order, and prompt bound for both curation routes so that
  /// `commentNumbers` have the same meaning when a copied prompt is pasted back into the capture.
  public static func preparedComments(_ comments: [RawComment]) -> [RawComment] {
    comments
      .compactMap(\.cleanedForReaderFeedbackCuration)
      .enumerated()
      .sorted { lhs, rhs in
        lhs.element.helpfulCount != rhs.element.helpfulCount
          ? lhs.element.helpfulCount > rhs.element.helpfulCount
          : lhs.offset < rhs.offset
      }
      .prefix(maxComments)
      .map(\.element)
  }

  /// Lossless-or-loud. Validate the returned JSON before reading tips or their comment references.
  public static func parseJSONReturnReportingErrors(
    _ text: String,
    comments: [RawComment] = []
  ) throws -> [ReaderFeedbackTip] {
    let json = jsonSlice(text) ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
    let raw: Any
    do {
      raw = try JSONSerialization.jsonObject(with: Data(json.utf8))
    } catch {
      raw = try JSONSerialization.jsonObject(with: Data(normalizingTypographicJSONQuotes(in: json).utf8))
    }

    let elements: [[String: Any]]
    if let object = raw as? [String: Any], let tips = object["tips"] as? [[String: Any]] {
      elements = tips
    } else if let tips = raw as? [[String: Any]] {
      elements = tips
    } else {
      throw ReaderFeedbackCurationError.responseUnreadable
    }

    var seen: Set<String> = []
    let tips = elements.compactMap { element -> ReaderFeedbackTip? in
      guard let text = (element["text"] as? String)?.cleanedReaderFeedbackText else { return nil }
      let key = text.lowercased()
      guard seen.insert(key).inserted else { return nil }
      let backingComments = backingComments(from: element, comments: comments)
      let supportCount = element["supportCount"] as? Int ?? backingComments.count
      return ReaderFeedbackTip(
        text: text,
        provenanceKind: provenanceKind(from: element, supportCount: supportCount),
        supportCount: supportCount,
        backingComments: backingComments
      )
    }
    guard elements.isEmpty || !tips.isEmpty else { throw ReaderFeedbackCurationError.responseUnreadable }
    return tips
  }

  static func jsonErrorDescription(_ error: any Error) -> String {
    if error is ReaderFeedbackCurationError { return "expected a list of tips" }
    return (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? error.localizedDescription
  }

  private static func backingComments(
    from element: [String: Any],
    comments: [RawComment]
  ) -> [ReaderFeedbackBackingComment] {
    let commentNumbers = (element["commentNumbers"] as? [Int])
      ?? (element["backingCommentNumbers"] as? [Int])
      ?? (element["sourceCommentNumbers"] as? [Int])
      ?? []
    let numberedComments = commentNumbers.compactMap { commentNumber -> ReaderFeedbackBackingComment? in
      let index = commentNumber - 1
      guard comments.indices.contains(index) else { return nil }
      let comment = comments[index]
      return ReaderFeedbackBackingComment(
        commentNumber: commentNumber,
        text: comment.text,
        helpfulCount: comment.helpfulCount
      )
    }
    if !numberedComments.isEmpty {
      return numberedComments
    }
    let inlineComments = (element["comments"] as? [String]) ?? (element["backingComments"] as? [String]) ?? []
    return inlineComments.enumerated().compactMap { index, text in
      guard let cleanedText = text.cleanedReaderFeedbackText else { return nil }
      return ReaderFeedbackBackingComment(
        commentNumber: index + 1,
        text: cleanedText,
        helpfulCount: 0
      )
    }
  }

  private static func provenanceKind(
    from element: [String: Any],
    supportCount: Int
  ) -> ReaderFeedbackProvenanceKind {
    guard let kind = element["kind"] as? String else {
      return supportCount > 1 ? .consensusDistilled : .singularPreserved
    }
    switch kind {
    case ReaderFeedbackProvenanceKind.consensusDistilled.rawValue:
      return .consensusDistilled
    case ReaderFeedbackProvenanceKind.singularPreserved.rawValue:
      return .singularPreserved
    default:
      return supportCount > 1 ? .consensusDistilled : .singularPreserved
    }
  }

  /// The outermost JSON value, so a code fence or a sentence around it doesn't cost the reply.
  private static func jsonSlice(_ text: String) -> String? {
    guard let open = text.firstIndex(where: { $0 == "[" || $0 == "{" }),
      let close = text.lastIndex(of: text[open] == "[" ? "]" : "}"), open < close
    else { return nil }
    return String(text[open...close])
  }

  /// Chat clients can turn JSON's ASCII delimiters into typographic quotes while copying.
  /// Normalize only those delimiters before validating the otherwise unchanged JSON contract.
  private static func normalizingTypographicJSONQuotes(in text: String) -> String {
    text
      .replacingOccurrences(of: "\u{201C}", with: "\"")
      .replacingOccurrences(of: "\u{201D}", with: "\"")
  }
}

extension DependencyValues {
  public var readerFeedbackCurationClient: ReaderFeedbackCurationClient {
    get { self[ReaderFeedbackCurationClient.self] }
    set { self[ReaderFeedbackCurationClient.self] = newValue }
  }
}

private extension String {
  var cleanedReaderFeedbackText: String? {
    let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }
}

private extension RawComment {
  var cleanedForReaderFeedbackCuration: RawComment? {
    guard let text = text.cleanedReaderFeedbackText else { return nil }
    return RawComment(text: text, helpfulCount: helpfulCount)
  }
}

extension AIHandoffReturn {
  public struct ReaderFeedbackReturn: Equatable, Sendable {
    public var tips: [ReaderFeedbackTip]
    public var unparsedLines: [String]
    public var jsonError: String? = nil
    public var isEmptyResponse = false
  }

  public static func readerFeedback(from text: String, comments: [RawComment] = []) -> [ReaderFeedbackTip] {
    readerFeedbackReturn(from: text, comments: comments).tips
  }

  public static func readerFeedbackReturn(
    from text: String,
    comments: [RawComment] = []
  ) -> ReaderFeedbackReturn {
    let normalized: String
    if text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("YC-HANDOFF:"),
      let contract = try? AIHandoffReturnContract.strippingMarker(from: text),
      let routed = AIHandoffToken.stripping(from: contract.text)
    {
      normalized = routed.payload
    } else {
      normalized = text
    }
    let deliverable = splitting(normalized).deliverable
    let trimmed = deliverable.trimmingCharacters(in: .whitespacesAndNewlines)
    if ReaderFeedbackLineParser.hasTipLabel(in: trimmed) {
      let parsed = ReaderFeedbackLineParser.parse(
        trimmed, comments: ReaderFeedbackCurationClient.preparedComments(comments)
      )
      return ReaderFeedbackReturn(tips: parsed.tips, unparsedLines: parsed.unparsedLines)
    }
    if trimmed.range(of: #"(?i)^`?no tips\.?`?$"#, options: .regularExpression) != nil {
      return ReaderFeedbackReturn(tips: [], unparsedLines: [], isEmptyResponse: true)
    }
    let jsonStart = trimmed.components(separatedBy: .newlines)
      .first(where: { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") && !$0.trimmingCharacters(in: .whitespaces).isEmpty })?
      .trimmingCharacters(in: .whitespaces) ?? ""
    if jsonStart.hasPrefix("[") || jsonStart.hasPrefix("{") || jsonStart.hasPrefix(#"\["#) || jsonStart.hasPrefix(#"\{"#) {
      do {
        let tips = try ReaderFeedbackCurationClient.parseJSONReturnReportingErrors(
          trimmed, comments: ReaderFeedbackCurationClient.preparedComments(comments)
        )
        return ReaderFeedbackReturn(tips: tips, unparsedLines: [], isEmptyResponse: tips.isEmpty)
      } catch {
        return ReaderFeedbackReturn(
          tips: [], unparsedLines: [], jsonError: ReaderFeedbackCurationClient.jsonErrorDescription(error)
        )
      }
    }
    return ReaderFeedbackReturn(tips: [], unparsedLines: trimmed.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
  }
}
