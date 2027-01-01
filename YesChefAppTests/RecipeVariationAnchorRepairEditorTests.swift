import CustomDump
import Dependencies
import Foundation
import Testing
import YesChefCore
@testable import YesChef

@Suite
@MainActor
struct RecipeVariationAnchorRepairEditorTests {
  @Test
  func editorRepairsAnAnchorAndRefreshesItsResolvedDetail() async throws {
    let now = Date(timeIntervalSinceReferenceDate: 910_500_000)
    let recipeID = SampleUUIDSequence.uuid(91_700)
    let sectionID = SampleUUIDSequence.uuid(91_701)
    let ingredientID = SampleUUIDSequence.uuid(91_702)
    let secondIngredientID = SampleUUIDSequence.uuid(91_705)
    let variationID = SampleUUIDSequence.uuid(91_703)
    let missingIngredientID = SampleUUIDSequence.uuid(91_704)
    let instructionSectionID = SampleUUIDSequence.uuid(91_706)
    let stepID = SampleUUIDSequence.uuid(91_707)

    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = now
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let deltas = try RecipeVariationPayload(
        ingredientOps: [
          .substitute(
            RecipeIngredientReference(id: missingIngredientID, originalText: "1 tablespoon old lemon juice"),
            line: "2 tablespoons lime juice"
          )
        ],
        methodStepReplacements: []
      )
      .encodedData()
      try await database.write { db in
        try Recipe.insert {
          Recipe(id: recipeID, title: "Pasta", dateCreated: now, dateModified: now)
        }
        .execute(db)
        try IngredientSection.insert {
          IngredientSection(id: sectionID, recipeID: recipeID, sortOrder: 0)
        }
        .execute(db)
        try IngredientLine.insert {
          IngredientLine(
            id: ingredientID,
            recipeID: recipeID,
            sectionID: sectionID,
            originalText: "1 tablespoon lemon juice",
            sortOrder: 0
          )
        }
        .execute(db)
        try IngredientLine.insert {
          IngredientLine(
            id: secondIngredientID,
            recipeID: recipeID,
            sectionID: sectionID,
            originalText: "1 teaspoon salt",
            sortOrder: 1
          )
        }
        .execute(db)
        try InstructionSection.insert {
          InstructionSection(id: instructionSectionID, recipeID: recipeID, sortOrder: 0)
        }
        .execute(db)
        try InstructionStep.insert {
          InstructionStep(id: stepID, recipeID: recipeID, sectionID: instructionSectionID, text: "Toss.", sortOrder: 0)
        }
        .execute(db)
        try RecipeVariation.insert {
          RecipeVariation(
            id: variationID,
            recipeID: recipeID,
            name: "Lime",
            sortIndex: 0,
            deltas: deltas,
            dateCreated: now,
            dateModified: now
          )
        }
        .execute(db)
      }

      let model = RecipeVariationEditorModel(recipeID: recipeID, variationID: variationID)
      try await model.$baseDetail.load()
      model.baseDetailChanged(model.baseDetail)
      let repairItem = try #require(model.repairItems.first)
      expectNoDifference(model.unresolvedAnchors, [.ingredient("1 tablespoon old lemon juice")])

      try await database.write { db in
        try RecipeVariation.find(variationID).update { $0.name = "Remote Lime" }.execute(db)
        try IngredientLine.find(secondIngredientID).update { $0.originalText = "1 tablespoon salt" }.execute(db)
      }

      #expect(!model.canEditRows)
      let locked = model.resolvedDetail
      model.ingredientLineText(secondIngredientID).wrappedValue = "typed before the repair"
      model.addIngredientLine(to: sectionID)
      model.removeIngredientLine(secondIngredientID)
      model.instructionStepText(stepID).wrappedValue = "typed before the repair"
      model.addInstructionStep(to: instructionSectionID)
      model.removeInstructionStep(stepID)
      expectNoDifference(model.resolvedDetail, locked)

      await model.repairAnchor(repairItem, reanchoringTo: ingredientID)

      #expect(model.canEditRows)
      expectNoDifference(model.repairItems, [])
      expectNoDifference(model.unresolvedAnchors, [])
      expectNoDifference(model.resolvedDetail?.ingredientLines.map(\.originalText), [
        "2 tablespoons lime juice", "1 tablespoon salt",
      ])

      model.ingredientLineText(ingredientID).wrappedValue = "3 tablespoons lime juice"
      model.ingredientLineText(secondIngredientID).wrappedValue = "2 teaspoons salt"
      model.instructionStepText(stepID).wrappedValue = "Toss well."
      let saveResult = await model.saveButtonTapped()
      #expect(saveResult == .saved, "Got \(saveResult): \(model.errorMessage ?? "no error message")")
      guard saveResult == .saved else {
        Issue.record("Unexpected save result: \(saveResult); \(model.errorMessage ?? "no error message")")
        return
      }
      let saved = try await database.read { db in
        try #require(try RecipeVariation.find(variationID).fetchOne(db))
      }
      expectNoDifference(saved.name, "Remote Lime")
      let savedDetail = try await database.read { db in
        try #require(try RecipeDetailRequest(recipeID: recipeID).fetch(db))
      }
      expectNoDifference(try savedDetail.resolved(applying: saved).detail.ingredientLines.map(\.originalText), [
        "3 tablespoons lime juice", "2 teaspoons salt",
      ])
      expectNoDifference(try savedDetail.resolved(applying: saved).detail.instructionSteps.map(\.text), ["Toss well."])
    }
  }

  @Test
  func savingKeepsWhatAnotherDeviceChangedWhileTheEditorWasOpen() async throws {
    let now = Date(timeIntervalSinceReferenceDate: 910_600_000)
    let recipeID = SampleUUIDSequence.uuid(91_800)
    let sectionID = SampleUUIDSequence.uuid(91_801)
    let eggID = SampleUUIDSequence.uuid(91_802)
    let milkID = SampleUUIDSequence.uuid(91_803)
    let variationID = SampleUUIDSequence.uuid(91_804)

    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = now
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let deltas = try RecipeVariationPayload(ingredientOps: [], methodStepReplacements: []).encodedData()
      try await database.write { db in
        try Recipe.insert { Recipe(id: recipeID, title: "Pancakes", dateCreated: now, dateModified: now) }.execute(db)
        try IngredientSection.insert { IngredientSection(id: sectionID, recipeID: recipeID, sortOrder: 0) }.execute(db)
        for (order, line) in [(eggID, "1 egg"), (milkID, "1 cup milk")].enumerated() {
          try IngredientLine.insert {
            IngredientLine(id: line.0, recipeID: recipeID, sectionID: sectionID, originalText: line.1, sortOrder: order)
          }
          .execute(db)
        }
        try RecipeVariation.insert {
          RecipeVariation(
            id: variationID, recipeID: recipeID, name: "Oat", sortIndex: 0, deltas: deltas,
            dateCreated: now, dateModified: now
          )
        }
        .execute(db)
      }

      let model = RecipeVariationEditorModel(recipeID: recipeID, variationID: variationID)
      try await model.$baseDetail.load()
      model.baseDetailChanged(model.baseDetail)
      try await database.write { db in
        try IngredientLine.find(eggID).update { $0.originalText = "2 eggs" }.execute(db)
        try RecipeRepository.renameVariation(variationID, to: "Renamed elsewhere", in: db, now: now)
      }
      try await model.$baseDetail.load()
      model.baseDetailChanged(model.baseDetail)
      model.ingredientLineText(milkID).wrappedValue = "1 cup oat milk"
      let result = await model.saveButtonTapped()
      expectNoDifference(result, .saved)

      let detail = try #require(try await database.read { db in try RecipeDetailRequest(recipeID: recipeID).fetch(db) })
      let saved = try #require(detail.variations.first)
      expectNoDifference(saved.name, "Renamed elsewhere")
      expectNoDifference(
        try detail.resolved(applying: saved).detail.ingredientLines.map(\.originalText), ["2 eggs", "1 cup oat milk"]
      )
    }
  }
}
