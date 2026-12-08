import Foundation
import SQLiteData

public enum ChatGroceryAddImport {
  public enum Result: Equatable, Sendable {
    case applied(listID: GroceryList.ID, listTitle: String, count: Int)
    case alreadyApplied

    /// The grocery-add toast for an apply that added items; nil when this device added nothing.
    public var toastMessage: String? {
      guard case let .applied(_, listTitle, count) = self else { return nil }
      return "Added \(count) \(count == 1 ? "item" : "items") from chat to \(listTitle)"
    }
  }

  public enum Error: LocalizedError, Equatable, Sendable {
    case invalidLine(String)

    public var errorDescription: String? {
      switch self {
      case let .invalidLine(line): "This grocery line couldn't be parsed: \(line)"
      }
    }
  }

  /// Applies the complete staged file atomically. Deterministic row IDs make a second device's
  /// synced write converge and make a repeated delivery a no-op.
  public static func apply(
    _ envelope: ChatAccessStagedGroceryAdd,
    file: String,
    in db: Database,
    now: Date,
    uuid: () -> UUID
  ) throws -> Result {
    guard !envelope.lines.isEmpty else { throw Error.invalidLine("") }
    let firstID = DeterministicID.chatGroceryItem(file: file, line: 0)
    if try GroceryItem.find(firstID).fetchOne(db) != nil { return .alreadyApplied }

    let parsed = try envelope.lines.map { line -> GroceryRapidAddItem in
      guard let item = GroceryRapidAddItem(line: line) else { throw Error.invalidLine(line) }
      return item
    }
    let listID = try GroceryRepository.ensureDefaultList(in: db, now: now, uuid: uuid)
    guard let list = try GroceryList.find(listID).fetchOne(db) else {
      throw GroceryRepositoryError.listNotFound(listID)
    }
    for (index, item) in parsed.enumerated() {
      try GroceryRepository.addCustomItem(
        title: item.title,
        itemID: DeterministicID.chatGroceryItem(file: file, line: index),
        sourceID: DeterministicID.chatGrocerySource(file: file, line: index),
        quantityText: item.quantityText,
        unit: item.unit,
        notes: item.notes,
        sourceTitle: "From Chat",
        ingredientText: envelope.lines[index],
        groceryListID: listID,
        in: db,
        now: now,
        uuid: uuid
      )
    }
    return .applied(listID: listID, listTitle: list.title, count: parsed.count)
  }
}
