import CustomDump
import Dependencies
import DependenciesTestSupport
import Foundation
import SQLiteData
import Testing
import YesChefCore

@Suite(
  .serialized,
  .dependencies {
    try $0.bootstrapDatabase()
  }
)
struct RecipeCoreTests {
  @Test
  func ingredientParserParsesSimpleQuantities() {
    let recipeID = SampleUUIDSequence.uuid(1)
    let sectionID = SampleUUIDSequence.uuid(2)
    var uuids = SampleUUIDSequence(start: 10)

    let lines = IngredientParser.lines(
      from: "2 tablespoons soy sauce\nKosher salt, to taste",
      recipeID: recipeID,
      sectionID: sectionID,
      uuid: { uuids.next() }
    )

    expectNoDifference(lines.map(\.quantity), [2, nil])
    expectNoDifference(lines.map(\.unit), ["tablespoons", nil])
    expectNoDifference(lines.map(\.item), ["soy sauce", "Kosher salt"])
    expectNoDifference(lines.map(\.preparation), [nil, "to taste"])
  }

  @Test
  func ingredientParserDoesNotTreatFoodWordsAsUnits() {
    let recipeID = SampleUUIDSequence.uuid(11)
    let sectionID = SampleUUIDSequence.uuid(12)
    var uuids = SampleUUIDSequence(start: 13)

    let lines = IngredientParser.lines(
      from: """
      4 anchovy fillets, minced
      1/2 red onion, thinly sliced
      2 celery ribs, sliced
      """,
      recipeID: recipeID,
      sectionID: sectionID,
      uuid: { uuids.next() }
    )

    expectNoDifference(lines.map(\.quantity), [4, 0.5, 2])
    expectNoDifference(lines.map(\.quantityText), ["4", "1/2", "2"])
    expectNoDifference(lines.map(\.unit), [nil, nil, nil])
    expectNoDifference(lines.map(\.item), ["anchovy fillets", "red onion", "celery ribs"])
    expectNoDifference(lines.map(\.preparation), ["minced", "thinly sliced", "sliced"])
  }

  @Test
  func ingredientParserDropsAlternateAndRangeMeasurementsFromItem() {
    let recipeID = SampleUUIDSequence.uuid(21)
    let sectionID = SampleUUIDSequence.uuid(22)
    var uuids = SampleUUIDSequence(start: 23)

    let lines = IngredientParser.lines(
      from: """
      4 lb / 1.8 kg beef chuck roast
      28 to 32 g kosher salt
      1¼ ounces ancho chiles
      2 to 3 cloves garlic, minced
      """,
      recipeID: recipeID,
      sectionID: sectionID,
      uuid: { uuids.next() }
    )

    // Dual-unit (slash) and range/metric-first (to) clauses no longer leak into the item…
    expectNoDifference(
      lines.map(\.item),
      ["beef chuck roast", "kosher salt", "ancho chiles", "garlic"]
    )
    // …and the shared unit survives, with ranges represented by their upper bound for grocery.
    expectNoDifference(lines.map(\.quantity), [4, 32, 1.25, 3])
    expectNoDifference(lines.map(\.unit), ["lb", "g", "ounces", "cloves"])
    expectNoDifference(lines.map(\.preparation), [nil, nil, nil, "minced"])

    // The clean item now canonicalizes without the parse garbage that split rows apart.
    expectNoDifference(
      lines.compactMap { CanonicalIngredient.comparisonKey($0.item) },
      ["beef chuck roast", "kosher salt", "ancho chile", "garlic"]
    )
  }

  @Test
  func scalingUsesParsedQuantitiesAndPreservesUnparsedText() {
    let recipeID = SampleUUIDSequence.uuid(1)
    let sectionID = SampleUUIDSequence.uuid(2)
    let parsed = IngredientLine(
      id: SampleUUIDSequence.uuid(3),
      recipeID: recipeID,
      sectionID: sectionID,
      originalText: "2 tablespoons soy sauce",
      quantity: 2,
      quantityText: "2",
      unit: "tablespoons",
      item: "soy sauce",
      sortOrder: 0,
      confidence: .medium
    )
    let unparsed = IngredientLine(
      id: SampleUUIDSequence.uuid(4),
      recipeID: recipeID,
      sectionID: sectionID,
      originalText: "Kosher salt, to taste",
      sortOrder: 1,
      confidence: .low
    )

    expectNoDifference(IngredientScaler.scaledText(for: parsed, factor: 2), "4 tablespoons soy sauce")
    expectNoDifference(IngredientScaler.scaledText(for: unparsed, factor: 2), "Kosher salt, to taste")

    let unitless = IngredientLine(
      id: SampleUUIDSequence.uuid(5),
      recipeID: recipeID,
      sectionID: sectionID,
      originalText: "1/2 red onion, thinly sliced",
      quantity: 0.5,
      quantityText: "1/2",
      item: "red onion",
      preparation: "thinly sliced",
      sortOrder: 2,
      confidence: .medium
    )
    expectNoDifference(IngredientScaler.scaledText(for: unitless, factor: 2), "1 red onion, thinly sliced")
  }

  @Test
  func supplementCreatedDatesMatchesBackupByTitleAndSourceURL() throws {
    @Dependency(\.defaultDatabase) var database
    let importedAt = Date(timeIntervalSinceReferenceDate: 802_100_000)
    let paprikaCreatedAt = Date(timeIntervalSinceReferenceDate: 700_100_000)
    let bakedBrieCreatedAt = Date(timeIntervalSinceReferenceDate: 700_200_000)
    let targetID = SampleUUIDSequence.uuid(301)
    let duplicateID = SampleUUIDSequence.uuid(302)
    let bakedBrieID = SampleUUIDSequence.uuid(303)

    try database.write { db in
      try Recipe.insert {
        Recipe(
          id: targetID,
          title: "Kung Pao Chicken - JP",
          dateCreated: importedAt,
          dateModified: importedAt
        )
      }
      .execute(db)
      try RecipeSource.insert {
        RecipeSource(
          id: SampleUUIDSequence.uuid(304),
          recipeID: targetID,
          name: "Cooks Illustrated",
          url: "https://www.cooksillustrated.com/recipes/11227-kung-pao-chicken"
        )
      }
      .execute(db)
      try Recipe.insert {
        Recipe(
          id: duplicateID,
          title: "Kung Pao Chicken - JP",
          dateCreated: importedAt,
          dateModified: importedAt
        )
      }
      .execute(db)
      try RecipeSource.insert {
        RecipeSource(
          id: SampleUUIDSequence.uuid(305),
          recipeID: duplicateID,
          name: "Notebook",
          url: "https://example.com/kung-pao"
        )
      }
      .execute(db)
      try Recipe.insert {
        Recipe(
          id: bakedBrieID,
          title: "Baked Brie",
          dateCreated: importedAt,
          dateModified: importedAt
        )
      }
      .execute(db)

      let summary = try RecipeRepository.supplementCreatedDates(
        from: [
          PaprikaRecipeBackupRecord(
            name: "Kung Pao Chicken — JP",
            sourceName: "cooksillustrated.com",
            sourceURL: "https://www.cooksillustrated.com/recipes/11227-kung-pao-chicken",
            created: paprikaCreatedAt
          ),
          PaprikaRecipeBackupRecord(name: "Baked Brie", created: bakedBrieCreatedAt),
          PaprikaRecipeBackupRecord(name: "Missing Recipe", created: paprikaCreatedAt),
        ],
        in: db
      )

      expectNoDifference(summary.backupRecipeCount, 3)
      expectNoDifference(summary.matchedRecipeCount, 2)
      expectNoDifference(summary.updatedRecipeCount, 2)
      expectNoDifference(summary.unchangedRecipeCount, 0)
      expectNoDifference(summary.ambiguousRecipeCount, 0)
      expectNoDifference(summary.unmatchedRecipeCount, 1)
      expectNoDifference(summary.skippedRecordCount, 0)

      let target = try #require(try Recipe.find(targetID).fetchOne(db))
      let duplicate = try #require(try Recipe.find(duplicateID).fetchOne(db))
      let bakedBrie = try #require(try Recipe.find(bakedBrieID).fetchOne(db))
      expectNoDifference(target.dateCreated, paprikaCreatedAt)
      expectNoDifference(duplicate.dateCreated, importedAt)
      expectNoDifference(bakedBrie.dateCreated, bakedBrieCreatedAt)
    }
  }

  @Test
  func supplementCreatedDatesLeavesAmbiguousTitleMatchesUntouched() throws {
    @Dependency(\.defaultDatabase) var database
    let importedAt = Date(timeIntervalSinceReferenceDate: 802_200_000)
    let paprikaCreatedAt = Date(timeIntervalSinceReferenceDate: 700_300_000)
    let firstID = SampleUUIDSequence.uuid(311)
    let secondID = SampleUUIDSequence.uuid(312)

    try database.write { db in
      try Recipe.insert {
        Recipe(
          id: firstID,
          title: "Duplicate Dish",
          dateCreated: importedAt,
          dateModified: importedAt
        )
      }
      .execute(db)
      try Recipe.insert {
        Recipe(
          id: secondID,
          title: "Duplicate Dish",
          dateCreated: importedAt,
          dateModified: importedAt
        )
      }
      .execute(db)

      let summary = try RecipeRepository.supplementCreatedDates(
        from: [
          PaprikaRecipeBackupRecord(name: "Duplicate Dish", created: paprikaCreatedAt)
        ],
        in: db
      )

      expectNoDifference(summary.backupRecipeCount, 1)
      expectNoDifference(summary.matchedRecipeCount, 0)
      expectNoDifference(summary.updatedRecipeCount, 0)
      expectNoDifference(summary.ambiguousRecipeCount, 1)

      let first = try #require(try Recipe.find(firstID).fetchOne(db))
      let second = try #require(try Recipe.find(secondID).fetchOne(db))
      expectNoDifference(first.dateCreated, importedAt)
      expectNoDifference(second.dateCreated, importedAt)
    }
  }

  @Test
  func savePersistsLibraryPlacement() throws {
    @Dependency(\.defaultDatabase) var database
    let now = Date(timeIntervalSinceReferenceDate: 802_300_000)
    var uuids = SampleUUIDSequence(start: 600)

    try database.write { db in
      let recipeID = try RecipeRepository.save(
        draft: RecipeEditorDraft(
          title: "Variant Chocolate Chip Cookies",
          libraryPlacement: .reference,
          ingredientText: "1 cup flour",
          instructionText: "Bake until done."
        ),
        in: db,
        now: now,
        uuid: { uuids.next() }
      )

      let detail = try #require(try RecipeRepository.fetchDetail(recipeID: recipeID, in: db))
      expectNoDifference(detail.recipe.libraryPlacement, .reference)

      let row = try #require(try RecipeListRequest().fetch(db).first { $0.recipe.id == recipeID })
      expectNoDifference(row.recipe.libraryPlacement, .reference)
    }
  }

  @Test
  func savePersistsPendingUserHeroPhoto() throws {
    @Dependency(\.defaultDatabase) var database
    let now = Date(timeIntervalSinceReferenceDate: 802_350_000)
    let photoID = SampleUUIDSequence.uuid(650)
    let sourceData = Data([0x01, 0x02, 0x03, 0x04])
    let processedPhoto = RecipePhotoProcessor.process(
      sourceData: sourceData,
      sourcePath: "Photo Library.jpg",
      kind: .hero
    )
    var uuids = SampleUUIDSequence(start: 651)

    try database.write { db in
      let recipeID = try RecipeRepository.save(
        draft: RecipeEditorDraft(
          title: "Photo Soup",
          ingredientText: "1 onion",
          instructionText: "Cook.",
          pendingPhotos: [
            RecipeEditorPhotoDraft(
              id: photoID,
              processedPhoto: processedPhoto,
              originalSourcePath: "Photo Library.jpg",
              kind: .hero,
              source: .user
            )
          ]
        ),
        in: db,
        now: now,
        uuid: { uuids.next() }
      )

      let detail = try #require(try RecipeRepository.fetchDetail(recipeID: recipeID, in: db))
      let photo = try #require(detail.photos.first)
      expectNoDifference(photo.id, photoID)
      expectNoDifference(photo.kind, .hero)
      expectNoDifference(photo.source, .user)
      expectNoDifference(photo.imageDataReference, "recipePhotos/\(photoID.uuidString)")
      expectNoDifference(photo.hasDisplayData, processedPhoto.displayData != nil)
      expectNoDifference(photo.thumbnailData, processedPhoto.thumbnailData)
      expectNoDifference(photo.mediaType, processedPhoto.mediaType)
      expectNoDifference(photo.checksum, processedPhoto.checksum)

      // The slim detail projection omits full-res bytes and originalSourcePath
      // (ADR-0029 Amd2 S5b); verify those persisted via the stored row.
      let storedPhoto = try #require(try RecipePhoto.find(photoID).fetchOne(db))
      expectNoDifference(storedPhoto.displayData, processedPhoto.displayData)
      expectNoDifference(storedPhoto.originalSourcePath, "Photo Library.jpg")
    }
  }

  @Test
  func saveReplacingUserHeroPhotoDeletesSupersededHeroPhoto() throws {
    @Dependency(\.defaultDatabase) var database
    let createdAt = Date(timeIntervalSinceReferenceDate: 802_360_000)
    let modifiedAt = Date(timeIntervalSinceReferenceDate: 802_360_100)
    let originalPhotoID = SampleUUIDSequence.uuid(660)
    let replacementPhotoID = SampleUUIDSequence.uuid(661)
    let originalPhoto = RecipePhotoProcessor.process(
      sourceData: Data([0x01, 0x02, 0x03, 0x04]),
      sourcePath: "Original.jpg",
      kind: .hero
    )
    let replacementPhoto = RecipePhotoProcessor.process(
      sourceData: Data([0x05, 0x06, 0x07, 0x08]),
      sourcePath: "Replacement.jpg",
      kind: .hero
    )
    var uuids = SampleUUIDSequence(start: 662)

    try database.write { db in
      let recipeID = try RecipeRepository.save(
        draft: RecipeEditorDraft(
          title: "Change Photo Pasta",
          ingredientText: "1 pound pasta",
          instructionText: "Boil.",
          pendingPhotos: [
            RecipeEditorPhotoDraft(
              id: originalPhotoID,
              processedPhoto: originalPhoto,
              originalSourcePath: "Original.jpg",
              kind: .hero,
              source: .user
            )
          ]
        ),
        in: db,
        now: createdAt,
        uuid: { uuids.next() }
      )
      let originalDetail = try #require(try RecipeRepository.fetchDetail(recipeID: recipeID, in: db))
      expectNoDifference(originalDetail.photos.map(\.id), [originalPhotoID])

      var editDraft = RecipeEditorDraft(detail: originalDetail)
      editDraft.pendingPhotos = [
        RecipeEditorPhotoDraft(
          id: replacementPhotoID,
          processedPhoto: replacementPhoto,
          originalSourcePath: "Replacement.jpg",
          kind: .hero,
          source: .user
        )
      ]
      _ = try RecipeRepository.save(
        draft: editDraft,
        in: db,
        now: modifiedAt,
        uuid: { uuids.next() }
      )

      let updatedDetail = try #require(try RecipeRepository.fetchDetail(recipeID: recipeID, in: db))
      expectNoDifference(updatedDetail.photos.map(\.id), [replacementPhotoID])

      let storedPhotos = try RecipePhoto.fetchAll(db)
        .filter { $0.recipeID == recipeID }
      expectNoDifference(storedPhotos.map(\.id), [replacementPhotoID])
      expectNoDifference(storedPhotos.map(\.originalSourcePath), ["Replacement.jpg"])
    }
  }

  @Test
  func saveKeepsUnknownImportedHierarchyAsLooseLabels() throws {
    @Dependency(\.defaultDatabase) var database
    let now = Date(timeIntervalSinceReferenceDate: 802_400_000)
    var uuids = SampleUUIDSequence(start: 700)

    try database.write { db in
      let recipeID = try RecipeRepository.save(
        draft: RecipeEditorDraft(
          title: "Dinner Party Chicken",
          ingredientText: "1 chicken",
          instructionText: "Roast.",
          categoryNames: "Meal Type > Dinner Party, Protein > Chicken"
        ),
        in: db,
        now: now,
        uuid: { uuids.next() }
      )

      let categories = try Category.fetchAll(db)
      let dinnerParty = try #require(categories.first { $0.name == "Meal Type > Dinner Party" })
      let chicken = try #require(categories.first { $0.name == "Protein > Chicken" })

      expectNoDifference(dinnerParty.parentCategoryID, nil)
      expectNoDifference(dinnerParty.facetID, nil)
      expectNoDifference(chicken.parentCategoryID, nil)
      expectNoDifference(chicken.facetID, nil)

      let detail = try #require(try RecipeRepository.fetchDetail(recipeID: recipeID, in: db))
      expectNoDifference(
        detail.categoryDisplayNames,
        [
          "Meal Type > Dinner Party",
          "Protein > Chicken",
        ]
      )

      let row = try #require(try RecipeListRequest().fetch(db).first { $0.recipe.id == recipeID })
      expectNoDifference(
        row.categoryNames,
        [
          "Meal Type > Dinner Party",
          "Protein > Chicken",
        ]
      )
      expectNoDifference(
        row.categoryFilterNames,
        [
          "Meal Type > Dinner Party",
          "Protein > Chicken",
        ]
      )
    }
  }

  @Test
  func savePreservesUnchangedChildIDsAndNonGeneralNotes() throws {
    @Dependency(\.defaultDatabase) var database
    let now = Date(timeIntervalSinceReferenceDate: 802_000_000)
    let recipeID = SampleUUIDSequence.uuid(1)
    let sourceID = SampleUUIDSequence.uuid(2)
    let ingredientSectionID = SampleUUIDSequence.uuid(3)
    let extraIngredientSectionID = SampleUUIDSequence.uuid(4)
    let ingredientLineID = SampleUUIDSequence.uuid(5)
    let extraIngredientLineID = SampleUUIDSequence.uuid(6)
    let instructionSectionID = SampleUUIDSequence.uuid(7)
    let instructionStepID = SampleUUIDSequence.uuid(8)
    let generalNoteID = SampleUUIDSequence.uuid(9)
    let warningNoteID = SampleUUIDSequence.uuid(10)

    try database.write { db in
      try Recipe.insert {
        Recipe(
          id: recipeID,
          title: "Stable Soup",
          dateCreated: now,
          dateModified: now
        )
      }
      .execute(db)
      try RecipeSource.insert {
        RecipeSource(
          id: sourceID,
          recipeID: recipeID,
          name: "Notebook",
          importedFrom: "Paprika HTML",
          dateImported: now
        )
      }
      .execute(db)
      try IngredientSection.insert {
        IngredientSection(id: ingredientSectionID, recipeID: recipeID, sortOrder: 0)
      }
      .execute(db)
      try IngredientSection.insert {
        IngredientSection(id: extraIngredientSectionID, recipeID: recipeID, name: "Garnish", sortOrder: 1)
      }
      .execute(db)
      try IngredientLine.insert {
        IngredientLine(
          id: ingredientLineID,
          recipeID: recipeID,
          sectionID: ingredientSectionID,
          originalText: "1 onion",
          quantity: 1,
          quantityText: "1",
          item: "onion",
          sortOrder: 0,
          confidence: .medium
        )
      }
      .execute(db)
      try IngredientLine.insert {
        IngredientLine(
          id: extraIngredientLineID,
          recipeID: recipeID,
          sectionID: extraIngredientSectionID,
          originalText: "Chives",
          sortOrder: 0,
          confidence: .low
        )
      }
      .execute(db)
      try InstructionSection.insert {
        InstructionSection(id: instructionSectionID, recipeID: recipeID, sortOrder: 0)
      }
      .execute(db)
      try InstructionStep.insert {
        InstructionStep(
          id: instructionStepID,
          recipeID: recipeID,
          sectionID: instructionSectionID,
          text: "Cook until soft.",
          sortOrder: 0
        )
      }
      .execute(db)
      try RecipeNote.insert {
        RecipeNote(
          id: generalNoteID,
          recipeID: recipeID,
          text: "Use a heavy pot.",
          noteType: .general,
          dateCreated: now,
          dateModified: now
        )
      }
      .execute(db)
      try RecipeNote.insert {
        RecipeNote(
          id: warningNoteID,
          recipeID: recipeID,
          text: "Do not boil after adding cream.",
          noteType: .warning,
          dateCreated: now,
          dateModified: now
        )
      }
      .execute(db)

      let maybeDetail = try RecipeRepository.fetchDetail(recipeID: recipeID, in: db)
      let detail = try #require(maybeDetail)
      var draft = RecipeEditorDraft(detail: detail)
      draft.summary = "Updated without rewriting children"
      draft.sourceAuthor = "Source Author"
      draft.sourcePublicationName = "Source Publication"
      draft.sourceBookTitle = "Source Book"
      draft.sourcePageNumber = "42"
      draft.sourceNotes = "Source metadata stays typed."

      var uuids = SampleUUIDSequence(start: 50)
      try RecipeRepository.save(
        draft: draft,
        in: db,
        now: now.addingTimeInterval(60),
        uuid: { uuids.next() }
      )

      let maybeUpdated = try RecipeRepository.fetchDetail(recipeID: recipeID, in: db)
      let updated = try #require(maybeUpdated)
      expectNoDifference(
        updated.ingredientLines.sorted { $0.originalText < $1.originalText }.map(\.id),
        [ingredientLineID, extraIngredientLineID]
      )
      expectNoDifference(updated.instructionSteps.map(\.id), [instructionStepID])
      expectNoDifference(
        updated.notes.sorted { $0.text < $1.text }.map(\.noteType),
        [.warning, .general]
      )
      expectNoDifference(
        updated.ingredientSections.map(\.id),
        [ingredientSectionID, extraIngredientSectionID]
      )
      expectNoDifference(updated.source?.id != sourceID, true)
      expectNoDifference(updated.source?.author, "Source Author")
      expectNoDifference(updated.source?.publicationName, "Source Publication")
      expectNoDifference(updated.source?.bookTitle, "Source Book")
      expectNoDifference(updated.source?.pageNumber, "42")
      expectNoDifference(updated.source?.importedFrom, "Paprika HTML")
      expectNoDifference(updated.source?.dateImported, now)
      expectNoDifference(updated.source?.sourceNotes, "Source metadata stays typed.")
    }
  }
}

extension RecipeCoreTests {
  @Test
  func editingARecipeKeepsItsRatingAndDifficulty() throws {
    @Dependency(\.defaultDatabase) var database
    let now = Date(timeIntervalSinceReferenceDate: 802_300_000)
    let recipeID = SampleUUIDSequence.uuid(650)
    var uuids = SampleUUIDSequence(start: 660)

    try database.write { db in
      try Recipe.insert {
        Recipe(
          id: recipeID,
          title: "Rated Soup",
          difficulty: .medium,
          rating: 5,
          archived: true,
          dateCreated: now,
          dateModified: now
        )
      }
      .execute(db)

      let detail = try #require(
        try RecipeRepository.fetchDetail(recipeID: recipeID, includingArchivedRecipe: true, in: db))
      var draft = RecipeEditorDraft(detail: detail)
      draft.summary = "A tiny edit"
      try RecipeRepository.save(draft: draft, in: db, now: now, uuid: { uuids.next() })

      let saved = try #require(try Recipe.find(recipeID).fetchOne(db))
      expectNoDifference(saved.rating, 5)
      expectNoDifference(saved.difficulty, .medium)
      expectNoDifference(saved.archived, true)
    }
  }

  @Test
  func editingARecipeKeepsItsImportedTotalTimeUntilItsTimesChange() throws {
    @Dependency(\.defaultDatabase) var database
    let now = Date(timeIntervalSinceReferenceDate: 802_300_000)
    let recipeID = SampleUUIDSequence.uuid(651)
    var uuids = SampleUUIDSequence(start: 680)

    try database.write { db in
      try Recipe.insert {
        Recipe(
          id: recipeID,
          title: "Marinated Chicken",
          prepTimeMinutes: 15,
          cookTimeMinutes: 30,
          totalTimeMinutes: 285,
          dateCreated: now,
          dateModified: now
        )
      }
      .execute(db)

      var draft = RecipeEditorDraft(
        detail: try #require(try RecipeRepository.fetchDetail(recipeID: recipeID, in: db)))
      draft.summary = "A tiny edit"
      try RecipeRepository.save(draft: draft, in: db, now: now, uuid: { uuids.next() })
      expectNoDifference(try Recipe.find(recipeID).fetchOne(db)?.totalTimeMinutes, 285)

      draft.cookTimeMinutes = 40
      try RecipeRepository.save(draft: draft, in: db, now: now, uuid: { uuids.next() })
      expectNoDifference(try Recipe.find(recipeID).fetchOne(db)?.totalTimeMinutes, 55)
    }
  }
}
