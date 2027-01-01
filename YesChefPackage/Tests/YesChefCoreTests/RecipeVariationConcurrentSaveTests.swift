import CustomDump
import Foundation
import SQLiteData
import Testing
@testable import YesChefCore

/// Whole saves of an open variation, from the opened copy to the recipe as the reader resolves it.
@Suite
struct RecipeVariationConcurrentSaveTests {
  private let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
  private let recipeID = SampleUUIDSequence.uuid(32_001)
  private let batterID = SampleUUIDSequence.uuid(32_002)
  private let sauceID = SampleUUIDSequence.uuid(32_003)
  private let eggID = SampleUUIDSequence.uuid(32_004)
  private let milkID = SampleUUIDSequence.uuid(32_005)
  private let methodID = SampleUUIDSequence.uuid(32_006)
  private let mixID = SampleUUIDSequence.uuid(32_007)
  private let restID = SampleUUIDSequence.uuid(32_008)
  private let fryID = SampleUUIDSequence.uuid(32_009)
  private let variationID = SampleUUIDSequence.uuid(32_010)

  @Test(arguments: [nil, "sauce", "Gone"] as [String?])
  func anAddedIngredientCanBeChangedAndRemovedHoweverItsSectionWasWritten(_ section: String?) throws {
    let database = try makeDatabase(.init(ingredientOps: [.add(line: "1 lime", sectionName: section)], methodStepReplacements: []))
    var (opened, detail) = try open(database)
    let index = try #require(detail.ingredientLines.firstIndex { $0.originalText == "1 lime" })
    detail.ingredientLines[index].originalText = "1 lemon"
    try save(detail, opened: opened, in: database)
    #expect(Set(try ingredients(database)) == ["1 egg", "1 cup milk", "1 lemon"])

    (opened, detail) = try open(database)
    detail.ingredientLines.removeAll { $0.originalText == "1 lemon" }
    try save(detail, opened: opened, in: database)
    expectNoDifference(try ingredients(database), ["1 egg", "1 cup milk"])
  }

  @Test
  func aStoredChangeAnchoredByTextIsReplacedNotRepeated() throws {
    let database = try makeDatabase(.init(
      ingredientOps: [.substitute(.init(originalText: "1 egg"), line: "1 duck egg")], methodStepReplacements: []
    ))
    var (opened, detail) = try open(database)
    let index = try #require(detail.ingredientLines.firstIndex { $0.id == eggID })
    detail.ingredientLines[index].originalText = "2 quail eggs"
    try save(detail, opened: opened, in: database)
    expectNoDifference(try ingredients(database), ["2 quail eggs", "1 cup milk"])
  }

  @Test
  func bothDevicesEditingOneVariationKeepsBoth() throws {
    let database = try makeDatabase(.init(ingredientOps: [], methodStepReplacements: []))
    let (opened, start) = try open(database)

    var theirs = start
    theirs.ingredientLines[0].originalText = "3 eggs"
    addIngredient("Their butter", to: &theirs)
    insertStep("Cover.\n\nChill.", at: 2, in: &theirs)
    try save(theirs, opened: opened, in: database)

    var mine = start
    mine.ingredientLines.removeAll { $0.id == milkID }
    addIngredient("My capers", to: &mine)
    mine.instructionSteps.removeAll { $0.id == restID }
    try save(mine, opened: opened, in: database)

    #expect(Set(try ingredients(database)) == ["3 eggs", "Their butter", "My capers"])
    expectNoDifference(try steps(database), ["Mix.", "Cover.\n\nChill.", "Fry."])
  }

  @Test
  func aStepInsertedAfterOneRemovedElsewhereStays() throws {
    let database = try makeDatabase(.init(ingredientOps: [], methodStepReplacements: []))
    let (opened, start) = try open(database)
    var theirs = start
    theirs.instructionSteps.removeAll { $0.id == restID }
    try save(theirs, opened: opened, in: database)
    var mine = start
    insertStep("Skim.", at: 2, in: &mine)
    try save(mine, opened: opened, in: database)
    expectNoDifference(try steps(database), ["Mix.", "Skim.", "Fry."])
  }

  @Test
  func aStepYouRewroteStaysWhenItIsRemovedElsewhere() throws {
    let database = try makeDatabase(.init(ingredientOps: [], methodStepReplacements: []))
    let (opened, start) = try open(database)
    var theirs = start
    theirs.instructionSteps.removeAll { $0.id == restID }
    try save(theirs, opened: opened, in: database)
    var mine = start
    let index = try #require(mine.instructionSteps.firstIndex { $0.id == restID })
    mine.instructionSteps[index].text = "Rest an hour."
    try save(mine, opened: opened, in: database)
    expectNoDifference(try steps(database), ["Mix.", "Rest an hour.", "Fry."])
  }

  @Test
  func anIngredientAddedElsewhereToANewSectionStaysThere() throws {
    let database = try makeDatabase(.init(ingredientOps: [], methodStepReplacements: []))
    var (opened, detail) = try open(database)
    let glazeID = SampleUUIDSequence.uuid(32_050)
    try database.write { db in
      try IngredientSection.insert { IngredientSection(id: glazeID, recipeID: recipeID, name: "Glaze", sortOrder: 2) }.execute(db)
      let deltas = try RecipeVariationPayload(
        ingredientOps: [.add(line: "Honey", sectionName: "Glaze")], methodStepReplacements: []
      ).encodedData()
      try RecipeVariation.find(variationID).update { $0.deltas = #bind(deltas) }.execute(db)
    }
    detail.ingredientLines[0].originalText = "2 eggs"
    try save(detail, opened: opened, in: database)
    opened = try open(database).0
    let resolved = try opened.recipeDetail.resolved(applying: opened.variation).detail
    expectNoDifference(resolved.ingredientLines.map(\.originalText), ["2 eggs", "1 cup milk", "Honey"])
    expectNoDifference(resolved.ingredientLines.last?.sectionID, glazeID)
  }

  @Test(arguments: ["Glaze", nil] as [String?])
  func anAddedIngredientStaysInItsSectionWhenThatIsRenamed(_ newName: String?) throws {
    let database = try makeDatabase(.init(ingredientOps: [.add(line: "1 lime", sectionName: "sauce")], methodStepReplacements: []))
    _ = try database.write { db in try RecipeRepository.backfillVariationAnchors(in: db) }
    try renameSauce(newName, in: database)
    expectNoDifference(try section(of: "1 lime", in: database), sauceID)
    let second = try database.write { db in try RecipeRepository.backfillVariationAnchors(in: db) }
    expectNoDifference(second.updatedVariationIDs, [variationID])
    let third = try database.write { db in try RecipeRepository.backfillVariationAnchors(in: db) }
    expectNoDifference(third.updatedVariationIDs, [])
  }

  @Test
  func backfillLeavesAnAddedIngredientWithNoMatchingSectionAlone() throws {
    let database = try makeDatabase(.init(ingredientOps: [.add(line: "1 lime", sectionName: "Gone"), .add(line: "salt", sectionName: nil)], methodStepReplacements: []))
    let report = try database.write { db in try RecipeRepository.backfillVariationAnchors(in: db) }
    expectNoDifference(report.updatedVariationIDs, [])
  }

  @Test
  func aSectionRenamedElsewhereKeepsItsAddedIngredientsOnSave() throws {
    let database = try makeDatabase(.init(ingredientOps: [.add(line: "1 lime", sectionName: "Sauce")], methodStepReplacements: []))
    _ = try database.write { db in try RecipeRepository.backfillVariationAnchors(in: db) }
    var (opened, detail) = try open(database)
    try renameSauce("Glaze", in: database)
    addIngredient("My capers", to: &detail)
    try save(detail, opened: opened, in: database)
    expectNoDifference(try section(of: "1 lime", in: database), sauceID)
    expectNoDifference(try section(of: "My capers", in: database), sauceID)
    opened = try open(database).0
    let payload = try RecipeVariationPayload.decode(opened.variation.deltas, variationID: variationID)
    expectNoDifference(payload.ingredientOps, [
      .add(line: "1 lime", sectionName: "Glaze", sectionID: sauceID),
      .add(line: "My capers", sectionName: "Glaze", sectionID: sauceID),
    ])
  }

  @Test
  func anIngredientAddedElsewhereToANewSectionWithAnOldNameStaysThere() throws {
    let database = try makeDatabase(.init(ingredientOps: [], methodStepReplacements: []))
    var (opened, detail) = try open(database)
    let newSauceID = SampleUUIDSequence.uuid(32_051)
    try renameSauce("Glaze", in: database)
    try database.write { db in
      try IngredientSection.insert { IngredientSection(id: newSauceID, recipeID: recipeID, name: "Sauce", sortOrder: 2) }.execute(db)
      let deltas = try RecipeVariationPayload(
        ingredientOps: [.add(line: "Honey", sectionName: "Sauce", sectionID: newSauceID)], methodStepReplacements: []
      ).encodedData()
      try RecipeVariation.find(variationID).update { $0.deltas = #bind(deltas) }.execute(db)
    }
    detail.ingredientLines[0].originalText = "2 eggs"
    try save(detail, opened: opened, in: database)
    expectNoDifference(try section(of: "Honey", in: database), newSauceID)
  }

  @Test(arguments: [nil, "Nowhere"] as [String?])
  func aKeptChatProposalStaysInTheSectionItWasShownIn(_ name: String?) throws {
    let database = try makeDatabase(.init(ingredientOps: [], methodStepReplacements: []))
    let kept = try database.write { db in
      let kept = try RecipeRepository.keepAdjustmentProposalAsVariation(
        RecipeAdjustmentProposal(ingredientOps: [.add(line: "1 lime", sectionName: name)]),
        recipeID: recipeID, name: "Lime", deliberationBody: nil, in: db, now: now, uuid: UUID.init
      )
      try IngredientSection.find(sauceID).update { $0.sortOrder = -1 }.execute(db)
      return kept
    }
    let detail = try open(database).0.recipeDetail.resolved(applying: kept).detail
    expectNoDifference(detail.ingredientLines.first { $0.originalText == "1 lime" }?.sectionID, batterID)
  }

  @Test
  func anIngredientAddedToTheSecondUnnamedSectionStaysThere() throws {
    let database = try makeDatabase(.init(ingredientOps: [], methodStepReplacements: []))
    try renameSauce(nil, in: database)
    try database.write { db in
      try IngredientSection.find(batterID).update { $0.name = #bind(nil as String?) }.execute(db)
    }
    var (opened, detail) = try open(database)
    addIngredient("My capers", to: &detail)
    try save(detail, opened: opened, in: database)
    expectNoDifference(try section(of: "My capers", in: database), sauceID)
    (opened, detail) = try open(database)
    detail.ingredientLines.removeAll { $0.originalText == "My capers" }
    try save(detail, opened: opened, in: database)
    expectNoDifference(try ingredients(database), ["1 egg", "1 cup milk"])
  }

  @Test
  func anAddedIngredientWhoseSectionIsDeletedMovesToTheFirstSection() throws {
    let database = try makeDatabase(.init(ingredientOps: [.add(line: "1 lime", sectionName: "Sauce")], methodStepReplacements: []))
    _ = try database.write { db in try RecipeRepository.backfillVariationAnchors(in: db) }
    try database.write { db in try IngredientSection.find(sauceID).delete().execute(db) }
    expectNoDifference(try section(of: "1 lime", in: database), batterID)
  }

  /// `RecipeIngredientDelta` as builds before the section ID decode it.
  private enum OldDelta: Codable, Equatable { case add(line: String, sectionName: String?) }

  @Test
  func anAddedIngredientReadsTheSameInOlderBuilds() throws {
    let new = RecipeIngredientDelta.add(line: "1 lime", sectionName: "Sauce", sectionID: sauceID)
    let old = try JSONDecoder().decode(OldDelta.self, from: JSONEncoder().encode(new))
    expectNoDifference(old, .add(line: "1 lime", sectionName: "Sauce"))
    let back = try JSONDecoder().decode(RecipeIngredientDelta.self, from: JSONEncoder().encode(old))
    expectNoDifference(back, .add(line: "1 lime", sectionName: "Sauce"))
  }

  @Test
  func spacesAloneDoNotCountAsANewNameOrNote() throws {
    let database = try makeDatabase(.init(ingredientOps: [], methodStepReplacements: []))
    let (opened, detail) = try open(database)
    try database.write { db in
      try RecipeVariation.find(variationID).update {
        $0.name = "Theirs"
        $0.note = #bind("Their note")
      }.execute(db)
      _ = try RecipeRepository.saveEditedVariation(
        opened: opened, resolvedDetail: detail, name: "Weeknight ", note: " ", in: db, now: now
      )
    }
    let saved = try open(database).0.variation
    expectNoDifference(saved.name, "Theirs")
    expectNoDifference(saved.note, "Their note")
  }

  private func section(of text: String, in database: any DatabaseWriter) throws -> UUID? {
    try open(database).1.ingredientLines.first { $0.originalText == text }?.sectionID
  }

  private func renameSauce(_ name: String?, in database: any DatabaseWriter) throws {
    try database.write { db in
      try IngredientSection.find(sauceID).update { $0.name = #bind(name) }.execute(db)
    }
  }

  private func makeDatabase(_ payload: RecipeVariationPayload) throws -> any DatabaseWriter {
    let database = try syncTestDatabase()
    let deltas = try payload.encodedData()
    try database.write { db in
      try Recipe.insert { Recipe(id: recipeID, title: "Pancakes", dateCreated: now, dateModified: now) }.execute(db)
      try IngredientSection.insert { IngredientSection(id: batterID, recipeID: recipeID, name: "Batter", sortOrder: 0) }.execute(db)
      try IngredientSection.insert { IngredientSection(id: sauceID, recipeID: recipeID, name: "Sauce", sortOrder: 1) }.execute(db)
      for (order, line) in [(eggID, "1 egg"), (milkID, "1 cup milk")].enumerated() {
        try IngredientLine.insert {
          IngredientLine(id: line.0, recipeID: recipeID, sectionID: batterID, originalText: line.1, sortOrder: order)
        }.execute(db)
      }
      try InstructionSection.insert { InstructionSection(id: methodID, recipeID: recipeID, sortOrder: 0) }.execute(db)
      for (order, step) in [(mixID, "Mix."), (restID, "Rest."), (fryID, "Fry.")].enumerated() {
        try InstructionStep.insert {
          InstructionStep(id: step.0, recipeID: recipeID, sectionID: methodID, text: step.1, sortOrder: order)
        }.execute(db)
      }
      try RecipeVariation.insert {
        RecipeVariation(id: variationID, recipeID: recipeID, name: "Weeknight", sortIndex: 0, deltas: deltas,
          dateCreated: now, dateModified: now)
      }.execute(db)
    }
    return database
  }

  private func open(_ database: any DatabaseWriter) throws -> (OpenedRecipeVariation, RecipeDetailData) {
    try database.read { db in
      let detail = try #require(try RecipeRepository.fetchDetail(recipeID: recipeID, in: db))
      let variation = try #require(detail.variations.first)
      let resolution = try detail.resolved(applying: variation)
      #expect(resolution.unresolvedAnchors.isEmpty)
      return (OpenedRecipeVariation(variation: variation, recipeDetail: detail), resolution.detail)
    }
  }

  private func save(_ detail: RecipeDetailData, opened: OpenedRecipeVariation, in database: any DatabaseWriter) throws {
    let derivation = try database.write { db in
      try RecipeRepository.saveEditedVariation(
        opened: opened, resolvedDetail: detail, in: db, now: now.addingTimeInterval(60)
      )
    }
    #expect(derivation.isRepresentable)
  }

  private func ingredients(_ database: any DatabaseWriter) throws -> [String] {
    try open(database).1.ingredientLines.map(\.originalText)
  }

  private func steps(_ database: any DatabaseWriter) throws -> [String] {
    try open(database).1.instructionGroups.flatMap(\.steps).map(\.text)
  }

  private func addIngredient(_ text: String, to detail: inout RecipeDetailData) {
    detail.ingredientLines.append(
      IngredientLine(id: UUID(), recipeID: recipeID, sectionID: sauceID, originalText: text, sortOrder: 9)
    )
  }

  private func insertStep(_ text: String, at index: Int, in detail: inout RecipeDetailData) {
    var steps = detail.instructionGroups.flatMap(\.steps)
    steps.insert(InstructionStep(id: UUID(), recipeID: recipeID, sectionID: methodID, text: text, sortOrder: 0), at: index)
    for index in steps.indices { steps[index].sortOrder = index }
    detail.instructionSteps = steps
  }
}
