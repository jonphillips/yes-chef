import ChatAccessKit
import Dependencies
import Foundation
import LLMHandoffKit
import Observation
import SQLiteData
import UIKit
import YesChefCore

enum ChatAccessInboxReview: Identifiable {
  case menu(ChatMenuReviewModel)
  case menuDay(ChatMenuDayReviewModel)
  case prepPlan(ChatPrepPlanReviewModel)

  var id: UUID {
    switch self {
    case let .menu(model): model.id
    case let .menuDay(model): model.id
    case let .prepPlan(model): model.id
    }
  }
}

@Observable
@MainActor
final class ChatAccessInboxModel {
  static let probeCleanupDefaultsKey = "chatAccessProbeCleanupCompleted"
  static let legacyDevExportCleanupDefaultsKey = "chatAccessLegacyDevExportCleanupCompleted"

  @ObservationIgnored @Dependency(\.date.now) private var now
  @ObservationIgnored @Dependency(\.chatAccessFolderClient) private var folderClient
  @ObservationIgnored @Dependency(\.chatAccessInboxFileClient) private var fileClient
  @ObservationIgnored @Dependency(\.createRecipeCoordinator) private var createRecipeCoordinator
  @ObservationIgnored @Dependency(\.handoffReviewCoordinator) private var handoffReviewCoordinator
  @ObservationIgnored @Dependency(\.defaultDatabase) private var database
  @ObservationIgnored @Dependency(\.uuid) private var uuid
  @ObservationIgnored weak var toastCenter: AppToastCenter?
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private(set) var watcher: ChatInboxWatcher?
  @ObservationIgnored private var watcherTask: Task<Void, Never>?
  @ObservationIgnored private var latestSnapshots: [ChatInboxSnapshot] = []
  @ObservationIgnored private var claimedIDs: Set<String> = []
  @ObservationIgnored private var isPreparing = false
  @ObservationIgnored private var recipeNamesByID: [String: String] = [:]
  @ObservationIgnored private var menuTitlesByID: [String: String] = [:]
  @ObservationIgnored private var nameReadIDs: Set<String> = []
  @ObservationIgnored private var nameReadsInProgress: Set<String> = []
  @ObservationIgnored private var metadataGeneration = 0

  private(set) var folder: ChatAccessFolder?
  private(set) var rows: [ChatAccessInbox.Row] = []
  private(set) var returnRows: [ChatAccessInbox.ReturnRow] = []
  private(set) var recipeReturnRows: [ChatAccessInbox.RecipeReturnRow] = []
  private(set) var menuRows: [ChatAccessInbox.MenuRow] = []
  private(set) var menuDayRows: [ChatAccessInbox.MenuDayRow] = []
  private(set) var prepPlanRows: [ChatAccessInbox.PrepPlanRow] = []
  private(set) var groceryErrorRows: [ChatAccessInbox.Row] = []
  var review: ChatAccessInboxReview?
  var menuReview: ChatMenuReviewModel? {
    get { if case let .menu(value) = review { value } else { nil } }
    set {
      if let newValue { review = .menu(newValue) }
      else if case .menu? = review { review = nil }
    }
  }
  var menuDayReview: ChatMenuDayReviewModel? {
    get { if case let .menuDay(value) = review { value } else { nil } }
    set {
      if let newValue { review = .menuDay(newValue) }
      else if case .menuDay? = review { review = nil }
    }
  }
  var prepPlanReview: ChatPrepPlanReviewModel? {
    get { if case let .prepPlan(value) = review { value } else { nil } }
    set { if let newValue { review = .prepPlan(newValue) } else if case .prepPlan? = review { review = nil } }
  }
  var onMenuSelected: ((Menu.ID) -> Void)?
  var onCreateRecipeSelected: (() -> Void)?
  private(set) var rowErrors: [String: String] = [:]
  private(set) var workingIDs: Set<String> = []
  private(set) var message: String?

  var inboxCount: Int {
    rows.count + menuRows.count + menuDayRows.filter(\.canOpen).count + prepPlanRows.filter(\.canOpen).count
      + groceryErrorRows.count
      + returnRows.filter { if case .openable = $0.destination { true } else { false } }.count
      + recipeReturnRows.filter { if case .openable = $0.destination { true } else { false } }.count
  }

  var hasContent: Bool {
    !rows.isEmpty || !returnRows.isEmpty || !recipeReturnRows.isEmpty || !menuRows.isEmpty
      || !menuDayRows.isEmpty || !prepPlanRows.isEmpty || !groceryErrorRows.isEmpty || message != nil
  }

  init(folder: ChatAccessFolder? = nil, defaults: UserDefaults = .standard) {
    self.folder = folder
    self.defaults = defaults
  }

  isolated deinit {
    watcher?.stop()
    watcherTask?.cancel()
  }

  func prepare() async {
    guard !isPreparing else { return }
    isPreparing = true
    defer { isPreparing = false }
    do {
      let folder = try await resolveFolderIfNeeded()
      startWatcher(for: folder)
      message = nil
      let shouldRemoveProbe = !defaults.bool(forKey: Self.probeCleanupDefaultsKey)
      do {
        try await fileClient.maintain(folder, now, shouldRemoveProbe)
        if shouldRemoveProbe { defaults.set(true, forKey: Self.probeCleanupDefaultsKey) }
      } catch {
        message = error.localizedDescription
      }
      #if DEBUG
      if !defaults.bool(forKey: Self.legacyDevExportCleanupDefaultsKey) {
        do {
          if let id = defaults.string(forKey: ChatAccessExportWriter.installationIDKey) {
            try await fileClient.cleanupLegacyDevExport(folder, id)
          }
          defaults.set(true, forKey: Self.legacyDevExportCleanupDefaultsKey)
        } catch {
          message = error.localizedDescription
        }
      }
      #endif
    } catch {
      message = error.localizedDescription
    }
  }

  func open(_ row: ChatAccessInbox.Row, createRecipeModel: CreateRecipeModel? = nil) async {
    if createRecipeModel?.chatItemLink?.url == row.url {
      onCreateRecipeSelected?()
      return
    }
    guard row.downloadState == .current,
      folder != nil,
      !workingIDs.contains(row.id)
    else { return }
    workingIDs.insert(row.id)
    defer { workingIDs.remove(row.id) }
    do {
      let text = try await fileClient.read(row.url)
      rowErrors[row.id] = nil
      let link = CreateRecipeModel.ChatItemLink(url: row.url, superseded: [])
      await createRecipeCoordinator.stage(text: text, chatItemLink: link)
    } catch {
      rowErrors[row.id] = error.localizedDescription
    }
  }

  func discard(_ row: ChatAccessInbox.Row, createRecipeModel: CreateRecipeModel? = nil) async {
    guard let folder, !workingIDs.contains(row.id) else { return }
    workingIDs.insert(row.id)
    defer { workingIDs.remove(row.id) }
    do {
      try await fileClient.claim(folder, row.url)
      if createRecipeModel?.chatItemLink?.url == row.url { createRecipeModel?.clearChatItemLink() }
      forget([row.url])
      rows.removeAll { $0.id == row.id }
      groceryErrorRows.removeAll { $0.id == row.id }
      rowErrors[row.id] = nil
    } catch let error as HandoffInboxError where error == .alreadyClaimed {
      if createRecipeModel?.chatItemLink?.url == row.url { createRecipeModel?.clearChatItemLink() }
      forget([row.url])
      rows.removeAll { $0.id == row.id }
      groceryErrorRows.removeAll { $0.id == row.id }
      rowErrors[row.id] = nil
    } catch {
      rowErrors[row.id] = error.localizedDescription
    }
  }

  func open(_ row: ChatAccessInbox.ReturnRow, createRecipeModel: CreateRecipeModel? = nil) async {
    if createRecipeModel?.chatItemLink?.url == row.url {
      onCreateRecipeSelected?()
      return
    }
    guard case let .openable(handoff) = row.destination, row.downloadState == .current,
      let folder, !workingIDs.contains(row.id) else { return }
    workingIDs.insert(row.id)
    defer { workingIDs.remove(row.id) }
    do {
      let text = try await fileClient.read(row.url)
      let staged = try await HandoffAppOperations.stageReview(
        handoffID: handoff.id, result: text, in: database, now: now, allowRestage: true
      )
      let hasMarker = text.components(separatedBy: .newlines).contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("YC-CONTRACT:") }
      let result = AIHandoffReviewResult(review: staged.review, warning: hasMarker ? staged.warning : nil)
      if case .recipeNew = staged.review {
        await handoffReviewCoordinator.presentStaged(result, toastCenter: toastCenter,
          chatItemLink: .init(url: row.url, superseded: row.superseded))
        toastCenter?.postSuccess("New recipe sent to Create Recipe.")
      } else {
        await handoffReviewCoordinator.presentStaged(result, toastCenter: toastCenter)
        try await claim(row, in: folder)
      }
    } catch let error as HandoffInboxError where error == .alreadyClaimed {
      forget([row.url] + row.superseded)
      returnRows.removeAll { $0.id == row.id }
      rowErrors[row.id] = nil
    } catch {
      rowErrors[row.id] = error.localizedDescription
    }
  }

  func recipeSaved(from link: CreateRecipeModel.ChatItemLink) async {
    guard !claimedIDs.contains(link.url.path), !workingIDs.contains(link.url.path) else { return }
    guard let folder else { return }
    workingIDs.insert(link.url.path)
    defer { workingIDs.remove(link.url.path) }
    let urls = [link.url] + link.superseded
    do {
      for url in urls {
        do { try await fileClient.claim(folder, url) }
        catch HandoffInboxError.alreadyClaimed { }
      }
      forget(urls)
      rows.removeAll { $0.url == link.url }
      returnRows.removeAll { $0.url == link.url }
      rowErrors[link.url.path] = nil
    } catch {
      rowErrors[link.url.path] = "Recipe saved, but this item couldn't be cleared: \(error.localizedDescription). Discard it."
    }
  }

  func discard(_ row: ChatAccessInbox.ReturnRow, createRecipeModel: CreateRecipeModel? = nil) async {
    guard case .openable = row.destination, let folder, !workingIDs.contains(row.id) else { return }
    workingIDs.insert(row.id)
    defer { workingIDs.remove(row.id) }
    do {
      try await claim(row, in: folder)
      if createRecipeModel?.chatItemLink?.url == row.url { createRecipeModel?.clearChatItemLink() }
    } catch let error as HandoffInboxError where error == .alreadyClaimed {
      if createRecipeModel?.chatItemLink?.url == row.url { createRecipeModel?.clearChatItemLink() }
      forget([row.url] + row.superseded)
      returnRows.removeAll { $0.id == row.id }
      rowErrors[row.id] = nil
    } catch {
      rowErrors[row.id] = error.localizedDescription
    }
  }

  func open(_ row: ChatAccessInbox.RecipeReturnRow) async {
    guard case .openable = row.destination, row.downloadState == .current,
      let folder, !workingIDs.contains(row.id) else { return }
    workingIDs.insert(row.id)
    defer { workingIDs.remove(row.id) }
    do {
      let text = try await fileClient.read(row.url)
      guard let data = text.data(using: .utf8) else { throw ChatInboxOpenError.invalidEncoding }
      let envelope = try JSONDecoder().decode(ChatAccessStagedRecipeReturn.self, from: data)
      let currentNow = now
      let generator = uuid
      let makeUUID: @Sendable () -> UUID = { generator() }
      let result = try await database.write { db -> AIHandoffReviewResult in
        let review = try ChatRecipeReturnImport.stageReview(envelope, in: db, now: currentNow, uuid: makeUUID)
        guard case .recipeItems = review else { throw ChatInboxOpenError.unexpectedRecipeReturn }
        return AIHandoffReviewResult(review: review, warning: nil)
      }
      await handoffReviewCoordinator.presentStaged(result, toastCenter: toastCenter)
      try await fileClient.claim(folder, row.url)
      forget([row.url])
      recipeReturnRows.removeAll { $0.id == row.id }
      rowErrors[row.id] = nil
    } catch let error as HandoffInboxError where error == .alreadyClaimed {
      forget([row.url])
      recipeReturnRows.removeAll { $0.id == row.id }
      rowErrors[row.id] = nil
    } catch { rowErrors[row.id] = error.localizedDescription }
  }

  func discard(_ row: ChatAccessInbox.RecipeReturnRow) async {
    guard case .missing = row.destination, let folder, !workingIDs.contains(row.id) else { return }
    workingIDs.insert(row.id)
    defer { workingIDs.remove(row.id) }
    do {
      try await fileClient.claim(folder, row.url)
      forget([row.url])
      recipeReturnRows.removeAll { $0.id == row.id }
      rowErrors[row.id] = nil
    } catch let error as HandoffInboxError where error == .alreadyClaimed {
      forget([row.url])
      recipeReturnRows.removeAll { $0.id == row.id }
      rowErrors[row.id] = nil
    } catch { rowErrors[row.id] = error.localizedDescription }
  }

  func open(_ row: ChatAccessInbox.MenuRow) async {
    guard row.downloadState == .current, !workingIDs.contains(row.id) else { return }
    workingIDs.insert(row.id)
    defer { workingIDs.remove(row.id) }
    do {
      let text = try await fileClient.read(row.url)
      guard let data = text.data(using: .utf8) else { throw ChatInboxOpenError.invalidEncoding }
      let envelope = try JSONDecoder().decode(ChatAccessStagedMenu.self, from: data)
      let items = try await database.read { db in try ChatMenuImport.resolve(envelope, in: db) }
      menuReview = ChatMenuReviewModel(row: row, title: envelope.title, dayCount: envelope.dayCount, items: items)
    } catch { rowErrors[row.id] = error.localizedDescription }
  }

  func discard(_ row: ChatAccessInbox.MenuRow) async {
    guard let folder, !workingIDs.contains(row.id) else { return }
    workingIDs.insert(row.id)
    defer { workingIDs.remove(row.id) }
    do {
      try await fileClient.claim(folder, row.url)
      forget([row.url])
      menuRows.removeAll { $0.id == row.id }
      rowErrors[row.id] = nil
    } catch let error as HandoffInboxError where error == .alreadyClaimed {
      forget([row.url])
      menuRows.removeAll { $0.id == row.id }
      rowErrors[row.id] = nil
    } catch { rowErrors[row.id] = error.localizedDescription }
  }

  func createMenu(from review: ChatMenuReviewModel) async {
    guard let folder, !review.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      review.items.contains(where: \.isKept), !workingIDs.contains(review.row.id) else { return }
    workingIDs.insert(review.row.id)
    defer { workingIDs.remove(review.row.id) }
    review.errorMessage = nil
    let menuID: Menu.ID
    do {
      let title = review.title
      let items = review.items
      let dayCount = review.dayCount
      let currentNow = now
      let generator = uuid
      let makeUUID: @Sendable () -> UUID = { generator() }
      menuID = try await database.write { db in
        try ChatMenuImport.create(title: title, dayCount: dayCount, items: items, in: db, now: currentNow, uuid: makeUUID)
      }
    } catch {
      // The sheet covers the inbox row, so a failed write is reported in the sheet.
      review.errorMessage = error.localizedDescription
      return
    }
    // The menu exists now. Close the review before claiming, so a failed claim can't invite a second Create Menu.
    menuReview = nil
    toastCenter?.postSuccess("Menu created.")
    onMenuSelected?(menuID)
    do {
      try await fileClient.claim(folder, review.row.url)
      forget([review.row.url])
      menuRows.removeAll { $0.id == review.row.id }
      rowErrors[review.row.id] = nil
    } catch let error as HandoffInboxError where error == .alreadyClaimed {
      forget([review.row.url])
      menuRows.removeAll { $0.id == review.row.id }
      rowErrors[review.row.id] = nil
    } catch {
      rowErrors[review.row.id] = "Menu created, but this item couldn't be cleared: \(error.localizedDescription) Discard it."
    }
  }

  func open(_ row: ChatAccessInbox.MenuDayRow) async {
    guard row.canOpen, row.downloadState == .current, !workingIDs.contains(row.id) else { return }
    workingIDs.insert(row.id)
    defer { workingIDs.remove(row.id) }
    do {
      let text = try await fileClient.read(row.url)
      guard let data = text.data(using: .utf8) else { throw ChatInboxOpenError.invalidEncoding }
      let envelope = try JSONDecoder().decode(ChatAccessStagedMenuDay.self, from: data)
      let plan = try await database.read { db in try ChatMenuDayImport.plan(envelope, in: db) }
      menuDayReview = ChatMenuDayReviewModel(row: row, plan: plan)
    } catch { rowErrors[row.id] = error.localizedDescription }
  }

  func applyMenuDay(from review: ChatMenuDayReviewModel) async {
    guard let folder, review.canApply, !workingIDs.contains(review.row.id) else { return }
    workingIDs.insert(review.row.id)
    defer { workingIDs.remove(review.row.id) }
    review.errorMessage = nil
    do {
      let plan = review.plan
      let keeping = review.keptIndices
      let currentNow = now
      let generator = uuid
      let makeUUID: @Sendable () -> UUID = { generator() }
      try await database.write { db in try ChatMenuDayImport.apply(plan, keeping: keeping, in: db, now: currentNow, uuid: makeUUID) }
    } catch {
      review.errorMessage = error.localizedDescription
      return
    }
    menuDayReview = nil
    toastCenter?.postSuccess("Day updated.")
    onMenuSelected?(review.plan.menuID)
    do {
      try await fileClient.claim(folder, review.row.url)
      forget([review.row.url])
      menuDayRows.removeAll { $0.id == review.row.id }
      rowErrors[review.row.id] = nil
    } catch let error as HandoffInboxError where error == .alreadyClaimed {
      forget([review.row.url])
      menuDayRows.removeAll { $0.id == review.row.id }
      rowErrors[review.row.id] = nil
    } catch {
      rowErrors[review.row.id] = "Day updated, but this item couldn't be cleared: \(error.localizedDescription) Discard it."
    }
  }

  func discard(_ row: ChatAccessInbox.MenuDayRow) async {
    guard let folder, !workingIDs.contains(row.id) else { return }
    workingIDs.insert(row.id)
    defer { workingIDs.remove(row.id) }
    do {
      try await fileClient.claim(folder, row.url)
      forget([row.url])
      menuDayRows.removeAll { $0.id == row.id }
      rowErrors[row.id] = nil
    } catch let error as HandoffInboxError where error == .alreadyClaimed {
      forget([row.url])
      menuDayRows.removeAll { $0.id == row.id }
      rowErrors[row.id] = nil
    } catch { rowErrors[row.id] = error.localizedDescription }
  }

  func open(_ row: ChatAccessInbox.PrepPlanRow) async {
    guard row.canOpen, row.downloadState == .current, !workingIDs.contains(row.id) else { return }
    workingIDs.insert(row.id); defer { workingIDs.remove(row.id) }
    do {
      let text = try await fileClient.read(row.url)
      guard let data = text.data(using: .utf8) else { throw ChatInboxOpenError.invalidEncoding }
      let envelope = try JSONDecoder().decode(ChatAccessStagedPrepPlan.self, from: data)
      let plan = try await database.read { db in try ChatPrepPlanImport.plan(envelope, in: db) }
      prepPlanReview = ChatPrepPlanReviewModel(row: row, plan: plan)
    } catch { rowErrors[row.id] = error.localizedDescription }
  }

  func applyPrepPlan(from review: ChatPrepPlanReviewModel) async {
    guard let folder, !workingIDs.contains(review.row.id) else { return }
    workingIDs.insert(review.row.id); defer { workingIDs.remove(review.row.id) }; review.errorMessage = nil
    do {
      let plan = review.plan, keeping = review.keptIndices, currentNow = now, generator = uuid
      let makeUUID: @Sendable () -> UUID = { generator() }
      try await database.write { db in try ChatPrepPlanImport.apply(plan, keeping: keeping, in: db, now: currentNow, uuid: makeUUID) }
    } catch { review.errorMessage = error.localizedDescription; return }
    prepPlanReview = nil; toastCenter?.postSuccess("Prep plan updated."); onMenuSelected?(review.plan.menuID)
    do { try await fileClient.claim(folder, review.row.url); forget([review.row.url]); prepPlanRows.removeAll { $0.id == review.row.id }; rowErrors[review.row.id] = nil }
    catch let error as HandoffInboxError where error == .alreadyClaimed { forget([review.row.url]); prepPlanRows.removeAll { $0.id == review.row.id }; rowErrors[review.row.id] = nil }
    catch { rowErrors[review.row.id] = "Prep plan updated, but this item couldn't be cleared: \(error.localizedDescription) Discard it." }
  }

  func discard(_ row: ChatAccessInbox.PrepPlanRow) async {
    guard let folder, !workingIDs.contains(row.id) else { return }
    workingIDs.insert(row.id); defer { workingIDs.remove(row.id) }
    do { try await fileClient.claim(folder, row.url); forget([row.url]); prepPlanRows.removeAll { $0.id == row.id }; rowErrors[row.id] = nil }
    catch let error as HandoffInboxError where error == .alreadyClaimed { forget([row.url]); prepPlanRows.removeAll { $0.id == row.id }; rowErrors[row.id] = nil }
    catch { rowErrors[row.id] = error.localizedDescription }
  }

  func copy(_ row: ChatAccessInbox.ReturnRow) async {
    guard row.downloadState == .current, !workingIDs.contains(row.id) else { return }
    workingIDs.insert(row.id)
    defer { workingIDs.remove(row.id) }
    do {
      UIPasteboard.general.string = try await fileClient.read(row.url)
      rowErrors[row.id] = nil
      toastCenter?.postSuccess("Return copied.")
    } catch {
      rowErrors[row.id] = error.localizedDescription
    }
  }

  private func claim(_ row: ChatAccessInbox.ReturnRow, in folder: ChatAccessFolder) async throws {
    for url in [row.url] + row.superseded {
      do { try await fileClient.claim(folder, url) }
      catch HandoffInboxError.alreadyClaimed { }
      forget([url])
    }
    metadataGeneration += 1
    returnRows.removeAll { $0.id == row.id }
    rowErrors[row.id] = nil
  }

  private func forget(_ urls: [URL]) {
    let ids = Set(urls.map(\.path))
    claimedIDs.formUnion(ids)
    latestSnapshots.removeAll { ids.contains($0.url.path) }
    metadataGeneration += 1
  }

  private func rebuildRows() {
    let snapshots = latestSnapshots.map { snapshot in
      if !snapshot.isCurrent { rowErrors[snapshot.url.path] = snapshot.downloadError }
      return ChatAccessInbox.MetadataSnapshot(url: snapshot.url, name: snapshot.name,
        isCurrent: snapshot.isCurrent, recipeName: recipeNamesByID[snapshot.url.path], menuTitle: menuTitlesByID[snapshot.url.path],
        menuDayMenuID: menuDayIDs[snapshot.url.path], menuDayOffset: menuDayOffsets[snapshot.url.path], prepPlanMenuID: prepPlanMenuIDs[snapshot.url.path])
    }
    updateRows(from: snapshots)
    metadataGeneration += 1
    let generation = metadataGeneration
    Task { await updateReturnRows(from: snapshots, generation: generation) }
    loadNames(for: snapshots)
  }

  func updateRows(from snapshots: [ChatAccessInbox.MetadataSnapshot]) {
    rows = ChatAccessInbox.rows(from: snapshots)
    groceryErrorRows = snapshots.compactMap { snapshot in
      guard groceryErrorIDs.contains(snapshot.url.path), snapshot.url.pathExtension == "ycgrocery", snapshot.isCurrent else { return nil }
      return ChatAccessInbox.Row(url: snapshot.url, name: "Grocery add couldn't be read", stagedAt: StagedHandoff(url: snapshot.url)?.stagedAt ?? now, downloadState: .current)
    }
    let visibleIDs = Set(snapshots.map { $0.url.path } + returnRows.map(\.id) + recipeReturnRows.map(\.id) + menuRows.map(\.id) + menuDayRows.map(\.id) + prepPlanRows.map(\.id))
    groceryErrorIDs.formIntersection(visibleIDs)
    rowErrors = rowErrors.filter { visibleIDs.contains($0.key) }
  }

  @ObservationIgnored private var groceryErrorIDs: Set<String> = []

  func updateReturnRows(from snapshots: [ChatAccessInbox.MetadataSnapshot], generation: Int? = nil) async {
    do {
      let ids = Set(snapshots.compactMap { snapshot -> UUID? in
        guard snapshot.url.pathExtension == "ycreturn", let staged = StagedHandoff(url: snapshot.url) else { return nil }
        return UUID(uuidString: staged.slug)
      })
      let handoffs = try await database.read { db in
        try ids.compactMap { try AIHandoffRepository.handoff(id: $0, in: db) }
      }
      guard generation == nil || generation == metadataGeneration else { return }
      let lookup = Dictionary(uniqueKeysWithValues: handoffs.map { ($0.id, $0) })
      returnRows = ChatAccessInbox.returnRows(from: snapshots) { lookup[$0] }
      let recipeIDs = Set(snapshots.compactMap { snapshot -> UUID? in
        guard snapshot.url.pathExtension == "ycrecipereturn", let staged = StagedHandoff(url: snapshot.url) else { return nil }
        return UUID(uuidString: staged.slug)
      })
      let recipes = try await database.read { db in try recipeIDs.compactMap { try Recipe.find($0).fetchOne(db) } }
      let recipeLookup = Dictionary(uniqueKeysWithValues: recipes.map { ($0.id, $0) })
      recipeReturnRows = ChatAccessInbox.recipeReturnRows(from: snapshots) { recipeLookup[$0] }
      menuRows = ChatAccessInbox.menuRows(from: snapshots.map {
        ChatAccessInbox.MetadataSnapshot(url: $0.url, name: $0.name, isCurrent: $0.isCurrent,
          recipeName: $0.recipeName, menuTitle: menuTitlesByID[$0.url.path])
      })
      let menuDayMetadata = snapshots.map { snapshot in
        ChatAccessInbox.MetadataSnapshot(url: snapshot.url, name: snapshot.name, isCurrent: snapshot.isCurrent,
          menuTitle: menuTitlesByID[snapshot.url.path], menuDayMenuID: menuDayIDs[snapshot.url.path],
          menuDayOffset: menuDayOffsets[snapshot.url.path])
      }
      let menuIDs = Set(menuDayMetadata.compactMap(\.menuDayMenuID))
      let menus = try await database.read { db in try menuIDs.compactMap { try Menu.find($0).fetchOne(db) } }
      let placements = try await database.read { db in try MenuPlacement.fetchAll(db).filter { menuIDs.contains($0.menuID) } }
      let menuLookup = Dictionary(uniqueKeysWithValues: menus.map { ($0.id, $0) })
      let placementsByID = Dictionary(grouping: placements, by: \.menuID)
      menuDayRows = ChatAccessInbox.menuDayRows(from: menuDayMetadata) { id, day in
        let menu = menuLookup[id]
        let placement = placementsByID[id]?.sorted { $0.startDate < $1.startDate }.first
        let date = menu.flatMap { _ in placement }.flatMap { MenuPlacementDay.date(for: day, from: $0) }
        return (menu != nil, date)
      }
      let prepMetadata = snapshots.map { snapshot in ChatAccessInbox.MetadataSnapshot(url: snapshot.url, name: snapshot.name, isCurrent: snapshot.isCurrent, menuTitle: menuTitlesByID[snapshot.url.path], prepPlanMenuID: prepPlanMenuIDs[snapshot.url.path]) }
      let prepIDs = Set(prepMetadata.compactMap(\.prepPlanMenuID))
      let prepMenus = try await database.read { db in try prepIDs.compactMap { try Menu.find($0).fetchOne(db) } }
      let availablePrepMenus = Set(prepMenus.map(\.id))
      prepPlanRows = ChatAccessInbox.prepPlanRows(from: prepMetadata) { availablePrepMenus.contains($0) }
      updateRows(from: snapshots)
    } catch {
      message = error.localizedDescription
    }
  }

  private func loadName(for url: URL, id: String) async {
    defer { nameReadsInProgress.remove(id) }
    do {
      let text = try await fileClient.read(url)
      nameReadIDs.insert(id)
      if url.pathExtension == "ycmenu" {
        if let name = ChatAccessInbox.menuTitle(from: text) { menuTitlesByID[id] = name }
      } else if url.pathExtension == "ycmenuday" {
        if let metadata = ChatAccessInbox.menuDayMetadata(from: text) {
          menuTitlesByID[id] = metadata.menuTitle
          menuDayIDs[id] = metadata.menuID
          menuDayOffsets[id] = metadata.dayOffset
        }
      } else if url.pathExtension == "ycprepplan" {
        if let metadata = ChatAccessInbox.prepPlanMetadata(from: text) {
          menuTitlesByID[id] = metadata.menuTitle
          prepPlanMenuIDs[id] = metadata.menuID
        }
      } else if let name = ChatAccessInbox.recipeName(from: text) {
        recipeNamesByID[id] = name
      }
      rebuildRows()
    } catch {
      // Keep the slug-derived label. A later metadata update can retry the coordinated read.
    }
  }

  @ObservationIgnored private var menuDayIDs: [String: UUID] = [:]
  @ObservationIgnored private var menuDayOffsets: [String: Int] = [:]
  @ObservationIgnored private var prepPlanMenuIDs: [String: UUID] = [:]

  private func resolveFolderIfNeeded() async throws -> ChatAccessFolder {
    if let folder { return folder }
    let folder = try await folderClient.resolveAndCreateInbox()
    self.folder = folder
    return folder
  }

  private func startWatcher(for folder: ChatAccessFolder) {
    if watcher == nil {
      let watcher = ChatInboxWatcher(folder: folder)
      self.watcher = watcher
      watcherTask = Task { [weak self] in
        for await snapshots in watcher.snapshots {
          guard let self else { return }
          self.receiveSnapshots(snapshots)
        }
      }
    }
    watcher?.start()
  }
}

extension ChatAccessInboxModel {
  func receiveSnapshots(_ snapshots: [ChatInboxSnapshot]) {
    claimedIDs.formIntersection(Set(snapshots.map { $0.url.path }))
    latestSnapshots = snapshots.filter { !claimedIDs.contains($0.url.path) }
    rebuildRows()
    Task { await applyStagedGroceryAdds(in: snapshots) }
  }
}

private extension ChatAccessInboxModel {
  func loadNames(for snapshots: [ChatAccessInbox.MetadataSnapshot]) {
    for snapshot in snapshots where snapshot.isCurrent && ["json", "ycmenu", "ycmenuday", "ycprepplan"].contains(snapshot.url.pathExtension) {
      let id = snapshot.url.path
      guard !nameReadIDs.contains(id), nameReadsInProgress.insert(id).inserted else { continue }
      Task { await loadName(for: snapshot.url, id: id) }
    }
  }

  func applyStagedGroceryAdds(in snapshots: [ChatInboxSnapshot]) async {
    guard let folder else { return }
    for snapshot in snapshots where snapshot.url.pathExtension == "ycgrocery" && snapshot.isCurrent {
      let id = snapshot.url.path
      // A file that couldn't be read waits for Discard; reading it again on every snapshot changes nothing.
      guard !claimedIDs.contains(id), !workingIDs.contains(id), !groceryErrorIDs.contains(id) else { continue }
      workingIDs.insert(id)
      defer { workingIDs.remove(id) }
      do {
        let text = try await fileClient.read(snapshot.url)
        let envelope = try JSONDecoder().decode(ChatAccessStagedGroceryAdd.self, from: Data(text.utf8))
        let appliedAt = now
        let makeUUID = uuid
        let result = try await database.write { db in
          try ChatGroceryAddImport.apply(envelope, file: snapshot.url.lastPathComponent, in: db, now: appliedAt, uuid: { makeUUID() })
        }
        do {
          try await fileClient.claim(folder, snapshot.url)
        } catch let error as HandoffInboxError where error == .alreadyClaimed {
          forget([snapshot.url])
          continue
        }
        forget([snapshot.url])
        groceryErrorRows.removeAll { $0.id == id }
        if let message = result.toastMessage { toastCenter?.postSuccess(message) }
      } catch is DecodingError {
        groceryErrorIDs.insert(id)
        rebuildRows()
      } catch is ChatAccessStagedEnvelopeError {
        groceryErrorIDs.insert(id)
        rebuildRows()
      } catch is ChatGroceryAddImport.Error {
        groceryErrorIDs.insert(id)
        rebuildRows()
      } catch {
        // A failed write or file operation leaves the staged file unclaimed for the next snapshot.
      }
    }
  }
}

private enum ChatInboxOpenError: LocalizedError {
  case invalidEncoding
  case unexpectedRecipeReturn

  var errorDescription: String? {
    switch self {
    case .invalidEncoding: "The staged item is not valid UTF-8."
    case .unexpectedRecipeReturn: "The recipe return produced an unsupported review."
    }
  }
}
