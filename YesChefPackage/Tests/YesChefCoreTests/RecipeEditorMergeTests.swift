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
    @Test func mergingRepeatedTextMatchesTheUnchangedPositions() {
      var opened = RecipeEditorDraft(noteText: "Stir\n\nBake\n\nStir")
      opened.instructionSections[0].text = "Stir\n\nBake\n\nStir"
      var edited = opened
      edited.noteText = "Whisk\n\nBake\n\nStir"
      edited.instructionSections[0].text = "Whisk\n\nBake\n\nStir"
      var current = opened
      current.noteText = "Stir\n\nBake\n\nFold"
      current.instructionSections[0].text = "Stir\n\nBake\n\nFold"
      let merged = RecipeEditorDraft.merging(edited, opened: opened, current: current)
      #expect(merged.noteText == "Whisk\n\nBake\n\nFold")
      #expect(merged.instructionSections[0].text.components(separatedBy: "\n").filter { !$0.isEmpty }
        == ["Whisk", "Bake", "Fold"])
    }

    @Test func mergingMovesFromEitherDeviceKeepsTheLineOnce() {
      let soup = UUID(), sauce = UUID(), water = UUID(), salt = UUID(), pepper = UUID()
      let w = RecipeIngredientLineDraft(id: water, originalText: "Water", sortOrder: 0)
      let s = RecipeIngredientLineDraft(id: salt, originalText: "Salt", sortOrder: 0)
      let p = RecipeIngredientLineDraft(id: pepper, originalText: "Pepper", sortOrder: 1)
      var opened = RecipeEditorDraft()
      opened.ingredientSections = [
        .init(id: soup, name: "Soup", text: "Water", lineDrafts: [w]),
        .init(id: sauce, name: "Sauce", text: "Salt", lineDrafts: [s]),
      ]
      var moved = opened
      moved.ingredientSections = [.init(id: soup, name: "Soup", text: "Water\nSalt", lineDrafts: [w, s])]
      var added = opened
      added.ingredientSections[0] = .init(id: soup, name: "Soup", text: "Water\nPepper", lineDrafts: [w, p])
      for (edited, current) in [(added, moved), (moved, added)] {
        let merged = RecipeEditorDraft.merging(edited, opened: opened, current: current)
        #expect(merged.ingredientSections.count == 1)
        #expect(Set(merged.ingredientSections[0].text.components(separatedBy: "\n")) == ["Water", "Salt", "Pepper"])
        #expect(merged.ingredientSections[0].lineDrafts.filter { $0.id == salt }.count == 1)
      }
      var deleted = opened
      deleted.ingredientSections.removeFirst()
      let merged = RecipeEditorDraft.merging(moved, opened: opened, current: deleted)
      #expect(merged.ingredientSections.count == 1)
      #expect(merged.ingredientSections[0].text == "Salt")
      #expect(merged.ingredientSections[0].lineDrafts.first?.id == salt)
    }

    @Test func aLineMovedHereAndSplitOrRetypedThereAppearsOnceWhereYouPutIt() {
      let soup = UUID(), finish = UUID(), sauce = UUID(), water = UUID(), salt = UUID(), oil = UUID()
      func card(_ id: UUID, _ name: String, _ lines: [(UUID, String)]) -> RecipeEditorIngredientSectionDraft {
        .init(id: id, name: name, text: lines.map(\.1).joined(separator: "\n"),
          lineDrafts: lines.enumerated().map { .init(id: $1.0, originalText: $1.1, sortOrder: $0) })
      }
      var opened = RecipeEditorDraft()
      opened.ingredientSections = [
        card(soup, "Soup", [(water, "Water"), (salt, "Salt")]), card(finish, "Finish", [(oil, "Oil")]),
      ]
      var edited = opened
      edited.ingredientSections = [
        card(soup, "Soup", [(water, "Water")]), card(finish, "Finish", [(oil, "Oil"), (salt, "Salt")]),
      ]
      var split = opened
      split.ingredientSections = [
        card(soup, "Soup", [(water, "Water")]), card(sauce, "Sauce", [(salt, "Salt")]),
        card(finish, "Finish", [(oil, "Oil")]),
      ]
      let afterSplit = RecipeEditorDraft.merging(edited, opened: opened, current: split).ingredientSections
      #expect(afterSplit.map(\.name) == ["Soup", "Sauce", "Finish"])
      #expect(afterSplit.map(\.text) == ["Water", "", "Oil\nSalt"])

      var retyped = opened
      retyped.ingredientSections[0] = card(soup, "Soup", [(water, "Water"), (salt, "Sea salt")])
      let afterRetype = RecipeEditorDraft.merging(edited, opened: opened, current: retyped).ingredientSections
      #expect(afterRetype.map(\.text) == ["Water", "Oil\nSea salt"])
      #expect(afterRetype[1].lineDrafts.last?.id == salt)
    }

    @Test func aSectionRenamedHereStaysWhenRemovedElsewhere() {
      let line = UUID()
      var opened = RecipeEditorDraft()
      opened.ingredientSections = [
        .init(name: "Soup"),
        .init(name: "Sauce", text: "Salt", lineDrafts: [.init(id: line, originalText: "Salt", sortOrder: 0)]),
      ]
      var edited = opened
      edited.ingredientSections[1].name = "Gravy"
      var current = opened
      current.ingredientSections.remove(at: 1)
      let merged = RecipeEditorDraft.merging(edited, opened: opened, current: current)
      #expect(merged.ingredientSections.map(\.name) == ["Soup", "Gravy"])
      #expect(merged.ingredientSections.map(\.text) == ["", ""])
    }

    @Test func mergingKeepsARepeatAddedElsewhereWhenYouMoveItsTwin() {
      let opened = RecipeEditorDraft(noteText: "Stir\n\nBake\n\nStir\n\nRest\n\nServe")
      var edited = opened
      edited.noteText = "Bake\n\nStir\n\nStir\n\nRest\n\nServe"
      var current = opened
      current.noteText = "Stir\n\nBake\n\nStir\n\nServe\n\nRest\n\nStir"
      let merged = RecipeEditorDraft.merging(edited, opened: opened, current: current)
      #expect(merged.noteText.components(separatedBy: "\n\n").filter { $0 == "Stir" }.count == 3)
    }

    @Test func savingARecipeThatHadNoSectionsKeepsWhatYouTyped() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSince1970: 100)
      try database.write { db in
        for text in ["", "Salt"] {
          let id = try RecipeRepository.save(draft: .init(title: "Soup"), in: db, now: now, uuid: { UUID() })
          let opened = RecipeEditorDraft(detail: try #require(try RecipeRepository.fetchDetail(recipeID: id, in: db)))
          var edited = opened
          edited.ingredientSections[0].name = "Sauce"
          edited.ingredientSections[0].text = text
          edited.instructionSections[0].text = "Stir"
          _ = try RecipeRepository.save(draft: edited, opened: opened, in: db, now: now, uuid: { UUID() })
          let saved = try #require(try RecipeRepository.fetchDetail(recipeID: id, in: db))
          #expect(saved.ingredientSections.map(\.name) == ["Sauce"])
          #expect(saved.ingredientSections.map(\.sortOrder) == [0])
          #expect(saved.ingredientLines.map(\.originalText) == (text.isEmpty ? [] : [text]))
          #expect(saved.instructionSections.map(\.sortOrder) == [0])
          #expect(saved.instructionSteps.map(\.text) == ["Stir"])
        }
      }
    }

    @Test func savingPreservesCurrentMetadataAndMergesOppositeLabelChanges() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSince1970: 100)
      try database.write { db in
        let id = try RecipeRepository.save(draft: .init(title: "Soup"), in: db, now: now, uuid: { UUID() })
        let detail = try #require(try RecipeRepository.fetchDetail(recipeID: id, in: db))
        let opened = RecipeEditorDraft(detail: detail)
        var row = detail.recipe
        row.rating = 4
        row.viewScale = 2
        row.coverPhotoID = UUID()
        row.dateCreated = now.addingTimeInterval(-60)
        try Recipe.upsert { row }.execute(db)
        var edited = opened
        edited.title = "Stew"
        _ = try RecipeRepository.save(draft: edited, opened: opened, in: db, now: now, uuid: { UUID() })
        let saved = try #require(try Recipe.find(id).fetchOne(db))
        #expect(saved.rating == row.rating)
        #expect(saved.viewScale == row.viewScale)
        #expect(saved.coverPhotoID == row.coverPhotoID)
        #expect(saved.dateCreated == row.dateCreated)
      }
      let a = UUID(), b = UUID()
      var opened = RecipeEditorDraft()
      opened.selectedCategoryIDs = [a]
      var edited = opened
      edited.selectedCategoryIDs = [a, b]
      var current = opened
      current.selectedCategoryIDs = []
      #expect(RecipeEditorDraft.merging(edited, opened: opened, current: current).selectedCategoryIDs == [b])
    }

    @Test func repairRejectsValuesWithoutMatchingEvidence() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSince1970: 100)
      try database.write { db in
        for variant in 0..<5 {
          let id = UUID()
          let original = Recipe(id: id, title: "Soup", prepTimeMinutes: 5, cookTimeMinutes: 10,
            totalTimeMinutes: variant == 4 ? 0 : 30, rating: 4, dateCreated: now, dateModified: now)
          let snapshot = try RecipeBundleCoding.snapshotData(recipe: original, source: nil,
            ingredientSections: [], ingredientLines: [], instructionSections: [], instructionSteps: [],
            notes: [], tagNames: [], categoryNames: [])
          var row = original
          row.originalSnapshot = snapshot
          row.rating = variant == 0 ? 2 : nil
          row.totalTimeMinutes = variant == 0 ? 30 : (variant == 1 ? 12 : 15)
          if variant == 2 { row.prepTimeMinutes = 6; row.totalTimeMinutes = 16 }
          if variant == 3 { row.cookTimeMinutes = 11; row.totalTimeMinutes = 16 }
          try Recipe.insert { row }.execute(db)
        }
        let audit = try RecipeRepository.restoreValuesLostToEditing(in: db)
        #expect(audit.ratings == 4)
        #expect(audit.totals == 0)
        #expect(try Recipe.fetchAll(db).contains { $0.rating == 2 })
      }
    }
  }

  @Test func savingPreservesMultilineNotesAndImportedLineOrder() throws {
    @Dependency(\.defaultDatabase) var database
    let now = Date(timeIntervalSince1970: 100)
    try database.write { db in
      let id = try RecipeRepository.save(draft: .init(title: "Soup", ingredientText: "Salt"),
        in: db, now: now, uuid: { UUID() })
      let detail = try #require(try RecipeRepository.fetchDetail(recipeID: id, in: db))
      let opened = RecipeEditorDraft(detail: detail)
      let section = IngredientSection(id: UUID(), recipeID: id, name: "Finish", sortOrder: 1)
      let line = IngredientLine(id: UUID(), recipeID: id, sectionID: section.id, originalText: "Pepper", sortOrder: 1)
      let note = RecipeNote(id: UUID(), recipeID: id, text: "Tip\n\nToast spices",
        dateCreated: now, dateModified: now)
      try IngredientSection.insert { section }.execute(db)
      try IngredientLine.insert { line }.execute(db)
      try RecipeNote.insert { note }.execute(db)
      var edited = opened
      edited.title = "Stew"
      _ = try RecipeRepository.save(draft: edited, opened: opened, in: db, now: now, uuid: { UUID() })
      #expect(try IngredientLine.find(line.id).fetchOne(db) == line)
      #expect(try RecipeNote.find(note.id).fetchOne(db) == note)
    }
  }

  @Test func insertedNoteAppearsBetweenExistingNotes() throws {
    @Dependency(\.defaultDatabase) var database
    let now = Date(timeIntervalSince1970: 100)
    try database.write { db in
      let id = try RecipeRepository.save(draft: .init(title: "Soup", noteText: "A\n\nB"),
        in: db, now: now, uuid: { UUID() })
      let detail = try #require(try RecipeRepository.fetchDetail(recipeID: id, in: db))
      let opened = RecipeEditorDraft(detail: detail)
      var edited = opened
      edited.noteText = "A\n\nL\n\nB"
      _ = try RecipeRepository.save(draft: edited, opened: opened, in: db, now: now, uuid: { UUID() })
      let result = try #require(try RecipeRepository.fetchDetail(recipeID: id, in: db))
      #expect(result.notes.sorted { $0.dateCreated < $1.dateCreated }.map(\.text) == ["A", "L", "B"])
    }
  }
}
