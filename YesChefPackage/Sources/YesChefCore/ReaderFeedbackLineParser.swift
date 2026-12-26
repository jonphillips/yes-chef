import Foundation

/// Review-dependent text survives copying with or without line breaks.
enum ReaderFeedbackLineParser {
  private static let labels = #"(?i)(?:\*\*)?(tip|comments?)(?:\*\*)?:(?:\*\*)?"#
  private static let decoration = #"^[ \t]*(?:(?:[-*•]|[0-9]+\.)[ \t]*)?$"#
  private static let numbers = #"(?i)^\s*(?:\\?\[\s*)?([0-9]+(?:\s*(?:,\s*and\b|,|\band\b)\s*[0-9]+)*)(?:\s*\\?\])?\.?[ \t]*$"#

  static func hasTipLabel(in text: String) -> Bool {
    let source = text as NSString
    return matches(labels, in: source).contains { token in
      source.substring(with: token.range(at: 1)).lowercased() == "tip"
        && linePrefix(in: source, at: token.range.location).range(of: decoration, options: .regularExpression) != nil
    }
  }

  private static func matches(_ pattern: String, in text: NSString) -> [NSTextCheckingResult] {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
    return regex.matches(in: text as String, range: NSRange(location: 0, length: text.length))
  }

  private static func linePrefix(in text: NSString, at location: Int) -> String {
    let before = text.substring(to: location) as NSString
    let newline = before.rangeOfCharacter(from: .newlines, options: .backwards).location
    return before.substring(from: newline == NSNotFound ? 0 : newline + 1)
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
      let prefix = linePrefix(in: text, at: token.range.location)
      let lineLabel = prefix.range(of: decoration, options: .regularExpression) != nil
      var followsComments = false
      var location = token.range.location
      if let comment = lastComment, comment.location >= (starts.last?.location ?? 0) {
        let end = NSMaxRange(comment)
        let between = text.substring(with: NSRange(location: end, length: token.range.location - end))
        let list = between.replacingOccurrences(
          of: #"[ \t]+(?:[-*•]|[0-9]+\.)[ \t]*$"#, with: "", options: .regularExpression
        )
        followsComments = !matches(numbers, in: list as NSString).isEmpty
        if followsComments, list != between {
          location -= (between as NSString).length - (list as NSString).length
        }
      }
      if lineLabel || followsComments {
        if lineLabel { location = token.range.location - (prefix as NSString).length }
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
      let candidates = matches(labels, in: body).filter {
        body.substring(with: $0.range(at: 1)).lowercased() != "tip"
      }
      let comment = candidates.first { candidate in
        let tail = body.substring(from: NSMaxRange(candidate.range))
        let firstLine = tail.components(separatedBy: .newlines).first ?? ""
        return !matches(numbers, in: firstLine as NSString).isEmpty
      } ?? candidates.last
      if let comment {
        var before = body.substring(to: comment.range.location)
        let prefix = linePrefix(in: body, at: comment.range.location)
        if prefix.range(of: decoration, options: .regularExpression) != nil {
          before = String(before.dropLast(prefix.count))
        } else {
          before = before.replacingOccurrences(
            of: #"[ \t]+(?:[-*•]|[0-9]+\.)[ \t]*\z"#, with: "", options: .regularExpression
          )
        }
        let tip = before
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
        let first = lines.first ?? ""
        if first.trimmingCharacters(in: .whitespaces).isEmpty {
          remainder.append("Tip:")
        } else {
          addTip(first, numbers: [])
        }
        appendRemainder(lines.dropFirst().joined(separator: "\n"))
      }
    }
    return (tips, remainder)
  }
}
