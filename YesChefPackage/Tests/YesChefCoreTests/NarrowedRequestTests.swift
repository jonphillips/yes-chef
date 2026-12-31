import CustomDump
import Dependencies
import Foundation
import SQLiteData
import Testing
@testable import YesChefCore

/// docs/efforts/archive/faster-meal-and-menu-taps.md: the calendar and menu requests read only the recipes
/// they show, and requests built on the same day are equal.
extension RecipeCoreTests {
  @Suite
  struct NarrowedRequestTests {
    private let now = Date(timeIntervalSinceReferenceDate: 804_100_000)
    private let day = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 804_200_000))
    private let thumbnail = Data([7])

    private struct Library {
      var plannedID = SampleUUIDSequence.uuid(31_001)
      var archivedID = SampleUUIDSequence.uuid(31_002)
      var unplannedID = SampleUUIDSequence.uuid(31_003)
      var unplacedMenuRecipeID = SampleUUIDSequence.uuid(31_004)
      var placedMenuRecipeID = SampleUUIDSequence.uuid(31_005)
      var menuID = Menu.ID()
      var unplacedMenuID = Menu.ID()
      var mealItemID = MealPlanItem.ID()
    }

    private func seed(_ db: Database) throws -> Library {
      var library = Library()
      var uuids = SampleUUIDSequence(start: 31_100)
      let recipeIDs = [
        library.plannedID, library.archivedID, library.unplannedID,
        library.unplacedMenuRecipeID, library.placedMenuRecipeID,
      ]
      for (index, id) in recipeIDs.enumerated() {
        try Recipe.insert { Recipe(id: id, title: "Recipe \(index)", dateCreated: now, dateModified: now) }.execute(db)
        let sectionID = SampleUUIDSequence.uuid(31_200 + index)
        try IngredientSection.insert {
          IngredientSection(id: sectionID, recipeID: id, name: nil, sortOrder: 0)
        }.execute(db)
        try IngredientLine.insert {
          IngredientLine(
            id: SampleUUIDSequence.uuid(31_210 + index),
            recipeID: id,
            sectionID: sectionID,
            originalText: "ingredient \(index)",
            sortOrder: 0
          )
        }.execute(db)
        // Every dish has a reference document with a thumbnail. Only the unplanned-menu dish and
        // the plain planned one also get a hero, so one visible dish shows the exclusion.
        if id != library.placedMenuRecipeID { try RecipePhoto.insert {
          RecipePhoto(
            id: SampleUUIDSequence.uuid(31_220 + index),
            recipeID: id,
            imageDataReference: "recipePhotos/\(index)",
            thumbnailData: thumbnail,
            kind: .hero,
            sortOrder: 0,
            dateCreated: now
          )
        }.execute(db) }
        try RecipePhoto.insert {
          RecipePhoto(
            id: SampleUUIDSequence.uuid(31_230 + index),
            recipeID: id,
            imageDataReference: "recipePhotos/doc-\(index)",
            thumbnailData: Data([9]),
            kind: .referenceDocument,
            sortOrder: 1,
            dateCreated: now
          )
        }.execute(db)
      }
      // The placed menu's dish has two instruction sections.
      let dishID = library.placedMenuRecipeID
      for (index, name) in ["Prep", "Cook"].enumerated() {
        let sectionID = SampleUUIDSequence.uuid(31_300 + index)
        try InstructionSection.insert {
          InstructionSection(id: sectionID, recipeID: dishID, name: name, sortOrder: index)
        }.execute(db)
        try InstructionStep.insert {
          InstructionStep(
            id: SampleUUIDSequence.uuid(31_310 + index), recipeID: dishID, sectionID: sectionID,
            text: "\(name) step", sortOrder: 0
          )
        }.execute(db)
      }
      library.mealItemID = try MealCalendarRepository.addRecipeItem(
        recipeID: library.plannedID,
        on: day,
        mealSlot: .dinner,
        notes: nil,
        in: db,
        now: now,
        uuid: { uuids.next() }
      )
      library.menuID = try MenuRepository.addMenu(
        title: "Placed", notes: nil, dayCount: 1, in: db, now: now, uuid: { uuids.next() }
      )
      _ = try MenuRepository.addRecipeItem(
        menuID: library.menuID, recipeID: library.placedMenuRecipeID, dayOffset: 0,
        mealSlot: .dinner, notes: nil, in: db, now: now, uuid: { uuids.next() }
      )
      _ = try MenuRepository.addRecipeItem(
        menuID: library.menuID, recipeID: library.archivedID, dayOffset: 0,
        mealSlot: .lunch, notes: nil, in: db, now: now, uuid: { uuids.next() }
      )
      _ = try MenuRepository.placeMenu(
        menuID: library.menuID, startDate: day, in: db, now: now, uuid: { uuids.next() }
      )
      library.unplacedMenuID = try MenuRepository.addMenu(
        title: "Unplaced", notes: nil, dayCount: 1, in: db, now: now, uuid: { uuids.next() }
      )
      _ = try MenuRepository.addRecipeItem(
        menuID: library.unplacedMenuID, recipeID: library.unplacedMenuRecipeID, dayOffset: 0,
        mealSlot: .dinner, notes: nil, in: db, now: now, uuid: { uuids.next() }
      )
      try Recipe.find(library.archivedID).update { $0.archived = true }.execute(db)
      return library
    }

    @Test
    func calendarReturnsPlannedRecipesOnly() throws {
      @Dependency(\.defaultDatabase) var database
      try database.write { db in
        let library = try seed(db)
        let rows = try MealCalendarRequest().fetch(db)
        // The loose item and the placed menu's live dish. The archived dish is hidden, as before.
        expectNoDifference(
          Set(rows.compactMap(\.recipe?.id)),
          [library.plannedID, library.placedMenuRecipeID]
        )
        for row in rows {
          // A reference document never becomes a thumbnail.
          let expected = row.recipe?.id == library.placedMenuRecipeID ? nil : thumbnail
          #expect(row.thumbnailData == expected)
        }
        #expect(rows.allSatisfy { $0.recipeIngredientLines.count == 1 })
      }
    }

    @Test
    func menuDetailReturnsItsOwnDishesIncludingArchived() throws {
      @Dependency(\.defaultDatabase) var database
      try database.write { db in
        let library = try seed(db)
        let detail = try #require(try MenuDetailRequest(menuID: library.menuID).fetch(db))
        expectNoDifference(
          Set(detail.itemRows.compactMap(\.recipe?.id)),
          [library.placedMenuRecipeID, library.archivedID]
        )
        for row in detail.itemRows {
          let expected = row.recipe?.id == library.placedMenuRecipeID ? nil : thumbnail
          #expect(row.thumbnailData == expected)
        }
        let twoSections = try #require(detail.itemRows.first { $0.recipe?.id == library.placedMenuRecipeID })
        expectNoDifference(twoSections.recipeMethodLines, ["Prep:", "1. Prep step", "Cook:", "1. Cook step"])
        #expect(detail.itemRows.allSatisfy { $0.recipeIngredientLines.count == 1 })
        let other = try #require(try MenuDetailRequest(menuID: library.unplacedMenuID).fetch(db))
        expectNoDifference(other.itemRows.compactMap(\.recipe?.id), [library.unplacedMenuRecipeID])
      }
    }

    @Test
    func neitherRequestReadsAWholeRecipeTable() throws {
      @Dependency(\.defaultDatabase) var database
      try database.write { db in
        let library = try seed(db)
        let statements = LockIsolated<[String]>([])
        db.trace(options: .statement) { event in
          if case let .statement(info) = event {
            let sql = info.sql
            statements.withValue { $0.append(sql) }
          }
        }
        _ = try MealCalendarRequest().fetch(db)
        _ = try MenuDetailRequest(menuID: library.menuID).fetch(db)
        db.trace(options: [], nil)

        let guarded = ["recipes", "ingredientLines", "recipePhotos", "instructionSections", "instructionSteps"]
        let reads = statements.value.filter { sql in
          guarded.contains { sql.contains("FROM \"\($0)\"") }
        }
        #expect(!reads.isEmpty)
        for sql in reads {
          #expect(sql.contains("WHERE"), "unfiltered read: \(sql)")
        }
        #expect(!statements.value.contains { $0.contains("displayData") }, "the calendar reads displayData")
      }
    }

    @Test
    func requestsBuiltOnTheSameDayAreEqual() {
      #expect(RecipeBrowserDataRequest() == RecipeBrowserDataRequest())
      #expect(GuestListRequest() == GuestListRequest())
      #expect(RecipeCookingHistory.endOfToday() >= Calendar.current.startOfDay(for: Date()))
      var calendar = Calendar(identifier: .gregorian)
      calendar.timeZone = TimeZone(identifier: "America/Santiago") ?? .current
      let skipped = calendar.date(from: DateComponents(year: 2026, month: 9, day: 6, hour: 12)) ?? Date()
      let cutoff = RecipeCookingHistory.endOfToday(now: skipped, calendar: calendar)
      #expect(calendar.component(.day, from: cutoff) == 6)
    }

    @Test
    func aMealPlannedForTodayCountsAsCookedAndTomorrowDoesNot() throws {
      @Dependency(\.defaultDatabase) var database
      let today = Calendar.current.startOfDay(for: Date())
      let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: today))
      let todayID = SampleUUIDSequence.uuid(31_501)
      let tomorrowID = SampleUUIDSequence.uuid(31_502)
      var uuids = SampleUUIDSequence(start: 31_600)
      try database.write { db in
        for (id, date) in [(todayID, today), (tomorrowID, tomorrow)] {
          try Recipe.insert { Recipe(id: id, title: "R", dateCreated: now, dateModified: now) }.execute(db)
          _ = try MealCalendarRepository.addRecipeItem(
            recipeID: id, on: date, mealSlot: .dinner, notes: nil, in: db, now: now, uuid: { uuids.next() }
          )
        }
        let cooked = try RecipeCookingHistory.lastCookedValues(onOrBefore: RecipeBrowserDataRequest().today, in: db)
        #expect(cooked[todayID] != nil)
        #expect(cooked[tomorrowID] == nil)
      }
    }
  }
}
