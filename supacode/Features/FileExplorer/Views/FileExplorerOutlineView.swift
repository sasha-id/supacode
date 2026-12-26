import AppKit
import SupacodeSettingsShared
import SwiftUI

/// Callbacks the outline bridge fires back into SwiftUI / the reducer.
struct FileExplorerOutlineActions {
  var toggleDirectory: (String) -> Void
  var select: (String?) -> Void
  var focusChanged: (Bool) -> Void
  /// Give the keyboard to the focused terminal of the selected worktree.
  var focusTerminal: () -> Void
  /// Open the diff of a changed file in a new tab; false when it cannot.
  var showChanges: (String) -> Bool
  /// Primary open (double-click): runs the open-file script, else the system app. Distinct
  /// from `openFile`, which targets a chosen editor.
  var activateFile: (URL) -> Void
  var openFile: (URL, OpenWorktreeAction?) -> Void
  var showMore: (String) -> Void
  var quickLook: (URL) -> Void
  /// Stage or unstage the path, resolved from its current git state.
  var stageToggle: (String) -> Void
  var discard: (String) -> Void
  /// Move the file or folder to the system Trash, regardless of git state.
  var trash: (String) -> Void
  /// Move (drag) or paste file URLs into a destination directory (root-relative).
  var transferFiles: ([URL], String, FileTransferOperation) -> Void
  /// Rename the entry at the path to a new leaf name.
  var rename: (String, String) -> Void
  /// Create a new folder (`true`) or empty file (`false`) in the directory.
  var createItem: (String, Bool) -> Void
  /// The inline rename of a freshly created entry has started.
  var consumePendingRename: () -> Void
}

/// NSOutlineView-backed tree, or a flat list of files. AppKit owns selection,
/// disclosure, keyboard, type-ahead, drag, and context menus; the reducer stays
/// the source of truth for expansion, selection, and listings, applied here on
/// every update.
struct FileExplorerOutlineView: NSViewRepresentable {
  let tree: FileExplorerFeature.TreeState
  /// Shown instead of the tree.
  let flatPaths: [String]?
  let showsIgnored: Bool
  let isPaneVisible: Bool
  let wantsFocus: Bool
  let fileOpenActions: [OpenWorktreeAction]
  let resolvedOpenAction: OpenWorktreeAction?
  /// Menu icon per open action: a baked app icon or an SF Symbol.
  let menuIcon: (OpenWorktreeAction) -> NSImage?
  let actions: FileExplorerOutlineActions
  /// Chrome text size for the row cells; AppKit draws them, so they miss the
  /// SwiftUI `appChromeTextSize` environment and take the size explicitly.
  let chromeTextSize: ChromeTextSize
  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  func makeNSView(context: Context) -> NSView {
    let outlineView = FileExplorerNSOutlineView()
    outlineView.coordinator = context.coordinator
    outlineView.headerView = nil
    outlineView.style = .plain
    outlineView.rowSizeStyle = .custom
    outlineView.intercellSpacing = .zero
    outlineView.autoresizesOutlineColumn = false
    // Keep the single column pinned to the visible width so long names
    // truncate in place instead of running under the pane edge.
    outlineView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
    outlineView.autosaveExpandedItems = false
    outlineView.allowsMultipleSelection = false
    outlineView.allowsEmptySelection = true
    outlineView.backgroundColor = .clear
    outlineView.focusRingType = .none
    // Local drags (terminal drop target, internal moves) allow move+copy; the
    // external mask stays copy so a dragged-out file escapes to the shell.
    outlineView.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
    outlineView.setDraggingSourceOperationMask(.copy, forLocal: false)
    // Accept file drops (from the Finder or another row) to move them in.
    outlineView.registerForDraggedTypes([.fileURL])
    outlineView.target = context.coordinator
    outlineView.doubleAction = #selector(Coordinator.outlineViewDoubleClicked(_:))

    let column = NSTableColumn(identifier: Coordinator.columnIdentifier)
    column.resizingMask = .autoresizingMask
    outlineView.addTableColumn(column)
    outlineView.outlineTableColumn = column

    let menu = NSMenu()
    menu.delegate = context.coordinator
    outlineView.menu = menu

    outlineView.dataSource = context.coordinator
    outlineView.delegate = context.coordinator

    let scrollView = NSScrollView()
    scrollView.documentView = outlineView
    scrollView.hasHorizontalScroller = false
    scrollView.horizontalScrollElasticity = .none
    scrollView.drawsBackground = false
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    context.coordinator.outlineView = outlineView

    let scrollLine = context.coordinator.scrollLine
    scrollLine.translatesAutoresizingMaskIntoConstraints = false
    scrollLine.attach(to: scrollView)

    let container = NSView()
    container.addSubview(scrollView)
    container.addSubview(scrollLine)
    NSLayoutConstraint.activate([
      scrollView.topAnchor.constraint(equalTo: container.topAnchor),
      scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
      scrollLine.topAnchor.constraint(equalTo: container.topAnchor),
      scrollLine.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      scrollLine.bottomAnchor.constraint(equalTo: container.bottomAnchor),
      scrollLine.widthAnchor.constraint(equalToConstant: KitScrollLineView.width),
    ])
    return container
  }

  static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
    coordinator.removeKeyMonitor()
  }

  func updateNSView(_ nsView: NSView, context: Context) {
    context.coordinator.apply(self, theme: context.environment.kitTheme)
  }

  /// One outline item. Reference type because NSOutlineView tracks items by
  /// identity; the coordinator caches them per path so identity is stable
  /// across reloads.
  final class OutlineItem {
    enum Kind {
      case entry(FileExplorerEntry)
      case showMore(remaining: Int, isLoading: Bool)
    }

    let path: String
    var kind: Kind

    init(path: String, kind: Kind) {
      self.path = path
      self.kind = kind
    }

    var entry: FileExplorerEntry? {
      guard case .entry(let entry) = kind else { return nil }
      return entry
    }
  }

  @MainActor
  final class Coordinator: NSObject {
    static let columnIdentifier = NSUserInterfaceItemIdentifier("fileExplorerColumn")
    private static let logger = SupaLogger("FileExplorer")

    fileprivate weak var outlineView: FileExplorerNSOutlineView?
    let scrollLine = KitScrollLineView()
    private var wantsFocus = false
    private var keyMonitor: Any?
    private(set) var tree: FileExplorerFeature.TreeState?
    private var flatPaths: [String]?
    private var isFlat: Bool { flatPaths != nil }
    private var showsIgnored = false
    fileprivate private(set) var palette = FileExplorerPalette(theme: .system(.dark))
    /// Applied to every cell in `viewFor`; a change forces a rebuild.
    private(set) var chromeTextSize: ChromeTextSize = .standard
    private var fileOpenActions: [OpenWorktreeAction] = []
    private var resolvedOpenAction: OpenWorktreeAction?
    private var menuIcon: ((OpenWorktreeAction) -> NSImage?)?
    private var actions: FileExplorerOutlineActions?
    /// Entry items cached by path; show-more items by listed directory.
    private var entryItems: [String: OutlineItem] = [:]
    private var showMoreItems: [String: OutlineItem] = [:]
    /// Children arrays memoized per directory; NSOutlineView queries the data
    /// source per row, so rebuilding these on access would be quadratic.
    private var childrenCache: [String: [OutlineItem]] = [:]
    /// Suppresses delegate feedback while state is applied programmatically.
    private var isApplyingState = false

    func apply(_ view: FileExplorerOutlineView, theme: KitTheme) {
      fileOpenActions = view.fileOpenActions
      resolvedOpenAction = view.resolvedOpenAction
      menuIcon = view.menuIcon
      actions = view.actions
      wantsFocus = view.wantsFocus
      guard let outlineView else { return }
      let tree = view.tree
      let lookChanged = self.tree == nil || chromeTextSize != view.chromeTextSize || palette.theme != theme
      if lookChanged {
        chromeTextSize = view.chromeTextSize
        palette = FileExplorerPalette(theme: theme)
        outlineView.metrics = KitMetrics(scale: view.chromeTextSize.scale)
        outlineView.rowHeight = outlineView.metrics.control
        scrollLine.update(theme: theme, marks: [])
      }
      let previous = self.tree
      let listChanged = flatPaths != view.flatPaths
      let ignoredShownChanged = showsIgnored != view.showsIgnored
      self.tree = tree
      flatPaths = view.flatPaths
      outlineView.isFlat = isFlat
      showsIgnored = view.showsIgnored
      // A flat list never pays for comparing the tree: this runs on every arrow key.
      let structureChanged =
        lookChanged || listChanged || previous?.root != tree.root
        || (!isFlat && (ignoredShownChanged || Self.rowsDiffer(previous, tree)))
      // A background re-list (the 5s sweep) reloads/expands/selects rows; those
      // must never yank first responder away from wherever the user is working,
      // e.g. a terminal surface.
      let priorResponder = outlineView.window?.firstResponder
      if structureChanged {
        isApplyingState = true
        refreshItems(for: tree)
        outlineView.reloadData()
        if !isFlat { applyExpansion(tree, outlineView: outlineView) }
        isApplyingState = false
      } else if previous?.gitStatus != tree.gitStatus {
        // Status-only tick (the steady state under an active agent): redraw just
        // the rows whose decoration changed, so scroll, selection, and any
        // inline rename survive instead of a full reloadData every 5s.
        reloadChangedGitRows(previous: previous?.gitStatus, next: tree.gitStatus, outlineView: outlineView)
      }
      applySelection(tree, outlineView: outlineView)
      restoreFirstResponderIfStolen(from: priorResponder, outlineView: outlineView)
      if view.isPaneVisible { takeFocusIfWanted() } else { giveFocusBack(fromPane: true) }
      if structureChanged, outlineView.window?.firstResponder === outlineView { selectFirstRowIfNone() }
      // After focus is settled, a just-created entry claims it for its rename.
      startPendingRenameIfNeeded(tree, outlineView: outlineView)
    }

    /// Gives the list the keyboard after the pane was opened or the search field left.
    fileprivate func takeFocusIfWanted() {
      guard wantsFocus, let outlineView, let window = outlineView.window else { return }
      wantsFocus = false
      guard window.makeFirstResponder(outlineView) else { return }
      selectFirstRowIfNone()
    }

    /// Returns the keyboard when the list goes away, so typing goes on in the terminal. When
    /// the whole pane closes, also from its search field.
    fileprivate func giveFocusBack(fromPane: Bool = false) {
      guard let outlineView, let window = outlineView.window else { return }
      let pane = sequence(first: outlineView as NSView, next: \.superview).first { $0.superview is NSSplitView }
      let area = fromPane ? pane ?? outlineView : outlineView
      guard
        let responder = window.firstResponder as? NSView, responder.isDescendant(of: area),
        !(responder is GhosttySurfaceView)
      else { return }
      // Without a terminal the keyboard is nobody's.
      window.makeFirstResponder(nil)
      actions?.focusTerminal()
    }

    /// The new tab takes the keyboard by itself, but not from a list that holds it.
    private func showChanges(_ path: String) {
      guard actions?.showChanges(path) == true, let outlineView,
        outlineView.window?.firstResponder === outlineView
      else { return }
      outlineView.window?.makeFirstResponder(nil)
    }

    private func selectFirstRowIfNone() {
      guard let outlineView, outlineView.selectedRow < 0, outlineView.numberOfRows > 0 else { return }
      outlineView.selectRowIndexes([0], byExtendingSelection: false)
    }

    fileprivate func focusChanged(_ hasFocus: Bool) { actions?.focusChanged(hasFocus) }

    /// Begins the inline rename of a freshly created entry once its row exists,
    /// then clears the one-shot request so a later refresh can't re-trigger it.
    private func startPendingRenameIfNeeded(_ tree: FileExplorerFeature.TreeState, outlineView: NSOutlineView) {
      guard
        let path = tree.pendingRename,
        let item = entryItems[path],
        outlineView.row(forItem: item) >= 0
      else { return }
      actions?.consumePendingRename()
      beginRename(item: item)
    }

    /// Reclaims first responder for `prior` if applying state pulled it into the
    /// outline unprompted. A genuine click on a row routes through the outline's
    /// own event handling, not here, so this never fights real user focus.
    private func restoreFirstResponderIfStolen(from prior: NSResponder?, outlineView: NSOutlineView) {
      guard let window = outlineView.window else { return }
      let current = window.firstResponder
      guard current !== prior else { return }
      func belongsToOutline(_ responder: NSResponder?) -> Bool {
        guard let view = responder as? NSView else { return false }
        return view === outlineView || view.isDescendant(of: outlineView)
      }
      guard belongsToOutline(current), !belongsToOutline(prior) else { return }
      if !window.makeFirstResponder(prior) {
        Self.logger.debug("Couldn't hand first responder back after applying the file tree.")
      }
    }

    /// Rebuild item kinds in place so cached identities survive reloads.
    private func refreshItems(for tree: FileExplorerFeature.TreeState) {
      if let flatPaths {
        let items = flatPaths.map { path in
          let name = (path as NSString).lastPathComponent
          let kind = OutlineItem.Kind.entry(FileExplorerEntry(name: name, isDirectory: false, isSymbolicLink: false))
          let item = entryItems[path] ?? OutlineItem(path: path, kind: kind)
          item.kind = kind
          return item
        }
        entryItems = Dictionary(items.map { ($0.path, $0) }) { first, _ in first }
        showMoreItems = [:]
        childrenCache = [FileExplorerFeature.TreeState.rootPath: items]
        return
      }
      var alivePaths: Set<String> = []
      var aliveShowMore: Set<String> = []
      for (directory, node) in tree.directories {
        guard let listing = node.listing else { continue }
        for entry in listing.entries {
          let path = FileExplorerFeature.childPath(of: directory, name: entry.name)
          alivePaths.insert(path)
          if let item = entryItems[path] {
            item.kind = .entry(entry)
          } else {
            entryItems[path] = OutlineItem(path: path, kind: .entry(entry))
          }
        }
        if listing.isTruncated {
          aliveShowMore.insert(directory)
          let kind = OutlineItem.Kind.showMore(
            remaining: listing.totalCount - listing.entries.count,
            isLoading: node.isLoading
          )
          if let item = showMoreItems[directory] {
            item.kind = kind
          } else {
            showMoreItems[directory] = OutlineItem(path: directory, kind: kind)
          }
        }
      }
      // Deletions that are gone from disk have no filesystem entry, so surface a
      // tombstone row under each loaded parent. A deletion whose working copy is
      // still present (e.g. `git rm --cached`) is already listed, so it's skipped.
      var tombstonesByParent: [String: [OutlineItem]] = [:]
      for (path, status) in tree.gitStatus.statuses
      where (status.index == .deleted || status.worktree == .deleted) && !alivePaths.contains(path) {
        let parent = FileExplorerFeature.parentDirectory(of: path)
        guard tree.directories[parent]?.listing != nil else { continue }
        alivePaths.insert(path)
        let entry = FileExplorerEntry(
          name: (path as NSString).lastPathComponent, isDirectory: false, isSymbolicLink: false
        )
        let item = entryItems[path] ?? OutlineItem(path: path, kind: .entry(entry))
        item.kind = .entry(entry)
        entryItems[path] = item
        tombstonesByParent[parent, default: []].append(item)
      }

      entryItems = entryItems.filter { alivePaths.contains($0.key) }
      showMoreItems = showMoreItems.filter { aliveShowMore.contains($0.key) }
      childrenCache = tree.directories.reduce(into: [:]) { cache, element in
        guard let listing = element.value.listing else { return }
        var items = listing.entries.compactMap { entry -> OutlineItem? in
          let path = FileExplorerFeature.childPath(of: element.key, name: entry.name)
          return showsIgnored || !tree.gitStatus.isIgnored(path) ? entryItems[path] : nil
        }
        if listing.isTruncated, let showMore = showMoreItems[element.key] {
          items.append(showMore)
        }
        cache[element.key] = items
      }
      // Splice tombstones in ahead of any trailing show-more row.
      for (parent, tombstones) in tombstonesByParent {
        var items = childrenCache[parent] ?? []
        let insertionIndex = showMoreItems[parent] != nil && !items.isEmpty ? items.count - 1 : items.count
        items.insert(
          contentsOf: tombstones.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending },
          at: insertionIndex
        )
        childrenCache[parent] = items
      }
    }

    private func applyExpansion(_ tree: FileExplorerFeature.TreeState, outlineView: NSOutlineView) {
      // Shallowest first, so a parent exists before its child expands.
      let ordered = tree.expanded.sorted { lhs, rhs in
        lhs.count(where: { $0 == "/" }) < rhs.count(where: { $0 == "/" })
      }
      for path in ordered {
        guard let item = entryItems[path] else { continue }
        outlineView.expandItem(item)
      }
      // Contract anything the reducer no longer marks expanded; `expandItem`
      // alone never contracts a row.
      for (path, item) in entryItems where !tree.expanded.contains(path) {
        guard outlineView.isItemExpanded(item) else { continue }
        outlineView.collapseItem(item)
      }
    }

    private func applySelection(_ tree: FileExplorerFeature.TreeState, outlineView: NSOutlineView) {
      let targetRow = tree.selectedPath.flatMap { path -> Int? in
        guard let item = entryItems[path] else { return nil }
        let row = outlineView.row(forItem: item)
        return row >= 0 ? row : nil
      }
      let currentRow = outlineView.selectedRow >= 0 ? outlineView.selectedRow : nil
      guard targetRow != currentRow else { return }
      isApplyingState = true
      if let targetRow {
        outlineView.selectRowIndexes([targetRow], byExtendingSelection: false)
      } else {
        outlineView.deselectAll(nil)
      }
      isApplyingState = false
    }

    private static func rowsDiffer(
      _ previous: FileExplorerFeature.TreeState?, _ tree: FileExplorerFeature.TreeState
    ) -> Bool {
      previous?.directories != tree.directories
        || previous?.expanded != tree.expanded
        || previous?.gitStatus.ignoredPrefixes != tree.gitStatus.ignoredPrefixes
        // Deletions add/remove tombstone rows, which only `refreshItems` builds,
        // so a status-only tick that changes them still needs a structural pass.
        || deletedPaths(previous?.gitStatus) != deletedPaths(tree.gitStatus)
    }

    /// Paths whose file is gone from disk (a staged or worktree deletion), which
    /// drive tombstone rows.
    private static func deletedPaths(_ snapshot: GitStatusSnapshot?) -> Set<String> {
      guard let snapshot else { return [] }
      return Set(snapshot.statuses.filter { $0.value.index == .deleted || $0.value.worktree == .deleted }.keys)
    }

    /// Redraws only the rows whose git decoration could differ between two
    /// snapshots: files with a changed status and directories whose count differs.
    private func reloadChangedGitRows(
      previous: GitStatusSnapshot?,
      next: GitStatusSnapshot,
      outlineView: NSOutlineView
    ) {
      let previous = previous ?? .empty
      var changedPaths: Set<String> = []
      for key in Set(previous.changedFileCounts.keys).union(next.changedFileCounts.keys)
      where previous.changedFileCounts[key] != next.changedFileCounts[key] {
        changedPaths.insert(key)
      }
      for key in Set(previous.statuses.keys).union(next.statuses.keys)
      where previous.statuses[key] != next.statuses[key] {
        changedPaths.insert(key)
      }
      for path in changedPaths {
        guard let item = entryItems[path] else { continue }
        let row = outlineView.row(forItem: item)
        guard row >= 0 else { continue }
        // Reloading recycles the cell, which would tear down an active inline
        // rename (a brand-new file flips untracked right after creation), so
        // leave a row that is currently being edited alone.
        if let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: false) as? FileExplorerEntryCellView,
          cell.isRenaming
        {
          continue
        }
        outlineView.reloadItem(item, reloadChildren: false)
      }
    }

    private func listing(for directory: String) -> FileExplorerListing? {
      tree?.directories[directory]?.listing
    }

    private func children(of directory: String) -> [OutlineItem] {
      childrenCache[directory] ?? []
    }

    private func url(for path: String) -> URL? {
      guard let tree else { return nil }
      guard path != FileExplorerFeature.TreeState.rootPath else { return tree.root }
      return tree.root.appending(path: path)
    }

    // MARK: Activation.

    /// Return and double-click: directories toggle, changed files show their diff, others
    /// run the open-file script (or the system app).
    func activate(item: OutlineItem) {
      guard let entry = item.entry else { return }
      if entry.isDirectory {
        actions?.toggleDirectory(item.path)
      } else if hasChanges(item.path) {
        showChanges(item.path)
      } else if let url = url(for: item.path) {
        actions?.activateFile(url)
      }
    }

    private func hasChanges(_ path: String) -> Bool {
      tree?.gitStatus.statuses[path]?.hasVisibleChange == true
    }

    /// Starts an inline rename of the row.
    func beginRename(item: OutlineItem) {
      guard
        let outlineView, item.entry != nil,
        case let row = outlineView.row(forItem: item), row >= 0,
        let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: true) as? FileExplorerEntryCellView
      else { return }
      let path = item.path
      cell.beginRename { [weak self] newName in self?.commitRename(path: path, newName: newName) }
    }

    /// Validates the typed name and forwards it, blocking a collision with an
    /// existing sibling (never silently overwriting) and any empty or slashed name.
    private func commitRename(path: String, newName: String) {
      let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
      let oldName = (path as NSString).lastPathComponent
      guard !trimmed.isEmpty, trimmed != oldName, !trimmed.contains("/") else { return }
      let parent = FileExplorerFeature.parentDirectory(of: path)
      let siblings = Set((listing(for: parent)?.entries ?? []).map(\.name))
      guard !siblings.contains(trimmed) else {
        NSSound.beep()
        return
      }
      actions?.rename(path, trimmed)
    }

    /// Opens the file with the system's default app, logging when nothing can.
    private func openInDefaultApp(_ url: URL) {
      guard !NSWorkspace.shared.open(url) else { return }
      Self.logger.warning("No system-default app opened \(url.lastPathComponent).")
    }

    @discardableResult
    func quickLookSelection() -> Bool {
      guard
        let outlineView,
        let item = outlineView.item(atRow: outlineView.selectedRow) as? OutlineItem,
        item.entry != nil,
        let url = url(for: item.path)
      else { return false }
      actions?.quickLook(url)
      return true
    }

    // MARK: Row keyboard shortcuts.

    /// Lets a selected row's shortcuts beat the worktree menu commands that
    /// share these chords, but only while the outline is focused with a row
    /// selected, so those commands pass through untouched elsewhere.
    func installKeyMonitor() {
      guard keyMonitor == nil else { return }
      keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        guard let self, self.handleRowShortcut(event) else { return event }
        return nil
      }
    }

    func removeKeyMonitor() {
      guard let keyMonitor else { return }
      NSEvent.removeMonitor(keyMonitor)
      self.keyMonitor = nil
    }

    private func handleRowShortcut(_ event: NSEvent) -> Bool {
      guard
        let outlineView,
        let window = outlineView.window, window.isKeyWindow,
        let responder = window.firstResponder as? NSView,
        responder === outlineView || responder.isDescendant(of: outlineView),
        // The field editor is a descendant during an inline rename; leave its
        // own editing shortcuts (Cmd+C, Cmd+V, etc.) alone.
        !(responder is NSText)
      else { return false }
      let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
      // Handle paste before the row-entry guard: it resolves its own destination
      // (the selected folder or a selected file's parent) and no-ops with no
      // selection, so it must not require a selected row here.
      if event.charactersIgnoringModifiers?.lowercased() == "v", mods == [.command] {
        return pasteFromClipboard()
      }
      guard
        outlineView.selectedRow >= 0,
        let item = outlineView.item(atRow: outlineView.selectedRow) as? OutlineItem,
        item.entry != nil
      else { return false }
      // Match letters by produced character so the chords track the keyboard
      // layout (and the menu's key equivalents); the Delete key is positional.
      switch (event.charactersIgnoringModifiers?.lowercased(), event.keyCode, mods) {
      case ("o", _, [.command]):  // Cmd+O: open in the system default app.
        if let url = url(for: item.path) { openInDefaultApp(url) }
        return true
      case ("r", _, [.command, .option]):  // Opt+Cmd+R: reveal in Finder.
        if let url = url(for: item.path) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        return true
      case ("c", _, [.command]):  // Cmd+C: copy the file, like the Finder.
        if let url = url(for: item.path) { copyFileToPasteboard(url) }
        return true
      case ("c", _, [.command, .option]):  // Opt+Cmd+C: copy the absolute pathname.
        if let url = url(for: item.path) { copyToPasteboard(url.path(percentEncoded: false)) }
        return true
      case (_, 51, [.command]):  // Cmd+Delete: move the file or folder to the Trash.
        if isTombstone(item.path) || isNestedRepository(item.path) { NSSound.beep() } else { actions?.trash(item.path) }
        return true
      case (_, 51, [.command, .shift]):  // Shift+Cmd+Delete: discard a tracked change.
        return discardSelected(item, matching: .restore)
      default:
        return false
      }
    }

    /// Discards the row when its state matches the requested kind, beeping
    /// otherwise. Always swallows the event so a delete chord never falls
    /// through to Delete Worktree while the user is browsing files.
    private func discardSelected(_ item: OutlineItem, matching kind: GitDiscardKind) -> Bool {
      if tree?.gitStatus.statuses[item.path]?.discardKind == kind {
        actions?.discard(item.path)
      } else {
        NSSound.beep()
      }
      return true
    }

    @objc func outlineViewDoubleClicked(_ sender: Any?) {
      guard
        let outlineView,
        outlineView.clickedRow >= 0,
        let item = outlineView.item(atRow: outlineView.clickedRow) as? OutlineItem
      else { return }
      activate(item: item)
    }

    // MARK: Context menu actions.

    @objc private func contextMenuShowChanges(_ sender: NSMenuItem) {
      guard let path = sender.representedObject as? String else { return }
      showChanges(path)
    }

    @objc private func contextMenuOpen(_ sender: NSMenuItem) {
      guard let path = sender.representedObject as? String, let url = url(for: path) else { return }
      openInDefaultApp(url)
    }

    @objc private func contextMenuOpenWith(_ sender: NSMenuItem) {
      guard
        let payload = sender.representedObject as? OpenWithPayload,
        let url = url(for: payload.path)
      else { return }
      actions?.openFile(url, payload.action)
    }

    @objc private func contextMenuQuickLook(_ sender: NSMenuItem) {
      guard let path = sender.representedObject as? String, let url = url(for: path) else { return }
      actions?.quickLook(url)
    }

    @objc private func contextMenuStage(_ sender: NSMenuItem) {
      guard let path = sender.representedObject as? String else { return }
      actions?.stageToggle(path)
    }

    @objc private func contextMenuDiscard(_ sender: NSMenuItem) {
      guard let path = sender.representedObject as? String else { return }
      actions?.discard(path)
    }

    @objc private func contextMenuTrash(_ sender: NSMenuItem) {
      guard let path = sender.representedObject as? String else { return }
      actions?.trash(path)
    }

    @objc private func contextMenuNewFolder(_ sender: NSMenuItem) {
      guard let directory = sender.representedObject as? String else { return }
      actions?.createItem(directory, true)
    }

    @objc private func contextMenuNewFile(_ sender: NSMenuItem) {
      guard let directory = sender.representedObject as? String else { return }
      actions?.createItem(directory, false)
    }

    @objc private func contextMenuRevealInFinder(_ sender: NSMenuItem) {
      guard let path = sender.representedObject as? String, let url = url(for: path) else { return }
      NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func contextMenuRename(_ sender: NSMenuItem) {
      guard let path = sender.representedObject as? String, let item = entryItems[path] else { return }
      beginRename(item: item)
    }

    @objc private func contextMenuCopyFile(_ sender: NSMenuItem) {
      guard let path = sender.representedObject as? String, let url = url(for: path) else { return }
      copyFileToPasteboard(url)
    }

    @objc private func contextMenuCopyPathname(_ sender: NSMenuItem) {
      guard let path = sender.representedObject as? String, let url = url(for: path) else { return }
      copyToPasteboard(url.path(percentEncoded: false))
    }

    @objc private func contextMenuCopyRelativePath(_ sender: NSMenuItem) {
      guard let path = sender.representedObject as? String else { return }
      copyToPasteboard(path)
    }

    private func copyToPasteboard(_ value: String) {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(value, forType: .string)
    }

    /// Writes the file URL so Finder (and any file-aware app) can paste the file
    /// itself, matching Cmd+C in the Finder.
    private func copyFileToPasteboard(_ url: URL) {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.writeObjects([url as NSURL])
    }

    @objc private func contextMenuPaste(_ sender: NSMenuItem) {
      _ = pasteFromClipboard(into: sender.representedObject as? String)
    }

    /// Copies any file URLs on the pasteboard into `directory` (from a right-click),
    /// or the selected row's folder for a keyboard paste. A keyboard paste with no
    /// selection, or an empty pasteboard, is a no-op.
    @discardableResult
    private func pasteFromClipboard(into directory: String? = nil) -> Bool {
      guard let destination = directory ?? selectedDropDirectory() else { return false }
      let urls =
        NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        as? [URL] ?? []
      guard !urls.isEmpty else { return false }
      actions?.transferFiles(urls, destination, .copy)
      return true
    }

    /// The directory a keyboard paste lands in: the selected folder or a selected
    /// file's parent, or `nil` when nothing is selected (paste stays a no-op).
    private func selectedDropDirectory() -> String? {
      guard
        let outlineView, outlineView.selectedRow >= 0,
        let item = outlineView.item(atRow: outlineView.selectedRow) as? OutlineItem, item.entry != nil
      else { return nil }
      if item.entry?.isDirectory == true { return item.path }
      return FileExplorerFeature.parentDirectory(of: item.path)
    }

    /// Whether the pasteboard currently holds at least one file, gating Paste.
    private var pasteboardHasFiles: Bool {
      NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    private final class OpenWithPayload: NSObject {
      let path: String
      let action: OpenWorktreeAction

      init(path: String, action: OpenWorktreeAction) {
        self.path = path
        self.action = action
      }
    }
  }
}

extension FileExplorerOutlineView.Coordinator: NSOutlineViewDataSource {
  func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
    guard let item = item as? FileExplorerOutlineView.OutlineItem else {
      return children(of: FileExplorerFeature.TreeState.rootPath).count
    }
    guard item.entry?.isDirectory == true else { return 0 }
    return children(of: item.path).count
  }

  func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
    let directory = (item as? FileExplorerOutlineView.OutlineItem)?.path ?? FileExplorerFeature.TreeState.rootPath
    return children(of: directory)[index]
  }

  func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
    (item as? FileExplorerOutlineView.OutlineItem)?.entry?.isDirectory == true
  }

  func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
    guard
      let item = item as? FileExplorerOutlineView.OutlineItem,
      item.entry != nil,
      let url = url(for: item.path)
    else { return nil }
    // Plain file URLs: the terminal's existing drop handler owns the shell
    // escaping, keeping a single escaping site.
    return url as NSURL
  }

  func outlineView(
    _ outlineView: NSOutlineView,
    validateDrop info: NSDraggingInfo,
    proposedItem item: Any?,
    proposedChildIndex index: Int
  ) -> NSDragOperation {
    // A flat list has no folders to drop into.
    guard !isFlat, let destination = dropDestination(for: item) else { return [] }
    // An internal move whose sources would land in their own parent, or a folder
    // onto itself/a descendant, is a no-op or illegal, so refuse it.
    let localSources = draggedTreePaths(info, outlineView: outlineView)
    guard Self.isLegalMove(sources: localSources, into: destination.path) else { return [] }
    // Retarget onto the resolved folder (or root) so a drop between rows or on a
    // file lands in the containing directory, and the folder highlights whole.
    outlineView.setDropItem(destination.item, dropChildIndex: NSOutlineViewDropOnItemIndex)
    return .move
  }

  func outlineView(
    _ outlineView: NSOutlineView,
    acceptDrop info: NSDraggingInfo,
    item: Any?,
    childIndex index: Int
  ) -> Bool {
    guard let destination = dropDestination(for: item) else { return false }
    let urls =
      info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
      as? [URL] ?? []
    guard !urls.isEmpty else { return false }
    actions?.transferFiles(urls, destination.path, .move)
    return true
  }

  /// The directory a drop lands in: a folder row itself, a file's parent, or the
  /// root for a drop on empty space. `item` is the OutlineItem or `nil` (root).
  private func dropDestination(for item: Any?) -> (item: FileExplorerOutlineView.OutlineItem?, path: String)? {
    guard let outlineItem = item as? FileExplorerOutlineView.OutlineItem, outlineItem.entry != nil else {
      return (nil, FileExplorerFeature.TreeState.rootPath)
    }
    if outlineItem.entry?.isDirectory == true { return (outlineItem, outlineItem.path) }
    let parent = FileExplorerFeature.parentDirectory(of: outlineItem.path)
    return (entryItems[parent], parent)
  }

  /// Root-relative paths of the rows being dragged, empty for an external drag.
  private func draggedTreePaths(_ info: NSDraggingInfo, outlineView: NSOutlineView) -> [String] {
    guard (info.draggingSource as? NSOutlineView) === outlineView else { return [] }
    return
      (outlineView.selectedRowIndexes.compactMap {
        (outlineView.item(atRow: $0) as? FileExplorerOutlineView.OutlineItem)?.path
      })
  }

  /// Rejects an internal move into a source's own parent (a no-op) or of a
  /// directory into itself or a descendant. External drags (no local sources)
  /// are always allowed.
  private static func isLegalMove(sources: [String], into destination: String) -> Bool {
    for source in sources {
      if FileExplorerFeature.parentDirectory(of: source) == destination { return false }
      if destination == source || destination.hasPrefix(source + "/") { return false }
    }
    return true
  }
}

extension FileExplorerOutlineView.Coordinator: NSOutlineViewDelegate {
  func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
    guard let item = item as? FileExplorerOutlineView.OutlineItem else { return nil }
    switch item.kind {
    case .entry(let entry):
      let cell =
        outlineView.makeView(
          withIdentifier: FileExplorerEntryCellView.identifier, owner: nil
        ) as? FileExplorerEntryCellView ?? FileExplorerEntryCellView()
      let childNode = entry.isDirectory ? tree?.directories[item.path] : nil
      let isLoading = childNode?.isLoading ?? false
      let hasListing = childNode?.listing != nil
      // First-time expansion shimmers the row's own label; a refresh (with a
      // previous listing) keeps the spinner. Reduced motion falls back to it too.
      let reduceMotion = MotionPreference.reduceMotion
      let isFirstTimeLoading = isLoading && !hasListing
      let decoration = tree?.gitStatus.decoration(
        for: item.path,
        isDirectory: entry.isDirectory,
        isExpanded: outlineView.isItemExpanded(item)
      )
      cell.configure(
        with: entry,
        isLoading: isLoading && (hasListing || reduceMotion),
        isShimmering: isFirstTimeLoading && !reduceMotion,
        failure: childNode?.failure,
        decoration: decoration,
        path: item.path,
        isFlat: isFlat,
        chromeTextSize: chromeTextSize,
        palette: palette
      )
      return cell
    case .showMore(let remaining, let isLoading):
      let cell =
        outlineView.makeView(
          withIdentifier: FileExplorerShowMoreCellView.identifier, owner: nil
        ) as? FileExplorerShowMoreCellView ?? FileExplorerShowMoreCellView()
      let directory = item.path
      cell.configure(
        remaining: remaining, isLoading: isLoading, chromeTextSize: chromeTextSize, palette: palette
      ) { [weak self] in
        self?.actions?.showMore(directory)
      }
      return cell
    }
  }

  func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
    let row =
      outlineView.makeView(withIdentifier: FileExplorerRowView.identifier, owner: nil) as? FileExplorerRowView
      ?? FileExplorerRowView()
    row.palette = palette
    row.inset = KitMetrics(scale: chromeTextSize.scale).scaled(6)
    return row
  }

  func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
    (item as? FileExplorerOutlineView.OutlineItem)?.entry != nil
  }

  func outlineViewSelectionDidChange(_ notification: Notification) {
    guard !isApplyingState, let outlineView else { return }
    let path = (outlineView.item(atRow: outlineView.selectedRow) as? FileExplorerOutlineView.OutlineItem)?.path
    guard path != tree?.selectedPath else { return }
    actions?.select(path)
  }

  func outlineViewItemDidExpand(_ notification: Notification) {
    guard !isApplyingState else { return }
    guard let item = notification.userInfo?["NSObject"] as? FileExplorerOutlineView.OutlineItem else { return }
    guard tree?.expanded.contains(item.path) == false else { return }
    actions?.toggleDirectory(item.path)
  }

  func outlineViewItemDidCollapse(_ notification: Notification) {
    guard !isApplyingState else { return }
    guard let item = notification.userInfo?["NSObject"] as? FileExplorerOutlineView.OutlineItem else { return }
    guard tree?.expanded.contains(item.path) == true else { return }
    actions?.toggleDirectory(item.path)
  }

}

extension FileExplorerOutlineView.Coordinator: NSMenuDelegate {
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    guard let outlineView else { return }
    guard
      outlineView.clickedRow >= 0,
      let item = outlineView.item(atRow: outlineView.clickedRow) as? FileExplorerOutlineView.OutlineItem,
      item.entry != nil
    else {
      // A click off any row targets the root: create, paste, or reveal there.
      addEmptyAreaMenuItems(to: menu)
      return
    }
    let path = item.path

    addGitMenuItems(to: menu, path: path)

    // Open with the system default app.
    menu.addItem(
      makeItem(
        "Open", action: #selector(contextMenuOpen(_:)), symbolName: "arrow.up.right.square", representing: path,
        keyEquivalent: "o", modifiers: .command
      )
    )

    // Configured editors live on the right-click menu only: the resolved (or
    // first) file-capable editor, then the full submenu below.
    let primary =
      (resolvedOpenAction?.canOpenFiles == true ? resolvedOpenAction : nil) ?? fileOpenActions.first
    if let primary {
      // No icon: only the system "Open" above carries the arrow glyph.
      let openWith = NSMenuItem(
        title: "Open with \(primary.labelTitle)",
        action: #selector(contextMenuOpenWith(_:)),
        keyEquivalent: ""
      )
      openWith.target = self
      openWith.representedObject = OpenWithPayload(path: path, action: primary)
      menu.addItem(openWith)
    }

    if !fileOpenActions.isEmpty {
      let openWith = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
      let submenu = NSMenu()
      for action in fileOpenActions {
        let item = NSMenuItem(
          title: action.labelTitle, action: #selector(contextMenuOpenWith(_:)), keyEquivalent: ""
        )
        item.target = self
        item.image = menuIcon?(action)
        item.representedObject = OpenWithPayload(path: path, action: action)
        submenu.addItem(item)
      }
      openWith.submenu = submenu
      menu.addItem(openWith)
    }

    menu.addItem(
      makeItem("Quick Look", action: #selector(contextMenuQuickLook(_:)), symbolName: "eye", representing: path)
    )
    menu.addItem(.separator())
    menu.addItem(
      makeItem(
        "Reveal in Finder", action: #selector(contextMenuRevealInFinder(_:)), symbolName: "folder",
        representing: path, keyEquivalent: "r", modifiers: [.command, .option]
      )
    )
    let isNestedRepository = isNestedRepository(path)
    if !isNestedRepository {
      menu.addItem(
        makeItem("Rename", action: #selector(contextMenuRename(_:)), symbolName: "pencil", representing: path)
      )
    }
    menu.addItem(.separator())
    menu.addItem(
      makeItem(
        "Copy", action: #selector(contextMenuCopyFile(_:)), symbolName: "document.on.document.fill",
        representing: path, keyEquivalent: "c", modifiers: .command
      )
    )
    menu.addItem(
      makeItem(
        "Copy as Pathname", action: #selector(contextMenuCopyPathname(_:)), symbolName: "doc.on.doc",
        representing: path, keyEquivalent: "c", modifiers: [.command, .option]
      )
    )
    menu.addItem(
      makeItem(
        "Copy Relative Path", action: #selector(contextMenuCopyRelativePath(_:)), symbolName: nil,
        representing: path
      )
    )
    // Paste lands in the clicked folder, or a clicked file's parent. Disabled by
    // `validateMenuItem` when the pasteboard holds no file.
    let pasteDestination = item.entry?.isDirectory == true ? path : FileExplorerFeature.parentDirectory(of: path)
    menu.addItem(
      makeItem(
        "Paste", action: #selector(contextMenuPaste(_:)), symbolName: "clipboard",
        representing: pasteDestination, keyEquivalent: "v", modifiers: .command
      )
    )
    // A tombstone's file is already gone, so trashing it can only error.
    if !isTombstone(path), !isNestedRepository {
      menu.addItem(.separator())
      menu.addItem(
        makeItem(
          "Move to Trash…", action: #selector(contextMenuTrash(_:)), symbolName: "trash",
          representing: path, keyEquivalent: "\u{8}", modifiers: .command
        )
      )
    }
    guard !isFlat else { return }
    // New Folder / New File at the tail, targeting the same directory as Paste,
    // so creating is one click away from any row without duplicating Paste.
    menu.addItem(.separator())
    addCreationMenuItems(to: menu, directory: pasteDestination)
  }

  /// The off-row menu: create, paste, or reveal in the worktree root.
  private func addEmptyAreaMenuItems(to menu: NSMenu) {
    let root = FileExplorerFeature.TreeState.rootPath
    // The flat list would not show what is created here.
    if !isFlat {
      addCreationMenuItems(to: menu, directory: root)
      menu.addItem(.separator())
      menu.addItem(
        makeItem(
          "Paste", action: #selector(contextMenuPaste(_:)), symbolName: "clipboard",
          representing: root, keyEquivalent: "v", modifiers: .command
        )
      )
      menu.addItem(.separator())
    }
    menu.addItem(
      makeItem(
        "Reveal in Finder", action: #selector(contextMenuRevealInFinder(_:)), symbolName: "folder",
        representing: root, keyEquivalent: "r", modifiers: [.command, .option]
      )
    )
  }

  /// A git-deleted path whose working copy is gone from the listing, shown only
  /// as a tombstone row; there is no file to trash.
  private func isTombstone(_ path: String) -> Bool {
    guard
      let status = tree?.gitStatus.statuses[path],
      status.index == .deleted || status.worktree == .deleted
    else { return false }
    let parent = FileExplorerFeature.parentDirectory(of: path)
    let name = (path as NSString).lastPathComponent
    let listed = tree?.directories[parent]?.listing?.entries.contains { $0.name == name } ?? false
    return !listed
  }

  /// A submodule or another repository inside this one: a single row in a flat
  /// list, but a whole folder on disk, so it is neither renamed nor trashed there.
  private func isNestedRepository(_ path: String) -> Bool {
    isFlat && url(for: path).map(FileExplorerClient.isDirectory(at:)) == true
  }

  /// New Folder and New File, both creating in `directory` and starting an
  /// inline rename on the result.
  private func addCreationMenuItems(to menu: NSMenu, directory: String) {
    menu.addItem(
      makeItem(
        "New Folder", action: #selector(contextMenuNewFolder(_:)),
        symbolName: "folder.badge.plus", representing: directory)
    )
    menu.addItem(
      makeItem(
        "New File", action: #selector(contextMenuNewFile(_:)),
        symbolName: "doc.badge.plus", representing: directory)
    )
  }

  @objc func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    guard menuItem.action == #selector(contextMenuPaste(_:)) else { return true }
    return pasteboardHasFiles
  }

  /// Git actions for the clicked entry, above the rest of the menu. Nothing for
  /// a clean or non-git row, only the diff for a conflicted one. Discard reverts a
  /// tracked change; a brand-new file has nothing to revert, so it is deleted via
  /// Move to Trash.
  private func addGitMenuItems(to menu: NSMenu, path: String) {
    guard let status = tree?.gitStatus.statuses[path], status.hasVisibleChange else { return }
    menu.addItem(
      makeItem(
        "Show Changes", action: #selector(contextMenuShowChanges(_:)), icon: .diff, representing: path,
        keyEquivalent: "\r"
      )
    )
    menu.addItem(.separator())
    guard !status.isConflicted else { return }
    if status.hasUnstagedChange {
      menu.addItem(
        makeItem(
          "Stage Changes", action: #selector(contextMenuStage(_:)), symbolName: "plus.circle", representing: path
        )
      )
    } else if status.hasStagedChange {
      menu.addItem(
        makeItem(
          "Unstage Changes", action: #selector(contextMenuStage(_:)), symbolName: "minus.circle", representing: path
        )
      )
    }
    if status.discardKind == .restore {
      menu.addItem(
        makeItem(
          "Discard Changes…", action: #selector(contextMenuDiscard(_:)), symbolName: "arrow.uturn.backward",
          representing: path, keyEquivalent: "\u{8}", modifiers: [.command, .shift]
        )
      )
    }
    menu.addItem(.separator())
  }

  private func makeItem(
    _ title: String,
    action: Selector,
    symbolName: String? = nil,
    icon: KitIcon.Name? = nil,
    representing path: String,
    keyEquivalent: String = "",
    modifiers: NSEvent.ModifierFlags = []
  ) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
    item.keyEquivalentModifierMask = modifiers
    item.target = self
    item.image =
      icon.map(KitIcon.image)
      ?? symbolName.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
    item.representedObject = path
    return item
  }
}

/// Outline subclass adding the drawn indentation and arrows, Return to open and
/// Space to Quick Look.
private final class FileExplorerNSOutlineView: NSOutlineView {
  weak var coordinator: FileExplorerOutlineView.Coordinator?
  var metrics = KitMetrics()
  var isFlat = false

  private func indentation(ofRow row: Int) -> CGFloat { CGFloat(max(level(forRow: row), 0)) * metrics.scaled(14) }

  override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
    let frame = rect(ofRow: row).insetBy(dx: metrics.scaled(14), dy: 0)
    guard !isFlat else { return frame }
    return frame.divided(atDistance: metrics.scaled(13) + indentation(ofRow: row), from: .minXEdge).remainder
  }

  override func frameOfOutlineCell(atRow row: Int) -> NSRect {
    guard !super.frameOfOutlineCell(atRow: row).isEmpty else { return .zero }
    let frame = rect(ofRow: row)
    return NSRect(
      x: metrics.scaled(12) + indentation(ofRow: row), y: frame.minY, width: metrics.icon, height: frame.height)
  }

  override func makeView(withIdentifier identifier: NSUserInterfaceItemIdentifier, owner: Any?) -> NSView? {
    let view = super.makeView(withIdentifier: identifier, owner: owner)
    if identifier == NSOutlineView.disclosureButtonIdentifier, let button = view as? NSButton {
      button.setButtonType(.toggle)
      button.bezelStyle = .regularSquare
      button.isBordered = false
      button.imagePosition = .imageOnly
      button.imageScaling = .scaleProportionallyDown
      button.image = KitIcon.image(.right)
      button.alternateImage = KitIcon.image(.down)
      button.contentTintColor = coordinator?.palette.text2
    }
    return view
  }

  override func becomeFirstResponder() -> Bool {
    let didBecome = super.becomeFirstResponder()
    if didBecome { coordinator?.focusChanged(true) }
    return didBecome
  }

  override func resignFirstResponder() -> Bool {
    let didResign = super.resignFirstResponder()
    if didResign { coordinator?.focusChanged(false) }
    return didResign
  }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    if newWindow == nil { coordinator?.giveFocusBack() }
    super.viewWillMove(toWindow: newWindow)
  }

  // Tie the app-global key monitor to window membership so it can't outlive the
  // view (which `dismantleNSView` alone doesn't guarantee) and accumulate.
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil {
      coordinator?.removeKeyMonitor()
    } else {
      coordinator?.installKeyMonitor()
      coordinator?.takeFocusIfWanted()
    }
  }

  override func keyDown(with event: NSEvent) {
    switch event.keyCode {
    case 36, 76:  // Return: open the selected row.
      guard
        let coordinator,
        selectedRow >= 0,
        let item = item(atRow: selectedRow) as? FileExplorerOutlineView.OutlineItem
      else { break }
      coordinator.activate(item: item)
      return
    case 49:
      guard coordinator?.quickLookSelection() == true else { break }
      return
    default:
      break
    }
    super.keyDown(with: event)
  }
}

/// The kit's colours as AppKit takes them, converted once per theme.
private struct FileExplorerPalette {
  let theme: KitTheme
  let text: NSColor
  let text2: NSColor
  let green: NSColor
  let red: NSColor
  let orange: NSColor
  let hover: NSColor
  let selected: NSColor

  init(theme: KitTheme) {
    self.theme = theme
    text = NSColor(theme.text)
    text2 = NSColor(theme.text2)
    green = NSColor(theme.greenText)
    red = NSColor(theme.redText)
    orange = NSColor(theme.orange)
    hover = NSColor(theme.hover)
    selected = NSColor(theme.selected)
  }
}

/// The ground of a row: selected, under the pointer, or nothing.
private final class FileExplorerRowView: NSTableRowView {
  static let identifier = NSUserInterfaceItemIdentifier("fileExplorerRow")

  var palette: FileExplorerPalette?
  var inset: CGFloat = 0
  private var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    identifier = Self.identifier
    addTrackingArea(
      NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  // The ground stays quiet with the keyboard too, so the text keeps its colours.
  override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

  override func drawBackground(in dirtyRect: NSRect) {
    if isHovered, !isSelected { fill(palette?.hover) }
  }

  override func drawSelection(in dirtyRect: NSRect) { fill(palette?.selected) }

  override func mouseEntered(with event: NSEvent) { isHovered = true }

  override func mouseExited(with event: NSEvent) { isHovered = false }

  override func prepareForReuse() {
    super.prepareForReuse()
    isHovered = false
  }

  private func fill(_ color: NSColor?) {
    color?.setFill()
    NSBezierPath(
      roundedRect: bounds.insetBy(dx: inset, dy: 0), xRadius: KitMetrics.rowRadius, yRadius: KitMetrics.rowRadius
    ).fill()
  }
}

/// AppKit-side font scaling for the file explorer, mirroring `AppFontMetrics`
/// for the SwiftUI chrome. Returns the exact preferred font at Default so
/// unscaled rows keep the system size.
enum FileExplorerCellFont {
  static func scaled(_ style: NSFont.TextStyle, _ size: ChromeTextSize) -> NSFont {
    let base = NSFont.preferredFont(forTextStyle: style)
    guard size != .standard else { return base }
    return .systemFont(ofSize: (base.pointSize * CGFloat(size.scale)).rounded())
  }

  /// The kit's `body`.
  static func label(_ size: ChromeTextSize) -> NSFont { scaled(.callout, size) }

  /// The kit's `small`.
  static func small(_ size: ChromeTextSize) -> NSFont { scaled(.subheadline, size) }

  /// The kit's `mono`.
  static func badge(_ size: ChromeTextSize) -> NSFont {
    .monospacedSystemFont(ofSize: small(size).pointSize, weight: .regular)
  }
}

/// Entry cell: in the tree an icon and the name, in a flat list the name and its
/// folder; at the end what changed.
private final class FileExplorerEntryCellView: NSTableCellView {
  static let identifier = NSUserInterfaceItemIdentifier("fileExplorerEntryCell")

  private let iconView = NSImageView()
  private let label = NSTextField(labelWithString: "")
  /// The folder of a file in a flat list; gives way before the name does.
  private let directoryLabel = NSTextField(labelWithString: "")
  private let stagedView = NSImageView()
  private let badge = NSTextField(labelWithString: "")
  private let spinner = NSProgressIndicator()
  private let warningView = NSImageView()
  /// Trailing alias mark, shown left of the git badge for a symbolic link.
  private let aliasView = NSImageView()
  /// Sweeps the label while its directory loads for the first time.
  private var shimmerLayer: CAGradientLayer?
  /// Last rendered name, restored after an inline rename.
  private var renderedName = ""
  private var renderedDecoration: GitRowDecoration?
  private var isStruck = false
  private var palette: FileExplorerPalette?
  private var iconSizes: [NSLayoutConstraint] = []
  private var smallIconSizes: [NSLayoutConstraint] = []
  /// Inline-rename callbacks and state, live only while the label is editable.
  private var renameCommit: ((String) -> Void)?
  private var renameCancelled = false
  /// Read by the coordinator so a git-status reload skips a row mid-rename.
  private(set) var isRenaming = false

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    identifier = Self.identifier
    iconView.imageScaling = .scaleProportionallyDown

    label.lineBreakMode = .byTruncatingMiddle
    label.maximumNumberOfLines = 1
    // Layer-backed so a gradient mask can drive the loading shimmer.
    label.wantsLayer = true
    // Truncation must win over widening the cell past the visible column.
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    directoryLabel.lineBreakMode = .byTruncatingTail
    directoryLabel.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)

    stagedView.image = KitIcon.image(.check)
    stagedView.toolTip = "Staged"
    // The letter beside it says it to VoiceOver.
    stagedView.setAccessibilityElement(false)

    badge.setContentHuggingPriority(.required, for: .horizontal)
    badge.setContentCompressionResistancePriority(.required, for: .horizontal)
    badge.isHidden = true

    spinner.style = .spinning
    spinner.controlSize = .small

    warningView.image = KitIcon.image(.warning)
    aliasView.image = KitIcon.image(.link)
    aliasView.toolTip = "Alias"
    aliasView.setAccessibilityLabel("Alias")

    let stack = NSStackView()
    stack.orientation = .horizontal
    stack.spacing = 5
    stack.alignment = .centerY
    stack.translatesAutoresizingMaskIntoConstraints = false
    // The name leads and what changed ends the row, whatever stands between them.
    for view in [iconView, label, directoryLabel, spinner] { stack.addView(view, in: .leading) }
    for view in [iconView, label, directoryLabel] { stack.setCustomSpacing(8, after: view) }
    for view in [warningView, aliasView, stagedView, badge] { stack.addView(view, in: .trailing) }
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
    iconSizes = [
      iconView.widthAnchor.constraint(equalToConstant: 0), iconView.heightAnchor.constraint(equalToConstant: 0),
    ]
    smallIconSizes = [warningView, aliasView, stagedView].flatMap {
      [$0.widthAnchor.constraint(equalToConstant: 0), $0.heightAnchor.constraint(equalToConstant: 0)]
    }
    NSLayoutConstraint.activate(iconSizes + smallIconSizes)
    textField = label
    imageView = iconView
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  // swiftlint:disable:next function_parameter_count
  func configure(
    with entry: FileExplorerEntry,
    isLoading: Bool,
    isShimmering: Bool,
    failure: FileExplorerListingError?,
    decoration: GitRowDecoration?,
    path: String,
    isFlat: Bool,
    chromeTextSize: ChromeTextSize,
    palette: FileExplorerPalette
  ) {
    self.palette = palette
    let metrics = KitMetrics(scale: chromeTextSize.scale)
    for constraint in iconSizes { constraint.constant = metrics.icon }
    for constraint in smallIconSizes { constraint.constant = metrics.scaled(12) }
    label.font = FileExplorerCellFont.label(chromeTextSize)
    directoryLabel.font = FileExplorerCellFont.small(chromeTextSize)
    badge.font = FileExplorerCellFont.badge(chromeTextSize)
    iconView.isHidden = isFlat
    iconView.image = KitIcon.image(entry.isDirectory ? .folder : .file)
    iconView.setAccessibilityLabel(entry.isDirectory ? "Folder" : "File")
    directoryLabel.isHidden = !isFlat
    directoryLabel.stringValue = FileExplorerFeature.parentDirectory(of: path)
    for view in [iconView, warningView, aliasView, stagedView] { view.contentTintColor = palette.text2 }
    directoryLabel.textColor = palette.text2
    toolTip = path
    // A read failure owns the trailing slot, so its warning wins over a badge.
    let effective = failure == nil ? decoration : nil
    renderedName = entry.name
    renderedDecoration = effective
    isStruck = !isFlat
    applyLabel()
    applyBadge(effective)
    aliasView.isHidden = !entry.isSymbolicLink
    spinner.isHidden = !isLoading
    if isLoading {
      spinner.startAnimation(nil)
    } else {
      spinner.stopAnimation(nil)
    }
    setShimmering(isShimmering)
    warningView.isHidden = failure == nil
    warningView.toolTip = failure.map(Self.failureHelp)
    warningView.setAccessibilityLabel(failure.map(Self.failureHelp))
  }

  /// A deleted file is struck through in the tree, where its row would otherwise
  /// look like one that exists; deleted and ignored names are dimmed.
  private func applyLabel() {
    var attributes: [NSAttributedString.Key: Any] = [.font: label.font ?? FileExplorerCellFont.label(.standard)]
    var isDimmed = renderedDecoration == .ignored
    if isStruck, case .file(.deleted, _)? = renderedDecoration {
      attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
      isDimmed = true
    }
    guard isDimmed else {
      label.stringValue = renderedName
      label.textColor = palette?.text
      return
    }
    attributes[.foregroundColor] = palette?.text2
    label.attributedStringValue = NSAttributedString(string: renderedName, attributes: attributes)
  }

  /// Turns the name label into an inline editor and focuses it. `commit` fires
  /// with the typed name on Return or focus loss; Escape reverts silently.
  func beginRename(commit: @escaping (String) -> Void) {
    guard !isRenaming, window != nil else { return }
    isRenaming = true
    renameCancelled = false
    renameCommit = commit
    // Stay borderless so the row keeps its height and the text doesn't shift; a
    // white fill plus focus ring signal editing over the selection.
    label.isEditable = true
    label.isSelectable = true
    label.drawsBackground = true
    label.backgroundColor = .textBackgroundColor
    label.focusRingType = .default
    label.textColor = .labelColor
    label.delegate = self
    window?.makeFirstResponder(label)
    label.currentEditor()?.selectAll(nil)
  }

  // Close an in-flight rename if the outline recycles the row mid-edit, so the
  // typed text and rename state can't ride along on the reused cell.
  override func prepareForReuse() {
    super.prepareForReuse()
    guard isRenaming else { return }
    renameCancelled = true
    endRename()
  }

  private func endRename() {
    isRenaming = false
    renameCommit = nil
    label.isEditable = false
    label.isSelectable = false
    label.drawsBackground = false
    label.focusRingType = .none
    label.delegate = nil
    // Restore the rendered name and tint (a cancel keeps the edited text otherwise).
    applyLabel()
  }

  /// The letter of a changed file with a check once it is staged, or the number of
  /// changed files in a closed folder. The tooltip spells it out for VoiceOver too.
  private func applyBadge(_ decoration: GitRowDecoration?) {
    var help: String?
    var isStaged = false
    switch decoration {
    case .file(let state, let staged):
      isStaged = staged
      let (letter, word, color) =
        switch state {
        case .added: ("A", "New", palette?.green)
        case .modified: ("M", "Modified", palette?.text2)
        case .deleted: ("D", "Deleted", palette?.red)
        case .conflicted: ("C", "Conflict", palette?.orange)
        }
      badge.stringValue = letter
      badge.textColor = color
      help = word
    case .folder(let changes):
      badge.stringValue = "\(changes)"
      badge.textColor = palette?.text2
      help = changes == 1 ? "1 changed file inside" : "\(changes) changed files inside"
    case .ignored, nil:
      break
    }
    badge.isHidden = help == nil
    badge.toolTip = help
    badge.setAccessibilityLabel(help.map { isStaged ? "\($0), staged" : $0 })
    stagedView.isHidden = !isStaged
  }

  override func layout() {
    super.layout()
    shimmerLayer?.frame = label.bounds
  }

  /// Matches `ShimmerModifier`'s look (0.6 dim floor, full-strength band); here
  /// the band sweeps by animating the gradient mask's locations.
  private func setShimmering(_ active: Bool) {
    guard active else {
      label.layer?.mask = nil
      shimmerLayer = nil
      return
    }
    // Cache only once the mask is actually installed: writing shimmerLayer when
    // label.layer is nil would wedge the guard and never shimmer this cell again.
    guard shimmerLayer == nil, let layer = label.layer else { return }
    let gradient = CAGradientLayer()
    gradient.startPoint = CGPoint(x: 0, y: 0.5)
    gradient.endPoint = CGPoint(x: 1, y: 0.5)
    gradient.colors = [
      NSColor.black.withAlphaComponent(0.6).cgColor,
      NSColor.black.cgColor,
      NSColor.black.withAlphaComponent(0.6).cgColor,
    ]
    gradient.locations = [0, 0.5, 1]
    gradient.frame = label.bounds
    let sweep = CABasicAnimation(keyPath: "locations")
    sweep.fromValue = [-1.0, -0.5, 0.0]
    sweep.toValue = [1.0, 1.5, 2.0]
    sweep.duration = 1.5
    sweep.repeatCount = .infinity
    gradient.add(sweep, forKey: "shimmer")
    layer.mask = gradient
    shimmerLayer = gradient
  }

  private static func failureHelp(_ failure: FileExplorerListingError) -> String {
    switch failure {
    case .notFound: "This folder no longer exists. Expand it again to retry."
    case .permissionDenied: "Supacode doesn't have permission to read this folder. Expand it again to retry."
    case .unreadable: "Can't read this folder. Expand it again to retry."
    }
  }
}

extension FileExplorerEntryCellView: NSTextFieldDelegate {
  // Escape aborts the rename; every other end (Return, focus loss) commits.
  func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
    guard commandSelector == #selector(cancelOperation(_:)) else { return false }
    renameCancelled = true
    window?.makeFirstResponder(nil)
    return true
  }

  func controlTextDidEndEditing(_ obj: Notification) {
    guard isRenaming else { return }
    let cancelled = renameCancelled
    let newName = label.stringValue
    let commit = renameCommit
    endRename()
    guard !cancelled else { return }
    commit?(newName)
  }
}

/// Tail cell of a capped listing.
private final class FileExplorerShowMoreCellView: NSTableCellView {
  static let identifier = NSUserInterfaceItemIdentifier("fileExplorerShowMoreCell")

  private let button = NSButton(title: "", target: nil, action: nil)
  private var onTap: (() -> Void)?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    identifier = Self.identifier
    button.bezelStyle = .inline
    button.isBordered = false
    button.target = self
    button.action = #selector(buttonTapped)
    button.translatesAutoresizingMaskIntoConstraints = false
    addSubview(button)
    NSLayoutConstraint.activate([
      button.leadingAnchor.constraint(equalTo: leadingAnchor),
      button.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  func configure(
    remaining: Int, isLoading: Bool, chromeTextSize: ChromeTextSize, palette: FileExplorerPalette,
    onTap: @escaping () -> Void
  ) {
    button.contentTintColor = palette.text2
    button.font = FileExplorerCellFont.label(chromeTextSize)
    button.title = "Show \(remaining) More"
    button.isEnabled = !isLoading
    button.toolTip = "Load the next chunk of this folder's entries."
    self.onTap = onTap
  }

  @objc private func buttonTapped() {
    onTap?()
  }
}
