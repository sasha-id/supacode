import ComposableArchitecture
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// "Go to worktree" and the status filter above the list. Gone while there is nothing to find, and while the
/// notifications, which have their own title, take the place of the list.
struct SidebarFilterLine: View {
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<AppFeature>
  let repositoriesStore: StoreOf<RepositoriesFeature>

  var body: some View {
    if repositoriesStore.sidebarPane == .worktrees,
      !repositoriesStore.isInitialLoadComplete || !repositoriesStore.repositories.isEmpty
    {
      VStack(spacing: metrics.space1) {
        SidebarFindLine(store: store)
        HStack(spacing: metrics.space1) {
          SidebarStatusFilter(store: repositoriesStore)
          SidebarSortMenu()
        }
      }
      .padding(.horizontal, metrics.space2)
    }
  }
}

private struct SidebarFindLine: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<AppFeature>

  var body: some View {
    let menu = store.worktreeMenuSnapshot
    let find = AppShortcuts.worktreeSwitcher.effective(from: menu.shortcutOverrides)?.keyboardShortcut.kitHint
    HStack(spacing: metrics.space1) {
      Button {
        store.send(.commandPalette(.togglePresentInMode(.worktreeSwitcher)))
      } label: {
        HStack(spacing: metrics.scaled(7)) {
          KitIcon(.search)
          Text("Go to worktree").lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
          if let find { KitKeyHint(find) }
        }
        .foregroundStyle(theme.text2)
        .kitField()
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .help("Go to Worktree" + (find.map { " (\($0))" } ?? ""))
      .accessibilityLabel("Go to Worktree")
      KitToolButton(
        .plus, label: "New Worktree",
        key: AppShortcuts.newWorktree.effective(from: menu.shortcutOverrides)?.keyboardShortcut.kitHint
      ) {
        store.send(.repositories(.createRandomWorktree))
      }
      .disabled(!menu.canCreateWorktree)
    }
  }
}

private struct SidebarStatusFilter: View {
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    KitFilterBar(
      counts: store.statusCounts,
      selection: Binding(get: { store.statusFilter }, set: { store.send(.setStatusFilter($0)) })
    )
  }
}

/// Writes the same two settings as the View menu.
private struct SidebarSortMenu: View {
  @Shared(.sidebarNestWorktreesByBranch) private var nestWorktreesByBranch: Bool
  @Shared(.sidebarSectionSort) private var sectionSort: SidebarSectionSort

  var body: some View {
    Menu {
      Picker("Repositories", selection: Binding($sectionSort)) {
        ForEach(SidebarSectionSort.allCases) { Text($0.menuTitle).tag($0) }
      }
      .pickerStyle(.inline)
      Section("Worktrees") {
        Toggle("Group by Prefix", isOn: Binding($nestWorktreesByBranch))
      }
    } label: {
      KitIcon(.sort)
    }
    .menuStyle(.button)
    .menuIndicator(.hidden)
    .buttonStyle(KitChipButtonStyle())
    .fixedSize()
    .help("Sort and group")
    .accessibilityLabel("Sort and group")
  }
}
