import AppKit
import ComposableArchitecture
import OrderedCollections
import Sharing
import SupacodeSettingsShared
import SwiftUI

/// What the toolbar calls the selected worktree or folder, and what its menu acts on.
struct WorktreeToolbarTitle: Equatable {
  let worktreeID: Worktree.ID
  let repositoryID: Repository.ID
  /// The person's own title, else the branch, else the folder.
  let name: String
  /// Nil for a folder.
  let branchName: String?
  /// Nil for a folder.
  let repositoryName: String?
  let color: RepositoryColor?
  let host: RemoteHost?
  /// Nil while the worktree is being created.
  let path: String?
  /// The colour of the main worktree is the repository's.
  let isMainWorktree: Bool
  let canCustomize: Bool
  let canOpen: Bool
  let canRenameBranch: Bool
  let isFailedCreation: Bool

  var isFolder: Bool { branchName == nil }

  /// The whole branch and its repository, for a name cut in the toolbar.
  var tooltip: String {
    guard let branchName, let repositoryName else { return name }
    return "\(branchName)\n\(repositoryName)"
  }

  @MainActor
  init(row: SelectedWorktreeSlice, worktree: Worktree?, repositories: RepositoriesFeature.State) {
    let section = repositories.sidebar.sections[row.repositoryID]
    let branch = worktree?.name ?? row.name
    let repositoryName = repositories.repositoryName(for: row.repositoryID) ?? branch
    let isIdle = worktree != nil && row.lifecycle == .idle
    let canOpen = isIdle && worktree?.isMissing == false
    worktreeID = row.id
    repositoryID = row.repositoryID
    let fallback = row.isFolder ? repositoryName : branch
    name = SidebarDisplayName.resolved(custom: row.customTitle, fallback: fallback) ?? fallback
    branchName = row.isFolder ? nil : branch
    self.repositoryName = row.isFolder ? nil : repositoryName
    color = row.isFolder ? row.customTint ?? section?.color : section?.color
    host = repositories.repositories[id: row.repositoryID]?.host
    path = worktree?.location.workingDirectoryPath
    isMainWorktree = row.isMainWorktree
    canCustomize = isIdle
    self.canOpen = canOpen
    isFailedCreation = row.isFailedCreation
    canRenameBranch = canOpen && !row.isFolder && worktree?.isAttached == true
  }

  /// The worktree selected now; nil when none is, or it is gone.
  @MainActor
  static func selected(in repositories: RepositoriesFeature.State) -> Self? {
    guard let row = repositories.selectedWorktreeSlice, row.id == repositories.selectedWorktreeID,
      let worktree = repositories.worktree(for: row.id)
    else { return nil }
    return Self(row: row, worktree: worktree, repositories: repositories)
  }
}

/// Hosts toolbar item content in an `NSHostingView` pinned to the given
/// scheme's `NSAppearance`. A `.sharedBackgroundVisibility(.hidden)` item host
/// ignores `window.appearance` and follows the app appearance, and a plain
/// `.environment(\.colorScheme, _)` doesn't reach its AppKit-side dynamic color
/// resolution; pinning the hosting view's appearance covers both. When the
/// item is hosted in a borderless toolbar window (fullscreen strip, detached
/// item overlay), the host's content view is pinned too so the bar and its
/// sibling items follow the terminal scheme with it.
struct TerminalSchemeHost<Content: View>: NSViewRepresentable {
  let scheme: ColorScheme
  @ViewBuilder let content: Content

  func makeNSView(context: Context) -> SchemeHostingView<Content> {
    let view = SchemeHostingView(rootView: content)
    view.sizingOptions = .intrinsicContentSize
    view.appearance = NSAppearance(named: Self.appearanceName(for: scheme))
    view.schemeName = Self.appearanceName(for: scheme)
    return view
  }

  func updateNSView(_ nsView: SchemeHostingView<Content>, context: Context) {
    nsView.rootView = content
    // The toolbar re-renders often; only re-pin when the scheme actually flips
    // so unrelated updates don't force an effectiveAppearance re-resolve.
    let name = Self.appearanceName(for: scheme)
    if nsView.appearance?.name != name {
      nsView.appearance = NSAppearance(named: name)
    }
    nsView.schemeName = name
  }

  private static func appearanceName(for scheme: ColorScheme) -> NSAppearance.Name {
    scheme == .light ? .aqua : .darkAqua
  }
}

/// Pins the toolbar host it lands in to the terminal scheme. The main window
/// is left alone (WindowChromeApplier owns its appearance, same value); a
/// borderless host is the toolbar strip or item overlay, whose CONTENT VIEW
/// takes the pin. Never the window property itself: re-pinning the private
/// window makes AppKit rebuild its items, which re-triggers the pin in a loop.
final class SchemeHostingView<Content: View>: NSHostingView<Content> {
  var schemeName: NSAppearance.Name = .aqua {
    didSet {
      guard schemeName != oldValue else { return }
      pinToolbarHostAppearance()
    }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    pinToolbarHostAppearance()
  }

  private func pinToolbarHostAppearance() {
    guard let window, !window.styleMask.contains(.titled) else { return }
    guard let contentView = window.contentView, contentView.appearance?.name != schemeName else {
      return
    }
    contentView.appearance = NSAppearance(named: schemeName)
  }
}

/// The width of the detail column, written by the detail view and read only by the toolbar's leading part.
@MainActor
@Observable
final class ToolbarRoom {
  var width: CGFloat?

  /// An item wider than the space makes AppKit drop every item of the toolbar into its overflow menu, and they stay
  /// there. So the leading part is capped by what the items on the right leave over.
  static func leadingWidth(in width: CGFloat?, metrics: KitMetrics) -> CGFloat {
    guard let width else { return metrics.scaled(320) }
    return max(160, width - metrics.scaled(400))
  }

  /// The column's width without the window buttons, which stand over it while the sidebar is closed.
  nonisolated static func width(of proxy: GeometryProxy) -> CGFloat {
    let frame = proxy.frame(in: .global)
    return frame.minX < 1 ? frame.width - 130 : frame.width
  }
}

/// Name and agent state: the left part of the toolbar.
struct WorktreeToolbarLeadingView: View {
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<AppFeature>
  let repositoriesStore: StoreOf<RepositoriesFeature>
  let title: WorktreeToolbarTitle
  let scheme: ColorScheme
  let room: ToolbarRoom?

  var body: some View {
    HStack(spacing: metrics.scaled(10)) {
      // The question gives way before the name does.
      WorktreeToolbarTitleView(store: store, title: title).layoutPriority(1)
      ToolbarAgentStateView(store: store, repositoriesStore: repositoriesStore, worktreeID: title.worktreeID)
    }
    .frame(maxWidth: ToolbarRoom.leadingWidth(in: room?.width, metrics: metrics), alignment: .leading)
    // Draws nothing: it gives the toolbar's own window in full screen the terminal's appearance.
    .background { TerminalSchemeHost(scheme: scheme) { Color.clear }.allowsHitTesting(false) }
  }
}

/// Repository and branch, or the folder; opens the menu of the worktree.
struct WorktreeToolbarTitleView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<AppFeature>
  let title: WorktreeToolbarTitle

  /// What decides which menu items are on.
  private struct MenuIdentity: Hashable {
    let open: WorktreeDetailView.OpenMenuIdentity
    let hasPath: Bool
    let canOpen: Bool
    let canRenameBranch: Bool
    let canCustomize: Bool
    let failedCreationID: Worktree.ID?
  }

  var body: some View {
    let openState = WorktreeDetailView.OpenMenuState(
      remoteOpenHost: title.host,
      remoteOpenPath: title.path ?? "",
      selection: store.openActionSelection,
      installed: store.installedOpenActions
    )
    Menu {
      WorktreeToolbarTitleMenu(store: store, title: title, openState: openState)
    } label: {
      HStack(spacing: metrics.scaled(7)) {
        KitStripe(title.color)
        if let repositoryName = title.repositoryName {
          Text("\(repositoryName) /").foregroundStyle(theme.text2).lineLimit(1)
        }
        // Its own tooltip would hide the one with the repository.
        KitName(title.name, isLarge: true, weight: .medium).allowsHitTesting(false)
        if title.isFolder { Text("Folder").foregroundStyle(theme.text2).fixedSize() }
        if let host = title.host {
          Text("on \(host.displayAuthority)").foregroundStyle(theme.text2).lineLimit(1)
        }
      }
      .kitFont(.large)
      .foregroundStyle(theme.text)
      .frame(height: metrics.control)
      .contentShape(.rect)
    }
    .menuStyle(.button)
    .menuIndicator(.hidden)
    .buttonStyle(.plain)
    .help(title.tooltip)
    .accessibilityLabel(accessibilityLabel)
    // AppKit keeps the menu, and with it items that are off, until the view is a new one.
    .id(
      MenuIdentity(
        open: openState.menuIdentity, hasPath: title.path != nil, canOpen: title.canOpen,
        canRenameBranch: title.canRenameBranch, canCustomize: title.canCustomize,
        failedCreationID: title.isFailedCreation ? title.worktreeID : nil)
    )
    .transaction { $0.animation = nil }
  }

  private var accessibilityLabel: String {
    guard let branchName = title.branchName, let repositoryName = title.repositoryName else {
      return "Folder \(title.name)"
    }
    return "Branch \(branchName) in \(repositoryName)"
  }
}

private struct WorktreeToolbarTitleMenu: View {
  let store: StoreOf<AppFeature>
  let title: WorktreeToolbarTitle
  let openState: WorktreeDetailView.OpenMenuState
  @Shared(.settingsFile) private var settingsFile
  @FocusedValue(\.revealInSidebarAction) private var revealInSidebarAction

  var body: some View {
    if title.isFailedCreation {
      FailedCreationActions(
        worktreeID: title.worktreeID, store: store.scope(state: \.repositories, action: \.repositories))
    } else {
      worktreeItems
    }
  }

  @ViewBuilder private var worktreeItems: some View {
    if title.branchName != nil {
      Button {
        copy(selected?.branchName)
      } label: {
        Label("Copy Branch Name", kitIcon: .copy)
      }
    }
    Button {
      copy(selected?.path)
    } label: {
      Label("Copy Path", kitIcon: .link)
    }
    .disabled(title.path == nil)
    Button {
      // The window's action also opens a closed sidebar; a toolbar does not always see it.
      if let revealInSidebarAction {
        revealInSidebarAction()
      } else {
        store.send(.repositories(.revealSelectedWorktreeInSidebar))
      }
    } label: {
      Label("Reveal in Sidebar", kitIcon: .sidebar)
    }
    Divider()
    openItems
    Divider()
    if title.branchName != nil {
      Button {
        guard let selected else { return }
        store.send(.repositories(.requestRenameBranch(selected.worktreeID, selected.repositoryID)))
      } label: {
        Label("Rename Branch…", kitIcon: .edit)
      }
      .disabled(!title.canRenameBranch)
    }
    SidebarColourMenu(current: colour) { color in
      guard let selected else { return }
      let isRepository = selected.isMainWorktree && !selected.isFolder
      let target = RepositoriesFeature.DeleteWorktreeTarget(
        worktreeID: selected.worktreeID, repositoryID: selected.repositoryID)
      store.send(
        .repositories(
          .setColor(
            color, worktrees: isRepository ? [] : [target],
            repositoryID: isRepository ? selected.repositoryID : nil)))
    }
    .disabled(!title.canCustomize)
  }

  @ViewBuilder private var openItems: some View {
    let state = openState
    let editors = state.installed.filter { $0 != .finder }
    let resolved = OpenWorktreeAction.availableSelection(state.selection, installed: state.installed)
    let overrides = settingsFile.global.shortcutOverrides
    if let editor = resolved == .finder ? editors.first : resolved {
      Button {
        store.send(.openWorktree(editor))
      } label: {
        Label("Open in \(editor.labelTitle)", kitIcon: .external)
      }
      .appKeyboardShortcut(AppShortcuts.openWorktree.effective(from: overrides))
      .disabled(!title.canOpen || !state.canOpen(editor))
      .help(state.remoteOpenDisabledReason(editor) ?? "Open in \(editor.labelTitle)")
    }
    Menu {
      ForEach(editors) { editor in
        Button {
          store.send(.openActionSelectionChanged(editor))
          store.send(.openWorktree(editor))
        } label: {
          OpenWorktreeActionMenuLabelView(action: editor)
        }
        .disabled(!state.canOpen(editor))
        .help(state.remoteOpenDisabledReason(editor) ?? "Open in \(editor.labelTitle)")
      }
    } label: {
      Label("Open With", kitIcon: .window)
    }
    .disabled(!title.canOpen || editors.isEmpty)
    Button {
      store.send(.revealInFinder)
    } label: {
      Label("Reveal in Finder", kitIcon: .folder)
    }
    .appKeyboardShortcut(AppShortcuts.revealInFinder.effective(from: overrides))
    .disabled(!title.canOpen || title.host != nil)
  }

  /// What an action works on. AppKit can keep the menu of the worktree before, so never use `title` in an action; the
  /// open and reveal actions take the selected worktree in the reducer.
  private var selected: WorktreeToolbarTitle? { .selected(in: store.repositories) }

  /// The repository's for its main worktree, which has none of its own.
  private var colour: RepositoryColor? {
    guard let row = store.repositories.selectedWorktreeSlice else { return nil }
    guard row.isMainWorktree, !row.isFolder else { return row.customTint }
    return store.repositories.sidebar.sections[row.repositoryID]?.color
  }

  private func copy(_ text: String?) {
    guard let text else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }
}

enum GitHubOwnerAvatar {
  static func url(for rootURL: URL, gitClient: GitClientDependency) async -> URL? {
    guard let info = await gitClient.remoteInfo(rootURL) else { return nil }
    return URL(string: "https://github.com/\(info.owner).png?size=64")
  }
}
