import CustomDump
import Dependencies
import Foundation
import SQLiteData
import Testing
@testable import YesChefCore

extension RecipeCoreTests {
  @Suite
  struct GroceryStoreAreaTests {
    @Test
    func foldsSynonymsAndTitleCasesUnknownAreas() {
      expectNoDifference(GroceryStoreArea.normalized(" vegetables "), .produce)
      expectNoDifference(GroceryStoreArea.normalized("Butcher"), .meatAndSeafood)
      expectNoDifference(GroceryStoreArea.normalized("seafood"), .meatAndSeafood)
      expectNoDifference(GroceryStoreArea.normalized("Meat & Seafood"), .meatAndSeafood)
      expectNoDifference(GroceryStoreArea.normalized("Condiments & Oils"), .condimentsAndOils)
      expectNoDifference(GroceryStoreArea.normalized("bulk bins"), .custom("Bulk Bins"))
    }

    @Test
    func canonicalTitlesAlwaysRoundTripToTheirAreas() {
      for area in GroceryStoreArea.canonicalAreas {
        expectNoDifference(GroceryStoreArea.normalized(area.title), area)
      }
    }

    @Test
    func ordersCanonicalAreasInStoreWalkOrder() {
      expectNoDifference(
        GroceryStoreArea.canonicalAreas.map(\.title),
        [
          "Produce",
          "Bakery",
          "Deli",
          "Canned & Dry",
          "Condiments & Oils",
          "Spices",
          "Baking",
          "Beverages",
          "Meat & Seafood",
          "Household",
          "Dairy",
          "Frozen",
          "Other",
        ]
      )
    }

    @Test
    func groupsUnknownAreasJustBeforeOther() {
      let listID = SampleUUIDSequence.uuid(87_001)
      let now = Date(timeIntervalSinceReferenceDate: 879_000_000)
      let rows = [
        GroceryItemRowData(
          item: GroceryItem(
            id: SampleUUIDSequence.uuid(87_002),
            groceryListID: listID,
            title: "Apples",
            aisle: "Produce",
            sortOrder: 0,
            dateCreated: now,
            dateModified: now
          )
        ),
        GroceryItemRowData(
          item: GroceryItem(
            id: SampleUUIDSequence.uuid(87_003),
            groceryListID: listID,
            title: "Grains",
            aisle: "bulk bins",
            sortOrder: 1,
            dateCreated: now,
            dateModified: now
          )
        ),
        GroceryItemRowData(
          item: GroceryItem(
            id: SampleUUIDSequence.uuid(87_004),
            groceryListID: listID,
            title: "Za'atar",
            sortOrder: 2,
            dateCreated: now,
            dateModified: now
          )
        ),
      ]

      expectNoDifference(GroceryStoreArea.sections(for: rows).map(\.title), ["Produce", "Bulk Bins", "Other"])
    }

    @Test
    func seededAreasRoundTripIntoStoreWalkSections() throws {
      let listID = SampleUUIDSequence.uuid(87_101)
      let now = Date(timeIntervalSinceReferenceDate: 879_100_000)
      let condiments = try #require(GroceryStoreArea.seed(for: "olive oil", fixes: .empty))
      let meat = try #require(GroceryStoreArea.seed(for: "salmon", fixes: .empty))
      let rows = [
        GroceryItemRowData(
          item: GroceryItem(
            id: SampleUUIDSequence.uuid(87_102),
            groceryListID: listID,
            title: "Salmon",
            aisle: meat.title,
            sortOrder: 0,
            dateCreated: now,
            dateModified: now
          )
        ),
        GroceryItemRowData(
          item: GroceryItem(
            id: SampleUUIDSequence.uuid(87_103),
            groceryListID: listID,
            title: "Olive oil",
            aisle: condiments.title,
            sortOrder: 1,
            dateCreated: now,
            dateModified: now
          )
        ),
      ]

      expectNoDifference(
        GroceryStoreArea.sections(for: rows).map(\.title),
        ["Condiments & Oils", "Meat & Seafood"]
      )
    }

    @Test
    func seedsCommonCanonicalNames() {
      expectNoDifference(GroceryStoreArea.seed(for: "avocado", fixes: .empty), .produce)
      expectNoDifference(GroceryStoreArea.seed(for: "milk", fixes: .empty), .dairy)
      expectNoDifference(GroceryStoreArea.seed(for: "chicken thighs", fixes: .empty), .meatAndSeafood)
      expectNoDifference(GroceryStoreArea.seed(for: "all-purpose flour", fixes: .empty), .baking)
    }

    @Test
    func seedsQualifiedHomeCookStaplesWithoutFalseProduceMatches() throws {
      let expectedAreas: [(String, GroceryStoreArea)] = [
        ("large white onion", .produce),
        ("garlic cloves", .produce),
        ("medium ripe tomato", .produce),
        ("dried guajillo chiles", .produce),
        ("dried ancho chiles", .produce),
        ("smoked paprika", .spices),
        ("cayenne pepper", .spices),
        ("dried thyme", .spices),
        ("Mexican oregano", .spices),
        ("garlic powder", .spices),
        ("yellow mustard", .condimentsAndOils),
        ("cider vinegar", .condimentsAndOils),
        ("liquid smoke", .condimentsAndOils),
        ("5-pound boneless pork butt roast", .meatAndSeafood),
      ]

      for (title, expectedArea) in expectedAreas {
        let canonicalName = try #require(CanonicalIngredient.baseName(title))
        expectNoDifference(GroceryStoreArea.seed(for: canonicalName, fixes: .empty), expectedArea)
      }
    }

    @Test
    func produceFallbackExcludesCompoundDepartmentWords() {
      expectNoDifference(GroceryStoreArea.seed(for: "garlic powder", fixes: .empty), .spices)
      expectNoDifference(GroceryStoreArea.seed(for: "onion powder", fixes: .empty), .spices)
      expectNoDifference(GroceryStoreArea.seed(for: "smoked paprika", fixes: .empty), .spices)
      expectNoDifference(GroceryStoreArea.seed(for: "chili powder", fixes: .empty), .spices)
      expectNoDifference(GroceryStoreArea.seed(for: "tomato paste", fixes: .empty), .cannedAndDry)
      expectNoDifference(GroceryStoreArea.seed(for: "tomato sauce", fixes: .empty), .cannedAndDry)
    }

    @Test
    func everySeedKeyIsCanonical() {
      for key in GroceryStoreArea.seedAreas.keys {
        expectNoDifference(CanonicalIngredient.baseName(key), key)
      }
      for key in BuiltInKnowledge.current.trips.keys {
        expectNoDifference(CanonicalIngredient.baseName(key), key)
      }
    }

    @Test
    func seedsAislesOnCustomInsertion() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 879_500_000)
      var uuids = SampleUUIDSequence(start: 87_100)

      try database.write { db in
        let listID = try GroceryRepository.ensureDefaultList(
          in: db,
          now: now,
          uuid: { uuids.next() }
        )
        let itemID = try GroceryRepository.addCustomItem(
          title: "Milk",
          groceryListID: listID,
          in: db,
          now: now,
          uuid: { uuids.next() }
        )

        let item = try #require(try GroceryItem.find(itemID).fetchOne(db))
        expectNoDifference(item.aisle, "Dairy")
      }
    }

    @Test
    func usesSeededAisleAndPreservesLaterUserEdit() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 880_000_000)
      let recipeID = SampleUUIDSequence.uuid(88_001)
      let sectionID = SampleUUIDSequence.uuid(88_002)
      let lineID = SampleUUIDSequence.uuid(88_003)
      var uuids = SampleUUIDSequence(start: 88_100)

      try database.write { db in
        let listID = try GroceryRepository.ensureDefaultList(
          in: db,
          now: now,
          uuid: { uuids.next() }
        )
        try insertRecipeFixture(
          recipeID: recipeID,
          sectionID: sectionID,
          title: "Chicken Dinner",
          lines: [
            IngredientLine(
              id: lineID,
              recipeID: recipeID,
              sectionID: sectionID,
              originalText: "chicken thighs",
              item: "chicken thighs",
              sortOrder: 0
            )
          ],
          now: now,
          in: db
        )

        let itemID = try GroceryRepository.addRecipe(
          recipeID: recipeID,
          groceryListID: listID,
          in: db,
          now: now,
          uuid: { uuids.next() }
        )
        let item = try #require(try GroceryItem.find(itemID[0]).fetchOne(db))
        expectNoDifference(item.aisle, "Meat & Seafood")

        var editedItem = item
        editedItem.aisle = "My Butcher"
        try GroceryItem.upsert { editedItem }.execute(db)

        try GroceryStoreAreaCache.backfill(in: db)
        let backfilledItem = try #require(try GroceryItem.find(itemID[0]).fetchOne(db))
        expectNoDifference(backfilledItem.aisle, "My Butcher")
      }
    }

    @Test
    func backfillSeedsOnlyMissingAreasAndIsIdempotent() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 880_100_000)
      let listID = SampleUUIDSequence.uuid(88_201)
      let potatoID = SampleUUIDSequence.uuid(88_202)
      let zaatarID = SampleUUIDSequence.uuid(88_203)

      try database.write { db in
        try GroceryList.insert {
          GroceryList(
            id: listID,
            title: "Shopping",
            sortOrder: 0,
            isDefault: true,
            dateCreated: now,
            dateModified: now
          )
        }
        .execute(db)
        try GroceryItem.insert {
          GroceryItem(
            id: potatoID,
            groceryListID: listID,
            title: "Potatoes",
            canonicalName: "potato",
            sortOrder: 0,
            dateCreated: now,
            dateModified: now
          )
        }
        .execute(db)
        try GroceryItem.insert {
          GroceryItem(
            id: zaatarID,
            groceryListID: listID,
            title: "Za'atar",
            canonicalName: "za'atar",
            sortOrder: 1,
            dateCreated: now,
            dateModified: now
          )
        }
        .execute(db)

        try GroceryStoreAreaCache.backfill(in: db)
        try GroceryStoreAreaCache.backfill(in: db)

        let potato = try #require(try GroceryItem.find(potatoID).fetchOne(db))
        let zaatar = try #require(try GroceryItem.find(zaatarID).fetchOne(db))
        expectNoDifference(potato.aisle, "Produce")
        expectNoDifference(zaatar.aisle, nil)
      }
    }

    @Test
    func learnedAssignmentsResolveUserThenSeedThenModelAndReconcileDuplicates() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 880_200_000)
      let listID = SampleUUIDSequence.uuid(88_301)
      let potatoID = SampleUUIDSequence.uuid(88_302)
      let misoID = SampleUUIDSequence.uuid(88_303)
      let unseededID = SampleUUIDSequence.uuid(88_304)

      try database.write { db in
        try GroceryList.insert {
          GroceryList(
            id: listID,
            title: "Shopping",
            sortOrder: 0,
            isDefault: true,
            dateCreated: now,
            dateModified: now
          )
        }
        .execute(db)
        for (id, title, canonicalName, sortOrder) in [
          (potatoID, "Potatoes", "potato", 0),
          (misoID, "Miso", "miso", 1),
          (unseededID, "Grains of Paradise", "grains of paradise", 2),
        ] {
          try GroceryItem.insert {
            GroceryItem(
              id: id,
              groceryListID: listID,
              title: title,
              canonicalName: canonicalName,
              sortOrder: sortOrder,
              dateCreated: now,
              dateModified: now
            )
          }
          .execute(db)
        }
        for assignment in [
          GroceryAreaAssignment(
            id: SampleUUIDSequence.uuid(88_310),
            canonicalName: "potato",
            area: "Spices",
            source: .model,
            dateModified: now
          ),
          GroceryAreaAssignment(
            id: SampleUUIDSequence.uuid(88_311),
            canonicalName: "potato",
            area: "My Produce Room",
            source: .user,
            dateModified: now
          ),
          GroceryAreaAssignment(
            id: SampleUUIDSequence.uuid(88_312),
            canonicalName: "miso",
            area: "Frozen",
            source: .model,
            dateModified: now
          ),
          GroceryAreaAssignment(
            id: SampleUUIDSequence.uuid(88_313),
            canonicalName: "miso",
            area: "Canned & Dry",
            source: .model,
            dateModified: now.addingTimeInterval(1)
          ),
        ] {
          try GroceryAreaAssignment.insert { assignment }.execute(db)
        }

        try GroceryStoreAreaCache.backfill(in: db)

        let items = try GroceryItem.fetchAll(db)
        expectNoDifference(items.first(where: { $0.id == potatoID })?.aisle, "My Produce Room")
        expectNoDifference(items.first(where: { $0.id == misoID })?.aisle, "Canned & Dry")
        expectNoDifference(items.first(where: { $0.id == unseededID })?.aisle, nil)
        expectNoDifference(
          try GroceryStoreAreaCache.uncategorizedCanonicalNames(in: db),
          ["grains of paradise"]
        )
      }
    }

    @Test
    func classificationAutoPromotesOnceAndUserCorrectionPersistsAcrossNewItems() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 880_300_000)
      let correctedAt = now.addingTimeInterval(1)
      let listID = SampleUUIDSequence.uuid(88_401)
      let firstHarissaID = SampleUUIDSequence.uuid(88_402)
      let secondHarissaID = SampleUUIDSequence.uuid(88_403)

      try database.write { db in
        try GroceryList.insert {
          GroceryList(
            id: listID,
            title: "Shopping",
            sortOrder: 0,
            isDefault: true,
            dateCreated: now,
            dateModified: now
          )
        }
        .execute(db)
        try GroceryItem.insert {
          GroceryItem(
            id: firstHarissaID,
            groceryListID: listID,
            title: "Harissa",
            canonicalName: "harissa",
            sortOrder: 0,
            dateCreated: now,
            dateModified: now
          )
        }
        .execute(db)

        try GroceryStoreAreaCache.applyClassified(
          ["harissa": .condimentsAndOils],
          in: db,
          now: now,
          uuid: { SampleUUIDSequence.uuid(88_404) }
        )
        expectNoDifference(
          try GroceryStoreAreaCache.uncategorizedCanonicalNames(in: db),
          []
        )

        try GroceryStoreAreaCache.applyUserCorrection(
          canonicalName: "harissa",
          area: "International Market",
          in: db,
          now: correctedAt,
          uuid: { SampleUUIDSequence.uuid(88_405) }
        )
        try GroceryStoreAreaCache.applyUserCorrection(
          canonicalName: "harissa",
          area: "International Market",
          in: db,
          now: correctedAt.addingTimeInterval(1),
          uuid: { SampleUUIDSequence.uuid(88_406) }
        )
        try GroceryItem.insert {
          GroceryItem(
            id: secondHarissaID,
            groceryListID: listID,
            title: "Harissa paste",
            canonicalName: "harissa",
            sortOrder: 1,
            dateCreated: correctedAt,
            dateModified: correctedAt
          )
        }
        .execute(db)
        try GroceryStoreAreaCache.backfill(in: db)

        let assignments = try GroceryAreaAssignment.fetchAll(db)
        #expect(assignments.count == 1)
        let assignment = try #require(assignments.first)
        expectNoDifference(assignment.canonicalName, "harissa")
        expectNoDifference(assignment.area, "International Market")
        expectNoDifference(assignment.source, .user)
        expectNoDifference(assignment.dateModified, correctedAt)
        expectNoDifference(
          try GroceryItem.find(secondHarissaID).fetchOne(db)?.aisle,
          "International Market"
        )
      }
    }
  }
}
