import Dependencies
import Foundation
import SQLiteData
import Testing
import YesChefCore

extension RecipeCoreTests {
  @Suite(.serialized, .dependencies {
    $0.context = .live
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("YesChefKitchenKnowledgeTests-\(UUID().uuidString).sqlite").path
    try $0.bootstrapDatabase(path: path, syncMode: .disabled)
  })
  struct KitchenKnowledgeTests {
    @Test
    func promotedYogurtAliasRemovesTheRedundantNameFix() async throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 900_800_000)
      try await database.write { db in
        try db.execute(sql: #"CREATE TABLE IF NOT EXISTS "sqlitedata_icloud_metadata" ("recordName" TEXT NOT NULL DEFAULT '', "zoneName" TEXT NOT NULL DEFAULT '', "ownerName" TEXT NOT NULL DEFAULT '', "userModificationTime" INTEGER NOT NULL DEFAULT 0, "recordPrimaryKey" TEXT NOT NULL, "recordType" TEXT NOT NULL, "lastKnownServerRecord" BLOB, "hasLastKnownServerRecord" INTEGER NOT NULL DEFAULT 0, "_lastKnownServerRecordAllFields" BLOB, PRIMARY KEY ("recordPrimaryKey", "recordType"))"#)
        try db.execute(sql: #"CREATE TABLE IF NOT EXISTS "sqlitedata_icloud_recordTypes" ("tableName" TEXT NOT NULL)"#)
        try db.execute(sql: "INSERT OR REPLACE INTO localDataPassState (id, version) VALUES (1, 0)")
        try IngredientNameFix.insert {
          IngredientNameFix(id: UUID(), fromName: "plain greek yogurt", toName: "plain whole milk greek yogurt", dateModified: now)
        }.execute(db)
        #expect(BuiltInKnowledge.current.aliases["plain greek yogurt"] == "plain whole milk greek yogurt")
      }
      await YesChefDataPasses.runIfNeeded(in: database)
      try await database.read { db throws in
        #expect(try IngredientNameFix.fetchAll(db).isEmpty)
      }
    }

    @Test
    func cleanupDeletesOnlyRowsCoveredByBuiltInKnowledge() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 900_800_000)
      let knowledge = BuiltInKnowledge(
        aliases: ["tomato": "tomatoes"],
        areas: ["lemon": "Produce"],
        trips: ["mint": "fresh"],
        keepers: [],
        pantryStaples: []
      )
      try database.write { db in
        try IngredientNameFix.insert {
          IngredientNameFix(id: UUID(), fromName: "tomato", toName: "tomatoes", dateModified: now)
        }.execute(db)
        try IngredientNameFix.insert {
          IngredientNameFix(id: UUID(), fromName: "mint", toName: "herb", dateModified: now)
        }.execute(db)
        try GroceryAreaAssignment.insert {
          GroceryAreaAssignment(id: UUID(), canonicalName: "lemon", area: "Produce", source: .user, dateModified: now)
        }.execute(db)
        try GroceryAreaAssignment.insert {
          GroceryAreaAssignment(id: UUID(), canonicalName: "lemon", area: "Deli", source: .user, dateModified: now)
        }.execute(db)
        try GroceryAreaAssignment.insert {
          GroceryAreaAssignment(id: UUID(), canonicalName: "lemon", area: "Deli", source: .model, dateModified: now)
        }.execute(db)
        try GroceryAreaAssignment.insert {
          GroceryAreaAssignment(id: UUID(), canonicalName: "sumac", area: "Spices", source: .model, dateModified: now)
        }.execute(db)
        try GroceryTripAssignment.insert {
          GroceryTripAssignment(id: UUID(), canonicalName: "mint", trip: .fresh, dateModified: now)
        }.execute(db)
        try GroceryTripAssignment.insert {
          GroceryTripAssignment(id: UUID(), canonicalName: "onion", trip: .fresh, dateModified: now)
        }.execute(db)

        #expect(try BuiltInKnowledgeCleanup.run(in: db, knowledge: knowledge) == 4)
        #expect(try IngredientNameFix.fetchAll(db).map(\.fromName) == ["mint"])
        #expect(try GroceryAreaAssignment.fetchAll(db).map(\.canonicalName).sorted() == ["lemon", "sumac"])
        #expect(try GroceryTripAssignment.fetchAll(db).map(\.canonicalName) == ["onion"])
      }
    }

    @Test
    func exportContainsOnlyPromotableKnowledge() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 900_800_100)
      try database.write { db in
        try IngredientNameFix.insert {
          IngredientNameFix(id: UUID(), fromName: "mint", toName: "herb", dateModified: now)
        }.execute(db)
        try IngredientNameFix.insert {
          IngredientNameFix(id: UUID(), fromName: "mint leaves", toName: "herb", dateModified: now)
        }.execute(db)
        try IngredientNameFix.insert {
          IngredientNameFix(id: UUID(), fromName: "1 tablespoon", toName: "butter", dateModified: now)
        }.execute(db)
        try GroceryAreaAssignment.insert {
          GroceryAreaAssignment(id: UUID(), canonicalName: "mint", area: "Produce", source: .user, dateModified: now)
        }.execute(db)
        try GroceryAreaAssignment.insert {
          GroceryAreaAssignment(
            id: UUID(), canonicalName: "sumac", area: "Spices", source: .model,
            dateModified: now, reviewedAt: now
          )
        }.execute(db)
        try GroceryAreaAssignment.insert {
          GroceryAreaAssignment(id: UUID(), canonicalName: "6 tablespoon", area: "Dairy", source: .user, dateModified: now)
        }.execute(db)
        try GroceryAreaAssignment.insert {
          GroceryAreaAssignment(id: UUID(), canonicalName: "guess", area: "Deli", source: .model, dateModified: now)
        }.execute(db)
        try GroceryTripAssignment.insert {
          GroceryTripAssignment(id: UUID(), canonicalName: "mint", trip: .fresh, dateModified: now)
        }.execute(db)
        try GroceryTripAssignment.insert {
          GroceryTripAssignment(id: UUID(), canonicalName: "1 ounce", trip: .fresh, dateModified: now)
        }.execute(db)
        try PantryItem.insert {
          PantryItem(id: UUID(), title: "butter", sortOrder: 0, dateCreated: now, dateModified: now)
        }.execute(db)

        let export = try KitchenKnowledgeExport.build(in: db, exportedAt: now, variant: .dev)
        #expect(export.nameFixes.map(\.from) == ["mint"])
        #expect(export.areas.map(\.name).sorted() == ["mint", "sumac"])
        #expect(export.trips.count == 1)
        #expect(export.skippedCount == 4)
        #expect(export.variant == .dev)
        let data = try export.encoded()
        let json = String(decoding: data, as: UTF8.self)
        #expect(!json.contains("butter"))
        #expect(!json.contains("guess"))
      }
    }
  }
}
