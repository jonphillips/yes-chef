import Foundation

public enum CanonicalIngredient {
  public static let defaultPantryStaples: [String] = BuiltInKnowledge.current.pantryStaples

  // Built-in aliases are promoted from ingredient name fixes; don't add misses here by hand.
  // See ADR-0069 and ADR-0070.
  private static let aliases: [String: String] = BuiltInKnowledge.current.aliases

  private static let leadingDescriptors: Set<String> = [
    "chopped",
    "coarsely",
    "cracked",
    "crushed",
    "diced",
    "finely",
    "fresh",
    "freshly",
    "grated",
    "ground",
    "large",
    "medium",
    "minced",
    "peeled",
    "roughly",
    "small",
    "sliced",
    "squeezed",
    "thinly",
    "unpeeled",
    "very",
  ]

  /// State/form words the **grocery** key deliberately keeps (`fresh` vs `frozen` are different SKUs)
  /// but the **compare matrix** ignores — the matrix aligns on the base ingredient and lets each cell
  /// carry the form. See `comparisonKey`. Cost-of-error is asymmetric: a false merge is expensive on
  /// the shop but cheap and self-evident in the matrix (the cells show `fresh` vs `frozen`).
  private static let comparisonFormModifiers: Set<String> = [
    "boneless",
    "bottled",
    "canned",
    "cooked",
    "cured",
    "dried",
    "fresh",
    "frozen",
    "jarred",
    "packed",
    "raw",
    "ripe",
    "roasted",
    "skinless",
    "smoked",
    "toasted",
    "whole",
  ]

  private static let sizeContainers: Set<String> = [
    "bag", "bags", "can", "cans", "chunk", "chunks", "cube", "cubes", "piece", "pieces", "slice", "slices",
  ]

  public static func baseName(_ text: String?) -> String? {
    guard let text else { return nil }
    let base = strippingLeadingSizeAndContainerWords(from: strippingLeadingDimension(from: baseText(text)))
    let normalized = normalize(base)
    guard !normalized.isEmpty else { return nil }

    let stripped = strippingLeadingDescriptors(from: normalized)
    let herbLeaves: Set<String> = ["basil", "cilantro", "mint", "oregano", "parsley", "sage", "tarragon", "thyme"]
    let words = stripped.split(separator: " ").map(String.init)
    if words.count >= 2, ["leaf", "leave", "leaves"].contains(words.last ?? ""), herbLeaves.contains(words[words.count - 2]) {
      return words.dropLast().joined(separator: " ")
    }
    if let alias = aliases[normalized] {
      return alias
    }
    if let alias = aliases[stripped] {
      return alias
    }

    let singular = lightlySingularized(stripped)
    if let alias = aliases[singular] {
      return alias
    }
    return singular
  }

  /// The canonical keys of each side of an `X and Y` name (`salt and freshly cracked black pepper` →
  /// `["salt", "black pepper"]`), or `nil` when the name isn't a compound. Pantry matching uses it so a
  /// compound line is assumed when every part is — without enumerating every spelling of the pair.
  public static func compoundParts(
    _ canonicalName: String,
    fixes: IngredientNameFixes = .empty
  ) -> [String]? {
    let parts = canonicalName.components(separatedBy: " and ")
    guard parts.count > 1 else { return nil }
    let keys = parts.compactMap(fixes.canonicalName)
    return keys.count == parts.count ? keys : nil
  }

  /// A **coarser** key than `canonicalName`, used only by the Workbench Compare matrix to align rows.
  /// A strict coarsening: same alias/singularize pipeline, but form/state words (`fresh`, `frozen`,
  /// `dried`, `canned`…) and prep/size descriptors are stripped from **any** position, so variants of
  /// one ingredient share a row and the difference shows in the cells. Never feed this to grocery
  /// consolidation or pantry matching — those must keep `fresh`/`frozen`/`dried` distinct.
  public static func comparisonKey(_ text: String?) -> String? {
    guard let text else { return nil }
    let base = baseText(text)
    let normalized = normalize(base)
    guard !normalized.isEmpty else { return nil }

    if let alias = aliases[normalized] {
      return alias
    }

    let stripped = strippingModifiers(from: normalized)
    if !stripped.isEmpty, let alias = aliases[stripped] {
      return alias
    }

    let candidate = stripped.isEmpty ? normalized : stripped
    let singular = lightlySingularized(candidate)
    if let alias = aliases[singular] {
      return alias
    }
    return singular
  }

  static func displayName(_ text: String) -> String {
    let original = text.nonEmptyGroceryText ?? text
    let normalized = normalize(baseText(text))
    if let alias = aliases[normalized] {
      return alias
    }

    let stripped = strippingLeadingDescriptors(from: normalized)
    if let alias = aliases[stripped] {
      return alias
    }

    let singular = lightlySingularized(stripped)
    if let alias = aliases[singular] {
      return alias
    }
    return original
  }

  static func canonicalText(_ text: String?) -> String? {
    guard let text else { return nil }
    let normalized = normalize(text)
    return normalized.isEmpty ? nil : normalized
  }

  private static func baseText(_ text: String) -> String {
    let beforeSemicolon = text.components(separatedBy: ";").first ?? text
    let beforeParenthetical = beforeSemicolon.components(separatedBy: "(").first ?? beforeSemicolon
    let commaParts = beforeParenthetical.split(separator: ",", omittingEmptySubsequences: false)
    guard var base = commaParts.first.map(String.init) else { return beforeParenthetical }

    // Keep commas inside a leading descriptor phrase; a comma after the ingredient starts a note.
    let commaModifiers = leadingDescriptors.union(comparisonFormModifiers)
    for part in commaParts.dropFirst() {
      let leftWords = normalize(base).split(separator: " ").map(String.init)
      let rightWords = normalize(String(part)).split(separator: " ").map(String.init)
      guard !leftWords.isEmpty,
            leftWords.allSatisfy(commaModifiers.contains),
            let firstRightWord = rightWords.first,
            commaModifiers.contains(firstRightWord)
      else { break }
      base += " " + part
    }
    return base
  }

  private static func strippingLeadingDimension(from text: String) -> String {
    let fraction = #"[¼½¾⅓⅔⅛⅜⅝⅞⅕⅖⅗⅘⅙⅚]"#
    let number = #"(?:\d+(?:\.\d+)?(?:\s+\d+/\d+|\s*"# + fraction + #")?|\d+/\d+|"# + fraction + #")"#
    let pattern = #"^\s*"# + number
      + #"(?:\s*(?:-\s*to\s+|[-–—]\s*|to\s+)"# + number + #")?\s*-?\s*(?:inch|inches)\b\s*"#
    guard
      let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
      let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
      let range = Range(match.range, in: text)
    else { return text }

    var words = text[range.upperBound...].split(whereSeparator: \.isWhitespace).map(String.init)
    if let first = words.first, sizeContainers.contains(first.lowercased()) {
      words.removeFirst()
    }
    return words.joined(separator: " ")
  }

  private static func strippingLeadingSizeAndContainerWords(from text: String) -> String {
    var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
    while words.count > 1 {
      if let first = words.first, isSizeToken(first) {
        words.removeFirst()
        continue
      }
      if let first = words.first, sizeContainers.contains(first.lowercased()) {
        words.removeFirst()
        continue
      }
      break
    }
    return words.joined(separator: " ")
  }

  private static func isSizeToken(_ token: String) -> Bool {
    let lower = token.lowercased().trimmingCharacters(in: .punctuationCharacters)
    return lower.range(of: #"^\d+(?:\.\d+)?(?:-?(?:inch|inches|ounce|ounces|oz|pound|pounds|lb|lbs|g|kg))$"#, options: .regularExpression) != nil
  }

  private static func normalize(_ text: String) -> String {
    text
      .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
      .replacingOccurrences(of: "-", with: " ")
      .split(whereSeparator: \.isWhitespace)
      .joined(separator: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func strippingLeadingDescriptors(from text: String) -> String {
    var words = text.split(separator: " ").map(String.init)
    while let first = words.first, leadingDescriptors.contains(first) {
      words.removeFirst()
    }
    return words.joined(separator: " ")
  }

  /// Drop prep/size descriptors and form/state words from **any** position — the compare key's extra
  /// coarsening step over the grocery key's leading-only strip.
  private static func strippingModifiers(from text: String) -> String {
    let removable = leadingDescriptors.union(comparisonFormModifiers)
    let words = text.split(separator: " ").map(String.init).filter { !removable.contains($0) }
    return words.joined(separator: " ")
  }

  /// Words the generic `-ies → y` / `-s` rules singularize wrong. Keyed by the plural (as it appears
  /// after `normalize`), mapped to the canonical singular. Targeted exception, not a rule rewrite:
  /// only these listed forms divert; `berries → berry`, `tomatoes → tomato`, etc. stay on the generic
  /// path. Every chile-pepper spelling converges on `chile` so the Compare matrix aligns them on one
  /// row (the naive rule turned `chilies → chily`, which never matched `chile` from `chiles`).
  private static let irregularSingulars: [String: String] = [
    "chile": "chile",
    "chiles": "chile",
    "chilies": "chile",
    "chilis": "chile",
    "chilli": "chile",
    "chillies": "chile",
    "chillis": "chile",
    "leaves": "leaf",
    "molasses": "molasses",
    "hummus": "hummus",
    "couscous": "couscous",
  ]

  private static func lightlySingularized(_ text: String) -> String {
    let words = text.split(separator: " ").map(String.init)
    guard var last = words.last else { return text }

    if let irregular = irregularSingulars[last] {
      last = irregular
    } else if last.hasSuffix("ies"), last.count > 3 {
      last = String(last.dropLast(3)) + "y"
    } else if last.hasSuffix("oes"), last.count > 3 {
      last = String(last.dropLast(2))
    } else if last.hasSuffix("s"),
              !last.hasSuffix("ss"),
              !last.hasSuffix("us"),
              last.count > 3 {
      last = String(last.dropLast())
    }

    return (words.dropLast() + [last]).joined(separator: " ")
  }
}
