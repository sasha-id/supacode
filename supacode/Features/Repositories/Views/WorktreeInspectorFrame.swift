import AppKit
import ComposableArchitecture
import OrderedCollections
import Sharing
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

extension WorktreeDetailView {
  /// The detail with its inspector column beside it.
  func inspectorFrame(
    repositoriesStore: StoreOf<RepositoriesFeature>,
    selectedWorktree: Worktree?,
    selectedRow: SelectedWorktreeSlice?,
    hasActiveWorktree: Bool,
    @ViewBuilder content: () -> some View
  ) -> some View {
    let repositories = repositoriesStore.state
    let pane = repositories.inspectorPane
    let isPresented = repositories.inspectorPresented
    let isCheckingPullRequest = Self.isCheckingPullRequest(
      selectedWorktree: selectedWorktree,
      selectedRow: selectedRow,
      repositories: repositories
    )
    let pullRequest = Self.inspectorPullRequest(
      selectedWorktree: selectedWorktree,
      selectedRow: selectedRow
    )
    let capabilities = Self.inspectorCapabilities(
      repositories: repositories, selectedWorktree: selectedWorktree)
    return content().inspector(
      isPresented: Binding(
        get: { isPresented },
        set: { repositoriesStore.send(.setInspectorPresented($0)) }
      )
    ) {
      WorktreeInspectorHost(
        store: store,
        pane: pane,
        isFolder: selectedRow?.isFolder == true,
        isCheckingPullRequest: isCheckingPullRequest,
        pullRequest: pullRequest,
        repositoriesStore: repositoriesStore,
        capabilities: capabilities,
        terminalManager: terminalManager,
        hasActiveWorktree: hasActiveWorktree,
        selectedWorktree: selectedWorktree,
        onPullRequestAction: { sendPullRequestAction($0, worktree: selectedWorktree) }
      )
      .inspectorColumnWidth(min: 280, ideal: 320, max: 480)
      // Match the inspector's accent to the terminal background; the appearance
      // is forced inside `WorktreeStatusInspectorContainer`.
      .tint(terminalManager.chromeOverlayTint())
    }
  }

  /// Inspector host. Reads the installed editors and the resolved Open action in
  /// its own View body so installing an editor invalidates the inspector alone.
  struct WorktreeInspectorHost: View {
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
        onPullRequestAction: onPullRequestAction,
        onOpenFile: { store.send(.openFile($0, with: $1)) },
        onActivateFile: { store.send(.openFileFromExplorer($0)) },
        onOpenForgeSettings: { store.send(.settings(.setSelection(.forges))) }
      )
    }
  }

  private func sendPullRequestAction(
    _ action: RepositoriesFeature.PullRequestAction,
    worktree: Worktree?
  ) {
    guard let worktreeID = worktree?.id else { return }
    store.send(.repositories(.pullRequestAction(worktreeID, action)))
  }

  /// The selected worktree's pull request, shown in the inspector's git pane.
  static func inspectorPullRequest(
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
}
