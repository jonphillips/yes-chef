import Dependencies
import SwiftUI

struct HandoffReviewHostClaimKey: PreferenceKey {
  static let defaultValue = false

  static func reduce(value: inout Bool, nextValue: () -> Bool) {
    value = value || nextValue()
  }
}

private struct WorkbenchHandoffReviewHostModifier: ViewModifier {
  @State private var hasNestedHost = false

  func body(content: Content) -> some View {
    content
      .onPreferenceChange(HandoffReviewHostClaimKey.self) { hasNestedHost = $0 }
      .handoffReviewDestinations(isPresentationEnabled: !hasNestedHost)
  }
}

private struct HandoffReviewDestinationsModifier: ViewModifier {
  @Dependency(\.handoffReviewCoordinator) private var coordinator
  var isPresentationEnabled: Bool

  func body(content: Content) -> some View {
    @Bindable var coordinator = coordinator

    content
      .alert("Imported with a warning", isPresented: Binding(
        get: { coordinator.newRecipeWarning != nil && isPresentationEnabled },
        set: { if !$0 { coordinator.newRecipeWarning = nil } }
      )) {
        Button("OK") { coordinator.newRecipeWarning = nil }
      } message: {
        Text(coordinator.newRecipeWarning ?? "")
      }
      .sheet(
        item: gatedBinding($coordinator.review, enabled: isPresentationEnabled),
        id: \.handoffID,
        onDismiss: { coordinator.reviewSheetDidDismiss() }
      ) { review in
        HandoffReviewSheet(coordinator: coordinator, review: review)
      }
      .sheet(
        item: gatedBinding($coordinator.adjustmentReview, enabled: isPresentationEnabled),
        onDismiss: { coordinator.adjustmentSheetDidDismiss() }
      ) { review in
        RecipeAdjustmentReviewView(
          review: review,
          overwrite: { coordinator.overwriteAdjustmentButtonTapped($0) },
          keepAsVariation: { coordinator.keepAdjustmentAsVariationButtonTapped($0, name: $1) },
          saveVariation: { coordinator.saveScopedVariationButtonTapped($0) }
        )
      }
  }
}

private struct MealCalendarItemEditorDestinationModifier: ViewModifier {
  let mealCalendarModel: MealCalendarModel
  var isPresentationEnabled: Bool

  func body(content: Content) -> some View {
    @Bindable var mealCalendarModel = mealCalendarModel

    content
      .sheet(
        item: gatedBinding($mealCalendarModel.destination.itemEditor, enabled: isPresentationEnabled),
        id: \.self
      ) { context in
        NavigationStack {
          MealPlanItemEditorView(model: mealCalendarModel, context: context)
        }
      }
      .sheet(item: gatedBinding($mealCalendarModel.destination.guestAttendance, enabled: isPresentationEnabled)) { guestModel in
        NavigationStack { GuestSheet(model: guestModel) }
      }
  }
}

private struct GroceryDestinationsModifier: ViewModifier {
  let groceryModel: GroceryLibraryModel
  let mealCalendarModel: MealCalendarModel
  var isPresentationEnabled: Bool

  func body(content: Content) -> some View {
    @Bindable var groceryModel = groceryModel

    content
      .sheet(item: gatedBinding($groceryModel.destination.addList, enabled: isPresentationEnabled), id: \.id) { draft in
        NavigationStack {
          GroceryListEditorView(model: groceryModel, draft: draft)
        }
      }
      .sheet(item: gatedBinding($groceryModel.destination.editList, enabled: isPresentationEnabled), id: \.id) { draft in
        NavigationStack {
          GroceryListEditorView(model: groceryModel, draft: draft)
        }
      }
      .sheet(item: gatedBinding($groceryModel.destination.addCustomItem, enabled: isPresentationEnabled), id: \.id) { draft in
        NavigationStack {
          GroceryItemEditorView(model: groceryModel, draft: draft)
        }
      }
      .sheet(item: gatedBinding($groceryModel.destination.editItem, enabled: isPresentationEnabled), id: \.id) { draft in
        NavigationStack {
          GroceryItemEditorView(model: groceryModel, draft: draft)
        }
      }
      .sheet(isPresented: gatedBinding($groceryModel.destination.addPantryItem, enabled: isPresentationEnabled)) {
        NavigationStack {
          PantryItemEditorView(model: groceryModel)
        }
      }
      .sheet(item: gatedBinding($groceryModel.destination.editPantryItem, enabled: isPresentationEnabled), id: \.self) { itemID in
        NavigationStack {
          PantryItemEditorView(model: groceryModel, itemID: itemID)
        }
      }
      .sheet(item: gatedBinding($groceryModel.destination.selectIngredients, enabled: isPresentationEnabled), id: \.id) { presentation in
        NavigationStack {
          if case .calendarRange = presentation.context.source, let range = groceryModel.calendarRange {
            let current = range.presentation
            GroceryIngredientSelectionView(
              model: groceryModel, context: current.context, choices: current.choices,
              mealRows: current.calendarRows, pantryStaples: groceryModel.pantryStapleNames,
              calendarRows: current.calendarRows, neededBy: current.neededBy, noteNeededBy: current.noteNeededBy,
              coverage: current.coverage, range: range
            )
            .id(current.context)
          } else {
            GroceryIngredientSelectionView(
              model: groceryModel, context: presentation.context, choices: presentation.choices,
              mealRows: mealCalendarModel.itemRows, pantryStaples: groceryModel.pantryStapleNames,
              tripPlanning: presentation.tripPlanning
            )
          }
        }
      }
      .sheet(isPresented: gatedBinding($groceryModel.destination.help, enabled: isPresentationEnabled)) {
        NavigationStack {
          AppHelpSheet(page: .groceries)
        }
      }
      .sheet(isPresented: gatedBinding($groceryModel.destination.nameFixes, enabled: isPresentationEnabled)) {
        NavigationStack {
          IngredientNameFixesSheet(model: groceryModel)
        }
      }
      .sheet(item: gatedBinding($groceryModel.destination.sameAs, enabled: isPresentationEnabled), id: \.self) { itemID in
        NavigationStack {
          SameAsPickerSheet(
            itemID: itemID,
            rows: groceryModel.selectedItemRows,
            fixes: groceryModel.ingredientFixes,
            onSelect: { targetID in
              groceryModel.confirmSameAsButtonTapped(itemID: itemID, targetItemID: targetID)
            },
            onCombine: { targetID in
              groceryModel.combineButtonTapped(itemID: itemID, targetItemID: targetID)
            }
          )
        }
      }
      .confirmationDialog(
        "Clear Purchased?",
        item: gatedBinding($groceryModel.destination.clearPurchased, enabled: isPresentationEnabled),
        titleVisibility: .visible
      ) { listID in
        Button("Clear Purchased", role: .destructive) {
          groceryModel.confirmClearPurchasedButtonTapped(listID: listID)
        }
        Button("Cancel", role: .cancel) {}
      } message: { listID in
        Text("Remove purchased items from \(groceryModel.title(forList: listID))?")
      }
      .confirmationDialog(
        "Clear Grocery List?",
        item: gatedBinding($groceryModel.destination.clearAll, enabled: isPresentationEnabled),
        titleVisibility: .visible
      ) { listID in
        Button("Clear All", role: .destructive) {
          groceryModel.confirmClearAllButtonTapped(listID: listID)
        }
        Button("Cancel", role: .cancel) {}
      } message: { listID in
        Text("Remove every item from \(groceryModel.title(forList: listID))?")
      }
      .confirmationDialog(
        "Delete Grocery List?",
        item: gatedBinding($groceryModel.destination.deleteList, enabled: isPresentationEnabled),
        titleVisibility: .visible
      ) { listID in
        Button("Delete List", role: .destructive) {
          groceryModel.confirmDeleteListButtonTapped(listID: listID)
        }
        Button("Cancel", role: .cancel) {}
      } message: { listID in
        Text("Delete \(groceryModel.title(forList: listID)) and its grocery items?")
      }
  }

}

private struct RecipeDetailDestinationsModifier: ViewModifier {
  let recipeModel: RecipeLibraryModel
  var isPresentationEnabled: Bool

  func body(content: Content) -> some View {
    @Bindable var recipeModel = recipeModel

    content
      .sheet(item: gatedBinding($recipeModel.destination.editRecipe, enabled: isPresentationEnabled), id: \.self) { recipeID in
        NavigationStack {
          RecipeEditorView(recipeID: recipeID)
        }
      }
      .sheet(item: gatedBinding($recipeModel.destination.originalSnapshot, enabled: isPresentationEnabled), id: \.self) { recipeID in
        NavigationStack {
          OriginalSnapshotView(recipe: recipeModel.recipeRows.first { $0.recipe.id == recipeID }?.recipe)
        }
      }
      .confirmationDialog(
        "Archive Recipe?",
        item: gatedBinding($recipeModel.destination.deleteRecipe, enabled: isPresentationEnabled),
        titleVisibility: .visible
      ) { recipeID in
        Button("Archive", role: .destructive) {
          recipeModel.confirmDeleteRecipeButtonTapped(recipeID: recipeID)
        }
        Button("Cancel", role: .cancel) {}
      } message: { recipeID in
        Text(
          "Archive \(recipeModel.title(for: recipeID))? It will be removed from meal plans, hidden from your recipe library, and kept on existing menus."
        )
      }
      .confirmationDialog(
        "Delete Permanently?",
        item: gatedBinding($recipeModel.destination.deleteArchivedRecipe, enabled: isPresentationEnabled),
        titleVisibility: .visible
      ) { recipeID in
        Button("Delete Permanently", role: .destructive) { [recipeID] in
          recipeModel.confirmDeleteArchivedRecipeButtonTapped(recipeID: recipeID)
        }
        Button("Cancel", role: .cancel) {}
      } message: { recipeID in
        Text("Permanently delete \(recipeModel.title(for: recipeID))? This cannot be undone.")
      }
  }
}

extension View {
  func workbenchHandoffReviewHost() -> some View {
    modifier(WorkbenchHandoffReviewHostModifier())
  }

  func handoffReviewDestinations(isPresentationEnabled: Bool = true) -> some View {
    modifier(HandoffReviewDestinationsModifier(isPresentationEnabled: isPresentationEnabled))
  }

  func mealCalendarItemEditorDestination(
    mealCalendarModel: MealCalendarModel,
    isPresentationEnabled: Bool = true
  ) -> some View {
    modifier(
      MealCalendarItemEditorDestinationModifier(
        mealCalendarModel: mealCalendarModel,
        isPresentationEnabled: isPresentationEnabled
      )
    )
  }

  func groceryDestinations(
    groceryModel: GroceryLibraryModel,
    mealCalendarModel: MealCalendarModel,
    isPresentationEnabled: Bool = true
  ) -> some View {
    modifier(
      GroceryDestinationsModifier(
        groceryModel: groceryModel,
        mealCalendarModel: mealCalendarModel,
        isPresentationEnabled: isPresentationEnabled
      )
    )
  }

  func recipeDetailDestinations(
    recipeModel: RecipeLibraryModel,
    isPresentationEnabled: Bool = true
  ) -> some View {
    modifier(
      RecipeDetailDestinationsModifier(
        recipeModel: recipeModel,
        isPresentationEnabled: isPresentationEnabled
      )
    )
  }
}
