import ChatAccessKit
import Foundation
import MCPServerKit
import YesChefCore

struct ExportSnapshot: Sendable {
  var value: ChatAccessExport
  var generatedAt: Date
  var ageMinutes: Int
  var device: String
  var generation: Int64
}

actor ChatAccessExportStore {
  struct RecipeResolution: Sendable {
    var recipe: (id: UUID, title: String, archived: Bool)?
    var error: String?
  }

  private let reader: ChatAccessExportReader
  let now: @Sendable () -> Date
  private var cachedModifiedAt: Date?
  private var cachedData: Data?
  private var cachedSnapshot: ExportSnapshot?

  init(
    containerURL: URL,
    isDevelopment: Bool,
    now: @escaping @Sendable () -> Date,
    materialize: ChatAccessExportReader.Materializer?,
    materializationDeadline: Duration
  ) {
    self.reader = ChatAccessExportReader(
      folder: ChatAccessFolder(containerURL: containerURL, isDevelopment: isDevelopment),
      materializationDeadline: materializationDeadline,
      materialize: materialize
    )
    self.now = now
  }

  func load() async throws -> ExportSnapshot {
    let file: ChatAccessExportFile
    do {
      file = try await reader.readLatest()
    } catch ChatAccessExportReaderError.noExport {
      throw ReadToolError("No Yes Chef export yet. Open Yes Chef on the iPhone or iPad, or tap Refresh in Settings → Chat Access.")
    } catch ChatAccessExportReaderError.materializationTimedOut {
      throw ReadToolError("The Yes Chef export is still downloading from iCloud. Try again in a minute.")
    }

    if file.modifiedAt == cachedModifiedAt, file.data == cachedData, let cachedSnapshot {
      var refreshed = cachedSnapshot
      refreshed.ageMinutes = max(0, Int(now().timeIntervalSince(refreshed.generatedAt) / 60))
      self.cachedSnapshot = refreshed
      return refreshed
    }

    let export = try ChatAccessExportCoding.decode(file.data)
    let age = max(0, Int(now().timeIntervalSince(export.generatedAt) / 60))
    let snapshot = ExportSnapshot(
      value: export,
      generatedAt: export.generatedAt,
      ageMinutes: age,
      device: export.device,
      generation: Int64(file.modifiedAt.timeIntervalSince1970 * 1_000_000)
    )
    cachedModifiedAt = file.modifiedAt
    cachedData = file.data
    cachedSnapshot = snapshot
    return snapshot
  }

  func resolveRecipe(_ ref: String?) async throws -> (id: UUID, title: String, archived: Bool) {
    let snapshot = try await load()
    let index = try ChatAccessReadTools.resolveIndex(ref, expectedKind: .recipe, snapshot: snapshot, count: snapshot.value.recipes.count)
    let recipe = snapshot.value.recipes[index].recipe
    return (recipe.id, recipe.title, recipe.archived)
  }

  func resolveRecipes(_ refs: [String?]) async throws -> [RecipeResolution] {
    guard refs.contains(where: { $0 != nil }) else { return refs.map { _ in RecipeResolution(recipe: nil, error: nil) } }
    let snapshot = try await load()
    return refs.map { ref in
      guard ref != nil else { return RecipeResolution(recipe: nil, error: nil) }
      do {
        let index = try ChatAccessReadTools.resolveIndex(ref, expectedKind: .recipe, snapshot: snapshot, count: snapshot.value.recipes.count)
        let recipe = snapshot.value.recipes[index].recipe
        return RecipeResolution(recipe: (recipe.id, recipe.title, recipe.archived), error: nil)
      } catch {
        return RecipeResolution(recipe: nil, error: error.localizedDescription)
      }
    }
  }

  func resolveMenu(_ ref: String?) async throws -> ChatAccessExport.MenuRecord {
    let snapshot = try await load()
    let index = try ChatAccessReadTools.resolveIndex(ref, expectedKind: .menu, snapshot: snapshot, count: snapshot.value.menus.count)
    return snapshot.value.menus[index]
  }
}

private struct ReadToolError: LocalizedError {
  var errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

enum ChatAccessReadTools {
  enum RefKind: String {
    case recipe = "r"
    case menu = "m"
  }

  static func make(
    containerURL: URL,
    isDevelopment: Bool,
    now: @escaping @Sendable () -> Date,
    materialize: (@Sendable (URL) async throws -> Data)? = nil,
    materializationDeadline: Duration = .seconds(60)
  ) -> [MCPTool] {
    make(store: makeStore(containerURL: containerURL, isDevelopment: isDevelopment, now: now, materialize: materialize, materializationDeadline: materializationDeadline))
  }

  static func makeStore(
    containerURL: URL,
    isDevelopment: Bool,
    now: @escaping @Sendable () -> Date,
    materialize: (@Sendable (URL) async throws -> Data)? = nil,
    materializationDeadline: Duration = .seconds(60)
  ) -> ChatAccessExportStore {
    ChatAccessExportStore(containerURL: containerURL, isDevelopment: isDevelopment, now: now, materialize: materialize, materializationDeadline: materializationDeadline)
  }

  static func make(store: ChatAccessExportStore) -> [MCPTool] {
    return [
      tool("get_labels", "Read the visible label vocabulary and recipe counts.", schema: objectSchema([:], required: [])) { _ in
        let snapshot = try await store.load()
        guard let labels = snapshot.value.labels else {
          return .json(["export": exportMeta(snapshot), "message": .string("This export predates the label vocabulary. Refresh it by opening Yes Chef on an iPhone or iPad."), "facets": .array([]), "loose": .array([])])
        }
        let facets = labels.facets.map { facet in
          MCPValue.object(["name": .string(facet.name), "labels": .array(facet.labels.map { label in MCPValue.object(["path": .array(label.path.map(MCPValue.string)), "recipeCount": .integer(label.recipeCount)]) })])
        }
        let loose: [MCPValue] = labels.loose.map { label in MCPValue.object(["path": .array(label.path.map(MCPValue.string)), "recipeCount": .integer(label.recipeCount)]) }
        return .json(["export": exportMeta(snapshot), "facets": .array(facets), "loose": .array(loose)])
      },
      tool("search_recipes", "Search recipes by name, ingredients, categories, and notes.", schema: objectSchema(["query": stringSchema, "limit": integerSchema], required: ["query"])) { input in
        let args = arguments(input)
        let query = args["query"]?.stringValue ?? ""
        let limit = max(1, min(50, args["limit"]?.intValue ?? 20))
        let snapshot = try await store.load()
        let rows = snapshot.value.recipes.enumerated().filter { _, bundle in
          RecipeSearchMatcher.matches(query: query, in: [bundle.recipe.title, bundle.recipe.subtitle, bundle.recipe.summary].compactMap { $0 } + bundle.ingredients + bundle.categoryNames + bundle.recipeNotes.map(\.text))
        }.sorted { $0.element.recipe.title.localizedCaseInsensitiveCompare($1.element.recipe.title) == .orderedAscending }.prefix(limit).map { index, bundle in
          MCPValue.object(["ref": ref(snapshot, kind: .recipe, index: index), "name": .string(bundle.recipe.title), "cuisine": optional(bundle.recipe.cuisine), "course": optional(bundle.recipe.course), "categories": .array(bundle.categoryNames.map(MCPValue.string)), "totalTime": formattedMinutes(bundle.recipe.totalTimeMinutes), "yield": optional(bundle.recipe.yieldText ?? bundle.recipe.servingsText)])
        }
        return .json(["export": exportMeta(snapshot), "recipes": .array(rows)])
      },
      tool("get_recipe", "Read a recipe from the latest Yes Chef export.", schema: objectSchema(["ref": stringSchema], required: ["ref"])) { input in
        let snapshot = try await store.load()
        let index = try resolveIndex(arguments(input)["ref"]?.stringValue, expectedKind: .recipe, snapshot: snapshot, count: snapshot.value.recipes.count)
        let bundle = snapshot.value.recipes[index]
        let recipeValue: [String: MCPValue] = [
          "name": .string(bundle.recipe.title), "description": optional(bundle.recipe.summary), "yield": optional(bundle.recipe.yieldText ?? bundle.recipe.servingsText),
          "makeAhead": optional(bundle.recipe.makeAhead), "chefItUp": optional(bundle.recipe.chefItUp),
          "prepTime": formattedMinutes(bundle.recipe.prepTimeMinutes), "cookTime": formattedMinutes(bundle.recipe.cookTimeMinutes), "totalTime": formattedMinutes(bundle.recipe.totalTimeMinutes),
          "ingredientSections": .array(bundle.ingredientSections.sorted { $0.sortOrder < $1.sortOrder }.map { section in .object(["name": optional(section.name), "ingredients": .array(bundle.ingredientLines.filter { $0.sectionID == section.id }.sorted { $0.sortOrder < $1.sortOrder }.map { .string($0.originalText) })]) }),
          "instructionSections": .array(bundle.instructionSections.sorted { $0.sortOrder < $1.sortOrder }.map { section in .object(["name": optional(section.name), "steps": .array(bundle.instructionSteps.filter { $0.sectionID == section.id }.sorted { $0.sortOrder < $1.sortOrder }.map { .string($0.text) })]) }),
          "notes": .array(bundle.recipeNotes.sorted { $0.dateCreated < $1.dateCreated }.map { .string($0.text) }), "categories": .array(bundle.categoryNames.map(MCPValue.string)), "sourceURL": optional(bundle.source?.url)
        ]
        return .json(["export": exportMeta(snapshot), "recipe": .object(recipeValue)])
      },
      tool("list_menus", "List menus from the latest Yes Chef export.", schema: objectSchema(["limit": integerSchema], required: [])) { input in
        let snapshot = try await store.load()
        let limit = max(1, min(50, arguments(input)["limit"]?.intValue ?? 20))
        let rows = snapshot.value.menus.enumerated().sorted { $0.element.title.localizedCaseInsensitiveCompare($1.element.title) == .orderedAscending }.prefix(limit).map { index, menu in
          MCPValue.object(["ref": ref(snapshot, kind: .menu, index: index), "title": .string(menu.title), "dayCount": .integer(menu.dayCount), "itemCount": .integer(menu.items.count), "modified": .string(iso(menu.modified))])
        }
        return .json(["export": exportMeta(snapshot), "menus": .array(rows)])
      },
      tool("get_menu", "Read a menu from the latest Yes Chef export.", schema: objectSchema(["ref": stringSchema], required: ["ref"])) { input in
        let snapshot = try await store.load()
        let index = try resolveIndex(arguments(input)["ref"]?.stringValue, expectedKind: .menu, snapshot: snapshot, count: snapshot.value.menus.count)
        let menu = snapshot.value.menus[index]
        let recipes = Dictionary(uniqueKeysWithValues: snapshot.value.recipes.map { ($0.recipe.id, $0.recipe.title) })
        let items = menu.items.map { item in
          var fields: [String: MCPValue] = ["kind": .string(item.kind.rawValue), "title": .string(item.title), "recipe": optional(item.recipeID.flatMap { recipes[$0] }), "day": .integer(item.dayOffset), "slot": .string(item.slot.rawValue), "note": optional(item.note), "scale": .number(item.scale)]
          if let ingredients = item.ingredients { fields["ingredients"] = .array(ingredients.map(MCPValue.string)) }
          return MCPValue.object(fields)
        }
        let plan: [MCPValue]? = menu.prepPlan?.map { step in
          let linkedDish = step.dishIndex.flatMap { index in menu.items.indices.contains(index) ? menu.items[index] : nil }
          let dish = linkedDish.map { MCPValue.string("\($0.title), day \($0.dayOffset)") } ?? step.serves.map(MCPValue.string) ?? .null
          var fields: [String: MCPValue] = ["session": .string(step.session), "task": .string(step.task), "dish": dish]
          if menu.dayCount > 1, let workDay = step.workDayOffset { fields["workDay"] = .integer(workDay) }
          if let makeAheadWindow = step.makeAheadWindow { fields["makeAheadWindow"] = .string(makeAheadWindow) }
          if let time = step.time { fields["time"] = .string(time) }
          return MCPValue.object(fields)
        }
        var menuValue: [String: MCPValue] = ["title": .string(menu.title), "notes": optional(menu.notes), "items": .array(items)]
        if let plan { menuValue["prepPlan"] = .array(plan) }
        return .json(["export": exportMeta(snapshot), "menu": .object(menuValue)])
      },
      tool("get_meal_plan", "Read scheduled items in a date window of up to 31 days.", schema: objectSchema(["from": stringSchema, "to": stringSchema], required: ["from", "to"])) { input in
        let snapshot = try await store.load()
        let args = arguments(input)
        let calendar = Calendar.current
        guard let from = parseCalendarDay(args["from"]?.stringValue, calendar: calendar),
          let to = parseCalendarDay(args["to"]?.stringValue, calendar: calendar),
          let toEndExclusive = calendar.date(byAdding: .day, value: 1, to: to)
        else { throw ReadToolError("Choose a valid date window of at most 31 days within the export's 90-day window.") }
        let inclusiveDays = (calendar.dateComponents([.day], from: from, to: to).day ?? Int.max) + 1
        let generatedDay = calendar.startOfDay(for: snapshot.generatedAt)
        let exportLower = calendar.date(byAdding: .day, value: -30, to: generatedDay) ?? generatedDay
        let exportUpperExclusive = calendar.date(byAdding: .day, value: 61, to: generatedDay) ?? generatedDay
        guard to >= from, inclusiveDays <= 31,
          from >= exportLower,
          toEndExclusive <= exportUpperExclusive
        else { throw ReadToolError("Choose a valid date window of at most 31 days within the export's 90-day window.") }
        let rows = snapshot.value.mealPlan.filter { $0.scheduledDate >= from && $0.scheduledDate < toEndExclusive }.map { item in
          var fields: [String: MCPValue] = ["kind": .string(item.kind.rawValue), "title": .string(item.title), "date": .string(calendarDate(item.scheduledDate, calendar: calendar)), "slot": .string(item.slot.rawValue), "note": optional(item.note), "scale": .number(item.scale)]
          if let ingredients = item.ingredients { fields["ingredients"] = .array(ingredients.map(MCPValue.string)) }
          return MCPValue.object(fields)
        }
        return .json(["export": exportMeta(snapshot), "items": .array(rows)])
      },
    ]
  }

  private static let stringSchema: MCPValue = .object(["type": .string("string")])
  private static let integerSchema: MCPValue = .object(["type": .string("integer")])
  private static func objectSchema(_ properties: [String: MCPValue], required: [String]) -> MCPValue {
    .object(["type": .string("object"), "properties": .object(properties), "required": .array(required.map(MCPValue.string)), "additionalProperties": .bool(false)])
  }
  private static func tool(_ name: String, _ description: String, schema: MCPValue, handler: @escaping @Sendable (MCPValue) async throws -> MCPToolResult) -> MCPTool {
    MCPTool(name: name, description: description, inputSchema: schema, annotations: .init(readOnly: true, openWorld: false), handler: handler)
  }
  private static func arguments(_ input: MCPValue) -> [String: MCPValue] { input.objectValue ?? [:] }
  private static func ref(_ snapshot: ExportSnapshot, kind: RefKind, index: Int) -> MCPValue { .string("\(snapshot.generation).\(kind.rawValue)\(index)") }
  static func resolveIndex(_ ref: String?, expectedKind: RefKind, snapshot: ExportSnapshot, count: Int) throws -> Int {
    guard let ref else { throw ReadToolError("That reference is from an older export; search again.") }
    let pieces = ref.split(separator: ".")
    guard pieces.count == 2, let generation = Int64(pieces[0]), let typedIndex = pieces[1].first, let index = Int(pieces[1].dropFirst()) else {
      throw ReadToolError("That reference is from an older export; search again.")
    }
    guard String(typedIndex) == expectedKind.rawValue else {
      let kindName = expectedKind == .recipe ? "recipe" : "menu"
      throw ReadToolError("That reference isn't a \(kindName); search again.")
    }
    guard generation == snapshot.generation, index >= 0, index < count else {
      throw ReadToolError("That reference is from an older export; search again.")
    }
    return index
  }
  private static func exportMeta(_ snapshot: ExportSnapshot) -> MCPValue {
    .object(["generatedAt": .string(iso(snapshot.generatedAt)), "ageMinutes": .integer(snapshot.ageMinutes), "device": .string(snapshot.device)])
  }
  private static func optional(_ value: String?) -> MCPValue { value.map(MCPValue.string) ?? .null }
  private static func formattedMinutes(_ value: Int?) -> MCPValue { optional(value.map { "\($0) min" }) }
  private static func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
  private static func calendarDate(_ date: Date, calendar: Calendar) -> String {
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date)
  }
  private static func parseCalendarDay(_ value: String?, calendar: Calendar) -> Date? {
    guard let value else { return nil }
    let components = value.split(separator: "-").compactMap { Int($0) }
    if components.count == 3, components[0] >= 1_000 {
      return calendar.date(from: DateComponents(year: components[0], month: components[1], day: components[2])).map(calendar.startOfDay(for:))
    }
    return ISO8601DateFormatter().date(from: value).map(calendar.startOfDay(for:))
  }
}

private extension MCPValue {
  var intValue: Int? {
    guard case let .integer(value) = self else { return nil }
    return value
  }
}
