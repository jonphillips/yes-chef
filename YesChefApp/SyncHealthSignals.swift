extension SyncHealthModel {
  var leftoverCount: Int { leftoverReport?.leftovers.count ?? 0 }
  var missingCount: Int { missingRows.count }
  var untrackedCount: Int { untrackedRows.count }
  struct EngineSignals {
    var running: Bool
    var sending: Bool
    var fetching: Bool
  }

}
