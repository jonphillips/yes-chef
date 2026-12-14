import Foundation

public enum QuantityParser {
  public struct LeadingQuantity {
    public let value: Double
    public let upperBound: Double?
    public let range: Range<String.Index>
  }

  public static func value(from text: String) -> Double? {
    Double(text) ?? fractionValue(text) ?? mixedNumberValue(text)
  }

  public static func fractionValue(_ text: String) -> Double? {
    if text.count == 1, let character = text.first, let value = vulgarFractions[character] {
      return value
    }

    let parts = text.split(separator: "/")
    guard
      parts.count == 2,
      let numerator = Double(parts[0]),
      let denominator = Double(parts[1]),
      denominator != 0
    else { return nil }
    return numerator / denominator
  }

  public static func mixedNumberValue(_ text: String) -> Double? {
    guard
      let fractionCharacter = text.last,
      let fraction = vulgarFractions[fractionCharacter]
    else { return nil }

    let wholeText = text.dropLast()
    guard !wholeText.isEmpty, let whole = Double(wholeText) else { return nil }
    return whole + fraction
  }

  public static func leadingValue(in text: String) -> Double? {
    leadingQuantity(in: text)?.value
  }

  /// The quantity at the *start* of `text`, or nil if it does not begin with one.
  ///
  /// This anchoring is deliberate and load-bearing for ingredient lines: in "1 cup onions" the
  /// leading number is the quantity, and a line like "onions, about 2 handfuls" must NOT scale off
  /// the 2. Do not relax it — see `firstQuantity(in:)` for the searching variant.
  public static func leadingQuantity(in text: String) -> LeadingQuantity? {
    quantity(startingAt: text.startIndex, in: text)
  }

  /// A leading ingredient amount, excluding dimensions such as "1 1/2-inch pieces".
  public static func leadingIngredientAmount(in text: String) -> LeadingQuantity? {
    guard let amount = leadingQuantity(in: text), !isHyphenatedSize(after: amount.range.upperBound, in: text) else {
      return nil
    }
    return amount
  }

  /// A leading ingredient amount range, excluding hyphenated dimensions such as "2-3-inch pieces".
  public static func leadingIngredientRange(in text: String) -> LeadingQuantity? {
    guard let amount = leadingIngredientAmount(in: text), amount.upperBound != nil else { return nil }
    return amount
  }

  /// The first quantity found anywhere in `text`.
  ///
  /// For yield and servings text, where the number is routinely preceded by a word — "Serves 2",
  /// "Makes 4 dozen", "Yield: 6". `leadingQuantity` returns nil for all of those, which silently
  /// meant "do not scale". Ranges are still picked up when the connector follows the first number,
  /// so "Serves 2 to 4" reads as 2...4 exactly like "2 to 4 servings" already does.
  public static func firstQuantity(in text: String) -> LeadingQuantity? {
    var index = text.startIndex
    while index < text.endIndex {
      if let found = quantity(startingAt: index, in: text) { return found }
      // Advance one whitespace-separated token and retry. `quantity(at:in:)` reads the token at its
      // start index, so stepping token by token is what makes this a search rather than a rescan.
      guard let tokenEnd = text[index...].firstIndex(where: \.isWhitespace) else { return nil }
      index = skipWhitespace(in: text, from: tokenEnd)
    }
    return nil
  }

  private static func quantity(startingAt index: String.Index, in text: String) -> LeadingQuantity? {
    guard let first = quantity(at: index, in: text) else { return nil }

    var end = first.range.upperBound
    let afterFirst = skipWhitespace(in: text, from: end)
    if let rangeStart = rangeStart(in: text, at: afterFirst),
       let second = quantity(at: rangeStart, in: text) {
      end = second.range.upperBound
      return LeadingQuantity(value: first.value, upperBound: second.value, range: first.range.lowerBound..<end)
    }

    return LeadingQuantity(value: first.value, upperBound: nil, range: first.range)
  }

  private static func quantity(at index: String.Index, in text: String) -> (value: Double, range: Range<String.Index>)? {
    let start = skipWhitespace(in: text, from: index)
    guard start < text.endIndex else { return nil }

    let tokenEnd = text[start...].firstIndex(where: \.isWhitespace) ?? text.endIndex
    let token = String(text[start..<tokenEnd])
    if let connectorIndex = token.firstIndex(where: { "-–—".contains($0) }) {
      let quantityText = String(token[..<connectorIndex])
      guard let value = value(from: quantityText) else { return nil }
      let end = text.index(start, offsetBy: quantityText.count)
      return (value, start..<end)
    }

    if let whole = Double(token) {
      let fractionStart = skipWhitespace(in: text, from: tokenEnd)
      if let fraction = fraction(at: fractionStart, in: text) {
        return (whole + fraction.value, start..<fraction.range.upperBound)
      }
      return (whole, start..<tokenEnd)
    }

    guard let value = value(from: token) else { return nil }
    return (value, start..<tokenEnd)
  }

  private static func fraction(at index: String.Index, in text: String) -> (value: Double, range: Range<String.Index>)? {
    guard index < text.endIndex else { return nil }
    let tokenEnd = text[index...].firstIndex(where: \.isWhitespace) ?? text.endIndex
    let end: String.Index
    if let connector = text[index..<tokenEnd].firstIndex(where: { "-–—".contains($0) }) {
      let afterConnector = text.index(after: connector)
      let rangeValueStart = skipWhitespace(in: text, from: afterConnector)
      if rangeValueStart < text.endIndex && isNumberStart(text[rangeValueStart]) {
        end = connector
      } else {
        end = tokenEnd
      }
    } else {
      end = tokenEnd
    }
    let token = String(text[index..<end])
    guard let value = fractionValue(token) else { return nil }
    return (value, index..<end)
  }

  private static func isHyphenatedSize(after index: String.Index, in text: String) -> Bool {
    if isFollowedByLetterConnector(at: index, in: text) { return true }

    let fractionStart = skipWhitespace(in: text, from: index)
    guard fractionStart > index else { return false }
    let fractionEnd = text[fractionStart...].firstIndex(where: { $0.isWhitespace || "-–—".contains($0) }) ?? text.endIndex
    guard fractionValue(String(text[fractionStart..<fractionEnd])) != nil else { return false }
    return isFollowedByLetterConnector(at: fractionEnd, in: text)
  }

  private static func isFollowedByLetterConnector(at index: String.Index, in text: String) -> Bool {
    guard index < text.endIndex, "-–—".contains(text[index]) else { return false }
    let next = text.index(after: index)
    return next < text.endIndex && text[next].isLetter
  }

  private static func isNumberStart(_ character: Character) -> Bool {
    character.isNumber || character == "." || vulgarFractions[character] != nil
  }

  private static func rangeStart(in text: String, at index: String.Index) -> String.Index? {
    guard index < text.endIndex else { return nil }
    if "-–—".contains(text[index]) {
      return text.index(after: index)
    }
    guard text[index...].hasPrefix("to") else { return nil }
    let afterConnector = text.index(index, offsetBy: 2)
    guard afterConnector == text.endIndex || text[afterConnector].isWhitespace else { return nil }
    return afterConnector
  }

  private static func skipWhitespace(in text: String, from index: String.Index) -> String.Index {
    text[index...].firstIndex(where: { !$0.isWhitespace }) ?? text.endIndex
  }

  private static let vulgarFractions: [Character: Double] = [
    "¼": 1.0 / 4.0,
    "½": 1.0 / 2.0,
    "¾": 3.0 / 4.0,
    "⅓": 1.0 / 3.0,
    "⅔": 2.0 / 3.0,
    "⅛": 1.0 / 8.0,
    "⅜": 3.0 / 8.0,
    "⅝": 5.0 / 8.0,
    "⅞": 7.0 / 8.0,
    "⅕": 1.0 / 5.0,
    "⅖": 2.0 / 5.0,
    "⅗": 3.0 / 5.0,
    "⅘": 4.0 / 5.0,
    "⅙": 1.0 / 6.0,
    "⅚": 5.0 / 6.0,
  ]
}

public enum IngredientParser {
  public static func lines(
    from text: String,
    recipeID: Recipe.ID,
    sectionID: IngredientSection.ID,
    uuid: () -> UUID
  ) -> [IngredientLine] {
    text
      .split(whereSeparator: \.isNewline)
      .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .enumerated()
      .map { index, text in
        let parsed = parse(text)
        return IngredientLine(
          id: uuid(),
          recipeID: recipeID,
          sectionID: sectionID,
          originalText: text,
          quantity: parsed.quantity,
          quantityText: parsed.quantityText,
          unit: parsed.unit,
          item: parsed.item,
          canonicalName: canonicalName(forItem: parsed.item, parsingText: parsed.parsingText),
          preparation: parsed.preparation,
          comment: parsed.comment,
          isOptional: text.localizedCaseInsensitiveContains("optional"),
          doNotShop: Self.doNotShop(parsed.parsingText),
          sortOrder: index,
          confidence: parsed.quantity == nil ? .low : .medium
        )
      }
  }

  public static func parse(
    _ text: String
  ) -> (
    quantity: Double?,
    quantityText: String?,
    unit: String?,
    item: String?,
    preparation: String?,
    comment: String?,
    parsingText: String
  ) {
    let authorNotes = IngredientAuthorNote.segments(in: text)
    let parsingText = IngredientAuthorNote.parsingText(from: authorNotes)
    let comment = IngredientAuthorNote.comment(from: authorNotes)
    let parts = ingredientParts(parsingText)
    let tokens = parts.ingredient.split(separator: " ").map(String.init)
    guard let first = tokens.first else { return (nil, nil, nil, nil, nil, comment, parsingText) }

    let combinedComment = [comment, parts.comment].compactMap { $0 }.joined(separator: "; ")

    if let vague = vagueAmount(in: parts.ingredient) {
      let parsed = parsedQuantity(
        quantity: vague.quantity,
        quantityText: vague.quantityText,
        remainingTokens: vague.remainingTokens,
        preparation: parts.preparation
      )
      return (parsed.quantity, parsed.quantityText, parsed.unit, parsed.item, parsed.preparation, nonEmpty(combinedComment), parsingText)
    }

    if let glued = gluedQuantity(in: parts.ingredient) {
      let parsed = parsedQuantity(
        quantity: glued.quantity,
        quantityText: glued.quantityText,
        remainingTokens: glued.remainingTokens,
        preparation: parts.preparation
      )
      return (parsed.quantity, parsed.quantityText, parsed.unit, parsed.item, parsed.preparation, nonEmpty(combinedComment), parsingText)
    }

    if QuantityParser.leadingQuantity(in: parts.ingredient) != nil,
       QuantityParser.leadingIngredientAmount(in: parts.ingredient) == nil {
      return (nil, nil, nil, nonEmpty(parts.ingredient), parts.preparation, nonEmpty(combinedComment), parsingText)
    }

    if let range = QuantityParser.leadingIngredientRange(in: parts.ingredient),
       let upperBound = range.upperBound {
      let quantityText = String(parts.ingredient[range.range])
      let remainingText = parts.ingredient[range.range.upperBound...]
        .trimmingCharacters(in: .whitespacesAndNewlines)
      let parsed = parsedQuantity(
        quantity: upperBound,
        quantityText: quantityText,
        remainingTokens: remainingText.split(separator: " ").map(String.init),
        preparation: parts.preparation
      )
      return (parsed.quantity, parsed.quantityText, parsed.unit, parsed.item, parsed.preparation, nonEmpty(combinedComment), parsingText)
    }

    if tokens.count >= 2, let whole = Double(first), let fraction = QuantityParser.fractionValue(tokens[1]) {
      let quantityText = "\(first) \(tokens[1])"
      let parsed = parsedQuantity(
        quantity: whole + fraction,
        quantityText: quantityText,
        remainingTokens: Array(tokens.dropFirst(2)),
        preparation: parts.preparation
      )
      return (parsed.quantity, parsed.quantityText, parsed.unit, parsed.item, parsed.preparation, nonEmpty(combinedComment), parsingText)
    }

    if let quantity = QuantityParser.mixedNumberValue(first) {
      let parsed = parsedQuantity(
        quantity: quantity,
        quantityText: first,
        remainingTokens: Array(tokens.dropFirst()),
        preparation: parts.preparation
      )
      return (parsed.quantity, parsed.quantityText, parsed.unit, parsed.item, parsed.preparation, nonEmpty(combinedComment), parsingText)
    }

    if let quantity = QuantityParser.value(from: first) {
      let parsed = parsedQuantity(
        quantity: quantity,
        quantityText: first,
        remainingTokens: Array(tokens.dropFirst()),
        preparation: parts.preparation
      )
      return (parsed.quantity, parsed.quantityText, parsed.unit, parsed.item, parsed.preparation, nonEmpty(combinedComment), parsingText)
    }

    return (nil, nil, nil, nonEmpty(parts.ingredient), parts.preparation, nonEmpty(combinedComment), parsingText)
  }

  private static func parsedQuantity(
    quantity: Double,
    quantityText: String,
    remainingTokens: [String],
    preparation: String?
  ) -> (quantity: Double?, quantityText: String?, unit: String?, item: String?, preparation: String?) {
    // Drop a leading range clause ("40 to 45 g …") before the unit is read, so the shared unit and
    // item survive rather than leaking "to 45 …" into the item.
    let tokens = strippingAlternateMeasurement(remainingTokens, consumingUnit: false)
    guard let firstRemainingToken = tokens.first else {
      return (quantity, quantityText, nil, nil, preparation)
    }

    if isUnit(firstRemainingToken) {
      // With the primary unit consumed, a dual-unit clause ("4 lb / 1.8 kg …") carries its own unit;
      // strip connector + number + unit so the item is the ingredient noun, not "/ 1.8 kg …".
      let itemTokens = strippingSizeAndCountWords(strippingAlternateMeasurement(
        Array(tokens.dropFirst()),
        consumingUnit: true
      ))
      return (
        quantity,
        quantityText,
        firstRemainingToken,
        nonEmpty(itemTokens.joined(separator: " ")),
        preparation
      )
    }

    return (
      quantity,
      quantityText,
      nil,
      nonEmpty(strippingSizeAndCountWords(tokens).joined(separator: " ")),
      preparation
    )
  }

  /// Strip a leading *alternate measurement* clause from ingredient tokens — a connector
  /// (`/`, `to`, `or`, a dash) followed by a number, and (when `consumingUnit`) that number's own
  /// unit. Fixes two known-bad inputs that leak quantity fragments into the parsed item:
  /// dual-unit lines ("4 lb / 1.8 kg beef chuck roast" → "beef chuck roast") and range / metric-first
  /// lines ("28 to 32 g kosher salt" → unit "g", item "kosher salt"). Tightly scoped: it only fires
  /// when the tokens *begin* with a connector, so ordinary lines are untouched.
  private static func strippingAlternateMeasurement(
    _ tokens: [String],
    consumingUnit: Bool
  ) -> [String] {
    guard
      tokens.count >= 2,
      connectors.contains(tokens[0].lowercased()),
      isQuantityToken(tokens[1])
    else { return tokens }

    var dropCount = 2
    if consumingUnit, tokens.count > dropCount, isUnit(tokens[dropCount]) {
      dropCount += 1
    }
    return Array(tokens.dropFirst(dropCount))
  }

  private static func isQuantityToken(_ token: String) -> Bool {
    QuantityParser.value(from: token) != nil
  }

  private static let connectors: Set<String> = ["/", "to", "or", "-", "–", "—"]

  private static func ingredientParts(_ source: String) -> (ingredient: String, preparation: String?, comment: String?) {
    var text = source
    var parentheticalComment: String?
    let amountEnd = QuantityParser.leadingQuantity(in: text)?.range.upperBound
      ?? gluedQuantity(in: text).flatMap { _ in text.firstIndex(where: \.isWhitespace) }
    if let amountEnd,
       let open = text[amountEnd...].firstIndex(of: "("),
       let close = text[ text.index(after: open)...].firstIndex(of: ")"),
       !text[text.index(after: amountEnd)..<open].contains(","),
       !text[text.index(after: amountEnd)..<open].contains(";") {
      parentheticalComment = nonEmpty(String(text[text.index(after: open)..<close]))
      text.removeSubrange(open...close)
    }

    var cut: String.Index?
    var cutCharacter: Character = ","
    if let soaked = text.range(of: " soaked in ", options: .caseInsensitive) {
      cut = soaked.lowerBound
      cutCharacter = " "
    }
    for index in text.indices where text[index] == "," || text[index] == ";" || text[index] == "(" {
      if let cut, cut < index { break }
      if text[index] == ",", commaContinuesDescriptors(before: index, in: text) { continue }
      cut = index
      cutCharacter = text[index]
      break
    }
    guard let cut else { return (text.trimmingCharacters(in: .whitespacesAndNewlines), nil, parentheticalComment) }
    let ingredient = String(text[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
    let tailStart = cutCharacter == " " ? cut : text.index(after: cut)
    let preparation = String(text[tailStart...]).trimmingCharacters(in: CharacterSet(charactersIn: ")(").union(.whitespacesAndNewlines))
    return (ingredient, nonEmpty(preparation), parentheticalComment)
  }

  private static func commaContinuesDescriptors(before comma: String.Index, in text: String) -> Bool {
    let prefix = String(text[..<comma]).split(whereSeparator: \.isWhitespace).map(String.init)
    let leading = QuantityParser.leadingQuantity(in: text)
    var words = prefix
    if let leading {
      words = String(text[leading.range.upperBound..<comma]).split(whereSeparator: \.isWhitespace).map(String.init)
      if let first = words.first, isUnit(first) { words.removeFirst() }
    }
    guard !words.isEmpty else { return false }
    let continuation = Set(["boneless", "peeled", "ripe", "skinless", "seeded", "trimmed", "washed"])
    return words.allSatisfy { descriptorWords.contains($0.lowercased()) || continuation.contains($0.lowercased()) }
  }

  private static let descriptorWords: Set<String> = ["boneless", "chopped", "coarsely", "cracked", "crushed", "diced", "finely", "fresh", "freshly", "grated", "ground", "large", "medium", "minced", "peeled", "ripe", "roughly", "skinless", "small", "sliced", "squeezed", "thinly", "unpeeled", "very"]

  public static func canonicalName(forItem item: String?, parsingText: String) -> String? {
    guard let item else { return CanonicalIngredient.baseName(parsingText) }
    var words = item.split(whereSeparator: \.isWhitespace).map(String.init)
    if let first = words.first, isSizeToken(first) { words.removeFirst() }
    while let first = words.first, sizeContainers.contains(first.lowercased()) { words.removeFirst() }
    while let first = words.first,
          descriptorWords.contains(first.trimmingCharacters(in: .punctuationCharacters).lowercased()) {
      words.removeFirst()
    }
    return CanonicalIngredient.baseName(words.joined(separator: " "))
  }

  private static func gluedQuantity(in text: String) -> (quantity: Double, quantityText: String, remainingTokens: [String])? {
    guard let token = text.split(whereSeparator: \.isWhitespace).first else { return nil }
    let value = String(token)
    let digits = value.prefix { $0.isNumber || $0 == "." || QuantityParser.fractionValue(String($0)) != nil }
    guard !digits.isEmpty, digits.count < value.count,
          let quantity = QuantityParser.value(from: String(digits)) else { return nil }
    let unit = String(value.dropFirst(digits.count))
    guard isUnit(unit) else { return nil }
    let rest = text.split(whereSeparator: \.isWhitespace).dropFirst().map(String.init)
    return (quantity, String(digits), [unit] + rest)
  }

  private static func vagueAmount(in text: String) -> (quantity: Double, quantityText: String, remainingTokens: [String])? {
    let lower = text.lowercased()
    for phrase in ["a big handful of ", "a handful of ", "a pinch of ", "big handful of "] where lower.hasPrefix(phrase) {
      return (1, String(text.prefix(phrase.count).dropLast()), text.dropFirst(phrase.count).split(whereSeparator: \.isWhitespace).map(String.init))
    }
    if lower.hasPrefix("a few drops ") {
      return (1, "a few drops", text.dropFirst("a few drops ".count).split(whereSeparator: \.isWhitespace).map(String.init))
    }
    if lower.hasPrefix("about "), let parsed = QuantityParser.leadingQuantity(in: String(text.dropFirst(6))) {
      let remainder = String(text.dropFirst(6))
      let after = String(remainder[parsed.range.upperBound...]).split(whereSeparator: \.isWhitespace).map(String.init)
      return (parsed.upperBound ?? parsed.value, "About \(remainder[parsed.range])", after)
    }
    if lower.hasPrefix("up to "), let parsed = QuantityParser.leadingQuantity(in: String(text.dropFirst(6))) {
      let remainder = String(text.dropFirst(6))
      let after = String(remainder[parsed.range.upperBound...]).split(whereSeparator: \.isWhitespace).map(String.init)
      return (parsed.upperBound ?? parsed.value, "Up to \(remainder[parsed.range])", after)
    }
    return nil
  }

  private static func strippingSizeAndCountWords(_ tokens: [String]) -> [String] {
    var result = tokens
    while result.count > 1 {
      if result.count > 1, descriptorWords.contains(result[0].lowercased()), countNouns.contains(result[1].lowercased()) {
        result.removeFirst(2)
        continue
      }
      if countNouns.contains(result[0].lowercased()) || sizeContainers.contains(result[0].lowercased()) { result.removeFirst(); continue }
      if isSizeToken(result[0]) { result.removeFirst(); continue }
      if result.count > 1, isSizeToken(result[0]), sizeContainers.contains(result[1].lowercased()) {
        result.removeFirst(2); continue
      }
      break
    }
    return result
  }

  private static func isSizeToken(_ token: String) -> Bool {
    let lower = token.lowercased().trimmingCharacters(in: .punctuationCharacters)
    return lower.range(of: #"^\d+(?:\.\d+)?(?:-?(?:inch|inches|ounce|ounces|oz|pound|pounds|lb|lbs|g|kg))$"#, options: .regularExpression) != nil
  }

  private static let countNouns: Set<String> = ["cloves", "ribs", "stalks", "sprigs", "heads", "ears"]
  private static let sizeContainers: Set<String> = ["bag", "can", "chunk", "piece"]

  private static func isUnit(_ token: String) -> Bool {
    units.contains(normalizedUnit(token))
  }

  private static func normalizedUnit(_ token: String) -> String {
    token
      .trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
      .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
  }

  private static func nonEmpty(_ text: String) -> String? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  private static let units: Set<String> = [
    "bag",
    "bags",
    "bottle",
    "bottles",
    "box",
    "boxes",
    "bunch",
    "bunches",
    "can",
    "cans",
    "clove",
    "cloves",
    "cup",
    "cups",
    "dash",
    "dashes",
    "ear",
    "ears",
    "g",
    "gallon",
    "gallons",
    "gram",
    "grams",
    "head",
    "heads",
    "jar",
    "jars",
    "kg",
    "kilogram",
    "kilograms",
    "l",
    "lb",
    "lbs",
    "liter",
    "liters",
    "milliliter",
    "milliliters",
    "ml",
    "ounce",
    "ounces",
    "oz",
    "package",
    "packages",
    "packet",
    "packets",
    "pinch",
    "pinches",
    "pint",
    "pints",
    "pkg",
    "pound",
    "pounds",
    "quart",
    "quarts",
    "slice",
    "slices",
    "sprig",
    "sprigs",
    "stalk",
    "stalks",
    "stick",
    "sticks",
    "tablespoon",
    "tablespoons",
    "tbsp",
    "teaspoon",
    "teaspoons",
    "tsp",
  ]

  private static func doNotShop(_ text: String) -> Bool {
    let lowercased = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return lowercased == "water"
      || lowercased == "kosher salt"
      || lowercased == "salt"
      || lowercased == "freshly ground black pepper"
      || lowercased == "black pepper"
  }
}
