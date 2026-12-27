import Dependencies
import Foundation
import Testing
import YesChefCore
@testable import YesChef

@Suite
@MainActor
struct RecipeEditorModelTests {
  @Test func savingUsesTheDraftThatWasOpened() async throws {
    try await withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = Date(timeIntervalSince1970: 100)
      $0.uuid = .incrementing
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let id = try await database.write { db in
        try RecipeRepository.save(draft: .init(title: "Soup", ingredientText: "Salt"),
          in: db, now: .now, uuid: { UUID() })
      }
      let detail = try await database.read { db in
        try #require(try RecipeRepository.fetchDetail(recipeID: id, in: db))
      }
      let model = RecipeEditorModel(recipeID: id)
      model.detailChanged(detail)
      model.draft.title = "Stew"
      try await database.write { db in
        var remote = RecipeEditorDraft(detail: detail)
        remote.favorite = true
        remote.ingredientSections[0].text += "\nPepper"
        _ = try RecipeRepository.save(draft: remote, opened: RecipeEditorDraft(detail: detail),
          in: db, now: .now, uuid: { UUID() })
      }
      #expect(await model.saveButtonTapped())
      let result = try await database.read { db in
        try #require(try RecipeRepository.fetchDetail(recipeID: id, in: db))
      }
      #expect(result.recipe.title == "Stew")
      #expect(result.recipe.favorite)
      #expect(Set(result.ingredientLines.map(\.originalText)) == ["Salt", "Pepper"])
    }
  }
}
