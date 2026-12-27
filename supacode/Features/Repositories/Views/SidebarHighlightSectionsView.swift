import ComposableArchitecture
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// One group at the top of the sidebar, already ordered by `SidebarStructure`.
struct SidebarHighlightSection: View {
  let kind: SidebarStructure.HighlightKind
  let rowIDs: [Worktree.ID]
  let context: SidebarListContext
  let repositoryHighlightByID: [Repository.ID: SidebarHighlightRepoTag]
  /// The line below the last group.
  let hasDivider: Bool
  let isFiltered: Bool
  let isClosed: Bool
  /// In a narrow sidebar the repository goes below the name.
  let isNarrow: Bool
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    Section {
      if kind == .pinned, !isFiltered {
        SidebarPinnedHeading(count: rowIDs.count, isClosed: isClosed).sidebarListRow()
      } else if kind != .needsYou, !rowIDs.isEmpty {
        // "Needs you" has its heading above the list, where it stays while the rows scroll.
        SidebarGroupHeading(kind: kind, count: rowIDs.count, nextAgentKey: nil, isFiltered: isFiltered)
          .sidebarListRow()
      }
      if !isClosed {
        ForEach(rowIDs, id: \.self) { rowID in
          SidebarHighlightRow(
            rowID: rowID,
            context: context.row(rowID),
            repositoryHighlightByID: repositoryHighlightByID,
            isDimmed: kind == .working && !isFiltered,
            isNarrow: isNarrow,
            store: store
          )
        }
      }
      if hasDivider { KitDivider().sidebarListRow() }
    } header: {
      EmptyView()
    }
  }
}

/// "Needs you 3" with the key that goes there, or how to leave the filter.
struct SidebarGroupHeading: View {
  @Environment(\.kitMetrics) private var metrics
  let kind: SidebarStructure.HighlightKind
  let count: Int
  let nextAgentKey: String?
  let isFiltered: Bool

  var body: some View {
    KitHeading(kind.title, count: count) {
      if isFiltered {
        HStack(spacing: metrics.scaled(10)) {
          KitKeyHint("Esc")
          Text("shows all")
        }
      } else if let nextAgentKey {
        KitKeyHint(nextAgentKey)
          .help("\(AppShortcuts.jumpToLatestUnread.displayName) (\(nextAgentKey))")
      }
    }
  }
}

/// Opens and closes the group with a click. The arrow stands there only while it is closed.
private struct SidebarPinnedHeading: View {
  let count: Int
  let isClosed: Bool
  @Shared(.sidebarPinnedClosed) private var isPinnedClosed: Bool

  var body: some View {
    Button {
      $isPinnedClosed.withLock { $0 = !isClosed }
    } label: {
      KitHeading(SidebarStructure.HighlightKind.pinned.title, count: count) {
        if isClosed { KitIcon(.right, size: 12) }
      }
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .help(isClosed ? "Show pinned worktrees" : "Hide pinned worktrees")
    .accessibilityValue(isClosed ? "Collapsed" : "Expanded")
  }
}

/// Finds the repository in its own body, so that only this row follows its worktree.
private struct SidebarHighlightRow: View {
  let rowID: SidebarItemID
  let context: SidebarRowContext
  let repositoryHighlightByID: [Repository.ID: SidebarHighlightRepoTag]
  let isDimmed: Bool
  let isNarrow: Bool
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    let repository =
      store.scope(state: \.sidebarItems[id: rowID], action: \.sidebarItems[id: rowID])
      .flatMap { repositoryHighlightByID[$0.repositoryID] }
    SidebarItemRow(
      rowID: rowID,
      store: store,
      context: context,
      style: .group(
        repository: SidebarRowText.repository(repository?.repoName ?? "", host: repository?.hostInfo),
        isDimmed: isDimmed,
        // Name and computer need a line of their own.
        isNarrow: isNarrow || repository?.hostInfo != nil
      ),
      isRepositoryRemoving: false,
      moveMode: .alwaysDisabled,
      standsForRepository: repository?.isOneLine ?? false
    )
  }
}

extension SidebarStructure.HighlightKind {
  /// What the group holds, in the settings and as a tooltip.
  var note: String {
    switch self {
    case .needsYou: "Agents with a question, or that wait for a permission or a sign-in."
    case .failed: "Agents and scripts that failed."
    case .finished: "Finished work, until you look at it."
    case .pinned: "Off: pinned worktrees come first in their repository."
    case .working: "Worktrees where an agent or a script works."
    }
  }
}

/// The switches for the groups at the top, in both menus.
struct SidebarGroupToggles: View {
  var body: some View {
    Section("Show at the Top") {
      ForEach(SidebarStructure.HighlightKind.allCases, id: \.self) { SidebarGroupToggle(kind: $0) }
    }
  }
}

struct SidebarGroupToggle: View {
  private let kind: SidebarStructure.HighlightKind
  @Shared private var isOn: Bool

  init(kind: SidebarStructure.HighlightKind) {
    self.kind = kind
    _isOn = Shared(.sidebarGroup(kind))
  }

  var body: some View {
    Toggle(kind.title, isOn: Binding($isOn)).help(kind.note)
  }
}
