import Foundation

public struct GroceryIngredientLine: Identifiable, Equatable, Sendable {
  public var id: UUID
  public var originalText: String
  public var quantity: Double?
  public var quantityText: String?
  public var unit: String?
  public var item: String?
  public var canonicalName: String?
  public var preparation: String?
  public var comment: String?
  public var sortOrder: Int

  init(
    id: UUID, originalText: String, quantity: Double? = nil, quantityText: String? = nil,
    unit: String? = nil, item: String? = nil, canonicalName: String? = nil,
    preparation: String? = nil, comment: String? = nil, sortOrder: Int
  ) {
    self.id = id
    self.originalText = originalText
    self.quantity = quantity
    self.quantityText = quantityText
    self.unit = unit
    self.item = item
    self.canonicalName = canonicalName
    self.preparation = preparation
    self.comment = comment
    self.sortOrder = sortOrder
  }

  init(_ line: IngredientLine) {
    self.init(id: line.id, originalText: line.originalText, quantity: line.quantity,
      quantityText: line.quantityText, unit: line.unit, item: line.item, canonicalName: line.canonicalName,
      preparation: line.preparation, comment: line.comment, sortOrder: line.sortOrder)
  }

  public var canonicalIngredientName: String? {
    canonicalName ?? CanonicalIngredient.baseName(item ?? originalText)
  }

  var groceryItemTitle: String {
    CanonicalIngredient.displayName(item?.nonEmptyGroceryText ?? originalText)
  }

  var groceryQuantityText: String? {
    quantityText?.nonEmptyGroceryText ?? quantity.map(formatGroceryQuantity)
  }

  var groceryNotes: String? {
    [preparation, comment].compactMap { $0?.nonEmptyGroceryText }
      .joined(separator: "; ").nonEmptyGroceryText
  }
}
