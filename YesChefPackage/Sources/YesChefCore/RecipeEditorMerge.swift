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

private func mergeText(_ edited: String, _ opened: String, _ current: String, separator: String) -> String {
  if edited == opened { return current }
  if current == opened { return edited }
  return mergeOrder(
    occurrences(edited, separator: separator), occurrences(opened, separator: separator),
    occurrences(current, separator: separator)
  ).map(\.text).joined(separator: separator)
}

private func mergeInstructions(
  _ edited: [RecipeEditorInstructionSectionDraft],
  _ opened: [RecipeEditorInstructionSectionDraft],
  _ current: [RecipeEditorInstructionSectionDraft]
) -> [RecipeEditorInstructionSectionDraft] {
  if edited == opened { return current }
  if current == opened { return edited }
  let before = Dictionary(uniqueKeysWithValues: opened.map { ($0.id, $0) })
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
  let latest = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
  let local = Dictionary(uniqueKeysWithValues: edited.map { ($0.id, $0) })
  let oldKeys = Set(opened.flatMap { ingredientKeys($0).map(\.0) })
  let retaining = Set((current + edited).compactMap { section -> UUID? in
    guard before[section.id] != nil,
      (local[section.id] == nil || latest[section.id] == nil),
      ingredientKeys(section).contains(where: { !oldKeys.contains($0.0) })
    else { return nil }
    return section.id
  })
  let order = mergeOrder(edited.map(\.id), opened.map(\.id), current.map(\.id), retaining: retaining)
  return order.compactMap { id in
    guard let old = before[id] else { return local[id] ?? latest[id] }
    let edit = local[id]
    let now = latest[id]
    guard var section = edit ?? now else { return nil }
    if edit?.name == old.name, let now { section.name = now.name }
    let oldLines = ingredientKeys(old)
    let editedLines = edit.map(ingredientKeys) ?? []
    let currentLines = now.map(ingredientKeys) ?? []
    let keys = mergeOrder(editedLines.map(\.0), oldLines.map(\.0), currentLines.map(\.0))
    let values = Dictionary((currentLines + editedLines + oldLines).compactMap { key, line in
      line.map { (key, $0) }
    },
      uniquingKeysWith: { first, _ in first })
    let otherSections = Set(edited.filter { $0.id != id }.flatMap { ingredientKeys($0).map(\.0) })
    let kept = keys.filter { !otherSections.contains($0) }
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
