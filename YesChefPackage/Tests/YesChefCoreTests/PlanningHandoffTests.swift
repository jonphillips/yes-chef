import Dependencies
import Foundation
import Testing
import YesChefCore

private func planningDay(_ offset: Int = 0) -> Date {
  PlanningHandoffParser.date(offset: offset, from: Date(timeIntervalSinceReferenceDate: 819_000_000))
}

private func planningItem(_ title: String, day: Date, kind: MealPlanItemKind = .note) -> MealPlanItem {
  MealPlanItem(id: UUID(), kind: kind, title: title, scheduledDate: day, mealSlot: .dinner,
    sortOrder: 0, dateCreated: day, dateModified: day)
}

extension AIHandoffTests {
  @Test func calendarPlanningStagesStandaloneNewRecipeOnTheSameHandoff() throws {
    @Dependency(\.defaultDatabase) var database
    let calendar = Calendar.current
    let from = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 22)))
    let to = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 27)))
    let handoffID = UUID()
    let json = #"{"@context":"https://schema.org","@type":"Recipe","name":"Cabbage","recipeIngredient":["1 cabbage"],"recipeInstructions":[{"@type":"HowToStep","text":"Char it."}]}"#
    try database.write { db in
      try AIHandoffRepository.create(AIHandoff(id: handoffID, sourceType: .calendarRange, sourceID: handoffID,
        taskType: .planning, rangeStart: from, rangeEnd: to, createdAt: from, exportedPrompt: ""), in: db)
      let dishes = try AIHandoffIntentImport.stageReview(handoffID: handoffID, result: """
        YC-DISHES:
        Note: Soup
        Day 1 - Dinner
        YC-PREP:
        Day 2 · Morning:
        - Chop vegetables
        """, in: db, now: from)
      guard case let .planningItems(id, items) = dishes else {
        Issue.record("Expected the planning review")
        return
      }
      #expect(id == handoffID)
      #expect(items.contains { if case .planningDishes = $0 { true } else { false } })
      #expect(items.contains { if case .calendarPrep = $0 { true } else { false } })
      let recipe = try AIHandoffIntentImport.stageReview(handoffID: handoffID,
        result: "YC-NEW-RECIPE:\n\(json)", in: db, now: from)
      guard case let .recipeNew(id, text) = recipe else {
        Issue.record("Expected the standalone new-recipe review")
        return
      }
      #expect(id == handoffID)
      #expect(text == json)
    }
  }

  @Test func calendarPromptIncludesShoppingMenuAndExistingPrep() {
    let day = planningDay()
    let loose = planningItem("Soup", day: day, kind: .recipe)
    let menu = Menu(id: UUID(), title: "Holiday", dayCount: 2, dateCreated: day, dateModified: day)
    let placement = MenuPlacement(id: UUID(), menuID: menu.id, startDate: day, dateCreated: day, dateModified: day)
    let item = MenuItem(id: UUID(), menuID: menu.id, kind: .note, title: "Turkey", dayOffset: 1,
      mealSlot: .dinner, sortOrder: 0, dateCreated: day, dateModified: day)
    let placed = planningItem("Turkey", day: planningDay(1))
    let rows = [
      MealPlanItemRowData(item: loose),
      MealPlanItemRowData(item: placed, menu: menu, menuPlacement: placement, menuItem: item),
    ]
    let context = CalendarRangeHandoffContext(from: day, to: planningDay(2), rows: rows,
      steps: [CalendarPrepStepRecord(id: UUID(), workDate: day, sortOrder: 0, session: "Evening",
        task: "Chop onions", sourceDish: loose.id)],
      menuSteps: [PrepPlanStepRecord(id: UUID(), menuID: menu.id, sortOrder: 0, session: "Morning",
        task: "Brine turkey", sourceDish: item.id, workDayOffset: 0)],
      groceryCoverage: GroceryCoverageIndex(sources: [GroceryItemSource(id: UUID(), groceryItemID: UUID(),
        origin: .calendarItem, mealPlanItemID: loose.id, dateCreated: day)]), guests: [])
    let prompt = context.prompt()
    for text in ["Day 1 =", "Day 2 =", "Day 3 =", "Soup", "On a grocery list", "Has prep steps",
      "From the menu Holiday", "Brine turkey", "Chop onions", "YC-DISHES:", "YC-PREP:", "YC-LEARNINGS:"] {
      #expect(prompt.contains(text))
    }
    #expect(!CalendarRangeHandoffContext(from: day, to: day, rows: [], steps: [], menuSteps: [],
      groceryCoverage: .init(sources: []), guests: []).prompt().contains("YC-LEARNINGS:"))
  }

  @Test func calendarReturnSplitsAndAnchorsLearningsAndAllowsRepeat() throws {
    @Dependency(\.defaultDatabase) var database
    let day = planningDay()
    let menu = Menu(id: UUID(), title: "Holiday", dayCount: 3, dateCreated: day, dateModified: day)
    let placement = MenuPlacement(id: UUID(), menuID: menu.id, startDate: day, dateCreated: day, dateModified: day)
    let item = MenuItem(id: UUID(), menuID: menu.id, kind: .note, title: "Turkey", dayOffset: 1,
      mealSlot: .dinner, sortOrder: 0, dateCreated: day, dateModified: day)
    let loose = planningItem("Soup", day: day)
    let archived = Recipe(id: UUID(), title: "Old stew", archived: true, dateCreated: day, dateModified: day)
    let handoffID = UUID()
    let handoff = AIHandoff(id: handoffID, sourceType: .calendarRange, sourceID: handoffID,
      taskType: .planning, rangeStart: day, rangeEnd: planningDay(2), createdAt: day, exportedPrompt: "")
    try database.write { db in
      try Menu.insert { menu }.execute(db)
      try MenuPlacement.insert { placement }.execute(db)
      try MenuItem.insert { item }.execute(db)
      try Recipe.insert { archived }.execute(db)
      try MealPlanItem.insert { loose }.execute(db)
      try AIHandoffRepository.create(handoff, in: db)
      let body = """
        YC-DISHES:
        Recipe: Old stew
        Day 1 - Dinner

        Note: Late dinner
        Day 4 - Dinner

        YC-PREP:
        Day 0 · Evening:
        - Chill soup → Soup
        Day 2 · Morning:
        - Salt bird → Turkey

        YC-LEARNINGS:
        - Less salt
        """
      let token = "YC-HANDOFF: \(handoffID.uuidString)\n"
      let review = try AIHandoffIntentImport.stageReview(handoffID: nil, result: token + body, in: db, now: day)
      guard case let .planningItems(_, items) = review, items.count == 3,
        case let .planningDishes(dishes) = items[0], case let .calendarPrep(prep) = items[1],
        case let .planningLearnings(learnings) = items[2]
      else { Issue.record("Expected dishes, prep and learnings"); return }
      #expect(dishes.dishes.first?.recipeID == nil)
      #expect(dishes.dishes.first?.warning != nil)
      #expect(dishes.unparsed.count == 1)
      #expect(prep.steps.first?.workDate == planningDay(-1))
      #expect(prep.steps.first?.sourceDish == loose.id)
      #expect(prep.steps.last?.sourceDish == nil)
      #expect(prep.warnings.contains { $0.contains("Holiday") })
      #expect(learnings.sourceType == .mealPlan)
      #expect(learnings.sourceID == loose.id)
      _ = try AIHandoffIntentImport.stageReview(handoffID: nil, result: token + body, in: db, now: day)
      #expect(try AIHandoffRepository.handoff(id: handoffID, in: db)?.importedAt == day)
      try MealCalendarRepository.deleteItem(itemID: loose.id, in: db)
      let menuOnly = try AIHandoffIntentImport.stageOnboardReview(handoff: handoff,
        result: "YC-LEARNINGS:\n- Less salt", in: db)
      guard case let .planningItems(_, only) = menuOnly.review, case let .planningLearnings(anchor) = only.first else {
        Issue.record("Expected menu-anchored learnings"); return
      }
      #expect(anchor.sourceType == .menu)
      #expect(anchor.sourceID == menu.id)
      try MenuPlacement.find(placement.id).delete().execute(db)
      let unfiled = try AIHandoffIntentImport.stageOnboardReview(handoff: handoff,
        result: "Unlabeled text\nYC-LEARNINGS:\n- Less salt", in: db)
      guard case let .planningItems(_, pending) = unfiled.review else { Issue.record("Expected unfiled text"); return }
      #expect(pending.count == 2)
      #expect(pending.allSatisfy { if case .planningUnfiled = $0 { true } else { false } })
      let invalid = try AIHandoffIntentImport.stageOnboardReview(handoff: handoff,
        result: "YC-DISHES:\nNote: Late dinner\nDay 4 - Dinner", in: db)
      guard case let .planningItems(_, invalidItems) = invalid.review, case .planningUnfiled = invalidItems.first else {
        Issue.record("Out-of-range dishes should remain visible"); return
      }
      #expect(throws: AIHandoffIntentImportError.newRecipeMustStandAlone) {
        try AIHandoffIntentImport.stageOnboardReview(handoff: handoff,
          result: "YC-NEW-RECIPE:\n{}\nYC-DISHES:\nNote: Soup\nDay 1 - Dinner", in: db)
      }
      #expect(try Learning.fetchAll(db).allSatisfy { $0.sourceType != .calendarRange })
    }
  }

  @Test func calendarPrepUsesSameValidationAtReviewAndCommit() throws {
    @Dependency(\.defaultDatabase) var database
    let day = planningDay()
    let item = planningItem("Soup", day: day)
    let row = MealPlanItemRowData(item: item)
    let handoff = AIHandoff(id: UUID(), sourceType: .calendarRange, sourceID: UUID(), taskType: .planning,
      rangeStart: day, rangeEnd: day, createdAt: day, exportedPrompt: "")
    let text = "Day 0 · Evening:\n- Chill → Soup\nDay 1 · Morning:\n- Heat → Soup"
    try database.write { db in
      try MealPlanItem.insert { item }.execute(db)
      let staged = try AIHandoffIntentImport.stageOnboardReview(handoff: handoff, result: "YC-PREP:\n" + text, in: db)
      guard case let .planningItems(_, items) = staged.review, case let .calendarPrep(prep) = items.first else {
        Issue.record("Expected calendar prep"); return
      }
      let parsed = CalendarPrepReviewText.parse(text, from: day, to: day, rows: [row], originals: prep.steps)
      #expect(parsed.steps == prep.steps)
      #expect(parsed.unparsed == prep.unparsed)
      let invalid = CalendarPrepReviewText.parse("Day 2 · Morning:\n- Heat → Soup", from: day, to: day, rows: [row])
      #expect(invalid.steps.isEmpty)
      #expect(!invalid.unparsed.isEmpty)
      #expect(!invalid.warnings.isEmpty)
    }
  }

  @Test func menuPlanningReturnsRespectScopeAndSharePrepEvidence() throws {
    @Dependency(\.defaultDatabase) var database
    let day = planningDay()
    let menu = Menu(id: UUID(), title: "Holiday", dayCount: 3, dateCreated: day, dateModified: day)
    let recipe = Recipe(id: UUID(), title: "Soup", dateCreated: day, dateModified: day)
    let dishID = UUID()
    let old = PrepPlanStepRecord(id: UUID(), menuID: menu.id, sortOrder: 0, session: "Morning",
      task: "Chop", serves: "Soup", sourceDish: dishID, workDayOffset: 1)
    try database.write { db in
      try Menu.insert { menu }.execute(db)
      try Recipe.insert { recipe }.execute(db)
      try PrepPlanStepRecord.insert { old }.execute(db)
      try PrepPlanStepRecord.insert {
        PrepPlanStepRecord(id: UUID(), menuID: menu.id, sortOrder: 1, session: "Evening",
          task: "Make stock", workDayOffset: 1)
      }.execute(db)
      let body = """
        YC-DISHES:
        Recipe: Soup
        Day 1 - Dinner

        YC-PREP:
        Day 2 · Morning:
        - Chop → Soup
        Day 4 · Evening:
        - Bake
        """
      for offset in [nil, 1] as [Int?] {
        let handoff = AIHandoff(id: UUID(), sourceType: .menu, sourceID: menu.id, taskType: .planning,
          dayOffset: offset, createdAt: day, exportedPrompt: "")
        let result = try AIHandoffIntentImport.stageOnboardReview(handoff: handoff, result: body, in: db)
        guard case let .planningItems(_, items) = result.review, items.count == 2,
          case let .menuComplement(dishes) = items[0], case let .menuPrepPlan(prep) = items[1]
        else { Issue.record("Expected menu dishes and prep"); continue }
        #expect(dishes.plan.items.first?.kind == .recipe)
        #expect(dishes.plan.items.first?.title == recipe.title)
        #expect(dishes.plan.items.first?.dayOffset == (offset ?? 0))
        #expect(prep.advisoryNotes.contains { $0.contains("dropped its recipe link") })
        #expect(prep.advisoryNotes.contains { $0.contains("missing from returned plan: Evening: Make stock") })
        #expect(prep.advisoryNotes.contains { $0.contains("outside this menu") })
      }
      let evidence = AIHandoffReturn.menuPrepEvidence(proposed: .init(),
        current: .init(steps: [PrepPlanStep(old)]), intent: .refine, outOfRangeDayCount: 0)
      #expect(evidence.contains { $0.contains("missing from returned plan") })
      #expect(AIHandoffReturn.menuPrepEvidence(proposed: .init(), current: .init(steps: [PrepPlanStep(old)]),
        intent: .regenerate, outOfRangeDayCount: 0).isEmpty)
    }
  }
}

extension AIHandoffTests {
  @Test func resolvedComplementLinksALiveRecipeOrFallsBackToANote() throws {
    @Dependency(\.defaultDatabase) var database
    let day = planningDay()
    let menu = Menu(id: UUID(), title: "Holiday", dayCount: 2, dateCreated: day, dateModified: day)
    let live = Recipe(id: UUID(), title: "Soup", dateCreated: day, dateModified: day)
    let archived = Recipe(id: UUID(), title: "Old stew", archived: true, dateCreated: day, dateModified: day)
    try database.write { db in
      try Menu.insert { menu }.execute(db)
      try Recipe.insert { live }.execute(db)
      try Recipe.insert { archived }.execute(db)
      let linked = try MenuRepository.addResolvedComplementItem(
        .init(kind: .recipe, title: "soup", dayOffset: 1, mealSlot: .dinner), to: menu.id, in: db, now: day, uuid: { UUID() })
      let fallback = try MenuRepository.addResolvedComplementItem(
        .init(kind: .recipe, title: "Old stew", dayOffset: 0, mealSlot: .lunch), to: menu.id, in: db, now: day, uuid: { UUID() })
      let soup = try #require(try MenuItem.find(linked).fetchOne(db))
      #expect(soup.kind == .recipe)
      #expect(soup.recipeID == live.id)
      #expect(soup.dayOffset == 1)
      let stew = try #require(try MenuItem.find(fallback).fetchOne(db))
      #expect(stew.kind == .note)
      #expect(stew.recipeID == nil)
      #expect(stew.title == "Old stew")
    }
  }
}

extension AIHandoffTests {
  @Test func planningShoppingLinesStaySeparateFromNotesAndRecipeWarnings() throws {
    @Dependency(\.defaultDatabase) var database
    let now = planningDay()
    let recipe = Recipe(id: UUID(), title: "Beans", dateCreated: now, dateModified: now)
    let text = """
      Note: Roast broccolini
      Day 1 - Dinner
      Finish at the table.
      Shop: 1 bunch broccolini
      Shop: 1/4 cup sliced almonds

      Recipe: Beans
      Day 1 - Lunch
      Shop: 2 onions

      Recipe: Missing dish
      Day 1 - Snack
      Shop: 1 lemon
      """
    let (dishes, unparsed) = PlanningHandoffParser.dishes(text, dayCount: 1, recipes: [recipe])
    #expect(unparsed.isEmpty)
    #expect(dishes.count == 3)
    let note = try #require(dishes.first)
    #expect(note.notes == "Finish at the table.")
    #expect(note.ingredients == ["1 bunch broccolini", "1/4 cup sliced almonds"])
    #expect(PlanningHandoffParser.dishes(note.editableText, dayCount: 1, recipes: [recipe]).0 == [note])
    for dish in dishes.dropFirst() {
      #expect(dish.ingredients.isEmpty)
      #expect(dish.warning?.contains("Shopping lines") == true)
      #expect(dish.editableText.contains("Shop:"))
    }
    #expect(dishes[1].recipeID == recipe.id)
    #expect(dishes[2].recipeID == nil)
    #expect(dishes[2].requestedRecipe)
    #expect(CalendarRangeHandoffContext.deliverables(hasDishes: true).contains("Shop:"))

    try database.write { db in
      let menu = try MenuRepository.addMenu(title: "Week", notes: nil, dayCount: 1, in: db, now: now, uuid: { UUID() })
      let suggestion = MenuComplementSuggestion(title: note.title, body: note.notes, ingredients: note.ingredients,
        dayOffset: note.dayOffset, mealSlot: note.mealSlot)
      #expect(suggestion.applyingEditableReviewText(suggestion.rendered()) == suggestion)
      let recipeSuggestion = MenuComplementSuggestion(kind: .recipe, title: "Beans", dayOffset: 0, mealSlot: .lunch)
      let edited = recipeSuggestion.applyingEditableReviewText(recipeSuggestion.rendered() + "\nShop: 2 onions")
      #expect(edited.ingredients.isEmpty)
      #expect(edited.body == "Shop: 2 onions")
      let id = try MenuRepository.addResolvedComplementItem(suggestion, to: menu, in: db, now: now, uuid: { UUID() })
      let lines = try NoteIngredientRepository.lines(for: .menu(id), in: db)
      #expect(lines.map(\.originalText) == note.ingredients)
      #expect(lines.first?.quantity == 1)
      #expect(lines.last?.unit == "cup")
      #expect(try MenuItem.find(id).fetchOne(db)?.notes == note.notes)
    }
  }

  @Test func planningContextIncludesNoteIngredients() {
    let day = planningDay()
    let row = MealPlanItemRowData(item: planningItem("Broccolini", day: day),
      noteIngredientLines: ["1 bunch broccolini", "1/4 cup sliced almonds"])
    let context = MealPlanHandoffContext(title: "Tonight", rows: [row], recipeMethodLinesByID: [:])
    #expect(context.serialized().contains("1/4 cup sliced almonds"))
    let menuItem = MenuItem(id: UUID(), menuID: UUID(), kind: .note, title: "Broccolini", dayOffset: 0,
      mealSlot: .dinner, sortOrder: 0, dateCreated: day, dateModified: day)
    let menuContext = MenuChatItemContext(row: .init(item: menuItem, noteIngredientLines: ["1/4 cup sliced almonds"]))
    #expect(menuContext.keyIngredients == ["1/4 cup sliced almonds"])
  }
}
