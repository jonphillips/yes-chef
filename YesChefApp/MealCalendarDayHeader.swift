import LLMHandoffUI
import SwiftUI
import UIKit
import YesChefCore

struct MealCalendarDayHeader: View {
  let model: MealCalendarModel
  var cookSession: (() -> Void)?
  var onMenuSelected: ((CoreMenu.ID) -> Void)?
  @State private var showingPrep = false
  @State private var pendingMenuID: CoreMenu.ID?
  @State private var showingRange = false
  @State private var transport = HandoffInAppTransport()

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .firstTextBaseline) {
        titleBlock
        Spacer()
        cookButton
        prepButton
        dayActionsMenu
      }
      VStack(alignment: .leading, spacing: 12) {
        titleBlock
        HStack(spacing: 8) {
          cookButton
          prepButton
          dayActionsMenu
        }
      }
    }
    .fullScreenCover(isPresented: $showingPrep, onDismiss: {
      if let id = pendingMenuID {
        pendingMenuID = nil
        onMenuSelected?(id)
      }
    }) {
      CalendarPrepFullScreen(date: model.selectedDate) { id in
        pendingMenuID = id
        showingPrep = false
      }
    }
    .sheet(isPresented: $showingRange) { PlanningRangeSheet(date: model.selectedDate, transport: transport) }
    .handoffTransportAlert(transport)
  }

  private var titleBlock: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(model.selectedDateWeekdayTitle)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.secondary)
      Text(model.selectedDateMonthDayTitle)
        .font(.title.bold())
      Text(itemCountTitle)
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
  }

  @ViewBuilder
  private var cookButton: some View {
    if let cookSession {
      Button(action: cookSession) {
        Label("Cook these", systemImage: "flame")
      }
      .buttonStyle(.borderedProminent)
    }
  }

  private var prepButton: some View {
    Button { showingPrep = true } label: { Label("Prep", systemImage: "flame.gauge.open") }
      .buttonStyle(.bordered)
  }

  private var dayActionsMenu: some View {
    Menu {
      Button("Hand off Days…", systemImage: HandoffSymbol.handOff) { showingRange = true }
      Button("Paste Hand-off", systemImage: HandoffSymbol.paste) {
        let source = HandoffExportSource.calendarRange(from: model.selectedDate, to: model.selectedDate)
        Task { await transport.pastedResultsReceived([UIPasteboard.general.string ?? ""], source: source) }
      }
      if model.canAddSelectedDayToGroceries {
        Button { model.addSelectedDayToGroceriesButtonTapped() } label: {
          Label("Add Days to Groceries…", symbol: .addToGroceries)
        }
      }
    } label: {
      Label("Day actions", systemImage: "ellipsis").labelStyle(.iconOnly)
    }
    .buttonStyle(.bordered)
    .controlSize(.large)
    .accessibilityLabel("Day actions")
  }

  private var itemCountTitle: String {
    switch model.selectedDayRows.count {
    case 0: "No items scheduled"
    case 1: "1 item scheduled"
    default: "\(model.selectedDayRows.count) items scheduled"
    }
  }
}

private struct PlanningRangeSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State var from: Date
  @State var to: Date
  let transport: HandoffInAppTransport

  init(date: Date, transport: HandoffInAppTransport) {
    _from = State(initialValue: date)
    _to = State(initialValue: date)
    self.transport = transport
  }

  private var limit: Date { Calendar.current.date(byAdding: .day, value: 30, to: from) ?? from }

  var body: some View {
    NavigationStack {
      Form {
        DatePicker("From", selection: $from, displayedComponents: .date)
        DatePicker("To", selection: $to, in: from...max(from, limit), displayedComponents: .date)
        Button("Copy Prompt") {
          Task {
            await transport.copyPrompt(for: .calendarRange(from: from, to: to))
            dismiss()
          }
        }
      }
      .navigationTitle("Hand off Days")
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
      .onChange(of: from) { _, _ in to = min(max(to, from), limit) }
      .handoffTransportAlert(transport)
    }
  }
}
