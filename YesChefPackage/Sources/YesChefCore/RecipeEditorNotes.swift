import Foundation

extension RecipeRepository {
  static func reconcileGeneralNotes(
    _ text: String,
    recipeID: Recipe.ID,
    existing existingNotes: [RecipeNote],
    now: Date,
    uuid: () -> UUID
  ) -> [RecipeNote] {
    var unmatched = existingNotes.sorted { $0.dateCreated < $1.dateCreated }
    let paragraphs = text.noteParagraphs
    var entries: [(String, RecipeNote?)] = []
    var index = 0
    while index < paragraphs.count {
      // A stored note can itself contain blank lines. Prefer the longest matching note.
      let match = unmatched.indices.compactMap { candidate -> (Int, Int)? in
        let parts = unmatched[candidate].text.noteParagraphs
        guard !parts.isEmpty, index + parts.count <= paragraphs.count,
          Array(paragraphs[index..<(index + parts.count)]) == parts
        else { return nil }
        return (candidate, parts.count)
      }.max { $0.1 < $1.1 }
      if let (candidate, count) = match {
        let note = unmatched.remove(at: candidate)
        entries.append((note.text, note))
        index += count
      } else {
        entries.append((paragraphs[index], nil))
        index += 1
      }
    }
    var result: [RecipeNote] = []
    for (index, entry) in entries.enumerated() {
      if let note = entry.1 {
        result.append(note)
        continue
      }
      let previous = result.last?.dateCreated
      let next = entries.dropFirst(index + 1).compactMap { $0.1?.dateCreated }.first
      let created: Date
      switch (previous, next) {
      case let (previous?, next?):
        created = previous.addingTimeInterval(next.timeIntervalSince(previous) / 2)
      case let (nil, next?): created = next.addingTimeInterval(-1)
      case let (previous?, nil): created = max(now, previous.addingTimeInterval(1))
      case (nil, nil): created = now
      }
      result.append(RecipeNote(id: uuid(), recipeID: recipeID, text: entry.0,
        dateCreated: created, dateModified: now))
    }
    return result
  }
}

private extension String {
  var noteParagraphs: [String] {
    components(separatedBy: "\n\n")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }
}
