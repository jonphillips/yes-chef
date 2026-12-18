import Dependencies
import Foundation
import Observation
import SQLiteData
import SwiftUI
import YesChefCore

struct CalendarPrepFullScreen: View {
  @Environment(\.dismiss) private var dismiss
  @State private var model: CalendarPrepModel
  @State private var editor: PrepPlanStepEditorDraft?
  @State private var showingRange = false
  var onMenuSelected: (CoreMenu.ID) -> Void

  init(date: Date, onMenuSelected: @escaping (CoreMenu.ID) -> Void) {
    _model = State(initialValue: CalendarPrepModel(date: date))
    self.onMenuSelected = onMenuSelected
  }

  var body: some View {
    NavigationStack {
      List {
        if model.sections.isEmpty {
          Text(model.from == model.to
            ? "No prep for this day. Add a step, or use **AI › Hand off › Days…** to plan it."
            : "No prep for these days.")
            .foregroundStyle(.secondary)
        }
        ForEach(model.sections) { section in
          Section(section.title) {
            ForEach(section.groups) { group in
              if let title = group.title, let first = group.entries.first,
                case let .menu(_, _, menu) = first.source {
                Button { onMenuSelected(menu.id) } label: {
                  HStack {
                    Text(title).font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                  }
                }
                .tint(.primary)
              }
              ForEach(group.entries) { entry in
                row(entry)
              }
            }
          }
        }
      }
      .navigationTitle("Prep")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
        ToolbarItemGroup(placement: .primaryAction) {
          Button("Previous range", systemImage: "chevron.left") { model.moveRange(-1) }
          Button { showingRange = true } label: {
            HStack(spacing: 4) {
              Text(rangeTitle)
              Image(systemName: "chevron.down").imageScale(.small)
            }
          }
          .accessibilityLabel("Prep days, \(rangeTitle)")
          Button("Next range", systemImage: "chevron.right") { model.moveRange(1) }
          Button("Add Step", systemImage: "plus") { editor = model.newStepDraft }
        }
      }
      .sheet(isPresented: $showingRange) {
        CalendarPrepRangeSheet(from: model.from, to: model.to) { model.setRange(from: $0, to: $1) }
      }
      .sheet(item: $editor) { draft in
        PrepPlanStepEditorSheet(draft: draft, itemRows: [], dayCount: 1, placementStartDate: nil,
          calendarDishes: model.nearbyDishes, calendarRange: model.from...model.to) { model.save($0) }
      }
      .alert("Could Not Save Prep", isPresented: Binding(
        get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } }
      )) { Button("OK") { model.errorMessage = nil } } message: { Text(model.errorMessage ?? "") }
    }
  }

  private var rangeTitle: String {
    let from = model.from.formatted(.dateTime.month(.abbreviated).day())
    guard model.from != model.to else { return from }
    return from + " – " + model.to.formatted(.dateTime.month(.abbreviated).day())
  }

  private func row(_ entry: CalendarPrepEntry) -> some View {
    let task: String
    let session: String
    let serves: String?
    switch entry.source {
    case let .calendar(step): (task, session, serves) = (step.task, step.session, step.serves)
    case let .menu(step, _, _): (task, session, serves) = (step.task, step.session, step.serves)
    }
    return HStack(alignment: .top, spacing: 12) {
      PrepStepCheckButton(task: task, isDone: entry.done) { model.check(entry) }
      VStack(alignment: .leading) {
        Text(session).font(.caption).foregroundStyle(.secondary)
        Text(task).strikethrough(entry.done)
        if let serves { Text(serves).font(.caption).foregroundStyle(.secondary) }
      }
    }
    .contextMenu {
      if case let .calendar(step) = entry.source {
        Button("Edit Step…") { editor = PrepPlanStepEditorDraft(calendarStep: step) }
        Button("Move Earlier") { model.write { try CalendarPrepRepository.reorder(id: step.id, direction: .earlier, in: $0) } }
        Button("Move Later") { model.write { try CalendarPrepRepository.reorder(id: step.id, direction: .later, in: $0) } }
        Button("Delete", role: .destructive) { model.write { try CalendarPrepRepository.delete(id: step.id, in: $0) } }
      }
    }
  }
}

private struct CalendarPrepRangeSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State var from: Date
  @State var to: Date
  let save: (Date, Date) -> Void

  var body: some View {
    NavigationStack {
      Form { PlanningRangePickers(from: $from, to: $to) }
        .navigationTitle("Prep Days")
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("Done") { save(from, to); dismiss() }
          }
        }
    }
  }
}

struct PrepStepCheckButton: View {
  let task: String
  let isDone: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
        .font(.title2)
        .contentTransition(.symbolEffect(.replace))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(isDone ? "Mark \(task) as not done" : "Mark \(task) done")
  }
}
