import Dependencies
import Foundation
import SQLiteData
import Testing
import YesChefCore

@Suite(.serialized, .dependencies { try $0.bootstrapDatabase() })
struct ChatGroceryAddImportTests {
  @Test func appliesParsedLinesWithSourceFidelityAndStableIDs() throws {
    @Dependency(\.defaultDatabase) var database
    let now = Date(timeIntervalSinceReferenceDate: 840_100_500)
    let envelope = ChatAccessStagedGroceryAdd(lines: ["2 cups chicken broth, chopped [low sodium]", "1 lemon"])
    let file = "staged-file.ycgrocery"

    try database.write { db in
      let result = try ChatGroceryAddImport.apply(envelope, file: file, in: db, now: now, uuid: { UUID() })
      guard case let .applied(listID, listTitle, count) = result else { Issue.record("Expected a grocery add"); return }
      #expect(listTitle == GroceryRepository.defaultListTitle)
      #expect(count == 2)
      let items = try GroceryItem.where { $0.groceryListID.eq(listID) }.fetchAll(db).sorted { $0.sortOrder < $1.sortOrder }
      #expect(items.map(\.title) == ["chicken broth", "lemon"])
      #expect(items.map(\.quantityText) == ["2", "1"])
      #expect(items.first?.unit == "cups")
      #expect(items.first?.notes == "chopped; low sodium")
      let sources = try GroceryItemSource.fetchAll(db).sorted { $0.groceryItemID.uuidString < $1.groceryItemID.uuidString }
      #expect(sources.allSatisfy { $0.sourceTitle == "From Chat" })
      #expect(Set(sources.compactMap(\.ingredientText)) == Set(envelope.lines))
      #expect(try ChatGroceryAddImport.apply(envelope, file: file, in: db, now: now, uuid: { UUID() }) == .alreadyApplied)
      #expect(try GroceryItem.where { $0.groceryListID.eq(listID) }.fetchCount(db) == 2)
      #expect(items.map(\.id) == envelope.lines.indices.map { DeterministicID.chatGroceryItem(file: file, line: $0) })
    }
  }

  @Test func toastNamesTheCountAndListOnlyWhenItemsWereAdded() {
    let listID = UUID()
    #expect(ChatGroceryAddImport.Result.applied(listID: listID, listTitle: "My Grocery List", count: 1).toastMessage
      == "Added 1 item from chat to My Grocery List")
    #expect(ChatGroceryAddImport.Result.applied(listID: listID, listTitle: "My Grocery List", count: 3).toastMessage
      == "Added 3 items from chat to My Grocery List")
    #expect(ChatGroceryAddImport.Result.alreadyApplied.toastMessage == nil)
  }

  @Test func envelopeRoundTripsAndRejectsNewerVersions() throws {
    let envelope = ChatAccessStagedGroceryAdd(lines: ["lemons"])
    let data = try JSONEncoder().encode(envelope)
    #expect(try JSONDecoder().decode(ChatAccessStagedGroceryAdd.self, from: data) == envelope)
    let newer = Data(#"{"format":"yc-grocery","version":2,"lines":["lemons"]}"#.utf8)
    #expect(throws: ChatAccessStagedEnvelopeError.unsupportedVersion(found: 2, supported: 1)) {
      try JSONDecoder().decode(ChatAccessStagedGroceryAdd.self, from: newer)
    }
  }

  @Test func customItemKeepsItsExistingSourceDefaults() throws {
    @Dependency(\.defaultDatabase) var database
    let now = Date(timeIntervalSinceReferenceDate: 840_100_501)
    try database.write { db in
      let listID = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: { UUID() })
      let itemID = try GroceryRepository.addCustomItem(title: "Olive oil", groceryListID: listID, in: db, now: now, uuid: { UUID() })
      let source = try #require(try GroceryItemSource.where { $0.groceryItemID.eq(itemID) }.fetchOne(db))
      #expect(source.sourceTitle == "Custom")
      #expect(source.ingredientText == "Olive oil")
    }
  }
}
