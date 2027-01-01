import SwiftUI
import YesChefCore

struct RecipeVariationRepairNotice: View {
  let anchors: [RecipeVariationUnresolvedAnchor]
  let blocksEditing: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Label("Variation Needs Repair", systemImage: "exclamationmark.triangle.fill")
        .font(.title3.bold())
        .foregroundStyle(.orange)
      Text(message)
      Text(anchors.map(\.displayText).joined(separator: "\n"))
        .foregroundStyle(.secondary)
    }
    .attentionCard()
    .accessibilityElement(children: .combine)
  }

  private var message: String {
    if blocksEditing {
      "The remaining changes are applied. Repair these original anchors before you edit ingredients or steps, or save:"
    } else {
      "The remaining variation changes are applied, but these original anchors need repair:"
    }
  }
}
