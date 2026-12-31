import Dependencies
import Foundation
import SQLiteData
import Testing
import YesChefCore

extension RecipeCoreTests {
  @Suite
  struct GroceryCombineRegressionTests {
    @Test
    func typedSharesSurviveMovingAndRemovingRecipe() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 911_000_000)
      var ids = SampleUUIDSequence(start: 97_000)
      try database.write { db in
        let list = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: { ids.next() })
        for (text, unit, expected) in [
          ("2", nil as String?, "2"),
          ("a few", nil, "a few"),
          ("2", "scoops", "2"),
        ] {
          let title = "peanut butter"
          let typed = try GroceryRepository.addCustomItem(
            title: title, quantityText: text, unit: unit, groceryListID: list,
            in: db, now: now, uuid: { ids.next() }
          )
          let recipeID = ids.next()
          let sectionID = ids.next()
          let line = IngredientLine(
            id: ids.next(), recipeID: recipeID, sectionID: sectionID,
            originalText: "½ cup peanut butter", quantity: 0.5, quantityText: "½",
            unit: "cup", item: title, sortOrder: 0
          )
          try insertRecipeFixture(
            recipeID: recipeID, sectionID: sectionID, title: "Satay", lines: [line], now: now, in: db
          )
          let generated = try #require(try GroceryRepository.addRecipe(
            recipeID: recipeID, groceryListID: list, in: db, now: now, uuid: { ids.next() }
          ).first)
          let source = try #require(try GroceryItemSource.where { $0.groceryItemID.eq(generated) }.fetchOne(db))
          try GroceryRepository.combine(itemID: typed, targetItemID: generated, in: db, now: now)
          try GroceryRepository.deleteSource(sourceID: source.id, in: db, now: now)
          let remaining = try #require(try GroceryItem.find(generated).fetchOne(db))
          #expect(remaining.quantityText == expected)
          #expect(remaining.unit == unit)
          try GroceryItem.find(generated).delete().execute(db)
        }
      }
    }

    @Test
    func laterRecipeAndMovedItemsPreferCombinedRow() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 911_000_100)
      var ids = SampleUUIDSequence(start: 97_100)
      try database.write { db in
        let list = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: { ids.next() })
        let other = try GroceryRepository.addList(title: "Other", in: db, now: now, uuid: { ids.next() })
        func insert(_ quantity: Double?, _ text: String, _ unit: String?, _ order: Int, list: GroceryList.ID) throws -> UUID {
          let id = ids.next()
          try GroceryItem.insert {
            GroceryItem(
              id: id, groceryListID: list, title: "onion", canonicalName: "onion",
              quantity: quantity, quantityText: text, unit: unit, sortOrder: order, dateCreated: now, dateModified: now
            )
          }.execute(db)
          return id
        }
        let older = try insert(50, "50", "g", 0, list: list)
        let combined = try insert(nil, "½ cup + 1", nil, 1, list: list)
        let moved = try insert(20, "20", "g", 0, list: other)
        #expect(try GroceryRepository.moveItems([moved], toListID: list, in: db, now: now) == 1)
        #expect(try GroceryItem.find(older).fetchOne(db)?.quantity == 50)
        #expect(try GroceryItem.find(combined).fetchOne(db)?.quantityText == "½ cup + 20 g + 1")
        let recipeID = ids.next()
        let sectionID = ids.next()
        let line = IngredientLine(
          id: ids.next(), recipeID: recipeID, sectionID: sectionID, originalText: "10 g onion",
          quantity: 10, quantityText: "10", unit: "g", item: "onion", sortOrder: 0
        )
        try insertRecipeFixture(recipeID: recipeID, sectionID: sectionID, title: "Soup", lines: [line], now: now, in: db)
        let added = try GroceryRepository.addRecipe(
          recipeID: recipeID, groceryListID: list, in: db, now: now, uuid: { ids.next() }
        )
        #expect(added == [combined])
        #expect(try GroceryItem.find(combined).fetchOne(db)?.quantityText == "½ cup + 30 g + 1")
        #expect(try GroceryRepository.consolidate(listID: list, in: db, now: now) == 1)
        #expect(try GroceryItem.find(combined).fetchOne(db)?.quantityText == "½ cup + 80 g + 1")
      }
    }

    @Test
    func combineGuardsAndCompatibleAmounts() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 911_000_200)
      var ids = SampleUUIDSequence(start: 97_200)
      try database.write { db in
        let list = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: { ids.next() })
        let other = try GroceryRepository.addList(title: "Other", in: db, now: now, uuid: { ids.next() })
        let items = [
          GroceryItem(id: ids.next(), groceryListID: list, title: "onion", canonicalName: "onion",
            quantity: 1, unit: "cup", sortOrder: 0, dateCreated: now, dateModified: now),
          GroceryItem(id: ids.next(), groceryListID: list, title: "onion", canonicalName: "onion",
            quantity: 2, unit: "tablespoons", sortOrder: 1, dateCreated: now, dateModified: now),
          GroceryItem(id: ids.next(), groceryListID: list, title: "onion", canonicalName: "onion",
            isPurchased: true, sortOrder: 2, dateCreated: now, dateModified: now),
          GroceryItem(id: ids.next(), groceryListID: other, title: "onion", canonicalName: "onion",
            sortOrder: 0, dateCreated: now, dateModified: now),
          GroceryItem(id: ids.next(), groceryListID: list, title: "carrot", canonicalName: "carrot",
            sortOrder: 3, dateCreated: now, dateModified: now),
        ]
        for item in items { try GroceryItem.insert { item }.execute(db) }
        for invalid in items[2...] {
          try GroceryRepository.combine(itemID: invalid.id, targetItemID: items[0].id, in: db, now: now)
          #expect(try GroceryItem.find(invalid.id).fetchOne(db) == invalid)
        }
        try GroceryRepository.combine(itemID: items[1].id, targetItemID: items[0].id, in: db, now: now)
        let survivor = try #require(try GroceryItem.find(items[0].id).fetchOne(db))
        #expect(survivor.title == "onion")
        #expect(survivor.quantity == 1.125 && survivor.unit == "cup")
      }
    }

    @Test
    func editsPreserveMeasuredQuantityAndSavedFixChangesSort() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 911_000_300)
      var ids = SampleUUIDSequence(start: 97_300)
      try database.write { db in
        let list = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: { ids.next() })
        let measured = ids.next()
        let alias = ids.next()
        let carrot = ids.next()
        for (id, title) in [(measured, "onion"), (alias, "zeta"), (carrot, "carrot")] {
          try GroceryItem.insert {
            GroceryItem(id: id, groceryListID: list, title: title, canonicalName: title,
              quantity: 1, quantityText: "1", unit: "cup", sortOrder: 0, dateCreated: now, dateModified: now)
          }.execute(db)
        }
        _ = try IngredientNameFixRepository.save(from: "zeta", to: "onion", in: db, now: now)
        let rows = try GroceryItemListRequest().fetch(db)
        #expect(rows.map(\.id) == [carrot, measured, alias])
        try GroceryRepository.updateItem(
          opened: try #require(try GroceryItem.find(measured).fetchOne(db)),
          title: "onion",
          quantityText: "1",
          unit: "cup",
          aisle: "Produce",
          notes: nil,
          in: db,
          now: now,
          uuid: { ids.next() }
        )
        #expect(try GroceryItem.find(measured).fetchOne(db)?.quantity == 1)
        let recipeID = ids.next()
        let sectionID = ids.next()
        let line = IngredientLine(id: ids.next(), recipeID: recipeID, sectionID: sectionID,
          originalText: "1 cup onion", quantity: 1, quantityText: "1", unit: "cup", item: "onion", sortOrder: 0)
        try insertRecipeFixture(recipeID: recipeID, sectionID: sectionID, title: "Soup", lines: [line], now: now, in: db)
        _ = try GroceryRepository.addRecipe(recipeID: recipeID, groceryListID: list, in: db, now: now, uuid: { ids.next() })
        #expect(try GroceryItem.find(measured).fetchOne(db)?.quantity == 2)
        try GroceryRepository.updateItem(
          opened: try #require(try GroceryItem.find(measured).fetchOne(db)),
          title: "onion",
          quantityText: "3",
          unit: "cup",
          aisle: "Produce",
          notes: nil,
          in: db,
          now: now,
          uuid: { ids.next() }
        )
        #expect(try GroceryItem.find(measured).fetchOne(db)?.quantity == nil)
      }
    }

    @Test
    func removingNeighborKeepsRangeUpperBound() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 911_000_400)
      var ids = SampleUUIDSequence(start: 97_400)
      try database.write { db in
        let list = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: { ids.next() })
        var itemID: UUID?
        var sources: [GroceryItemSource] = []
        for (text, quantity) in [("2–3 cups onion", 2.0), ("1 cup onion", 1.0)] {
          let recipeID = ids.next()
          let sectionID = ids.next()
          let line = IngredientLine(id: ids.next(), recipeID: recipeID, sectionID: sectionID,
            originalText: text, quantity: quantity, quantityText: String(Int(quantity)),
            unit: "cup", item: "onion", sortOrder: 0)
          try insertRecipeFixture(recipeID: recipeID, sectionID: sectionID, title: text, lines: [line], now: now, in: db)
          itemID = try GroceryRepository.addRecipe(
            recipeID: recipeID, groceryListID: list, in: db, now: now, uuid: { ids.next() }
          ).first
        }
        let id = try #require(itemID)
        sources = try GroceryItemSource.where { $0.groceryItemID.eq(id) }.fetchAll(db)
        let neighbor = try #require(sources.first { $0.ingredientText == "1 cup onion" })
        try GroceryRepository.deleteSource(sourceID: neighbor.id, in: db, now: now)
        #expect(try GroceryItem.find(id).fetchOne(db)?.quantity == 3)
      }
    }

    @Test
    func typedShareKeepsOnlyARealAmount() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 911_000_500)
      var ids = SampleUUIDSequence(start: 97_500)
      try database.write { db in
        let list = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: { ids.next() })
        for (title, quantity, renamed, expected) in [
          ("large red onion", nil as String?, nil as String?, nil as String?),
          ("thinly sliced red onion", nil, nil, nil),
          ("large red onions", "2", nil, "2"),
          ("red onions", "a few", nil, "a few"),
          ("red onions", "2", "shallots", "2"),
        ] {
          let typed = try GroceryRepository.addCustomItem(
            title: title, quantityText: quantity, groceryListID: list, in: db, now: now, uuid: { ids.next() }
          )
          let recipeID = ids.next()
          let sectionID = ids.next()
          let line = IngredientLine(id: ids.next(), recipeID: recipeID, sectionID: sectionID,
            originalText: "½ cup red onion", quantity: 0.5, quantityText: "½", unit: "cup", item: "red onion", sortOrder: 0)
          try insertRecipeFixture(recipeID: recipeID, sectionID: sectionID, title: "Salsa", lines: [line], now: now, in: db)
          let generated = try #require(try GroceryRepository.addRecipe(
            recipeID: recipeID, groceryListID: list, in: db, now: now, uuid: { ids.next() }
          ).first)
          let source = try #require(try GroceryItemSource.where { $0.groceryItemID.eq(generated) }.fetchOne(db))
          try GroceryRepository.combine(itemID: typed, targetItemID: generated, in: db, now: now)
          if let renamed {
            let combined = try #require(try GroceryItem.find(generated).fetchOne(db))
            try GroceryRepository.updateItem(
              opened: try #require(try GroceryItem.find(generated).fetchOne(db)),
              title: renamed,
              quantityText: combined.quantityText,
              unit: combined.unit,
              aisle: combined.aisle,
              notes: nil,
              in: db,
              now: now,
              uuid: { ids.next() }
            )
          }
          try GroceryRepository.deleteSource(sourceID: source.id, in: db, now: now)
          #expect(try GroceryItem.find(generated).fetchOne(db)?.quantityText == expected)
          try GroceryItem.find(generated).delete().execute(db)
        }
      }
    }

    @Test
    func oneConsolidateJoinsEveryTwinToACombinedItemBelowThem() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 911_000_600)
      var ids = SampleUUIDSequence(start: 97_600)
      let (other, combined, before) = try database.write { db in
        let list = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: { ids.next() })
        let other = try GroceryRepository.addList(title: "Other", in: db, now: now, uuid: { ids.next() })
        let combined = ids.next()
        for (order, item) in [
          (ids.next(), 50.0 as Double?, "50", "g" as String?), (ids.next(), 1, "1", "cup"), (combined, nil, "½ cup + 1", nil),
        ].enumerated() {
          try GroceryItem.insert {
            GroceryItem(id: item.0, groceryListID: list, title: "onion", canonicalName: "onion",
              quantity: item.1, quantityText: item.2, unit: item.3, sortOrder: order, dateCreated: now, dateModified: now)
          }.execute(db)
        }
        let before = try GroceryItem.fetchAll(db)
        #expect(try GroceryRepository.consolidate(listID: list, in: db, now: now) == 2)
        #expect(try GroceryItem.fetchAll(db).map(\.id) == [combined])
        #expect(try GroceryItem.find(combined).fetchOne(db)?.quantityText == "1 ½ cup + 50 g + 1")

        try GroceryItem.find(combined).delete().execute(db)
        return (other, combined, before)
      }
      try database.write { db in
        for item in before { try GroceryItem.insert { item }.execute(db) }
        #expect(try GroceryRepository.moveItems(Set(before.map(\.id)), toListID: other, in: db, now: now) == 2)
        #expect(try GroceryItem.fetchAll(db).map(\.id) == [combined])
      }
    }

    @Test
    func combinedAmountsReadClearly() {
      func amount(_ quantity: Double, _ unit: String?) -> GroceryAmount {
        GroceryAmount(quantity: quantity, quantityText: nil, unit: unit)
      }
      let cups = amount(1.0 / 3, "cup").adding(amount(2, "tablespoons")).adding(amount(1, nil))
      #expect(cups.stored.quantityText == "0.46 cup + 1")
      let grams = amount(1_234.567, "g").adding(amount(1, nil))
      #expect(grams.stored.quantityText == "1234.57 g + 1")
      #expect(GroceryAmount(quantity: nil, quantityText: grams.stored.quantityText, unit: nil).parts
        == [.measure(Measure(quantity: 1_234.57, unit: "g")), .measure(Measure(quantity: 1))])
    }

    @Test
    func storedAmountsKeepPrecisionAndRejectNonfiniteNumbers() {
      let decimal = GroceryAmount(quantity: 0.3, quantityText: nil, unit: "cup")
        .adding(GroceryAmount(quantity: 1, quantityText: nil, unit: nil))
      let stored = decimal.stored
      let reread = GroceryAmount(quantity: stored.quantity, quantityText: stored.quantityText, unit: stored.unit)
      #expect(reread == decimal)
      #expect(GroceryAmount(quantity: nil, quantityText: "NaN", unit: nil).stored.quantityText == "NaN")
      #expect(GroceryAmount(quantity: .nan, quantityText: "NaN", unit: nil).stored.quantity == nil)
    }
  }
}
