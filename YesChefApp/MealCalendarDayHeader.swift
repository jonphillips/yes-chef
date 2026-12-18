import LLMHandoffUI
import SwiftUI
import UIKit
import YesChefCore

struct MealCalendarDayHeader: View {
  let model: MealCalendarModel
  @Binding var isAskActive: Bool
  var cookSession: (() -> Void)?
  var onMenuSelected: ((CoreMenu.ID) -> Void)?
  @State private var showingPrep = false
  @State private var pendingMenuID: CoreMenu.ID?
  @State private var showingRange = false
  @State private var transport = HandoffInAppTransport()

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      titleBlock
      ViewThatFits(in: .horizontal) {
        dayTools(iconsOnly: false)
        dayTools(iconsOnly: true)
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
    .onAppear { transport.toastCenter = model.toastCenter }
  }

  private func dayTools(iconsOnly: Bool) -> some View {
    HStack(spacing: 8) {
      cookButton
      prepButton
      if model.canAddSelectedDayToGroceries {
        groceriesButton(iconsOnly: iconsOnly)
      }
      if iconsOnly {
        handoffMenu.labelStyle(.iconOnly)
      } else {
        handoffMenu.labelStyle(.titleAndIcon)
      }
    }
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
          .lineLimit(1)
          .fixedSize()
      }
      .buttonStyle(.borderedProminent)
    }
  }

  private var prepButton: some View {
    Button { showingPrep = true } label: {
      Label("Prep", systemImage: "flame.gauge.open")
        .lineLimit(1)
        .fixedSize()
    }
    .buttonStyle(.bordered)
  }

  private func groceriesButton(iconsOnly: Bool) -> some View {
    Button { model.addSelectedDayToGroceriesButtonTapped() } label: {
      if iconsOnly {
        Label("Groceries", symbol: .addToGroceries).labelStyle(.iconOnly)
      } else {
        Label("Groceries", symbol: .addToGroceries).labelStyle(.titleAndIcon)
      }
    }
    .buttonStyle(.bordered)
    .lineLimit(1)
    .fixedSize()
    .accessibilityLabel("Groceries")
  }

  private var handoffMenu: some View {
    HandoffMenu(
      paste: {
        let source = HandoffExportSource.calendarRange(from: model.selectedDate, to: model.selectedDate)
        Task { await transport.pastedResultsReceived([UIPasteboard.general.string ?? ""], source: source) }
      },
      isAskActive: $isAskActive
    ) {
      Button("This Day") {
        let source = HandoffExportSource.calendarRange(from: model.selectedDate, to: model.selectedDate)
        Task { await transport.copyPrompt(for: source) }
      }
      Button("Days…") { showingRange = true }
    }
    .buttonStyle(.bordered)
    .lineLimit(1)
    .fixedSize()
    .accessibilityLabel("AI")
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

  var body: some View {
    NavigationStack {
      Form {
        PlanningRangePickers(from: $from, to: $to)
        Button("Copy Prompt") {
          Task {
            await transport.copyPrompt(for: .calendarRange(from: from, to: to))
            dismiss()
          }
        }
      }
      .navigationTitle("Hand off Days")
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
      .handoffTransportAlert(transport)
    }
  }
}

struct PlanningRangePickers: View {
  @Binding var from: Date
  @Binding var to: Date

  private var limit: Date { Calendar.current.date(byAdding: .day, value: 30, to: from) ?? from }

  var body: some View {
    DatePicker("From", selection: $from, displayedComponents: .date)
    DatePicker("To", selection: $to, in: from...max(from, limit), displayedComponents: .date)
      .onChange(of: from) { _, _ in to = min(max(to, from), limit) }
  }
}
