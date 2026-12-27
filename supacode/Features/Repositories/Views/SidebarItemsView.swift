import ComposableArchitecture
import OrderedCollections
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// The rows below a repository's heading. Everything about their order and nesting comes from `SidebarStructure`.
struct SidebarItemsView: View {
  let repositoryID: Repository.ID
  let groups: [SidebarItemGroup]
  let context: SidebarListContext
  let isRepositoryRemoving: Bool
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    ForEach(groups) { group in
      SidebarItemGroupView(
        group: group, context: context, isRepositoryRemoving: isRepositoryRemoving, store: store)
    }
  }
}

private struct SidebarItemGroupView: View {
  let group: SidebarItemGroup
  let context: SidebarListContext
  let isRepositoryRemoving: Bool
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    // A no-op `.onMove` still steals the repo-level reorder gesture, so omit it where rows have no order of their
    // own. Name groups are one of those places: their rows are sorted by name.
    if group.nestedRows == nil, group.moveBehavior != .disabled {
      ForEach(group.rows) { row in
        rowView(row, moveMode: .conditional)
      }
      .onMove(perform: moveRows)
    } else {
      ForEach(group.rows) { row in
        rowView(row, moveMode: .alwaysDisabled)
      }
    }
  }

  @ViewBuilder
  private func rowView(_ row: SidebarBranchNesting.Row, moveMode: SidebarRowMoveMode) -> some View {
    switch row {
    case .leaf(let rowID, let depth, let displayName):
      SidebarItemRow(
        rowID: rowID,
        store: store,
        context: context.row(rowID),
        style: .nested(depth: depth),
        nestedName: displayName,
        isRepositoryRemoving: isRepositoryRemoving,
        moveMode: moveMode
      )
    case .groupHeader(let prefix, let components, let depth, let isCollapsed, _):
      SidebarNameGroupRow(
        repositoryID: group.repositoryID,
        prefix: prefix,
        title: components.isEmpty ? prefix : components.joined(separator: "/"),
        depth: depth,
        isCollapsed: isCollapsed,
        store: store
      )
    }
  }

  private func moveRows(_ offsets: IndexSet, _ destination: Int) {
    // `rowIDs` here is the post-hoisting visible list; the full bucket lives
    // on `sidebar.sections`. Translate against the full order so hoisted
    // siblings keep their relative positions across the move.
    let target: (repositoryID: Repository.ID, bucket: SidebarBucket)
    switch group.moveBehavior {
    case .disabled: return
    case .pinned(let id): target = (id, .pinned)
    case .unpinned(let id): target = (id, .unpinned)
    }
    guard
      let fullKeys = store.state.sidebar.sections[target.repositoryID]?
        .buckets[target.bucket]?.items.keys
    else { return }
    guard
      let translated = SidebarItemGroup.translateFilteredMove(
        offsets: offsets,
        destination: destination,
        visibleIDs: group.rowIDs,
        fullIDs: Array(fullKeys)
      )
    else { return }
    switch group.moveBehavior {
    case .disabled: return
    case .pinned(let id):
      store.send(.pinnedWorktreesMoved(repositoryID: id, translated.offsets, translated.destination))
    case .unpinned(let id):
      store.send(.unpinnedWorktreesMoved(repositoryID: id, translated.offsets, translated.destination))
    }
  }
}

/// The heading of a name group. Follows only the counts, never the rows it stands for.
private struct SidebarNameGroupRow: View {
  let repositoryID: Repository.ID
  let prefix: String
  let title: String
  let depth: Int
  let isCollapsed: Bool
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    let counts = store.statusCountsByRepositoryID[repositoryID]?.byBranchPrefix[prefix] ?? StatusCounts()
    Button {
      _ = withAnimation(.easeOut(duration: 0.2)) {
        store.send(
          .branchNestExpansionChanged(
            repositoryID: repositoryID, bucketID: .unpinned, prefix: prefix, isExpanded: isCollapsed))
      }
    } label: {
      SidebarNameGroupLabel(title: title, counts: counts, depth: depth, isCollapsed: isCollapsed)
    }
    .buttonStyle(.plain)
    .help(isCollapsed ? "Expand \(title)" : "Collapse \(title)")
    .accessibilityValue(isCollapsed ? "Collapsed" : "Expanded")
    .moveDisabled(true)
    .sidebarListRow()
  }
}

private struct SidebarNameGroupLabel: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let title: String
  let counts: StatusCounts
  let depth: Int
  let isCollapsed: Bool

  var body: some View {
    HStack(spacing: metrics.scaled(6)) {
      KitIcon(isCollapsed ? .right : .down, size: 12)
      Text(title).kitFont(.body).lineLimit(1)
      Text(counts[.all], format: .number.grouping(.never)).kitFont(.mono)
      Spacer(minLength: 0)
      if isCollapsed { KitStatusCounts(counts) }
    }
    .foregroundStyle(theme.text2)
    .padding(.leading, metrics.rowIndent(level: depth + 1))
    .padding(.trailing, metrics.space2)
    .frame(height: metrics.row)
    .kitRowGround()
    .accessibilityElement(children: .combine)
  }
}

enum SidebarRowMoveMode {
  case alwaysDisabled
  case alwaysEnabled
  case conditional
}

struct SidebarItemRow: View {
  let rowID: SidebarItemID
  let store: StoreOf<RepositoriesFeature>
  let context: SidebarRowContext
  let style: SidebarRowStyle
  var nestedName: String?
  let isRepositoryRemoving: Bool
  let moveMode: SidebarRowMoveMode
  /// A git repository without a heading has no other place for the repository's own actions.
  var standsForRepository = false
  var isRaised = false

  var body: some View {
    if let itemStore = store.scope(state: \.sidebarItems[id: rowID], action: \.sidebarItems[id: rowID]) {
      SidebarItemBody(
        store: itemStore,
        parentStore: store,
        context: context,
        style: style,
        nestedName: nestedName,
        isRepositoryRemoving: isRepositoryRemoving,
        moveMode: moveMode,
        standsForRepository: standsForRepository,
        isRaised: isRaised
      )
    }
  }
}

private struct SidebarItemBody: View {
  let store: StoreOf<SidebarItemFeature>
  let parentStore: StoreOf<RepositoriesFeature>
  let context: SidebarRowContext
  let style: SidebarRowStyle
  let nestedName: String?
  let isRepositoryRemoving: Bool
  let moveMode: SidebarRowMoveMode
  let standsForRepository: Bool
  let isRaised: Bool

  var body: some View {
    let rowID = store.state.id
    let lifecycle = store.lifecycle
    let moveDisabled: Bool =
      switch moveMode {
      case .alwaysDisabled: true
      case .alwaysEnabled: false
      case .conditional: isRepositoryRemoving || lifecycle.isTerminating
      }
    SidebarItemView(
      store: store, parentStore: parentStore, style: style, context: context, nestedName: nestedName
    )
    .onHover { SidebarViewState.shared.rowHovered(rowID, $0) }
    .onDisappear { SidebarViewState.shared.rowHovered(rowID, false) }
    .sidebarListRow(isRaised: isRaised)
    .tag(SidebarSelection.worktree(rowID))
    .id(rowID)
    .typeSelectEquivalent("")
    .moveDisabled(moveDisabled)
    .contextMenu {
      // Every field the menu branches on lives on the leaf, so the row body never
      // resolves a `Worktree` from the parent (which would observation-track the
      // whole repository roster from every row).
      SidebarRowMenu(
        row: SidebarContextRow(store.state),
        canMarkRead: store.activity.status.needsAttention || store.activity.status == .finished,
        pullRequest: store.pullRequest,
        isRepositoryRemoving: isRepositoryRemoving,
        standsForRepository: standsForRepository,
        store: parentStore
      )
    }
    .disabled(isRepositoryRemoving && store.lifecycle != .idle)
    .contentShape(.dragPreview, .rect)
    .contentShape(.interaction, .rect)
    .onDragSessionUpdated { session in
      let draggedIDs = Set(session.draggedItemIDs(for: Worktree.ID.self))
      let active: Bool
      switch session.phase {
      case .ended, .dataTransferCompleted:
        active = false
      default:
        active = draggedIDs.contains(rowID)
      }
      if active != store.isDragging {
        store.send(.dragSessionChanged(isDragging: active))
      }
    }
  }
}
