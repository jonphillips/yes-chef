import Foundation

/// The amounts a grocery line represents, including amounts that cannot be added.
public struct GroceryAmount: Equatable, Sendable {
  public enum Part: Equatable, Sendable {
    case measure(Measure)
    case text(String)
  }

  public private(set) var parts: [Part] = []

  public init(quantity: Double?, quantityText: String?, unit: String?) {
    if let quantity, quantity.isFinite {
      parts = [.measure(Measure(quantity: quantity, unit: unit))]
    } else if let text = quantityText?.nonEmptyGroceryText {
      let pieces = unit?.nonEmptyGroceryText == nil ? text.components(separatedBy: " + ") : [text]
      parts = pieces.compactMap(\.nonEmptyGroceryText).map { piece in
        if let number = QuantityParser.leadingQuantity(in: piece), number.value.isFinite, number.upperBound == nil {
          let remainder = String(piece[number.range.upperBound...]).nonEmptyGroceryText
          let parsedUnit = unit?.nonEmptyGroceryText ?? remainder
          if unit == nil || remainder == nil {
            return .measure(Measure(quantity: number.value, unit: parsedUnit))
          }
        }
        return .text([piece, unit?.nonEmptyGroceryText].compactMap { $0 }.joined(separator: " "))
      }
    }
  }

  public var isCombined: Bool { parts.count > 1 }

  public func adding(_ other: Self) -> Self {
    var result = self
    for part in other.parts {
      if case let .measure(incoming) = part {
        var merged = false
        for index in result.parts.indices {
          if case let .measure(existing) = result.parts[index],
             let sum = existing.merged(with: incoming) {
            result.parts[index] = .measure(sum)
            merged = true
            break
          }
        }
        if merged { continue }
      }
      result.parts.append(part)
    }
    return result
  }

  public var stored: (quantity: Double?, quantityText: String?, unit: String?) {
    if parts.count == 1, case let .measure(measure) = parts[0] {
      return (measure.quantity, Self.displayQuantity(measure.quantity), measure.unit?.nonEmptyGroceryText)
    }
    let ordered = parts.sorted { rank($0) < rank($1) }
    let text = ordered.map { part in
      switch part {
      case let .measure(measure):
        return [Self.storedQuantity(measure.quantity), measure.unit?.nonEmptyGroceryText]
          .compactMap { $0 }.joined(separator: " ")
      case let .text(text):
        return text
      }
    }.joined(separator: " + ").nonEmptyGroceryText
    return (nil, text, nil)
  }

  private static func displayQuantity(_ quantity: Double) -> String {
    guard abs(quantity) < Double(Int.max) / 16 else { return String(quantity) }
    return formatGroceryQuantity(quantity)
  }

  private static func storedQuantity(_ quantity: Double) -> String {
    let formatted = displayQuantity(quantity)
    if QuantityParser.leadingQuantity(in: formatted)?.value == quantity { return formatted }
    return String(quantity)
  }

  private func rank(_ part: Part) -> Int {
    switch part {
    case let .measure(measure): measure.unit?.nonEmptyGroceryText == nil ? 1 : 0
    case .text: 2
    }
  }
}

extension GroceryItem {
  var groceryAmount: GroceryAmount {
    GroceryAmount(quantity: quantity, quantityText: quantityText, unit: unit)
  }

  mutating func setGroceryAmount(_ amount: GroceryAmount) {
    let stored = amount.stored
    quantity = stored.quantity
    quantityText = stored.quantityText
    unit = stored.unit
  }

  var hasCombinedGroceryAmount: Bool {
    quantity == nil && unit == nil && groceryAmount.isCombined
  }
}

extension GroceryGeneratedItemDraft {
  var groceryAmount: GroceryAmount {
    GroceryAmount(quantity: quantity, quantityText: quantityText, unit: unit)
  }
}

extension Array where Element == GroceryItem {
  func preferredForGeneratedDraft(_ draft: GroceryGeneratedItemDraft, fixes: IngredientNameFixes) -> GroceryItem? {
    first { $0.hasCombinedGroceryAmount && GroceryRepository.canConsolidate($0, with: draft, fixes: fixes) }
      ?? first { GroceryRepository.canConsolidate($0, with: draft, fixes: fixes) }
  }
}

func generatedAmount(
  for source: GroceryItemSource, item: GroceryItem, in db: Database
) throws -> GroceryAmount? {
  if source.origin == .custom {
    guard let text = source.ingredientText?.nonEmptyGroceryText else { return nil }
    let fixes = try IngredientNameFixes.load(in: db)
    let key = fixes.canonicalName(item.canonicalName ?? item.title)
    let words = text.split(whereSeparator: \.isWhitespace)
    for index in words.indices where index > 0 {
      let suffix = words[index...].joined(separator: " ")
      if key != nil, fixes.canonicalName(suffix) == key {
        let prefix = words[..<index].joined(separator: " ")
        return GroceryAmount(quantity: nil, quantityText: prefix, unit: nil)
      }
    }
    return nil
  }
  let line: GroceryIngredientLine?
  if let lineID = source.ingredientLineID {
    line = try IngredientLine.find(lineID).fetchOne(db).map(GroceryIngredientLine.init)
  } else if source.noteIngredientID != nil {
    line = try NoteIngredientRepository.groceryLine(for: source, in: db)
  } else {
    line = nil
  }
  guard let line else { return nil }
  let scale = try groceryScale(
    recipeID: source.recipeID, menuItemID: source.menuItemID, mealPlanItemID: source.mealPlanItemID, in: db
  )
  let amount = GroceryGeneratedItemDraft(line: line, scale: scale, fixes: try IngredientNameFixes.load(in: db))
  return amount.groceryAmount.parts.isEmpty ? nil : amount.groceryAmount
}
