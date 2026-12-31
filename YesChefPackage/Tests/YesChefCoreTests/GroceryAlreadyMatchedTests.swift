import Dependencies
import Foundation
import SQLiteData
import Testing
import YesChefCore

extension RecipeCoreTests {
  @Suite
  struct GroceryAlreadyMatchedTests {
    @Test
    func amountsRoundTripAndAddCompatibleParts() {
      func amount(_ text: String?, _ unit: String? = nil) -> GroceryAmount {
        GroceryAmount(quantity: nil, quantityText: text, unit: unit)
      }
      let combined = amount("1").adding(amount("½", "cup")).adding(amount("2", "tablespoons"))
      #expect(combined.stored.quantity == nil)
      #expect(combined.stored.unit == nil)
      #expect(combined.stored.quantityText == "⅝ cup + 1")
      #expect(amount(combined.stored.quantityText).parts == amount("⅝", "cup").adding(amount("1")).parts)
      for text in ["½ cup + 1", "1½ cups", "2–3", "a few", "1.5"] {
        let value = amount(text)
        let stored = value.stored
        #expect(GroceryAmount(quantity: stored.quantity, quantityText: stored.quantityText, unit: stored.unit) == value)
      }
      #expect(amount("1.5", "cup").parts == [.measure(Measure(quantity: 1.5, unit: "cup"))])
      #expect(amount(nil, "cup").parts.isEmpty)
    }

    @Test
    func sortsMatchesAndCombinesWithoutTeachingAFix() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 910_000_000)
      var ids = SampleUUIDSequence(start: 96_000)
      try database.write { db in
        let list = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: { ids.next() })
        let titles = ["large red onion", "radishes", "thinly sliced red onion", "medium shallots", "finely chopped shallots"]
        var items: [GroceryItem.ID] = []
        for (index, title) in titles.enumerated() {
          let id = ids.next()
          items.append(id)
          try GroceryItem.insert {
            GroceryItem(
              id: id, groceryListID: list, title: title, canonicalName: CanonicalIngredient.baseName(title),
              quantity: index == 2 ? 0.5 : 1, quantityText: index == 2 ? "½" : "1",
              unit: index == 2 ? "cup" : nil, aisle: index == 2 ? "Produce" : "Other",
              sortOrder: index, dateCreated: now, dateModified: now
            )
          }.execute(db)
          try GroceryItemSource.insert {
            GroceryItemSource(
              id: ids.next(), groceryItemID: id, origin: .custom,
              ingredientText: index == 2 ? "½ cup thinly sliced red onion" : "1 " + title, dateCreated: now
            )
          }.execute(db)
        }
        let rows = try GroceryItemListRequest().fetch(db)
        let onionIndices = rows.indices.filter { [items[0], items[2]].contains(rows[$0].id) }
        let shallotIndices = rows.indices.filter { [items[3], items[4]].contains(rows[$0].id) }
        #expect(onionIndices.count == 2 && onionIndices[1] == onionIndices[0] + 1)
        #expect(shallotIndices.count == 2 && shallotIndices[1] == shallotIndices[0] + 1)
        let fixes = try IngredientNameFixes.load(in: db)
        #expect(GrocerySameAsCandidates.alreadyMatched(for: items[0], from: rows, fixes: fixes).map(\.id) == [items[2]])
        #expect(!GrocerySameAsCandidates.rows(for: items[0], from: rows, fixes: fixes).contains { $0.id == items[2] })
        try GroceryRepository.combine(itemID: items[0], targetItemID: items[2], in: db, now: now)
        let combined = try #require(try GroceryItem.find(items[2]).fetchOne(db))
        #expect(combined.title == "red onion")
        #expect(combined.quantityText == "½ cup + 1")
        #expect(combined.quantity == nil && combined.unit == nil)
        #expect(combined.aisle == "Produce")
        #expect(try GroceryItem.find(items[0]).fetchOne(db) == nil)
        let sources = try GroceryItemSource.where { $0.groceryItemID.eq(items[2]) }.fetchAll(db)
        #expect(sources.count == 2)
        #expect(try IngredientNameFix.fetchAll(db).isEmpty)
        let countSource = try #require(sources.first { $0.ingredientText == "1 large red onion" })
        try GroceryRepository.deleteSource(sourceID: countSource.id, in: db, now: now)
        let remaining = try #require(try GroceryItem.find(items[2]).fetchOne(db))
        #expect(remaining.quantity == 0.5 && remaining.unit == "cup")
      }
    }

    @Test
    func combinedItemsAcceptLaterConsolidationAndKeepAmountOnEdit() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 910_000_100)
      var ids = SampleUUIDSequence(start: 96_100)
      try database.write { db in
        let list = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: { ids.next() })
        let first = ids.next()
        let second = ids.next()
        let third = ids.next()
        for (id, quantity, text, unit) in [
          (first, 1.0 as Double?, "1", nil as String?),
          (second, 0.5 as Double?, "½", "cup"),
          (third, 2.0 as Double?, "2", "tablespoons"),
        ] {
          try GroceryItem.insert {
            GroceryItem(
              id: id, groceryListID: list, title: "red onion", canonicalName: "red onion",
              quantity: quantity, quantityText: text, unit: unit, sortOrder: id == second ? 0 : 1,
              dateCreated: now, dateModified: now
            )
          }.execute(db)
        }
        #expect(try GroceryRepository.consolidate(listID: list, in: db, now: now) == 1)
        try GroceryRepository.combine(itemID: first, targetItemID: second, in: db, now: now)
        _ = try GroceryRepository.consolidate(listID: list, in: db, now: now)
        let item = try #require(try GroceryItem.find(second).fetchOne(db))
        #expect(item.quantityText == "⅝ cup + 1")
        try GroceryRepository.updateItem(
          opened: try #require(try GroceryItem.find(second).fetchOne(db)),
          title: item.title,
          quantityText: item.quantityText,
          unit: item.unit,
          aisle: "Produce",
          notes: "For soup",
          in: db,
          now: now,
          uuid: { ids.next() }
        )
        let edited = try #require(try GroceryItem.find(second).fetchOne(db))
        #expect(edited.quantityText == "⅝ cup + 1")
      }
    }
  }
}
