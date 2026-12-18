import Foundation
import YesChefCore

extension HandoffReviewCoordinator {
  func planningDishReviewItems(_ review: AIHandoffPlanningDishesReview) -> [ChatApplyReviewItem] {
    review.dishes.map { dish in
      let text = dish.editableText
      return ChatApplyReviewItem(
        title: dish.title, summary: text, presentation: .sheet, editableTitle: "Dish",
        editableText: text, supportingEvidenceTitle: "Review notes",
        supportingEvidenceRows: review.unparsed + (dish.warning.map { [$0] } ?? []),
        commitTitle: "Add Dish", committingTitle: "Adding Dish…", committedTitle: "Added Dish",
        commit: { [weak self] approved in
          guard let self else { return }
          try self.commitReviewWrite { db in
            let recipes = try Recipe.fetchAll(db)
            let (dishes, unparsed) = PlanningHandoffParser.dishes(approved, dayCount: review.scope.dayCount, recipes: recipes)
            guard let dish = dishes.first, unparsed.isEmpty else { throw HandoffReviewError.emptyDeliverable }
            switch review.scope {
            case let .calendar(from, _):
              let date = PlanningHandoffParser.date(offset: dish.dayOffset, from: from)
              if let recipeID = dish.recipeID {
                _ = try MealCalendarRepository.addRecipeItem(recipeID: recipeID, on: date, mealSlot: dish.mealSlot,
                  notes: dish.notes, in: db, now: self.now, uuid: { self.uuid() })
              } else {
                let id = try MealCalendarRepository.addNoteItem(title: dish.title, notes: dish.notes, on: date,
                  mealSlot: dish.mealSlot, in: db, now: self.now, uuid: { self.uuid() })
                try NoteIngredientRepository.save(dish.ingredients.joined(separator: "\n"), for: .mealPlan(id), in: db, uuid: { self.uuid() })
              }
            case let .menu(menuID, day, _):
              let offset = day ?? dish.dayOffset
              if let recipeID = dish.recipeID {
                _ = try MenuRepository.addRecipeItem(menuID: menuID, recipeID: recipeID, dayOffset: offset,
                  mealSlot: dish.mealSlot, notes: dish.notes, in: db, now: self.now, uuid: { self.uuid() })
              } else {
                let id = try MenuRepository.addNoteItem(menuID: menuID, title: dish.title, notes: dish.notes,
                  dayOffset: offset, mealSlot: dish.mealSlot, in: db, now: self.now, uuid: { self.uuid() })
                try NoteIngredientRepository.save(dish.ingredients.joined(separator: "\n"), for: .menu(id), in: db, uuid: { self.uuid() })
              }
            }
          }
        }
      )
    }
  }

  func calendarPrepReviewItems(_ review: AIHandoffCalendarPrepReview) -> [ChatApplyReviewItem] {
    let text = ([CalendarPrepReviewText.render(review.steps, from: review.from, to: review.to)] + review.unparsed)
      .filter { !$0.isEmpty }.joined(separator: "\n")
    return [ChatApplyReviewItem(
      title: "Review calendar prep", summary: text, presentation: .sheet, editableTitle: "Prep plan",
      editableText: text, supportingEvidenceTitle: "Replacing \(review.replacementCount) steps",
      supportingEvidenceRows: review.unparsed + review.warnings,
      commitTitle: "Save Prep Plan", committingTitle: "Saving Prep Plan…", committedTitle: "Saved Prep Plan",
      commit: { [weak self] approved in
        guard let self else { return }
        try self.commitReviewWrite { db in
          let context = try CalendarRangeHandoffContext.load(from: review.from, to: review.to, in: db)
          let parsed = CalendarPrepReviewText.parse(approved, from: review.from, to: review.to, rows: context.rows,
            originals: review.steps)
          guard !parsed.steps.isEmpty, parsed.unparsed.isEmpty else {
            throw HandoffReviewError.unparsedStrategyText(parsed.unparsed)
          }
          try CalendarPrepRepository.replace(parsed.steps, from: review.from, to: review.to,
            looseItemIDs: Set(context.rows.filter { !$0.isFromMenu }.map(\.item.id)), in: db, uuid: { self.uuid() })
        }
      }
    )]
  }
}
