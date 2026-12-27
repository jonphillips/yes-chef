import Foundation
import SwiftSoup

enum RecipeJSONLDExtractor {
  enum JSONLDExtractionResult {
    case notJSON
    case noRecipeNode
    case incompleteRecipe
    case extracted
  }

  /// Mine a raw schema.org `Recipe` JSON-LD block that did not arrive inside an HTML `<script>` —
  /// the ADR-0042 workbench-draft hand-off return. Reuses the same parse + salvage + node-walk as the
  /// document path, so a curly-quote-mangled paste is normalized identically (see `cleanedJSON`).
  @discardableResult
  static func extract(fromJSONLD raw: String, into builder: inout RecipeParseBuilder) -> JSONLDExtractionResult {
    guard let top = jsonObject(from: raw) else { return .notJSON }
    return minePrimaryCandidate(in: [top], into: &builder)
  }

  static func extract(from document: Document, into builder: inout RecipeParseBuilder) {
    let elements = (try? document.select("script[type=application/ld+json], meta[name]").array()) ?? []
    let documents = elements.compactMap { element -> Any? in
      if ((try? element.attr("name")) ?? "").lowercased() == "application/ld+json" {
        guard let content = try? element.attr("content"), !content.isEmpty else { return nil }
        return jsonObject(from: content)
      }
      return jsonObject(from: element.data())
    }
    _ = minePrimaryCandidate(in: documents, into: &builder)
  }

  /// Parse the raw JSON-LD **first**, so well-formed content keeps its apostrophes and
  /// curly quotes (a title like "Grandma's Soup" must survive intact). Only on a strict
  /// parse failure do we attempt the smart-quote salvage — for pages that misuse curly
  /// quotes as JSON delimiters — accepting that lossy fallback rather than imposing it.
  private static func jsonObject(from raw: String) -> Any? {
    if let data = raw.data(using: .utf8),
      let object = try? JSONSerialization.jsonObject(with: data) {
      return decodingEntities(in: object)
    }
    guard let salvaged = cleanedJSON(raw),
      let object = try? JSONSerialization.jsonObject(with: salvaged) else { return nil }
    return decodingEntities(in: object)
  }

  private static func decodingEntities(in value: Any) -> Any {
    switch value {
    case let string as String:
      // URL query separators can resemble legacy entities without a semicolon.
      // Protect them before decoding explicit entities such as &amp;.
      let lower = string.lowercased()
      let input = if lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("//") {
        string.replacingOccurrences(
          of: #"&(?!#(?:[xX][0-9a-fA-F]+|[0-9]+);|[a-zA-Z][a-zA-Z0-9]+;)"#,
          with: "&amp;", options: .regularExpression
        )
      } else {
        string
      }
      return ((try? Parser.unescapeEntities(input, true)) ?? string)
        .replacingOccurrences(of: "\u{00a0}", with: " ")
    case let array as [Any]:
      return array.map { decodingEntities(in: $0) }
    case let dictionary as [String: Any]:
      return dictionary.mapValues { decodingEntities(in: $0) }
    default:
      return value
    }
  }

  /// Fidelity: lossless-or-loud. A page can contain more than one complete Recipe node, but this
  /// single-recipe builder mines only a deterministic primary and records the ambiguity for review.
  private static func minePrimaryCandidate(in documents: [Any], into builder: inout RecipeParseBuilder) -> JSONLDExtractionResult {
    var foundRecipeNode = false
    let candidates = documents.enumerated().flatMap { documentOrder, document in
      recipeCandidates(in: document, documentOrder: documentOrder, foundRecipeNode: &foundRecipeNode)
    }
    guard foundRecipeNode else { return .noRecipeNode }
    guard let primary = candidates.min(by: primaryCandidatePrecedes) else { return .incompleteRecipe }
    if candidates.count > 1 { builder.markMultipleRecipeCandidates() }
    mineIfComplete(primary.node, into: &builder)
    return .extracted
  }

  /// A primary is a root Recipe, an `@graph` member, or a `mainEntity` before a Recipe nested in
  /// another field. Ties use document then `@graph` traversal order, never dictionary iteration.
  private static func primaryCandidatePrecedes(_ lhs: RecipeCandidate, _ rhs: RecipeCandidate) -> Bool {
    if lhs.isPreferredLocation != rhs.isPreferredLocation {
      return lhs.isPreferredLocation
    }
    if lhs.documentOrder != rhs.documentOrder { return lhs.documentOrder < rhs.documentOrder }
    return lhs.nodeOrder < rhs.nodeOrder
  }

  private static func recipeCandidates(in value: Any, documentOrder: Int, foundRecipeNode: inout Bool) -> [RecipeCandidate] {
    var candidates: [RecipeCandidate] = []
    var nodeOrder = 0
    collectRecipeCandidates(
      in: value,
      documentOrder: documentOrder,
      location: .topLevel,
      nodeOrder: &nodeOrder,
      foundRecipeNode: &foundRecipeNode,
      into: &candidates
    )
    return candidates
  }

  private static func collectRecipeCandidates(
    in value: Any,
    documentOrder: Int,
    location: RecipeCandidateLocation,
    nodeOrder: inout Int,
    foundRecipeNode: inout Bool,
    into candidates: inout [RecipeCandidate]
  ) {
    switch value {
    case let dict as [String: Any]:
      if isRecipeNode(dict) {
        foundRecipeNode = true
        if isMateriallyComplete(dict) {
          candidates.append(
            RecipeCandidate(
              node: dict,
              isPreferredLocation: location.isPreferred,
              documentOrder: documentOrder,
              nodeOrder: nodeOrder
            )
          )
          nodeOrder += 1
        }
      }
      for key in dict.keys.sorted() {
        guard let child = dict[key] else { continue }
        let childLocation: RecipeCandidateLocation
        switch key {
        case "@graph": childLocation = .topLevel
        case "mainEntity": childLocation = .mainEntity
        default: childLocation = .nested
        }
        collectRecipeCandidates(
          in: child,
          documentOrder: documentOrder,
          location: childLocation,
          nodeOrder: &nodeOrder,
          foundRecipeNode: &foundRecipeNode,
          into: &candidates
        )
      }
    case let array as [Any]:
      for child in array {
        collectRecipeCandidates(
          in: child,
          documentOrder: documentOrder,
          location: location,
          nodeOrder: &nodeOrder,
          foundRecipeNode: &foundRecipeNode,
          into: &candidates
        )
      }
    default:
      return
    }
  }

  private static func isRecipeNode(_ dict: [String: Any]) -> Bool {
    typeStrings(dict["@type"]).contains { RecipeSchemaOrg.recipeTypes.contains($0) }
  }

  private static func isMateriallyComplete(_ node: [String: Any]) -> Bool {
    let hasIngredients = !flatStrings(node["recipeIngredient"]).isEmpty
      || !ingredientSections(node["yesChef:ingredientSections"]).isEmpty
    return hasIngredients && !instructionSteps(node["recipeInstructions"]).isEmpty
  }

  private static func mineIfComplete(_ node: [String: Any], into builder: inout RecipeParseBuilder) {
    if isTruncated(node) {
      builder.markTruncatedStructuredData()
      return
    }

    for type in typeStrings(node["@type"]) { builder.addSchemaType(type) }
    for (property, attribute) in RecipeSchemaOrg.scalarProperties {
      if property == "author" || property == "publisher" {
        builder.votes.add(attribute, namedEntityList(node[property]), priority: RecipeAttributeVotes.jsonLDPriority)
      } else if property == "aggregateRating" {
        builder.votes.add(attribute, ratingString(node[property]), priority: RecipeAttributeVotes.jsonLDPriority)
      } else {
        builder.votes.add(attribute, firstString(node[property]), priority: RecipeAttributeVotes.jsonLDPriority)
      }
    }
    for category in flatStrings(node["recipeCategory"]) { builder.addCategory(category) }
    for cuisine in flatStrings(node["recipeCuisine"]) { builder.addCuisine(cuisine) }
    if let labelValues = node["yesChef:labels"] as? [[String: Any]] {
      builder.setChatLabels(labelValues.compactMap { value in
        if let facet = value["facet"] as? String {
          if let path = value["path"] as? [String] { return .facet(name: facet, path: path) }
          if let path = value["path"] as? String { return .facet(name: facet, path: [path]) }
          return .facet(name: facet, path: [])
        }
        if let label = value["label"] as? String { return .loose(label) }
        return nil
      })
    }
    for keyword in flatStrings(node["keywords"]) { builder.addTag(keyword) }
    for image in imageStrings(node["image"]) { builder.addImage(image) }
    // v2's namespaced sections are authoritative. Also recover the early dogfood shape that put
    // HowToSection objects in `recipeIngredient`: it is not schema.org-correct, but losing every
    // ingredient line is worse than accepting that recoverable malformed return.
    let groupedIngredients = ingredientSections(node["yesChef:ingredientSections"])
    let legacyGroupedIngredients = ingredientSections(node["recipeIngredient"])
    if groupedIngredients.isEmpty {
      if legacyGroupedIngredients.isEmpty {
        for ingredient in flatStrings(node["recipeIngredient"]) { builder.addIngredient(ingredient) }
      } else {
        for section in legacyGroupedIngredients {
          builder.addIngredientSection(name: section.name, lines: section.lines)
        }
      }
    } else {
      for section in groupedIngredients {
        builder.addIngredientSection(name: section.name, lines: section.lines)
      }
    }
    mineInstructions(node["recipeInstructions"], into: &builder)
  }

  private static func isTruncated(_ node: [String: Any]) -> Bool {
    let recipeText = flatStrings(node["recipeIngredient"]) + instructionStrings(node["recipeInstructions"])
    return recipeText.contains(where: isTruncationSentinel)
  }

  private static func mineInstructions(_ value: Any?, into builder: inout RecipeParseBuilder) {
    switch value {
    case let string as String:
      builder.addInstruction(string)
    case let array as [Any]:
      for item in array { mineInstructions(item, into: &builder) }
    case let dict as [String: Any]:
      let types = typeStrings(dict["@type"])
      if types.contains("HowToSection") {
        mineInstructionSection(dict, parentName: nil, into: &builder)
      } else if let text = firstString(dict["text"] ?? dict["name"]) {
        builder.addInstruction(text)
      }
    default:
      return
    }
  }

  private static func mineInstructionSection(
    _ section: [String: Any],
    parentName: String?,
    into builder: inout RecipeParseBuilder
  ) {
    let name = composedSectionName(parent: parentName, child: firstString(section["name"]))
    let items = section["itemListElement"] ?? section["steps"]
    var directSteps: [String] = []
    var nestedSections: [[String: Any]] = []
    collectInstructionItems(items, directSteps: &directSteps, nestedSections: &nestedSections)
    builder.addInstructionSection(name: name, steps: directSteps)

    for nestedSection in nestedSections {
      builder.markNestedInstructionSectionsFlattened()
      mineInstructionSection(nestedSection, parentName: name, into: &builder)
    }
  }

  private static func collectInstructionItems(
    _ value: Any?,
    directSteps: inout [String],
    nestedSections: inout [[String: Any]]
  ) {
    switch value {
    case let string as String:
      directSteps.append(string)
    case let array as [Any]:
      for item in array {
        collectInstructionItems(item, directSteps: &directSteps, nestedSections: &nestedSections)
      }
    case let dict as [String: Any]:
      if typeStrings(dict["@type"]).contains("HowToSection") {
        nestedSections.append(dict)
      } else if let text = firstString(dict["text"] ?? dict["name"]) {
        directSteps.append(text)
      } else {
        collectInstructionItems(dict["itemListElement"] ?? dict["steps"], directSteps: &directSteps, nestedSections: &nestedSections)
      }
    default:
      return
    }
  }

  private static func instructionSteps(_ value: Any?) -> [String] {
    var steps: [String] = []
    var nestedSections: [[String: Any]] = []
    collectInstructionItems(value, directSteps: &steps, nestedSections: &nestedSections)
    for section in nestedSections {
      steps.append(contentsOf: instructionSteps(section["itemListElement"] ?? section["steps"]))
    }
    return steps
  }

  private static func composedSectionName(parent: String?, child: String?) -> String? {
    let parent = parent?.trimmingCharacters(in: .whitespacesAndNewlines)
    let child = child?.trimmingCharacters(in: .whitespacesAndNewlines)
    return switch (parent?.isEmpty == false ? parent : nil, child?.isEmpty == false ? child : nil) {
    case let (parent?, child?): "\(parent) — \(child)"
    case let (parent?, nil): parent
    case let (nil, child?): child
    case (nil, nil): nil
    }
  }

  /// `recipeIngredient` has no schema.org equivalent of `HowToSection`: its values are ingredient
  /// entries, not named groups. The narrow v2 extension preserves Yes Chef's canonical grouping while
  /// the parallel standard `recipeIngredient` remains an interoperable flat fallback.
  private static func ingredientSections(_ value: Any?) -> [(name: String?, lines: [String])] {
    switch value {
    case let array as [Any]:
      return array.flatMap { ingredientSections($0) }
    case let dict as [String: Any]:
      let lines = flatStrings(dict["recipeIngredient"] ?? dict["itemListElement"])
      guard !lines.isEmpty else { return [] }
      return [(firstString(dict["name"]), lines)]
    default:
      return []
    }
  }

  private static func instructionStrings(_ value: Any?) -> [String] {
    switch value {
    case let string as String:
      return [string]
    case let array as [Any]:
      return array.flatMap(instructionStrings)
    case let dict as [String: Any]:
      return flatStrings(dict["text"] ?? dict["name"] ?? dict["itemListElement"])
    default:
      return []
    }
  }

  private static func typeStrings(_ value: Any?) -> [String] {
    flatStrings(value).map { $0.split(whereSeparator: { $0 == "/" || $0 == "#" }).last.map(String.init) ?? $0 }
  }

  private static func flatStrings(_ value: Any?) -> [String] {
    switch value {
    case let string as String:
      return [string]
    case let number as NSNumber:
      return [number.stringValue]
    case let array as [Any]:
      return array.flatMap { flatStrings($0) }
    case let dict as [String: Any]:
      if let resolved = firstString(dict["url"] ?? dict["@id"] ?? dict["name"]) {
        return [resolved]
      }
      return []
    default:
      return []
    }
  }

  private static func firstString(_ value: Any?) -> String? {
    flatStrings(value).first
  }

  private static func namedEntityList(_ value: Any?) -> String? {
    var names: [String] = []
    collectNamedEntities(value, into: &names)
    var seen: Set<String> = []
    let distinct = names.filter { seen.insert($0).inserted }
    return switch distinct.count {
    case 0: nil
    case 1: distinct[0]
    case 2: "\(distinct[0]) and \(distinct[1])"
    default:
      "\(distinct.dropLast().joined(separator: ", ")), and \(distinct[distinct.count - 1])"
    }
  }

  private static func collectNamedEntities(_ value: Any?, into names: inout [String]) {
    switch value {
    case let string as String:
      if !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { names.append(string) }
    case let array as [Any]:
      for item in array { collectNamedEntities(item, into: &names) }
    case let dict as [String: Any]:
      collectNamedEntities(dict["name"], into: &names)
    default:
      return
    }
  }

  private static func imageStrings(_ value: Any?) -> [String] {
    switch value {
    case let string as String:
      return [string]
    case let array as [Any]:
      return array.flatMap { imageStrings($0) }
    case let dict as [String: Any]:
      return flatStrings(dict["url"] ?? dict["contentUrl"] ?? dict["@id"])
    default:
      return []
    }
  }

  private static func ratingString(_ value: Any?) -> String? {
    switch value {
    case let dict as [String: Any]:
      return firstString(dict["ratingValue"])
    default:
      return firstString(value)
    }
  }

  private static func isTruncationSentinel(_ text: String) -> Bool {
    let normalized = text
      .replacingOccurrences(of: "\u{2026}", with: "...")
      .components(separatedBy: .whitespacesAndNewlines)
      .filter { !$0.isEmpty }
      .joined(separator: " ")
      .lowercased()
    return normalized.contains("sign up for full access")
      || normalized.hasPrefix("... and more")
  }

  private struct RecipeCandidate {
    let node: [String: Any]
    let isPreferredLocation: Bool
    let documentOrder: Int
    let nodeOrder: Int
  }

  private enum RecipeCandidateLocation {
    case topLevel
    case mainEntity
    case nested

    var isPreferred: Bool {
      switch self {
      case .topLevel, .mainEntity: true
      case .nested: false
      }
    }
  }

  /// Salvage JSON whose delimiters were replaced with typographic quotes — the signature of a
  /// copy/paste autoformatter (ADR-0042 Amd 2, the workbench-draft hand-run). We **replace** curly
  /// doubles with straight `"` (not delete them: deleting leaves keys/values unquoted, which never
  /// parses) and curly singles with a straight apostrophe, so `"Cook's Illustrated"` survives intact
  /// rather than becoming `"Cooks Illustrated"`. Only reached after a strict parse fails, so
  /// well-formed content keeps its real apostrophes and curly quotes untouched.
  private static func cleanedJSON(_ raw: String) -> Data? {
    strippingCodeFence(raw)
      .replacingOccurrences(of: "\u{201C}", with: "\"")
      .replacingOccurrences(of: "\u{201D}", with: "\"")
      .replacingOccurrences(of: "\u{2018}", with: "'")
      .replacingOccurrences(of: "\u{2019}", with: "'")
      .data(using: .utf8)
  }

  /// A model frequently wraps a JSON-LD block in a Markdown code fence (```` ```json … ``` ````) — the
  /// dominant shape of a ChatGPT clipboard reply. The fence is not valid JSON, so a fenced block would
  /// otherwise miss the free deterministic tier and fall through to the LLM. Unwrap a *leading* fence
  /// line and a trailing fence; this only removes a fence, it is not a general JSON slicer, so prose
  /// wrapped around an unfenced object is left for the caller's higher tier.
  private static func strippingCodeFence(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.hasPrefix("```"), let firstNewline = trimmed.firstIndex(of: "\n") else { return raw }
    var body = String(trimmed[trimmed.index(after: firstNewline)...])
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if body.hasSuffix("```") {
      body = String(body.dropLast(3))
    }
    return body.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
