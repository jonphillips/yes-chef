import CustomDump
import Dependencies
import SQLiteData
import Testing
@testable import YesChefCore

extension RecipeCoreTests {
  @Suite
  struct IngredientRangeBackfillTests {
    @Test
    func reparsesAllChangedIngredientLinesWithoutTouchingHeadersOrStableLines() throws {
      @Dependency(\.defaultDatabase) var database
      let recipeID = SampleUUIDSequence.uuid(84_101)
      let sectionID = SampleUUIDSequence.uuid(84_102)
      let broken = IngredientLine(
        id: SampleUUIDSequence.uuid(84_103), recipeID: recipeID, sectionID: sectionID,
        originalText: "1 (2-inch) piece ginger, peeled", quantity: 1, quantityText: "1",
        item: "1", canonicalName: "1", sortOrder: 0, confidence: .medium
      )
      let stable = IngredientParser.lines(
        from: "2 cups flour", recipeID: recipeID, sectionID: sectionID,
        uuid: { SampleUUIDSequence.uuid(84_104) }
      )[0]
      let header = IngredientLine(id: SampleUUIDSequence.uuid(84_105), recipeID: recipeID, sectionID: sectionID,
        originalText: "For the dough", isHeader: true, sortOrder: 2)

      try database.write { db in
        try Recipe.insert { Recipe(id: recipeID, title: "Ingredient reparse", dateCreated: .distantPast, dateModified: .distantPast) }.execute(db)
        try IngredientSection.insert { IngredientSection(id: sectionID, recipeID: recipeID, sortOrder: 0) }.execute(db)
        for line in [broken, stable, header] { try IngredientLine.insert { line }.execute(db) }

        let first = try RecipeRepository.reparseIngredientLines(in: db)
        expectNoDifference(first.updatedIngredientLineIDs, [broken.id])
        let repaired = try #require(try IngredientLine.find(broken.id).fetchOne(db))
        expectNoDifference(repaired.item, "ginger")
        expectNoDifference(repaired.canonicalName, "ginger")
        expectNoDifference(repaired.preparation, "peeled")
        expectNoDifference(repaired.originalText, broken.originalText)
        expectNoDifference(try IngredientLine.find(stable.id).fetchOne(db), stable)
        expectNoDifference(try IngredientLine.find(header.id).fetchOne(db), header)
        expectNoDifference(try RecipeRepository.reparseIngredientLines(in: db), IngredientReparseBackfillReport())
      }
    }

    @Test
    func reparseAndCanonicalRefreshUseTheSameNameRules() throws {
      @Dependency(\.defaultDatabase) var database
      let recipeID = SampleUUIDSequence.uuid(85_001)
      let sectionID = SampleUUIDSequence.uuid(85_002)
      let unpeeledGinger = IngredientLine(
        id: SampleUUIDSequence.uuid(85_003),
        recipeID: recipeID,
        sectionID: sectionID,
        originalText: "1 3-OUNCE CHUNK UNPEELED FRESH GINGER",
        quantity: 1,
        quantityText: "1",
        item: "UNPEELED FRESH GINGER",
        canonicalName: "unpeeled ginger",
        sortOrder: 0,
        confidence: .medium
      )
      let chicken = IngredientLine(
        id: SampleUUIDSequence.uuid(85_004),
        recipeID: recipeID,
        sectionID: sectionID,
        originalText: "4 skinless, boneless chicken breasts",
        quantity: 4,
        quantityText: "4",
        item: "skinless, boneless chicken breasts",
        canonicalName: "chicken breast",
        sortOrder: 1,
        confidence: .medium
      )

      try database.write { db in
        try Recipe.insert {
          Recipe(id: recipeID, title: "Canonical refresh", dateCreated: .distantPast, dateModified: .distantPast)
        }.execute(db)
        try IngredientSection.insert { IngredientSection(id: sectionID, recipeID: recipeID, sortOrder: 0) }.execute(db)
        for line in [unpeeledGinger, chicken] {
          try IngredientLine.insert { line }.execute(db)
        }

        let report = try RecipeRepository.reparseIngredientLines(in: db)
        expectNoDifference(report.updatedIngredientLineIDs, [unpeeledGinger.id, chicken.id])
        expectNoDifference(
          try IngredientLine.find(unpeeledGinger.id).fetchOne(db)?.canonicalName,
          "ginger"
        )
        expectNoDifference(
          try IngredientLine.find(chicken.id).fetchOne(db)?.canonicalName,
          "skinless boneless chicken breast"
        )
        expectNoDifference(try GroceryCanonicalNameCache.refreshStale(in: db), 0)
      }
    }

    @Test
    func repairsRangeAndHyphenatedSizeParseFieldsAndIsIdempotent() throws {
      @Dependency(\.defaultDatabase) var database
      let recipeID = SampleUUIDSequence.uuid(84_001)
      let sectionID = SampleUUIDSequence.uuid(84_002)
      let oldRange = IngredientLine(
        id: SampleUUIDSequence.uuid(84_003),
        recipeID: recipeID,
        sectionID: sectionID,
        originalText: "8-10 ounces kale",
        comment: "keep this comment",
        isOptional: true,
        doNotShop: true,
        sortOrder: 4,
        confidence: .low
      )
      let spacedRange = IngredientLine(
        id: SampleUUIDSequence.uuid(84_004),
        recipeID: recipeID,
        sectionID: sectionID,
        originalText: "8 to 10 ounces spinach",
        quantity: 8,
        quantityText: "8",
        unit: "ounces",
        item: "spinach",
        canonicalName: "spinach",
        sortOrder: 5,
        confidence: .medium
      )
      let staleNonRange = IngredientLine(
        id: SampleUUIDSequence.uuid(84_005),
        recipeID: recipeID,
        sectionID: sectionID,
        originalText: "2 cups flour",
        quantity: 1,
        quantityText: "2",
        unit: "cups",
        item: "flour",
        canonicalName: "flour",
        sortOrder: 6,
        confidence: .medium
      )
      let staleSize = IngredientLine(
        id: SampleUUIDSequence.uuid(84_006),
        recipeID: recipeID,
        sectionID: sectionID,
        originalText: "1 1/2-inch piece fresh ginger, peeled",
        quantity: 1,
        quantityText: "1",
        item: "1/2-inch piece fresh ginger",
        canonicalName: "1/2-inch piece fresh ginger",
        preparation: "peeled",
        isOptional: true,
        doNotShop: true,
        sortOrder: 7,
        confidence: .medium
      )

      try database.write { db in
        try Recipe.insert {
          Recipe(id: recipeID, title: "Range repair", dateCreated: .distantPast, dateModified: .distantPast)
        }
        .execute(db)
        try IngredientSection.insert {
          IngredientSection(id: sectionID, recipeID: recipeID, sortOrder: 0)
        }
        .execute(db)
        for line in [oldRange, spacedRange, staleNonRange, staleSize] {
          try IngredientLine.insert { line }.execute(db)
        }

        let first = try RecipeRepository.reparseIngredientRanges(in: db)
        expectNoDifference(
          first.updatedIngredientLineIDs,
          [oldRange.id, spacedRange.id, staleSize.id].sorted { $0.uuidString < $1.uuidString }
        )

        let repaired = try #require(try IngredientLine.find(oldRange.id).fetchOne(db))
        expectNoDifference(repaired.quantity, 10)
        expectNoDifference(repaired.quantityText, "8-10")
        expectNoDifference(repaired.unit, "ounces")
        expectNoDifference(repaired.item, "kale")
        expectNoDifference(repaired.canonicalName, "kale")
        expectNoDifference(repaired.comment, "keep this comment")
        expectNoDifference(repaired.isOptional, true)
        expectNoDifference(repaired.doNotShop, true)
        expectNoDifference(repaired.sortOrder, 4)
        expectNoDifference(repaired.originalText, "8-10 ounces kale")
        expectNoDifference(try IngredientLine.find(staleNonRange.id).fetchOne(db), staleNonRange)

        let repairedSize = try #require(try IngredientLine.find(staleSize.id).fetchOne(db))
        expectNoDifference(repairedSize.quantity, nil)
        expectNoDifference(repairedSize.quantityText, nil)
        expectNoDifference(repairedSize.unit, nil)
        expectNoDifference(repairedSize.item, "1 1/2-inch piece fresh ginger")
        expectNoDifference(repairedSize.canonicalName, "ginger")
        expectNoDifference(repairedSize.preparation, "peeled")
        expectNoDifference(repairedSize.confidence, .low)
        expectNoDifference(repairedSize.isOptional, true)
        expectNoDifference(repairedSize.doNotShop, true)
        expectNoDifference(repairedSize.sortOrder, 7)
        expectNoDifference(repairedSize.originalText, staleSize.originalText)
        expectNoDifference(try RecipeRepository.reparseIngredientRanges(in: db), IngredientRangeBackfillReport())
      }
    }
  }
}
