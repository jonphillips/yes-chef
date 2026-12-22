import Dependencies
import Foundation
import Testing
import YesChefCore

extension RecipeCoreTests {
  @Suite
  struct GroceryDevicePassTests {
    @Test
    func parserMissesReachGroceriesWithoutNameFixes() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 805_000_000)
      var uuids = SampleUUIDSequence(start: 131_000)
      try database.write { db in
        let recipeID = uuids.next(), sectionID = uuids.next()
        let lines = IngredientParser.lines(from: """
          1 (2-inch) piece ginger, peeled and thinly sliced
          4 skinless, boneless chicken breasts (about 2 lb.)
          2 medium cloves garlic, minced
          6 tablespoons (90 ml) unsalted butter
          """, recipeID: recipeID, sectionID: sectionID, uuid: { uuids.next() })
        try insertRecipeFixture(recipeID: recipeID, sectionID: sectionID, title: "Dinner", lines: lines, now: now, in: db)
        #expect(try IngredientNameFix.fetchAll(db).isEmpty)
        let listID = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: { uuids.next() })
        _ = try GroceryRepository.addRecipe(recipeID: recipeID, groceryListID: listID, in: db, now: now, uuid: { uuids.next() })
        let items = try GroceryItem.where { $0.groceryListID.eq(listID) }.fetchAll(db)
        let names = Set(items.compactMap(\.canonicalName))
        #expect(names == ["ginger", "skinless boneless chicken breast", "garlic", "unsalted butter"])
        for name in ["ginger", "chicken breast", "garlic", "unsalted butter"] {
          #expect(items.contains { $0.title.localizedCaseInsensitiveContains(name) })
        }
        #expect(items.allSatisfy { $0.aisle != nil })
      }
    }

    @Test
    func promotedYogurtNamesMergeWhenAddingRecipeIngredients() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 805_000_000)
      var uuids = SampleUUIDSequence(start: 130_000)
      try database.write { db in
        let listID = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: { uuids.next() })
        for name in ["plain greek yogurt", "plain whole milk greek yogurt"] {
          let recipeID = uuids.next(), sectionID = uuids.next()
          let line = IngredientLine(id: uuids.next(), recipeID: recipeID, sectionID: sectionID,
            originalText: name, item: name, sortOrder: 0, confidence: .medium)
          try insertRecipeFixture(recipeID: recipeID, sectionID: sectionID, title: name, lines: [line], now: now, in: db)
          _ = try GroceryRepository.addRecipe(recipeID: recipeID, groceryListID: listID, in: db, now: now, uuid: { uuids.next() })
        }
        let items = try GroceryItem.where { $0.groceryListID.eq(listID) }.fetchAll(db)
        #expect(items.count == 1)
        let item = try #require(items.first)
        #expect(try GroceryItemSource.where { $0.groceryItemID.eq(item.id) }.fetchCount(db) == 2)
      }
    }

  }
}
