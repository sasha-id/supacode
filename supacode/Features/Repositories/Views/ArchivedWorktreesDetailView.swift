import AppKit
import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// The archive: found, brought back or deleted, one or several at once. Sorts and groups here, so only new data, the
/// search or a new day does it again, and not a selection or the clock.
struct ArchivedWorktreesDetailView: View {
  let store: StoreOf<RepositoriesFeature>
  let openSettings: () -> Void
  @State private var query = ""
  @State private var grouping = ArchiveList.Grouping.date
  @State private var today = Date.now

  var body: some View {
    let rows = store.state.archiveRows()
    ArchivePage(
      list: rows.isEmpty ? nil : ArchiveList(rows, query: query, grouping: grouping, now: today),
      store: store, openSettings: openSettings, query: $query, grouping: $grouping, today: $today
    )
  }
}

private struct ArchivePage: View {
  private enum Field {
    case search, list
  }

  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  /// `nil` when nothing is archived.
  let list: ArchiveList?
  let store: StoreOf<RepositoriesFeature>
  let openSettings: () -> Void
  @Binding var query: String
  @Binding var grouping: ArchiveList.Grouping
  @Binding var today: Date
  @State private var closedRepositoryIDs: Set<Repository.ID> = []
  @State private var selection: Set<Worktree.ID> = []
  @FocusState private var focus: Field?

  var body: some View {
    let confirmAlert = store.confirmWorktreeAlert
    let period = store.autoDeleteArchivedWorktreesAfterDays
    Group {
      if let list {
        // The ages and what is left.
        TimelineView(.everyMinute) { context in
          page(list, period: period, now: context.date)
            .onChange(of: Calendar.current.startOfDay(for: context.date)) { today = context.date }
        }
      } else {
        KitEmptyState("No archived worktrees", text: "Worktrees you archive are kept here.", icon: .archive)
      }
    }
    .kitFont(.body)
    .foregroundStyle(theme.text)
    .focusedSceneAction(\.confirmWorktreeAction, enabled: confirmAlert != nil, token: confirmAlert) {
      if let confirmAlert { store.send(.alert(.presented(confirmAlert))) }
    }
  }

  private func page(_ list: ArchiveList, period: AutoDeletePeriod?, now: Date) -> some View {
    // What a closed group or the search hides is not a target.
    let listed = list.groups.filter { !isClosed($0) }.flatMap(\.rows)
    let picked = listed.filter { selection.contains($0.id) && !$0.isBusy }
    let columns = ArchiveColumns(showsRepository: grouping == .date, showsDeletion: period != nil)
    return VStack(spacing: 0) {
      tools(period: period)
      if list.groups.isEmpty {
        KitEmptyState(
          "No results for “\(query.prefix(60))”", text: "Check the spelling or try another word.",
          icon: .search
        )
      } else {
        ArchiveColumnHeads(columns: columns)
        List(selection: $selection) {
          ForEach(list.groups) { group in
            groupHeading(group)
            if !isClosed(group) {
              ForEach(group.rows) { row in
                rowView(row, picked: picked, columns: columns, period: period, now: now)
              }
            }
          }
          .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(SidebarSelectionHighlightRemover())
        .environment(\.defaultMinListRowHeight, 1)
        .kitScrollLine()
        .focused($focus, equals: .list)
        .onKeyPress(keys: [.return, .escape], phases: .down) { press in
          handle(press.key, isCommand: press.modifiers.contains(.command), picked: picked)
          return .handled
        }
      }
      if !picked.isEmpty { selectionBar(picked) }
    }
    .focusedAction(\.deleteWorktreeAction, enabled: !picked.isEmpty, token: picked.map(\.id)) { delete(picked) }
  }

  private func isClosed(_ group: ArchiveList.Group) -> Bool {
    group.repositoryID.map(closedRepositoryIDs.contains) ?? false
  }

  private func tools(period: AutoDeletePeriod?) -> some View {
    HStack(spacing: metrics.space2) {
      KitSearchField("Search archived worktrees", text: $query, key: "⌘F")
        .focused($focus, equals: .search)
        .onKeyPress(.escape) {
          query = ""
          focus = .list
          return .handled
        }
        .frame(minWidth: metrics.scaled(140), maxWidth: metrics.scaled(280))
        .background {
          Button("Search Archived Worktrees") { focus = .search }
            .keyboardShortcut("f", modifiers: .command)
            .hidden()
        }
      KitSegmented("Group by", selection: $grouping, options: ArchiveList.Grouping.allCases, title: \.title)
      Spacer(minLength: 0)
      Text(period.map(Self.deletionText) ?? "Kept until you delete them").foregroundStyle(theme.text2).lineLimit(1)
      KitButton("Change…", kind: .plain, help: "Change when archived worktrees are deleted", action: openSettings)
    }
    .padding(.horizontal, metrics.space3)
    .padding(.vertical, metrics.scaled(10))
  }

  private static func deletionText(_ period: AutoDeletePeriod) -> String {
    "Deleted \(period.rawValue) day\(period.rawValue == 1 ? "" : "s") after archiving"
  }

  @ViewBuilder
  private func groupHeading(_ group: ArchiveList.Group) -> some View {
    Group {
      if let repositoryID = group.repositoryID {
        KitHeading(
          repository: group.title, color: group.rows.first?.color, count: group.rows.count,
          isExpanded: Binding(
            get: { !closedRepositoryIDs.contains(repositoryID) },
            set: { isOpen in
              if isOpen {
                closedRepositoryIDs.remove(repositoryID)
              } else {
                closedRepositoryIDs.insert(repositoryID)
              }
            }
          ),
          isOpaque: false)
      } else {
        KitHeading(group.title, count: group.rows.count, isOpaque: false)
      }
    }
    .sidebarListRow()
    .selectionDisabled()
  }

  private func rowView(
    _ row: ArchiveList.Row, picked: [ArchiveList.Row], columns: ArchiveColumns, period: AutoDeletePeriod?, now: Date
  ) -> some View {
    ArchiveRowView(
      row: row,
      columns: columns,
      archived: ArchiveList.archived(row.archivedAt, now: now),
      deletedIn: row.isBusy ? "Deleting" : ArchiveList.deletedIn(row.archivedAt, period: period, now: now),
      isSelected: selection.contains(row.id),
      isFocused: focus == .list && selection.contains(row.id),
      unarchive: { unarchive([row], open: false) },
      menuItems: { menuItems(for: row) }
    )
    .contextMenu {
      // The rows that are marked, when this is one of them.
      if picked.count > 1, picked.contains(where: { $0.id == row.id }) {
        Button {
          unarchive(picked, open: false)
        } label: {
          Label("Unarchive \(picked.count)", kitIcon: .undo)
        }
        Divider()
        Button(role: .destructive) {
          delete(picked)
        } label: {
          Label("Delete \(picked.count)…", kitIcon: .trash)
        }
      } else {
        menuItems(for: row)
      }
    }
    .sidebarListRow()
    .typeSelectEquivalent("")
  }

  @ViewBuilder
  private func menuItems(for row: ArchiveList.Row) -> some View {
    Group {
      Button {
        unarchive([row], open: false)
      } label: {
        Label("Unarchive", kitIcon: .undo)
      }
      Button {
        unarchive([row], open: true)
      } label: {
        Label("Unarchive and Open", kitIcon: .terminal)
      }
    }
    .disabled(row.isBusy)
    Divider()
    Button {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(row.name, forType: .string)
    } label: {
      Label("Copy Branch Name", kitIcon: .copy)
    }
    Button {
      if let folder = row.folder { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
    } label: {
      Label("Reveal in Finder", kitIcon: .folder)
    }
    .disabled(row.folder == nil)
    Divider()
    Button(role: .destructive) {
      delete([row])
    } label: {
      Label("Delete…", kitIcon: .trash)
    }
    .disabled(row.isBusy)
  }

  private func selectionBar(_ picked: [ArchiveList.Row]) -> some View {
    HStack(spacing: metrics.space2) {
      Text("\(picked.count) selected").kitFont(.body, weight: .semibold)
      KitButton("Clear", kind: .plain, key: "Esc") { selection = [] }
      Spacer(minLength: 0)
      KitButton("Delete \(picked.count)…", icon: .trash) { delete(picked) }
      KitButton("Unarchive \(picked.count)", kind: .primary, key: "↩") { unarchive(picked, open: false) }
    }
    .padding(.horizontal, metrics.space3)
    .padding(.vertical, metrics.scaled(10))
    .overlay(alignment: .top) { theme.line2.frame(height: 1) }
  }

  private func handle(_ key: KeyEquivalent, isCommand: Bool, picked: [ArchiveList.Row]) {
    if key == .return {
      unarchive(picked, open: isCommand)
    } else if !selection.isEmpty {
      selection = []
    } else {
      query = ""
    }
  }

  private func unarchive(_ rows: [ArchiveList.Row], open: Bool) {
    guard !rows.isEmpty else { return }
    selection.subtract(rows.map(\.id))
    store.send(
      .unarchiveWorktrees(rows.map { .init(worktreeID: $0.id, repositoryID: $0.repositoryID) }, open: open))
  }

  private func delete(_ rows: [ArchiveList.Row]) {
    guard !rows.isEmpty else { return }
    store.send(
      .requestDeleteSidebarItems(rows.map { .init(worktreeID: $0.id, repositoryID: $0.repositoryID) }))
  }
}

private struct ArchiveColumns: Equatable {
  let showsRepository: Bool
  let showsDeletion: Bool
}

private struct ArchiveColumnHeads: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let columns: ArchiveColumns

  var body: some View {
    HStack(spacing: metrics.space3) {
      Color.clear.frame(width: metrics.scaled(3), height: 1)
      Text("Name").frame(maxWidth: .infinity, alignment: .leading)
      if columns.showsRepository { Text("Repository").frame(width: metrics.scaled(116), alignment: .leading) }
      Text("Pull request").frame(width: metrics.scaled(96), alignment: .leading)
      Text("Archived").frame(width: metrics.scaled(100), alignment: .leading)
      if columns.showsDeletion { Text("Deleted in").frame(width: metrics.scaled(84), alignment: .leading) }
    }
    .kitFont(.small)
    .foregroundStyle(theme.text2)
    .lineLimit(1)
    .padding(.horizontal, metrics.space3)
    .frame(height: metrics.scaled(26))
    .overlay(alignment: .bottom) { theme.line.frame(height: 1) }
    .padding(.horizontal, metrics.space2)
    .accessibilityHidden(true)
  }
}

private struct ArchiveRowView<MenuItems: View>: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @State private var isHovered = false
  let row: ArchiveList.Row
  let columns: ArchiveColumns
  let archived: String
  let deletedIn: String?
  let isSelected: Bool
  let isFocused: Bool
  let unarchive: () -> Void
  @ViewBuilder let menuItems: MenuItems

  var body: some View {
    let showsActions = isHovered && !row.isBusy
    HStack(spacing: metrics.space3) {
      Group {
        if columns.showsRepository { KitStripe(row.color) } else { Color.clear.frame(height: 1) }
      }
      .frame(width: metrics.scaled(3))
      Group {
        if let title = row.customTitle { Text(title).help(row.name) } else { KitName(row.name) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if columns.showsRepository {
        Text(row.repositoryName).frame(width: metrics.scaled(116), alignment: .leading)
      }
      Text(row.isMerged ? "Merged" : "").frame(width: metrics.scaled(96), alignment: .leading)
      HStack(spacing: metrics.space3) {
        Text(archived).frame(width: metrics.scaled(100), alignment: .leading)
        if columns.showsDeletion {
          Text(deletedIn ?? "")
            .foregroundStyle(deletedIn == "Tomorrow" || deletedIn == "Today" ? theme.text : theme.text2)
            .frame(width: metrics.scaled(84), alignment: .leading)
        }
      }
      .opacity(showsActions ? 0 : 1)
    }
    .foregroundStyle(theme.text2)
    .lineLimit(1)
    .padding(.horizontal, metrics.space3)
    .frame(height: metrics.scaled(26))
    .overlay(alignment: .trailing) {
      // Hidden and not removed: the menu must outlive the pointer leaving the row while it is open.
      HStack(spacing: metrics.scaled(2)) {
        KitButton("Unarchive", key: "↩", action: unarchive)
        Menu {
          menuItems
        } label: {
          KitIcon(.more)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(KitChipButtonStyle())
        .fixedSize()
        .help("More")
        .accessibilityLabel("More")
      }
      .padding(.trailing, metrics.scaled(3))
      .opacity(showsActions ? 1 : 0)
      .allowsHitTesting(showsActions)
    }
    .kitRowGround(isSelected: isSelected, isFocused: isFocused)
    .onHover { isHovered = $0 }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(accessibilityLabel)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityAction(named: "Unarchive", unarchive)
  }

  private var accessibilityLabel: String {
    let deletion = deletedIn.map { row.isBusy ? $0 : "deleted in: \($0)" }
    return [
      row.customTitle ?? row.name, row.repositoryName, row.isMerged ? "merged" : nil,
      archived.isEmpty ? nil : "archived \(archived)", deletion,
    ].compactMap(\.self).joined(separator: ", ")
  }
}
