import Dependencies
import Foundation
import SQLiteData
import Testing
@testable import YesChefCore

extension RecipeCoreTests {
@Suite
struct RecipeEditorMergeTests {
  @Test func mergingCoversEveryDraftProperty() {
    let blank = RecipeEditorDraft()
    let full = RecipeEditorDraft(
      id: UUID(), title: "Title", subtitle: "Subtitle", summary: "Summary",
      sourceName: "Name", sourceURL: "URL", sourceAuthor: "Author",
      sourcePublicationName: "Publication", sourceBookTitle: "Book",
      sourcePageNumber: "Page", sourceNotes: "Source notes", servingsText: "4",
      yieldText: "One pot", prepTimeMinutes: 5, cookTimeMinutes: 10,
      makeAhead: "Ahead", chefItUp: "Finish", cuisine: "Thai", course: "Main",
      libraryPlacement: .reference, favorite: true, ingredientSectionName: "Sauce",
      ingredientText: "Salt", ingredientLineDrafts: [.init(id: UUID(), originalText: "Salt", sortOrder: 0)],
      instructionText: "Stir", noteText: "Note", tagNames: "Tag", categoryNames: "Category",
      selectedCategoryIDs: [UUID()], originalSnapshot: Data([1]), dateCreated: Date(timeIntervalSince1970: 1),
      pendingPhotos: [.init(id: UUID(), processedPhoto: .init(displayData: Data([1]), mediaType: "image/png", checksum: "a"))],
      removesHeroPhoto: true
    )
    let blankProperties = Dictionary(uniqueKeysWithValues: Mirror(reflecting: blank).children.compactMap { property in
      property.label.map { ($0, String(reflecting: property.value)) }
    })
    let fullProperties = Mirror(reflecting: full).children
    for property in fullProperties {
      if let label = property.label {
        #expect(blankProperties[label] != String(reflecting: property.value), "Fixture must differ for \(label)")
      }
    }
    #expect(RecipeEditorDraft.merging(full, opened: blank, current: blank) == full)
    var expected = full
    expected.pendingPhotos = []
    expected.removesHeroPhoto = false
    #expect(RecipeEditorDraft.merging(blank, opened: blank, current: full) == expected)
  }
  @Test func mergingFieldsAndLabels() {
    let a = UUID(), b = UUID(), c = UUID()
    var opened = RecipeEditorDraft(title: "Soup", sourceName: "Book", selectedCategoryIDs: [a, b])
    opened.sourceURL = "old"
    var edited = opened
    edited.title = "Stew"
    edited.sourceName = "New book"
    edited.selectedCategoryIDs = [a]
    var current = opened
    current.favorite = true
    current.sourceURL = "new"
    current.selectedCategoryIDs = [a, b, c]
    let merged = RecipeEditorDraft.merging(edited, opened: opened, current: current)
    #expect(merged.title == "Stew")
    #expect(merged.favorite)
    #expect(merged.sourceName == "New book")
    #expect(merged.sourceURL == "old")
    #expect(merged.selectedCategoryIDs == [a, c])
  }

  @Test func mergingTextKeepsBothChangesAndDistinguishesRepeats() {
    let section = UUID()
    var opened = RecipeEditorDraft(noteText: "A\n\nA\n\nB")
    opened.instructionSections = [.init(id: section, text: "Stir\n\nStir\n\nBake")]
    var edited = opened
    edited.noteText = "A\n\nA\n\nLocal"
    edited.instructionSections[0].text = "Stir\n\nStir\n\nLocal step"
    var current = opened
    current.noteText = "A\n\nA\n\nRemote"
    current.instructionSections[0].text = "Stir\n\nStir\n\nRemote step"
    let merged = RecipeEditorDraft.merging(edited, opened: opened, current: current)
    #expect(merged.noteText.components(separatedBy: "\n\n") == ["A", "A", "Remote", "Local"])
    #expect(merged.instructionSections[0].text.components(separatedBy: "\n").filter { !$0.isEmpty }
      == ["Stir", "Stir", "Remote step", "Local step"])
  }

  @Test func mergingIngredientsKeepsConcurrentAddsAndMoves() {
    let a = UUID(), b = UUID(), line = UUID(), other = UUID()
    let first = RecipeIngredientLineDraft(id: line, originalText: "Salt", sortOrder: 0)
    let added = RecipeIngredientLineDraft(id: other, originalText: "Pepper", sortOrder: 1)
    var opened = RecipeEditorDraft()
    opened.ingredientSections = [
      .init(id: a, name: "Sauce", text: "Salt", lineDrafts: [first]),
      .init(id: b, name: "Soup"),
    ]
    var edited = opened
    edited.ingredientSections[0].text = ""
    edited.ingredientSections[0].lineDrafts = []
    edited.ingredientSections[1].text = "Salt"
    edited.ingredientSections[1].lineDrafts = [first]
    var current = opened
    current.ingredientSections[0].text = "Salt\nPepper"
    current.ingredientSections[0].lineDrafts.append(added)
    let merged = RecipeEditorDraft.merging(edited, opened: opened, current: current)
    #expect(merged.ingredientSections[0].text == "Pepper")
    #expect(merged.ingredientSections[1].text == "Salt")
    #expect(merged.ingredientSections.flatMap(\.lineDrafts).filter { $0.id == line }.count == 1)
  }

  @Test func mergingRemovedSectionsKeepsOnlyNewContent() {
    let id = UUID(), a = UUID(), b = UUID()
    let oldLine = RecipeIngredientLineDraft(id: a, originalText: "Salt", sortOrder: 0)
    let newLine = RecipeIngredientLineDraft(id: b, originalText: "Pepper", sortOrder: 1)
    var opened = RecipeEditorDraft()
    opened.ingredientSections = [.init(id: id, name: "Sauce", text: "Salt", lineDrafts: [oldLine])]
    var removed = opened
    removed.ingredientSections = []
    var added = opened
    added.ingredientSections[0].text = "Salt\nPepper"
    added.ingredientSections[0].lineDrafts.append(newLine)
    for (edited, current) in [(removed, added), (added, removed)] {
      let merged = RecipeEditorDraft.merging(edited, opened: opened, current: current)
      #expect(merged.ingredientSections.count == 1)
      #expect(merged.ingredientSections.first?.text == "Pepper")
    }
  }

  @Test func savingAnOpenEditorPreservesChangesAndDoesNotRewriteChildren() throws {
    @Dependency(\.defaultDatabase) var database
    let now = Date(timeIntervalSince1970: 100)
    try database.write { db in
      let id = try RecipeRepository.save(
        draft: .init(title: "Soup", ingredientText: "Salt", instructionText: "Stir", noteText: "First"),
        in: db, now: now, uuid: { UUID() }
      )
      let detail = try #require(try RecipeRepository.fetchDetail(recipeID: id, in: db))
      let opened = RecipeEditorDraft(detail: detail)
      var remote = opened
      remote.favorite = true
      remote.ingredientSections[0].text += "\nPepper"
      _ = try RecipeRepository.save(draft: remote, opened: opened, in: db, now: now, uuid: { UUID() })
      try db.execute(sql: "CREATE TEMP TABLE childWrites (n INTEGER)")
      for table in ["ingredientSections", "ingredientLines", "instructionSections", "instructionSteps", "recipeNotes"] {
        try db.execute(sql: "CREATE TEMP TRIGGER track_\(table) AFTER UPDATE ON \(table) BEGIN INSERT INTO childWrites VALUES (1); END")
      }
      var edited = opened
      edited.title = "Stew"
      _ = try RecipeRepository.save(draft: edited, opened: opened, in: db, now: now.addingTimeInterval(60), uuid: { UUID() })
      let result = try #require(try RecipeRepository.fetchDetail(recipeID: id, in: db))
      #expect(result.recipe.title == "Stew")
      #expect(result.recipe.favorite)
      #expect(Set(result.ingredientLines.map(\.originalText)) == ["Salt", "Pepper"])
      #expect(result.ingredientLines.contains { $0.id == detail.ingredientLines[0].id })
      #expect(result.notes == detail.notes)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM childWrites") == 0)
    }
  }

  @Test func repairUsesOnlyMatchingEvidenceAndIsIdempotent() throws {
    @Dependency(\.defaultDatabase) var database
    let date = Date(timeIntervalSince1970: 100)
    try database.write { db in
      let id = UUID()
      let original = Recipe(id: id, title: "Soup", prepTimeMinutes: 5, cookTimeMinutes: 10,
        totalTimeMinutes: 30, rating: 4, dateCreated: date, dateModified: date)
      let snapshot = try RecipeBundleCoding.snapshotData(recipe: original, source: nil,
        ingredientSections: [], ingredientLines: [], instructionSections: [], instructionSteps: [],
        notes: [], tagNames: [], categoryNames: [], photos: [])
      var damaged = original
      damaged.rating = nil
      damaged.totalTimeMinutes = 15
      damaged.originalSnapshot = snapshot
      try Recipe.insert { damaged }.execute(db)
      var copy = damaged
      copy = Recipe(id: UUID(), title: "Copy", prepTimeMinutes: 5, cookTimeMinutes: 10,
        totalTimeMinutes: 15, dateCreated: date, dateModified: date, originalSnapshot: snapshot)
      try Recipe.insert { copy }.execute(db)
      let audit = try RecipeRepository.restoreValuesLostToEditing(in: db)
      #expect(audit.ratings == 1)
      #expect(audit.totals == 1)
      let repaired = try #require(try Recipe.find(id).fetchOne(db))
      #expect(repaired.rating == 4)
      #expect(repaired.totalTimeMinutes == 30)
      #expect(repaired.dateModified == date)
      #expect(try Recipe.find(copy.id).fetchOne(db)?.rating == nil)
      let again = try RecipeRepository.restoreValuesLostToEditing(in: db)
      #expect(again.ratings == 0 && again.totals == 0)
    }
  }
}
}
