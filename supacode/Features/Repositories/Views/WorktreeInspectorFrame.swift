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
    hasActiveWorktree: Bool,
    room: ToolbarRoom,
    @ViewBuilder content: () -> some View
  ) -> some View {
    let repositories = repositoriesStore.state
    let selectedRow = repositories.selectedWorktreeSlice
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
    let capabilities = selectedRow.map { repositories.forgeCapabilities(for: $0.repositoryID) } ?? .github
    let isNarrow = room.isNarrow
    let host = WorktreeInspectorHost(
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
    // Match the inspector's accent to the terminal background; the appearance
    // is forced inside `WorktreeStatusInspectorContainer`.
    .tint(terminalManager.chromeOverlayTint())
    return content().inspector(
      isPresented: Binding(
        get: { isPresented && !isNarrow },
        set: { isShown in
          // A window that got narrow closes the column, not the pane.
          guard !room.isNarrow else { return }
          repositoriesStore.send(.setInspectorPresented(isShown))
        }
      )
    ) {
      host.inspectorColumnWidth(min: 280, ideal: 320, max: 480)
    }
    .overlay(alignment: .trailing) {
      if isPresented, isNarrow {
        InspectorOverlay(repositoriesStore: repositoriesStore, terminalManager: terminalManager) { host }
      }
    }
    .modifier(ToolbarRoomReader(room: room))
  }

  /// The pane in a narrow window: over the terminal, which keeps its size.
  private struct InspectorOverlay<Content: View>: View {
    @Environment(\.kitMetrics) private var metrics
    let repositoriesStore: StoreOf<RepositoriesFeature>
    let terminalManager: WorktreeTerminalManager
    @ViewBuilder let content: Content
    @Shared(.settingsFile) private var settingsFile

    var body: some View {
      content
        .environment(\.isInspectorOverTerminal, true)
        // The pane's own margin goes outside the surface.
        .padding([.trailing, .bottom], -6)
        .clipShape(.rect(cornerRadius: KitMetrics.popoverRadius))
        // Here for every pane and every state of it.
        .overlay(alignment: .topTrailing) { closeButton }
        .kitSurface(.message)
        .padding([.trailing, .bottom], 6)
        .frame(width: metrics.scaled(266))
        .onDisappear {
          Task { @MainActor in returnKeyboard() }
        }
    }

    private var closeButton: some View {
      let isFiles = repositoriesStore.inspectorPane == .files
      let shortcut = isFiles ? AppShortcuts.toggleFilesInspector : AppShortcuts.togglePullRequestInspector
      return KitToolButton(
        .close, label: "Close", key: shortcut.effective(from: settingsFile.global.shortcutOverrides)?.display
      ) { repositoriesStore.send(.setInspectorPresented(false)) }
      // As high as the pane's header.
      .frame(height: isFiles ? metrics.tabStrip : metrics.scaled(40))
      .padding(.trailing, metrics.scaled(6))
    }

    /// The window holds the keyboard itself only when the view that had it is gone.
    private func returnKeyboard() {
      guard let window = NSApp.keyWindow, window.firstResponder === window,
        let selected = repositoriesStore.selectedWorktreeID
      else { return }
      terminalManager.hostIfExists(for: selected)?.focusSelectedTab()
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

  /// Whether a pull-request refresh is in flight for the selected worktree's repo.
  private static func isCheckingPullRequest(
    selectedWorktree: Worktree?,
    selectedRow: SelectedWorktreeSlice?,
    repositories: RepositoriesFeature.State
  ) -> Bool {
    guard selectedWorktree != nil, let selectedRow, !selectedRow.isFolder else { return false }
    return repositories.inFlightPullRequestRefreshRepositoryIDs.contains(selectedRow.repositoryID)
  }
}

extension EnvironmentValues {
  /// The pane lies over the terminal and has a close button at its top right.
  @Entry var isInspectorOverTerminal = false
}

/// Keeps the end of a pane's header free for the close button.
struct InspectorCloseRoom: View {
  @Environment(\.isInspectorOverTerminal) private var isOverTerminal
  @Environment(\.kitMetrics) private var metrics

  var body: some View {
    if isOverTerminal { Color.clear.frame(width: metrics.toolWidth, height: 1) }
  }
}
