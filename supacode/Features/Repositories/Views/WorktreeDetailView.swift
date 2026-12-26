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
            isLifecycleBusy: selectedSlice?.lifecycle.isBusy ?? false,
            ghosttyShortcuts: ghosttyShortcuts,
            commandKeyObserver: commandKeyObserver
          )
        },
        requestsFocus: shouldFocusTerminal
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
