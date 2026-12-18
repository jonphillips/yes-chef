import Foundation
import SQLiteData

@Table("mealPlanItemIngredients")
public struct MealPlanItemIngredient: Codable, Identifiable, Equatable, Sendable {
  public let id: UUID
  public var mealPlanItemID: MealPlanItem.ID
  public var originalText: String
  public var quantity: Double?
  public var quantityText: String?
  public var unit: String?
  public var item: String?
  public var canonicalName: String?
  public var preparation: String?
  public var comment: String?
  public var sortOrder: Int

  public init(id: UUID, mealPlanItemID: MealPlanItem.ID, line: GroceryIngredientLine) {
    self.id = id
    self.mealPlanItemID = mealPlanItemID
    self.originalText = line.originalText
    self.quantity = line.quantity
    self.quantityText = line.quantityText
    self.unit = line.unit
    self.item = line.item
    self.canonicalName = line.canonicalName
    self.preparation = line.preparation
    self.comment = line.comment
    self.sortOrder = line.sortOrder
  }

  public var line: GroceryIngredientLine {
    GroceryIngredientLine(
      id: id, originalText: originalText, quantity: quantity,
      quantityText: quantityText, unit: unit, item: item, canonicalName: canonicalName,
      preparation: preparation, comment: comment, sortOrder: sortOrder
    )
  }
}

@Table("menuItemIngredients")
public struct MenuItemIngredient: Codable, Identifiable, Equatable, Sendable {
  public let id: UUID
  public var menuItemID: MenuItem.ID
  public var originalText: String
  public var quantity: Double?
  public var quantityText: String?
  public var unit: String?
  public var item: String?
  public var canonicalName: String?
  public var preparation: String?
  public var comment: String?
  public var sortOrder: Int

  public init(id: UUID, menuItemID: MenuItem.ID, line: GroceryIngredientLine) {
    self.id = id
    self.menuItemID = menuItemID
    self.originalText = line.originalText
    self.quantity = line.quantity
    self.quantityText = line.quantityText
    self.unit = line.unit
    self.item = line.item
    self.canonicalName = line.canonicalName
    self.preparation = line.preparation
    self.comment = line.comment
    self.sortOrder = line.sortOrder
  }

  public var line: GroceryIngredientLine {
    GroceryIngredientLine(
      id: id, originalText: originalText, quantity: quantity,
      quantityText: quantityText, unit: unit, item: item, canonicalName: canonicalName,
      preparation: preparation, comment: comment, sortOrder: sortOrder
    )
  }
}

public enum NoteIngredientParent: Hashable, Sendable {
  case mealPlan(MealPlanItem.ID)
  case menu(MenuItem.ID)
}

public enum GroceryIngredientLineID: Hashable, Sendable {
  case recipe(IngredientLine.ID)
  case mealPlanNote(UUID)
  case menuNote(UUID)

  public var rawValue: UUID {
    switch self {
    case let .recipe(id), let .mealPlanNote(id), let .menuNote(id): id
    }
  }
}

public enum NoteIngredientError: Error, Equatable {
  case parentIsNotNote
  case destinationNotEmpty
}

public enum NoteIngredientRepository {
  public static func lines(for parent: NoteIngredientParent, in db: Database) throws -> [GroceryIngredientLine] {
    switch parent {
    case let .mealPlan(id):
      return try MealPlanItemIngredient.where { $0.mealPlanItemID.eq(id) }.fetchAll(db)
        .sorted { $0.sortOrder < $1.sortOrder }.map(\.line)
    case let .menu(id):
      return try MenuItemIngredient.where { $0.menuItemID.eq(id) }.fetchAll(db)
        .sorted { $0.sortOrder < $1.sortOrder }.map(\.line)
    }
  }

  public static func save(
    _ text: String, for parent: NoteIngredientParent, in db: Database, uuid: () -> UUID
  ) throws {
    try requireNote(parent, in: db)
    let old = try lines(for: parent, in: db)
    var available = old
    let texts = text.split(whereSeparator: \.isNewline)
      .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    var kept: Set<UUID> = []
    for (index, text) in texts.enumerated() {
      var line: GroceryIngredientLine
      let exists: Bool
      if let match = available.firstIndex(where: { $0.originalText == text }) {
        line = available.remove(at: match)
        exists = true
      } else {
        let parsed = IngredientParser.parse(text)
        line = GroceryIngredientLine(
          id: uuid(), originalText: text, quantity: parsed.quantity,
          quantityText: parsed.quantityText, unit: parsed.unit, item: parsed.item,
          canonicalName: CanonicalIngredient.baseName(parsed.item ?? parsed.parsingText),
          preparation: parsed.preparation, comment: parsed.comment, sortOrder: index
        )
        exists = false
      }
      kept.insert(line.id)
      if !exists || line.sortOrder != index {
        line.sortOrder = index
        try persist(line, for: parent, exists: exists, in: db)
      }
    }
    for line in old where !kept.contains(line.id) {
      switch parent {
      case .mealPlan: try MealPlanItemIngredient.find(line.id).delete().execute(db)
      case .menu: try MenuItemIngredient.find(line.id).delete().execute(db)
      }
    }
  }

  @discardableResult
  public static func copy(
    from source: NoteIngredientParent, to destination: NoteIngredientParent, in db: Database, uuid: () -> UUID
  ) throws -> [UUID: UUID] {
    try requireNote(destination, in: db)
    guard try lines(for: destination, in: db).isEmpty else { throw NoteIngredientError.destinationNotEmpty }
    var ids: [UUID: UUID] = [:]
    for var line in try lines(for: source, in: db) {
      let oldID = line.id
      line.id = uuid()
      try persist(line, for: destination, exists: false, in: db)
      ids[oldID] = line.id
    }
    return ids
  }

  public static func delete(for parent: NoteIngredientParent, in db: Database) throws {
    for line in try lines(for: parent, in: db) {
      switch parent {
      case .mealPlan: try MealPlanItemIngredient.find(line.id).delete().execute(db)
      case .menu: try MenuItemIngredient.find(line.id).delete().execute(db)
      }
    }
  }

  private static func requireNote(_ parent: NoteIngredientParent, in db: Database) throws {
    switch parent {
    case let .mealPlan(id):
      guard try MealPlanItem.find(id).fetchOne(db)?.kind == .note else { throw NoteIngredientError.parentIsNotNote }
    case let .menu(id):
      guard try MenuItem.find(id).fetchOne(db)?.kind == .note else { throw NoteIngredientError.parentIsNotNote }
    }
  }

  private static func persist(
    _ line: GroceryIngredientLine, for parent: NoteIngredientParent, exists: Bool, in db: Database
  ) throws {
    switch parent {
    case let .mealPlan(id):
      let row = MealPlanItemIngredient(id: line.id, mealPlanItemID: id, line: line)
      if exists {
        try MealPlanItemIngredient.upsert { row }.execute(db)
      } else {
        try MealPlanItemIngredient.insert { row }.execute(db)
      }
    case let .menu(id):
      let row = MenuItemIngredient(id: line.id, menuItemID: id, line: line)
      if exists {
        try MenuItemIngredient.upsert { row }.execute(db)
      } else {
        try MenuItemIngredient.insert { row }.execute(db)
      }
    }
  }

  static func groceryLine(for source: GroceryItemSource, in db: Database) throws -> GroceryIngredientLine? {
    guard let id = source.noteIngredientID else { return nil }
    if source.menuItemID != nil {
      return try MenuItemIngredient.find(id).fetchOne(db)?.line
    }
    return try MealPlanItemIngredient.find(id).fetchOne(db)?.line
  }
}
