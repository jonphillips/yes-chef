import SwiftUI
import YesChefCore

// Split out of GroceryViews.swift to keep that file under the SwiftLint file-length budget.
// Uses the internal `String.nonEmptyGroceryViewText` helper that stays in GroceryViews.swift.

struct GroceryIngredientChoiceSection: View {
  let title: String
  let choices: [GroceryIngredientChoice]
  @Binding var selectedIngredientLineIDs: Set<GroceryIngredientLineID>
  var showsRecipeTitle: Bool
  var scale: Double
  var tripByLineID: [GroceryIngredientLineID: GroceryTrip]? = nil
  var neededDayLabelsByLineID: [GroceryIngredientLineID: String]? = nil
  var ingredientNamesByLineID: [GroceryIngredientLineID: String]? = nil
  var switchTrip: ((GroceryIngredientLineID) -> Void)? = nil

  init(
    title: String,
    choices: [GroceryIngredientChoice],
    selectedIngredientLineIDs: Binding<Set<GroceryIngredientLineID>>,
    showsRecipeTitle: Bool,
    scale: Double,
    tripByLineID: [GroceryIngredientLineID: GroceryTrip]? = nil,
    neededDayLabelsByLineID: [GroceryIngredientLineID: String]? = nil,
    ingredientNamesByLineID: [GroceryIngredientLineID: String]? = nil,
    switchTrip: ((GroceryIngredientLineID) -> Void)? = nil
  ) {
    self.title = title
    self.choices = choices
    self._selectedIngredientLineIDs = selectedIngredientLineIDs
    self.showsRecipeTitle = showsRecipeTitle
    self.scale = scale
    self.tripByLineID = tripByLineID
    self.neededDayLabelsByLineID = neededDayLabelsByLineID
    self.ingredientNamesByLineID = ingredientNamesByLineID
    self.switchTrip = switchTrip
  }

  var body: some View {
    Section(title) {
      ForEach(choices) { choice in
        HStack {
          Button {
            toggle(choice.lineID)
          } label: {
            GroceryIngredientChoiceRow(
              choice: choice,
              isSelected: selectedIngredientLineIDs.contains(choice.lineID),
              showsRecipeTitle: showsRecipeTitle,
              scale: scale
            )
          }
          .buttonStyle(.plain)
          Spacer(minLength: 8)
          if let trip = tripByLineID?[choice.lineID],
             let switchTrip {
            Button {
              switchTrip(choice.lineID)
            } label: {
              HStack(spacing: 6) {
                if let neededDay = neededDayLabelsByLineID?[choice.lineID] {
                  Text(neededDay).foregroundStyle(.secondary)
                }
                Text(trip.title)
                  .font(.caption.weight(.semibold))
                  .padding(.horizontal, 8)
                  .padding(.vertical, 4)
                  .background(.quaternary, in: Capsule())
              }
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(accessibilityLabel(for: choice, movingTo: trip.other))
          }
        }
      }
    }
  }

  private func accessibilityLabel(for choice: GroceryIngredientChoice, movingTo trip: GroceryTrip) -> String {
    let name = ingredientNamesByLineID?[choice.lineID] ?? choice.line.item ?? "ingredient"
    let movement = "Move \(name) to \(trip.title)"
    guard let neededDay = neededDayLabelsByLineID?[choice.lineID] else { return movement }
    return "\(neededDay). \(movement)"
  }

  private func toggle(_ lineID: GroceryIngredientLineID) {
    if selectedIngredientLineIDs.contains(lineID) {
      selectedIngredientLineIDs.remove(lineID)
    } else {
      selectedIngredientLineIDs.insert(lineID)
    }
  }
}

private struct GroceryIngredientChoiceRow: View {
  let choice: GroceryIngredientChoice
  var isSelected: Bool
  var showsRecipeTitle: Bool
  var scale: Double

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
        .font(.title3)
        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
        .frame(width: 28, height: 28)

      VStack(alignment: .leading, spacing: 4) {
        Text(IngredientScaler.scaledText(for: choice.line, factor: scale))
          .foregroundStyle(.primary)

        if let detailText {
          Text(detailText)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
    }
    .padding(.vertical, 4)
  }

  private var detailText: String? {
    var parts: [String] = []
    if showsRecipeTitle {
      parts.append(choice.title)
    }
    if let sectionName = choice.section?.name?.nonEmptyGroceryViewText {
      parts.append(sectionName)
    }
    if let item = choice.line.item?.nonEmptyGroceryViewText,
       item != choice.line.originalText {
      parts.append(item)
    }
    return parts.joined(separator: " · ").nonEmptyGroceryViewText
  }
}
