import Dependencies
import Foundation
import SQLiteData
import Testing
import YesChefCore
@testable import YesChef

@Suite
@MainActor
struct GroceryCombineModelTests {
  @Test
  func combinesAndClosesOnlyOnSuccess() throws {
    let now = Date(timeIntervalSinceReferenceDate: 910_000_200)
    try withDependencies {
      try $0.bootstrapDatabase()
      $0.date.now = now
      $0.uuid = .incrementing
    } operation: {
      @Dependency(\.defaultDatabase) var database
      let list = try database.write { db in
        try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: { UUID() })
      }
      let first = UUID()
      let second = UUID()
      try database.write { db in
        for (id, quantity, unit) in [(first, 1.0, nil as String?), (second, 0.5, "cup")] {
          try GroceryItem.insert {
            GroceryItem(
              id: id, groceryListID: list, title: "red onion", canonicalName: "red onion",
              quantity: quantity, unit: unit, sortOrder: 0, dateCreated: now, dateModified: now
            )
          }.execute(db)
        }
      }
      let model = GroceryLibraryModel()
      model.destination = .sameAs(first)
      model.combineButtonTapped(itemID: first, targetItemID: UUID())
      #expect(model.isShowingError)
      if case .sameAs = model.destination {} else { Issue.record("Failed combine should keep the sheet open") }
      model.isShowingError = false
      model.combineButtonTapped(itemID: first, targetItemID: second)
      #expect(model.destination == nil)
      #expect(!model.isShowingError)
      #expect(try database.read { db in try GroceryItem.find(second).fetchOne(db)?.quantityText } == "½ cup + 1")
    }
  }
}
