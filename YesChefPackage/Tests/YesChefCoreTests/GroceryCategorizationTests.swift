import CustomDump
import Dependencies
import Foundation
import LLMClientKit
import SQLiteData
import Testing
@testable import YesChefCore

extension RecipeCoreTests {
  @Suite
  struct GroceryCategorizationTests {
    @Test
    func clientClassifiesOnDeviceWithNormalizedAreas() async throws {
      let recorder = GroceryCategorizationRequestRecorder()

      try await withDependencies {
        $0.modelClient = StubModelClient { request in
          await recorder.append(request)
          return ModelResponse(text: #"{"gochujang":"condiment","miso":"canned dry"}"#)
        }
      } operation: {
        let classified = try await GroceryCategorizationClient.liveValue(
          names: ["gochujang", "miso"],
          tier: .onDevice
        )

        expectNoDifference(
          classified,
          ["gochujang": .condimentsAndOils, "miso": .cannedAndDry]
        )
      }

      let request = await recorder.first()
      expectNoDifference(request?.tier, .onDevice)
      expectNoDifference(request?.reasoningEffort, .high)
      expectNoDifference(request?.maxTokens, GroceryCategorizationClient.maximumResponseTokens)
      expectNoDifference(request?.promptPreferenceKey, nil)
      #expect(request?.messages.first?.text.contains("gochujang\nmiso") == true)
    }

    @Test
    func clientBatchesLargeNameSets() async throws {
      let recorder = GroceryCategorizationRequestRecorder()
      let names = (0..<9).map { "ingredient \($0)" }
      let completeResponse = ModelResponse(
        text: "{" + names.map { "\"\($0)\":\"Other\"" }.joined(separator: ",") + "}"
      )

      try await withDependencies {
        $0.modelClient = StubModelClient { request in
          await recorder.append(request)
          return completeResponse
        }
      } operation: {
        _ = try await GroceryCategorizationClient.liveValue(names: names, tier: .onDevice)
      }

      let requests = await recorder.allRequests()
      expectNoDifference(requests.map { $0.messages.first?.text }, [
        "Classify these exact canonical ingredient names:\n\n" + names.prefix(8).joined(separator: "\n"),
        "Classify these exact canonical ingredient names:\n\ningredient 8",
      ])
    }

    @Test
    func clientRetriesOnlyNamesOmittedFromTheFirstResponse() async throws {
      let recorder = GroceryCategorizationRequestRecorder()

      try await withDependencies {
        $0.modelClient = StubModelClient { request in
          await recorder.append(request)
          return ModelResponse(
            text: request.messages.first?.text.contains("gochujang\nmiso") == true
              ? #"{"gochujang":"Condiments & Oils"}"#
              : #"{"miso":"Canned & Dry"}"#
          )
        }
      } operation: {
        let classified = try await GroceryCategorizationClient.liveValue(
          names: ["gochujang", "miso"],
          tier: .onDevice
        )
        expectNoDifference(
          classified,
          ["gochujang": .condimentsAndOils, "miso": .cannedAndDry]
        )
      }

      let requests = await recorder.allRequests()
      expectNoDifference(requests.count, 2)
      expectNoDifference(requests.last?.messages.first?.text, "Classify these exact canonical ingredient names:\n\nmiso")
    }

    @Test
    func parserToleratesMalformedJson() {
      expectNoDifference(GroceryCategorizationClient.parse("not json"), [:])
      expectNoDifference(GroceryCategorizationClient.parse(#"{"gochujang":12}"#), [:])
    }

    @Test
    func cacheClassifiesOnlyUncachedNamesAndNeverOverwritesAnAisle() throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 881_000_000)
      let listID = SampleUUIDSequence.uuid(88_301)
      let gochujangID = SampleUUIDSequence.uuid(88_302)
      let misoID = SampleUUIDSequence.uuid(88_303)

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
            id: gochujangID,
            groceryListID: listID,
            title: "Gochujang",
            canonicalName: "gochujang",
            sortOrder: 0,
            dateCreated: now,
            dateModified: now
          )
        }
        .execute(db)
        try GroceryItem.insert {
          GroceryItem(
            id: misoID,
            groceryListID: listID,
            title: "Miso",
            canonicalName: "miso",
            aisle: "My Japanese Market",
            sortOrder: 1,
            dateCreated: now,
            dateModified: now
          )
        }
        .execute(db)

        expectNoDifference(
          try GroceryStoreAreaCache.uncategorizedCanonicalNames(in: db),
          ["gochujang"]
        )

        try GroceryStoreAreaCache.applyClassified(
          ["gochujang": .condimentsAndOils, "miso": .cannedAndDry],
          in: db,
          now: now,
          uuid: { SampleUUIDSequence.uuid(88_304) }
        )
        try GroceryStoreAreaCache.applyClassified(
          ["gochujang": .frozen, "miso": .frozen],
          in: db,
          now: now.addingTimeInterval(1),
          uuid: { SampleUUIDSequence.uuid(88_305) }
        )

        let gochujang = try #require(try GroceryItem.find(gochujangID).fetchOne(db))
        let miso = try #require(try GroceryItem.find(misoID).fetchOne(db))
        expectNoDifference(gochujang.aisle, "Condiments & Oils")
        expectNoDifference(miso.aisle, "My Japanese Market")
      }
    }

    @Test
    func unavailableClientLeavesTheCacheUntouched() async throws {
      @Dependency(\.defaultDatabase) var database
      let now = Date(timeIntervalSinceReferenceDate: 881_100_000)
      let listID = SampleUUIDSequence.uuid(88_401)
      let itemID = SampleUUIDSequence.uuid(88_402)
      let client = GroceryCategorizationClient { _, _ in
        throw ModelClientError.onDeviceUnavailable
      }

      try await database.write { db in
        try GroceryList.insert {
          GroceryList(
            id: listID,
            title: "Shopping",
            sortOrder: 0,
            isDefault: false,
            dateCreated: now,
            dateModified: now
          )
        }
        .execute(db)
        try GroceryItem.insert {
          GroceryItem(
            id: itemID,
            groceryListID: listID,
            title: "Gochujang",
            canonicalName: "gochujang",
            sortOrder: 0,
            dateCreated: now,
            dateModified: now
          )
        }
        .execute(db)
      }

      await #expect(throws: ModelClientError.onDeviceUnavailable) {
        try await client(names: ["gochujang"], tier: .onDevice)
      }

      try await database.read { db in
        let item = try #require(try GroceryItem.find(itemID).fetchOne(db))
        expectNoDifference(item.aisle, nil)
      }
    }

    @Test
    func attemptCacheSkipsPriorMissesButSendsNewNames() async throws {
      let recorder = GroceryCategorizationNamesRecorder()
      let client = GroceryCategorizationClient { names, _ in
        await recorder.append(names)
        return [:]
      }
      var attemptCache = GroceryCategorizationAttemptCache()

      let firstNames = attemptCache.namesToClassify(from: ["gochujang"])
      _ = try await client(names: firstNames, tier: .onDevice)

      let repeatedNames = attemptCache.namesToClassify(from: ["gochujang"])
      #expect(repeatedNames.isEmpty)

      let newNames = attemptCache.namesToClassify(from: ["gochujang", "miso"])
      _ = try await client(names: newNames, tier: .onDevice)

      let requests = await recorder.allNames()
      expectNoDifference(requests, [["gochujang"], ["miso"]])
    }
  }
}

private actor GroceryCategorizationRequestRecorder {
  private var requests: [ModelRequest] = []

  func append(_ request: ModelRequest) {
    requests.append(request)
  }

  func first() -> ModelRequest? {
    requests.first
  }

  func allRequests() -> [ModelRequest] {
    requests
  }
}

private actor GroceryCategorizationNamesRecorder {
  private var names: [[String]] = []

  func append(_ names: [String]) {
    self.names.append(names)
  }

  func allNames() -> [[String]] {
    names
  }
}
