import CloudKit
import CloudSyncKit
import Dependencies
import Foundation
import IssueReporting
import SQLiteData

@Selection
private struct LegacyMenuPrepPlanRow: Sendable {
  let id: UUID
  let prepPlan: Data?
}

@Selection
private struct LegacyRecipeServeWithRow: Sendable {
  let id: UUID
  let serveWith: Data?
  let dateModified: Date
}

public enum YesChefSchema {
  public static func migrator() -> DatabaseMigrator {
    var migrator = DatabaseMigrator()
    migrator.registerMigration("Create MVP recipe library schema") { db in
      try #sql("""
        CREATE TABLE "recipes" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "title" TEXT NOT NULL,
          "subtitle" TEXT,
          "summary" TEXT,
          "servings" REAL,
          "servingsText" TEXT,
          "yieldText" TEXT,
          "prepTimeMinutes" INTEGER,
          "cookTimeMinutes" INTEGER,
          "totalTimeMinutes" INTEGER,
          "activeTimeMinutes" INTEGER,
          "restTimeMinutes" INTEGER,
          "cuisine" TEXT,
          "course" TEXT,
          "difficulty" TEXT,
          "rating" INTEGER,
          "favorite" INTEGER NOT NULL DEFAULT 0,
          "archived" INTEGER NOT NULL DEFAULT 0,
          "dateCreated" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL,
          "lastCookedAt" TEXT,
          "timesCooked" INTEGER NOT NULL DEFAULT 0,
          "originalImportText" TEXT,
          "originalSnapshot" BLOB
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "recipeSources" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "recipeID" TEXT NOT NULL REFERENCES "recipes"("id") ON DELETE CASCADE,
          "name" TEXT,
          "url" TEXT,
          "author" TEXT,
          "publicationName" TEXT,
          "bookTitle" TEXT,
          "pageNumber" TEXT,
          "importedFrom" TEXT,
          "dateImported" TEXT,
          "sourceNotes" TEXT
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "ingredientSections" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "recipeID" TEXT NOT NULL REFERENCES "recipes"("id") ON DELETE CASCADE,
          "name" TEXT,
          "sortOrder" INTEGER NOT NULL
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "ingredientLines" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "recipeID" TEXT NOT NULL REFERENCES "recipes"("id") ON DELETE CASCADE,
          "sectionID" TEXT NOT NULL REFERENCES "ingredientSections"("id") ON DELETE CASCADE,
          "originalText" TEXT NOT NULL,
          "quantity" REAL,
          "quantityText" TEXT,
          "unit" TEXT,
          "item" TEXT,
          "preparation" TEXT,
          "comment" TEXT,
          "isOptional" INTEGER NOT NULL DEFAULT 0,
          "shoppingCategory" TEXT,
          "doNotShop" INTEGER NOT NULL DEFAULT 0,
          "isHeader" INTEGER NOT NULL DEFAULT 0,
          "sortOrder" INTEGER NOT NULL,
          "confidence" TEXT
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "instructionSections" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "recipeID" TEXT NOT NULL REFERENCES "recipes"("id") ON DELETE CASCADE,
          "name" TEXT,
          "sortOrder" INTEGER NOT NULL
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "instructionSteps" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "recipeID" TEXT NOT NULL REFERENCES "recipes"("id") ON DELETE CASCADE,
          "sectionID" TEXT NOT NULL REFERENCES "instructionSections"("id") ON DELETE CASCADE,
          "text" TEXT NOT NULL,
          "sortOrder" INTEGER NOT NULL,
          "isOptional" INTEGER NOT NULL DEFAULT 0
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "recipeNotes" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "recipeID" TEXT NOT NULL REFERENCES "recipes"("id") ON DELETE CASCADE,
          "text" TEXT NOT NULL,
          "noteType" TEXT NOT NULL,
          "dateCreated" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL,
          "cookingSessionID" TEXT,
          "pinned" INTEGER NOT NULL DEFAULT 0
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "recipePhotos" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "recipeID" TEXT NOT NULL REFERENCES "recipes"("id") ON DELETE CASCADE,
          "imageDataReference" TEXT NOT NULL,
          "displayData" BLOB,
          "thumbnailData" BLOB,
          "mediaType" TEXT,
          "pixelWidth" INTEGER,
          "pixelHeight" INTEGER,
          "originalSourcePath" TEXT,
          "sourceURL" TEXT,
          "checksum" TEXT,
          "kind" TEXT NOT NULL DEFAULT 'gallery',
          "caption" TEXT,
          "source" TEXT NOT NULL,
          "sortOrder" INTEGER NOT NULL,
          "dateCreated" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "tags" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "name" TEXT NOT NULL,
          "color" TEXT,
          "sortOrder" INTEGER NOT NULL,
          "dateCreated" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "categories" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "name" TEXT NOT NULL,
          "sortOrder" INTEGER NOT NULL,
          "dateCreated" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "equipment" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "name" TEXT NOT NULL,
          "equipmentType" TEXT,
          "notes" TEXT
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "recipeTags" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "recipeID" TEXT NOT NULL REFERENCES "recipes"("id") ON DELETE CASCADE,
          "tagID" TEXT NOT NULL REFERENCES "tags"("id") ON DELETE CASCADE,
          "sortOrder" INTEGER NOT NULL
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "recipeCategories" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "recipeID" TEXT NOT NULL REFERENCES "recipes"("id") ON DELETE CASCADE,
          "categoryID" TEXT NOT NULL REFERENCES "categories"("id") ON DELETE CASCADE
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "recipeEquipment" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "recipeID" TEXT NOT NULL REFERENCES "recipes"("id") ON DELETE CASCADE,
          "equipmentID" TEXT NOT NULL REFERENCES "equipment"("id") ON DELETE CASCADE,
          "notes" TEXT
        ) STRICT
        """)
        .execute(db)

      for statement in [
        #"CREATE INDEX "index_recipeSources_on_recipeID" ON "recipeSources"("recipeID")"#,
        #"CREATE INDEX "index_ingredientSections_on_recipeID" ON "ingredientSections"("recipeID")"#,
        #"CREATE INDEX "index_ingredientLines_on_recipeID" ON "ingredientLines"("recipeID")"#,
        #"CREATE INDEX "index_ingredientLines_on_sectionID" ON "ingredientLines"("sectionID")"#,
        #"CREATE INDEX "index_instructionSections_on_recipeID" ON "instructionSections"("recipeID")"#,
        #"CREATE INDEX "index_instructionSteps_on_recipeID" ON "instructionSteps"("recipeID")"#,
        #"CREATE INDEX "index_instructionSteps_on_sectionID" ON "instructionSteps"("sectionID")"#,
        #"CREATE INDEX "index_recipeNotes_on_recipeID" ON "recipeNotes"("recipeID")"#,
        #"CREATE INDEX "index_recipeTags_on_recipeID" ON "recipeTags"("recipeID")"#,
        #"CREATE INDEX "index_recipeCategories_on_recipeID" ON "recipeCategories"("recipeID")"#,
        #"CREATE INDEX "index_recipeEquipment_on_recipeID" ON "recipeEquipment"("recipeID")"#,
      ] {
        try db.execute(sql: statement)
    }
	    }

    migrator.registerMigration("Add library placement and category hierarchy") { db in
      try #sql("""
        ALTER TABLE "recipes"
        ADD COLUMN "libraryPlacement" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT 'main'
        """)
        .execute(db)

      try #sql("""
        ALTER TABLE "categories"
        ADD COLUMN "parentCategoryID" TEXT
        """)
        .execute(db)
      // Fresh installs use the loose CloudKit-compatible parent ID; existing DBs converge below.

      try #sql("""
        CREATE INDEX "index_categories_on_parentCategoryID" ON "categories"("parentCategoryID")
        """)
        .execute(db)
    }

    migrator.registerMigration("Loosen category parent reference for CloudKit sync") { db in
      try #sql("""
        DROP INDEX IF EXISTS "index_categories_on_parentCategoryID"
        """)
        .execute(db)

      try #sql("""
        ALTER TABLE "categories"
        RENAME COLUMN "parentCategoryID" TO "legacyParentCategoryID"
        """)
        .execute(db)

      try #sql("""
        ALTER TABLE "categories"
        ADD COLUMN "parentCategoryID" TEXT
        """)
        .execute(db)

      try #sql("""
        UPDATE "categories"
        SET "parentCategoryID" = "legacyParentCategoryID"
        """)
        .execute(db)

      try #sql("""
        ALTER TABLE "categories"
        DROP COLUMN "legacyParentCategoryID"
        """)
        .execute(db)

      try #sql("""
        CREATE INDEX "index_categories_on_parentCategoryID" ON "categories"("parentCategoryID")
        """)
        .execute(db)
    }

    migrator.registerMigration("Create meal calendar schema") { db in
      try #sql("""
        CREATE TABLE "mealPlanItems" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "kind" TEXT NOT NULL,
          "recipeID" TEXT REFERENCES "recipes"("id") ON DELETE SET NULL,
          "title" TEXT NOT NULL,
          "scheduledDate" TEXT NOT NULL,
          "mealSlot" TEXT NOT NULL,
          "notes" TEXT,
          "startTime" TEXT,
          "endTime" TEXT,
          "sortOrder" INTEGER NOT NULL,
          "dateCreated" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      for statement in [
        #"CREATE INDEX "index_mealPlanItems_on_recipeID" ON "mealPlanItems"("recipeID")"#,
        #"CREATE INDEX "index_mealPlanItems_on_scheduledDate" ON "mealPlanItems"("scheduledDate")"#,
        #"CREATE INDEX "index_mealPlanItems_on_scheduledDate_mealSlot" ON "mealPlanItems"("scheduledDate", "mealSlot")"#,
      ] {
        try db.execute(sql: statement)
      }
    }

    migrator.registerMigration("Create menu schema") { db in
      try #sql("""
        CREATE TABLE "menus" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "title" TEXT NOT NULL,
          "notes" TEXT,
          "dayCount" INTEGER NOT NULL,
          "dateCreated" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "menuItems" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "menuID" TEXT NOT NULL REFERENCES "menus"("id") ON DELETE CASCADE,
          "kind" TEXT NOT NULL,
          "recipeID" TEXT REFERENCES "recipes"("id") ON DELETE SET NULL,
          "title" TEXT NOT NULL,
          "dayOffset" INTEGER NOT NULL,
          "mealSlot" TEXT NOT NULL,
          "notes" TEXT,
          "sortOrder" INTEGER NOT NULL,
          "dateCreated" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "menuPlacements" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "menuID" TEXT NOT NULL REFERENCES "menus"("id") ON DELETE CASCADE,
          "startDate" TEXT NOT NULL,
          "dateCreated" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      for statement in [
        #"CREATE INDEX "index_menuItems_on_menuID" ON "menuItems"("menuID")"#,
        #"CREATE INDEX "index_menuItems_on_recipeID" ON "menuItems"("recipeID")"#,
        #"CREATE INDEX "index_menuItems_on_menuID_dayOffset_mealSlot" ON "menuItems"("menuID", "dayOffset", "mealSlot")"#,
        #"CREATE INDEX "index_menuPlacements_on_menuID" ON "menuPlacements"("menuID")"#,
        #"CREATE INDEX "index_menuPlacements_on_startDate" ON "menuPlacements"("startDate")"#,
      ] {
        try db.execute(sql: statement)
      }
    }

    migrator.registerMigration("Create grocery schema") { db in
      try #sql("""
        CREATE TABLE "groceryLists" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "title" TEXT NOT NULL,
          "sortOrder" INTEGER NOT NULL,
          "isDefault" INTEGER NOT NULL DEFAULT 0,
          "remindersListName" TEXT,
          "dateCreated" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "groceryItems" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "groceryListID" TEXT NOT NULL REFERENCES "groceryLists"("id") ON DELETE CASCADE,
          "title" TEXT NOT NULL,
          "quantity" REAL,
          "quantityText" TEXT,
          "unit" TEXT,
          "aisle" TEXT,
          "notes" TEXT,
          "isPurchased" INTEGER NOT NULL DEFAULT 0,
          "purchasedAt" TEXT,
          "sortOrder" INTEGER NOT NULL,
          "dateCreated" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "groceryItemSources" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "groceryItemID" TEXT NOT NULL REFERENCES "groceryItems"("id") ON DELETE CASCADE,
          "origin" TEXT NOT NULL,
          "recipeID" TEXT,
          "ingredientLineID" TEXT,
          "mealPlanItemID" TEXT,
          "menuID" TEXT,
          "menuItemID" TEXT,
          "menuPlacementID" TEXT,
          "scheduledDate" TEXT,
          "mealSlot" TEXT,
          "sourceTitle" TEXT,
          "sourceSubtitle" TEXT,
          "ingredientText" TEXT,
          "dateCreated" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      for statement in [
        #"CREATE INDEX "index_groceryLists_on_sortOrder" ON "groceryLists"("sortOrder")"#,
        #"CREATE INDEX "index_groceryItems_on_groceryListID" ON "groceryItems"("groceryListID")"#,
        #"CREATE INDEX "index_groceryItems_on_groceryListID_isPurchased" ON "groceryItems"("groceryListID", "isPurchased")"#,
        #"CREATE INDEX "index_groceryItemSources_on_groceryItemID" ON "groceryItemSources"("groceryItemID")"#,
        #"CREATE INDEX "index_groceryItemSources_on_recipeID" ON "groceryItemSources"("recipeID")"#,
        #"CREATE INDEX "index_groceryItemSources_on_mealPlanItemID" ON "groceryItemSources"("mealPlanItemID")"#,
        #"CREATE INDEX "index_groceryItemSources_on_menuID" ON "groceryItemSources"("menuID")"#,
        #"CREATE INDEX "index_groceryItemSources_on_menuPlacementID" ON "groceryItemSources"("menuPlacementID")"#,
      ] {
        try db.execute(sql: statement)
      }
    }

    migrator.registerMigration("Create pantry schema") { db in
      try #sql("""
        CREATE TABLE "pantryItems" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "title" TEXT NOT NULL,
          "notes" TEXT,
          "sortOrder" INTEGER NOT NULL,
          "dateCreated" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      for statement in [
        #"CREATE INDEX "index_pantryItems_on_sortOrder" ON "pantryItems"("sortOrder")"#,
        #"CREATE INDEX "index_pantryItems_on_title" ON "pantryItems"("title")"#,
      ] {
        try db.execute(sql: statement)
      }
    }

    migrator.registerMigration("Create recipe import ref schema") { db in
      try #sql("""
        CREATE TABLE "recipeImportRef" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "recipeID" TEXT NOT NULL REFERENCES "recipes"("id") ON DELETE CASCADE,
          "normalizedSourceURL" TEXT,
          "normalizedTitle" TEXT NOT NULL,
          "dateCreated" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      for statement in [
        #"CREATE INDEX "index_recipeImportRef_on_recipeID" ON "recipeImportRef"("recipeID")"#,
        #"CREATE INDEX "index_recipeImportRef_on_normalizedSourceURL_normalizedTitle" ON "recipeImportRef"("normalizedSourceURL", "normalizedTitle")"#,
        #"CREATE INDEX "index_recipeImportRef_on_normalizedTitle" ON "recipeImportRef"("normalizedTitle")"#,
      ] {
        try db.execute(sql: statement)
      }
    }

    migrator.registerMigration("Add recipe make-ahead field") { db in
      try #sql("""
        ALTER TABLE "recipes"
        ADD COLUMN "makeAhead" TEXT
        """)
        .execute(db)
    }

    migrator.registerMigration("Add per-placement recipe scale") { db in
      try #sql("""
        ALTER TABLE "recipes"
        ADD COLUMN "viewScale" REAL NOT NULL ON CONFLICT REPLACE DEFAULT 1.0
        """)
        .execute(db)

      try #sql("""
        ALTER TABLE "menuItems"
        ADD COLUMN "scale" REAL NOT NULL ON CONFLICT REPLACE DEFAULT 1.0
        """)
        .execute(db)

      try #sql("""
        ALTER TABLE "mealPlanItems"
        ADD COLUMN "scale" REAL NOT NULL ON CONFLICT REPLACE DEFAULT 1.0
        """)
        .execute(db)
    }

    migrator.registerMigration("Add recipe enrichment and ingredient substitutions") { db in
      try #sql("""
        ALTER TABLE "recipes"
        ADD COLUMN "chefItUp" TEXT
        """)
        .execute(db)

      try #sql("""
        ALTER TABLE "recipes"
        ADD COLUMN "serveWith" BLOB
        """)
        .execute(db)

      try #sql("""
        ALTER TABLE "ingredientLines"
        ADD COLUMN "substitution" TEXT
        """)
        .execute(db)
    }

    migrator.registerMigration("Add pantry policy and cached canonical names") { db in
      try #sql("""
        ALTER TABLE "pantryItems"
        ADD COLUMN "isUnlimited" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 1
        """)
        .execute(db)

      try #sql("""
        ALTER TABLE "pantryItems"
        ADD COLUMN "thresholdQuantity" REAL
        """)
        .execute(db)

      try #sql("""
        ALTER TABLE "pantryItems"
        ADD COLUMN "thresholdUnit" TEXT
        """)
        .execute(db)

      try #sql("""
        ALTER TABLE "ingredientLines"
        ADD COLUMN "canonicalName" TEXT
        """)
        .execute(db)

      try #sql("""
        ALTER TABLE "groceryItems"
        ADD COLUMN "canonicalName" TEXT
        """)
        .execute(db)

      try GroceryCanonicalNameCache.backfill(in: db)
    }

    migrator.registerMigration("Add menu prep plan") { db in
      try #sql("""
        ALTER TABLE "menus"
        ADD COLUMN "prepPlan" BLOB
        """)
        .execute(db)
    }

    migrator.registerMigration("Add recipe cover photo pointer") { db in
      // Loose pointer: a real FK creates a recipes <-> recipePhotos cycle that SQLiteData sync rejects.
      try #sql("""
        ALTER TABLE "recipes"
        ADD COLUMN "coverPhotoID" TEXT
        """)
        .execute(db)
    }

    migrator.registerMigration("Create local chat persistence") { db in
      try #sql("""
        CREATE TABLE "chatMessages" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "subjectKind" TEXT NOT NULL,
          "subjectID" TEXT NOT NULL,
          "role" TEXT NOT NULL,
          "text" TEXT NOT NULL,
          "createdAt" TEXT NOT NULL,
          "sortOrder" INTEGER NOT NULL
        ) STRICT
        """)
        .execute(db)

      for statement in [
        #"CREATE INDEX "index_chatMessages_on_subjectKind_subjectID_sortOrder" ON "chatMessages"("subjectKind", "subjectID", "sortOrder")"#,
        #"CREATE INDEX "index_chatMessages_on_createdAt" ON "chatMessages"("createdAt")"#,
      ] {
        try db.execute(sql: statement)
      }
    }

    migrator.registerMigration("Remove ingredient substitutions") { db in
      try #sql("""
        ALTER TABLE "ingredientLines"
        DROP COLUMN "substitution"
        """)
        .execute(db)

      try #sql("""
        UPDATE "recipeNotes"
        SET "noteType" = 'adaptation'
        WHERE "noteType" = 'substitution'
        """)
        .execute(db)
    }

    migrator.registerMigration("Create synced AI settings") { db in
      try #sql("""
        CREATE TABLE "aiSettings" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "tasteProfile" TEXT NOT NULL DEFAULT '',
          "chefItUpPreference" TEXT NOT NULL DEFAULT '',
          "serveWithPreference" TEXT NOT NULL DEFAULT '',
          "makeAheadPrepPlanPreference" TEXT NOT NULL DEFAULT '',
          "complementsPreference" TEXT NOT NULL DEFAULT '',
          "dateModified" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)
    }

    migrator.registerMigration("Create workbench schema") { db in
      try #sql("""
        CREATE TABLE "workbenches" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "title" TEXT NOT NULL,
          "notes" TEXT,
          "draftRecipeID" TEXT REFERENCES "recipes"("id") ON DELETE SET NULL,
          "sortOrder" INTEGER NOT NULL,
          "dateCreated" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "workbenchCandidates" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "workbenchID" TEXT NOT NULL REFERENCES "workbenches"("id") ON DELETE CASCADE,
          "recipeID" TEXT REFERENCES "recipes"("id") ON DELETE SET NULL,
          "recipeTitleSnapshot" TEXT NOT NULL,
          "annotation" TEXT,
          "sortOrder" INTEGER NOT NULL,
          "dateCreated" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      for statement in [
        #"CREATE INDEX "index_workbenches_on_sortOrder" ON "workbenches"("sortOrder")"#,
        #"CREATE INDEX "index_workbenches_on_draftRecipeID" ON "workbenches"("draftRecipeID")"#,
        #"CREATE INDEX "index_workbenchCandidates_on_workbenchID" ON "workbenchCandidates"("workbenchID")"#,
        #"CREATE INDEX "index_workbenchCandidates_on_recipeID" ON "workbenchCandidates"("recipeID")"#,
      ] {
        try db.execute(sql: statement)
      }
    }

    migrator.registerMigration("Create workbench log") { db in
      try #sql("""
        CREATE TABLE "workbenchLog" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "workbenchID" TEXT NOT NULL REFERENCES "workbenches"("id") ON DELETE CASCADE,
          "kind" TEXT NOT NULL,
          "body" TEXT NOT NULL,
          "outcome" TEXT,
          "relatedRecipeID" TEXT,
          "sortOrder" INTEGER NOT NULL,
          "dateCreated" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      for statement in [
        #"CREATE INDEX "index_workbenchLog_on_workbenchID" ON "workbenchLog"("workbenchID")"#,
        #"CREATE INDEX "index_workbenchLog_on_relatedRecipeID" ON "workbenchLog"("relatedRecipeID")"#,
      ] {
        try db.execute(sql: statement)
      }
    }

    migrator.registerMigration("Create recipe variations") { db in
      try #sql("""
        CREATE TABLE "recipeVariations" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "recipeID" TEXT NOT NULL REFERENCES "recipes"("id") ON DELETE CASCADE,
          "name" TEXT NOT NULL,
          "note" TEXT,
          "sortIndex" INTEGER NOT NULL,
          "deltas" BLOB,
          "origin" TEXT,
          "dateCreated" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE TABLE "recipeActiveVariations" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "recipeID" TEXT NOT NULL REFERENCES "recipes"("id") ON DELETE CASCADE,
          "variationID" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      for statement in [
        #"CREATE INDEX "index_recipeVariations_on_recipeID" ON "recipeVariations"("recipeID")"#,
        #"CREATE INDEX "index_recipeVariations_on_recipeID_sortIndex" ON "recipeVariations"("recipeID", "sortIndex")"#,
        #"CREATE INDEX "index_recipeActiveVariations_on_recipeID" ON "recipeActiveVariations"("recipeID")"#,
      ] {
        try db.execute(sql: statement)
      }
    }

    migrator.registerMigration("Add reader feedback curation preference") { db in
      try #sql("""
        ALTER TABLE "aiSettings"
        ADD COLUMN "readerFeedbackPreference" TEXT NOT NULL DEFAULT ''
        """)
        .execute(db)
    }

    migrator.registerMigration("Add capture to note preference") { db in
      try #sql("""
        ALTER TABLE "aiSettings"
        ADD COLUMN "captureToNotePreference" TEXT NOT NULL DEFAULT 'Format each captured note like a compact recipe: use a clear dish title, an Ingredients section when ingredients are stated, and numbered Method steps when method details are present. Preserve the source''s quantities and wording where possible; do not add unstated ingredients or steps.'
        """)
        .execute(db)
    }

    migrator.registerMigration("Add local chat response continuity") { db in
      try #sql("""
        CREATE TABLE "chatThreads" (
          "subjectKind" TEXT NOT NULL,
          "subjectID" TEXT NOT NULL,
          "continuationProvider" TEXT NOT NULL,
          "responseID" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL,
          PRIMARY KEY ("subjectKind", "subjectID")
        ) STRICT
        """)
        .execute(db)
    }

    migrator.registerMigration("Backfill grocery store areas") { db in
      try GroceryStoreAreaCache.backfill(in: db)
    }

    migrator.registerMigration("Create local AI handoffs") { db in
      try #sql("""
        CREATE TABLE "aiHandoffs" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "sourceType" TEXT NOT NULL,
          "sourceID" TEXT NOT NULL,
          "taskType" TEXT NOT NULL,
          "createdAt" TEXT NOT NULL,
          "importedAt" TEXT,
          "status" TEXT NOT NULL,
          "schemaVersion" INTEGER NOT NULL,
          "exportedPrompt" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)
    }

    migrator.registerMigration("Add external ChatGPT project to menus") { db in
      try #sql("""
        ALTER TABLE "menus"
        ADD COLUMN "externalProjectName" TEXT
        """)
        .execute(db)
    }

    migrator.registerMigration("Create synced learnings") { db in
      try #sql("""
        CREATE TABLE "learnings" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "sourceType" TEXT NOT NULL,
          "sourceID" TEXT NOT NULL,
          "text" TEXT NOT NULL,
          "provenance" TEXT NOT NULL,
          "dateCreated" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE INDEX "index_learnings_on_sourceType_sourceID"
        ON "learnings"("sourceType", "sourceID")
        """)
        .execute(db)
    }

    migrator.registerMigration("Add sparse learning ordering") { db in
      try #sql("""
        ALTER TABLE "learnings"
        ADD COLUMN "sortOrder" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0
        """)
        .execute(db)

      try LearningRepository.backfillSortOrders(in: db)

      try #sql("""
        CREATE INDEX "index_learnings_on_sourceType_sourceID_sortOrder"
        ON "learnings"("sourceType", "sourceID", "sortOrder")
        """)
      .execute(db)
    }

    migrator.registerMigration("Move menu prep plans into editable step rows") { db in
      try #sql("""
        CREATE TABLE "prepPlanSteps" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "menuID" TEXT NOT NULL REFERENCES "menus"("id") ON DELETE CASCADE,
          "sortOrder" INTEGER NOT NULL,
          "session" TEXT NOT NULL,
          "task" TEXT NOT NULL,
          "serves" TEXT,
          "sourceDish" TEXT
        ) STRICT
        """)
        .execute(db)

      try #sql("""
        CREATE INDEX "index_prepPlanSteps_on_menuID_sortOrder"
        ON "prepPlanSteps"("menuID", "sortOrder")
        """)
        .execute(db)

      let menus = try #sql(
        """
        SELECT "id", "prepPlan" FROM "menus"
        """,
        as: LegacyMenuPrepPlanRow.self
      )
      .fetchAll(db)

      for menu in menus {
        for (sortOrder, step) in MenuPrepPlanCoding.decode(menu.prepPlan).enumerated() {
          try PrepPlanStepRecord.insert {
            PrepPlanStepRecord(
              id: UUID(),
              menuID: menu.id,
              sortOrder: sortOrder,
              session: step.session,
              task: step.task,
              serves: step.serves,
              sourceDish: step.sourceDish
            )
          }
          .execute(db)
        }
      }
    }

    // Keep new migrations appended at the end so already-applied migrations stay a stable prefix.
    migrator.registerMigration("Add typed workbench experiment fields") { db in
      for column in ["hypothesis", "change", "rationale"] {
        try db.execute(sql: "ALTER TABLE \"workbenchLog\" ADD COLUMN \"\(column)\" TEXT")
      }
    }

    migrator.registerMigration("Create recipe deliberation log") { db in
      try #sql("""
        CREATE TABLE "recipeDeliberationLog" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "recipeID" TEXT NOT NULL REFERENCES "recipes"("id") ON DELETE CASCADE,
          "variationID" TEXT,
          "body" TEXT NOT NULL,
          "dateCreated" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)

      for statement in [
        #"CREATE INDEX "index_recipeDeliberationLog_on_recipeID" ON "recipeDeliberationLog"("recipeID")"#,
        #"CREATE INDEX "index_recipeDeliberationLog_on_variationID" ON "recipeDeliberationLog"("variationID")"#,
      ] {
        try db.execute(sql: statement)
      }
    }

    migrator.registerMigration("Remove legacy menu prep plan BLOB") { db in
      try #sql("""
        ALTER TABLE "menus"
        DROP COLUMN "prepPlan"
        """)
        .execute(db)
    }

    migrator.registerMigration("Add local chat message tier provenance") { db in
      try #sql("""
        ALTER TABLE "chatMessages"
        ADD COLUMN "resolvedTier" TEXT
        """)
      .execute(db)
    }

    migrator.registerMigration("Add day scope to local AI handoffs") { db in
      try #sql("""
        ALTER TABLE "aiHandoffs"
        ADD COLUMN "dayOffset" INTEGER
        """)
      .execute(db)
    }

    migrator.registerMigration("Add workbench completion date") { db in
      try #sql("""
        ALTER TABLE "workbenches"
        ADD COLUMN "dateCompleted" TEXT
        """)
        .execute(db)
    }

    migrator.registerMigration("Create workbench references") { db in
      try #sql("""
        CREATE TABLE "workbenchReferences" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "workbenchID" TEXT NOT NULL REFERENCES "workbenches"("id") ON DELETE CASCADE,
          "sourceURL" TEXT,
          "label" TEXT NOT NULL,
          "captureKind" TEXT NOT NULL,
          "reducedText" TEXT NOT NULL,
          "reductionStatus" TEXT NOT NULL,
          "dateCreated" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)
      try db.execute(sql: #"CREATE INDEX "index_workbenchReferences_on_workbenchID" ON "workbenchReferences"("workbenchID")"#)
    }

    migrator.registerMigration("Move recipe Serve With into editable rows") { db in
      try #sql("""
        CREATE TABLE "recipeServeWith" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "recipeID" TEXT NOT NULL REFERENCES "recipes"("id") ON DELETE CASCADE,
          "title" TEXT NOT NULL,
          "note" TEXT,
          "sortOrder" INTEGER NOT NULL,
          "provenance" TEXT NOT NULL,
          "dateCreated" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)
      try #sql("""
        CREATE INDEX "index_recipeServeWith_on_recipeID_sortOrder"
        ON "recipeServeWith"("recipeID", "sortOrder")
        """)
        .execute(db)

      let recipes = try #sql(
        """
        SELECT "id", "serveWith", "dateModified" FROM "recipes"
        """,
        as: LegacyRecipeServeWithRow.self
      )
      .fetchAll(db)

      for recipe in recipes {
        let rows: [RecipeServeWith]
        do {
          rows = try RecipeServeWithBlob.decompose(
            recipeID: recipe.id,
            blob: recipe.serveWith,
            now: recipe.dateModified,
            provenance: .model
          )
        } catch {
          reportIssue("Could not migrate Serve With for recipeID=\(recipe.id.uuidString): \(error)")
          continue
        }
        for row in rows {
          try #sql("""
            INSERT INTO "recipeServeWith" ("id", "recipeID", "title", "note", "sortOrder", "provenance", "dateCreated", "dateModified")
            VALUES (\(bind: row.id), \(bind: row.recipeID), \(bind: row.title), \(bind: row.note),
              \(bind: row.sortOrder), \(bind: row.provenance), \(bind: row.dateCreated), \(bind: row.dateModified))
            """).execute(db)
        }
      }
    }

    migrator.registerMigration("Add regenerate intent to local AI handoffs") { db in
      try #sql("""
        ALTER TABLE "aiHandoffs"
        ADD COLUMN "regenerates" INTEGER NOT NULL DEFAULT 0
        """)
        .execute(db)
    }

    migrator.registerMigration("Add color to categories") { db in
      try #sql("""
        ALTER TABLE "categories"
        ADD COLUMN "color" TEXT
        """)
        .execute(db)
    }

    migrator.registerMigration("Create synced category seed state") { db in
      try #sql("""
        CREATE TABLE "categorySeedStates" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "categoryID" TEXT,
          "isDeleted" INTEGER NOT NULL DEFAULT 0,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)
    }

    migrator.registerMigration("Create synced category seed tombstones") { db in
      try #sql("""
        CREATE TABLE "categorySeedTombstones" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "dateDeleted" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)
      try #sql("""
        INSERT INTO "categorySeedTombstones" ("id", "dateDeleted")
        SELECT "id", "dateModified" FROM "categorySeedStates"
        WHERE "isDeleted" = 1
        """)
        .execute(db)
    }

    migrator.registerMigration("Promote category namespaces to facets") { db in
      try #sql("""
        CREATE TABLE "facets" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "name" TEXT NOT NULL,
          "sortOrder" INTEGER NOT NULL,
          "hidden" INTEGER NOT NULL DEFAULT 0,
          "dateCreated" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)
      try #sql("""
        ALTER TABLE "categories"
        ADD COLUMN "facetID" TEXT
        """)
        .execute(db)
      try #sql("""
        ALTER TABLE "categories"
        ADD COLUMN "hidden" INTEGER NOT NULL DEFAULT 0
        """)
        .execute(db)
      try #sql("DROP TABLE \"categorySeedStates\"").execute(db)
      try #sql("DROP TABLE \"categorySeedTombstones\"").execute(db)
    }

    migrator.registerMigration("Add variation scope to local AI handoffs") { db in
      try #sql("""
        ALTER TABLE "aiHandoffs"
        ADD COLUMN "variationID" TEXT
        """)
        .execute(db)
    }

    // The original "Create workbench references" migration was later edited in place to
    // add `captureKind`, so devices that had already run it kept the pre-`captureKind`
    // table and every workbench read failed with "no such column". Add the column here
    // instead. The presence check reads the *real* on-disk schema via pragma_table_info
    // (not the declared table type), so it is an accurate no-op on installs that already
    // have the column from the edited CREATE. New name: the first attempt at this repair
    // may already be recorded as applied on a device, so it must not be reused.
    migrator.registerMigration("Backfill captureKind column on workbench references") { db in
      let existingColumns = try #sql(
        "SELECT name FROM pragma_table_info('workbenchReferences')",
        as: String.self
      )
      .fetchAll(db)
      guard !existingColumns.contains("captureKind") else { return }
      try #sql("""
        ALTER TABLE "workbenchReferences"
        ADD COLUMN "captureKind" TEXT NOT NULL DEFAULT 'pastedText'
        """)
        .execute(db)
    }

    // The "Create workbench references" CREATE was edited in place more than once, adding
    // both `captureKind` and `reductionStatus` after early devices had built the table.
    // captureKind is handled above; reconcile the remaining late-added columns in one pass
    // so we don't chase them one crash at a time. Every add is guarded against the real
    // on-disk schema, so this is an exact no-op on installs that already have the columns.
    migrator.registerMigration("Reconcile late-added workbench references columns") { db in
      let existingColumns = try #sql(
        "SELECT name FROM pragma_table_info('workbenchReferences')",
        as: String.self
      )
      .fetchAll(db)
      func addColumnIfMissing(_ name: String, definition: String) throws {
        guard !existingColumns.contains(name) else { return }
        try db.execute(sql: #"ALTER TABLE "workbenchReferences" ADD COLUMN \#(definition)"#)
      }
      // Defaults exist only to satisfy NOT NULL for any pre-existing rows on old devices;
      // fresh rows always carry real values written by the model.
      try addColumnIfMissing("captureKind", definition: #""captureKind" TEXT NOT NULL DEFAULT 'pastedText'"#)
      try addColumnIfMissing("reducedText", definition: #""reducedText" TEXT NOT NULL DEFAULT ''"#)
      try addColumnIfMissing("reductionStatus", definition: #""reductionStatus" TEXT NOT NULL DEFAULT 'complete'"#)
    }

    // Early devices ran a pre-rename version of "Create workbench references" that had a
    // `kind` column (later renamed to `captureKind`). The rename never reached those
    // devices, so the orphaned NOT NULL `kind` column remains and breaks every insert
    // (the model no longer supplies it). Drop it when present; no-op on installs whose
    // table already matches the model.
    migrator.registerMigration("Drop orphaned kind column from workbench references") { db in
      let existingColumns = try #sql(
        "SELECT name FROM pragma_table_info('workbenchReferences')",
        as: String.self
      )
      .fetchAll(db)
      guard existingColumns.contains("kind") else { return }
      try db.execute(sql: #"ALTER TABLE "workbenchReferences" DROP COLUMN "kind""#)
    }

    // The pre-rename table carried more than one now-dead NOT NULL column (`kind`,
    // `provenance`, …), each of which breaks inserts the model no longer supplies. Rather
    // than chase them individually, drop every on-disk column that isn't part of the
    // current model so the table matches exactly. No-op where the table is already clean.
    migrator.registerMigration("Drop all non-model columns from workbench references") { db in
      let modelColumns: Set<String> = [
        "id", "workbenchID", "sourceURL", "label",
        "captureKind", "reducedText", "reductionStatus",
        "dateCreated", "dateModified",
      ]
      let existingColumns = try #sql(
        "SELECT name FROM pragma_table_info('workbenchReferences')",
        as: String.self
      )
      .fetchAll(db)
      for column in existingColumns where !modelColumns.contains(column) {
        try db.execute(sql: #"ALTER TABLE "workbenchReferences" DROP COLUMN "\#(column)""#)
      }
    }

    migrator.registerMigration("Create learned grocery area assignments") { db in
      try #sql("""
        CREATE TABLE "groceryAreaAssignments" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "canonicalName" TEXT NOT NULL,
          "area" TEXT NOT NULL,
          "source" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """)
      .execute(db)
    }

    migrator.registerMigration("Create related recipe edges") { db in
      // Both recipe IDs are intentionally loose: this is a symmetric peer edge, not a child
      // relationship, and a second FK is incompatible with SQLiteData's CloudKit sharing model.
      try #sql("""
        CREATE TABLE "recipeRelatedRecipes" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "recipeID" TEXT NOT NULL,
          "relatedRecipeID" TEXT NOT NULL,
          "dateCreated" TEXT NOT NULL
        ) STRICT
        """)
        .execute(db)
    }

    migrator.registerMigration("Add review timestamp to learned grocery area assignments") { db in
      try #sql("""
        ALTER TABLE "groceryAreaAssignments"
        ADD COLUMN "reviewedAt" TEXT
        """)
      .execute(db)
    }

    migrator.registerMigration("Drop legacy recipe cooking columns") { db in
      for column in ["lastCookedAt", "timesCooked"] {
        let columnExists = (try Int.fetchOne(
          db,
          sql: #"SELECT COUNT(*) FROM pragma_table_info('recipes') WHERE name = ?"#,
          arguments: [column]
        ) ?? 0) > 0
        if columnExists {
          try db.execute(sql: "ALTER TABLE \"recipes\" DROP COLUMN \"\(column)\"")
        }
      }
    }

    migrator.registerMigration("Drop raw import HTML") { db in
      let columnExists = (try Int.fetchOne(
        db,
        sql: #"SELECT COUNT(*) FROM pragma_table_info('recipes') WHERE name = 'originalImportText'"#
      ) ?? 0) > 0
      if columnExists {
        try db.execute(sql: #"ALTER TABLE "recipes" DROP COLUMN "originalImportText""#)
      }
    }

    migrator.registerMigration("Create local recipe sync repair queue") { db in
      try #sql("""
        CREATE TABLE "recipeSyncRepairQueue" (
          "recipeID" TEXT NOT NULL PRIMARY KEY REFERENCES "recipes"("id") ON DELETE CASCADE
        ) STRICT
        """)
      .execute(db)
    }

    migrator.registerMigration("Drop never-set columns and retired tag and equipment tables") { db in
      let columnsByTable = [
        "recipes": ["activeTimeMinutes", "restTimeMinutes"],
        "ingredientLines": ["shoppingCategory"],
        "recipeNotes": ["cookingSessionID"],
        "categories": ["color"],
        "mealPlanItems": ["startTime", "endTime"],
      ]
      for (table, columns) in columnsByTable {
        for column in columns {
          let columnExists = (try Int.fetchOne(
            db,
            sql: "SELECT COUNT(*) FROM pragma_table_info(?) WHERE name = ?",
            arguments: [table, column]
          ) ?? 0) > 0
          if columnExists {
            try db.execute(sql: "ALTER TABLE \"\(table)\" DROP COLUMN \"\(column)\"")
          }
        }
      }
      for table in ["recipeTags", "tags", "recipeEquipment", "equipment"] {
        try db.execute(sql: "DROP TABLE IF EXISTS \"\(table)\"")
      }
    }

    migrator.registerMigration("Create recipe lenses and shelves") { db in
      try #sql("""
        CREATE TABLE "recipeLenses" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "name" TEXT NOT NULL,
          "baseQuery" TEXT NOT NULL,
          "showsRemainder" INTEGER NOT NULL DEFAULT 1,
          "sortOrder" INTEGER NOT NULL,
          "dateCreated" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """)
      .execute(db)

      try #sql("""
        CREATE TABLE "recipeLensShelves" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "lensID" TEXT NOT NULL REFERENCES "recipeLenses"("id") ON DELETE CASCADE,
          "title" TEXT NOT NULL,
          "query" TEXT NOT NULL,
          "sortOrder" INTEGER NOT NULL
        ) STRICT
        """)
      .execute(db)
    }

    migrator.registerMigration("Create local data pass state") { db in
      try db.execute(sql: """
        CREATE TABLE "localDataPassState" (
          "id" INTEGER PRIMARY KEY CHECK ("id" = 1),
          "version" INTEGER NOT NULL
        ) STRICT
        """)
    }

    migrator.registerMigration("Add Serve With recipe link") { db in
      try db.execute(sql: #"ALTER TABLE "recipeServeWith" ADD COLUMN "linkedRecipeID" TEXT"#)
    }

    migrator.registerMigration("Add prep plan work day offset") { db in
      try db.execute(sql: #"ALTER TABLE "prepPlanSteps" ADD COLUMN "workDayOffset" INTEGER"#)
    }

    migrator.registerMigration("Add prep plan make-ahead window") { db in
      try db.execute(sql: #"ALTER TABLE "prepPlanSteps" ADD COLUMN "makeAheadWindow" TEXT"#)
    }

    migrator.registerMigration("Add prep plan time of day") { db in
      try db.execute(sql: #"ALTER TABLE "prepPlanSteps" ADD COLUMN "timeOfDay" INTEGER"#)
    }

    migrator.registerMigration("Create grocery trip assignments") { db in
      try #sql("""
        CREATE TABLE "groceryTripAssignments" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "canonicalName" TEXT NOT NULL,
          "trip" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """).execute(db)
    }

    migrator.registerMigration("Add prep plan completion") { db in
      try db.execute(sql: #"ALTER TABLE "prepPlanSteps" ADD COLUMN "completedAt" TEXT"#)
    }

    migrator.registerMigration("Add ingredient name fixes") { db in
      try #sql("""
        CREATE TABLE "ingredientNameFixes" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "fromName" TEXT NOT NULL,
          "toName" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """).execute(db)
    }

    migrator.registerMigration("Create guests") { db in
      try #sql("""
        CREATE TABLE "guests" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "name" TEXT NOT NULL,
          "notes" TEXT,
          "dateCreated" TEXT NOT NULL,
          "dateModified" TEXT NOT NULL
        ) STRICT
        """).execute(db)

      try #sql("""
        CREATE TABLE "mealGuests" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "guestID" TEXT NOT NULL REFERENCES "guests"("id") ON DELETE CASCADE,
          "day" TEXT NOT NULL,
          "mealSlot" TEXT NOT NULL,
          "dateCreated" TEXT NOT NULL
        ) STRICT
        """).execute(db)

      try #sql(#"CREATE INDEX "mealGuests_guestID" ON "mealGuests" ("guestID")"#).execute(db)
    }

    migrator.registerMigration("Create calendar prep steps and planning handoff ranges") { db in
      try #sql("""
        CREATE TABLE "calendarPrepSteps" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "workDate" TEXT,
          "sortOrder" INTEGER NOT NULL,
          "session" TEXT NOT NULL,
          "task" TEXT NOT NULL,
          "serves" TEXT,
          "makeAheadWindow" TEXT,
          "timeOfDay" INTEGER,
          "sourceDish" TEXT,
          "completedAt" TEXT
        ) STRICT
        """).execute(db)
      try #sql("""
        CREATE INDEX "index_calendarPrepSteps_on_workDate_sortOrder"
        ON "calendarPrepSteps" ("workDate", "sortOrder")
        """).execute(db)
      try #sql("""
        ALTER TABLE "aiHandoffs" ADD COLUMN "rangeStart" TEXT
        """).execute(db)
      try #sql("""
        ALTER TABLE "aiHandoffs" ADD COLUMN "rangeEnd" TEXT
        """).execute(db)
    }

    migrator.registerMigration("Add Serve With edit timestamp") { db in
      try db.execute(sql: #"ALTER TABLE "recipeServeWith" ADD COLUMN "editedAt" TEXT"#)
    }

    migrator.registerMigration("Create note item ingredients") { db in
      try #sql("""
        CREATE TABLE "mealPlanItemIngredients" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "mealPlanItemID" TEXT NOT NULL REFERENCES "mealPlanItems"("id") ON DELETE CASCADE,
          "originalText" TEXT NOT NULL,
          "quantity" REAL,
          "quantityText" TEXT,
          "unit" TEXT,
          "item" TEXT,
          "canonicalName" TEXT,
          "preparation" TEXT,
          "comment" TEXT,
          "sortOrder" INTEGER NOT NULL
        ) STRICT
        """).execute(db)
      try #sql("""
        CREATE INDEX "index_mealPlanItemIngredients_on_mealPlanItemID_sortOrder"
        ON "mealPlanItemIngredients"("mealPlanItemID", "sortOrder")
        """).execute(db)
      try #sql("""
        CREATE TABLE "menuItemIngredients" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "menuItemID" TEXT NOT NULL REFERENCES "menuItems"("id") ON DELETE CASCADE,
          "originalText" TEXT NOT NULL,
          "quantity" REAL,
          "quantityText" TEXT,
          "unit" TEXT,
          "item" TEXT,
          "canonicalName" TEXT,
          "preparation" TEXT,
          "comment" TEXT,
          "sortOrder" INTEGER NOT NULL
        ) STRICT
        """).execute(db)
      try #sql("""
        CREATE INDEX "index_menuItemIngredients_on_menuItemID_sortOrder"
        ON "menuItemIngredients"("menuItemID", "sortOrder")
        """).execute(db)
      try #sql("""
        ALTER TABLE "groceryItemSources" ADD COLUMN "noteIngredientID" TEXT
        """).execute(db)
    }

    return migrator
  }
}

extension DependencyValues {
  public mutating func bootstrapDatabase() throws {
    @Dependency(\.context) var context
    let databasePath: String?
    let syncMode: YesChefCloudSync.BootstrapMode
    switch context {
    case .live:
      databasePath = try YesChefDatabaseStorage.prepareLiveSharedStore().path
      syncMode = .configured(startImmediately: false)
    case .preview, .test:
      databasePath = nil
      syncMode = .disabled
    }
    try bootstrapDatabase(path: databasePath, syncMode: syncMode)
  }

  public mutating func bootstrapDatabaseForShareExtension() throws {
    @Dependency(\.context) var context
    let databasePath: String?
    let syncMode: YesChefCloudSync.BootstrapMode
    switch context {
    case .live:
      databasePath = try YesChefDatabaseStorage.prepareLiveSharedStoreForExtension().path
      syncMode = .configured(startImmediately: false)
    case .preview, .test:
      databasePath = nil
      syncMode = .disabled
    }
    try bootstrapDatabase(
      path: databasePath,
      syncMode: syncMode
    )
  }

  public mutating func bootstrapDatabaseForShareExtension(path: String?) throws {
    try bootstrapDatabase(
      path: path,
      syncMode: .configured(startImmediately: false)
    )
  }

  public mutating func bootstrapDatabase(path: String?) throws {
    try bootstrapDatabase(path: path, syncMode: .disabled)
  }

  public mutating func bootstrapDatabase(
    path: String?,
    syncMode: YesChefCloudSync.BootstrapMode,
    eraseDatabaseOnSchemaChange: Bool? = nil
  ) throws {
    var configuration = Configuration()
    @Dependency(\.context) var context
    @Dependency(\.syncStartGate) var syncStartGate
    configuration.observesSuspensionNotifications = context == .live
    configuration.prepareDatabase { db in
      try db.attachMetadatabase(containerIdentifier: YesChefCloudSync.containerIdentifier)
      #if DEBUG
        db.trace(options: .profile) { event in
          guard case let .profile(statement, duration) = event,
            statement.sql == "COMMIT TRANSACTION"
          else { return }

          AppLog.performance.log(
            "sqlite-commit duration=\(duration, privacy: .public)s synchronizing=\(SyncEngine.isSynchronizing, privacy: .public)"
          )
        }
      #endif
    }

    let database = try SQLiteData.defaultDatabase(path: path, configuration: configuration)
    if context == .live {
      syncStartGate.repeatBootstrapSuspensionIfExpired {
        NotificationCenter.default.post(name: Database.suspendNotification, object: nil)
      }
    }
    var migrator = YesChefSchema.migrator()
    #if DEBUG
      // Opt-in only. eraseDatabaseOnSchemaChange wipes the entire store whenever GRDB
      // decides the on-disk schema differs from the migration-defined one — and
      // SQLiteData's SyncEngine installs triggers on the synced tables at runtime, so
      // that comparison drifts on an ordinary rebuild and nukes the dogfood library
      // ("my database is gone"). Gate it behind an explicit launch argument: add
      // -YesChefEraseDatabaseOnSchemaChange to the scheme only when you actually want a
      // clean-slate dev DB, instead of firing on every DEBUG launch.
      migrator.eraseDatabaseOnSchemaChange = eraseDatabaseOnSchemaChange
        ?? ProcessInfo.processInfo.arguments.contains("-YesChefEraseDatabaseOnSchemaChange")
    #endif

    try migrator.migrate(database)
    try database.write { db in
      try RecipeChatStore.pruneMessages(olderThan: RecipeChatStore.cutoff(now: Date()), in: db)
    }
    defaultDatabase = database
    syncEngineAvailable = false
    switch syncMode {
    case .disabled:
      break
    case let .configured(startImmediately):
      defaultSyncEngine = try YesChefCloudSync.makeSyncEngine(
        for: database,
        startImmediately: startImmediately
      )
      syncEngineAvailable = true
    }
  }

  /// Runs only the app's append-only migrator against an isolated restore candidate. It never
  /// honors the DEBUG erase switch: a backup is recovery data, not a disposable dev database.
  public static func migrateRestoreCandidate(at databaseURL: URL) throws {
    // SQLiteData deliberately gives test-context databases an ephemeral path even when one is
    // supplied. This scoped live context makes the explicit restore-candidate path authoritative;
    // it does not use the app's shared-store URL.
    try withDependencies {
      $0.context = .live
    } operation: {
      var dependencies = DependencyValues()
      try dependencies.bootstrapDatabase(
        path: databaseURL.path,
        syncMode: .disabled,
        eraseDatabaseOnSchemaChange: false
      )
      try dependencies.defaultDatabase.close()
    }
  }

  public mutating func migrateLegacyAISettingsIfNeeded(tasteProfile: String?) throws {
    @Dependency(\.defaultDatabase) var database
    @Dependency(\.date.now) var now
    try database.write { db in
      try AISettingsRepository.migrateLegacyTasteProfileIfNeeded(tasteProfile, in: db, now: now)
    }
  }
}

private func recipeSyncMetadataStates(
  for recordType: String,
  primaryKeys: [String]? = nil,
  in db: Database
) throws -> [RecipeSyncMetadataState] {
  let metadataIDs: [SyncMetadata.ID]
  let serverRecords: [CKRecord?]
  if let primaryKeys {
    metadataIDs = try SyncMetadata
      .where { $0.recordType.eq(recordType) && $0.recordPrimaryKey.in(primaryKeys) }
      .select(\.id)
      .fetchAll(db)
    serverRecords = try SyncMetadata
      .where {
        $0.recordType.eq(recordType)
          && $0.recordPrimaryKey.in(primaryKeys)
          && $0.hasLastKnownServerRecord
      }
      .select(\.lastKnownServerRecord)
      .fetchAll(db)
  } else {
    metadataIDs = try SyncMetadata
      .where { $0.recordType.eq(recordType) }
      .select(\.id)
      .fetchAll(db)
    serverRecords = try SyncMetadata
      .where { $0.recordType.eq(recordType) && $0.hasLastKnownServerRecord }
      .select(\.lastKnownServerRecord)
      .fetchAll(db)
  }
  guard !metadataIDs.isEmpty else { return [] }

  let confirmedRecordNames = Set(
    serverRecords.compactMap { $0 }
      .filter { $0.recordChangeTag != nil }
      .map { $0.recordID.recordName }
  )
  return metadataIDs.map { metadataID in
    RecipeSyncMetadataState(
      recordID: RecipeSyncRecordID(table: metadataID.recordType, primaryKey: metadataID.recordPrimaryKey),
      hasServerChangeTag: confirmedRecordNames.contains("\(metadataID.recordPrimaryKey):\(metadataID.recordType)")
    )
  }
}

public enum YesChefDataPasses {
  // Raise codeVersion when the pass list, or what a pass does, changes. The file version independently
  // re-runs passes when promoted kitchen knowledge changes.
  private static let codeVersion = 7
  public static var currentVersion: Int { codeVersion + BuiltInKnowledge.current.version }

  public static func runIfNeeded(in database: any DatabaseWriter) async {
    await runIfNeeded(in: database, knowledge: .current, beforePass: { _ in })
  }

  static func runIfNeeded(
    in database: any DatabaseWriter,
    beforePass: @escaping @Sendable (Int) throws -> Void
  ) async {
    await runIfNeeded(in: database, knowledge: .current, beforePass: beforePass)
  }

  static func runIfNeeded(
    in database: any DatabaseWriter,
    knowledge: BuiltInKnowledge,
    beforePass: @escaping @Sendable (Int) throws -> Void
  ) async {
    let needsAllPasses: Bool
    do {
      let (version, queuedCount) = try await database.read { db in
        let version = try Int.fetchOne(db, sql: "SELECT version FROM localDataPassState WHERE id = 1") ?? 0
        let queuedCount = try Int.fetchOne(db, sql: "SELECT count(*) FROM recipeSyncRepairQueue") ?? 0
        return (version, queuedCount)
      }
      needsAllPasses = version < currentVersion
      guard needsAllPasses || queuedCount > 0 else {
        AppLog.performance.log("data-passes skipped version=\(version, privacy: .public)")
        return
      }
    } catch {
      reportFailure("version check", error)
      return
    }

    let passes: [(String, @Sendable (Database) throws -> Void)] = [
      ("starter facets", { db in
        let audit = try CategoryRepository.seedStarterFacets(in: db)
        for id in audit.seededFacetIDs {
          if let row = try Facet.find(id).fetchOne(db) { try SeedSyncBaseline.store(row, id: id, in: db) }
        }
        for id in audit.seededCategoryIDs {
          if let row = try Category.find(id).fetchOne(db) { try SeedSyncBaseline.store(row, id: id, in: db) }
        }
        if audit.requiresReview { AppLog.dataIntegrity.warning("\(audit.logSummary, privacy: .public)") }
      }),
      ("AI settings default", { db in
        if try AISettingsRecord.fetchAll(db).isEmpty {
          let settings = AISettingsRepository.defaultSettings(now: Date())
          try AISettingsRepository.save(settings, in: db)
          if let row = try AISettingsRecord.find(settings.id).fetchOne(db) {
            try SeedSyncBaseline.store(row, id: row.id, in: db)
          }
        }
      }),
      ("variation anchors", { db in
        let audit = try RecipeRepository.backfillVariationAnchors(in: db)
        if audit.hasFindings { AppLog.dataIntegrity.warning("\(audit.logSummary, privacy: .public)") }
      }),
      ("ingredient ranges", { db in
        let audit = try RecipeRepository.reparseIngredientRanges(in: db)
        if audit.hasFindings { AppLog.dataIntegrity.warning("\(audit.logSummary, privacy: .public)") }
      }),
      ("ingredient re-parse", { db in
        let audit = try RecipeRepository.reparseIngredientLines(in: db)
        if audit.hasFindings {
          AppLog.dataIntegrity.warning("\(audit.logSummary, privacy: .public)")
          AppLog.dataIntegrity.debug("\(audit.debugLogSummary, privacy: .public)")
        }
      }),
      ("canonical names", { db in
        let updated = try GroceryCanonicalNameCache.refreshStale(in: db)
        if updated > 0 { AppLog.dataIntegrity.notice("canonical-name-refresh updatedCount=\(updated, privacy: .public)") }
      }),
      ("knowledge cleanup", { db in
        let deleted = try BuiltInKnowledgeCleanup.run(in: db, knowledge: knowledge)
        if deleted > 0 { AppLog.dataIntegrity.notice("built-in-knowledge-cleanup deletedCount=\(deleted, privacy: .public)") }
      }),
      ("cuisine and course", { db in
        let audit = try RecipeRepository.backfillCuisineCourseFacets(in: db)
        if audit.hasFindings { AppLog.dataIntegrity.warning("\(audit.logSummary, privacy: .public)") }
      }),
      ("values lost to editing", { db in
        let audit = try RecipeRepository.restoreValuesLostToEditing(in: db)
        AppLog.dataIntegrity.notice("editing-value-repair ratings=\(audit.ratings, privacy: .public) totals=\(audit.totals, privacy: .public)")
      }),
      ("sync repair", { db in
        // A store without a sync engine has no CloudKit metadata to repair.
        guard try Int.fetchOne(db, sql: """
          SELECT count(*) FROM pragma_table_list
          WHERE type = 'table' AND name = 'sqlitedata_icloud_metadata'
          """) == 1 else { return }
        try db.inSavepoint {
          let states = try recipeSyncMetadataStates(for: Recipe.tableName, in: db)
          let tables = Set(try String.fetchAll(db, sql: #"SELECT "tableName" FROM "sqlitedata_icloud_recordTypes""#))
          let audit = try RecipeSyncRepair.run(
            recipeMetadata: states,
            syncedTableNames: tables,
            childMetadataFor: { table, primaryKeys, db in
              var result: [RecipeSyncMetadataState] = []
              for start in stride(from: 0, to: primaryKeys.count, by: 500) {
                let chunk = Array(primaryKeys[start..<min(start + 500, primaryKeys.count)])
                result.append(contentsOf: try recipeSyncMetadataStates(for: table, primaryKeys: chunk, in: db))
              }
              return result
            },
            in: db
          )
          if audit.hasFindings { AppLog.dataIntegrity.warning("\(audit.logSummary, privacy: .public)") }
          return .commit
        }
      }),
    ]
    var succeeded = true
    for (index, pass) in passes.enumerated() {
      // Sync repair is last: its queue needs another launch after parents are confirmed.
      guard needsAllPasses || index == passes.count - 1 else { continue }
      let start = ContinuousClock.now
      do {
        try await database.write { db in
          try beforePass(index)
          try pass.1(db)
        }
      } catch {
        succeeded = false
        reportFailure(pass.0, error)
      }
      let duration = start.duration(to: .now)
      AppLog.performance.log("data-pass \(pass.0, privacy: .public) duration=\(String(describing: duration), privacy: .public)")
    }
    guard succeeded && needsAllPasses else { return }
    do {
      try await database.write { db in
        try db.execute(sql: "INSERT OR REPLACE INTO localDataPassState (id, version) VALUES (1, ?)", arguments: [currentVersion])
      }
    } catch {
      reportFailure("version write", error)
    }
  }

  private static func reportFailure(_ pass: String, _ error: any Error) {
    let message = "data pass \(pass) failed: \(error)"
    AppLog.dataIntegrity.error("\(message, privacy: .public)")
    reportIssue(message)
  }
}
