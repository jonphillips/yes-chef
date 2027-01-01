import CloudSyncTestSupport
import CustomDump
import Dependencies
import Foundation
import Testing
@testable import YesChefCore

extension RecipeCoreTests {
  @Suite
  struct RecipeVariationMergeTests {
    @Test
    func savingAnUnchangedScaledVariationLeavesTheStoredRowUntouched() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 819_248_000)
      let recipeID = SampleUUIDSequence.uuid(31_920)
      let sectionID = SampleUUIDSequence.uuid(31_921)
      let lineID = SampleUUIDSequence.uuid(31_922)
      let variationID = SampleUUIDSequence.uuid(31_923)
      let variation = RecipeVariation(
        id: variationID,
        recipeID: recipeID,
        name: "Double",
        sortIndex: 0,
        deltas: try RecipeVariationPayload(
          ingredientOps: [.scale(RecipeIngredientReference(id: lineID, originalText: "1 cup water"), line: "2 cups water")],
          methodStepReplacements: []
        ).encodedData(),
        dateCreated: now,
        dateModified: now
      )
      try database.write { db in
        try Recipe.insert { Recipe(id: recipeID, title: "Soup", dateCreated: now, dateModified: now) }.execute(db)
        try IngredientSection.insert { IngredientSection(id: sectionID, recipeID: recipeID, name: "Soup", sortOrder: 0) }.execute(db)
        try IngredientLine.insert {
          IngredientLine(id: lineID, recipeID: recipeID, sectionID: sectionID, originalText: "1 cup water", sortOrder: 0)
        }.execute(db)
        try RecipeVariation.insert { variation }.execute(db)
      }
      let openedDetail = try database.read { db in try #require(try RecipeRepository.fetchDetail(recipeID: recipeID, in: db)) }
      let opened = OpenedRecipeVariation(variation: variation, recipeDetail: openedDetail)
      let resolved = try openedDetail.resolved(applying: variation).detail
      try database.write { db in
        _ = try RecipeRepository.saveEditedVariation(opened: opened, resolvedDetail: resolved, in: db, now: now.addingTimeInterval(60))
      }
      try database.read { db in
        let saved = try #require(try RecipeVariation.find(variationID).fetchOne(db))
        expectNoDifference(saved, variation)
      }
    }

    @Test
    func saveEditedVariationKeepsConcurrentVariationAndRecipeChanges() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 819_249_000)
      let recipeID = SampleUUIDSequence.uuid(31_901)
      let sectionID = SampleUUIDSequence.uuid(31_902)
      let firstID = SampleUUIDSequence.uuid(31_903)
      let secondID = SampleUUIDSequence.uuid(31_904)
      let variationID = SampleUUIDSequence.uuid(31_905)
      let initialVariation = RecipeVariation(
        id: variationID,
        recipeID: recipeID,
        name: "Original",
        sortIndex: 0,
        deltas: try RecipeVariationPayload(ingredientOps: [], methodStepReplacements: []).encodedData(),
        dateCreated: now,
        dateModified: now
      )
      try database.write { db in
        try Recipe.insert { Recipe(id: recipeID, title: "Soup", dateCreated: now, dateModified: now) }.execute(db)
        try IngredientSection.insert { IngredientSection(id: sectionID, recipeID: recipeID, name: "Soup", sortOrder: 0) }.execute(db)
        try IngredientLine.insert {
          IngredientLine(id: firstID, recipeID: recipeID, sectionID: sectionID, originalText: "1 cup water", sortOrder: 0)
        }.execute(db)
        try IngredientLine.insert {
          IngredientLine(id: secondID, recipeID: recipeID, sectionID: sectionID, originalText: "1 teaspoon salt", sortOrder: 1)
        }.execute(db)
        try RecipeVariation.insert { initialVariation }.execute(db)
      }
      let openedDetail = try database.read { db in try #require(try RecipeRepository.fetchDetail(recipeID: recipeID, in: db)) }
      let opened = OpenedRecipeVariation(variation: initialVariation, recipeDetail: openedDetail)
      var userEdit = try openedDetail.resolved(applying: initialVariation).detail
      if let index = userEdit.ingredientLines.firstIndex(where: { $0.id == secondID }) {
        userEdit.ingredientLines[index].originalText = "2 teaspoons salt"
      }
      try database.write { db in
        var concurrent = initialVariation
        concurrent.name = "Renamed elsewhere"
        concurrent.deltas = try RecipeVariationPayload(
          ingredientOps: [.substitute(RecipeIngredientReference(id: firstID, originalText: "1 cup water"), line: "2 cups stock")],
          methodStepReplacements: []
        ).encodedData()
        try RecipeVariation.upsert { concurrent }.execute(db)
        try IngredientLine.find(secondID).update { $0.originalText = "1 tablespoon salt" }.execute(db)
        _ = try RecipeRepository.saveEditedVariation(opened: opened, resolvedDetail: userEdit, in: db, now: now.addingTimeInterval(60))
      }
      try database.read { db in
        let current = try #require(try RecipeRepository.fetchDetail(recipeID: recipeID, in: db))
        let variation = try #require(current.variations.first)
        expectNoDifference(variation.name, "Renamed elsewhere")
        expectNoDifference(try current.resolved(applying: variation).detail.ingredientLines.map(\.originalText), [
          "2 cups stock", "2 teaspoons salt",
        ])
      }
    }

    @Test
    func variationPayloadMergeKeepsIndependentEditsAndWholeInsertedSteps() throws {
      let recipeID = SampleUUIDSequence.uuid(31_910)
      let sectionID = SampleUUIDSequence.uuid(31_911)
      let firstLineID = SampleUUIDSequence.uuid(31_912)
      let secondLineID = SampleUUIDSequence.uuid(31_913)
      let firstStepID = SampleUUIDSequence.uuid(31_914)
      let secondStepID = SampleUUIDSequence.uuid(31_915)
      let detail = RecipeDetailData(
        recipe: Recipe(id: recipeID, title: "Soup", dateCreated: .distantPast, dateModified: .distantPast),
        ingredientSections: [IngredientSection(id: sectionID, recipeID: recipeID, name: "Soup", sortOrder: 0)],
        ingredientLines: [
          IngredientLine(id: firstLineID, recipeID: recipeID, sectionID: sectionID, originalText: "water", sortOrder: 0),
          IngredientLine(id: secondLineID, recipeID: recipeID, sectionID: sectionID, originalText: "salt", sortOrder: 1),
        ],
        instructionSections: [InstructionSection(id: sectionID, recipeID: recipeID, name: "Cook", sortOrder: 0)],
        instructionSteps: [
          InstructionStep(id: firstStepID, recipeID: recipeID, sectionID: sectionID, text: "Heat.", sortOrder: 0),
          InstructionStep(id: secondStepID, recipeID: recipeID, sectionID: sectionID, text: "Season.", sortOrder: 1),
        ]
      )
      let opened = RecipeVariationPayload(
        ingredientOps: [.scale(RecipeIngredientReference(id: firstLineID, originalText: "water"), line: "2 cups water")],
        methodStepReplacements: [RecipeMethodStepReplacement(id: firstStepID, originalText: "Heat.", replacementText: "Warm.")]
      )
      let edited = RecipeVariationPayload(
        ingredientOps: [
          .scale(RecipeIngredientReference(id: firstLineID, originalText: "water"), line: "2 cups water"),
          .substitute(RecipeIngredientReference(id: secondLineID, originalText: "salt"), line: "pepper"),
        ],
        methodStepReplacements: [RecipeMethodStepReplacement(id: firstStepID, originalText: "Heat.", replacementText: "Warm.")],
        methodStepStructuralOps: [
          .remove(RecipeStepReference(id: secondStepID, originalText: "Season.")),
          .insert(after: RecipeStepReference(id: firstStepID, originalText: "Heat."), sectionID: sectionID, text: "Local first line\nLocal second line"),
        ]
      )
      let stored = RecipeVariationPayload(
        ingredientOps: [.substitute(RecipeIngredientReference(id: firstLineID, originalText: "water"), line: "stock")],
        methodStepReplacements: [RecipeMethodStepReplacement(id: firstStepID, originalText: "Heat.", replacementText: "Steam.")],
        methodStepStructuralOps: [
          .insert(after: RecipeStepReference(id: secondStepID, originalText: "Season."), sectionID: sectionID, text: "Remote insert"),
        ]
      )

      let merged = mergeVariationPayload(edited: edited, opened: opened, stored: stored, recipe: detail)
      #expect(merged.ingredientOps.contains(.substitute(RecipeIngredientReference(id: firstLineID, originalText: "water"), line: "stock")))
      #expect(merged.ingredientOps.contains(.substitute(RecipeIngredientReference(id: secondLineID, originalText: "salt"), line: "pepper")))
      expectNoDifference(merged.methodStepReplacements.map(\.replacementText), ["Steam."])
      #expect(merged.methodStepStructuralOps.contains(.remove(RecipeStepReference(id: secondStepID, originalText: "Season."))) )
      let inserts = merged.methodStepStructuralOps.compactMap { operation -> (UUID?, String)? in
        guard case let .insert(after, _, text) = operation else { return nil }
        return (after?.id, text)
      }
      #expect(inserts.contains(where: { $0.0 == firstStepID && $0.1 == "Local first line\nLocal second line" }))
      #expect(inserts.contains(where: { $0.0 == firstStepID && $0.1 == "Remote insert" }))
    }

  }
}
