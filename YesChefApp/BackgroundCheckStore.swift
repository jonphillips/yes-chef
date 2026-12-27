import Foundation
import Observation
import SwiftUI

/// Device-local record of the most recent background push.
@MainActor
@Observable
final class BackgroundCheckStore {
  enum Check: Equatable {
    case none
    case finished(Date)
    case unfinished(Date)

    var displayText: String {
      switch self {
      case .none: "None yet"
      case .finished(let date): date.formatted(date: .abbreviated, time: .shortened)
      case .unfinished(let date): "Didn't finish · \(date.formatted(date: .abbreviated, time: .shortened))"
      }
    }
  }

  /// One push. It means something only to the store that began it.
  struct Attempt {
    fileprivate let id: Int
  }

  private let defaults: UserDefaults
  private let key = "backgroundCheck"
  private(set) var check: Check

  /// This process's pushes in arrival order. The last one is shown, and `previous` when there is none.
  @ObservationIgnored private var attempts: [(id: Int, check: Check)] = []
  @ObservationIgnored private var previous: Check = .none
  @ObservationIgnored private var nextID = 0

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    check = .none
    reload()
  }

  /// Saved as unfinished straight away, so a push that runs out of time still shows if iOS ends the process.
  func began(at date: Date) -> Attempt {
    if attempts.isEmpty { previous = stored }
    nextID += 1
    attempts.append((id: nextID, check: .unfinished(date)))
    save()
    return Attempt(id: nextID)
  }

  func finished(_ attempt: Attempt, at date: Date) {
    guard let index = attempts.firstIndex(where: { $0.id == attempt.id }) else { return }
    attempts[index].check = .finished(date)
    // Nothing older than a finished push can be shown again.
    attempts.removeFirst(index)
    save()
  }

  /// The push needed no fetch, so it leaves no trace.
  func cancel(_ attempt: Attempt) {
    attempts.removeAll { $0.id == attempt.id }
    save()
  }

  func reload() {
    check = stored
  }

  private var stored: Check {
    guard let values = defaults.dictionary(forKey: key),
      let date = values["date"] as? Date, let finished = values["finished"] as? Bool
    else { return .none }
    return finished ? .finished(date) : .unfinished(date)
  }

  private func save() {
    check = attempts.last?.check ?? previous
    switch check {
    case .none: defaults.removeObject(forKey: key)
    case .finished(let date): defaults.set(["date": date, "finished": true] as [String: Any], forKey: key)
    case .unfinished(let date): defaults.set(["date": date, "finished": false] as [String: Any], forKey: key)
    }
  }
}

struct BackgroundCheckRow: View {
  let check: BackgroundCheckStore.Check
  static let title = "Last background check"

  var body: some View {
    LabeledContent(Self.title, value: check.displayText)
  }
}
