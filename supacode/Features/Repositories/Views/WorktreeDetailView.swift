import AppKit
import ComposableArchitecture
import OrderedCollections
import Sharing
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

struct WorktreeDetailView: View {
  @Bindable var store: StoreOf<AppFeature>
  let terminalManager: WorktreeTerminalManager
  @Shared(.appStorage("worktreeRowHideSubtitleOnMatch")) private var hideSubtitleOnMatch = true
  @Shared(.settingsFile) private var settingsFile: SettingsFile
  // Captured here and re-injected past the terminal stack's hosting boundary,
  // which environment objects do not cross.
  @Environment(GhosttyShortcutManager.self) private var ghosttyShortcuts
  @Environment(CommandKeyObserver.self) private var commandKeyObserver
  private var agentBadgesEnabled: Bool { settingsFile.global.agentPresenceBadgesEnabled }

  var body: some View {
    detailBody(repositoriesStore: store.scope(state: \.repositories, action: \.repositories))
  }

  /// Observes the repositories child store and nothing else. `scope` registers
  /// no observation of its own, so app-level churn (terminal layout, scripts,
  /// installed editors) only reaches the leaves that read it — the toolbar
  /// menus, the inspector, the focused actions — and never re-runs this body,
  /// its toolbar, or the terminal region.
  private func detailBody(repositoriesStore: StoreOf<RepositoriesFeature>) -> some View {
    let repositories = repositoriesStore.state
    // Reads the cached slice instead of `sidebarItems[id:]` so per-leaf agent
    // / notification churn on the focused row doesn't invalidate this body.
    let selectedRow = repositories.selectedWorktreeSlice
    let selectedWorktree = repositories.worktree(for: repositories.selectedWorktreeID)
    let selectedWorktreeSummaries = selectedWorktreeSummaries(from: repositories)
    let loadingInfo = loadingInfo(
      for: selectedRow,
      selectedWorktreeID: repositories.selectedWorktreeID,
      repositories: repositories
    )
    let showsToolbarPlaceholder = shouldShowToolbarPlaceholder(
      repositories: repositories,
      loadingInfo: loadingInfo,
      selectedWorktree: selectedWorktree,
      selectedWorktreeSummaries: selectedWorktreeSummaries
    )
    let hasActiveWorktree = hasActiveWorktree(
      repositories: repositories, loadingInfo: loadingInfo,
      selectedWorktree: selectedWorktree, selectedWorktreeSummaries: selectedWorktreeSummaries
    )
    // A missing worktree keeps its open tabs reachable but takes no new shells.
    let showsTerminals =
      hasActiveWorktree
      || (loadingInfo == nil && selectedWorktreeSummaries.count <= 1
        && selectedWorktree.map(showsMissingWorktreeTerminals(of:)) == true)
    // `toolbarNotificationGroupsCache` is observed inside `ToolbarNotificationsButtonHost`
    // instead; reading it here would re-render the body on every notification.
    let inspectorPane = repositories.inspectorPane
    let inspectorPresented = repositories.inspectorPresented
    let inspectorPullRequest = Self.inspectorPullRequest(
      selectedWorktree: selectedWorktree,
      selectedRow: selectedRow
    )
    let isCheckingPullRequest = Self.isCheckingPullRequest(
      selectedWorktree: selectedWorktree,
      selectedRow: selectedRow,
      repositories: repositories
    )
    let inspectorCapabilities = Self.inspectorCapabilities(
      repositories: repositories, selectedWorktree: selectedWorktree)
    // Read the manager's stored color here (tracked body evaluation, not the
    // deferred toolbar closure) so the toolbar scheme invalidates on change.
    let toolbarScheme: ColorScheme =
      terminalManager.focusedSurfaceBackground.isLightColor ? .light : .dark
    let content = detailContent(
      repositoriesStore: repositoriesStore,
      loadingInfo: loadingInfo,
      selectedWorktree: selectedWorktree,
      selectedSlice: selectedRow,
      selectedWorktreeSummaries: selectedWorktreeSummaries
    )
    // Applied before `.inspector` so the toast stays within the content, not over the inspector.
    .statusToastOverlay(store: repositoriesStore)
    .toolbar(removing: .title)
    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    .toolbar {
      WorktreeDetailToolbar(
        store: store,
        terminalManager: terminalManager,
        repositoriesStore: repositoriesStore,
        scheme: toolbarScheme,
        showsToolbarPlaceholder: showsToolbarPlaceholder,
        showsLoadingWorktree: showsToolbarPlaceholder && loadingInfo != nil,
        hasActiveWorktree: hasActiveWorktree,
        selectedWorktree: selectedWorktree,
        selectedRow: selectedRow,
        repositories: repositories,
        hideSubtitleOnMatch: hideSubtitleOnMatch,
        inspectorPane: inspectorPane,
        inspectorPresented: inspectorPresented,
        onSelectNotification: selectToolbarNotification
      )
    }
    .inspector(
      isPresented: Binding(
        get: { inspectorPresented },
        set: { repositoriesStore.send(.setInspectorPresented($0)) }
      )
    ) {
      WorktreeInspectorHost(
        store: store,
        pane: inspectorPane,
        isFolder: selectedRow?.isFolder == true,
        isCheckingPullRequest: isCheckingPullRequest,
        pullRequest: inspectorPullRequest,
        repositoriesStore: repositoriesStore,
        capabilities: inspectorCapabilities,
        terminalManager: terminalManager,
        hasActiveWorktree: hasActiveWorktree,
        selectedWorktree: selectedWorktree,
        onSelectNotification: selectToolbarNotification,
        onSelectSurface: selectToolbarSurface,
        onPullRequestAction: { sendPullRequestAction($0, worktree: selectedWorktree) }
      )
      .inspectorColumnWidth(min: 280, ideal: 320, max: 480)
      // Match the inspector's accent to the terminal background; the appearance
      // is forced inside `WorktreeStatusInspectorContainer`.
      .tint(terminalManager.chromeOverlayTint())
    }
    return WorktreeDetailFocusedActions(
      store: store,
      hasActiveWorktree: hasActiveWorktree,
      showsTerminals: showsTerminals,
      canRevealLocally: hasActiveWorktree && selectedWorktree?.host == nil,
      selectedWorktree: selectedWorktree
    ) {
      content
    }
  }

  /// The selected worktree's pull request, shown in the inspector's git pane.
  private static func inspectorPullRequest(
    selectedWorktree: Worktree?,
    selectedRow: SelectedWorktreeSlice?
  ) -> ForgePullRequest? {
    selectedWorktree.flatMap { worktree in
      if case .git(let pullRequest) = toolbarKind(for: worktree, selectedRow: selectedRow) {
        return pullRequest
      }
      return nil
    }
  }

  /// Capabilities of the selected repo's resolved forge; GitHub until resolved.
  private static func inspectorCapabilities(
    repositories: RepositoriesFeature.State,
    selectedWorktree: Worktree?
  ) -> ForgeCapabilities {
    guard
      let selectedWorktree,
      let repositoryID = repositories.repositoryID(containing: selectedWorktree.id)
    else { return .github }
    return repositories.forgeCapabilities(for: repositoryID)
  }

  /// Whether a pull-request refresh is in flight for the selected worktree's repo.
  private static func isCheckingPullRequest(
    selectedWorktree: Worktree?,
    selectedRow: SelectedWorktreeSlice?,
    repositories: RepositoriesFeature.State
  ) -> Bool {
    guard selectedRow?.isFolder != true, let worktree = selectedWorktree else { return false }
    guard let repositoryID = repositories.repositoryID(containing: worktree.id) else { return false }
    return repositories.inFlightPullRequestRefreshRepositoryIDs.contains(repositoryID)
  }

  /// The editor the primary Open command would launch, or `nil` when it can't
  /// open the (possibly remote) selection, which disables the Open command and
  /// clears the menu-bar label.
  private static func resolvedOpenSelection(
    hasActiveWorktree: Bool,
    selectedWorktree: Worktree?,
    state: AppFeature.State
  ) -> OpenWorktreeAction? {
    guard hasActiveWorktree, let selectedWorktree else { return nil }
    let resolved = OpenWorktreeAction.availableSelection(
      state.openActionSelection,
      installed: state.installedOpenActions
    )
    guard let host = selectedWorktree.host else { return resolved }
    let remotePath = selectedWorktree.location.workingDirectoryPath
    return resolved.remoteOpenInvocation(host: host, remotePath: remotePath) != nil ? resolved : nil
  }

  private func selectedWorktreeSummaries(
    from repositories: RepositoriesFeature.State
  ) -> [MultiSelectedWorktreeSummary] {
    // A single selection has nothing to summarize, and every caller only asks
    // whether there is more than one. Bail before the per-row `sidebarItems`
    // lookups and the sort, which the common case would pay on every render.
    guard repositories.sidebarSelectedWorktreeIDs.count > 1 else { return [] }
    return repositories.sidebarSelectedWorktreeIDs
      .compactMap { worktreeID in
        repositories.selectedRow(for: worktreeID).map {
          MultiSelectedWorktreeSummary(
            id: $0.id,
            repositoryID: $0.repositoryID,
            kind: $0.kind,
            name: $0.name,
            repositoryName: repositories.repositoryName(for: $0.repositoryID)
          )
        }
      }
      .sorted { lhs, rhs in
        let lhsRepository = lhs.repositoryName ?? ""
        let rhsRepository = rhs.repositoryName ?? ""
        if lhsRepository == rhsRepository {
          return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        return lhsRepository.localizedCaseInsensitiveCompare(rhsRepository) == .orderedAscending
      }
  }

  private func shouldShowMultiSelectionSummary(
    repositories: RepositoriesFeature.State,
    selectedWorktreeSummaries: [MultiSelectedWorktreeSummary]
  ) -> Bool {
    !repositories.isShowingArchivedWorktrees
      && selectedWorktreeSummaries.count > 1
  }

  private func shouldShowToolbarPlaceholder(
    repositories: RepositoriesFeature.State,
    loadingInfo: WorktreeLoadingInfo?,
    selectedWorktree: Worktree?,
    selectedWorktreeSummaries: [MultiSelectedWorktreeSummary]
  ) -> Bool {
    if repositories.isShowingArchivedWorktrees {
      return false
    }
    if shouldShowMultiSelectionSummary(
      repositories: repositories,
      selectedWorktreeSummaries: selectedWorktreeSummaries
    ) {
      return false
    }
    if loadingInfo != nil {
      return true
    }
    if selectedWorktree != nil {
      return false
    }
    return !repositories.isInitialLoadComplete
  }

  private func hasActiveWorktree(
    repositories: RepositoriesFeature.State,
    loadingInfo: WorktreeLoadingInfo?,
    selectedWorktree: Worktree?,
    selectedWorktreeSummaries: [MultiSelectedWorktreeSummary]
  ) -> Bool {
    selectedWorktree != nil
      && loadingInfo == nil
      && !shouldShowMultiSelectionSummary(
        repositories: repositories, selectedWorktreeSummaries: selectedWorktreeSummaries)
      && selectedWorktree?.isMissing != true
  }

  /// Reads the terminals state only for a missing worktree, so a healthy one never
  /// ties the detail body to layout churn.
  private func showsMissingWorktreeTerminals(of worktree: Worktree) -> Bool {
    worktree.isMissing && Self.hasOpenTerminals(in: store.state, worktreeID: worktree.id)
  }

  static func hasOpenTerminals(in state: AppFeature.State, worktreeID: Worktree.ID) -> Bool {
    state.terminals.layouts[id: worktreeID]?.layout.panes.isEmpty == false
  }

  @ViewBuilder
  private func detailContent(
    repositoriesStore: StoreOf<RepositoriesFeature>,
    loadingInfo: WorktreeLoadingInfo?,
    selectedWorktree: Worktree?,
    selectedSlice: SelectedWorktreeSlice?,
    selectedWorktreeSummaries: [MultiSelectedWorktreeSummary]
  ) -> some View {
    let repositories = repositoriesStore.state
    let showsMultiSelection = shouldShowMultiSelectionSummary(
      repositories: repositories,
      selectedWorktreeSummaries: selectedWorktreeSummaries
    )
    // The worktree whose terminal tree should be visible; nil parks the stack
    // under whichever transient view shows instead.
    let terminalWorktree: Worktree? = {
      guard !repositories.isShowingArchivedWorktrees, !showsMultiSelection, loadingInfo == nil,
        repositories.selectedFailedRepositoryID == nil,
        let selectedWorktree, !selectedWorktree.isMissing || showsMissingWorktreeTerminals(of: selectedWorktree)
      else { return nil }
      return selectedWorktree
    }()
    let shouldFocusTerminal = terminalWorktree.map { repositories.shouldFocusTerminal(for: $0.id) } ?? false
    let pendingTerminalFocus: Worktree.ID? = shouldFocusTerminal ? terminalWorktree?.id : nil
    let terminalsStore = store.scope(state: \.terminals, action: \.terminals)
    ZStack {
      // Unconditionally in the hierarchy, and no `.id`, on purpose: the stack
      // keeps every recently visited worktree's tree mounted and switches by
      // visibility, so neither a selection change nor a transient detail state
      // (loading, multi-selection, archived list) ever reparents a live
      // surface or tears the hosting chain down.
      WorktreeTerminalStack(
        inputs: terminalWorktree.map { worktree in
          WorktreeTerminalInputs(
            worktree: worktree,
            manager: terminalManager,
            terminalsStore: terminalsStore,
            runtime: ContentRuntime.liveValue,
            forceAutoFocus: shouldFocusTerminal,
            isLifecycleBusy: selectedSlice?.lifecycle.isBusy ?? false,
            ghosttyShortcuts: ghosttyShortcuts,
            commandKeyObserver: commandKeyObserver
          )
        }
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .ignoresSafeArea(.container, edges: .bottom)
      .opacity(terminalWorktree == nil ? 0 : 1)
      .allowsHitTesting(terminalWorktree != nil)
      .accessibilityHidden(terminalWorktree == nil)
      // Outside the stack: each worktree's tree lives in its own hosting
      // view, and only the selected worktree may raise a window alert.
      .background {
        if let worktree = terminalWorktree {
          WorktreeLayoutAlertHost(terminalsStore: terminalsStore, worktreeID: worktree.id)
        }
      }
      // The subtree survives a switch now, so `onAppear` no longer fires per
      // selection; the consume has to follow the request itself.
      .onChange(of: pendingTerminalFocus, initial: true) { _, target in
        if let target {
          store.send(.repositories(.consumeTerminalFocus(target)))
        }
      }

      if terminalWorktree == nil {
        if repositories.isShowingArchivedWorktrees {
          ArchivedWorktreesDetailView(store: repositoriesStore)
        } else if showsMultiSelection {
          MultiSelectedWorktreesDetailView(rows: selectedWorktreeSummaries)
        } else if let loadingInfo {
          WorktreeLoadingView(info: loadingInfo)
        } else if let failedRepositoryID = repositories.selectedFailedRepositoryID {
          FailedRepositoryDetailView(
            repositoryID: failedRepositoryID,
            failureMessage: repositories.loadFailuresByID[failedRepositoryID]
          ) {
            store.send(.repositories(.requestRemoveFailedRepository(failedRepositoryID)))
          }
        } else if let selectedWorktree, selectedWorktree.isMissing {
          MissingWorktreeDetailView(worktree: selectedWorktree) {
            guard let repositoryID = repositories.sidebarItems[id: selectedWorktree.id]?.repositoryID
            else { return }
            let target = RepositoriesFeature.DeleteWorktreeTarget(
              worktreeID: selectedWorktree.id,
              repositoryID: repositoryID
            )
            store.send(.repositories(.requestDeleteSidebarItems([target])))
          }
        } else if !repositories.isInitialLoadComplete {
          DetailPlaceholderView()
        } else {
          EmptyStateView(store: repositoriesStore)
        }
      }
    }
  }

  /// Whether the selected worktree has a focused tab to act on, so Close Tab /
  /// Close Surface don't hold Cmd-W on an emptied layout and steal it from Close
  /// Window.
  static func hasFocusedTab(in state: AppFeature.State, worktreeID: Worktree.ID?) -> Bool {
    guard let worktreeID,
      let layout = state.terminals.layouts[id: worktreeID]?.layout,
      let focusedPaneID = layout.focusedPaneID
    else { return false }
    return layout.panes[id: focusedPaneID]?.selectedTab != nil
  }

  /// Publishes the detail's focused actions from a View body of its own. Their
  /// gates read app-wide state (the focused pane's tabs, the running scripts),
  /// so keeping them here is what stops that churn from re-running the detail
  /// body, its toolbar, and the inspector. The wrapped content is built by the
  /// parent, so a re-run here only re-applies the modifiers.
  fileprivate struct WorktreeDetailFocusedActions<Content: View>: View {
    let store: StoreOf<AppFeature>
    let hasActiveWorktree: Bool
    let showsTerminals: Bool
    let canRevealLocally: Bool
    let selectedWorktree: Worktree?
    let content: Content

    init(
      store: StoreOf<AppFeature>,
      hasActiveWorktree: Bool,
      showsTerminals: Bool,
      canRevealLocally: Bool,
      selectedWorktree: Worktree?,
      @ViewBuilder content: () -> Content
    ) {
      self.store = store
      self.hasActiveWorktree = hasActiveWorktree
      self.showsTerminals = showsTerminals
      self.canRevealLocally = canRevealLocally
      self.selectedWorktree = selectedWorktree
      self.content = content()
    }

    var body: some View {
      // Reading the layout re-runs this body on its churn, but the FocusedAction
      // (isEnabled, token) dedup keeps AppKit from rebuilding the menu.
      let state = store.state
      let hasFocusedTab = WorktreeDetailView.hasFocusedTab(
        in: state,
        worktreeID: state.repositories.selectedWorktreeID
      )
      let hasRunningRunScript = state.hasRunningRunScript
      // Reveal in Finder is local-only; Open can target a remote worktree when
      // the resolved editor can express the host. `resolvedSelection` (nil when
      // it can't) drives the focused-action enablement and the menu-bar label.
      let resolvedSelection = WorktreeDetailView.resolvedOpenSelection(
        hasActiveWorktree: hasActiveWorktree,
        selectedWorktree: selectedWorktree,
        state: state
      )
      content
        // Open is enabled only when the resolved editor can open the selection
        // (`resolvedSelection != nil`), which already folds in remote capability.
        .focusedSceneAction(\.openSelectedWorktreeAction, enabled: resolvedSelection != nil) {
          store.send(.openSelectedWorktree)
        }
        .focusedSceneAction(\.revealInFinderAction, enabled: canRevealLocally) {
          store.send(.revealInFinder)
        }
        .focusedSceneValue(\.openActionSelection, resolvedSelection)
        .focusedSceneAction(\.toggleInspectorPaneAction, enabled: hasActiveWorktree) { pane in
          store.send(.repositories(.toggleInspectorPane(pane)))
        }
        .focusedSceneAction(\.newTerminalAction, enabled: hasActiveWorktree) {
          store.send(.newTerminal)
        }
        // Lock and validity are enforced by the terminal model, so this only gates on visible terminals.
        .focusedSceneAction(\.renameTabAction, enabled: showsTerminals) {
          store.send(.renameSelectedTerminalTab)
        }
        .focusedAction(\.splitTerminalAction, enabled: hasActiveWorktree) { direction in
          store.send(.splitTerminal(direction))
        }
        .focusedSceneAction(\.toggleWindowModeAction, enabled: showsTerminals) {
          store.send(.toggleWindowModeForFocusedPane)
        }
        .focusedAction(\.toggleSplitZoomAction, enabled: showsTerminals) {
          store.send(.toggleSplitZoom)
        }
        .focusedAction(\.equalizeSplitsAction, enabled: showsTerminals) {
          store.send(.equalizeSplits)
        }
        .focusedAction(\.focusSplitAction, enabled: showsTerminals) { direction in
          store.send(.focusSplit(direction))
        }
        .focusedAction(\.closeTabAction, enabled: showsTerminals && hasFocusedTab) {
          store.send(.closeTab)
        }
        .focusedAction(\.closeSurfaceAction, enabled: showsTerminals && hasFocusedTab) {
          store.send(.closeSurface)
        }
        .focusedSceneAction(\.startSearchAction, enabled: showsTerminals) {
          store.send(.startSearch)
        }
        .focusedSceneAction(\.searchSelectionAction, enabled: showsTerminals) {
          store.send(.searchSelection)
        }
        .focusedSceneAction(\.navigateSearchNextAction, enabled: showsTerminals) {
          store.send(.navigateSearchNext)
        }
        .focusedSceneAction(\.navigateSearchPreviousAction, enabled: showsTerminals) {
          store.send(.navigateSearchPrevious)
        }
        .focusedSceneAction(\.runScriptAction, enabled: hasActiveWorktree) {
          store.send(.runScript)
        }
        .focusedSceneAction(\.stopRunScriptAction, enabled: hasRunningRunScript) {
          store.send(.stopRunScripts)
        }
    }
  }

  /// Layout-alert host. Scoping to optional child state reads the terminals
  /// state to decide whether the layout is there, so it has to happen in a body
  /// of its own: done in the detail body it would pull every layout mutation —
  /// pane drags included — back through the whole detail view.
  fileprivate struct WorktreeLayoutAlertHost: View {
    let terminalsStore: StoreOf<TerminalsFeature>
    let worktreeID: Worktree.ID

    var body: some View {
      if let layoutStore = terminalsStore.scope(
        state: \.layouts[id: worktreeID],
        action: \.layouts[id: worktreeID]
      ) {
        WorktreeLayoutAlertPresenter(store: layoutStore)
      }
    }
  }

  /// Inspector host. Reads the installed editors and the resolved Open action in
  /// its own View body so installing an editor invalidates the inspector alone.
  fileprivate struct WorktreeInspectorHost: View {
    let store: StoreOf<AppFeature>
    let pane: WorktreeInspectorPane
    let isFolder: Bool
    let isCheckingPullRequest: Bool
    let pullRequest: ForgePullRequest?
    let repositoriesStore: StoreOf<RepositoriesFeature>
    let capabilities: ForgeCapabilities
    let terminalManager: WorktreeTerminalManager
    let hasActiveWorktree: Bool
    let selectedWorktree: Worktree?
    let onSelectNotification: (Worktree.ID, WorktreeTerminalNotification) -> Void
    let onSelectSurface: (Worktree.ID, UUID) -> Void
    let onPullRequestAction: (RepositoriesFeature.PullRequestAction) -> Void

    var body: some View {
      let state = store.state
      WorktreeStatusInspectorContainer(
        pane: pane,
        isFolder: isFolder,
        isCheckingPullRequest: isCheckingPullRequest,
        pullRequest: pullRequest,
        repositoriesStore: repositoriesStore,
        capabilities: capabilities,
        terminalManager: terminalManager,
        fileOpenActions: state.installedOpenActions.filter(\.canOpenFiles),
        resolvedOpenAction: WorktreeDetailView.resolvedOpenSelection(
          hasActiveWorktree: hasActiveWorktree,
          selectedWorktree: selectedWorktree,
          state: state
        ),
        onSelectNotification: onSelectNotification,
        onSelectSurface: onSelectSurface,
        onPullRequestAction: onPullRequestAction,
        onOpenFile: { store.send(.openFile($0, with: $1)) },
        onActivateFile: { store.send(.openFileFromExplorer($0)) }
      )
    }
  }

  private func selectToolbarNotification(
    _ worktreeID: Worktree.ID,
    _ notification: WorktreeTerminalNotification
  ) {
    selectToolbarSurface(worktreeID, notification.surfaceID)
  }

  /// Focuses a surface directly, used by the inspector's pruned-unread row where
  /// no notification object survives to carry the surface ID.
  private func selectToolbarSurface(_ worktreeID: Worktree.ID, _ surfaceID: UUID) {
    store.send(.repositories(.selectWorktree(worktreeID)))
    if let host = terminalManager.hostIfExists(for: worktreeID),
      !host.focusSurface(id: surfaceID)
    {
      SupaLogger("Terminal").warning("Failed to focus surface \(surfaceID) for worktree \(worktreeID).")
    }
  }

  private func sendPullRequestAction(
    _ action: RepositoriesFeature.PullRequestAction,
    worktree: Worktree?
  ) {
    guard let worktreeID = worktree?.id else { return }
    store.send(.repositories(.pullRequestAction(worktreeID, action)))
  }

  /// Toolbar back/forward host. Reads the worktree-history enablement in its own
  /// View body so the chevrons invalidate only this leaf when history changes.
  /// `repositoriesStore` is optional so previews can mount it without a `Store`.
  fileprivate struct WorktreeHistoryToolbarButtonsHost: View {
    let repositoriesStore: StoreOf<RepositoriesFeature>?

    var body: some View {
      if let repositoriesStore {
        WorktreeHistoryToolbarButtons(
          canGoBack: repositoriesStore.canNavigateWorktreeHistoryBackward,
          canGoForward: repositoriesStore.canNavigateWorktreeHistoryForward,
          onBack: { repositoriesStore.send(.worktreeHistoryBack) },
          onForward: { repositoriesStore.send(.worktreeHistoryForward) }
        )
      }
    }
  }

  /// Toolbar notification bell host. Reads `toolbarNotificationGroupsCache`
  /// itself so notification churn invalidates only this leaf. `repositoriesStore`
  /// is optional so previews can mount the host without booting a `Store`.
  fileprivate struct ToolbarNotificationsButtonHost: View {
    let repositoriesStore: StoreOf<RepositoriesFeature>?
    let isSelected: Bool
    let tint: Color
    let foreground: Color
    let onActivate: () -> Void

    var body: some View {
      if let repositoriesStore {
        let groups = repositoriesStore.toolbarNotificationGroupsCache
        let unreadCount = groups.flatMap(\.worktrees).reduce(0) { $0 + $1.unseenNotificationCount }
        WorktreeNotificationsToolbarButton(
          unreadCount: unreadCount,
          isSelected: isSelected,
          tint: tint,
          foreground: foreground,
          onActivate: onActivate
        )
      }
    }
  }

  struct ScriptMenuIdentity: Hashable {
    let rootURL: URL
    let repoFingerprints: [ScriptFingerprint]
    let globalFingerprints: [ScriptFingerprint]
    // The label and per-item run/stop entries render running state, so the
    // cached NSMenu must rebuild when it changes (#573).
    let runningScriptIDs: Set<UUID>
  }

  // NSMenu cache key for the Open menu, mirroring `ScriptMenuIdentity`. AppKit
  // caches a toolbar Menu's item state, so without a fresh identity the per-item
  // `.disabled` gates go stale on a worktree switch. Keyed on `host` (drives
  // `canOpen` + the Finder gate) and `selection` (the primary item's state).
  // `remoteOpenPath` is intentionally excluded: capability is path-independent,
  // so keying on it would only force needless rebuilds.
  fileprivate struct OpenMenuIdentity: Hashable {
    let host: RemoteHost?
    let selection: OpenWorktreeAction
    /// The menu's item list, so installing an editor rebuilds the cached NSMenu.
    let installed: [OpenWorktreeAction]
  }

  struct ScriptFingerprint: Hashable {
    let id: UUID
    let displayName: String
    let resolvedSystemImage: String
    let resolvedTintColor: RepositoryColor
    let isCommandBlank: Bool

    init(_ script: ScriptDefinition) {
      id = script.id
      displayName = script.displayName
      resolvedSystemImage = script.resolvedSystemImage
      resolvedTintColor = script.resolvedTintColor
      isCommandBlank = script.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
  }

  fileprivate struct WorktreeToolbarState {
    // Folders have no git remote, so the PR payload is scoped to
    // `.git` — this makes "folder with a pull request" unrepresentable.
    enum Kind {
      case git(pullRequest: ForgePullRequest?)
      case folder
    }

    let titleContent: WorktreeToolbarTitleContent
    let rootURL: URL
    let kind: Kind
    // The remote open host + path; `nil` host means local. Each toolbar Open
    // menu editor is enabled only when it can express the host (`canOpen`).
    let remoteOpenHost: RemoteHost?
    let remoteOpenPath: String
    let runningScriptIDs: Set<UUID>

    var isFolder: Bool {
      if case .folder = kind { true } else { false }
    }

    var pullRequest: ForgePullRequest? {
      if case .git(let pullRequest) = kind { pullRequest } else { nil }
    }
  }

  /// The Open menu's own inputs. Split off `WorktreeToolbarState` because the
  /// editor list and the selection live on the app store, which `OpenMenuHost`
  /// reads in a View body of its own.
  fileprivate struct OpenMenuState {
    let remoteOpenHost: RemoteHost?
    let remoteOpenPath: String
    let selection: OpenWorktreeAction
    let installed: [OpenWorktreeAction]

    /// Whether `action` can open this worktree: local everywhere, remote only
    /// via an editor whose Remote-SSH CLI can express the host.
    func canOpen(_ action: OpenWorktreeAction) -> Bool {
      guard let remoteOpenHost else { return true }
      return action.remoteOpenInvocation(host: remoteOpenHost, remotePath: remoteOpenPath) != nil
    }

    /// A dedicated "Open With" tooltip reason `action` is disabled for this
    /// host, or `nil` if none applies. Delegates to the shared capability model.
    func remoteOpenDisabledReason(_ action: OpenWorktreeAction) -> String? {
      guard let remoteOpenHost else { return nil }
      return action.remoteOpenDisabledReason(host: remoteOpenHost, remotePath: remoteOpenPath)
    }

    // NSMenu cache key for the Open menu. See `OpenMenuIdentity`.
    var menuIdentity: OpenMenuIdentity {
      OpenMenuIdentity(host: remoteOpenHost, selection: selection, installed: installed)
    }
  }

  /// The script menu's own inputs. Split off `WorktreeToolbarState` because the
  /// script lists live on the app store, which `ScriptMenuHost` reads in a View
  /// body of its own.
  fileprivate struct ScriptMenuState {
    let rootURL: URL
    let repoScripts: [ScriptDefinition]
    /// False while the selected repository's settings are still being read, when
    /// `repoScripts` is empty for want of an answer rather than for want of scripts.
    let hasLoadedRepoScripts: Bool
    let globalScripts: [ScriptDefinition]
    let runningScriptIDs: Set<UUID>

    var allScripts: [ScriptDefinition] {
      .merged(repo: repoScripts, global: globalScripts)
    }

    // Drop globals shadowed by repo IDs (handled by `merged`) and globals with
    // empty commands so half-configured entries don't surface in N repo toolbars.
    var visibleGlobalScripts: [ScriptDefinition] {
      Array(allScripts.dropFirst(repoScripts.count))
        .filter { !$0.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    // NSMenu cache key — fingerprint covers only what the toolbar Menu actually renders
    // (display name, icon, tint, has-command). Editing a command body is a no-op for the
    // identity, which avoids per-keystroke menu rebuilds while still catching renames.
    var menuIdentity: ScriptMenuIdentity {
      ScriptMenuIdentity(
        rootURL: rootURL,
        repoFingerprints: repoScripts.map(ScriptFingerprint.init),
        globalFingerprints: globalScripts.map(ScriptFingerprint.init),
        runningScriptIDs: runningScriptIDs,
      )
    }

    /// The first `.run`-kind script, if any. Nothing is primary until the repository's
    /// scripts land: the globals alone would name a script the repository overrides.
    var primaryScript: ScriptDefinition? {
      hasLoadedRepoScripts ? allScripts.primaryScript : nil
    }

    /// Whether any `.run`-kind script is currently running.
    var hasRunningRunScript: Bool {
      allScripts.hasRunningRunScript(in: runningScriptIDs)
    }
  }

  /// Toolbar Open menu host. The toolbar closure is deferred past the detail
  /// body's observation scope, so the editor list and the selection have to be
  /// read here for the menu to invalidate — and only the menu — when they move.
  fileprivate struct OpenMenuHost: View {
    let store: StoreOf<AppFeature>
    let remoteOpenHost: RemoteHost?
    let remoteOpenPath: String
    let onOpenWorktree: (OpenWorktreeAction) -> Void
    let onOpenActionSelectionChanged: (OpenWorktreeAction) -> Void
    let onRevealInFinder: () -> Void

    var body: some View {
      let state = OpenMenuState(
        remoteOpenHost: remoteOpenHost,
        remoteOpenPath: remoteOpenPath,
        selection: store.openActionSelection,
        installed: store.installedOpenActions
      )
      OpenMenuView(
        state: state,
        onOpenWorktree: onOpenWorktree,
        onOpenActionSelectionChanged: onOpenActionSelectionChanged,
        onRevealInFinder: onRevealInFinder
      )
      // Rebuild the NSMenu when the host/selection changes so per-item
      // `.disabled` gates don't go stale across a worktree switch.
      .id(state.menuIdentity)
      .transaction { $0.animation = nil }
    }
  }

  /// Toolbar script menu host. Same reason as `OpenMenuHost`: the script lists
  /// are read here so a script edit invalidates this leaf and nothing else.
  fileprivate struct ScriptMenuHost: View {
    let store: StoreOf<AppFeature>
    let rootURL: URL
    let runningScriptIDs: Set<UUID>
    let onRunScript: () -> Void
    let onRunNamedScript: (ScriptDefinition) -> Void
    let onStopScript: (ScriptDefinition) -> Void
    let onStopRunScripts: () -> Void
    let onManageRepoScripts: () -> Void
    let onManageGlobalScripts: () -> Void

    var body: some View {
      let state = ScriptMenuState(
        rootURL: rootURL,
        repoScripts: store.repoScripts,
        hasLoadedRepoScripts: store.hasLoadedRepoScripts,
        globalScripts: store.globalScripts,
        runningScriptIDs: runningScriptIDs
      )
      ScriptMenu(
        state: state,
        onRunScript: onRunScript,
        onRunNamedScript: onRunNamedScript,
        onStopScript: onStopScript,
        onStopRunScripts: onStopRunScripts,
        onManageRepoScripts: onManageRepoScripts,
        onManageGlobalScripts: onManageGlobalScripts
      )
      // Rebuild the NSMenu when any field changes (#280) so renames propagate without a worktree switch.
      .id(state.menuIdentity)
      .transaction { $0.animation = nil }
    }
  }

  fileprivate struct WorktreeDetailToolbar: ToolbarContent {
    let store: StoreOf<AppFeature>
    let terminalManager: WorktreeTerminalManager
    let repositoriesStore: StoreOf<RepositoriesFeature>
    /// Terminal-derived scheme for the `.navigation` item, whose detached host
    /// (`.sharedBackgroundVisibility(.hidden)`) ignores `window.appearance`.
    let scheme: ColorScheme
    let showsToolbarPlaceholder: Bool
    // Worktree present but content still loading; the git + bell toggles are valid,
    // so render them for real instead of skeletons (cold boot keeps the skeletons).
    let showsLoadingWorktree: Bool
    let hasActiveWorktree: Bool
    let selectedWorktree: Worktree?
    let selectedRow: SelectedWorktreeSlice?
    let repositories: RepositoriesFeature.State
    let hideSubtitleOnMatch: Bool
    let inspectorPane: WorktreeInspectorPane
    let inspectorPresented: Bool
    let onSelectNotification: (Worktree.ID, WorktreeTerminalNotification) -> Void

    var body: some ToolbarContent {
      // Leading in every detail state so history stays reachable while a worktree loads.
      ToolbarItem(placement: .navigation) {
        WorktreeHistoryToolbarButtonsHost(repositoriesStore: repositoriesStore)
      }

      if showsToolbarPlaceholder {
        ToolbarPlaceholderContent(scheme: scheme, includesStatusSkeleton: !showsLoadingWorktree)
        if showsLoadingWorktree {
          TrailingStatusToolbarContent(
            pullRequest: WorktreeDetailView.inspectorPullRequest(
              selectedWorktree: selectedWorktree,
              selectedRow: selectedRow
            ),
            repositoriesStore: repositoriesStore,
            terminalManager: terminalManager,
            inspectorPane: inspectorPane,
            inspectorPresented: inspectorPresented,
            onActivateInspector: { repositoriesStore.send(.toggleInspectorPane($0)) }
          )
        }
      } else if hasActiveWorktree, let selectedWorktree {
        let titleContent = WorktreeDetailView.makeToolbarTitleContent(
          selectedWorktree: selectedWorktree,
          selectedRow: selectedRow,
          repositories: repositories,
          hideSubtitleOnMatch: hideSubtitleOnMatch
        )
        // `runningScriptIDs` comes off the projected slice so an unrelated per-leaf
        // agent mutation on the focused row doesn't re-publish the toolbar.
        let toolbarState = WorktreeToolbarState(
          titleContent: titleContent,
          rootURL: selectedWorktree.repositoryRootURL,
          kind: WorktreeDetailView.toolbarKind(for: selectedWorktree, selectedRow: selectedRow),
          remoteOpenHost: selectedWorktree.host,
          remoteOpenPath: selectedWorktree.location.workingDirectoryPath,
          runningScriptIDs: Set(selectedRow?.runningScripts.ids ?? [])
        )
        WorktreeToolbarContent(
          store: store,
          scheme: scheme,
          toolbarState: toolbarState,
          terminalManager: terminalManager,
          repositoriesStore: repositoriesStore,
          inspectorPane: inspectorPane,
          inspectorPresented: inspectorPresented,
          onActivateInspector: { repositoriesStore.send(.toggleInspectorPane($0)) },
          onOpenWorktree: { store.send(.openWorktree($0)) },
          onOpenActionSelectionChanged: { store.send(.openActionSelectionChanged($0)) },
          onRevealInFinder: { store.send(.revealInFinder) },
          onSelectNotification: onSelectNotification,
          onRunScript: { store.send(.runScript) },
          onRunNamedScript: { store.send(.runNamedScript($0)) },
          onStopScript: { store.send(.stopScript($0)) },
          onStopRunScripts: { store.send(.stopRunScripts) },
          onManageRepoScripts: { store.send(.manageRepositoryScripts) },
          onManageGlobalScripts: { store.send(.settings(.setSelection(.scripts))) }
        )
      }
    }
  }

  fileprivate struct WorktreeToolbarContent: ToolbarContent {
    let store: StoreOf<AppFeature>
    /// Terminal-derived scheme for the `.navigation` item, whose detached host
    /// (`.sharedBackgroundVisibility(.hidden)`) ignores `window.appearance`.
    let scheme: ColorScheme
    let toolbarState: WorktreeToolbarState
    let terminalManager: WorktreeTerminalManager
    let repositoriesStore: StoreOf<RepositoriesFeature>?
    let inspectorPane: WorktreeInspectorPane
    let inspectorPresented: Bool
    let onActivateInspector: (WorktreeInspectorPane) -> Void
    let onOpenWorktree: (OpenWorktreeAction) -> Void
    let onOpenActionSelectionChanged: (OpenWorktreeAction) -> Void
    let onRevealInFinder: () -> Void
    let onSelectNotification: (Worktree.ID, WorktreeTerminalNotification) -> Void
    let onRunScript: () -> Void
    let onRunNamedScript: (ScriptDefinition) -> Void
    let onStopScript: (ScriptDefinition) -> Void
    let onStopRunScripts: () -> Void
    let onManageRepoScripts: () -> Void
    let onManageGlobalScripts: () -> Void
    @Shared(.settingsFile) private var settingsFile

    var body: some ToolbarContent {
      ToolbarItem(placement: .navigation) {
        TerminalSchemeHost(scheme: scheme) {
          WorktreeToolbarTitleView(content: toolbarState.titleContent)
            // `TerminalSchemeHost` re-hosts its content in a fresh
            // `NSHostingView`, which starts a new environment rather than
            // inheriting the window's. Publish the size inside the closure so it
            // travels with the content value.
            .appChromeTextSize(settingsFile.global.chromeTextSize)
        }
      }
      .sharedBackgroundVisibility(.hidden)

      ToolbarSpacer(.flexible)

      ToolbarItem {
        OpenMenuHost(
          store: store,
          remoteOpenHost: toolbarState.remoteOpenHost,
          remoteOpenPath: toolbarState.remoteOpenPath,
          onOpenWorktree: onOpenWorktree,
          onOpenActionSelectionChanged: onOpenActionSelectionChanged,
          onRevealInFinder: onRevealInFinder
        )
      }
      ToolbarSpacer(.fixed)

      ToolbarItem {
        ScriptMenuHost(
          store: store,
          rootURL: toolbarState.rootURL,
          runningScriptIDs: toolbarState.runningScriptIDs,
          onRunScript: onRunScript,
          onRunNamedScript: onRunNamedScript,
          onStopScript: onStopScript,
          onStopRunScripts: onStopRunScripts,
          onManageRepoScripts: onManageRepoScripts,
          onManageGlobalScripts: onManageGlobalScripts
        )
      }

      TrailingStatusToolbarContent(
        pullRequest: toolbarState.pullRequest,
        repositoriesStore: repositoriesStore,
        terminalManager: terminalManager,
        inspectorPane: inspectorPane,
        inspectorPresented: inspectorPresented,
        onActivateInspector: onActivateInspector
      )
    }
  }

  /// Trailing git + notifications status toggles, always real controls (never skeletons).
  fileprivate struct TrailingStatusToolbarContent: ToolbarContent {
    let pullRequest: ForgePullRequest?
    let repositoriesStore: StoreOf<RepositoriesFeature>?
    let terminalManager: WorktreeTerminalManager
    let inspectorPane: WorktreeInspectorPane
    let inspectorPresented: Bool
    let onActivateInspector: (WorktreeInspectorPane) -> Void

    var body: some ToolbarContent {
      ToolbarItemGroup {
        // Translucent chrome-tracking highlight (whiteish on a dark terminal);
        // full-opacity tint reads as a stark solid pill against the glass.
        let chromeForeground = terminalManager.chromeOverlayTint()
        let chromeTint = chromeForeground.opacity(0.2)
        WorktreeFilesToolbarButton(
          isSelected: inspectorPresented && inspectorPane == .files,
          tint: chromeTint,
          foreground: chromeForeground,
          onActivate: { onActivateInspector(.files) }
        )
        WorktreeGitStatusButton(
          pullRequest: pullRequest,
          isSelected: inspectorPresented && inspectorPane == .git,
          tint: chromeTint,
          foreground: chromeForeground,
          onActivate: { onActivateInspector(.git) }
        )
        ToolbarNotificationsButtonHost(
          repositoriesStore: repositoriesStore,
          isSelected: inspectorPresented && inspectorPane == .notifications,
          tint: chromeTint,
          foreground: chromeForeground,
          onActivate: { onActivateInspector(.notifications) }
        )
      }
    }
  }

  static func makeToolbarTitleContent(
    selectedWorktree: Worktree,
    selectedRow: SelectedWorktreeSlice?,
    repositories: RepositoriesFeature.State,
    hideSubtitleOnMatch: Bool
  ) -> WorktreeToolbarTitleContent {
    let repositoryID = selectedRow?.repositoryID
    let repository = repositoryID.flatMap { repositories.repositories[id: $0] }
    let section = repositoryID.flatMap { repositories.sidebar.sections[$0] }
    let defaultName = repository?.name ?? selectedWorktree.repositoryRootURL.lastPathComponent
    let repositoryName = SidebarDisplayName.resolved(custom: section?.title, fallback: defaultName) ?? defaultName

    if selectedRow?.isFolder == true {
      // Folders use the per-row custom title (matches the sidebar's folder title position).
      let folderName =
        SidebarDisplayName.resolved(custom: selectedRow?.customTitle, fallback: repositoryName) ?? repositoryName
      return .folder(name: folderName, tint: selectedRow?.customTint, hostInfo: repository?.host?.displayAuthority)
    }

    let worktreeSubtitle: String? = {
      guard let selectedRow else { return nil }
      // Sole default worktree: nothing to disambiguate.
      if selectedRow.isMainWorktree,
        let repository,
        repository.worktrees.count == 1,
        !repositories.pendingWorktrees.contains(where: { $0.repositoryID == repository.id })
      {
        return nil
      }
      // Subtitle stays on the auto-derived disambiguator (sidebarDisplayName) so the chrome shows
      // identity context even when the user picked a custom title for the row.
      let worktreeName = selectedRow.sidebarDisplayName ?? "Default"
      let branchName = selectedWorktree.name
      let branchLastComponent = branchName.split(separator: "/").last.map(String.init) ?? branchName
      if hideSubtitleOnMatch, worktreeName == branchLastComponent { return nil }
      return worktreeName
    }()

    // Top text mirrors the sidebar title: custom override if set, else the literal branch name.
    // `branchName` stays on the real ref so VoiceOver announces "Branch <real-branch>" instead of
    // the user-typed override (which isn't a ref).
    let displayTitle =
      SidebarDisplayName.resolved(
        custom: selectedRow?.customTitle,
        fallback: selectedWorktree.name
      ) ?? selectedWorktree.name

    return .git(
      .init(
        displayTitle: displayTitle,
        branchName: selectedWorktree.name,
        repositoryName: repositoryName,
        repositoryColor: section?.color,
        worktreeSubtitle: worktreeSubtitle,
        worktreeTint: selectedRow?.customTint,
        accent: selectedRow?.accent ?? .default,
        rootURL: selectedWorktree.repositoryRootURL,
        hostInfo: repository?.host?.displayAuthority
      )
    )
  }

  fileprivate static func toolbarKind(
    for selectedWorktree: Worktree,
    selectedRow: SelectedWorktreeSlice?
  ) -> WorktreeToolbarState.Kind {
    guard selectedRow?.isFolder != true else { return .folder }
    guard let pullRequest = selectedRow?.pullRequest else {
      return .git(pullRequest: nil)
    }
    // Only surface the PR when its head branch matches the current
    // worktree, otherwise stale info sticks around after a rename
    // or branch switch.
    let matches = pullRequest.headRefName == nil || pullRequest.headRefName == selectedWorktree.name
    return .git(pullRequest: matches ? pullRequest : nil)
  }

  private func loadingInfo(
    for selectedRow: SelectedWorktreeSlice?,
    selectedWorktreeID: Worktree.ID?,
    repositories: RepositoriesFeature.State
  ) -> WorktreeLoadingInfo? {
    guard let selectedRow else { return nil }
    let repositoryName = repositories.repositoryName(for: selectedRow.repositoryID)
    switch selectedRow.lifecycle {
    case .deleting:
      return WorktreeLoadingInfo(
        name: selectedRow.name,
        repositoryName: repositoryName,
        kind: .removing(isFolder: selectedRow.isFolder)
      )
    case .archiving, .deletingScript:
      // The script runs in a terminal tab, so let the
      // terminal view show through instead of a loading overlay.
      return nil
    case .idle:
      return nil
    case .pending:
      break
    }
    if selectedRow.lifecycle.isPending {
      let pending = repositories.pendingWorktree(for: selectedWorktreeID)
      let progress = pending?.progress
      let displayName = progress?.worktreeName ?? selectedRow.name
      return WorktreeLoadingInfo(
        name: displayName,
        repositoryName: repositoryName,
        kind: .creating(
          WorktreeLoadingInfo.Progress(
            statusTitle: progress?.titleText ?? selectedRow.name,
            statusDetail: progress?.detailText ?? (selectedRow.subtitle ?? ""),
            statusCommand: progress?.commandText,
            statusLines: progress?.liveOutputLines ?? []
          )
        )
      )
    }
    return nil
  }

  /// `overrides` is passed in (never read from a local `@Shared` here): the
  /// shared reference is cached weakly, so constructing one per call would
  /// re-read the settings file on every render.
  static func resolveShortcutDisplay(
    for shortcut: AppShortcut,
    overrides: [AppShortcutID: AppShortcutOverride],
    fallback: String = "none"
  ) -> String {
    let display = shortcut.effective(from: overrides)?.display ?? fallback
    return display.isEmpty ? fallback : display
  }
}

// MARK: - Detail placeholder.

private struct FailedRepositoryDetailView: View {
  let repositoryID: Repository.ID
  let failureMessage: String?
  let requestRemove: () -> Void

  var body: some View {
    let path = URL(fileURLWithPath: repositoryID.rawValue).standardizedFileURL.path(percentEncoded: false)
    ContentUnavailableView {
      Label("Repository unavailable", systemImage: "exclamationmark.triangle.fill")
        .foregroundStyle(.pink)
    } description: {
      VStack(spacing: 6) {
        Text("Restore the repository to keep working here, or remove it from Supacode.")
        // Diagnostic surface for the underlying load failure (permission denied,
        // missing dir, etc) without disrupting the uniform layout.
        Text(path)
          .monospaced()
          .textSelection(.enabled)
          .help(failureMessage ?? "")
      }
    } actions: {
      Button(
        "Remove Repository…",
        systemImage: "folder.badge.minus",
        role: .destructive,
        action: requestRemove
      )
      .help("Remove this repository from Supacode. Files on disk are untouched.")
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

private struct MissingWorktreeDetailView: View {
  let worktree: Worktree
  let requestDelete: () -> Void

  var body: some View {
    ContentUnavailableView {
      Label("Working directory missing", systemImage: "exclamationmark.triangle.fill")
        .foregroundStyle(.orange)
    } description: {
      VStack(spacing: 6) {
        Text("Restore the directory to keep working here, or delete this worktree to clean up.")
        Text(worktree.workingDirectory.path(percentEncoded: false))
          .monospaced()
          .textSelection(.enabled)
      }
    } actions: {
      Button("Delete Worktree…", systemImage: "trash", role: .destructive, action: requestDelete)
        .help("Delete this worktree from Supacode.")
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

private struct DetailPlaceholderView: View {
  @State private var messageIndex = Int.random(in: 0..<Self.messages.count)

  private static let messages = [
    "Preparing your worktree…",
    "Getting your agents ready…",
    "Syncing git state…",
    "Indexing branches…",
    "Staging your workspace…",
    "Orchestrating terminals…",
    "Spinning up runners…",
    "Warming up shells…",
    "Aligning refs…",
    "Assembling task graph…",
    "Tuning buffers…",
    "Hydrating caches…",
    "Resolving merge conflicts telepathically…",
    "Teaching agents to say less…",
    "Removing \"you're absolutely right!\"…",
    "Evicting polite overcommit…",
    "Reducing agent flattery…",
    "Sharpening code opinions…",
    "Making the bots decisive…",
    "Debouncing Claude Code pleasantries…",
    "Calibrating Codex confidence…",
    "Pruning Claude Code hedges…",
    "Clearing Codex verbosity…",
    "Convincing Copilot to stop guessing…",
    "Telling Cursor to read the error message…",
    "Revoking Gemini's thesaurus access…",
  ]

  var body: some View {
    VStack(spacing: 12) {
      ProgressView()
        .controlSize(.large)
      Text(Self.messages[messageIndex])
        .appFont(.title3)
        .foregroundStyle(.secondary)
        .contentTransition(.numericText())
        .shimmer(isActive: true)
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .task {
      let clock = ContinuousClock()
      while !Task.isCancelled {
        try? await clock.sleep(for: .seconds(1.8))
        withAnimation(.easeInOut(duration: 0.25)) {
          // Pick a random index that differs from the current one.
          var next = Int.random(in: 0..<Self.messages.count - 1)
          if next >= messageIndex { next += 1 }
          messageIndex = next
        }
      }
    }
  }
}

// MARK: - Toolbar placeholder.

private struct ToolbarPlaceholderContent: ToolbarContent {
  /// Terminal-derived scheme for the `.navigation` item, whose detached host
  /// (`.sharedBackgroundVisibility(.hidden)`) ignores `window.appearance`.
  let scheme: ColorScheme
  // Omit the git + bell skeletons while a worktree loads (the real toggles are
  // appended by the toolbar) so the group isn't doubled; cold boot keeps them.
  var includesStatusSkeleton: Bool = true

  @Shared(.settingsFile) private var settingsFile

  var body: some ToolbarContent {
    ToolbarItem(placement: .navigation) {
      TerminalSchemeHost(scheme: scheme) {
        Button {
        } label: {
          HStack(spacing: 6) {
            Image(systemName: "arrow.trianglehead.branch")
              .foregroundStyle(.secondary)
            Text("feature/branch")
          }
          .appFont(.headline)
        }
        .redacted(reason: .placeholder)
        .shimmer(isActive: true)
        // `TerminalSchemeHost` re-hosts in a fresh `NSHostingView`, so the size
        // must be published inside the closure to travel with the content.
        .appChromeTextSize(settingsFile.global.chromeTextSize)
      }
    }
    .sharedBackgroundVisibility(.hidden)

    ToolbarSpacer(.flexible)

    ToolbarItemGroup {
      Button {
      } label: {
        Image(systemName: "doc.text")
      }
      .redacted(reason: .placeholder)
      .shimmer(isActive: true)
    }
    ToolbarSpacer(.fixed)

    ToolbarItem {
      Button {
      } label: {
        Image(systemName: "play")
      }
      .redacted(reason: .placeholder)
      .shimmer(isActive: true)
    }

    if includesStatusSkeleton {
      ToolbarItemGroup {
        // Mirror the trailing inspector toggles (files + git status + notifications).
        Button {
        } label: {
          Image(systemName: "list.bullet")
        }
        .redacted(reason: .placeholder)
        .shimmer(isActive: true)
        Button {
        } label: {
          Image(systemName: "arrow.trianglehead.branch")
        }
        .redacted(reason: .placeholder)
        .shimmer(isActive: true)
        Button {
        } label: {
          Image(systemName: "bell")
        }
        .redacted(reason: .placeholder)
        .shimmer(isActive: true)
      }
    }
  }
}

private struct MultiSelectedWorktreeSummary: Identifiable {
  let id: Worktree.ID
  let repositoryID: Repository.ID
  let kind: SidebarItemFeature.State.Kind
  let name: String
  let repositoryName: String?
}

private struct MultiSelectedWorktreesDetailView: View {
  let rows: [MultiSelectedWorktreeSummary]

  private let visibleRowsLimit = 8

  private var worktreeRows: [MultiSelectedWorktreeSummary] {
    rows.filter { $0.kind == .gitWorktree }
  }

  private var folderRows: [MultiSelectedWorktreeSummary] {
    rows.filter { $0.kind == .folder }
  }

  private var isMixedKindSelection: Bool {
    !worktreeRows.isEmpty && !folderRows.isEmpty
  }

  var body: some View {
    let archiveShortcut = KeyboardShortcut(.delete, modifiers: .command).display
    let deleteShortcut = KeyboardShortcut(.delete, modifiers: [.command, .shift]).display
    VStack(alignment: .leading, spacing: 20) {
      Text("\(rows.count) items selected")
        .appFont(.title3)

      if !worktreeRows.isEmpty {
        selectionSection(
          title: "Worktrees (\(worktreeRows.count))",
          rows: worktreeRows,
          actions: isMixedKindSelection
            ? []
            : [
              "Archive selected (\(archiveShortcut))",
              "Delete selected (\(deleteShortcut))",
              "Right-click any selected worktree to apply actions to all selected worktrees.",
            ]
        )
      }

      if !folderRows.isEmpty {
        selectionSection(
          title: "Folders (\(folderRows.count))",
          rows: folderRows,
          actions: isMixedKindSelection
            ? []
            : [
              "Remove selected from Supacode (\(deleteShortcut))",
              "Right-click any selected folder to remove them all from Supacode.",
            ]
        )
      }

      if isMixedKindSelection {
        VStack(alignment: .leading, spacing: 6) {
          Label("No bulk action available", systemImage: "exclamationmark.triangle")
            .appFont(.headline)
          Text(
            "Worktrees and folders don't share bulk actions. Deselect "
              + "one kind to archive/delete worktrees or remove folders."
          )
          .appFont(.caption)
          .foregroundStyle(.secondary)
        }
      }

      Spacer(minLength: 0)
    }
    .padding(20)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  @ViewBuilder
  private func selectionSection(
    title: String,
    rows: [MultiSelectedWorktreeSummary],
    actions: [String]
  ) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title)
        .appFont(.headline)
      ForEach(Array(rows.prefix(visibleRowsLimit))) { row in
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(row.name)
            .lineLimit(1)
          if let repositoryName = row.repositoryName, row.kind == .gitWorktree {
            Text(repositoryName)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
        }
        .appFont(.body)
      }
      if rows.count > visibleRowsLimit {
        Text("+\(rows.count - visibleRowsLimit) more")
          .appFont(.caption)
          .foregroundStyle(.secondary)
      }
      if !actions.isEmpty {
        VStack(alignment: .leading, spacing: 4) {
          Text("Available actions")
            .appFont(.subheadline)
            .foregroundStyle(.secondary)
          ForEach(actions, id: \.self) { action in
            Text(action)
          }
        }
        .appFont(.caption)
        .foregroundStyle(.secondary)
        .padding(.top, 4)
      }
    }
  }
}

/// Menu with primary action for opening the worktree in the toolbar.
/// Click opens the resolved editor; the submenu picks another, or Finder.
private struct OpenMenuView: View {
  let state: WorktreeDetailView.OpenMenuState
  let onOpenWorktree: (OpenWorktreeAction) -> Void
  let onOpenActionSelectionChanged: (OpenWorktreeAction) -> Void
  let onRevealInFinder: () -> Void
  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    let installed = state.installed
    let availableActions = installed.filter { $0 != .finder }
    let resolved = OpenWorktreeAction.availableSelection(state.selection, installed: installed)
    // The primary (single-click) action is the resolved selected editor
    // (Finder falls back to the first available editor). It is NOT substituted
    // when it can't open the worktree, which would diverge from ⌘O / the menu
    // bar; instead it's disabled and the user picks a capable editor from the
    // submenu.
    let primarySelection: OpenWorktreeAction? = resolved == .finder ? availableActions.first : resolved
    if let primarySelection {
      let canOpenPrimary = state.canOpen(primarySelection)
      Menu {
        Group {
          ForEach(availableActions) { action in
            let isDefault = action == primarySelection
            Button {
              onOpenActionSelectionChanged(action)
              onOpenWorktree(action)
            } label: {
              OpenWorktreeActionMenuLabelView(action: action)
            }
            .buttonStyle(.plain)
            .help(openActionHelpText(for: action, isDefault: isDefault))
            .disabled(!state.canOpen(action))
          }
          Divider()
          Button {
            onRevealInFinder()
          } label: {
            OpenWorktreeActionMenuLabelView(action: .finder)
          }
          .help("Reveal in Finder (\(revealInFinderShortcut))")
          .disabled(state.remoteOpenHost != nil)
        }
      } label: {
        // Icon-only toolbar label (icon + system chevron). Plain `Label`
        // with no `.labelStyle` so the toolbar collapses the title yet
        // leaves customization intact.
        Label {
          Text(primarySelection.labelTitle)
        } icon: {
          OpenWorktreeActionIcon(action: primarySelection)
        }
      } primaryAction: {
        // Single-click never opens an editor that can't reach the worktree;
        // the submenu stays available for picking a capable one.
        guard canOpenPrimary else { return }
        onOpenWorktree(primarySelection)
      }
      .help(openActionHelpText(for: primarySelection, isDefault: true))
    }
  }

  private var revealInFinderShortcut: String {
    WorktreeDetailView.resolveShortcutDisplay(
      for: AppShortcuts.revealInFinder,
      overrides: settingsFile.global.shortcutOverrides
    )
  }

  private func openActionHelpText(for action: OpenWorktreeAction, isDefault: Bool) -> String {
    if let reason = state.remoteOpenDisabledReason(action) { return reason }
    guard isDefault else { return action.title }
    let display = WorktreeDetailView.resolveShortcutDisplay(
      for: AppShortcuts.openWorktree,
      overrides: settingsFile.global.shortcutOverrides
    )
    return "\(action.title) (\(display))"
  }
}

/// Menu with primary action for running scripts in the toolbar.
/// Click runs the default script, stops running scripts, or opens settings;
/// long-press/arrow opens the full script list.
private struct ScriptMenu: View {
  let state: WorktreeDetailView.ScriptMenuState
  let onRunScript: () -> Void
  let onRunNamedScript: (ScriptDefinition) -> Void
  let onStopScript: (ScriptDefinition) -> Void
  let onStopRunScripts: () -> Void
  let onManageRepoScripts: () -> Void
  let onManageGlobalScripts: () -> Void
  @Shared(.settingsFile) private var settingsFile

  private var primaryScript: ScriptDefinition? {
    state.primaryScript
  }

  var body: some View {
    let hasRunning = state.hasRunningRunScript
    Menu {
      scriptButtons(for: state.repoScripts)
      let visibleGlobals = state.visibleGlobalScripts
      if !visibleGlobals.isEmpty {
        if !state.repoScripts.isEmpty {
          Divider()
        }
        Section("Global") {
          scriptButtons(for: visibleGlobals)
        }
      }
      if !state.allScripts.isEmpty {
        Divider()
      }
      Button("Manage Repo Scripts…") {
        onManageRepoScripts()
      }
      .help("Open repository settings to manage repo scripts.")
      Button("Manage Global Scripts…") {
        onManageGlobalScripts()
      }
      .help("Open settings to manage global scripts.")
    } label: {
      scriptLabel(hasRunning: hasRunning)
    } primaryAction: {
      if hasRunning {
        onStopRunScripts()
      } else {
        // The reducer decides: run the primary script, or open whichever settings pane
        // the user has to visit to configure one. Branching here too would answer from
        // an empty `repoScripts` while the repository's are still being read, and send
        // a repository that defines its own scripts to the global pane.
        onRunScript()
      }
    }
    .help(primaryHelpText(hasRunning: hasRunning))
  }

  @ViewBuilder
  private func scriptButtons(for scripts: [ScriptDefinition]) -> some View {
    ForEach(scripts) { script in
      let isRunning = state.runningScriptIDs.contains(script.id)
      let hasCommand = !script.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      Button {
        if isRunning {
          onStopScript(script)
        } else {
          onRunNamedScript(script)
        }
      } label: {
        Label {
          Text(isRunning ? "Stop \(script.displayName)" : script.displayName)
        } icon: {
          Image.tintedSymbol(
            isRunning ? "stop" : script.resolvedSystemImage,
            color: script.resolvedTintColor.nsColor,
          )
        }
      }
      .disabled(!isRunning && !hasCommand)
      .help(scriptButtonHelp(script: script, isRunning: isRunning, hasCommand: hasCommand))
    }
  }

  private func scriptButtonHelp(script: ScriptDefinition, isRunning: Bool, hasCommand: Bool) -> String {
    if isRunning { return "Stop \(script.displayName)." }
    if !hasCommand { return "\"\(script.displayName)\" has no command. Configure it in Settings." }
    return "Run \(script.displayName)."
  }

  @ViewBuilder
  private func scriptLabel(hasRunning: Bool) -> some View {
    let icon = hasRunning ? "stop" : (primaryScript?.resolvedSystemImage ?? "play")
    let label = hasRunning ? "Stop" : (primaryScript?.displayName ?? "Run")
    // Icon-only toolbar label (icon + system chevron). No `.labelStyle` so the
    // toolbar collapses the title while keeping customization intact.
    Label {
      Text(label)
    } icon: {
      Image(systemName: icon)
        .accessibilityHidden(true)
    }
  }

  private func primaryHelpText(hasRunning: Bool) -> String {
    let overrides = settingsFile.global.shortcutOverrides
    if hasRunning {
      let display = AppShortcuts.stopRunScript.effective(from: overrides)?.display ?? "none"
      return "Stop Script (\(display))"
    }
    guard primaryScript != nil else {
      return "Configure scripts in Settings."
    }
    let display = AppShortcuts.runScript.effective(from: overrides)?.display ?? "none"
    return "Run Script (\(display))"
  }
}

/// Composes the toolbar's own pieces rather than `WorktreeToolbarContent`,
/// whose menus now read the app store that a preview has no way to boot.
@MainActor
private struct WorktreeToolbarPreview: View {
  private let titleContent: WorktreeToolbarTitleContent
  private let openMenuState: WorktreeDetailView.OpenMenuState
  private let scriptMenuState: WorktreeDetailView.ScriptMenuState

  init() {
    titleContent = .git(
      .init(
        displayTitle: "feature/toolbar-preview",
        branchName: "feature/toolbar-preview",
        repositoryName: "supacode",
        repositoryColor: .blue,
        worktreeSubtitle: "toolbar-preview",
        worktreeTint: nil,
        accent: .pinned,
        rootURL: URL(fileURLWithPath: "/tmp/preview"),
        hostInfo: nil
      )
    )
    openMenuState = WorktreeDetailView.OpenMenuState(
      remoteOpenHost: nil,
      remoteOpenPath: "/tmp/preview",
      selection: .finder,
      installed: OpenWorktreeAction.menuOrder
    )
    scriptMenuState = WorktreeDetailView.ScriptMenuState(
      rootURL: URL(fileURLWithPath: "/tmp/preview"),
      repoScripts: [ScriptDefinition(kind: .run, command: "npm run dev")],
      hasLoadedRepoScripts: true,
      globalScripts: [],
      runningScriptIDs: []
    )
  }

  var body: some View {
    NavigationStack {
      Text("Worktree Toolbar")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .toolbar {
      ToolbarItem(placement: .navigation) {
        WorktreeToolbarTitleView(content: titleContent)
      }
      ToolbarSpacer(.flexible)
      ToolbarItem {
        OpenMenuView(
          state: openMenuState,
          onOpenWorktree: { _ in },
          onOpenActionSelectionChanged: { _ in },
          onRevealInFinder: {}
        )
      }
      ToolbarSpacer(.fixed)
      ToolbarItem {
        ScriptMenu(
          state: scriptMenuState,
          onRunScript: {},
          onRunNamedScript: { _ in },
          onStopScript: { _ in },
          onStopRunScripts: {},
          onManageRepoScripts: {},
          onManageGlobalScripts: {}
        )
      }
    }
    .frame(width: 900, height: 160)
  }
}

#Preview("Worktree Toolbar") {
  WorktreeToolbarPreview()
}

extension View {
  fileprivate func statusToastOverlay(store: StoreOf<RepositoriesFeature>) -> some View {
    overlay(alignment: .bottomTrailing) {
      StatusToastOverlay(store: store)
    }
  }
}

/// Observes only `statusToast`, so toast changes don't invalidate the detail body.
private struct StatusToastOverlay: View {
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    StatusToastView(toast: store.statusToast)
      .padding()
  }
}

struct StatusToastView: View {
  let toast: RepositoriesFeature.StatusToast?

  var body: some View {
    Group {
      if let toast {
        HStack(spacing: 6) {
          StatusToastIcon(toast: toast)
          Text(toast.message)
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .transition(.opacity)
      }
    }
    .animation(.easeInOut(duration: 0.2), value: toast)
  }
}

private struct StatusToastIcon: View {
  let toast: RepositoriesFeature.StatusToast

  var body: some View {
    switch toast {
    case .inProgress:
      ProgressView()
        .controlSize(.small)
    case .success:
      Image(systemName: "checkmark.circle.fill")
        .foregroundStyle(.green)
        .accessibilityHidden(true)
    case .info:
      Image(systemName: "info.circle.fill")
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
  }
}

extension RepositoriesFeature.StatusToast {
  var message: String {
    switch self {
    case .inProgress(let message), .success(let message), .info(let message):
      message
    }
  }
}
