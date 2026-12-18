import Foundation
import GRDB
import Testing
import YesChefCore

struct CookbookFoundationTests {
  @Test func serveWithEditMigrationPreservesExistingRows() throws {
    let database = try DatabaseQueue()
    let migrator = YesChefSchema.migrator()
    try migrator.migrate(database, upTo: "Create calendar prep steps and planning handoff ranges")
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let recipeID = UUID(), rowID = UUID()
    try database.write { db in
      try Recipe.insert { Recipe(id: recipeID, title: "Soup", dateCreated: now, dateModified: now) }.execute(db)
      try db.execute(sql: """
        INSERT INTO recipeServeWith (id, recipeID, title, note, sortOrder, provenance, dateCreated, dateModified)
        SELECT ?, id, 'Bread', 'Warm', 5, 'model', '2026-01-01 00:00:00.000', '2026-01-01 00:00:00.000' FROM recipes
        """, arguments: [rowID.uuidString.lowercased()])
    }
    try migrator.migrate(database)
    try database.read { db in
      let row = try #require(try RecipeServeWith.find(rowID).fetchOne(db))
      #expect(row.recipeID == recipeID && row.title == "Bread" && row.note == "Warm")
      #expect(row.sortOrder == 5 && row.provenance == .model && row.editedAt == nil)
    }
  }

  @Test func migrationIdentifiersMatchShippedOrder() {
    #expect(YesChefSchema.migrator().migrations == [
      "Create MVP recipe library schema",
      "Add library placement and category hierarchy",
      "Loosen category parent reference for CloudKit sync",
      "Create meal calendar schema",
      "Create menu schema",
      "Create grocery schema",
      "Create pantry schema",
      "Create recipe import ref schema",
      "Add recipe make-ahead field",
      "Add per-placement recipe scale",
      "Add recipe enrichment and ingredient substitutions",
      "Add pantry policy and cached canonical names",
      "Add menu prep plan",
      "Add recipe cover photo pointer",
      "Create local chat persistence",
      "Remove ingredient substitutions",
      "Create synced AI settings",
      "Create workbench schema",
      "Create workbench log",
      "Create recipe variations",
      "Add reader feedback curation preference",
      "Add capture to note preference",
      "Add local chat response continuity",
      "Backfill grocery store areas",
      "Create local AI handoffs",
      "Add external ChatGPT project to menus",
      "Create synced learnings",
      "Add sparse learning ordering",
      "Move menu prep plans into editable step rows",
      "Add typed workbench experiment fields",
      "Create recipe deliberation log",
      "Remove legacy menu prep plan BLOB",
      "Add local chat message tier provenance",
      "Add day scope to local AI handoffs",
      "Add workbench completion date",
      "Create workbench references",
      "Move recipe Serve With into editable rows",
      "Add regenerate intent to local AI handoffs",
      "Add color to categories",
      "Create synced category seed state",
      "Create synced category seed tombstones",
      "Promote category namespaces to facets",
      "Add variation scope to local AI handoffs",
      "Backfill captureKind column on workbench references",
      "Reconcile late-added workbench references columns",
      "Drop orphaned kind column from workbench references",
      "Drop all non-model columns from workbench references",
      "Create learned grocery area assignments",
      "Create related recipe edges",
      "Add review timestamp to learned grocery area assignments",
      "Drop legacy recipe cooking columns",
      "Drop raw import HTML",
      "Create local recipe sync repair queue",
      "Drop never-set columns and retired tag and equipment tables",
      "Create recipe lenses and shelves",
      "Create local data pass state",
      "Add Serve With recipe link",
      "Add prep plan work day offset",
      "Add prep plan make-ahead window",
      "Add prep plan time of day",
      "Create grocery trip assignments",
      "Add prep plan completion",
      "Add ingredient name fixes",
      "Create guests",
      "Create calendar prep steps and planning handoff ranges",
      "Add Serve With edit timestamp",
      "Create note item ingredients",
    ])
  }

  @Test func payloadRejectsNewerVersionsAndMalformedData() throws {
    let recipe = Recipe(id: UUID(), title: "Soup", dateCreated: .distantPast, dateModified: .distantPast)
    let bundle = RecipeBundleCoding.RecipeBundle(recipe: recipe)
    var future = bundle
    future.version = RecipeBundleCoding.currentVersion + 1
    #expect(try RecipeBundleCoding.decodePayload(CookbookPayload.encodedPayload(bundle)) == bundle)
    #expect(throws: RecipeBundleCoding.PayloadError.newerVersion(RecipeBundleCoding.currentVersion + 1)) {
      try RecipeBundleCoding.decodePayload(JSONEncoder().encode(future))
    }
    #expect(throws: (any Error).self) { try RecipeBundleCoding.decodePayload(Data("invalid".utf8)) }
  }
}
