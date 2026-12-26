import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

struct SidebarView: View {
  let appStore: StoreOf<AppFeature>
  @Bindable var store: StoreOf<RepositoriesFeature>
  let terminalManager: WorktreeTerminalManager
  @Binding var visibility: NavigationSplitViewVisibility
  @Environment(\.kitMetrics) private var metrics
  @State private var isNarrow = false

  var body: some View {
    let state = store.state
    let confirmAlert = state.confirmWorktreeAlert

    // Not a safe area inset: the list would reach up under it as soon as no heading stands above the list, and the
    // room it then keeps free at its top showed as a gap.
    return VStack(spacing: 0) {
      SidebarFilterLine(store: appStore, repositoriesStore: store)
      SidebarPaneContent(store: store, terminalManager: terminalManager)
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      VStack(spacing: 0) {
        SidebarBottomCardView(store: appStore)
        SidebarFoot(store: store)
        SidebarMessagesView(store: store)
      }
    }
    // Changes only when the width crosses the limit, not on every step of a drag.
    .onGeometryChange(for: Bool.self) { [limit = metrics.scaled(250)] in
      $0.size.width < limit
    } action: {
      isNarrow = $0
    }
    .toolbar {
      SidebarTopBar(
        store: appStore, repositoriesStore: store, isNarrow: isNarrow, visibility: $visibility)
    }
    .sheet(item: $store.scope(state: \.remoteConnectionForm, action: \.remoteConnectionForm)) { formStore in
      RemoteConnectionFormView(store: formStore)
    }
    .sheet(item: $store.scope(state: \.cloneRepositoryForm, action: \.cloneRepositoryForm)) { formStore in
      CloneRepositoryFormView(store: formStore)
    }
    .focusedSceneAction(
      \.confirmWorktreeAction,
      enabled: confirmAlert != nil,
      token: confirmAlert
    ) {
      if let alert = confirmAlert {
        store.send(.alert(.presented(alert)))
      }
    }
  }
}

/// Reads `sidebarPane` in its own body, so that switching the list leaves the sidebar's frame alone.
private struct SidebarPaneContent: View {
  let store: StoreOf<RepositoriesFeature>
  let terminalManager: WorktreeTerminalManager

  var body: some View {
    switch store.sidebarPane {
    case .worktrees:
      // Reducer-cached: deriving these from `sidebarItems` here would
      // observation-track every row and fan per-leaf ticks out to the whole List.
      let archiveTargets = store.sidebarSelectionSlice.archiveTargets
      let deleteTargets = store.sidebarSelectionSlice.deleteTargets
      // In the field ⌘⌫ deletes text.
      let isRenaming = store.renaming != nil
      // Only while the list shows what they act on.
      SidebarListView(store: store, terminalManager: terminalManager)
        .focusedAction(
          \.archiveWorktreeAction,
          enabled: !archiveTargets.isEmpty && !isRenaming,
          token: archiveTargets
        ) {
          if archiveTargets.count == 1, let target = archiveTargets.first {
            store.send(.requestArchiveWorktree(target.worktreeID, target.repositoryID))
          } else {
            store.send(.requestArchiveWorktrees(archiveTargets))
          }
        }
        .focusedAction(
          \.deleteWorktreeAction,
          enabled: !deleteTargets.isEmpty && !isRenaming,
          token: deleteTargets
        ) {
          store.send(.requestDeleteSidebarItems(deleteTargets))
        }
    case .notifications:
      NotificationsSidebarView(store: store, terminalManager: terminalManager)
    }
  }
}
