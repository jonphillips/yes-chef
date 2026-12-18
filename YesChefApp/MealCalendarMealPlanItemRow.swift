import SwiftUI
import YesChefCore

// Split out of MealCalendarViews.swift to keep that file under the SwiftLint file-length budget.

struct MealPlanItemRowView: View {
  let row: MealPlanItemRowData
  var isOnGroceryList = false
  let editAction: (() -> Void)?
  let deleteAction: (() -> Void)?
  let sourceAction: (() -> Void)?
  let primaryAction: (() -> Void)?

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      rowContent

      Spacer()

    }
    .padding(12)
    .contextMenu {
      if let editAction {
        Button(action: editAction) {
          Label("Edit", symbol: .editRow)
        }
      }
      if let deleteAction {
        Button(role: .destructive, action: deleteAction) {
          Label("Remove", symbol: .delete)
        }
      }
    }
    .swipeActions(edge: .trailing) {
      if let deleteAction {
        Button(role: .destructive, action: deleteAction) {
          Label("Remove", symbol: .delete)
        }
      }
      if let editAction {
        Button(action: editAction) {
          Label("Edit", symbol: .editRow)
        }
        .tint(.blue)
      }
    }
  }

  @ViewBuilder private var rowContent: some View {
    if let primaryAction {
      Button(action: primaryAction) {
        rowContentLabel
      }
      .buttonStyle(.plain)
    } else {
      rowContentLabel
    }
  }

  private var rowContentLabel: some View {
    HStack(alignment: .top, spacing: 12) {
      MealPlanItemImage(row: row)
        .frame(width: 56, height: 56)

      VStack(alignment: .leading, spacing: 6) {
        Text(row.displayTitle)
          .font(.headline)
          .lineLimit(3)
        if row.item.kind != .recipe {
          Label(row.item.kind.title, symbol: row.item.kind.symbol)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        if row.isFromMenu {
          menuSourceLabel
        }
        if isOnGroceryList {
          Label("On a grocery list", symbol: .groceries)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        if !row.noteIngredientLines.isEmpty {
          Text(row.noteIngredientLines.joined(separator: "\n"))
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        if let notes = row.displayNotes {
          Text(notes)
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
      }
    }
  }

  @ViewBuilder private var menuSourceLabel: some View {
    if let sourceAction {
      Button(action: sourceAction) {
        Label(row.menu?.title ?? "Menu", symbol: .menu)
          .lineLimit(1)
      }
      .buttonStyle(.plain)
      .font(.caption)
      .foregroundStyle(.tint)
    } else {
      Label(row.menu?.title ?? "Menu", symbol: .menu)
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
  }
}
