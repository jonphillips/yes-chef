import Foundation
import SQLiteData

public struct IngredientReparseBackfillReport: Equatable, Sendable {
  public var updatedIngredientLineIDs: [IngredientLine.ID]

  public init(updatedIngredientLineIDs: [IngredientLine.ID] = []) {
    self.updatedIngredientLineIDs = updatedIngredientLineIDs
  }

  public var hasFindings: Bool { !updatedIngredientLineIDs.isEmpty }

  public var logSummary: String {
    "ingredient-reparse updatedCount=\(updatedIngredientLineIDs.count)"
  }

  public var debugLogSummary: String {
    let ids = updatedIngredientLineIDs.map(\.uuidString).joined(separator: ",")
    return "ingredient-reparse updatedIDs=[\(ids)]"
  }
}

extension RecipeRepository {
  /// Rebuilds parse fields from the preserved source line after parser corrections ship.
  public static func reparseIngredientLines(in db: Database) throws -> IngredientReparseBackfillReport {
    var report = IngredientReparseBackfillReport()
    let lines = try IngredientLine.fetchAll(db).sorted { $0.id.uuidString < $1.id.uuidString }

    for var line in lines where !line.isHeader {
      let parsed = IngredientParser.parse(line.originalText)
      let canonicalName = CanonicalIngredient.baseName(parsed.item ?? parsed.parsingText)
      let confidence: ParseConfidence = parsed.quantity == nil ? .low : .medium
      guard line.quantity != parsed.quantity
        || line.quantityText != parsed.quantityText
        || line.unit != parsed.unit
        || line.item != parsed.item
        || line.canonicalName != canonicalName
        || line.preparation != parsed.preparation
        || line.comment != parsed.comment
        || line.confidence != confidence
      else { continue }

      line.quantity = parsed.quantity
      line.quantityText = parsed.quantityText
      line.unit = parsed.unit
      line.item = parsed.item
      line.canonicalName = canonicalName
      line.preparation = parsed.preparation
      line.comment = parsed.comment
      line.confidence = confidence
      try IngredientLine.upsert { line }.execute(db)
      report.updatedIngredientLineIDs.append(line.id)
    }
    return report
  }
}
