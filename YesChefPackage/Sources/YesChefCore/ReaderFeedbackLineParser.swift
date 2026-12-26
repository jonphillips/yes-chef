import Foundation

/// Review-dependent text survives copying with or without line breaks.
enum ReaderFeedbackLineParser {
  private static let labels = #"(?i)(?:\*\*)?(tip|comments?)(?:\*\*)?:(?:\*\*)?"#
  private static let decoration = #"^[ \t]*(?:(?:[-*•]|[0-9]+\.)[ \t]*)?$"#
  private static let numbers = #"(?i)^\s*(?:\\?\[\s*)?([0-9]+(?:\s*(?:,|\band\b)\s*[0-9]+)*)(?:\s*\\?\])?\.?[ \t]*$"#

  static func hasTipLabel(in text: String) -> Bool {
    tipStarts(in: text as NSString).isEmpty == false
  }

  private static func matches(_ pattern: String, in text: NSString) -> [NSTextCheckingResult] {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
    return regex.matches(in: text as String, range: NSRange(location: 0, length: text.length))
  }

  private static func tipStarts(in text: NSString) -> [NSRange] {
    let tokens = matches(labels, in: text)
    var starts: [NSRange] = []
    var lastComment: NSRange?
    for token in tokens {
      let name = text.substring(with: token.range(at: 1)).lowercased()
      if name != "tip" {
        lastComment = token.range
        continue
      }
      let before = text.substring(to: token.range.location) as NSString
      let lineStart = before.range(of: "\n", options: .backwards).location
      let start = lineStart == NSNotFound ? 0 : lineStart + 1
      let prefix = before.substring(from: start)
      let lineLabel = prefix.range(of: decoration, options: .regularExpression) != nil
      var followsComments = false
      if let comment = lastComment, comment.location >= (starts.last?.location ?? 0) {
        let end = NSMaxRange(comment)
        let between = text.substring(with: NSRange(location: end, length: token.range.location - end))
        followsComments = !matches(numbers, in: between as NSString).isEmpty
      }
      if lineLabel || followsComments {
        let location = lineLabel ? start : token.range.location
        starts.append(NSRange(location: location, length: NSMaxRange(token.range) - location))
        lastComment = nil
      }
    }
    return starts
  }

  static func parse(
    _ text: String, comments: [RawComment]
  ) -> (tips: [ReaderFeedbackTip], unparsedLines: [String]) {
    let source = text as NSString
    let starts = tipStarts(in: source)
    var tips: [ReaderFeedbackTip] = []
    var remainder: [String] = []
    var seen: Set<String> = []

    func appendRemainder(_ value: String) {
      remainder += value.components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    func addTip(_ value: String, numbers: [Int]) {
      let tip = value.components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
      guard !tip.isEmpty, seen.insert(tip.lowercased()).inserted else { return }
      var used: Set<Int> = []
      let backing = numbers.compactMap { number -> ReaderFeedbackBackingComment? in
        guard number > 0, number <= comments.count, used.insert(number).inserted else { return nil }
        let comment = comments[number - 1]
        return ReaderFeedbackBackingComment(
          commentNumber: number, text: comment.text, helpfulCount: comment.helpfulCount
        )
      }
      tips.append(ReaderFeedbackTip(
        text: tip,
        provenanceKind: backing.count > 1 ? .consensusDistilled : .singularPreserved,
        supportCount: max(backing.count, 1),
        backingComments: backing
      ))
    }

    if let first = starts.first { appendRemainder(source.substring(to: first.location)) }
    for (index, start) in starts.enumerated() {
      let end = index + 1 < starts.count ? starts[index + 1].location : source.length
      let body = source.substring(with: NSRange(location: NSMaxRange(start), length: end - NSMaxRange(start))) as NSString
      let comment = matches(labels, in: body).first {
        body.substring(with: $0.range(at: 1)).lowercased() != "tip"
      }
      if let comment {
        let tip = body.substring(to: comment.range.location)
          .replacingOccurrences(of: #"(?m)^[ \t]*(?:[-*•]|[0-9]+\.)[ \t]*$"#, with: "", options: .regularExpression)
        let list = body.substring(from: NSMaxRange(comment.range))
        let lines = list.components(separatedBy: .newlines)
        let firstLine = lines.first ?? ""
        let listSource = firstLine as NSString
        if let match = matches(numbers, in: listSource).first {
          let numberText = listSource.substring(with: match.range(at: 1)) as NSString
          let values = matches(#"[0-9]+"#, in: numberText).compactMap { Int(numberText.substring(with: $0.range)) }
          addTip(tip, numbers: values)
          appendRemainder(lines.dropFirst().joined(separator: "\n"))
        } else {
          appendRemainder("Tip: " + tip + body.substring(from: comment.range.location))
        }
      } else {
        let lines = (body as String).components(separatedBy: .newlines)
        addTip(lines.first ?? "", numbers: [])
        appendRemainder(lines.dropFirst().joined(separator: "\n"))
      }
    }
    return (tips, remainder)
  }
}
