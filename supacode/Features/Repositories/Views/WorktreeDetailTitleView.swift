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
    let place = host.map { " on \($0.displayAuthority)" } ?? ""
    guard let branchName, let repositoryName else { return name + place }
    return "\(branchName)\(place)\n\(repositoryName)"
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

/// The width of the detail with its inspector, which the toolbar stands over.
@MainActor
@Observable
final class ToolbarRoom {
  /// In steps of 10 points, so that a window being resized redraws little. Nil until measured.
  private(set) var width: CGFloat?
  /// The pane lies over the terminal. By the width alone: an agent that starts must not resize a terminal.
  private(set) var isNarrow = false

  func update(width: CGFloat, scale: CGFloat) {
    let step = (width / 10).rounded(.down) * 10
    if self.width != step { self.width = step }
    let isNarrow = !ToolbarFit(width: width / scale).showsButtons
    if self.isNarrow != isNarrow { self.isNarrow = isNarrow }
  }

  /// Both parts of the toolbar ask with the same values in the same pass, so they never take each other's place.
  func fit(
    _ tools: ToolbarTools, button: ToolbarScripts.Button, repositoriesStore: StoreOf<RepositoriesFeature>,
    scale: CGFloat
  ) -> ToolbarFit {
    let item: StoreOf<SidebarItemFeature>? = repositoriesStore.scope(
      state: \.sidebarItems[id: tools.worktreeID], action: \.sidebarItems[id: tools.worktreeID])
    return ToolbarFit(
      width: (width ?? 400) / scale,
      otherStates: item.map { ToolbarAgentState.others(in: $0.state).count } ?? 0,
      runLabel: tools.isActive ? button.labelWidth : 0)
  }

  /// The column's width without the window buttons, which stand over it while the sidebar is closed.
  nonisolated static func width(of proxy: GeometryProxy) -> CGFloat {
    let frame = proxy.frame(in: .global)
    return frame.minX < 1 ? frame.width - 130 : frame.width
  }
}

/// Measures the detail for the toolbar.
struct ToolbarRoomReader: ViewModifier {
  @Environment(\.kitMetrics) private var metrics
  let room: ToolbarRoom

  func body(content: Content) -> some View {
    content
      .onGeometryChange(for: CGFloat.self, of: ToolbarRoom.width) { room.update(width: $0, scale: metrics.scale) }
      .onChange(of: metrics.scale) { _, scale in
        if let width = room.width { room.update(width: width, scale: scale) }
      }
  }
}

/// Name and agent state: the left part of the toolbar.
struct WorktreeToolbarLeadingView: View {
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<AppFeature>
  let repositoriesStore: StoreOf<RepositoriesFeature>
  let title: WorktreeToolbarTitle
  let tools: ToolbarTools
  let scheme: ColorScheme
  let room: ToolbarRoom

  var body: some View {
    let scale = metrics.scale
    let button = ToolbarScripts(store: store, tools: tools).button
    let fit = room.fit(tools, button: button, repositoriesStore: repositoriesStore, scale: scale)
    let width = fit.leadingWidth(in: (room.width ?? 400) / scale, runLabel: tools.isActive ? button.labelWidth : 0)
    HStack(spacing: metrics.scaled(10)) {
      // The question gives way before the name does.
      WorktreeToolbarTitleView(store: store, title: title, showsRepository: fit.showsRepository).layoutPriority(1)
      ToolbarAgentStateView(
        store: store, repositoriesStore: repositoriesStore, worktreeID: title.worktreeID, fit: fit)
    }
    .frame(maxWidth: width * scale, alignment: .leading)
    // Whatever the text is, it never lies over the right part.
    .clipped()
    // Draws nothing: it gives the toolbar's own window in full screen the terminal's appearance.
    .background { TerminalSchemeHost(scheme: scheme) { Color.clear }.allowsHitTesting(false) }
  }
}

/// The installed editors, and which of them can open the worktree.
struct ToolbarEditors {
  let all: [OpenWorktreeAction]
  /// The one ⌘O opens; Finder is an entry of its own.
  let usual: OpenWorktreeAction?
  private let host: RemoteHost?

  init(selection: OpenWorktreeAction, installed: [OpenWorktreeAction], host: RemoteHost?) {
    all = installed.filter { $0 != .finder }
    let resolved = OpenWorktreeAction.availableSelection(selection, installed: installed)
    usual = resolved == .finder ? all.first : resolved
    self.host = host
  }

  var isRemote: Bool { host != nil }

  /// The path does not matter for whether an editor can.
  func canOpen(_ editor: OpenWorktreeAction) -> Bool {
    host.map { editor.remoteOpenInvocation(host: $0, remotePath: "") != nil } ?? true
  }

  func disabledReason(_ editor: OpenWorktreeAction) -> String? {
    host.flatMap { editor.remoteOpenDisabledReason(host: $0, remotePath: "") }
  }
}

/// Repository and branch, or the folder; opens the menu of the worktree.
struct WorktreeToolbarTitleView: View {
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics
  let store: StoreOf<AppFeature>
  let title: WorktreeToolbarTitle
  let showsRepository: Bool

  /// What decides which menu items are on, and whose they are.
  private struct MenuIdentity: Hashable {
    let repositoryID: Repository.ID
    let host: RemoteHost?
    let usualEditor: OpenWorktreeAction?
    let editors: [OpenWorktreeAction]
    let hasPath: Bool
    let canOpen: Bool
    let canRenameBranch: Bool
    let canCustomize: Bool
    let failedCreationID: Worktree.ID?
  }

  var body: some View {
    let editors = ToolbarEditors(
      selection: store.openActionSelection, installed: store.installedOpenActions, host: title.host)
    Menu {
      WorktreeToolbarTitleMenu(store: store, title: title, editors: editors)
    } label: {
      HStack(spacing: metrics.scaled(7)) {
        KitStripe(title.color)
        if showsRepository, let repositoryName = title.repositoryName {
          Text("\(repositoryName) /").foregroundStyle(theme.text2).lineLimit(1)
        }
        // Its own tooltip would hide the one with the repository.
        KitName(title.name, isLarge: true, weight: .medium).allowsHitTesting(false)
        if title.isFolder { Text("Folder").foregroundStyle(theme.text2).fixedSize() }
        if let host = title.host {
          Text("on \(host.alias)").foregroundStyle(theme.text2).lineLimit(1)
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
        repositoryID: title.repositoryID, host: title.host, usualEditor: editors.usual, editors: editors.all,
        hasPath: title.path != nil, canOpen: title.canOpen, canRenameBranch: title.canRenameBranch,
        canCustomize: title.canCustomize,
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
  let editors: ToolbarEditors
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
    SidebarColourMenu(
      current: colour, store: store.scope(state: \.repositories, action: \.repositories)
    ) {
      guard let selected else { return nil }
      let isRepository = selected.isMainWorktree && !selected.isFolder
      let target = RepositoriesFeature.DeleteWorktreeTarget(
        worktreeID: selected.worktreeID, repositoryID: selected.repositoryID)
      return SidebarColourTarget(
        worktrees: isRepository ? [] : [target], repositoryID: isRepository ? selected.repositoryID : nil)
    }
    .disabled(!title.canCustomize)
  }

  @ViewBuilder private var openItems: some View {
    let overrides = settingsFile.global.shortcutOverrides
    let openKey = AppShortcuts.openWorktree.effective(from: overrides)
    if let editor = editors.usual {
      Button {
        store.send(.openWorktree(editor))
      } label: {
        Label("Open in \(editor.labelTitle)\(editors.isRemote ? " over SSH" : "")", kitIcon: .external)
      }
      .appKeyboardShortcut(openKey)
      .disabled(!title.canOpen || !editors.canOpen(editor))
      .help(editors.disabledReason(editor) ?? "Open in \(editor.labelTitle)")
    }
    Menu {
      editorItems(openKey: openKey) { store.send(.openWorktree($0)) }
      Divider()
      Menu("Always Use for \(title.repositoryName ?? title.name)") {
        // The menu names the repository, so it sets that one, whatever is selected at the click.
        editorItems(openKey: nil) {
          store.send(.openActionSelectionChanged($0, repositoryID: title.repositoryID))
        }
      }
    } label: {
      Label("Open With", kitIcon: .window)
    }
    .disabled(!title.canOpen || editors.all.isEmpty)
    Button {
      store.send(.revealInFinder)
    } label: {
      Label("Reveal in Finder", kitIcon: .folder)
    }
    .appKeyboardShortcut(AppShortcuts.revealInFinder.effective(from: overrides))
    .disabled(!title.canOpen || title.host != nil)
  }

  /// Every editor, with a check at the usual one.
  private func editorItems(openKey: AppShortcut?, choose: @escaping (OpenWorktreeAction) -> Void) -> some View {
    ForEach(editors.all) { editor in
      Toggle(
        editors.canOpen(editor) ? editor.labelTitle : "\(editor.labelTitle) (not over SSH)",
        isOn: Binding(get: { editor == editors.usual }, set: { _ in choose(editor) })
      )
      .appKeyboardShortcut(editor == editors.usual ? openKey : nil)
      .disabled(!editors.canOpen(editor))
      .help(editors.disabledReason(editor) ?? editor.labelTitle)
    }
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
