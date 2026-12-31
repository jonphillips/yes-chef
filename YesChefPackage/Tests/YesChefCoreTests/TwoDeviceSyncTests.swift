import CloudKit
import Dependencies
import Foundation
@testable import SQLiteData
import Testing
@testable import YesChefCore

@Suite(.serialized)
struct TwoDeviceSyncTests {
  @Test func freshDeviceKeepsRenamedAndHiddenLabels() async throws {
    let ipad = try SyncTestDevice()
    try await ipad.launch()
    let (facetID, categoryID) = try await ipad.database.write { db in
      let facet = try #require(try Facet.fetchAll(db).first)
      var category = try #require(try Category.fetchAll(db).first)
      var renamed = facet
      renamed.name = "My labels"
      category.hidden = true
      try Facet.upsert { renamed }.execute(db)
      try Category.upsert { category }.execute(db)
      return (facet.id, category.id)
    }
    try await ipad.sync()
    let iphone = try SyncTestDevice(cloudOf: ipad)
    try await iphone.launch()
    try await iphone.sync()
    try await ipad.receiveCloud(of: iphone)
    for device in [ipad, iphone] {
      let (facet, category) = try await device.database.read { db in
        (try Facet.find(facetID).fetchOne(db), try Category.find(categoryID).fetchOne(db))
      }
      #expect(facet?.name == "My labels")
      #expect(category?.hidden == true)
    }
    try await iphone.database.write { db in
      var facet = try #require(try Facet.find(facetID).fetchOne(db))
      facet.name = "Phone edit"
      try Facet.upsert { facet }.execute(db)
    }
    try await iphone.sync()
    try await ipad.receiveCloud(of: iphone)
    #expect(try await ipad.database.read { try Facet.find(facetID).fetchOne($0)?.name } == "Phone edit")
  }

  @Test func freshDeviceKeepsAIPreferencesAndMergesAnEarlyEdit() async throws {
    let ipad = try SyncTestDevice()
    try await ipad.launch()
    try await ipad.sync()
    try await ipad.database.write { db in
      var settings = try AISettingsRepository.currentSettings(in: db)
      settings.tasteProfile = "Bold"
      settings.chefItUpPreference = "Crisp"
      try AISettingsRepository.save(settings, in: db)
    }
    try await ipad.sync()
    let iphone = try SyncTestDevice(cloudOf: ipad)
    await YesChefDataPasses.runIfNeeded(in: iphone.database)
    try await iphone.database.write { db in
      let opened = try AISettingsRepository.currentSettings(in: db)
      var edited = opened
      edited.serveWithPreference = "Greens"
      _ = try AISettingsRepository.save(edited, opened: opened, in: db, now: t0)
    }
    try await iphone.launch()
    try await iphone.sync()
    try await ipad.receiveCloud(of: iphone)
    for device in [ipad, iphone] {
      let settings = try await device.database.read { try AISettingsRepository.currentSettings(in: $0) }
      #expect(settings.tasteProfile == "Bold")
      #expect(settings.chefItUpPreference == "Crisp")
      #expect(settings.serveWithPreference == "Greens")
    }
  }

  @Test func sentDefaultsNeverGetANewBaseline() async throws {
    let device = try SyncTestDevice()
    try await device.launch()
    try await device.sync()
    try await device.database.write { db in
      let facet = try #require(try Facet.fetchAll(db).first)
      let before = try Data.fetchOne(db, sql: """
        SELECT _lastKnownServerRecordAllFields FROM sqlitedata_icloud_metadata
        WHERE recordType = 'facets' AND recordPrimaryKey = ?
        """, arguments: [facet.id.uuidString.lowercased()])
      try SeedSyncBaseline.store(facet, id: facet.id, in: db)
      let after = try Data.fetchOne(db, sql: """
        SELECT _lastKnownServerRecordAllFields FROM sqlitedata_icloud_metadata
        WHERE recordType = 'facets' AND recordPrimaryKey = ?
        """, arguments: [facet.id.uuidString.lowercased()])
      #expect(before != nil)
      #expect(after == before)
    }
  }

  @Test func freshDeviceKeepsAIPreferencesWithoutAnEdit() async throws {
    let ipad = try SyncTestDevice()
    try await ipad.launch()
    try await ipad.sync()
    try await ipad.database.write { db in
      var settings = try AISettingsRepository.currentSettings(in: db)
      settings.tasteProfile = "Bright"
      settings.readerFeedbackPreference = "Focus on timing"
      try AISettingsRepository.save(settings, in: db)
    }
    try await ipad.sync()
    let iphone = try SyncTestDevice(cloudOf: ipad)
    await YesChefDataPasses.runIfNeeded(in: iphone.database)
    try await iphone.database.write { db in
      let opened = try AISettingsRepository.currentSettings(in: db)
      _ = try AISettingsRepository.save(opened, opened: opened, in: db, now: t0)
    }
    try await iphone.launch()
    try await iphone.sync()
    try await ipad.receiveCloud(of: iphone)
    for device in [ipad, iphone] {
      let settings = try await device.database.read { try AISettingsRepository.currentSettings(in: $0) }
      #expect(settings.tasteProfile == "Bright")
      #expect(settings.readerFeedbackPreference == "Focus on timing")
    }
  }

  @Test func savingAnOpenEditorKeepsAnIngredientAddedOnAnotherDevice() async throws {
    let ipad = try SyncTestDevice()
    try await ipad.launch()
    let id = try await ipad.database.write { db in
      try RecipeRepository.save(draft: .init(title: "Soup", ingredientText: "Salt"),
        in: db, now: t0, uuid: { UUID() })
    }
    try await ipad.sync()
    let iphone = try SyncTestDevice(cloudOf: ipad)
    try await iphone.launch()
    try await iphone.engine.private.fetchChanges(CKSyncEngine.FetchChangesOptions())
    try await iphone.sync()
    try await ipad.receiveCloud(of: iphone)
    let opened = try await ipad.database.read { db in
      RecipeEditorDraft(detail: try #require(try RecipeRepository.fetchDetail(recipeID: id, in: db)))
    }
    try await iphone.database.write { db in
      let detail = try #require(try RecipeRepository.fetchDetail(recipeID: id, in: db))
      let before = RecipeEditorDraft(detail: detail)
      var edited = before
      edited.favorite = true
      edited.ingredientSections[0].text += "\nPepper"
      _ = try RecipeRepository.save(draft: edited, opened: before, in: db, now: t0, uuid: { UUID() })
    }
    try await iphone.sync()
    try await ipad.receiveCloud(of: iphone)
    try await ipad.database.write { db in
      var edited = opened
      edited.title = "Stew"
      _ = try RecipeRepository.save(draft: edited, opened: opened, in: db, now: t0, uuid: { UUID() })
    }
    try await ipad.sync()
    try await iphone.receiveCloud(of: ipad)
    for device in [ipad, iphone] {
      let detail = try await device.database.read { db in
        try #require(try RecipeRepository.fetchDetail(recipeID: id, in: db))
      }
      #expect(detail.recipe.title == "Stew")
      #expect(detail.recipe.favorite)
      #expect(Set(detail.ingredientLines.map(\.originalText)) == ["Salt", "Pepper"])
    }
  }

  @Test func addingASourceOnTwoDevicesShowsTheSameSource() async throws {
    let ipad = try SyncTestDevice()
    try await ipad.launch()
    try await ipad.database.write { db in
      try Recipe.insert { Recipe(id: UUID(1), title: "Soup", dateCreated: t0, dateModified: t0) }.execute(db)
    }
    try await ipad.sync()
    let iphone = try SyncTestDevice(cloudOf: ipad)
    try await iphone.launch()
    try await iphone.engine.private.fetchChanges(CKSyncEngine.FetchChangesOptions())
    try await iphone.sync()
    try await ipad.receiveCloud(of: iphone)
    for (device, name) in [(ipad, "Grandma"), (iphone, "Grandma's card")] {
      try await device.database.write { db in
        let detail = try #require(try RecipeRepository.fetchDetail(recipeID: UUID(1), in: db))
        var draft = RecipeEditorDraft(detail: detail)
        draft.sourceName = name
        try RecipeRepository.save(draft: draft, in: db, now: t0, uuid: { UUID() })
      }
    }
    try await ipad.sync()
    try await iphone.receiveCloud(of: ipad)
    try await iphone.sync()
    try await ipad.receiveCloud(of: iphone)
    var shown: [RecipeSource.ID] = []
    for device in [ipad, iphone] {
      let sources = try await device.database.read { try RecipeSource.fetchAll($0) }
      #expect(sources.count == 2)
      let detail = try await device.database.read { try RecipeRepository.fetchDetail(recipeID: UUID(1), in: $0) }
      let shownID = try #require(detail?.source?.id)
      #expect(shownID == sources.map(\.id).min { $0.uuidString < $1.uuidString })
      shown.append(shownID)
    }
    #expect(shown[0] == shown[1])
    try await ipad.database.write { db in
      let detail = try #require(try RecipeRepository.fetchDetail(recipeID: UUID(1), in: db))
      var draft = RecipeEditorDraft(detail: detail)
      draft.sourceName = "Updated"
      try RecipeRepository.save(draft: draft, in: db, now: t0, uuid: { UUID() })
    }
    try await ipad.sync(thenFetch: false)
    try await iphone.receiveCloud(of: ipad)
    let replacement = try await iphone.database.read { try RecipeSource.fetchAll($0) }
    #expect(replacement.count == 1)
    #expect(replacement.first?.name == "Updated")
  }

  @Test func unrelatedSavesRemoveOnlyTheLosingSourceOnBothDevices() async throws {
    let ipad = try SyncTestDevice()
    try await ipad.launch()
    try await ipad.database.write { db in
      try Recipe.insert { Recipe(id: UUID(1), title: "Soup", dateCreated: t0, dateModified: t0) }.execute(db)
      for id in [UUID(2), UUID(3)] {
        try RecipeSource.insert { RecipeSource(id: id, recipeID: UUID(1), name: id.uuidString) }.execute(db)
      }
    }
    try await ipad.sync()
    let iphone = try SyncTestDevice(cloudOf: ipad)
    try await iphone.launch()
    try await iphone.engine.private.fetchChanges(CKSyncEngine.FetchChangesOptions())
    try await iphone.sync()
    try await ipad.receiveCloud(of: iphone)
    for device in [ipad, iphone] {
      try await device.database.write { db in
        try db.execute(sql: "CREATE TEMP TABLE sourceWrites (count INTEGER)")
        for operation in ["INSERT", "UPDATE"] {
          try db.execute(sql: "CREATE TEMP TRIGGER trackSource\(operation) AFTER \(operation) ON recipeSources BEGIN INSERT INTO sourceWrites VALUES (1); END")
        }
        let detail = try #require(try RecipeRepository.fetchDetail(recipeID: UUID(1), in: db))
        var draft = RecipeEditorDraft(detail: detail)
        draft.summary = "Summary only"
        try RecipeRepository.save(draft: draft, in: db, now: t0, uuid: { UUID() })
        #expect(try RecipeSource.fetchAll(db).map(\.id) == [UUID(2)])
        #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM sourceWrites") == 0)
        for operation in ["INSERT", "UPDATE"] {
          try db.execute(sql: "DROP TRIGGER trackSource\(operation)")
        }
        try db.execute(sql: "DROP TABLE sourceWrites")
      }
    }
  }

  @Test func recipeReadersChooseTheLowestSourceRegardlessOfArrivalOrder() throws {
    for ids in [[UUID(2), UUID(3)], [UUID(3), UUID(2)]] {
      try syncTestDatabase().write { db in
        let recipeID = UUID(1)
        try Recipe.insert { Recipe(id: recipeID, title: "Soup", dateCreated: t0, dateModified: t0) }.execute(db)
        for id in ids {
          try RecipeSource.insert { RecipeSource(id: id, recipeID: recipeID, name: id.uuidString) }.execute(db)
        }
        #expect(try RecipeSource.fetchAll(db).first?.id == ids[0])
        #expect(try RecipeRepository.fetchDetail(recipeID: recipeID, in: db)?.source?.id == UUID(2))
        #expect(try RecipeListRequest().fetch(db).first?.source?.id == UUID(2))
      }
    }
  }

  @Test func duplicateSourcesSurviveExports() async {
    await #expect(processExitsWith: .success) {
      try syncTestDatabase().write { db in
        let recipeID = UUID(1)
        try Recipe.insert { Recipe(id: recipeID, title: "Soup", dateCreated: t0, dateModified: t0) }.execute(db)
        for id in [UUID(2), UUID(3)] {
          try RecipeSource.insert { RecipeSource(id: id, recipeID: recipeID, name: id.uuidString) }.execute(db)
        }
        _ = try ChatAccessExportBuilder.build(in: db, generatedAt: t0, device: "test")
        #expect(try CookbookPayload.bundles(in: db).first?.source?.id == UUID(2))
        #expect(try CookbookPayload.bundle(for: recipeID, in: db)?.source?.id == UUID(2))
        _ = try CookbookPayload.identityKeys(in: db)
      }
    }
  }

  @Test func duplicateFacetsSurviveCoverage() async {
    await #expect(processExitsWith: .success) {
      let facets = [Facet(id: UUID(4), name: "Season", sortOrder: 0, dateCreated: t0),
        Facet(id: UUID(5), name: "Season", sortOrder: 0, dateCreated: t0)]
      _ = RecipeFacetCoverage(recipes: [], recipeCategories: [], categories: [], facets: facets)
    }
  }

  @Test func unchangedSourceKeepsItsIDAndChangedSourcesStayWhole() throws {
    try syncTestDatabase().write { db in
      let recipeID = UUID(1)
      try Recipe.insert { Recipe(id: recipeID, title: "Soup", dateCreated: t0, dateModified: t0) }.execute(db)
      let original = RecipeSource(id: UUID(2), recipeID: recipeID, name: "Book", url: "old",
        author: "Author", importedFrom: "Import", dateImported: t0)
      try RecipeSource.insert { original }.execute(db)
      let detail = try #require(try RecipeRepository.fetchDetail(recipeID: recipeID, in: db))
      var draft = RecipeEditorDraft(detail: detail)
      try db.execute(sql: "CREATE TEMP TABLE sourceUpdates (count INTEGER)")
      try db.execute(sql: "CREATE TEMP TRIGGER trackSourceUpdate AFTER UPDATE ON recipeSources BEGIN INSERT INTO sourceUpdates VALUES (1); END")
      draft.summary = "Edited"
      try RecipeRepository.save(draft: draft, in: db, now: t0, uuid: { UUID() })
      #expect(try RecipeSource.shown(in: RecipeSource.fetchAll(db))?.id == original.id)
      #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM sourceUpdates") == 0)
      draft.sourceURL = "new"
      try RecipeRepository.save(draft: draft, in: db, now: t0, uuid: { UUID() })
      let replacement = try #require(try RecipeSource.shown(in: RecipeSource.fetchAll(db)))
      #expect(replacement.id != original.id)
      #expect(replacement.url == "new")
      #expect(replacement.author == "Author")
      #expect(replacement.importedFrom == "Import")
      #expect(replacement.dateImported == t0)
    }
  }

  @Test func categoryReconciliationKeepsTheLowestDuplicateID() async {
    await #expect(processExitsWith: .success) {
      try syncTestDatabase().write { db in
      let recipeID = UUID(1), categoryID = UUID(2)
      try Recipe.insert { Recipe(id: recipeID, title: "Soup", dateCreated: t0, dateModified: t0) }.execute(db)
      try YesChefCore.Category.insert {
        YesChefCore.Category(id: categoryID, name: "Soup", sortOrder: 0, dateCreated: t0)
      }.execute(db)
      for id in [UUID(4), UUID(3)] {
        try RecipeCategory.insert { RecipeCategory(id: id, recipeID: recipeID, categoryID: categoryID) }.execute(db)
      }
      try RecipeRepository.reconcileCategories(["Soup"], recipeID: recipeID, in: db, now: t0, uuid: { UUID() })
      #expect(try RecipeCategory.fetchAll(db).map(\.id) == [UUID(3)])
      }
    }
  }

  @Test func provenanceOnlySourceSurvivesAnUnrelatedSave() throws {
    try syncTestDatabase().write { db in
      let recipeID = UUID(1)
      try Recipe.insert { Recipe(id: recipeID, title: "Soup", dateCreated: t0, dateModified: t0) }.execute(db)
      let source = RecipeSource(id: UUID(2), recipeID: recipeID, importedFrom: "Cookbook", dateImported: t0)
      try RecipeSource.insert { source }.execute(db)
      var draft = RecipeEditorDraft(detail: try #require(try RecipeRepository.fetchDetail(recipeID: recipeID, in: db)))
      draft.summary = "Edited"
      try RecipeRepository.save(draft: draft, in: db, now: t0, uuid: { UUID() })
      #expect(try RecipeSource.find(source.id).fetchOne(db) == source)
    }
  }

  @Test func twoOfflineSourceChangesRemainWhole() async throws {
    let ipad = try SyncTestDevice()
    try await ipad.launch()
    try await ipad.database.write { db in
      try Recipe.insert { Recipe(id: UUID(1), title: "Soup", dateCreated: t0, dateModified: t0) }.execute(db)
      try RecipeSource.insert {
        RecipeSource(id: UUID(2), recipeID: UUID(1), name: "Original", url: "old", author: "Original")
      }.execute(db)
    }
    try await ipad.sync()
    let iphone = try SyncTestDevice(cloudOf: ipad)
    try await iphone.launch()
    try await iphone.engine.private.fetchChanges(CKSyncEngine.FetchChangesOptions())
    try await iphone.sync()
    try await ipad.receiveCloud(of: iphone)
    for (device, name) in [(ipad, "A"), (iphone, "B")] {
      try await device.database.write { db in
        var draft = RecipeEditorDraft(detail: try #require(try RecipeRepository.fetchDetail(recipeID: UUID(1), in: db)))
        draft.sourceURL = name
        draft.sourceAuthor = name
        try RecipeRepository.save(draft: draft, in: db, now: t0, uuid: { UUID() })
      }
    }
    try await ipad.sync()
    try await iphone.receiveCloud(of: ipad)
    try await iphone.sync()
    try await ipad.receiveCloud(of: iphone)
    for device in [ipad, iphone] {
      let sources = try await device.database.read { try RecipeSource.fetchAll($0) }
      #expect(sources.count == 2)
      #expect(Set(sources.compactMap(\.url)) == ["A", "B"])
      #expect(sources.allSatisfy { $0.url == $0.author })
    }
  }

  @Test func twoDevicesPickTheSameDefaultGroceryList() throws {
    func survivor(_ lists: [(id: Int, age: Double)]) throws -> UUID {
      try syncTestDatabase().write { db in
        for list in lists {
          try GroceryList.insert {
            GroceryList(id: UUID(list.id), title: GroceryRepository.defaultListTitle, sortOrder: 0, isDefault: true,
              dateCreated: t0.addingTimeInterval(-list.age), dateModified: t0)
          }.execute(db)
        }
        return try GroceryRepository.ensureDefaultList(in: db, now: t0, uuid: { UUID() })
      }
    }
    // The older list wins, even with the higher ID.
    #expect(try survivor([(1, 0), (2, 60)]) == UUID(2))
    #expect(try survivor([(2, 60), (1, 0)]) == UUID(2))
    // Created at the same moment, the lower ID wins.
    #expect(try survivor([(1, 0), (2, 0)]) == UUID(1))
    #expect(try survivor([(2, 0), (1, 0)]) == UUID(1))
  }

  @Test func addingAGuestKeepsAGuestThatTwoDevicesCreated() throws {
    try syncTestDatabase().write { db in
      let day = Calendar.current.startOfDay(for: t0)
      for id in [UUID(1), UUID(2)] {
        try Guest.insert { Guest(id: id, name: "Beth", dateCreated: t0, dateModified: t0) }.execute(db)
      }
      try Guest.insert { Guest(id: UUID(3), name: "Tony", dateCreated: t0, dateModified: t0) }.execute(db)
      try MealGuest.insert {
        MealGuest(id: UUID(4), guestID: UUID(2), day: day, mealSlot: .dinner, dateCreated: t0)
      }.execute(db)
      try GuestRepository.setGuests([UUID(2), UUID(3)], openedWith: [UUID(2)], day: day,
        mealSlot: .dinner, in: db, now: t0)
      #expect(try MealGuestsRequest().fetch(db).flatMap(\.guests).map(\.name) == ["Beth", "Tony"])
    }
  }

  @Test func guestSelectionAddsTheSurvivingID() throws {
    try syncTestDatabase().write { db in
      for id in [UUID(1), UUID(2)] {
        try Guest.insert { Guest(id: id, name: "Beth", dateCreated: t0, dateModified: t0) }.execute(db)
      }
      let day = Calendar.current.startOfDay(for: t0)
      try GuestRepository.setGuests([UUID(2)], openedWith: [], day: day, mealSlot: .dinner, in: db, now: t0)
      #expect(try MealGuest.fetchAll(db).map(\.guestID) == [UUID(1)])
    }
  }

  @Test func guestActionsResolveMergedIDs() throws {
    for action in 0..<3 {
      try syncTestDatabase().write { db in
        for id in [UUID(1), UUID(2)] {
          try Guest.insert { Guest(id: id, name: "Beth", dateCreated: t0, dateModified: t0) }.execute(db)
        }
        switch action {
        case 0:
          try GuestRepository.rename(UUID(2), to: "Bethany", in: db, now: t0)
          #expect(try Guest.find(UUID(1)).fetchOne(db)?.name == "Bethany")
        case 1:
          try GuestRepository.updateNotes(UUID(2), notes: "No salt", in: db, now: t0)
          #expect(try Guest.find(UUID(1)).fetchOne(db)?.notes == "No salt")
        default:
          try GuestRepository.delete(UUID(2), in: db, now: t0)
          #expect(try Guest.fetchAll(db).isEmpty)
        }
      }
    }
  }

  @Test func guestSheetChangesPreserveConcurrentAttendance() throws {
    try syncTestDatabase().write { db in
      let day = Calendar.current.startOfDay(for: t0)
      for id in [UUID(1), UUID(2), UUID(3)] {
        try Guest.insert { Guest(id: id, name: id.uuidString, dateCreated: t0, dateModified: t0) }.execute(db)
      }
      try GuestRepository.setGuests([UUID(1), UUID(2)], day: day, mealSlot: .dinner, in: db, now: t0)
      try GuestRepository.setGuests([UUID(3)], openedWith: [UUID(1)], day: day, mealSlot: .dinner, in: db, now: t0)
      #expect(Set(try MealGuest.fetchAll(db).map(\.guestID)) == [UUID(2), UUID(3)])
    }
  }

  /// Two devices holding the same rows, both fully synced.
  private func syncedPair(
    _ seed: @escaping @Sendable (Database) throws -> Void
  ) async throws -> (ipad: SyncTestDevice, iphone: SyncTestDevice) {
    let ipad = try SyncTestDevice()
    try await ipad.launch()
    try await ipad.database.write { try seed($0) }
    try await ipad.sync()
    let iphone = try SyncTestDevice(cloudOf: ipad)
    try await iphone.launch()
    try await iphone.engine.private.fetchChanges(CKSyncEngine.FetchChangesOptions())
    try await iphone.sync()
    try await ipad.receiveCloud(of: iphone)
    return (ipad, iphone)
  }

  private func groceriesMovedThenListDeleted(syncingBetween: Bool) async throws -> (ipad: Int, iphone: Int, items: Int) {
    let (ipad, iphone) = try await syncedPair { db in
      for (id, title) in [(10, "Old"), (11, "New")] {
        try GroceryList.insert {
          GroceryList(id: UUID(id), title: title, sortOrder: id, isDefault: id == 11, dateCreated: t0, dateModified: t0)
        }.execute(db)
      }
      try GroceryRepository.addCustomItem(
        title: "leeks", itemID: UUID(12), sourceID: UUID(13), groceryListID: UUID(10), in: db, now: t0, uuid: { UUID() })
    }
    try await ipad.database.write { db in
      _ = try GroceryRepository.moveItems([UUID(12)], toListID: UUID(11), in: db, now: t0)
    }
    if syncingBetween {
      try await ipad.sync(thenFetch: false)
      try await iphone.receiveCloud(of: ipad)
    }
    try await ipad.database.write { db in _ = try GroceryRepository.deleteList(listID: UUID(10), in: db, now: t0) }
    try await ipad.sync(thenFetch: false)
    try await iphone.receiveCloud(of: ipad)
    let onIPad = try await ipad.database.read { try GroceryItemSource.fetchCount($0) }
    let (onIPhone, items) = try await iphone.database.read {
      (try GroceryItemSource.fetchCount($0), try GroceryItem.fetchCount($0))
    }
    return (onIPad, onIPhone, items)
  }

  @Test func movingGroceriesThenDeletingTheListKeepsTheirSourcesOnTheOtherDevice() async throws {
    let result = try await groceriesMovedThenListDeleted(syncingBetween: false)
    #expect(result.items == 1)
    #expect(result.ipad == 1)
    #expect(result.iphone == 1)
  }

  /// Control, expected to pass.
  @Test func controlMovingGroceriesAndSyncingBeforeDeletingTheList() async throws {
    let result = try await groceriesMovedThenListDeleted(syncingBetween: true)
    #expect(result.iphone == 1)
  }

  /// What `HandoffReviewCoordinator.commitWorkbenchDraftRecipe` does in one write.
  @Test func replacingAWorkingRecipeKeepsItsLinkOnTheOtherDevice() async throws {
    let (ipad, iphone) = try await syncedPair { db in
      try Recipe.insert {
        Recipe(id: UUID(1), title: "Draft 1", libraryPlacement: .reference, dateCreated: t0, dateModified: t0)
      }.execute(db)
      try Workbench.insert {
        Workbench(id: UUID(2), title: "Chili", draftRecipeID: UUID(1), sortOrder: 0, dateCreated: t0, dateModified: t0)
      }.execute(db)
    }
    try await ipad.database.write { db in
      try WorkbenchRepository.removeDraftRecipe(workbenchID: UUID(2), in: db, now: t0)
      try WorkbenchRepository.createDraftRecipe(
        WorkbenchDraftRecipe(title: "Draft 2", rationale: ""), for: UUID(2), in: db, now: t0, uuid: { UUID() })
    }
    try await ipad.sync(thenFetch: false)
    try await iphone.receiveCloud(of: ipad)
    let onIPad = try await ipad.database.read { try Workbench.find(UUID(2)).fetchOne($0)?.draftRecipeID }
    let (onIPhone, recipes) = try await iphone.database.read {
      (try Workbench.find(UUID(2)).fetchOne($0)?.draftRecipeID, try Recipe.fetchAll($0).map(\.title))
    }
    #expect(onIPad != nil)
    #expect(recipes == ["Draft 2"])
    #expect(onIPhone == onIPad)

    // Any later edit on the receiving device sends the blank link back.
    try await iphone.database.write { db in
      try WorkbenchRepository.updateWorkbenchTitle(workbenchID: UUID(2), title: "Best Chili", in: db, now: t0)
    }
    try await iphone.sync(thenFetch: false)
    try await ipad.receiveCloud(of: iphone)
    let afterEdit = try await ipad.database.read { try Workbench.find(UUID(2)).fetchOne($0) }
    #expect(afterEdit?.title == "Best Chili")
    #expect(afterEdit?.draftRecipeID == onIPad)
  }

  @Test func swappingADishThenDeletingTheOldRecipeKeepsTheDishLinkedOnTheOtherDevice() async throws {
    let (ipad, iphone) = try await syncedPair { db in
      for id in [1, 2] {
        try Recipe.insert { Recipe(id: UUID(id), title: "Recipe \(id)", dateCreated: t0, dateModified: t0) }.execute(db)
      }
      try MealPlanItem.insert {
        MealPlanItem(
          id: UUID(3), kind: .recipe, recipeID: UUID(1), title: "Recipe 1", scheduledDate: t0, mealSlot: .dinner,
          sortOrder: 0, dateCreated: t0, dateModified: t0)
      }.execute(db)
    }
    try await ipad.database.write { db in
      try MealCalendarRepository.saveItem(
        opened: try #require(try MealPlanItem.find(UUID(3)).fetchOne(db)),
        kind: .recipe,
        recipeID: UUID(2),
        title: "",
        on: t0,
        mealSlot: .dinner,
        notes: nil,
        ingredients: "",
        openedIngredients: "",
        in: db,
        now: t0,
        uuid: UUID.init
      )
    }
    try await ipad.database.write { db in
      try RecipeRepository.archive(recipeID: UUID(1), in: db, now: t0)
      try RecipeRepository.permanentlyDelete(recipeID: UUID(1), in: db)
    }
    try await ipad.sync(thenFetch: false)
    try await iphone.receiveCloud(of: ipad)
    let item = try await iphone.database.read { try MealPlanItem.find(UUID(3)).fetchOne($0) }
    #expect(item?.title == "Recipe 2")
    #expect(item?.recipeID == UUID(2))
  }
}

extension TwoDeviceSyncTests {
  @Test func fetchingBeforeSendingKeepsTheHiddenLabel() async throws {
    let ipad = try SyncTestDevice()
    try await ipad.launch()
    try await ipad.sync()
    let id = try await ipad.database.write { db in
      let category = try #require(try Category.fetchAll(db).first)
      try CategoryRepository.setCategoryHidden(categoryID: category.id, hidden: true, in: db)
      return category.id
    }
    try await ipad.sync()
    let iphone = try SyncTestDevice(cloudOf: ipad)
    try await iphone.launch()
    try await iphone.engine.private.fetchChanges(CKSyncEngine.FetchChangesOptions())
    try await iphone.sync()
    try await ipad.receiveCloud(of: iphone)
    #expect(try await ipad.database.read { try Category.find(id).fetchOne($0)?.hidden } == true)
    #expect(try await iphone.database.read { try Category.find(id).fetchOne($0)?.hidden } == true)
  }

  @Test func savingPreferencesAfterSyncKeepsOtherFields() async throws {
    let ipad = try SyncTestDevice()
    try await ipad.launch()
    try await ipad.sync()
    try await ipad.database.write { db in
      let opened = try AISettingsRepository.currentSettings(in: db)
      var edited = opened
      edited.tasteProfile = "Bright"
      _ = try AISettingsRepository.save(edited, opened: opened, in: db, now: t0)
    }
    try await ipad.sync()
    let iphone = try SyncTestDevice(cloudOf: ipad)
    try await iphone.launch()
    try await iphone.sync()
    try await iphone.database.write { db in
      let opened = try AISettingsRepository.currentSettings(in: db)
      var edited = opened
      edited.serveWithPreference = "Greens"
      _ = try AISettingsRepository.save(edited, opened: opened, in: db, now: t0)
    }
    try await iphone.sync()
    try await ipad.receiveCloud(of: iphone)
    let saved = try await ipad.database.read { try AISettingsRepository.currentSettings(in: $0) }
    #expect(saved.tasteProfile == "Bright")
    #expect(saved.serveWithPreference == "Greens")
  }

  @Test func seedsWithoutSyncMetadata() async throws {
    let database = try syncTestDatabase()
    #expect(try await database.read { try SeedSyncBaseline.isAvailable(in: $0) } == false)
    await YesChefDataPasses.runIfNeeded(in: database)
    let (facets, categories, settings) = try await database.read { db in
      (try Facet.fetchCount(db), try Category.fetchCount(db), try AISettingsRecord.fetchAll(db))
    }
    #expect(facets > 0)
    #expect(categories > 0)
    #expect(settings.count == 1)
    #expect(settings.first?.id == AISettingsRepository.singletonID)
  }

}

extension TwoDeviceSyncTests {
  @Test(arguments: [false, true])
  func independentEarlyPreferencesSurvive(fetchFirst: Bool) async throws {
    let ipad = try SyncTestDevice()
    try await ipad.launch()
    try await ipad.database.write { db in
      let opened = try AISettingsRepository.currentSettings(in: db)
      var edited = opened
      edited.tasteProfile = "Bold"
      _ = try AISettingsRepository.save(edited, opened: opened, in: db, now: t0)
    }
    try await ipad.sync()
    let iphone = try SyncTestDevice(cloudOf: ipad)
    await YesChefDataPasses.runIfNeeded(in: iphone.database)
    try await iphone.database.write { db in
      let opened = try AISettingsRepository.currentSettings(in: db)
      var edited = opened
      edited.serveWithPreference = "Greens"
      _ = try AISettingsRepository.save(edited, opened: opened, in: db, now: t0)
    }
    try await iphone.launch()
    if fetchFirst { try await iphone.engine.private.fetchChanges(CKSyncEngine.FetchChangesOptions()) }
    try await iphone.sync()
    try await ipad.receiveCloud(of: iphone)
    for device in [ipad, iphone] {
      let settings = try await device.database.read { try AISettingsRepository.currentSettings(in: $0) }
      #expect(settings.tasteProfile == "Bold")
      #expect(settings.serveWithPreference == "Greens")
    }
  }

  @Test(arguments: [false, true])
  func earlyHidePreservesTheOtherDevicesRename(fetchFirst: Bool) async throws {
    let ipad = try SyncTestDevice()
    try await ipad.launch()
    let id = try await ipad.database.write { db in
      let facet = try #require(try Facet.fetchAll(db).first)
      try CategoryRepository.renameFacet(facetID: facet.id, name: "Renamed", in: db)
      return facet.id
    }
    try await ipad.sync()
    let iphone = try SyncTestDevice(cloudOf: ipad)
    await YesChefDataPasses.runIfNeeded(in: iphone.database)
    try await iphone.database.write { db in
      try CategoryRepository.setFacetHidden(facetID: id, hidden: true, in: db)
    }
    try await iphone.launch()
    if fetchFirst { try await iphone.engine.private.fetchChanges(CKSyncEngine.FetchChangesOptions()) }
    try await iphone.sync()
    try await ipad.receiveCloud(of: iphone)
    for device in [ipad, iphone] {
      let facet = try await device.database.read { try Facet.find(id).fetchOne($0) }
      #expect(facet?.name == "Renamed")
      #expect(facet?.hidden == true)
    }
  }

  @Test func earlyEditSurvivesASecondStartBeforeSending() async throws {
    let device = try SyncTestDevice()
    try await device.launch()
    device.engine.stop()
    try await device.launch()
    try await device.database.write { db in
      let opened = try AISettingsRepository.currentSettings(in: db)
      var edited = opened
      edited.tasteProfile = "Bright"
      _ = try AISettingsRepository.save(edited, opened: opened, in: db, now: t0)
    }
    try await device.sync()
    let peer = try SyncTestDevice()
    try await peer.engine.start()
    try await peer.receiveCloud(of: device)
    #expect(try await peer.database.read { try AISettingsRepository.currentSettings(in: $0).tasteProfile } == "Bright")
  }

  @Test func emptyPeerReceivesAllStarterDefaults() async throws {
    let device = try SyncTestDevice()
    try await device.launch()
    try await device.sync()
    let peer = try SyncTestDevice()
    try await peer.engine.start()
    try await peer.receiveCloud(of: device)
    let source = try await device.database.read { db in
      (try Facet.fetchAll(db), try Category.fetchAll(db), try AISettingsRecord.fetchAll(db))
    }
    let destination = try await peer.database.read { db in
      (try Facet.fetchAll(db), try Category.fetchAll(db), try AISettingsRecord.fetchAll(db))
    }
    #expect(Set(source.0.map(\.id)) == Set(destination.0.map(\.id)))
    #expect(Set(source.1.map(\.id)) == Set(destination.1.map(\.id)))
    #expect(source.2 == destination.2)
  }

  @Test(arguments: [false, true])
  func olderEarlyEditDoesNotBeatNewerSyncedEdit(fetchFirst: Bool) async throws {
    let phone = try SyncTestDevice()
    await YesChefDataPasses.runIfNeeded(in: phone.database)
    try await phone.database.write { db in
      let opened = try AISettingsRepository.currentSettings(in: db)
      var edited = opened
      edited.tasteProfile = "Bright"
      _ = try AISettingsRepository.save(edited, opened: opened, in: db, now: t0)
      try db.execute(sql: "UPDATE sqlitedata_icloud_metadata SET userModificationTime = 100 WHERE recordType = 'aiSettings'")
    }
    let pad = try SyncTestDevice()
    try await pad.launch()
    try await pad.database.write { db in
      let opened = try AISettingsRepository.currentSettings(in: db)
      var edited = opened
      edited.tasteProfile = "Bold"
      _ = try AISettingsRepository.save(edited, opened: opened, in: db, now: t0)
      try db.execute(sql: "UPDATE sqlitedata_icloud_metadata SET userModificationTime = 200 WHERE recordType = 'aiSettings'")
    }
    try await pad.sync()
    try await phone.launch()
    phone.stageCloud(of: pad)
    if fetchFirst { try await phone.engine.private.fetchChanges(CKSyncEngine.FetchChangesOptions()) }
    try await phone.sync()
    try await pad.receiveCloud(of: phone)
    #expect(try await phone.database.read { try AISettingsRepository.currentSettings(in: $0).tasteProfile } == "Bold")
    #expect(try await pad.database.read { try AISettingsRepository.currentSettings(in: $0).tasteProfile } == "Bold")
  }

  @Test func repairDrainsTheQueueWithAttachedMetadata() async throws {
    let device = try SyncTestDevice()
    try await device.launch()
    let (recipeID, sectionID) = (UUID(), UUID())
    try await device.database.write { db in
      try Recipe.insert { Recipe(id: recipeID, title: "Soup", dateCreated: t0, dateModified: t0) }.execute(db)
      try IngredientSection.insert { IngredientSection(id: sectionID, recipeID: recipeID, sortOrder: 0) }.execute(db)
    }
    try await device.sync()
    try await device.database.write { db in
      let key = recipeID.uuidString.lowercased()
      let record = CKRecord(recordType: "recipes", recordID: CKRecord.ID(recordName: "\(key):recipes"))
      let archiver = NSKeyedArchiver(requiringSecureCoding: true)
      record.encodeSystemFields(with: archiver)
      archiver.encode("confirmed" as NSString, forKey: "ETag")
      try db.execute(sql: """
        UPDATE sqlitedata_icloud_metadata SET lastKnownServerRecord = ?
        WHERE recordType = 'recipes' AND recordPrimaryKey = ?
        """, arguments: [archiver.encodedData, key])
      try db.execute(sql: """
        UPDATE sqlitedata_icloud_metadata SET lastKnownServerRecord = NULL,
          _lastKnownServerRecordAllFields = NULL WHERE recordType = 'ingredientSections' AND recordPrimaryKey = ?
        """, arguments: [sectionID.uuidString.lowercased()])
      try db.execute(sql: "INSERT INTO recipeSyncRepairQueue (recipeID) VALUES (?)", arguments: [recipeID.uuidString.lowercased()])
    }
    await YesChefDataPasses.runIfNeeded(in: device.database)
    #expect(try await device.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM recipeSyncRepairQueue") } == 0)
  }

  @Test func savingWithoutARowSeedsABaselineBeforeEditing() async throws {
    let device = try SyncTestDevice()
    try await device.database.write { db in
      let opened = try AISettingsRepository.currentSettings(in: db)
      var edited = opened
      edited.tasteProfile = "Bright"
      _ = try AISettingsRepository.save(edited, opened: opened, in: db, now: t0)
      let metadata = try SyncMetadata.where { $0.recordType.eq("aiSettings") }.fetchOne(db)
      let baseline = try #require(metadata?._lastKnownServerRecordAllFields)
      #expect(baseline.encryptedValues["tasteProfile"] as? String == "")
      #expect(metadata?.lastKnownServerRecord == nil)
    }
    try await device.engine.start()
    try await device.sync()
    #expect(try await device.database.read { try AISettingsRepository.currentSettings(in: $0).tasteProfile } == "Bright")
  }
}

private let t0 = Date(timeIntervalSinceReferenceDate: 813_000_000)

final class SyncTestDevice {
  let database: any DatabaseWriter
  let engine: SyncEngine

  init(cloudOf other: SyncTestDevice? = nil) throws {
    database = try syncTestDatabase()
    let database = database
    engine = try withDependencies { $0.context = .test } operation: {
      try YesChefCloudSync.makeSyncEngine(for: database, startImmediately: false)
    }
    pendingCloud = other?.cloud
  }

  private var pendingCloud: MockCloudDatabase?
  var cloud: MockCloudDatabase { engine.private.database }

  /// What `startIfManuallyEnabled` does: the data passes, then the engine's start.
  func launch() async throws {
    await YesChefDataPasses.runIfNeeded(in: database)
    try await engine.start()
    if let pendingCloud { copyCloud(from: pendingCloud) }
  }

  /// The library's own `syncChanges` order: send, then fetch.
  ///
  /// The one departure from SQLiteData's mock: when a device inserts a record ID that iCloud already
  /// has, real CloudKit answers `serverRecordChanged` (14/2004, "record to insert already exists") with
  /// the server's record. The mock answers `serverRejectedRequest`, which drops the save. Production showed
  /// the real outcome on 2026-10-31 (docs/efforts/archive/pantry-seed-collision.md): the fresh install won.
  ///
  /// `thenFetch: false` leaves deletions for the other device: the mock hands each one out only once.
  func sync(thenFetch: Bool = true) async throws {
    if !engine.private.state.pendingDatabaseChanges.isEmpty {
      try await engine.processPendingDatabaseChanges(scope: .private)
    }
    var rounds = 0
    while !engine.private.state.pendingRecordZoneChanges.isEmpty, rounds < 5 {
      rounds += 1
      guard let batch = await engine.nextRecordZoneChangeBatch(syncEngine: engine.private) else { break }
      var failed: [(record: CKRecord, error: CKError)] = []
      var toSave: [CKRecord] = []
      for record in batch.recordsToSave {
        if record._recordChangeTag == nil, let server = try? cloud.record(for: record.recordID) {
          failed.append((record, CKError(.serverRecordChanged, userInfo: [CKRecordChangedErrorServerRecordKey: server])))
        } else {
          toSave.append(record)
        }
      }
      let results = try cloud.modifyRecords(saving: toSave, deleting: batch.recordIDsToDelete, atomically: false)
      let saved = results.saveResults.values.compactMap { try? $0.get() }
      for record in toSave {
        if case let .failure(error)? = results.saveResults[record.recordID] {
          failed.append((record, try #require(error as? CKError)))
        }
      }
      engine.private.state.remove(pendingRecordZoneChanges: batch.recordIDsToDelete.map { .deleteRecord($0) })
      await engine.handleEvent(
        .sentRecordZoneChanges(
          savedRecords: saved, failedRecordSaves: failed, deletedRecordIDs: batch.recordIDsToDelete,
          failedRecordDeletes: [:]),
        syncEngine: engine.private)
    }
    if thenFetch { try await engine.private.fetchChanges(CKSyncEngine.FetchChangesOptions()) }
  }

  func stageCloud(of other: SyncTestDevice) {
    copyCloud(from: other.cloud)
  }

  func receiveCloud(of other: SyncTestDevice) async throws {
    copyCloud(from: other.cloud)
    try await engine.fetchChanges()
  }

  private func copyCloud(from other: MockCloudDatabase) {
    let state = other.state.withValue { $0 }
    cloud.state.withValue { $0 = state }
  }
}

func syncTestDatabase() throws -> any DatabaseWriter {
  let url = FileManager.default.temporaryDirectory
    .appendingPathComponent("SyncTest-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return try withDependencies { $0.context = .live } operation: {
    var dependencies = DependencyValues()
    try dependencies.guardedBootstrap(path: url.appendingPathComponent("db.sqlite").path)
    return dependencies.defaultDatabase
  }
}

private extension UUID {
  init(_ n: Int) { self = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }
}
