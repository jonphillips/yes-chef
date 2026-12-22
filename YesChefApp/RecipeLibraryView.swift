import CloudSyncKit
import Dependencies
import SwiftUI
import SwiftUINavigation
import UIKit
import UniformTypeIdentifiers
import WebExtractorKit
import WebKit
import YesChefCore

struct AppContainer: View {
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.scenePhase) private var scenePhase
  @Environment(SyncActivityRecorder.self) private var syncActivityRecorder
  @Dependency(\.createRecipeCoordinator) private var createRecipeCoordinator
  @State private var toastCenter: AppToastCenter
  @State private var cookbookCopyModel: CookbookCopyModel
  @State private var cookbookLibraryModel: CookbookLibraryModel
  @State private var cookbookPublishModel = CookbookPublishModel()
  @State private var recipeModel = RecipeLibraryModel()
  @State private var powerBrowserModel: PowerBrowserModel
  @State private var lensesModel: LensesModel
  @State private var createRecipeModel = CreateRecipeModel()
  @State private var chatAccessInboxModel: ChatAccessInboxModel
  @State private var chatAccessExportModel = ChatAccessExportModel()
  @State private var automaticBackupModel = AutomaticBackupModel(
    backup: YesChefCloudSync.databaseBackupConfiguration,
    configuration: YesChefCloudSync.automaticBackupConfiguration
  )
  @State private var workbenchModel = WorkbenchLibraryModel()
  @State private var browserModel = BrowserModel()
  @State private var mealCalendarModel: MealCalendarModel
  @State private var menuModel: MenuLibraryModel
  @State private var groceryModel: GroceryLibraryModel
  @State private var selectedSection: AppSection? = .recipes
  @State private var selectedSettingsPane: SettingsPane? = .categories
  @State private var presentedRecipe: RecipeDetailPresentation?
  @State private var presentedCookSession: CookSessionPresentation?
  @State private var presentedTodayPrep: TodayPrepPresentation?
  @State private var hasNestedHandoffReviewHostClaim = false

  init() {
    let toastCenter = AppToastCenter()
    let cookbookCopyModel = CookbookCopyModel()
    cookbookCopyModel.toastCenter = toastCenter
    let cookbookLibraryModel = CookbookLibraryModel()
    let powerBrowserModel = PowerBrowserModel()
    let lensesModel = LensesModel(browser: powerBrowserModel)
    let inboxModel = ChatAccessInboxModel()
    inboxModel.toastCenter = toastCenter
    let mealCalendarModel = MealCalendarModel(toastCenter: toastCenter)
    let groceryModel = GroceryLibraryModel(toastCenter: toastCenter)
    let menuModel = MenuLibraryModel(toastCenter: toastCenter)
    // Both surfaces route into the root-owned grocery sheet without either feature model holding the other.
    mealCalendarModel.onAddDayToGroceries = { [weak groceryModel] date in
      groceryModel?.selectCalendarRangeButtonTapped(from: date, to: date)
    }
    menuModel.onAddMenuDayToGroceries = { [weak groceryModel] menuID, dayOffset in
      groceryModel?.selectMenuDayButtonTapped(menuID: menuID, dayOffset: dayOffset)
    }
    _toastCenter = State(wrappedValue: toastCenter)
    _cookbookCopyModel = State(wrappedValue: cookbookCopyModel)
    _cookbookLibraryModel = State(wrappedValue: cookbookLibraryModel)
    _powerBrowserModel = State(wrappedValue: powerBrowserModel)
    _lensesModel = State(wrappedValue: lensesModel)
    _chatAccessInboxModel = State(wrappedValue: inboxModel)
    _mealCalendarModel = State(wrappedValue: mealCalendarModel)
    _menuModel = State(wrappedValue: menuModel)
    _groceryModel = State(wrappedValue: groceryModel)
  }

  var body: some View {
    @Bindable var recipeModel = recipeModel
    @Bindable var workbenchModel = workbenchModel
    @Bindable var mealCalendarModel = mealCalendarModel
    @Bindable var menuModel = menuModel
    @Bindable var groceryModel = groceryModel

    makeAppMainLayout(
      recipeModel: recipeModel,
      workbenchModel: workbenchModel,
      mealCalendarModel: mealCalendarModel,
      menuModel: menuModel,
      groceryModel: groceryModel
    )
    .onAppear {
      chatAccessInboxModel.onCreateRecipeSelected = { selectedSection = .createRecipe }
      chatAccessInboxModel.onMenuSelected = { menuID in
        menuModel.selectMenu(menuID)
        selectedSection = .menus
      }
    }
    .task { await appStarted() }
    .onChange(of: scenePhase) { _, phase in if phase == .active { appBecameActive() } }
    .onChange(of: cookbookLibraryModel.acceptedZoneOwnerName) { _, _ in openAcceptedCookbookIfReady() }
    .onChange(of: cookbookLibraryModel.contexts.map(\.zoneOwnerName)) { _, _ in openAcceptedCookbookIfReady() }
    .modifier(CookbookAcceptanceAlert(model: cookbookLibraryModel))
    .fullScreenCover(item: $presentedRecipe) { presentation in
      RecipeFullScreenCover(
        presentation: presentation,
        cookbookLibraryModel: cookbookLibraryModel,
        recipeModel: recipeModel,
        mealCalendarModel: mealCalendarModel,
        groceryModel: groceryModel,
        cookbookCopyModel: cookbookCopyModel,
        toastCenter: toastCenter,
        onRecipeSelected: { presentedRecipe = $0 }
      )
    }
    .fullScreenCover(item: $presentedCookSession) { presentation in
      CookSessionFullScreenCover(
        presentation: presentation,
        recipeModel: recipeModel,
        mealCalendarModel: mealCalendarModel,
        groceryModel: groceryModel,
        toastCenter: toastCenter
      )
    }
    .fullScreenCover(item: $presentedTodayPrep) { presentation in
      TodayPrepFullScreenCover(
        presentation: presentation,
        recipeModel: recipeModel,
        mealCalendarModel: mealCalendarModel,
        groceryModel: groceryModel,
        toastCenter: toastCenter
      )
    }
    .mealCalendarItemEditorDestination(
      mealCalendarModel: mealCalendarModel,
      isPresentationEnabled: presentedRecipe == nil && presentedCookSession == nil && presentedTodayPrep == nil
    )
    .sheet(isPresented: $menuModel.destination.addMenu) {
      NavigationStack {
        MenuEditorView(model: menuModel)
      }
    }
    .sheet(item: $menuModel.destination.addItem, id: \.self) { context in
      NavigationStack {
        MenuItemEditorView(model: menuModel, context: context)
      }
    }
    .menuEditDestination(model: menuModel)
    .groceryDestinations(
      groceryModel: groceryModel,
      mealCalendarModel: mealCalendarModel,
      isPresentationEnabled: presentedRecipe == nil && presentedCookSession == nil && presentedTodayPrep == nil
    )
    .recipeDetailDestinations(
      recipeModel: recipeModel,
      isPresentationEnabled: presentedRecipe == nil && presentedCookSession == nil && presentedTodayPrep == nil
    )
    .handoffReviewDestinations(
      isPresentationEnabled: presentedRecipe == nil && presentedCookSession == nil && presentedTodayPrep == nil
        && recipeModel.destination.workbench == nil && !hasNestedHandoffReviewHostClaim
    )
    .sheet(isPresented: $recipeModel.destination.captureRecipe) {
      NavigationStack {
        RecipeCaptureView(libraryModel: recipeModel, model: recipeModel.captureModel)
      }
    }
    .sheet(isPresented: $recipeModel.destination.importReview) {
      NavigationStack {
        PaprikaImportReviewView(libraryModel: recipeModel, model: recipeModel.importModel)
      }
    }
    .sheet(isPresented: $recipeModel.destination.filterRecipes) {
      NavigationStack {
        RecipeFilterView(model: recipeModel)
      }
    }
    .sheet(item: $recipeModel.destination.workbench) { presentation in
      NavigationStack {
        WorkbenchDetailView(
          workbenchID: presentation.workbenchID,
          onRecipeSelected: { recipePresentation in
            presentedRecipe = recipePresentation
          }
        )
      }
      .workbenchHandoffReviewHost()
    }
    .sheet(isPresented: $workbenchModel.destination.addWorkbench) {
      NavigationStack {
        WorkbenchEditorView(model: workbenchModel)
      }
    }
    .task(id: createRecipeCoordinator.stagedText) {
      guard createRecipeCoordinator.stagedText != nil else { return }
      selectedSection = .createRecipe
      await createRecipeCoordinator.applyStagedText(to: createRecipeModel)
    }
    .task {
      await chatAccessInboxModel.prepare()
    }
    .task {
      await createRecipeCoordinator.reconcilePersistedReferralAfterLaunch()
    }
    .onOpenURL { url in
      Task { await receiveFindReferral(from: url) }
    }
    .onChange(of: selectedSection) { oldSection, newSection in
      guard oldSection == .createRecipe, newSection != .createRecipe else { return }
      Task { await createRecipeCoordinator.abandonOutstandingReferral() }
    }
    .onPreferenceChange(HandoffReviewHostClaimKey.self) { hasNestedHandoffReviewHostClaim = $0 }
    .onChange(of: scenePhase) { _, phase in
      Task { await syncActivityRecorder.scenePhaseChanged(isForeground: phase == .active) }
      if phase == .background {
        // Start the background task before the scene callback returns.
        Task.immediate { await chatAccessExportModel.appDidEnterBackground() }
      } else if phase == .active {
        Task {
          await chatAccessInboxModel.prepare()
          await automaticBackupModel.runIfDue()
        }
      }
    }
    .confirmationDialog(
      "Remove Meal Plan Item?",
      item: $mealCalendarModel.destination.deleteItem,
      titleVisibility: .visible
    ) { itemID in
      Button("Remove", role: .destructive) {
        mealCalendarModel.confirmDeleteItemButtonTapped(itemID: itemID)
      }
      Button("Cancel", role: .cancel) {}
    } message: { itemID in
      Text("Remove \(mealCalendarModel.title(for: itemID)) from your meal calendar?")
    }
    .confirmationDialog(
      "Delete Menu?",
      item: $menuModel.destination.deleteMenu,
      titleVisibility: .visible
    ) { context in
      Button("Delete Menu", role: .destructive) {
        menuModel.confirmDeleteMenuButtonTapped(context)
      }
      Button("Cancel", role: .cancel) {}
    } message: { context in
      Text(deleteMenuMessage(context))
    }
    .confirmationDialog(
      "Delete Workbench?",
      item: $workbenchModel.destination.deleteWorkbench,
      titleVisibility: .visible
    ) { context in
      Button("Delete Workbench", role: .destructive) {
        workbenchModel.confirmDeleteWorkbenchButtonTapped(context)
      }
      Button("Cancel", role: .cancel) {}
    } message: { context in
      Text(deleteWorkbenchMessage(context))
    }
    .confirmationDialog(
      "Remove Dish?",
      item: $menuModel.destination.deleteItem,
      titleVisibility: .visible
    ) { context in
      Button("Remove Dish", role: .destructive) {
        menuModel.confirmDeleteMenuItemButtonTapped(context)
      }
      Button("Cancel", role: .cancel) {}
    } message: { context in
      Text("Remove \(context.title) from this menu?")
    }
    .confirmationDialog(
      "Remove Menu from Calendar?",
      item: $menuModel.destination.deletePlacement,
      titleVisibility: .visible
    ) { context in
      Button("Remove from Calendar", role: .destructive) {
        menuModel.confirmDeletePlacementButtonTapped(context)
      }
      Button("Cancel", role: .cancel) {}
    } message: { context in
      Text("Remove \(context.menuTitle) from \(context.startDate.formatted(.dateTime.month(.wide).day().year()))?")
    }
    .confirmationDialog(
      "Bring Calendar Items into \(menuModel.bringInPresentation?.menuTitle ?? "Menu")?",
      item: $menuModel.destination.bringIn,
      titleVisibility: .visible
    ) { presentation in
      Button("Bring In") {
        menuModel.confirmBringIn(presentation)
      }
      Button("Not Now", role: .cancel) {}
    } message: { presentation in
      Text(presentation.message)
    }
    .alert("Import Complete", item: $recipeModel.destination.importSummary) { summary in
      if summary.canUndo {
        Button("Undo Import", role: .destructive) {
          Task {
            await recipeModel.undoPaprikaImportButtonTapped(summary)
          }
        }
      }
      Button("OK") {}
    } message: { summary in
      Text(summary.message)
    }
    .alert("Backup Supplement Complete", item: $recipeModel.destination.backupSupplementSummary) { _ in
      Button("OK") {}
    } message: { summary in
      Text(summary.message)
    }
    .alert("Capture Complete", item: $recipeModel.destination.captureSummary) { _ in
      Button("OK") {}
    } message: { summary in
      Text(summary.message)
    }
    .alert("Something Went Wrong", isPresented: $recipeModel.isShowingError) {
      Button("OK") {}
    } message: {
      Text(recipeModel.errorMessage ?? "")
    }
    .alert("Workbenches Error", isPresented: $workbenchModel.isShowingError) {
      Button("OK") {}
    } message: {
      Text(workbenchModel.errorMessage ?? "")
    }
    .alert("Meal Calendar Error", isPresented: $mealCalendarModel.isShowingError) {
      Button("OK") {}
    } message: {
      Text(mealCalendarModel.errorMessage ?? "")
    }
    .alert("Menus Error", isPresented: $menuModel.isShowingError) {
      Button("OK") {}
    } message: {
      Text(menuModel.errorMessage ?? "")
    }
    .alert("Groceries Error", isPresented: $groceryModel.isShowingError) {
      Button("OK") {}
    } message: {
      Text(groceryModel.errorMessage ?? "")
    }
    .fileImporter(
      isPresented: $recipeModel.isPresentingPaprikaImporter,
      allowedContentTypes: [.zip]
    ) { result in
      Task {
        await recipeModel.paprikaExportSelected(result)
      }
    }
    .fileImporter(
      isPresented: $recipeModel.isPresentingPaprikaBackupSupplementer,
      allowedContentTypes: [.paprikaRecipes]
    ) { result in
      Task {
        await recipeModel.paprikaBackupSelected(result)
      }
    }
    .overlay {
      if recipeModel.isImporting {
        ZStack {
          Rectangle()
            .fill(.background.opacity(0.65))
          ProgressView(recipeModel.importActivityTitle)
            .controlSize(.large)
        }
      }
    }
    .overlay(alignment: .top) {
      AppToastOverlay(toastCenter: toastCenter, onAction: { action in
        if case let .openRecipe(recipeID) = action {
          presentedRecipe = RecipeDetailPresentation(recipeID: recipeID, scope: .mine)
        }
      })
        .ignoresSafeArea(.keyboard)
    }
    .sensoryFeedback(.success, trigger: toastCenter.feedbackTrigger)
    .externalDatabaseChangeReload(
      recipeModel: recipeModel,
      workbenchModel: workbenchModel,
      browserModel: browserModel,
      mealCalendarModel: mealCalendarModel,
      menuModel: menuModel,
      groceryModel: groceryModel
    )
  }

  private func makeAppMainLayout(
    recipeModel: RecipeLibraryModel,
    workbenchModel: WorkbenchLibraryModel,
    mealCalendarModel: MealCalendarModel,
    menuModel: MenuLibraryModel,
    groceryModel: GroceryLibraryModel
  ) -> AppMainLayout {
    AppMainLayout(
      horizontalSizeClass: horizontalSizeClass, recipeModel: recipeModel, powerBrowserModel: powerBrowserModel,
      lensesModel: lensesModel,
      workbenchModel: workbenchModel, browserModel: browserModel, mealCalendarModel: mealCalendarModel,
      menuModel: menuModel, groceryModel: groceryModel, cookbookLibraryModel: cookbookLibraryModel,
      cookbookPublishModel: cookbookPublishModel, cookbookCopyModel: cookbookCopyModel,
      createRecipeModel: createRecipeModel, chatAccessInboxModel: chatAccessInboxModel,
      chatAccessExportModel: chatAccessExportModel, automaticBackupModel: automaticBackupModel,
      selectedSection: $selectedSection, selectedSettingsPane: $selectedSettingsPane,
      onBrowserCapture: browserCaptureButtonTapped,
      onRecipeSelected: { presentation in presentedRecipe = presentation },
      onCookSessionRequested: { presentation in presentedCookSession = presentation },
      onTodayPrepRequested: { presentation in presentedTodayPrep = presentation },
      onRecipeCreated: recipeCreated,
      onBrowseAll: { query in
        powerBrowserModel.query = query
        selectedSection = .powerBrowser
      }
    )
  }

  private func appStarted() async {
    cookbookLibraryModel.start()
    cookbookPublishModel.start()
    await syncActivityRecorder.scenePhaseChanged(isForeground: scenePhase == .active)
    if scenePhase == .active { await automaticBackupModel.runIfDue() }
  }

  private func appBecameActive() {
    cookbookPublishModel.sceneBecameActive()
    cookbookLibraryModel.sceneBecameActive()
    Task {
      for context in cookbookLibraryModel.contexts {
        await cookbookCopyModel.refreshCopyStatus(context: context)
      }
    }
  }

  private func openAcceptedCookbookIfReady() {
    if cookbookLibraryModel.selectAcceptedCookbookIfReady() {
      selectedSection = .cookbooks
    }
  }

  private func receiveFindReferral(from url: URL) async {
    guard let referralID = FindReferralDoor.referralID(from: url) else {
      AppLog.handoff.info("Ignoring unrecognized Yes Chef URL door")
      return
    }
    guard let container = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: "group.com.jonphillips.cockpit-yeschef"
    ) else {
      AppLog.handoff.error("Find referral shared container is unavailable")
      return
    }
    let mailbox = FindReferralMailbox(rootURL: container)
    do {
      guard try await createRecipeCoordinator.receiveReferral(id: referralID, from: mailbox) else {
        AppLog.handoff.error("Find referral message is missing")
        return
      }
    } catch {
      AppLog.handoff.error("Find referral message could not be consumed: \(String(describing: error), privacy: .public)")
    }
  }

  /// A Create Recipe save lands the cook on the recipe they just made (Jon's call): select it in the
  /// library and switch to Recipes. The Create Recipe session is finished, so its in-memory model is
  /// replaced with a fresh one for the next visit.
  @MainActor private func recipeCreated(_ recipeID: Recipe.ID) {
    recipeModel.selectedRecipeID = recipeID
    createRecipeModel = CreateRecipeModel()
    selectedSection = .recipes
  }

  @MainActor private func browserCaptureButtonTapped(page: WebPage) async {
    let outcome = await browserModel.captureButtonTapped(page: page) { html, url in
      await recipeModel.captureModel.ingestBrowserCapture(html: html, sourceURL: url)
    }
    if outcome == .extracted {
      let readerFeedbackComments = browserModel.takeReaderFeedbackDraft()
      recipeModel.captureModel.stageReaderFeedback(tips: [], comments: readerFeedbackComments)
      recipeModel.destination = .captureRecipe
    }
  }
}

private struct RecipeFullScreenCover: View {
  @Environment(\.dismiss) private var dismiss
  let presentation: RecipeDetailPresentation
  let cookbookLibraryModel: CookbookLibraryModel
  let recipeModel: RecipeLibraryModel
  let mealCalendarModel: MealCalendarModel
  let groceryModel: GroceryLibraryModel
  let cookbookCopyModel: CookbookCopyModel
  let toastCenter: AppToastCenter
  let onRecipeSelected: (RecipeDetailPresentation) -> Void

  var body: some View {
    NavigationStack {
      detailView
        .id(presentation.id)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Done") {
            dismiss()
          }
        }
      }
    }
    .overlay(alignment: .top) {
      AppToastOverlay(toastCenter: toastCenter)
        .ignoresSafeArea(.keyboard)
    }
    .sensoryFeedback(.success, trigger: toastCenter.feedbackTrigger)
    .mealCalendarItemEditorDestination(mealCalendarModel: mealCalendarModel)
    .groceryDestinations(
      groceryModel: groceryModel,
      mealCalendarModel: mealCalendarModel
    )
    .recipeDetailDestinations(recipeModel: recipeModel)
  }

  @ViewBuilder private var detailView: some View {
    let route: (RecipeDetailPresentation) -> Void = onRecipeSelected
    switch presentation.scope {
    case .mine:
      makeDetailView(onRecipeSelected: route)
    case let .cookbook(context):
      withDependencies {
        $0.defaultDatabase = context.mirror.database
      } operation: {
        makeDetailView(onRecipeSelected: route)
          .environment(\.recipeImageDatabase, context.mirror.database)
          .environment(\.cookbookDisplayImageLoader, cookbookDisplayImageLoader(
            fetchClient: cookbookLibraryModel.fetchClient, mirror: context.mirror, zoneOwnerName: context.zoneOwnerName
          ))
      }
    }
  }

  private func makeDetailView(
    onRecipeSelected: @escaping (RecipeDetailPresentation) -> Void
  ) -> some View {
    RecipeDetailView(
      recipeID: presentation.recipeID,
      scaleContext: presentation.scaleContext,
      workbenchID: presentation.workbenchID,
      includingArchivedRecipe: presentation.includingArchivedRecipe,
      scope: presentation.scope,
      libraryModel: recipeModel,
      mealCalendarModel: mealCalendarModel,
      groceryModel: groceryModel,
      cookbookCopyModel: cookbookCopyModel,
      hostsHandoffReviews: true,
      onRecipeSelected: onRecipeSelected
    )
  }
}

private struct CookSessionFullScreenCover: View {
  @Environment(\.dismiss) private var dismiss
  let presentation: CookSessionPresentation
  let recipeModel: RecipeLibraryModel
  let mealCalendarModel: MealCalendarModel
  let groceryModel: GroceryLibraryModel
  let toastCenter: AppToastCenter
  @State private var hasNestedHandoffReviewHostClaim = false

  var body: some View {
    NavigationStack {
      CookSessionView(
        presentation: presentation,
        recipeModel: recipeModel,
        mealCalendarModel: mealCalendarModel,
        groceryModel: groceryModel
      )
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close") {
            dismiss()
          }
        }
      }
    }
    .overlay(alignment: .top) {
      AppToastOverlay(toastCenter: toastCenter)
        .ignoresSafeArea(.keyboard)
    }
    .sensoryFeedback(.success, trigger: toastCenter.feedbackTrigger)
    .mealCalendarItemEditorDestination(mealCalendarModel: mealCalendarModel)
    .groceryDestinations(
      groceryModel: groceryModel,
      mealCalendarModel: mealCalendarModel
    )
    .recipeDetailDestinations(recipeModel: recipeModel)
    .onPreferenceChange(HandoffReviewHostClaimKey.self) { hasNestedHandoffReviewHostClaim = $0 }
    .handoffReviewDestinations(isPresentationEnabled: !hasNestedHandoffReviewHostClaim)
  }
}

struct RecipeListView: View {
  @AppStorage("RecipeList.rowDensity") private var rowDensityRawValue = RecipeListRowDensity.rich.rawValue
  @AppStorage("RecipeList.showsSourceMetadata") private var showsSourceMetadata = true
  @AppStorage("RecipeList.showsCategoryMetadata") private var showsCategoryMetadata = true
  @State private var isRecipeListScrolled = false

  let model: RecipeLibraryModel
  let onArchivedRecipesRequested: () -> Void

  var body: some View {
    @Bindable var model = model
    let viewOptions = RecipeListViewOptions(
      density: RecipeListRowDensity(rawValue: rowDensityRawValue) ?? .rich,
      showsSourceMetadata: showsSourceMetadata,
      showsCategoryMetadata: showsCategoryMetadata
    )

    Group {
      if model.isSelectingWorkbenchRecipes {
        List(selection: $model.selectedWorkbenchRecipeIDs) {
          ForEach(model.visibleRecipeRows) { row in
            RecipeListRow(row: row, options: viewOptions)
              .tag(row.recipe.id)
          }
        }
        .environment(\.editMode, .constant(.active))
      } else {
        ScrollViewReader { proxy in
          List(selection: $model.selectedRecipeID) {
            ForEach(model.visibleRecipeRows) { row in
              RecipeListRow(row: row, options: viewOptions)
                .tag(row.recipe.id)
                .swipeActions {
                  if model.scope == .mine {
                    Button {
                      model.deleteButtonTapped(recipeID: row.recipe.id)
                    } label: {
                      Label("Archive", systemImage: "archivebox")
                    }
                    .tint(.red)
                    // Keep the row until confirmation; destructive can invalidate the List update.
                    Button {
                      model.deleteArchivedRecipeButtonTapped(recipeID: row.recipe.id)
                    } label: {
                      Label("Delete…", symbol: .delete)
                    }
                    .tint(.red)
                  }
                }
            }
          }
          .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y > 24
          } action: { _, isScrolled in
            isRecipeListScrolled = isScrolled
          }
          .overlay(alignment: .bottomTrailing) {
            if isRecipeListScrolled {
              Button {
                guard let topID = model.visibleRecipeRows.first?.id else { return }
                withAnimation {
                  proxy.scrollTo(topID, anchor: .top)
                }
              } label: {
                Image(systemName: "chevron.up")
              }
              .buttonStyle(.borderedProminent)
              .controlSize(.large)
              .clipShape(Circle())
              .accessibilityLabel("Scroll to top")
              .padding()
              .transition(.scale.combined(with: .opacity))
            }
          }
        }
      }
    }
    .navigationTitle(model.scope.recipeListTitle)
    .toolbar(removing: .sidebarToggle)
    .searchable(
      text: $model.searchText,
      placement: .navigationBarDrawer(displayMode: .always),
      prompt: "Search recipes"
    )
    .safeAreaInset(edge: .top, spacing: 0) {
      RecipeListStatusBar(model: model)
    }
    .toolbar {
      ToolbarItemGroup(placement: .primaryAction) {
        Button {
          model.filterButtonTapped()
        } label: {
          Label(
            "Filter Recipes",
            systemImage: model.hasActiveFilters
              ? "line.3.horizontal.decrease.circle.fill"
              : "line.3.horizontal.decrease.circle"
          )
        }
        .disabled(model.isImporting)
        RecipeSortMenu(model: model)
        RecipeListViewOptionsMenu(
          rowDensityRawValue: $rowDensityRawValue,
          showsSourceMetadata: $showsSourceMetadata,
          showsCategoryMetadata: $showsCategoryMetadata
        )
        if model.scope == .mine, model.isSelectingWorkbenchRecipes {
          Button {
            model.cancelWorkbenchSelectionButtonTapped()
          } label: {
            Label("Cancel", systemImage: "xmark")
          }
          Button {
            model.workbenchTheseButtonTapped()
          } label: {
            Label("Workbench These", symbol: .workbench)
          }
          .disabled(model.selectedWorkbenchRecipeIDs.isEmpty)
        } else if model.scope == .mine {
          Button {
            model.workbenchSelectionButtonTapped()
          } label: {
            Label("Workbench These", symbol: .workbench)
          }
          .disabled(model.isImporting)
        }
      }
      if model.scope == .mine {
        ToolbarItem(placement: .secondaryAction) {
          Button {
            onArchivedRecipesRequested()
          } label: {
            Label("Archived Recipes", systemImage: "archivebox")
          }
        }
      }
    }
  }
}

struct ArchivedRecipesView: View {
  let model: RecipeLibraryModel

  var body: some View {
    // The empty state is an `.overlay`, never a branch *inside* the List. Deleting the last row
    // would otherwise swap the List's single child from a ForEach to a ContentUnavailableView in one
    // update, and SwiftUI's collection-view coordinator raises an invalid-batch-update exception —
    // a hard crash *after* the delete already committed. Keep the ForEach unconditional so the List
    // only ever goes from 1 row to 0.
    List {
      ForEach(model.archivedRecipeRows) { row in
        ArchivedRecipeRow(model: model, row: row)
          .swipeActions(edge: .leading) {
            Button {
              model.restoreArchivedRecipeButtonTapped(recipeID: row.recipe.id)
            } label: {
              Label("Restore", systemImage: "arrow.uturn.backward")
            }
            .tint(.green)
          }
          .swipeActions {
            Button {
              model.deleteArchivedRecipeButtonTapped(recipeID: row.recipe.id)
            } label: {
              Label("Delete Permanently", symbol: .delete)
            }
            .tint(.red)
          }
      }
    }
    .overlay {
      if model.archivedRecipeRows.isEmpty {
        ContentUnavailableView("No Archived Recipes", systemImage: "archivebox")
      }
    }
    .navigationTitle("Archived Recipes")
  }
}

private struct ArchivedRecipeRow: View {
  let model: RecipeLibraryModel
  let row: RecipeListRowData

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(row.recipe.title)
        .font(.headline)
      Text("Archived \(row.recipe.dateModified, format: .dateTime.month(.abbreviated).day().year())")
        .font(.subheadline)
        .foregroundStyle(.secondary)
      if let source = row.source?.name ?? row.source?.publicationName {
        Text(source)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .contextMenu {
      Button {
        model.restoreArchivedRecipeButtonTapped(recipeID: row.recipe.id)
      } label: {
        Label("Restore", systemImage: "arrow.uturn.backward")
      }
      Button(role: .destructive) {
        model.deleteArchivedRecipeButtonTapped(recipeID: row.recipe.id)
      } label: {
        Label("Delete Permanently", symbol: .delete)
      }
    }
  }
}

private extension UTType {
  static var paprikaRecipes: UTType {
    UTType(filenameExtension: "paprikarecipes") ?? .data
  }
}

private struct RecipeSortMenu: View {
  let model: RecipeLibraryModel

  var body: some View {
    @Bindable var model = model

    Menu {
      Picker("Sort Recipes", selection: $model.sortOrder) {
        ForEach(RecipeListSort.allCases) { sort in
          Text(sort.title)
            .tag(sort)
        }
      }
    } label: {
      Label("Sort Recipes", systemImage: "arrow.up.arrow.down")
    }
    .disabled(model.isImporting)
  }
}

struct RecipeFilterView: View {
  let model: RecipeLibraryModel

  var body: some View {
    @Bindable var model = model

    Form {
      Section {
        Picker("Library", selection: $model.libraryScope) {
          ForEach(RecipeLibraryScope.allCases) { scope in
            Text(scope.title)
              .tag(scope)
          }
        }
        .pickerStyle(.segmented)
        Toggle("Favorites", isOn: $model.showsFavoritesOnly)
        Toggle("With Photos", isOn: $model.showsPhotosOnly)
      }

      Section {
        if model.categoryFilterOptions.isEmpty {
          Text("No categories yet")
            .foregroundStyle(.secondary)
        } else {
          NavigationLink {
            RecipeCategoryFilterPickerView(model: model)
          } label: {
            StackedFormField(title: "Categories") {
              Text(model.selectedCategoryFilterSummary)
                .foregroundStyle(model.selectedCategoryNames.isEmpty ? .secondary : .primary)
                .lineLimit(3)
            }
          }
        }
      } header: {
        Text("Categories")
      } footer: {
        if !model.selectedCategoryNames.isEmpty {
          Text("Recipes must match all selected categories. Parent categories include descendants.")
        }
      }

      Section {
        RecipeStringFilterNavigationRow(
          title: "Sources",
          emptyTitle: "No sources",
          summary: model.selectedSourceFilterSummary,
          symbol: .source,
          isDefaultSelection: model.selectedSourceNames.isEmpty,
          options: model.sourceFilterOptions
        ) {
          RecipeStringFilterPickerView(
            title: "Sources",
            options: model.sourceFilterOptions,
            popularOptions: model.popularSourceFilterOptions,
            remainingOptions: model.remainingSourceFilterOptions,
            countsByOption: model.sourceFilterCountsByName,
            selectedValues: model.selectedSourceNames,
            symbol: .source
          ) { sourceName in
            model.sourceFilterButtonTapped(sourceName)
          }
        }

        RecipeStringFilterNavigationRow(
          title: "Authors",
          emptyTitle: "No authors",
          summary: model.selectedAuthorFilterSummary,
          symbol: AppSymbol("person.text.rectangle"),
          isDefaultSelection: model.selectedAuthorNames.isEmpty,
          options: model.authorFilterOptions
        ) {
          RecipeStringFilterPickerView(
            title: "Authors",
            options: model.authorFilterOptions,
            popularOptions: model.popularAuthorFilterOptions,
            remainingOptions: model.remainingAuthorFilterOptions,
            countsByOption: model.authorFilterCountsByName,
            selectedValues: model.selectedAuthorNames,
            symbol: AppSymbol("person.text.rectangle")
          ) { authorName in
            model.authorFilterButtonTapped(authorName)
          }
        }
      } header: {
        Text("Source")
      } footer: {
        if !model.selectedSourceNames.isEmpty || !model.selectedAuthorNames.isEmpty {
          Text("Recipes may match any selected source and any selected author.")
        }
      }
    }
    .navigationTitle("Filters")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Clear") {
          model.clearFiltersButtonTapped()
        }
        .disabled(!model.hasActiveFilters)
      }
      ToolbarItem(placement: .confirmationAction) {
        Button("Done") {
          model.doneFilteringButtonTapped()
        }
      }
    }
    .presentationDetents([.medium, .large])
  }
}
