import Foundation
import CryptoKit
import SQLiteData

/// Text-only snapshot shared with the macOS MCP helper. The format is deliberately
/// separate from the database schema and carries no sync or image payloads.
public struct ChatAccessExport: Codable, Equatable, Sendable {
  public var format: String
  public var version: Int
  public var generatedAt: Date
  public var device: String
  public var recipes: [RecipeBundleCoding.RecipeBundle]
  public var menus: [MenuRecord]
  public var mealPlan: [MealPlanRecord]
  public var labels: Labels?

  public init(
    generatedAt: Date,
    device: String,
    recipes: [RecipeBundleCoding.RecipeBundle],
    menus: [MenuRecord],
    mealPlan: [MealPlanRecord],
    labels: Labels? = nil
  ) {
    self.format = "yc-library-export"
    self.version = 1
    self.generatedAt = generatedAt
    self.device = device
    self.recipes = recipes.map { bundle in
      var bundle = bundle
      bundle.photos = []
      bundle.recipe.originalSnapshot = nil
      return bundle
    }
    self.menus = menus
    self.mealPlan = mealPlan
    self.labels = labels
  }

  public struct Labels: Codable, Equatable, Sendable {
    public var facets: [FacetRecord]
    public var loose: [LabelRecord]

    public init(facets: [FacetRecord], loose: [LabelRecord]) {
      self.facets = facets
      self.loose = loose
    }
  }

  public struct FacetRecord: Codable, Equatable, Sendable {
    public var name: String
    public var labels: [LabelRecord]

    public init(name: String, labels: [LabelRecord]) {
      self.name = name
      self.labels = labels
    }
  }

  public struct LabelRecord: Codable, Equatable, Sendable {
    public var path: [String]
    public var recipeCount: Int

    public init(path: [String], recipeCount: Int) {
      self.path = path
      self.recipeCount = recipeCount
    }
  }

  public struct MenuRecord: Codable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var notes: String?
    public var dayCount: Int
    public var modified: Date
    public var items: [MenuItemRecord]
    public var prepPlan: [PrepStepRecord]?

    public init(id: UUID, title: String, notes: String?, dayCount: Int, modified: Date, items: [MenuItemRecord], prepPlan: [PrepStepRecord]? = nil) {
      self.id = id
      self.title = title
      self.notes = notes
      self.dayCount = dayCount
      self.modified = modified
      self.items = items
      self.prepPlan = prepPlan
    }
  }

  public struct PrepStepRecord: Codable, Equatable, Sendable {
    public var workDayOffset: Int?
    public var session: String
    public var task: String
    public var serves: String?
    public var makeAheadWindow: String?
    public var time: String?
    public var dishIndex: Int?

    public init(workDayOffset: Int?, session: String, task: String, serves: String?, dishIndex: Int?, makeAheadWindow: String? = nil, timeOfDay: Int? = nil) {
      self.workDayOffset = workDayOffset
      self.session = session
      self.task = task
      self.serves = serves
      self.dishIndex = dishIndex
      self.makeAheadWindow = makeAheadWindow
      self.time = timeOfDay.flatMap(PrepPlanTime.string(from:))
    }
  }

  public struct MenuItemRecord: Codable, Equatable, Sendable {
    public var kind: MealPlanItemKind
    public var title: String
    public var recipeID: UUID?
    public var dayOffset: Int
    public var slot: MealPlanItemSlot
    public var note: String?
    public var ingredients: [String]?
    public var scale: Double

    public init(kind: MealPlanItemKind, title: String, recipeID: UUID?, dayOffset: Int, slot: MealPlanItemSlot, note: String?, scale: Double, ingredients: [String]? = nil) {
      self.kind = kind
      self.title = title
      self.recipeID = recipeID
      self.dayOffset = dayOffset
      self.slot = slot
      self.note = note
      self.ingredients = ingredients
      self.scale = scale
    }
  }

  public struct MealPlanRecord: Codable, Equatable, Sendable {
    public var kind: MealPlanItemKind
    public var title: String
    public var recipeID: UUID?
    public var scheduledDate: Date
    public var slot: MealPlanItemSlot
    public var note: String?
    public var ingredients: [String]?
    public var scale: Double

    public init(kind: MealPlanItemKind, title: String, recipeID: UUID?, scheduledDate: Date, slot: MealPlanItemSlot, note: String?, scale: Double, ingredients: [String]? = nil) {
      self.kind = kind
      self.title = title
      self.recipeID = recipeID
      self.scheduledDate = scheduledDate
      self.slot = slot
      self.note = note
      self.ingredients = ingredients
      self.scale = scale
    }
  }
}

public enum ChatAccessExportError: LocalizedError, Equatable {
  case unsupportedFormat(found: String)
  case unsupportedVersion(found: Int, supported: Int)

  public var errorDescription: String? {
    switch self {
    case let .unsupportedFormat(found):
      "This file uses the export format `\(found)`; this helper expects `yc-library-export`."
    case let .unsupportedVersion(found, supported):
      "This Yes Chef export uses version \(found); this helper supports version \(supported). Update the helper before reading it."
    }
  }
}

public enum ChatAccessExportCoding {
  private struct Header: Decodable {
    var format: String
    var version: Int
  }

  public static func encode(_ export: ChatAccessExport) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try encoder.encode(export)
  }

  public static func fingerprint(_ export: ChatAccessExport) throws -> String {
    var normalized = export
    normalized.generatedAt = Date(timeIntervalSince1970: 0)
    normalized.device = ""
    let digest = SHA256.hash(data: try encode(normalized))
    return digest.map { String(format: "%02x", $0) }.joined()
  }

  public static func decode(_ data: Data) throws -> ChatAccessExport {
    let header = try JSONDecoder().decode(Header.self, from: data)
    guard header.format == "yc-library-export" else {
      throw ChatAccessExportError.unsupportedFormat(found: header.format)
    }
    guard header.version == 1 else {
      throw ChatAccessExportError.unsupportedVersion(found: header.version, supported: 1)
    }
    return try JSONDecoder().decode(ChatAccessExport.self, from: data)
  }
}

public enum ChatAccessExportBuilder {
  public static func build(in db: Database, generatedAt: Date, device: String, calendar: Calendar = .current) throws -> ChatAccessExport {
    let recipes = try Recipe.fetchAll(db)
    let sources = try RecipeSource.fetchAll(db)
    let ingredientSections = try IngredientSection.fetchAll(db)
    let ingredientLines = try IngredientLine.fetchAll(db)
    let instructionSections = try InstructionSection.fetchAll(db)
    let instructionSteps = try InstructionStep.fetchAll(db)
    let recipeNotes = try RecipeNote.fetchAll(db)
    let recipeCategories = try RecipeCategory.fetchAll(db)
    let allFacets = try Facet.fetchAll(db)
    let allCategories = try Category.fetchAll(db)
    let categoriesByID = Dictionary(uniqueKeysWithValues: allCategories.map { ($0.id, $0.name) })
    let photos = try RecipePhoto.fetchAll(db)
    let sourcesByRecipeID = Dictionary(uniqueKeysWithValues: sources.map { ($0.recipeID, $0) })
    let ingredientSectionsByRecipeID = Dictionary(grouping: ingredientSections, by: \.recipeID)
    let ingredientLinesByRecipeID = Dictionary(grouping: ingredientLines, by: \.recipeID)
    let instructionSectionsByRecipeID = Dictionary(grouping: instructionSections, by: \.recipeID)
    let instructionStepsByRecipeID = Dictionary(grouping: instructionSteps, by: \.recipeID)
    let notesByRecipeID = Dictionary(grouping: recipeNotes, by: \.recipeID)
    let categoriesByRecipeID = Dictionary(grouping: recipeCategories, by: \.recipeID)
    let vocabulary = LabelVocabulary(facets: allFacets, categories: allCategories)
    let facets = vocabulary.facets
    let visibleCategories = vocabulary.categories
    let categoryRowsByID = Dictionary(uniqueKeysWithValues: allCategories.map { ($0.id, $0) })
    let assignmentsByCategoryID = Dictionary(grouping: recipeCategories, by: \.categoryID)
    let exportedLabels = ChatAccessExport.Labels(
      facets: facets.map { facet in
        ChatAccessExport.FacetRecord(
          name: facet.name,
          labels: visibleCategories.filter { $0.facetID == facet.id }.map { category in
            ChatAccessExport.LabelRecord(
              path: CategoryHierarchy.pathComponents(for: category, categoriesByID: categoryRowsByID),
              recipeCount: Set(assignmentsByCategoryID[category.id, default: []].map(\.recipeID)).count
            )
          }
        )
      },
      loose: visibleCategories.filter { $0.facetID == nil }.map { category in
        ChatAccessExport.LabelRecord(
          path: CategoryHierarchy.pathComponents(for: category, categoriesByID: categoryRowsByID),
          recipeCount: Set(assignmentsByCategoryID[category.id, default: []].map(\.recipeID)).count
        )
      }
    )
    let photosByRecipeID = Dictionary(grouping: photos, by: \.recipeID)

    let bundles = recipes.map { recipe in
      let id = recipe.id
      let sections = ingredientSectionsByRecipeID[id, default: []].sorted { $0.sortOrder < $1.sortOrder }
      let lines = ingredientLinesByRecipeID[id, default: []].sorted { $0.sortOrder < $1.sortOrder }
      let methodSections = instructionSectionsByRecipeID[id, default: []].sorted { $0.sortOrder < $1.sortOrder }
      let steps = instructionStepsByRecipeID[id, default: []].sorted { $0.sortOrder < $1.sortOrder }
      let notes = notesByRecipeID[id, default: []].sorted { $0.dateCreated < $1.dateCreated }
      let categoryNames = categoriesByRecipeID[id, default: []].compactMap { categoriesByID[$0.categoryID] }.sorted()
      return RecipeBundleCoding.RecipeBundle(recipe: recipe, source: sourcesByRecipeID[id], ingredientSections: sections, ingredientLines: lines, instructionSections: methodSections, instructionSteps: steps, recipeNotes: notes, photos: photosByRecipeID[id, default: []], categoryNames: categoryNames)
    }

    let menuIngredients = Dictionary(grouping: try MenuItemIngredient.fetchAll(db), by: \.menuItemID)
    let mealIngredients = Dictionary(grouping: try MealPlanItemIngredient.fetchAll(db), by: \.mealPlanItemID)
    func texts(_ lines: [String]) -> [String]? { lines.isEmpty ? nil : lines }
    let menuItems = try MenuItem.fetchAll(db)
    let menuItemsByMenuID = Dictionary(grouping: menuItems, by: \.menuID)
    let menus = try Menu.fetchAll(db).map { menu in
      let sortedItems = menuItemsByMenuID[menu.id, default: []].sorted { ($0.dayOffset, $0.mealSlot.sortOrder, $0.sortOrder) < ($1.dayOffset, $1.mealSlot.sortOrder, $1.sortOrder) }
      let dishIndices = Dictionary(uniqueKeysWithValues: sortedItems.enumerated().map { ($1.id, $0) })
      return ChatAccessExport.MenuRecord(
        id: menu.id,
        title: menu.title,
        notes: menu.notes,
        dayCount: menu.dayCount,
        modified: menu.dateModified,
        items: sortedItems.map {
          ChatAccessExport.MenuItemRecord(kind: $0.kind, title: $0.title, recipeID: $0.recipeID, dayOffset: $0.dayOffset, slot: $0.mealSlot, note: $0.notes, scale: $0.scale,
            ingredients: $0.kind == .note ? texts((menuIngredients[$0.id] ?? []).sorted { $0.sortOrder < $1.sortOrder }.map(\.originalText)) : nil)
        },
        prepPlan: try PrepPlanStepRepository.steps(for: menu.id, in: db).map {
          ChatAccessExport.PrepStepRecord(workDayOffset: $0.workDayOffset, session: $0.session, task: $0.task, serves: $0.serves, dishIndex: $0.sourceDish.flatMap { dishIndices[$0] }, makeAheadWindow: $0.makeAheadWindow, timeOfDay: $0.timeOfDay)
        }
      )
    }

    let generatedDay = calendar.startOfDay(for: generatedAt)
    let lower = calendar.date(byAdding: .day, value: -30, to: generatedDay) ?? generatedDay
    let upperExclusive = calendar.date(byAdding: .day, value: 61, to: generatedDay) ?? generatedDay
    let mealPlan = try MealPlanItem.fetchAll(db)
      .filter { $0.scheduledDate >= lower && $0.scheduledDate < upperExclusive }
      .sorted { ($0.scheduledDate, $0.mealSlot.sortOrder, $0.sortOrder) < ($1.scheduledDate, $1.mealSlot.sortOrder, $1.sortOrder) }
      .map { ChatAccessExport.MealPlanRecord(kind: $0.kind, title: $0.title, recipeID: $0.recipeID, scheduledDate: $0.scheduledDate, slot: $0.mealSlot, note: $0.notes, scale: $0.scale,
        ingredients: $0.kind == .note ? texts((mealIngredients[$0.id] ?? []).sorted { $0.sortOrder < $1.sortOrder }.map(\.originalText)) : nil) }
    return ChatAccessExport(generatedAt: generatedAt, device: device, recipes: bundles, menus: menus, mealPlan: mealPlan, labels: exportedLabels)
  }
}
