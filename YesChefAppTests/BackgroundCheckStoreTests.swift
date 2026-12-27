import Foundation
import Testing
@testable import YesChef

@MainActor
struct BackgroundCheckStoreTests {
  @Test
  func recordsAndDisplaysTheLatestAttempt() throws {
    let suite = "BackgroundCheckStoreTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let date = Date(timeIntervalSince1970: 123)
    let store = BackgroundCheckStore(defaults: defaults)
    #expect(BackgroundCheckRow.title == "Last background check")
    #expect(store.check.displayText == "None yet")

    let attempt = store.began(at: date)
    #expect(BackgroundCheckStore(defaults: defaults).check == .unfinished(date))
    #expect(store.check.displayText.hasPrefix("Didn't finish · "))
    store.finished(attempt, at: date)
    #expect(BackgroundCheckStore(defaults: defaults).check == .finished(date))
    #expect(store.check.displayText == date.formatted(date: .abbreviated, time: .shortened))
  }

  @Test
  func olderPushCannotReplaceANewerResult() throws {
    let suite = "BackgroundCheckStoreTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = BackgroundCheckStore(defaults: defaults)
    let first = store.began(at: Date(timeIntervalSince1970: 1))
    let later = Date(timeIntervalSince1970: 2)
    let second = store.began(at: later)
    store.finished(second, at: later)
    store.cancel(first)
    store.finished(first, at: later.addingTimeInterval(1))
    #expect(BackgroundCheckStore(defaults: defaults).check == .finished(later))

    let ignored = store.began(at: later.addingTimeInterval(2))
    store.cancel(ignored)
    #expect(store.check == .finished(later))
  }

  @Test
  func overlappingPushesThatNeedNoFetchChangeNothing() throws {
    let suite = "BackgroundCheckStoreTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let earlier = Date(timeIntervalSince1970: 1)
    let store = BackgroundCheckStore(defaults: defaults)
    store.finished(store.began(at: earlier), at: earlier)

    let first = store.began(at: Date(timeIntervalSince1970: 2))
    let second = store.began(at: Date(timeIntervalSince1970: 3))
    store.cancel(first)
    store.cancel(second)
    #expect(BackgroundCheckStore(defaults: defaults).check == .finished(earlier))
  }

  @Test
  func finishedPushShowsOnceANewerOneNeedsNoFetch() throws {
    let suite = "BackgroundCheckStoreTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = BackgroundCheckStore(defaults: defaults)
    let first = store.began(at: Date(timeIntervalSince1970: 1))
    let second = store.began(at: Date(timeIntervalSince1970: 2))
    let finished = Date(timeIntervalSince1970: 3)
    store.finished(first, at: finished)
    #expect(store.check == .unfinished(Date(timeIntervalSince1970: 2)))
    store.cancel(second)
    #expect(BackgroundCheckStore(defaults: defaults).check == .finished(finished))
  }
}
