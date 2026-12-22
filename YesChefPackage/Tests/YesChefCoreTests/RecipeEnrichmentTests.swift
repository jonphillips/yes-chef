import CustomDump
import Dependencies
import Foundation
import LLMClientKit
import Testing
import YesChefCore

extension RecipeCoreTests {
  @Suite
  struct RecipeEnrichmentTests {
    @Test
    func legacyServeWithRowsDecodeWithoutLink() throws {
      let row = RecipeServeWith(
        id: UUID(), recipeID: UUID(), title: "Bread", sortOrder: 0, provenance: .model,
        dateCreated: Date(), dateModified: Date()
      )
      let encoded = try JSONEncoder().encode(row)
      var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
      object.removeValue(forKey: "linkedRecipeID")
      let decoded = try JSONDecoder().decode(RecipeServeWith.self, from: JSONSerialization.data(withJSONObject: object))
      #expect(decoded == row)
    }

    @Test
    func serveWithEditTimestampRoundTripsAndDecodesLegacyBundles() throws {
      let now = Date(timeIntervalSince1970: 1_800_000_000)
      let row = RecipeServeWith(id: UUID(), recipeID: UUID(), title: "Bread", note: "Warm", sortOrder: 0,
        provenance: .model, dateCreated: now, dateModified: now, editedAt: now)
      let recipe = Recipe(id: row.recipeID, title: "Soup", dateCreated: now, dateModified: now)
      let bundle = RecipeBundleCoding.RecipeBundle(version: 2, recipe: recipe, serveWith: [row])
      let encoded = try JSONEncoder().encode(bundle)
      expectNoDifference(try RecipeBundleCoding.decodePayload(encoded), bundle)
      var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
      var rows = try #require(object["serveWith"] as? [[String: Any]])
      rows[0].removeValue(forKey: "editedAt")
      object["serveWith"] = rows
      let legacy = try RecipeBundleCoding.decodePayload(JSONSerialization.data(withJSONObject: object))
      var expected = row
      expected.editedAt = nil
      expectNoDifference(legacy.serveWith, [expected])
    }

    @Test
    func editedServeWithRowsSurviveRegeneration() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSince1970: 1_800_000_000)
      let edited = now.addingTimeInterval(60)
      let owner = UUID(), target = UUID()
      let titleID = UUID(), noteID = UUID(), unchangedID = UUID(), handID = UUID(), linkedID = UUID()
      try database.write { db in
        for id in [owner, target] {
          try Recipe.insert { Recipe(id: id, title: "Recipe", dateCreated: now, dateModified: now) }.execute(db)
        }
        for (index, id) in [titleID, noteID, unchangedID, handID, linkedID].enumerated() {
          try RecipeServeWith.insert {
            RecipeServeWith(id: id, recipeID: owner, title: "Item \(index)", note: "Original", sortOrder: index,
              provenance: id == handID ? .handAuthored : .model, dateCreated: now, dateModified: now)
          }.execute(db)
        }
        try RecipeServeWithRepository.update(id: titleID, title: "My bread", note: "Original", in: db, now: edited)
        try RecipeServeWithRepository.update(id: noteID, title: "Item 1", note: "Serve warm", in: db, now: edited)
        try RecipeServeWithRepository.update(id: unchangedID, title: "Item 2", note: "Original", in: db, now: edited)
        try RecipeServeWithRepository.update(id: handID, title: "Hand bread", note: nil, in: db, now: edited)
        try RecipeServeWithRepository.setLink(id: linkedID, linkedRecipeID: target, in: db, now: edited)
        _ = try RecipeServeWithRepository.reorder(movingIDs: [linkedID], destination: .before(titleID),
          for: owner, in: db, now: edited)
        let before = try RecipeServeWithRepository.serveWith(for: owner, in: db)
        #expect(before.first { $0.id == titleID }?.editedAt == edited)
        #expect(before.first { $0.id == noteID }?.editedAt == edited)
        for id in [unchangedID, handID, linkedID] {
          #expect(before.first { $0.id == id }?.editedAt == nil)
        }
        try RecipeServeWithRepository.replaceModelSuggestions(
          [.init(title: "My bread", note: "New model note")], for: owner, in: db, now: edited, uuid: UUID.init
        )
        let after = try RecipeServeWithRepository.serveWith(for: owner, in: db)
        let expected = before.filter { $0.id != unchangedID }
        expectNoDifference(after, expected)
        #expect(after.filter { $0.title == "My bread" }.count == 1)
        try RecipeServeWithRepository.replaceModelSuggestions(
          [.init(title: "Roasted carrots", note: "With herbs")], for: owner, in: db, now: edited, uuid: UUID.init
        )
        let regenerated = try RecipeServeWithRepository.serveWith(for: owner, in: db)
        #expect(regenerated.first { $0.id == titleID }?.title == "My bread")
        #expect(regenerated.first { $0.id == titleID }?.editedAt == edited)
        #expect(!regenerated.contains { $0.id == unchangedID })
        #expect(regenerated.contains { $0.title == "Roasted carrots" && $0.note == "With herbs" })
        try RecipeServeWithRepository.update(id: titleID, title: "My bread", note: "Original", in: db,
          now: edited.addingTimeInterval(60))
        #expect(try RecipeServeWith.find(titleID).fetchOne(db)?.editedAt == edited)
      }
    }

    @Test
    func serveWithLinksSurviveEditsAndRegenerationAndResolveOnRead() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 826_000_000)
      let owner = SampleUUIDSequence.uuid(96_000)
      let target = SampleUUIDSequence.uuid(96_001)
      let missing = SampleUUIDSequence.uuid(96_002)
      let linked = SampleUUIDSequence.uuid(96_003)
      let unlinked = SampleUUIDSequence.uuid(96_004)
      let absent = SampleUUIDSequence.uuid(96_005)
      let retained = SampleUUIDSequence.uuid(96_006)
      try database.write { db in
        for id in [owner, target] {
          try Recipe.insert { Recipe(id: id, title: "Recipe", dateCreated: now, dateModified: now) }.execute(db)
        }
        for row in [
          RecipeServeWith(id: linked, recipeID: owner, title: "Bread", note: "Warm", sortOrder: 0,
            provenance: .model, dateCreated: now, dateModified: now),
          RecipeServeWith(id: unlinked, recipeID: owner, title: "Slaw", sortOrder: 1,
            provenance: .model, dateCreated: now, dateModified: now),
          RecipeServeWith(id: absent, recipeID: owner, linkedRecipeID: missing, title: "Missing", sortOrder: 2,
            provenance: .handAuthored, dateCreated: now, dateModified: now),
          RecipeServeWith(id: retained, recipeID: owner, linkedRecipeID: target, title: "Corn", sortOrder: 3,
            provenance: .model, dateCreated: now, dateModified: now),
        ] { try RecipeServeWith.insert { row }.execute(db) }
        try RecipeServeWithRepository.setLink(id: linked, linkedRecipeID: target, in: db, now: now)
        try RecipeServeWithRepository.update(id: linked, title: "Bread", note: "Toast", in: db, now: now)
        try RecipeServeWithRepository.replaceModelSuggestions(
          [ServeWithSuggestion(title: "Bread", note: "Different")], for: owner, in: db, now: now, uuid: UUID.init
        )
        let rows = try RecipeServeWithRepository.serveWith(for: owner, in: db)
        #expect(rows.count == 3)
        #expect(rows.first { $0.id == retained }?.provenance == .model)
        #expect(rows.first { $0.id == linked }?.linkedRecipeID == target)
        #expect(rows.first { $0.id == linked }?.provenance == .model)
        #expect(try RecipeRepository.fetchDetail(recipeID: owner, in: db)?.resolvedServeWithRecipeIDs == [target])
        try Recipe.find(target).update { $0.archived = #bind(true) }.execute(db)
        #expect(try RecipeRepository.fetchDetail(recipeID: owner, in: db)?.resolvedServeWithRecipeIDs.isEmpty == true)
        try Recipe.find(target).update { $0.archived = #bind(false) }.execute(db)
        #expect(try RecipeRepository.fetchDetail(recipeID: owner, in: db)?.resolvedServeWithRecipeIDs == [target])
        try RecipeRepository.permanentlyDelete(recipeID: target, in: db)
        let preserved = try #require(try RecipeServeWith.find(linked).fetchOne(db))
        #expect(preserved.linkedRecipeID == nil)
        #expect(preserved.title == "Bread" && preserved.note == "Toast")
        try RecipeServeWithRepository.setLink(id: absent, linkedRecipeID: nil, in: db, now: now)
        #expect(try RecipeServeWith.find(absent).fetchOne(db)?.linkedRecipeID == nil)
        try RecipeServeWithRepository.deleteAll(for: owner, in: db, now: now)
        #expect(try RecipeServeWithRepository.serveWith(for: owner, in: db).isEmpty)
      }
    }

    @Test
    func ingredientReaderPresentationPromotesMeasureAndItemWhenFieldsCoverSource() {
      let line = IngredientLine(
        id: SampleUUIDSequence.uuid(36_500),
        recipeID: SampleUUIDSequence.uuid(36_501),
        sectionID: SampleUUIDSequence.uuid(36_502),
        originalText: "2 tablespoons finely chopped fresh rosemary",
        quantity: 2,
        quantityText: "2",
        unit: "tablespoon",
        item: "fresh rosemary",
        preparation: "finely chopped",
        sortOrder: 0
      )

      expectNoDifference(
        IngredientLineReaderPresentation.display(
          for: line,
          scaledText: "4 tablespoons finely chopped fresh rosemary"
        ),
        IngredientLineReaderDisplay(
          primaryText: "4 tablespoons fresh rosemary",
          secondaryText: "finely chopped"
        )
      )
    }

    @Test
    func ingredientReaderPresentationFallsBackWhenParsedFieldsOmitSourceWords() {
      let line = IngredientLine(
        id: SampleUUIDSequence.uuid(36_510),
        recipeID: SampleUUIDSequence.uuid(36_511),
        sectionID: SampleUUIDSequence.uuid(36_512),
        originalText: "2 tablespoons finely chopped fresh rosemary leaves, plus extra to finish",
        quantity: 2,
        quantityText: "2",
        unit: "tablespoon",
        item: "fresh rosemary",
        preparation: "finely chopped",
        sortOrder: 0
      )

      #expect(
        IngredientLineReaderPresentation.display(
          for: line,
          scaledText: "4 tablespoons finely chopped fresh rosemary leaves, plus extra to finish"
        ) == nil
      )
    }

    @Test
    func chefItUpClientFailsLoudlyWhenAStrictResponseIsTruncated() async {
      await withDependencies {
        $0.modelClient = StubModelClient { _ in
          ModelResponse(text: #"{\"text\":\""#, stopReason: "length")
        }
      } operation: {
        await #expect(throws: StructuredModelResponseError.responseTruncated) {
          _ = try await ChefItUpPlanClient.liveValue(
            selection: "Make it special.",
            messages: [],
            context: "Recipe context",
            tier: .frontier(.openai)
          )
        }
      }
    }

    @Test
    func serveWithClientFailsLoudlyWhenAStrictResponseIsTruncated() async {
      await withDependencies {
        $0.modelClient = StubModelClient { _ in
          ModelResponse(text: #"{\"items\":["#, stopReason: "length")
        }
      } operation: {
        await #expect(throws: StructuredModelResponseError.responseTruncated) {
          _ = try await ServeWithPlanClient.liveValue(
            selection: "Suggest sides.",
            messages: [],
            context: "Recipe context",
            tier: .frontier(.openai)
          )
        }
      }
    }

    @Test
    func playbookEnrichmentTextNormalizesPastedBullets() {
      let display = PlaybookEnrichmentText.displayText(for: """
      - Make the sauce.
      * Toast the spices.
      • Cool before storing.
      – Reheat gently.
      """)

      expectNoDifference(
        display,
        PlaybookEnrichmentDisplayText(
          text: """
          • Make the sauce.
          • Toast the spices.
          • Cool before storing.
          • Reheat gently.
          """,
          hasBulletedLines: true
        )
      )
    }

    @Test
    func playbookEnrichmentTextLeavesSingleLineParagraphsAsProse() {
      let display = PlaybookEnrichmentText.displayText(for: """
      Make this the day before.

      Chill completely.
      Reheat gently.
      """)

      expectNoDifference(
        display,
        PlaybookEnrichmentDisplayText(
          text: """
          Make this the day before.

          • Chill completely.
          • Reheat gently.
          """,
          hasBulletedLines: true
        )
      )
      expectNoDifference(
        PlaybookEnrichmentText.displayText(for: "A single line of prose."),
        PlaybookEnrichmentDisplayText(text: "A single line of prose.", hasBulletedLines: false)
      )
    }

    @Test
    func playbookEnrichmentTextBulletsPlainMultilineText() {
      expectNoDifference(
        PlaybookEnrichmentText.displayText(for: "Salt the chicken.\nRoast until browned."),
        PlaybookEnrichmentDisplayText(
          text: "• Salt the chicken.\n• Roast until browned.",
          hasBulletedLines: true
        )
      )
    }

    @Test
    func replacingServeWithPlanPreservesModelIdentityAndHandAuthoredRows() throws {
      @Dependency(\.defaultDatabase) var database
      let createdAt = Date(timeIntervalSinceReferenceDate: 826_000_000)
      let updatedAt = createdAt.addingTimeInterval(60)
      let recipeID = SampleUUIDSequence.uuid(36_410)
      let limeCremaID = SampleUUIDSequence.uuid(36_411)
      let handAuthoredID = SampleUUIDSequence.uuid(36_412)
      let cabbageSlawID = SampleUUIDSequence.uuid(36_413)

      try database.write { db in
        try Recipe.insert {
          Recipe(
            id: recipeID,
            title: "Chili",
            dateCreated: createdAt,
            dateModified: createdAt
          )
        }
        .execute(db)
        for row in [
          RecipeServeWith(
            id: limeCremaID, recipeID: recipeID, title: "Lime crema", note: "Spoon over each bowl.",
            sortOrder: 0, provenance: .model, dateCreated: createdAt, dateModified: createdAt
          ),
          RecipeServeWith(
            id: handAuthoredID, recipeID: recipeID, title: "Pickled onions",
            sortOrder: LearningOrdering.rankStride, provenance: .handAuthored,
            dateCreated: createdAt, dateModified: createdAt
          ),
        ] {
          try RecipeServeWith.insert { row }.execute(db)
        }

        try RecipeRepository.replaceServeWithPlan(
          ServeWithPlan(items: [
            ServeWithSuggestion(title: "Lime crema", note: "Spoon over each bowl."),
            ServeWithSuggestion(title: "Cabbage slaw"),
          ]),
          recipeID: recipeID,
          in: db,
          now: updatedAt,
          uuid: { cabbageSlawID }
        )
      }

      try database.read { db in
        expectNoDifference(
          try RecipeServeWithRepository.serveWith(for: recipeID, in: db),
          [
            RecipeServeWith(
              id: limeCremaID, recipeID: recipeID, title: "Lime crema", note: "Spoon over each bowl.",
              sortOrder: 0, provenance: .model, dateCreated: createdAt, dateModified: createdAt
            ),
            RecipeServeWith(
              id: handAuthoredID, recipeID: recipeID, title: "Pickled onions",
              sortOrder: LearningOrdering.rankStride, provenance: .handAuthored,
              dateCreated: createdAt, dateModified: createdAt
            ),
            RecipeServeWith(
              id: cabbageSlawID, recipeID: recipeID, title: "Cabbage slaw",
              sortOrder: LearningOrdering.rankStride * 2, provenance: .model,
              dateCreated: updatedAt, dateModified: updatedAt
            ),
          ]
        )
      }
    }

    @Test
    func editingAndReorderingServeWithPreservesRowIdentity() throws {
      @Dependency(\.defaultDatabase) var database
      let createdAt = Date(timeIntervalSinceReferenceDate: 826_000_000)
      let updatedAt = createdAt.addingTimeInterval(60)
      let recipeID = SampleUUIDSequence.uuid(36_400)
      let firstID = SampleUUIDSequence.uuid(36_401)
      let secondID = SampleUUIDSequence.uuid(36_402)
      let thirdID = SampleUUIDSequence.uuid(36_403)

      try database.write { db in
        try Recipe.insert {
          Recipe(
            id: recipeID,
            title: "Chili",
            dateCreated: createdAt,
            dateModified: createdAt
          )
        }
        .execute(db)
        for (id, title, sortOrder) in [
          (firstID, "Lime crema", 0),
          (secondID, "Cornbread", LearningOrdering.rankStride),
          (thirdID, "Cabbage slaw", LearningOrdering.rankStride * 2),
        ] {
          try RecipeServeWith.insert {
            RecipeServeWith(
              id: id, recipeID: recipeID, title: title, sortOrder: sortOrder,
              provenance: .model, dateCreated: createdAt, dateModified: createdAt
            )
          }
          .execute(db)
        }
        try RecipeServeWithRepository.update(
          id: firstID,
          title: "Charred lime crema",
          note: "With lime zest",
          in: db,
          now: updatedAt
        )
        _ = try RecipeServeWithRepository.reorder(
          movingIDs: [thirdID], destination: .before(secondID), for: recipeID, in: db, now: updatedAt
        )
      }

      try database.read { db in
        expectNoDifference(
          try RecipeServeWithRepository.serveWith(for: recipeID, in: db),
          [
            RecipeServeWith(
              id: firstID, recipeID: recipeID, title: "Charred lime crema", note: "With lime zest", sortOrder: 0,
              provenance: .model, dateCreated: createdAt, dateModified: updatedAt, editedAt: updatedAt
            ),
            RecipeServeWith(
              id: thirdID, recipeID: recipeID, title: "Cabbage slaw", sortOrder: LearningOrdering.rankStride / 2,
              provenance: .model, dateCreated: createdAt, dateModified: updatedAt
            ),
            RecipeServeWith(
              id: secondID, recipeID: recipeID, title: "Cornbread", sortOrder: LearningOrdering.rankStride,
              provenance: .model, dateCreated: createdAt, dateModified: createdAt
            ),
          ]
        )
      }
    }

    @Test
    func recipeChatContextUsesServeWithRows() throws {
      let now = Date(timeIntervalSinceReferenceDate: 826_200_000)
      let recipeDetail = RecipeDetailData(
        recipe: Recipe(
          id: SampleUUIDSequence.uuid(36_510),
          title: "Chili",
          dateCreated: now,
          dateModified: now
        ),
        serveWith: [
          RecipeServeWith(
            id: SampleUUIDSequence.uuid(36_511), recipeID: SampleUUIDSequence.uuid(36_510), title: "Cornbread",
            sortOrder: 0, provenance: .model, dateCreated: now, dateModified: now
          )
        ]
      )
      expectNoDifference(try RecipeChatRecipeContext(detail: recipeDetail).serveWith.map(\.title), ["Cornbread"])
    }

    @Test
    func absentServeWithDataIsAnEmptyList() throws {
      expectNoDifference(try ServeWithCoding.decode(nil, recipeID: SampleUUIDSequence.uuid(36_511)), [])
    }

    @Test
    func emptyServeWithBlobDecomposesToNoRows() throws {
      let recipeID = SampleUUIDSequence.uuid(36_512)
      let now = Date(timeIntervalSinceReferenceDate: 826_300_000)
      let emptyBlob = try JSONEncoder().encode([ServeWithItem]())

      expectNoDifference(
        try RecipeServeWithBlob.decompose(
          recipeID: recipeID,
          blob: emptyBlob,
          now: now,
          provenance: .model
        ),
        []
      )
    }

    @Test
    func detailLoaderLeavesMalformedLegacyServeWithAvailableForRepair() throws {
      @Dependency(\.defaultDatabase) var database
      let recipeID = SampleUUIDSequence.uuid(36_513)
      let malformedBlob = Data("not json".utf8)
      let now = Date(timeIntervalSinceReferenceDate: 826_300_000)

      try database.write { db in
        try Recipe.insert {
          Recipe(
            id: recipeID,
            title: "Repairable Serve With",
            dateCreated: now,
            dateModified: now,
            serveWith: malformedBlob
          )
        }
        .execute(db)
      }

      try database.read { db in
        let detail = try #require(try RecipeRepository.fetchDetail(recipeID: recipeID, in: db))
        expectNoDifference(detail.serveWith, [])
        #expect(detail.recipe.serveWith == malformedBlob)
      }
    }

    @Test
    func repairingServeWithWritesDeterministicRowsAndClearsLegacyBlob() throws {
      @Dependency(\.defaultDatabase) var database
      let recipeID = SampleUUIDSequence.uuid(36_514)
      let firstID = SampleUUIDSequence.uuid(36_515)
      let secondID = SampleUUIDSequence.uuid(36_516)
      let createdAt = Date(timeIntervalSinceReferenceDate: 826_300_000)
      let repairedAt = createdAt.addingTimeInterval(60)
      let repairedBlob = try JSONEncoder().encode([
        ServeWithItem(id: firstID, title: "Cornbread"),
        ServeWithItem(id: secondID, title: "Pickled onions", note: "Brighten each bowl")
      ])

      try database.write { db in
        try Recipe.insert {
          Recipe(
            id: recipeID,
            title: "Repairable Serve With",
            dateCreated: createdAt,
            dateModified: createdAt,
            serveWith: Data("not json".utf8)
          )
        }
        .execute(db)
        try RecipeRepository.repairServeWith(repairedBlob, recipeID: recipeID, in: db, now: repairedAt)
      }

      try database.read { db in
        let repairedRecipe = try #require(try Recipe.find(recipeID).fetchOne(db))
        #expect(repairedRecipe.serveWith == nil)
        expectNoDifference(
          try RecipeServeWithRepository.serveWith(for: recipeID, in: db),
          [
            RecipeServeWith(
              id: firstID, recipeID: recipeID, title: "Cornbread", sortOrder: 0,
              provenance: .model, dateCreated: repairedAt, dateModified: repairedAt
            ),
            RecipeServeWith(
              id: secondID, recipeID: recipeID, title: "Pickled onions", note: "Brighten each bowl",
              sortOrder: LearningOrdering.rankStride, provenance: .model,
              dateCreated: repairedAt, dateModified: repairedAt
            ),
          ]
        )
      }
    }
  }
}
