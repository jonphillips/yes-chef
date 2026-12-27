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

  struct Record {
    let id: UUID
    let date: Date
    var finished: Bool

    var check: Check { finished ? .finished(date) : .unfinished(date) }
  }

  struct Attempt {
    let id: UUID
    let previous: Record?
  }

  private let defaults: UserDefaults
  private let key = "backgroundCheck"
  private(set) var check: Check

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    check = .none
    reload()
  }

  func began(at date: Date) -> Attempt {
    let previous = record
    let id = UUID()
    save(Record(id: id, date: date, finished: false))
    return Attempt(id: id, previous: previous)
  }

  func finished(_ attempt: Attempt, at date: Date) {
    guard record?.id == attempt.id else { return }
    save(Record(id: attempt.id, date: date, finished: true))
  }

  func cancel(_ attempt: Attempt) {
    guard record?.id == attempt.id else { return }
    save(attempt.previous)
  }

  func reload() {
    check = record?.check ?? .none
  }

  private var record: Record? {
    guard let values = defaults.dictionary(forKey: key),
      let id = values["id"] as? String, let uuid = UUID(uuidString: id),
      let date = values["date"] as? Date, let finished = values["finished"] as? Bool
    else { return nil }
    return Record(id: uuid, date: date, finished: finished)
  }

  private func save(_ record: Record?) {
    if let record {
      defaults.set(["id": record.id.uuidString, "date": record.date, "finished": record.finished] as [String: Any],
        forKey: key)
    } else {
      defaults.removeObject(forKey: key)
    }
    check = record?.check ?? .none
  }
}

struct BackgroundCheckRow: View {
  let check: BackgroundCheckStore.Check
  static let title = "Last background check"

  var body: some View {
    LabeledContent(Self.title, value: check.displayText)
  }
}
