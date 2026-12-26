import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

struct SidebarView: View {
  let appStore: StoreOf<AppFeature>
  @Bindable var store: StoreOf<RepositoriesFeature>
  let terminalManager: WorktreeTerminalManager
  @Environment(\.kitMetrics) private var metrics
  @State private var isNarrow = false

  var body: some View {
    let state = store.state
    let confirmAlert = state.confirmWorktreeAlert
    // Reducer-cached: deriving these from `sidebarItems` here would
    // observation-track every row and fan per-leaf ticks out to the whole List.
    let archiveTargets = state.sidebarSelectionSlice.archiveTargets
    let deleteTargets = state.sidebarSelectionSlice.deleteTargets

    return SidebarPaneContent(store: store, terminalManager: terminalManager)
      .safeAreaInset(edge: .top, spacing: 0) {
        SidebarFilterLine(store: appStore, repositoriesStore: store)
      }
      .safeAreaInset(edge: .bottom, spacing: 0) {
        VStack(spacing: 0) {
          SidebarDetailStrip(store: store)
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
        SidebarTopBar(store: appStore, repositoriesStore: store, isNarrow: isNarrow)
      }
      .sheet(item: $store.scope(state: \.remoteConnectionForm, action: \.remoteConnectionForm)) { formStore in
        RemoteConnectionFormView(store: formStore)
      }
      .sheet(item: $store.scope(state: \.cloneRepositoryForm, action: \.cloneRepositoryForm)) { formStore in
        CloneRepositoryFormView(store: formStore)
      }
      .focusedSceneAction(\.toggleNotificationsPaneAction, enabled: true) {
        store.send(.toggleNotificationsPane)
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
      .focusedAction(
        \.archiveWorktreeAction,
        enabled: !archiveTargets.isEmpty,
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
        enabled: !deleteTargets.isEmpty,
        token: deleteTargets
      ) {
        store.send(.requestDeleteSidebarItems(deleteTargets))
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
      SidebarListView(store: store, terminalManager: terminalManager)
    case .notifications:
      NotificationsSidebarView(store: store, terminalManager: terminalManager)
    }
  }
}
