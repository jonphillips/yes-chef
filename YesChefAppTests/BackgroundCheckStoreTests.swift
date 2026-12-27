import Foundation
import Testing
@testable import YesChef

@MainActor
struct BackgroundCheckStoreTests {
  @Test
  func recordsTheLatestAttemptOnThisDevice() throws {
    let suite = "BackgroundCheckStoreTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let date = Date(timeIntervalSince1970: 123)
    let store = BackgroundCheckStore(defaults: defaults)
    #expect(store.check == .none)
    store.began(at: date)
    #expect(BackgroundCheckStore(defaults: defaults).check == .unfinished(date))
    store.finished(at: date)
    #expect(BackgroundCheckStore(defaults: defaults).check == .finished(date))
    let later = date.addingTimeInterval(60)
    store.began(at: later)
    store.reload()
    #expect(store.check == .unfinished(later))
  }
}
