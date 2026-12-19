import CloudSyncKit
import Foundation

/// Device-local persistence for findings that must keep Sync yellow after the detail
/// sheet closes. This deliberately lives outside the synced recipe database.
struct MissingICloudRowsStore {
  private let defaults: UserDefaults
  private let key = "YesChef.missingICloudRows.v1"

  init(defaults: UserDefaults = .standard) { self.defaults = defaults }

  var rows: [CloudSyncMissingRow] {
    guard let data = defaults.data(forKey: key),
          let rows = try? JSONDecoder().decode([CloudSyncMissingRow].self, from: data)
    else { return [] }
    return rows
  }

  func replace(with rows: [CloudSyncMissingRow]) {
    guard !rows.isEmpty, let data = try? JSONEncoder().encode(rows) else {
      clear()
      return
    }
    defaults.set(data, forKey: key)
  }

  func clear() { defaults.removeObject(forKey: key) }
}

struct UntrackedICloudRowsStore {
  private let defaults: UserDefaults
  private let key = "YesChef.untrackedICloudRows.v1"

  init(defaults: UserDefaults = .standard) { self.defaults = defaults }

  var rows: [CloudSyncUntrackedRow] {
    guard let data = defaults.data(forKey: key),
          let rows = try? JSONDecoder().decode([CloudSyncUntrackedRow].self, from: data)
    else { return [] }
    return rows
  }

  func replace(with rows: [CloudSyncUntrackedRow]) {
    guard !rows.isEmpty, let data = try? JSONEncoder().encode(rows) else {
      clear()
      return
    }
    defaults.set(data, forKey: key)
  }

  func clear() { defaults.removeObject(forKey: key) }
}
