import Foundation

public extension RecipeEditorDraft {
  /// Apply the editor's changes to the latest persisted draft.
  static func merging(_ draft: Self, opened: Self, current: Self) -> Self {
    var result = current
    func field<Value: Equatable>(_ key: WritableKeyPath<Self, Value>) {
      if draft[keyPath: key] != opened[keyPath: key] {
        result[keyPath: key] = draft[keyPath: key]
      }
    }
    field(\.id)
    field(\.title)
    field(\.subtitle)
    field(\.summary)
    field(\.servingsText)
    field(\.yieldText)
    field(\.prepTimeMinutes)
    field(\.cookTimeMinutes)
    field(\.makeAhead)
    field(\.chefItUp)
    field(\.editsMakeAheadAndChefItUp)
    field(\.cuisine)
    field(\.course)
    field(\.libraryPlacement)
    field(\.favorite)
    field(\.originalSnapshot)
    field(\.dateCreated)
    let sourceKeys: [WritableKeyPath<Self, String>] = [
      \.sourceName, \.sourceURL, \.sourceAuthor, \.sourcePublicationName,
      \.sourceBookTitle, \.sourcePageNumber, \.sourceNotes,
    ]
    if sourceKeys.contains(where: { draft[keyPath: $0] != opened[keyPath: $0] }) {
      for key in sourceKeys { result[keyPath: key] = draft[keyPath: key] }
    }
    if let before = opened.selectedCategoryIDs, let edited = draft.selectedCategoryIDs,
      let latest = current.selectedCategoryIDs
    {
      result.selectedCategoryIDs = latest.subtracting(before.subtracting(edited)).union(edited.subtracting(before))
    } else if draft.selectedCategoryIDs != opened.selectedCategoryIDs {
      result.selectedCategoryIDs = draft.selectedCategoryIDs
    }
    field(\.categoryNames)
    field(\.tagNames)
    result.pendingPhotos = draft.pendingPhotos
    result.removesHeroPhoto = draft.removesHeroPhoto
    result.noteText = mergeText(draft.noteText, opened.noteText, current.noteText, separator: "\n\n")
    result.ingredientSections = mergeIngredients(
      draft.ingredientSections, opened.ingredientSections, current.ingredientSections
    )
    result.instructionSections = mergeInstructions(
      draft.instructionSections, opened.instructionSections, current.instructionSections
    )
    return result
  }
}

private struct Occurrence: Hashable {
  var text: String
  var number: Int
}

private func occurrences(_ text: String, separator: String) -> [Occurrence] {
  var counts: [String: Int] = [:]
  return text.components(separatedBy: separator).compactMap { raw in
    let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !line.isEmpty else { return nil }
    let number = counts[line, default: 0]
    counts[line] = number + 1
    return Occurrence(text: line, number: number)
  }
}

/// Keep the editor's order, and place concurrent additions after their preceding surviving anchor.
private func mergeOrder<Key: Hashable>(
  _ edited: [Key], _ opened: [Key], _ current: [Key], retaining: Set<Key> = []
) -> [Key] {
  if edited == opened && retaining.isEmpty { return current }
  if current == opened && retaining.isEmpty { return edited }
  let before = Set(opened)
  let latest = Set(current)
  var result = edited.filter { !before.contains($0) || latest.contains($0) || retaining.contains($0) }
  let editedSet = Set(edited)
  var anchor: Key?
  for key in current {
    if result.contains(key) {
      anchor = key
    } else if (!before.contains(key) || retaining.contains(key)) && !editedSet.contains(key) {
      if let anchor, let index = result.firstIndex(of: anchor) {
        result.insert(key, at: index + 1)
      } else {
        result.insert(key, at: 0)
      }
      anchor = key
    }
  }
  return result
}

func mergeText(_ edited: String, _ opened: String, _ current: String, separator: String) -> String {
  if edited == opened { return current }
  if current == opened { return edited }
  return mergeTextLines(
    occurrences(edited, separator: separator).map(\.text),
    occurrences(opened, separator: separator).map(\.text),
    occurrences(current, separator: separator).map(\.text),
    separator: separator
  )
}

func mergeTextLines(_ edited: [String], _ opened: [String], _ current: [String], separator: String = "\n") -> String {
  mergeTextList(edited, opened, current).joined(separator: separator)
}

func mergeTextList(_ edited: [String], _ opened: [String], _ current: [String]) -> [String] {
  if edited == opened { return current }
  if current == opened { return edited }
  let before = opened
  let local = alignedText(edited, with: before)
  let latest = alignedText(current, with: before)
  let original = before.indices.map { TextKey.original($0) }
  return mergeOrder(local, original, latest).map { key in
    switch key {
    case let .original(index): before[index]
    case let .added(occurrence): occurrence.text
    }
  }
}

private enum TextKey: Hashable {
  case original(Int)
  case added(Occurrence)
}

/// Match lines to their positions in the opened copy: unchanged runs first, so repeated text lines up,
/// then lines that moved. What's left was typed.
private func alignedText(_ lines: [String], with before: [String]) -> [TextKey] {
  var lengths = Array(repeating: Array(repeating: 0, count: lines.count + 1), count: before.count + 1)
  for i in before.indices.reversed() {
    for j in lines.indices.reversed() {
      lengths[i][j] = before[i] == lines[j]
        ? 1 + lengths[i + 1][j + 1] : max(lengths[i + 1][j], lengths[i][j + 1])
    }
  }
  var matches: [Int: Int] = [:]
  var i = 0, j = 0
  while i < before.count && j < lines.count {
    if before[i] == lines[j] {
      matches[j] = i
      i += 1
      j += 1
    } else if lengths[i + 1][j] >= lengths[i][j + 1] {
      i += 1
    } else {
      j += 1
    }
  }
  var unmatched = before.indices.filter { !matches.values.contains($0) }
  var counts: [String: Int] = [:]
  return lines.enumerated().map { index, text in
    if let match = matches[index] { return .original(match) }
    if let moved = unmatched.firstIndex(where: { before[$0] == text }) {
      return .original(unmatched.remove(at: moved))
    }
    let number = counts[text, default: 0]
    counts[text] = number + 1
    return .added(Occurrence(text: text, number: number))
  }
}

private func mergeInstructions(
  _ edited: [RecipeEditorInstructionSectionDraft],
  _ opened: [RecipeEditorInstructionSectionDraft],
  _ current: [RecipeEditorInstructionSectionDraft]
) -> [RecipeEditorInstructionSectionDraft] {
  if edited == opened { return current }
  if current == opened { return edited }
  let before = Dictionary(uniqueKeysWithValues: opened.map { ($0.id, $0) })
  // A recipe with no sections opens on a blank card, under a new ID each time it's read.
  let current = current.filter { before[$0.id] != nil || !$0.name.isEmpty || !$0.text.isEmpty }
  let latest = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
  let local = Dictionary(uniqueKeysWithValues: edited.map { ($0.id, $0) })
  let retaining = Set((current + edited).compactMap { section -> UUID? in
    guard let old = before[section.id], local[section.id] == nil || latest[section.id] == nil,
      !Set(occurrences(section.text, separator: "\n")).subtracting(
        occurrences(old.text, separator: "\n")
      ).isEmpty
    else { return nil }
    return section.id
  })
  return mergeOrder(edited.map(\.id), opened.map(\.id), current.map(\.id), retaining: retaining).compactMap { id in
    guard let old = before[id] else { return local[id] ?? latest[id] }
    let edit = local[id]
    let now = latest[id]
    guard var section = edit ?? now else { return nil }
    if edit?.name == old.name, let now { section.name = now.name }
    section.text = mergeText(edit?.text ?? "", old.text, now?.text ?? "", separator: "\n")
    return section
  }
}

private enum IngredientKey: Hashable {
  case id(UUID)
  case text(Occurrence)
}

private func ingredientKeys(
  _ section: RecipeEditorIngredientSectionDraft
) -> [(IngredientKey, RecipeIngredientLineDraft?)] {
  var available = section.lineDrafts.sorted { $0.sortOrder < $1.sortOrder }
  return occurrences(section.text, separator: "\n").map { occurrence in
    guard let index = available.firstIndex(where: { $0.originalText == occurrence.text }) else {
      return (.text(occurrence), nil)
    }
    let line = available.remove(at: index)
    return (.id(line.id), line)
  }
}

private func mergeIngredients(
  _ edited: [RecipeEditorIngredientSectionDraft],
  _ opened: [RecipeEditorIngredientSectionDraft],
  _ current: [RecipeEditorIngredientSectionDraft]
) -> [RecipeEditorIngredientSectionDraft] {
  if edited == opened { return current }
  if current == opened { return edited }
  let before = Dictionary(uniqueKeysWithValues: opened.map { ($0.id, $0) })
  // A recipe with no sections opens on a blank card, under a new ID each time it's read.
  let current = current.filter { before[$0.id] != nil || !$0.name.isEmpty || !$0.text.isEmpty }
  let latest = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
  let local = Dictionary(uniqueKeysWithValues: edited.map { ($0.id, $0) })
  let retaining = Set((current + edited).compactMap { section -> UUID? in
    guard let old = before[section.id],
      local[section.id] == nil || latest[section.id] == nil,
      section.name != old.name
        || !Set(ingredientKeys(section).map(\.0)).isSubset(of: ingredientKeys(old).map(\.0))
    else { return nil }
    return section.id
  })
  func locations(_ sections: [RecipeEditorIngredientSectionDraft]) -> [UUID: UUID] {
    var result: [UUID: UUID] = [:]
    for section in sections {
      for (key, _) in ingredientKeys(section) {
        if case let .id(id) = key { result[id] = section.id }
      }
    }
    return result
  }
  let originalLocations = locations(opened)
  let editedLocations = locations(edited)
  let currentLocations = locations(current)
  // Across every section, so a line you moved still takes the row's text.
  let values = Dictionary(
    (current + edited + opened).flatMap(ingredientKeys).compactMap { key, line in line.map { (key, $0) } },
    uniquingKeysWith: { first, _ in first }
  )
  let order = mergeOrder(edited.map(\.id), opened.map(\.id), current.map(\.id), retaining: retaining)
  return order.compactMap { id in
    let old = before[id] ?? RecipeEditorIngredientSectionDraft(id: id)
    let edit = local[id]
    let now = latest[id]
    guard var section = edit ?? now else { return nil }
    if edit?.name == old.name, let now { section.name = now.name }
    let oldLines = ingredientKeys(old)
    let editedLines = edit.map(ingredientKeys) ?? []
    let currentLines = now.map(ingredientKeys) ?? []
    let keys = mergeOrder(editedLines.map(\.0), oldLines.map(\.0), currentLines.map(\.0))
    let kept = keys.filter { key in
      guard case let .id(lineID) = key else { return true }
      let original = originalLocations[lineID]
      let local = editedLocations[lineID]
      let latest = currentLocations[lineID]
      let destination = if let local, local != original { local } else { latest }
      return destination == id
    }
    section.text = kept.compactMap { key -> String? in
      switch key {
      case .id: return values[key]?.originalText
      case let .text(occurrence): return occurrence.text
      }
    }.joined(separator: "\n")
    section.lineDrafts = kept.compactMap { values[$0] }.enumerated().map { index, line in
      var line = line
      line.sortOrder = index
      return line
    }
    return section
  }
}
