import AppKit
import ComposableArchitecture
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// The right-click menu of a row: open and run, then name and colour, then archive and delete.
struct SidebarRowMenu: View {
  /// The right-clicked row, projected from its own leaf store: the menu resolves nothing from the parent's roster.
  let row: SidebarContextRow
  let canMarkRead: Bool
  let pullRequest: ForgePullRequest?
  let isRepositoryRemoving: Bool
  let standsForRepository: Bool
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    // Reducer-cached: resolving the selected rows here would observation-track the whole list.
    let rows = store.sidebarSelectionSlice.contextRows(rightClicked: row)
    if isRepositoryRemoving {
      SidebarCopyMenu(path: row.workingDirectoryPath)
    } else if rows.count > 1 {
      SidebarSelectionMenu(rows: rows, store: store)
    } else if row.isFailedCreation {
      FailedCreationActions(worktreeID: row.id, store: store)
    } else if row.lifecycle == .idle {
      SidebarSingleRowMenu(row: row, canMarkRead: canMarkRead, pullRequest: pullRequest, store: store)
    } else if row.id.isPending {
      SidebarPinButton(rows: [row], store: store)
      Divider()
      Button(role: .destructive) {
        store.send(.cancelPendingWorktree(row.id))
      } label: {
        Label("Cancel Creation", kitIcon: .close)
      }
      .help("Stop creating this worktree and clean up its files and branch")
    } else {
      if row.lifecycle.isPending { SidebarPinButton(rows: [row], store: store) }
      SidebarCopyMenu(path: row.workingDirectoryPath)
    }
    if standsForRepository {
      Divider()
      Menu("Repository") {
        SidebarRepositoryMenuItems(
          repositoryID: row.repositoryID, isRemoving: isRepositoryRemoving, isRemote: row.host != nil, store: store)
      }
    }
  }
}

private struct SidebarSingleRowMenu: View {
  let row: SidebarContextRow
  let canMarkRead: Bool
  let pullRequest: ForgePullRequest?
  let store: StoreOf<RepositoriesFeature>
  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    let actions = SidebarRowActions(rows: [row])
    if !row.isMissing { SidebarOpenMenuItems(row: row, store: store) }
    if let pullRequest {
      let title = pullRequest.numberSigil == "!" ? "Open Merge Request" : "Open Pull Request"
      Button {
        store.send(.pullRequestAction(row.id, .openOnGithub))
      } label: {
        Label(title, kitIcon: .pull)
      }
      .appKeyboardShortcut(key(AppShortcuts.openPullRequest))
    }
    if !row.isMissing {
      Button {
        store.send(.contextMenuRunScript(row.id))
      } label: {
        Label("Run Script", kitIcon: .run)
      }
      .appKeyboardShortcut(key(AppShortcuts.runScript))
    }
    if canMarkRead { SidebarMarkReadButton(rows: [row], store: store) }
    Divider()
    SidebarPinButton(rows: [row], store: store)
    nameItems(actions)
    Divider()
    SidebarArchiveDeleteButtons(actions: actions, isPlural: false, store: store)
  }

  @ViewBuilder
  private func nameItems(_ actions: SidebarRowActions) -> some View {
    if !row.isFolder, !row.isMissing, row.isAttached {
      Button {
        store.send(.requestRenameBranch(row.id, row.repositoryID))
      } label: {
        Label("Rename Branch…", kitIcon: .branch)
      }
    }
    if !actions.colours.isEmpty {
      Button {
        store.send(.beginRename(.worktree(row.id, row.repositoryID)))
      } label: {
        Label("Rename in Sidebar", kitIcon: .edit)
      }
      SidebarColourMenu(current: row.customTint, store: store) {
        SidebarColourTarget(worktrees: [row.deleteTarget])
      }
    }
    SidebarCopyMenu(path: row.workingDirectoryPath, branch: row.isFolder ? nil : row.name)
    if row.isFolder {
      if row.host != nil {
        Button {
          store.send(.requestEditRemoteRepository(row.repositoryID))
        } label: {
          Label("Edit Connection…", kitIcon: .remote)
        }
      }
      Button {
        store.send(.openRepositorySettings(row.repositoryID))
      } label: {
        Label("Folder Settings…", kitIcon: .gear)
      }
    }
  }

  private func key(_ shortcut: AppShortcut) -> AppShortcut? {
    shortcut.effective(from: settingsFile.global.shortcutOverrides)
  }
}

/// For several rows at once: every item says how many it is for.
private struct SidebarSelectionMenu: View {
  let rows: [SidebarContextRow]
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    let actions = SidebarRowActions(rows: rows)
    let tints = Set(actions.colours.map(\.customTint))
    SidebarMarkReadButton(rows: rows, store: store)
    SidebarPinButton(rows: actions.pins, store: store)
    if !actions.colours.isEmpty {
      SidebarColourMenu(current: tints.count == 1 ? actions.colours[0].customTint : nil, store: store) {
        SidebarColourTarget(worktrees: actions.colours.map(\.deleteTarget))
      }
    }
    Divider()
    SidebarArchiveDeleteButtons(actions: actions, isPlural: true, store: store)
  }
}

private struct SidebarMarkReadButton: View {
  let rows: [SidebarContextRow]
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    Button {
      store.send(.agentStatus(.markWorktreesRead(Set(rows.map(\.id)))))
    } label: {
      Label("Mark as Read", kitIcon: .check)
    }
  }
}

private struct SidebarPinButton: View {
  let rows: [SidebarContextRow]
  let store: StoreOf<RepositoriesFeature>

  var body: some View {
    if !rows.isEmpty {
      let areAllPinned = rows.allSatisfy(\.isPinned)
      let changed = areAllPinned ? rows : rows.filter { !$0.isPinned }
      let verb = areAllPinned ? "Unpin" : "Pin"
      Button {
        _ = withAnimation(.easeOut(duration: 0.2)) {
          store.send(.setWorktreesPinned(changed.map(\.id), !areAllPinned))
        }
      } label: {
        Label(rows.count == 1 ? verb : "\(verb) \(changed.count) \(noun)", kitIcon: .pin)
      }
    }
  }

  private var noun: String {
    let folders = rows.count(where: \.isFolder)
    return folders == 0 ? "Worktrees" : folders == rows.count ? "Folders" : "Items"
  }
}

private struct SidebarArchiveDeleteButtons: View {
  let actions: SidebarRowActions
  let isPlural: Bool
  let store: StoreOf<RepositoriesFeature>
  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    let overrides = settingsFile.global.shortcutOverrides
    let archives = actions.archives
    let deletes = actions.deletes
    if let first = archives.first {
      Button {
        if archives.count == 1 {
          store.send(.requestArchiveWorktree(first.id, first.repositoryID))
        } else {
          store.send(.requestArchiveWorktrees(archives.map(\.archiveTarget)))
        }
      } label: {
        Label(isPlural ? "Archive \(count(archives, "Worktree"))" : "Archive", kitIcon: .archive)
      }
      .appKeyboardShortcut(AppShortcuts.archiveWorktree.effective(from: overrides))
    }
    if let first = deletes.first {
      Button(role: .destructive) {
        if !isPlural, first.isFolder, first.host != nil {
          // A remote folder is the remote repository: that question says its files stay.
          store.send(.requestDeleteRepository(first.repositoryID))
        } else {
          store.send(.requestDeleteSidebarItems(deletes.map(\.deleteTarget)))
        }
      } label: {
        Label(deleteTitle, kitIcon: .trash)
      }
      .appKeyboardShortcut(AppShortcuts.deleteWorktree.effective(from: overrides))
    }
  }

  private var deleteTitle: String {
    if actions.removesFolders { return isPlural ? "Remove \(count(actions.deletes, "Folder"))…" : "Remove Folder…" }
    return isPlural ? "Delete \(count(actions.deletes, "Worktree"))…" : "Delete…"
  }

  private func count(_ rows: [SidebarContextRow], _ noun: String) -> String {
    "\(rows.count) \(noun)\(rows.count == 1 ? "" : "s")"
  }
}

private struct SidebarOpenMenuItems: View {
  let row: SidebarContextRow
  let store: StoreOf<RepositoriesFeature>
  @Shared(.settingsFile) private var settingsFile

  /// Resolved off the main actor by `.resolveOpenActions`: reading the repository's settings from here would load
  /// them from disk on every menu build. The fallback covers the time before the first result.
  private var usualAction: OpenWorktreeAction {
    let installed = store.installedOpenActions
    let selection =
      store.openActionByRepositoryID[row.repositoryID]
      ?? OpenWorktreeAction.unresolvedDefault(
        defaultEditorID: settingsFile.global.defaultEditorID, installed: installed)
    return OpenWorktreeAction.availableSelection(selection, installed: installed)
  }

  var body: some View {
    let overrides = settingsFile.global.shortcutOverrides
    let usual = usualAction
    Button {
      store.send(.contextMenuOpenWorktree(row.id, usual))
    } label: {
      Label("Open in \(usual.labelTitle)", kitIcon: .external)
    }
    .appKeyboardShortcut(AppShortcuts.openWorktree.effective(from: overrides))
    .help(help(for: usual))
    .disabled(!canOpen(usual))
    Menu {
      ForEach(store.installedOpenActions.filter { $0 != .finder }) { action in
        Button {
          store.send(.contextMenuOpenWorktree(row.id, action))
        } label: {
          OpenWorktreeActionMenuLabelView(action: action)
        }
        .help(help(for: action))
        .disabled(!canOpen(action))
      }
      Divider()
      Button {
        store.send(.contextMenuOpenWorktree(row.id, .finder))
      } label: {
        Label("Reveal in Finder", kitIcon: .folder)
      }
      .appKeyboardShortcut(AppShortcuts.revealInFinder.effective(from: overrides))
      .disabled(row.host != nil)
    } label: {
      Label("Open With", kitIcon: .window)
    }
  }

  /// Remote only through an editor whose Remote-SSH command can express the host.
  private func canOpen(_ action: OpenWorktreeAction) -> Bool {
    guard let host = row.host else { return true }
    return action.remoteOpenInvocation(host: host, remotePath: row.workingDirectoryPath) != nil
  }

  private func help(for action: OpenWorktreeAction) -> String {
    row.host.flatMap { action.remoteOpenDisabledReason(host: $0, remotePath: row.workingDirectoryPath) }
      ?? "Open in \(action.labelTitle)"
  }
}

private struct SidebarCopyMenu: View {
  let path: String?
  var branch: String?
  var name: String?

  var body: some View {
    Menu {
      if let path { Button("Path") { copy(path) } }
      if let branch { Button("Branch Name") { copy(branch) } }
      if let name { Button("Name") { copy(name) } }
    } label: {
      Label("Copy", kitIcon: .copy)
    }
  }

  private func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }
}

/// What a colour is for.
struct SidebarColourTarget {
  var worktrees: [RepositoriesFeature.DeleteWorktreeTarget] = []
  var repositoryID: Repository.ID?
}

/// None, the fixed colours, and the system's colour panel for any other.
struct SidebarColourMenu: View {
  @Environment(\.kitTheme) private var theme
  let current: RepositoryColor?
  let store: StoreOf<RepositoriesFeature>
  /// Asked when an item is chosen. The colour panel stays open and keeps the answer.
  let target: () -> SidebarColourTarget?

  var body: some View {
    Menu {
      item(nil) { Text("None") }
      ForEach(RepositoryColor.predefined + (current == .teal ? [.teal] : []), id: \.rawValue) { color in
        item(color) {
          Label {
            Text(color.displayName)
          } icon: {
            Image(nsImage: KitStripe.image(color, theme: theme)).renderingMode(.original)
          }
        }
      }
      Divider()
      Toggle(isOn: Binding(get: { current?.isCustom == true }, set: { _ in showPanel() })) {
        Label("Other…", kitIcon: .palette)
      }
    } label: {
      Label("Colour", kitIcon: .palette)
    }
  }

  private func item(_ color: RepositoryColor?, @ViewBuilder label: () -> some View) -> some View {
    Toggle(isOn: Binding(get: { current == color }, set: { _ in choose(color, for: target()) }), label: label)
  }

  private func choose(_ color: RepositoryColor?, for target: SidebarColourTarget?) {
    guard let target else { return }
    store.send(.setColor(color, worktrees: target.worktrees, repositoryID: target.repositoryID))
  }

  private func showPanel() {
    let chosen = target()
    SidebarColourPanel.shared.show(current?.color ?? .accentColor) { color in
      if let custom = RepositoryColor.custom(from: color) { choose(custom, for: chosen) }
    }
  }
}

/// The system's colour panel, for the rows it was opened for. Tells once per choice, not on every step of a drag.
@MainActor
private final class SidebarColourPanel: NSObject {
  static let shared = SidebarColourPanel()
  private var choose: ((Color) -> Void)?

  func show(_ color: Color, choose: @escaping (Color) -> Void) {
    let panel = NSColorPanel.shared
    // Setting the colour also calls the action.
    self.choose = nil
    panel.showsAlpha = false
    panel.isContinuous = false
    panel.color = NSColor(color)
    panel.setTarget(self)
    panel.setAction(#selector(colorChanged))
    self.choose = choose
    panel.makeKeyAndOrderFront(nil)
  }

  @objc private func colorChanged(_ panel: NSColorPanel) {
    choose?(Color(nsColor: panel.color))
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

/// The same for the three dots, the right-click menu, and the one row of a repository without a heading.
struct SidebarRepositoryMenuItems: View {
  let repositoryID: Repository.ID
  let isRemoving: Bool
  /// A remote repository has no settings here, and removing it leaves its files alone.
  let isRemote: Bool
  /// Not in the menu of the three dots: its keys work while it is closed, and there would be a second ⌘N.
  var showsKey = true
  let store: StoreOf<RepositoriesFeature>
  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    let newWorktree = AppShortcuts.newWorktree.effective(from: settingsFile.global.shortcutOverrides)
    Button {
      store.send(.createRandomWorktreeInRepository(repositoryID))
    } label: {
      Label("New Worktree…", kitIcon: .plus)
    }
    .appKeyboardShortcut(showsKey ? newWorktree : nil)
    .disabled(isRemoving)
    if !isRemote {
      Button {
        guard let url = store.state.repositories[id: repositoryID]?.localRootURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
      } label: {
        Label("Reveal in Finder", kitIcon: .folder)
      }
    }
    Button {
      _ = withAnimation(.easeInOut(duration: 0.2)) { store.send(.collapseOtherRepositories(repositoryID)) }
    } label: {
      Label("Collapse Others", kitIcon: .list)
    }
    Divider()
    nameItems
    Divider()
    Button(role: .destructive) {
      store.send(.requestDeleteRepository(repositoryID))
    } label: {
      Label(isRemote ? "Remove Remote Repository…" : "Remove Repository…", kitIcon: .trash)
    }
    .help(isRemote ? "Remove this remote repository (remote files are untouched)" : "Remove Repository")
    .disabled(isRemoving)
  }

  @ViewBuilder private var nameItems: some View {
    let heading = store.sidebarStructure.headingByID[repositoryID]
    Button {
      store.send(.beginRename(.repository(repositoryID)))
    } label: {
      Label("Rename in Sidebar", kitIcon: .edit)
    }
    .disabled(isRemoving)
    SidebarColourMenu(current: heading?.color, store: store) {
      SidebarColourTarget(repositoryID: repositoryID)
    }
    .disabled(isRemoving)
    SidebarCopyMenu(
      path: isRemote ? nil : store.repositories[id: repositoryID]?.localRootURL?.path(percentEncoded: false),
      name: heading?.name)
    if isRemote {
      Button {
        store.send(.requestEditRemoteRepository(repositoryID))
      } label: {
        Label("Edit Connection…", kitIcon: .remote)
      }
      .help("Edit the SSH server, port, user, or path")
      .disabled(isRemoving)
    } else {
      Button {
        store.send(.openRepositorySettings(repositoryID))
      } label: {
        Label("Repository Settings…", kitIcon: .gear)
      }
    }
  }
}
