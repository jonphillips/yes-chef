import Foundation
import Testing
import YesChefCore

extension RecipeCoreTests {
  @Suite
  struct GroceryTripPlanningTests {
    private let now = Date(timeIntervalSinceReferenceDate: 900_900_000)

    @Test
    func neededByUsesFirstDatedPrepOrDishDayAndEarliestDuplicateRecipe() {
      let menu = makeMenu(dayCount: 8)
      let pieRecipe = SampleUUIDSequence.uuid(90_901)
      let sauceRecipe = SampleUUIDSequence.uuid(90_902)
      let fallbackRecipe = SampleUUIDSequence.uuid(90_903)
      let pieOne = makeDish(id: 90_911, recipeID: pieRecipe, day: 4)
      let pieTwo = makeDish(id: 90_912, recipeID: pieRecipe, day: 6)
      let sauce = makeDish(id: 90_913, recipeID: sauceRecipe, day: 5)
      let fallback = makeDish(id: 90_914, recipeID: fallbackRecipe, day: 2)
      let steps = [
        makeStep(id: 90_921, dish: pieOne.id, workDay: 3),
        makeStep(id: 90_922, dish: pieOne.id, workDay: 1),
        makeStep(id: 90_923, dish: pieTwo.id, workDay: 4),
        makeStep(id: 90_924, dish: sauce.id, workDay: nil),
      ]

      #expect(GroceryTripPlanning.neededByDayOffsets(
        menu: menu,
        dishes: [pieOne, pieTwo, sauce, fallback],
        prepSteps: steps
      ) == [pieRecipe: 1, sauceRecipe: 5, fallbackRecipe: 2])
      #expect(GroceryTripPlanning.neededByDayOffsets(
        menu: makeMenu(dayCount: 1),
        dishes: [pieOne],
        prepSteps: steps
      ).isEmpty)
    }

    @Test
    func defaultFreshDayIsBeforeLastRecipeDishAndNeverBeforeFirst() {
      let menu = makeMenu(dayCount: 8)
      #expect(GroceryTripPlanning.defaultFreshDayOffset(
        menu: menu,
        dishes: [makeDish(id: 90_931, recipeID: SampleUUIDSequence.uuid(90_930), day: 4)]
      ) == 3)
      #expect(GroceryTripPlanning.defaultFreshDayOffset(
        menu: menu,
        dishes: [makeDish(id: 90_932, recipeID: SampleUUIDSequence.uuid(90_933), day: 0)]
      ) == 0)
      #expect(GroceryTripPlanning.defaultFreshDayOffset(menu: makeMenu(dayCount: 1), dishes: []) == nil)
    }

    @Test
    func tripsArePerLineAndEarlyNeedBeatsRememberedSwitch() {
      let pieLine = GroceryTripLine(id: .recipe(SampleUUIDSequence.uuid(90_943)), canonicalName: "cream", neededByDayOffset: 2)
      let laterCream = GroceryTripLine(id: .recipe(SampleUUIDSequence.uuid(90_944)), canonicalName: "cream", neededByDayOffset: 4)
      let onion = GroceryTripLine(id: .recipe(SampleUUIDSequence.uuid(90_945)), canonicalName: "onion", neededByDayOffset: 4)
      let placements = GroceryTripPlanning.placements(
        for: [pieLine, laterCream, onion],
        freshDayOffset: 3,
        tripsByCanonicalName: ["cream": .fresh, "onion": .advance]
      )

      #expect(placements[pieLine.id] == GroceryTripLinePlacement(trip: .advance, neededByDayOffset: 2))
      #expect(placements[laterCream.id] == GroceryTripLinePlacement(trip: .fresh, neededByDayOffset: nil))
      #expect(placements[onion.id] == GroceryTripLinePlacement(trip: .advance, neededByDayOffset: nil))
    }

    @Test
    func linesFromDifferentTablesCanShareAnID() {
      let id = SampleUUIDSequence.uuid(90_946)
      let recipe = GroceryTripLine(id: .recipe(id), canonicalName: "cream", neededByDayOffset: 1)
      let note = GroceryTripLine(id: .menuNote(id), canonicalName: "onion", neededByDayOffset: 4)
      let placements = GroceryTripPlanning.placements(for: [recipe, note], freshDayOffset: 3, tripsByCanonicalName: [:])
      #expect(placements[recipe.id]?.trip == .advance)
      #expect(placements[note.id]?.trip == .fresh)
    }

    private func makeMenu(dayCount: Int) -> Menu {
      Menu(id: SampleUUIDSequence.uuid(90_950 + dayCount), title: "Thanksgiving", dayCount: dayCount,
        dateCreated: now, dateModified: now)
    }

    private func makeDish(id: Int, recipeID: Recipe.ID, day: Int) -> MenuItem {
      let menu = makeMenu(dayCount: 8)
      return MenuItem(id: SampleUUIDSequence.uuid(id), menuID: menu.id, kind: .recipe, recipeID: recipeID,
        title: "Dish", dayOffset: day, mealSlot: .dinner, sortOrder: id, dateCreated: now, dateModified: now)
    }

    private func makeStep(id: Int, dish: MenuItem.ID, workDay: Int?) -> PrepPlanStepRecord {
      PrepPlanStepRecord(id: SampleUUIDSequence.uuid(id), menuID: SampleUUIDSequence.uuid(90_960), sortOrder: id,
        session: "Prep", task: "Prepare", sourceDish: dish, workDayOffset: workDay)
    }
  }
}
