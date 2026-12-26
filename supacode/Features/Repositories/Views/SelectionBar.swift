import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// What the bar below the list says and does while several rows are selected.
struct SelectionBarContent: Equatable {
  let count: Int
  let note: String?
  /// Every row that is not pinned, or all of them when they are.
  let pinTargets: [Worktree.ID]
  let isUnpin: Bool
  let archiveTargets: [RepositoriesFeature.ArchiveWorktreeTarget]
  /// An agent in one of them works or waits, so it is asked before.
  let archiveAsks: Bool
  let deleteTargets: [RepositoriesFeature.DeleteWorktreeTarget]
  /// The targets are folders, which leave only the list.
  let removesFolders: Bool

  var deleteTitle: String {
    removesFolders ? "Remove \(deleteTargets.count) from List…" : "Delete \(deleteTargets.count)…"
  }

  init(
    _ slice: SidebarSelectionSlice,
    status: (Worktree.ID) -> ActivityStatus,
    repositoryName: (Repository.ID) -> String
  ) {
    let rows = slice.rows
    let mains = rows.filter { $0.isMainWorktree && !$0.isFolder }
    let folders = rows.filter(\.isFolder)
    let folderIDs = Set(folders.map(\.id))
    count = rows.count
    let allPinned = rows.allSatisfy(\.isPinned)
    isUnpin = allPinned
    pinTargets = rows.filter { $0.isPinned == allPinned }.map(\.id)
    archiveTargets = slice.archiveTargets
    archiveAsks = slice.archiveTargets.contains { [.waiting, .working].contains(status($0.worktreeID)) }
    deleteTargets = slice.deleteTargets
    removesFolders = !deleteTargets.isEmpty && deleteTargets.allSatisfy { folderIDs.contains($0.worktreeID) }

    if mains.count == rows.count {
      note = "Main worktrees can only be pinned."
    } else if folders.count == rows.count {
      note = "Their files stay on disk."
    } else {
      let mainNote: String? =
        mains.count == 1
        ? "\(repositoryName(mains[0].repositoryID)) / \(mains[0].name) stays, it is the main worktree."
        : mains.isEmpty ? nil : "The \(mains.count) main worktrees stay."
      let folderNote: String? =
        folders.count == 1
        ? "The folder \(folders[0].name) can only be removed from the list."
        : folders.isEmpty ? nil : "The \(folders.count) folders can only be removed from the list."
      let notes = [mainNote, folderNote].compactMap(\.self)
      note = notes.isEmpty ? nil : notes.joined(separator: " ")
    }
  }
}

/// Below the list: the row under the pointer, or what to do with several.
struct SidebarFoot: View {
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    if store.sidebarSelectionSlice.rows.count > 1, store.sidebarPane == .worktrees {
      SelectionBar(store: store)
    } else {
      SidebarDetailStrip(store: store)
    }
  }
}

/// Follows the state of the selected rows only, and only while there are several.
struct SelectionBar: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  @Shared(.settingsFile) private var settingsFile
  let store: StoreOf<RepositoriesFeature>

  /// Back to the open worktree alone. The keyboard stays where it is.
  static func clear(_ store: StoreOf<RepositoriesFeature>) {
    guard let worktreeID = store.selectedWorktreeID else { return }
    store.send(.selectionChanged([.worktree(worktreeID)]))
  }

  var body: some View {
    let slice = store.sidebarSelectionSlice
    let statuses = slice.rows.map { store.sidebarItems[id: $0.id]?.activity.status ?? .idle }
    let statusByID = Dictionary(zip(slice.rows.map(\.id), statuses), uniquingKeysWith: { first, _ in first })
    let headings = store.sidebarStructure.headingByID
    let content = SelectionBarContent(
      slice,
      status: { statusByID[$0] ?? .idle },
      repositoryName: { headings[$0]?.name ?? "" }
    )
    VStack(alignment: .leading, spacing: metrics.space2) {
      // Without the keys, and at last without the marks, when the sidebar is narrow.
      ViewThatFits(in: .horizontal) {
        header(content.count, statuses: statuses, showsKey: true)
        header(content.count, statuses: statuses, showsKey: false)
        header(content.count, statuses: [], showsKey: false)
      }
      if let note = content.note {
        Text(note).foregroundStyle(theme.text2).lineLimit(3).help(note)
      }
      ViewThatFits(in: .horizontal) {
        HStack(spacing: metrics.space2) { actions(content, showsKey: true) }
        HStack(spacing: metrics.space1) { actions(content, showsKey: false) }
        VStack(alignment: .leading, spacing: metrics.space1) { actions(content, showsKey: false) }
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .kitFont(.body)
    .foregroundStyle(theme.text)
    .padding(EdgeInsets(top: 9, leading: metrics.space2, bottom: 10, trailing: metrics.space1))
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay(alignment: .top) { theme.line2.frame(height: 1) }
    .padding(.horizontal, metrics.space2)
    .background(theme.frame)
  }

  private func header(_ count: Int, statuses: [ActivityStatus], showsKey: Bool) -> some View {
    HStack(spacing: metrics.space2) {
      Text("\(count) selected").kitFont(.body, weight: .semibold).fixedSize()
      ForEach(Set(statuses).sorted { $0.urgency < $1.urgency }, id: \.self) { status in
        HStack(spacing: metrics.scaled(5)) {
          KitStatusMark(status)
          Text(statuses.count { $0 == status }, format: .number.grouping(.never)).kitFont(.mono).fixedSize()
        }
        .foregroundStyle(theme.text2)
        .accessibilityElement(children: .combine)
      }
      Spacer(minLength: 0)
      KitButton("Clear", kind: .plain, key: showsKey ? "Esc" : nil, help: "Keep only the open worktree selected") {
        Self.clear(store)
      }
    }
  }

  @ViewBuilder
  private func actions(_ content: SelectionBarContent, showsKey: Bool) -> some View {
    let overrides = settingsFile.global.shortcutOverrides
    KitButton(content.isUnpin ? "Unpin" : "Pin", icon: .pin) {
      store.send(.setWorktreesPinned(content.pinTargets, !content.isUnpin))
    }
    Spacer(minLength: 0)
    if !content.removesFolders, !content.archiveTargets.isEmpty || !content.deleteTargets.isEmpty {
      let key = AppShortcuts.archiveWorktree.effective(from: overrides)?.keyboardShortcut.kitHint
      let number = content.archiveTargets.isEmpty ? "" : " \(content.archiveTargets.count)"
      KitButton(
        "Archive\(number)\(content.archiveAsks ? "…" : "")", icon: .archive, key: showsKey ? key : nil,
        help: "Archive" + (showsKey ? "" : key.map { " (\($0))" } ?? "")
      ) {
        store.send(.requestArchiveWorktrees(content.archiveTargets))
      }
      .disabled(content.archiveTargets.isEmpty)
    }
    if !content.deleteTargets.isEmpty {
      let key = AppShortcuts.deleteWorktree.effective(from: overrides)?.keyboardShortcut.kitHint
      let verb = content.removesFolders ? "Remove" : "Delete"
      KitButton(
        content.deleteTitle, icon: content.removesFolders ? .minus : .trash,
        help: verb + (key.map { " (\($0))" } ?? "")
      ) {
        store.send(.requestDeleteSidebarItems(content.deleteTargets))
      }
    }
  }
}

/// The same for a right-click on one of the marked rows. The statuses are not read here, as there is a menu per row;
/// so Archive always says that it may ask.
struct SelectionMenuItems: View {
  @Shared(.settingsFile) private var settingsFile
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    let content = SelectionBarContent(
      store.sidebarSelectionSlice, status: { _ in .idle }, repositoryName: { _ in "" })
    let overrides = settingsFile.global.shortcutOverrides
    Button {
      store.send(.setWorktreesPinned(content.pinTargets, !content.isUnpin))
    } label: {
      Label("\(content.isUnpin ? "Unpin" : "Pin") \(content.pinTargets.count)", kitIcon: .pin)
    }
    if !content.archiveTargets.isEmpty || !content.deleteTargets.isEmpty { Divider() }
    if !content.archiveTargets.isEmpty {
      Button {
        store.send(.requestArchiveWorktrees(content.archiveTargets))
      } label: {
        Label("Archive \(content.archiveTargets.count)…", kitIcon: .archive)
      }
      .appKeyboardShortcut(AppShortcuts.archiveWorktree.effective(from: overrides))
    }
    if !content.deleteTargets.isEmpty {
      Button(role: .destructive) {
        store.send(.requestDeleteSidebarItems(content.deleteTargets))
      } label: {
        Label(content.deleteTitle, kitIcon: content.removesFolders ? .minus : .trash)
      }
      .appKeyboardShortcut(AppShortcuts.deleteWorktree.effective(from: overrides))
    }
  }
}
