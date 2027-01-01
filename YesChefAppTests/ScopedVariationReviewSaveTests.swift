import CustomDump
import Dependencies
import Foundation
import Testing
import YesChefCore
@testable import YesChef

@Suite
@MainActor
struct ScopedVariationReviewSaveTests {
  @Test
  func savingChatReviewKeepsConcurrentBaseAndVariationChanges() async throws {
    let now = Date(timeIntervalSinceReferenceDate: 920_100_000)
    let recipeID = SampleUUIDSequence.uuid(92_100)
    let sectionID = SampleUUIDSequence.uuid(92_101)
    let firstLineID = SampleUUIDSequence.uuid(92_102)
    let secondLineID = SampleUUIDSequence.uuid(92_103)
    let variationID = SampleUUIDSequence.uuid(92_104)

    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = now
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let variation = RecipeVariation(
        id: variationID,
        recipeID: recipeID,
        name: "Original",
        sortIndex: 0,
        deltas: try RecipeVariationPayload(ingredientOps: [], methodStepReplacements: []).encodedData(),
        dateCreated: now,
        dateModified: now
      )
      try await database.write { db in
        try Recipe.insert { Recipe(id: recipeID, title: "Soup", dateCreated: now, dateModified: now) }.execute(db)
        try IngredientSection.insert { IngredientSection(id: sectionID, recipeID: recipeID, name: "Soup", sortOrder: 0) }.execute(db)
        try IngredientLine.insert {
          IngredientLine(id: firstLineID, recipeID: recipeID, sectionID: sectionID, originalText: "1 cup water", sortOrder: 0)
        }.execute(db)
        try IngredientLine.insert {
          IngredientLine(id: secondLineID, recipeID: recipeID, sectionID: sectionID, originalText: "1 teaspoon salt", sortOrder: 1)
        }.execute(db)
        try RecipeVariation.insert { variation }.execute(db)
      }

      let openedDetail = try await database.read { db in
        try #require(try RecipeRepository.fetchDetail(recipeID: recipeID, in: db))
      }
      let openedResolution = try openedDetail.resolved(applying: variation).detail
      let proposal = RecipeAdjustmentProposal(
        ingredientOps: [.substitute(RecipeIngredientReference(id: secondLineID), line: "2 teaspoons salt")]
      )
      let review = RecipeAdjustmentReviewState(
        currentDetail: openedResolution,
        proposedDetail: try proposal.proposedDetail(applyingTo: openedResolution, now: now, uuid: { UUID() }),
        proposal: proposal,
        deliberationBody: "Use a little more salt.",
        openedVariation: OpenedRecipeVariation(variation: variation, recipeDetail: openedDetail)
      )
      try await database.write { db in
        try RecipeVariation.find(variationID).update { $0.name = "Renamed elsewhere" }.execute(db)
        try IngredientLine.find(firstLineID).update { $0.originalText = "2 cups stock" }.execute(db)
      }

      let coordinator = HandoffReviewCoordinator()
      guard case .success = coordinator.saveScopedVariationButtonTapped(review) else {
        Issue.record("Expected the scoped chat review save to merge successfully.")
        return
      }
      try await database.read { db in
        let detail = try #require(try RecipeRepository.fetchDetail(recipeID: recipeID, in: db))
        let savedVariation = try #require(detail.variations.first)
        expectNoDifference(savedVariation.name, "Renamed elsewhere")
        expectNoDifference(try detail.resolved(applying: savedVariation).detail.ingredientLines.map(\.originalText), [
          "2 cups stock", "2 teaspoons salt",
        ])
      }
    }
  }
}
