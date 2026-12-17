import SwiftUI
import YesChefCore

struct PlanningUnfiledReviewSheet: View {
  let coordinator: HandoffReviewCoordinator
  let handoffID: UUID
  @State private var text: String
  @State private var label: String?
  @State private var error: String?
  @State private var isFiling = false

  init(coordinator: HandoffReviewCoordinator, handoffID: UUID, text: String) {
    self.coordinator = coordinator
    self.handoffID = handoffID
    let blocks = AIHandoffLabeledBlocks.split(text)
    _text = State(initialValue: blocks.count == 1 ? blocks[0].1 : text)
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("Returned text") { TextEditor(text: $text).frame(minHeight: 180) }
        Picker("File as…", selection: $label) {
          Text("Choose a destination").tag(String?.none)
          Text("New recipe").tag(Optional("YC-NEW-RECIPE:"))
          Text("Dishes").tag(Optional("YC-DISHES:"))
          Text("Prep").tag(Optional("YC-PREP:"))
          Text("Learnings").tag(Optional("YC-LEARNINGS:"))
        }
      }
      .navigationTitle("File planning text")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Discard", role: .destructive) {
            if let review = coordinator.review { coordinator.discard(review) }
          }.disabled(isFiling)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Review") {
            guard let label else { return }
            isFiling = true
            Task {
              defer { isFiling = false }
              do { try await coordinator.fileUnlabeledPlanning(text, label: label, handoffID: handoffID) }
              catch { self.error = error.localizedDescription }
            }
          }.disabled(isFiling || label == nil || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
      .alert("Could Not File", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
        Button("OK") { error = nil }
      } message: { Text(error ?? "") }
    }
  }
}
