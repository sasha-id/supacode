import ComposableArchitecture
import Sharing
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

/// Which button in the bar above the sidebar is on.
enum SidebarSection: Equatable {
  case worktrees
  case notifications
  case archive

  init(_ state: RepositoriesFeature.State) {
    if state.sidebarPane == .notifications {
      self = .notifications
    } else {
      self = state.isShowingArchivedWorktrees ? .archive : .worktrees
    }
  }
}

/// The bar above the sidebar's list, beside the window buttons. Toolbar items, because the title bar takes every
/// click on a view that merely lies below it. The system hides them together with the sidebar.
struct SidebarTopBar: ToolbarContent {
  let store: StoreOf<AppFeature>
  let repositoriesStore: StoreOf<RepositoriesFeature>
  /// The system drops a toolbar item that does not fit as a whole, so a narrow sidebar gets a shorter one.
  let isNarrow: Bool

  var body: some ToolbarContent {
    ToolbarItem {
      SidebarSectionButtons(store: store, repositoriesStore: repositoriesStore, isNarrow: isNarrow)
    }
    .sharedBackgroundVisibility(.hidden)
    ToolbarSpacer(.flexible)
    ToolbarItem {
      SidebarHistoryButtons(store: store)
    }
    .sharedBackgroundVisibility(.hidden)
  }
}

private struct SidebarSectionButtons: View {
  @Environment(\.openWindow) private var openWindow
  let store: StoreOf<AppFeature>
  let repositoriesStore: StoreOf<RepositoriesFeature>
  let isNarrow: Bool

  var body: some View {
    let overrides = store.settings.shortcutOverrides
    let section = SidebarSection(repositoriesStore.state)
    HStack(spacing: 2) {
      KitToolButton(
        .list, label: "Worktrees",
        key: AppShortcuts.toggleLeftSidebar.effective(from: overrides)?.keyboardShortcut.kitHint,
        isOn: section == .worktrees, action: showWorktrees)
      SidebarBellButton(
        store: repositoriesStore,
        key: AppShortcuts.toggleNotificationsInspector.effective(from: overrides)?.keyboardShortcut.kitHint,
        isOn: section == .notifications)
      if !isNarrow {
        KitToolButton(
          .archive, label: "Archived worktrees",
          key: AppShortcuts.archivedWorktrees.effective(from: overrides)?.keyboardShortcut.kitHint,
          isOn: section == .archive, action: showArchive)
      }
      KitToolButton(
        .gear, label: "Settings", key: AppShortcuts.openSettings.effective(from: overrides)?.keyboardShortcut.kitHint
      ) {
        store.send(.settings(.setSelection(.general)))
        openWindow(id: WindowID.settings)
      }
    }
  }

  private func showWorktrees() {
    switch SidebarSection(repositoriesStore.state) {
    case .worktrees:
      break
    case .notifications:
      repositoriesStore.send(.toggleNotificationsPane)
    case .archive:
      let state = repositoriesStore.state
      let last = state.worktreeMRU.first { !state.isWorktreeArchived($0) }
      repositoriesStore.send(.selectWorktree(last, focusTerminal: true))
    }
  }

  private func showArchive() {
    if repositoriesStore.sidebarPane == .notifications {
      repositoriesStore.send(.toggleNotificationsPane)
    }
    repositoriesStore.send(.selectArchivedWorktrees)
  }
}

/// The only part of the bar that follows the agents.
private struct SidebarBellButton: View {
  let store: StoreOf<RepositoriesFeature>
  let key: String?
  let isOn: Bool
  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    // Without the list there is nothing the number could lead to.
    let count = settingsFile.global.inAppNotificationsEnabled ? store.agentOverview.attentionCount : 0
    KitToolButton(.bell, label: "Notifications", key: key, count: count, isOn: isOn) {
      store.send(.toggleNotificationsPane)
    }
  }
}

private struct SidebarHistoryButtons: View {
  let store: StoreOf<AppFeature>

  var body: some View {
    let menu = store.worktreeMenuSnapshot
    HStack(spacing: 2) {
      KitToolButton(
        .back, label: "Back",
        key: AppShortcuts.worktreeHistoryBack.effective(from: menu.shortcutOverrides)?.keyboardShortcut.kitHint
      ) {
        store.send(.repositories(.worktreeHistoryBack))
      }
      .disabled(!menu.canNavigateBackward)
      KitToolButton(
        .forward, label: "Forward",
        key: AppShortcuts.worktreeHistoryForward.effective(from: menu.shortcutOverrides)?.keyboardShortcut.kitHint
      ) {
        store.send(.repositories(.worktreeHistoryForward))
      }
      .disabled(!menu.canNavigateForward)
    }
  }
}
