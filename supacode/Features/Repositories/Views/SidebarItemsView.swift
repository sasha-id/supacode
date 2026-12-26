import AppKit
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
    .padding(.leading, metrics.scaled(21) + metrics.scaled(14) * CGFloat(depth))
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
    SidebarItemView(store: store, style: style, context: context, nestedName: nestedName)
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
        SidebarItemContextMenu(
          row: SidebarContextRow(store.state),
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

/// The one action that always applies, so a right-click is never a dead click.
private struct SidebarCopyPathnameButton: View {
  let path: String

  var body: some View {
    Button("Copy as Pathname", systemImage: "doc.on.doc") {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(path, forType: .string)
    }
  }
}

/// All there is to do with a creation that failed, in its menus and on its page.
struct FailedCreationActions: View {
  let worktreeID: Worktree.ID
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    Button("Edit…") { store.send(.reopenFailedCreation(worktreeID)) }
      .help("Open the New Worktree sheet with what was typed")
    Button("Discard", role: .destructive) { store.send(.dismissFailedCreation(worktreeID)) }
      .help("Remove this row; files and branches are left alone")
  }
}

private struct SidebarItemContextMenu: View {
  /// The right-clicked row, projected from its own leaf store. Sole input: the
  /// menu resolves nothing from the parent's repository roster.
  let row: SidebarContextRow
  let isRepositoryRemoving: Bool
  let standsForRepository: Bool
  let store: StoreOf<RepositoriesFeature>
  @Shared(.settingsFile) private var settingsFile

  private var rowID: SidebarItemID { row.id }
  private var repositoryID: Repository.ID { row.repositoryID }
  private var rowIsFolder: Bool { row.isFolder }

  /// A terminating row, or one whose repository is being removed, has nothing
  /// left to act on beyond copying its path; `body`'s reduced branch adds the
  /// pin toggle back for still-creating rows.
  private var isActionable: Bool { row.lifecycle == .idle && !isRepositoryRemoving }

  /// Resolved off the main actor by `.resolveOpenActions`: the repository-settings
  /// shared key caches its reference weakly, so reading it from here would re-run
  /// the key's disk load on every menu build. The fallback covers the window before
  /// the first resolution lands, and only ever offers an installed editor.
  private var openActionSelection: OpenWorktreeAction {
    store.openActionByRepositoryID[repositoryID]
      ?? OpenWorktreeAction.unresolvedDefault(
        defaultEditorID: settingsFile.global.defaultEditorID,
        installed: store.installedOpenActions
      )
  }

  var body: some View {
    actions
    if standsForRepository {
      Divider()
      Menu("Repository") {
        SidebarRepositoryMenuItems(
          repositoryID: repositoryID,
          isRemoving: isRepositoryRemoving,
          isRemote: row.host != nil,
          store: store
        )
      }
    }
  }

  @ViewBuilder
  private var actions: some View {
    // Reducer-cached: resolving the selected rows here would read
    // `sidebarItems[id:]` per row and observation-track the whole List.
    let slice = store.sidebarSelectionSlice
    let contextRows = slice.contextRows(rightClicked: row)
    let isBulkSelection = contextRows.count > 1
    if row.isFailedCreation, !isRepositoryRemoving {
      FailedCreationActions(worktreeID: rowID, store: store)
    } else if !isActionable {
      // Mirror the actionable path's mixed-selection suppression.
      if row.lifecycle.isPending, !isRepositoryRemoving, !(isBulkSelection && slice.hasMixedKindSelection) {
        pinActions(contextRows: contextRows, isBulkSelection: isBulkSelection)
      }
      SidebarCopyPathnameButton(path: row.workingDirectoryPath)
      // Materialized rows running their setup script share the `.pending`
      // lifecycle but are past cancelling; gate on the throwaway id.
      if !isBulkSelection, rowID.isPending, !isRepositoryRemoving {
        Divider()
        Button("Cancel Creation", systemImage: "xmark.circle", role: .destructive) {
          store.send(.cancelPendingWorktree(rowID))
        }
        .help("Stop creating this worktree and clean up its files and branch")
      }
    } else if isBulkSelection, slice.hasMixedKindSelection {
      // Folder and worktree actions don't compose, so the selection has none in
      // common; say so instead of putting up an empty menu.
      Button("No Actions for Mixed Selection") {}
        .disabled(true)
        .help("Folders and worktrees share no actions. Select one kind at a time.")
    } else {
      menuContents(
        contextRows: contextRows,
        isBulkSelection: isBulkSelection,
        isAllFoldersBulk: isBulkSelection && slice.isAllFoldersBulk,
        overrides: settingsFile.global.shortcutOverrides
      )
    }
  }

  @ViewBuilder
  private func menuContents(
    contextRows: [SidebarContextRow],
    isBulkSelection: Bool,
    isAllFoldersBulk: Bool,
    overrides: [AppShortcutID: AppShortcutOverride]
  ) -> some View {
    let archiveShortcut = AppShortcuts.archiveWorktree.effective(from: overrides)
    let deleteShortcut = AppShortcuts.deleteWorktree.effective(from: overrides)

    // Open actions stay shown for a remote row but `openActions` gates each
    // editor per-item via `canOpen` (Reveal in Finder is local-only), so no
    // blanket disable here.
    if !isBulkSelection, !row.isMissing {
      openActions(overrides: overrides)
      Divider()
    }

    pinActions(contextRows: contextRows, isBulkSelection: isBulkSelection)

    if !isBulkSelection {
      SidebarCopyPathnameButton(path: row.workingDirectoryPath)
      if !rowIsFolder {
        Button("Copy as Branch Name") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(row.name, forType: .string)
        }
      }
      if !rowIsFolder, !row.isMissing, row.isAttached {
        Button("Rename Branch…", systemImage: "pencil") {
          store.send(.requestRenameBranch(rowID, repositoryID))
        }
        .help("Rename the local branch for this worktree")
      }
      Divider()
      if rowIsFolder {
        // Folder rows render through SidebarItemRow, which reads customization from the per-row
        // bucket Item. Route through the same worktree path so the folder row picks up the title
        // / color the user picks (section.title would only tint a folder-section header, but
        // folder sections render with an empty header).
        Button("Customize Appearance…", systemImage: "paintbrush") {
          store.send(.requestCustomizeWorktree(rowID, repositoryID))
        }
        .help("Set a custom title or color")
        // Folder rows have no section ellipsis menu, so Settings lives here.
        Button("Folder Settings…", systemImage: "gear") {
          store.send(.openRepositorySettings(repositoryID))
        }
        .help("Open folder settings")
        // Remote folders have no section header either, so the connection editor
        // (offered on a git remote's section menu) lives here for them.
        if row.host != nil {
          Button("Edit Connection…", systemImage: "wifi") {
            store.send(.requestEditRemoteRepository(repositoryID))
          }
          .help("Edit the SSH server, port, user, or path")
        }
        Divider()
      } else if let singleRow = contextRows.first,
        !singleRow.isMainWorktree,
        !singleRow.lifecycle.isPending
      {
        Button("Customize Appearance…", systemImage: "paintbrush") {
          store.send(.requestCustomizeWorktree(rowID, repositoryID))
        }
        .help("Set a custom title or color")
        Divider()
      }
    }

    archiveAndDeleteActions(
      contextRows: contextRows,
      isBulkSelection: isBulkSelection,
      isAllFoldersBulk: isAllFoldersBulk,
      archiveShortcut: archiveShortcut,
      deleteShortcut: deleteShortcut
    )
  }

  @ViewBuilder
  private func archiveAndDeleteActions(
    contextRows: [SidebarContextRow],
    isBulkSelection: Bool,
    isAllFoldersBulk: Bool,
    archiveShortcut: AppShortcut?,
    deleteShortcut: AppShortcut?
  ) -> some View {
    let archiveTargets =
      contextRows
      .filter { !$0.isMainWorktree && $0.lifecycle == .idle }
      .map {
        RepositoriesFeature.ArchiveWorktreeTarget(
          worktreeID: $0.id,
          repositoryID: $0.repositoryID
        )
      }
    let deleteTargets =
      contextRows
      .filter { $0.lifecycle == .idle }
      .map {
        RepositoriesFeature.DeleteWorktreeTarget(
          worktreeID: $0.id,
          repositoryID: $0.repositoryID
        )
      }

    if !archiveTargets.isEmpty {
      let archiveLabel = isBulkSelection ? "Archive Worktrees…" : "Archive Worktree…"
      Button(archiveLabel, systemImage: "archivebox") {
        if archiveTargets.count == 1, let target = archiveTargets.first {
          store.send(.requestArchiveWorktree(target.worktreeID, target.repositoryID))
        } else {
          store.send(.requestArchiveWorktrees(archiveTargets))
        }
      }
      .appKeyboardShortcut(archiveShortcut)
    }
    if !isBulkSelection, rowIsFolder, row.host != nil {
      // A remote folder is the remote repository; its row has no section header,
      // so surface the dedicated remote-removal flow (and its clearer copy) here.
      Button("Remove Remote Repository…", systemImage: "trash", role: .destructive) {
        store.send(.requestDeleteRepository(repositoryID))
      }
      .help("Remove this remote repository (remote files are untouched)")
      .appKeyboardShortcut(deleteShortcut)
    } else if !deleteTargets.isEmpty {
      let deleteLabel =
        isBulkSelection
        ? (isAllFoldersBulk ? "Remove Folders…" : "Delete Worktrees…")
        : (rowIsFolder ? "Remove Folder…" : "Delete Worktree…")
      Button(deleteLabel, systemImage: "trash", role: .destructive) {
        store.send(.requestDeleteSidebarItems(deleteTargets))
      }
      .appKeyboardShortcut(deleteShortcut)
    }
  }

  @ViewBuilder
  private func pinActions(contextRows: [SidebarContextRow], isBulkSelection: Bool) -> some View {
    // Folder synthetic rows pass `isMainWorktree` by geometry but are pinnable; git "main" still
    // aren't. Pending rows pin too: the reducer parks the intent on the
    // `PendingWorktree` and lands it when the worktree materializes.
    let pinnableRows = contextRows.filter {
      !$0.isMainWorktree || $0.isFolder
    }
    if !pinnableRows.isEmpty {
      let allPinned = pinnableRows.allSatisfy(\.isPinned)
      let allFolders = pinnableRows.allSatisfy(\.isFolder)
      // Folder-only selection reads "Pin Folder" / "Pin Folders"; mixed or
      // git-only fall back to "Worktree" so the label stays accurate.
      let noun = allFolders ? "Folder" : "Worktree"
      if allPinned {
        let label = isBulkSelection ? "Unpin \(noun)s" : "Unpin \(noun)"
        Button(label, systemImage: "pin.slash") {
          for pinnableRow in pinnableRows {
            togglePin(for: pinnableRow.id, isPinned: true)
          }
        }
      } else {
        let label = isBulkSelection ? "Pin \(noun)s" : "Pin \(noun)"
        Button(label, systemImage: "pin") {
          for pinnableRow in pinnableRows where !pinnableRow.isPinned {
            togglePin(for: pinnableRow.id, isPinned: false)
          }
        }
      }
      Divider()
    }
  }

  @ViewBuilder
  private func openActions(overrides: [AppShortcutID: AppShortcutOverride]) -> some View {
    let installed = store.installedOpenActions
    let availableActions = installed.filter { $0 != .finder }
    let resolved = OpenWorktreeAction.availableSelection(openActionSelection, installed: installed)
    let primarySelection = resolved == .finder ? availableActions.first : resolved
    let openShortcut = AppShortcuts.openWorktree.effective(from: overrides)
    let revealShortcut = AppShortcuts.revealInFinder.effective(from: overrides)

    if let primarySelection {
      Button("Open with \(primarySelection.labelTitle)", systemImage: "arrow.up.right.square") {
        store.send(.contextMenuOpenWorktree(rowID, primarySelection))
      }
      .appKeyboardShortcut(openShortcut)
      .help("Open with \(primarySelection.labelTitle) (\(openShortcut?.display ?? "none"))")
      .disabled(!canOpen(primarySelection))
    }

    Menu("Open With") {
      ForEach(availableActions) { action in
        Button {
          store.send(.contextMenuOpenWorktree(rowID, action))
        } label: {
          OpenWorktreeActionMenuLabelView(action: action)
        }
        .help(openActionHelp(for: action))
        .disabled(!canOpen(action))
      }
    }

    Button("Reveal in Finder", systemImage: "folder") {
      store.send(.contextMenuOpenWorktree(rowID, .finder))
    }
    .appKeyboardShortcut(revealShortcut)
    .help("Reveal in Finder (\(revealShortcut?.display ?? "none"))")
    .disabled(row.host != nil)
  }

  /// Whether `action` can open this row: local opens everywhere, remote only
  /// via an editor whose Remote-SSH CLI can express the host.
  private func canOpen(_ action: OpenWorktreeAction) -> Bool {
    guard let host = row.host else { return true }
    return action.remoteOpenInvocation(host: host, remotePath: row.workingDirectoryPath) != nil
  }

  /// Tooltip for an "Open With" entry. A disabled VS Code family row on a
  /// non-default-port host explains the `~/.ssh/config` requirement; otherwise
  /// falls back to the plain action label.
  private func openActionHelp(for action: OpenWorktreeAction) -> String {
    if let host = row.host,
      let reason = action.remoteOpenDisabledReason(host: host, remotePath: row.workingDirectoryPath)
    {
      return reason
    }
    return "Open with \(action.labelTitle)"
  }

  private func togglePin(for worktreeID: Worktree.ID, isPinned: Bool) {
    _ = withAnimation(.easeOut(duration: 0.2)) {
      if isPinned {
        store.send(.unpinWorktree(worktreeID))
      } else {
        store.send(.pinWorktree(worktreeID))
      }
    }
  }
}
