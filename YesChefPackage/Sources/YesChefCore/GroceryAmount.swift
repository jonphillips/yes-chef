import Foundation

/// The amounts a grocery line represents, including amounts that cannot be added.
public struct GroceryAmount: Equatable, Sendable {
  public enum Part: Equatable, Sendable {
    case measure(Measure)
    case text(String)
  }

  public private(set) var parts: [Part] = []

  public init(quantity: Double?, quantityText: String?, unit: String?) {
    if let quantity {
      parts = [.measure(Measure(quantity: quantity, unit: unit))]
    } else if let text = quantityText?.nonEmptyGroceryText {
      let pieces = unit?.nonEmptyGroceryText == nil ? text.components(separatedBy: " + ") : [text]
      parts = pieces.compactMap(\.nonEmptyGroceryText).map { piece in
        if let number = QuantityParser.leadingQuantity(in: piece), number.upperBound == nil {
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
      return (measure.quantity, formatGroceryQuantity(measure.quantity), measure.unit?.nonEmptyGroceryText)
    }
    let ordered = parts.sorted { rank($0) < rank($1) }
    let text = ordered.map { part in
      switch part {
      case let .measure(measure):
        return [formatGroceryQuantity(measure.quantity), measure.unit?.nonEmptyGroceryText]
          .compactMap { $0 }.joined(separator: " ")
      case let .text(text):
        return text
      }
    }.joined(separator: " + ").nonEmptyGroceryText
    return (nil, text, nil)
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
