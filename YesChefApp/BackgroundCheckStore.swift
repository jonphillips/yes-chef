import Foundation
import Observation

/// Device-local record of the most recent background fetch attempt.
@MainActor
@Observable
final class BackgroundCheckStore {
  enum Check: Equatable {
    case none
    case finished(Date)
    case unfinished(Date)
  }

  private let defaults: UserDefaults
  private let key = "backgroundCheck"
  private(set) var check: Check

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    if let record = defaults.dictionary(forKey: key),
      let date = record["date"] as? Date,
      let finished = record["finished"] as? Bool
    {
      check = finished ? .finished(date) : .unfinished(date)
    } else {
      check = .none
    }
  }

  func began(at date: Date) {
    save(.unfinished(date))
  }

  func finished(at date: Date) {
    save(.finished(date))
  }

  func reload() {
    if let record = defaults.dictionary(forKey: key),
      let date = record["date"] as? Date,
      let finished = record["finished"] as? Bool
    {
      check = finished ? .finished(date) : .unfinished(date)
    } else {
      check = .none
    }
  }

  private func save(_ check: Check) {
    switch check {
    case .none:
      defaults.removeObject(forKey: key)
    case .finished(let date):
      defaults.set(["date": date, "finished": true], forKey: key)
    case .unfinished(let date):
      defaults.set(["date": date, "finished": false], forKey: key)
    }
    self.check = check
  }
}
