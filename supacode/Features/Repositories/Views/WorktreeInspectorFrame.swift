import AppKit
import ComposableArchitecture
import OrderedCollections
import Sharing
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

extension WorktreeDetailView {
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
}
