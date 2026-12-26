import AppKit
import ComposableArchitecture
import QuickLook
import SupacodeSettingsShared
import SwiftUI

/// The Files pane: what changed in the selected worktree as a flat list, or all
/// its files as a tree. All structure lives in `FileExplorerFeature`.
struct WorktreeFilesInspectorView: View {
  let store: StoreOf<FileExplorerFeature>
  /// Installed editors that can open a single file, for the Open With submenu.
  let fileOpenActions: [OpenWorktreeAction]
  /// The toolbar's resolved editor, naming the default Open action.
  let resolvedOpenAction: OpenWorktreeAction?
  let onOpenFile: (URL, OpenWorktreeAction?) -> Void
  /// Primary open of an unchanged file: runs the open-file script or the system default app.
  let onActivateFile: (URL) -> Void
  let onFocusTerminal: () -> Void
  /// The agent a path is sent to, asked when a menu opens.
  let agentForPath: () -> AgentStatus?
  let onSendPath: (URL, AgentStatus) -> Void

  var body: some View {
    if let context = store.context {
      switch context.unavailabilityReason {
      case .remote:
        KitEmptyState("Files are not available on remote hosts.", icon: .remote)
      case .missing:
        FilesFolderFailure(failure: .notFound, store: store)
      case nil:
        VStack(spacing: 0) {
          FilesHeader(store: store)
          FilesListContent(
            store: store,
            fileOpenActions: fileOpenActions,
            resolvedOpenAction: resolvedOpenAction,
            onOpenFile: onOpenFile,
            onActivateFile: onActivateFile,
            onFocusTerminal: onFocusTerminal,
            agentForPath: agentForPath,
            onSendPath: onSendPath
          )
          if store.tracksChanges, store.rootFailure == nil {
            FilesFooter(store: store)
          }
        }
      }
    } else {
      KitEmptyState("No selection", text: "Select a worktree to browse its files.", icon: .folder)
    }
  }
}

/// Which files are listed, the menu, and the search field.
private struct FilesHeader: View {
  let store: StoreOf<FileExplorerFeature>
  @Environment(\.kitMetrics) private var metrics

  var body: some View {
    HStack(spacing: 0) {
      if store.tracksChanges {
        KitSegmented(
          "Files shown",
          selection: Binding(get: { store.list }, set: { store.send(.listPicked($0)) }),
          options: [.changed, .all]
        ) { list in
          switch list {
          case .changed: changedCount.map { "Changed \($0)" } ?? "Changed"
          case .all: "All Files"
          }
        }
        .help("Show only changed files, or all files")
      }
      Spacer(minLength: metrics.space2)
      KitToolMenu(.more, label: "More") {
        Toggle(
          "Show Ignored Files",
          isOn: Binding(get: { store.showsIgnored }, set: { _ in store.send(.ignoredToggled) })
        )
        .disabled(store.flatPaths != nil)
        Divider()
        Button("Reveal in Finder") {
          guard let root = store.context?.root else { return }
          NSWorkspace.shared.activateFileViewerSelecting([root])
        }
      }
      InspectorCloseRoom()
    }
    .padding(.horizontal, metrics.scaled(6))
    .frame(height: metrics.tabStrip)
    if store.tracksChanges {
      KitSearchField(
        store.list == .all ? "Find in all files" : "Find in changed files",
        text: Binding(get: { store.query }, set: { store.send(.queryChanged($0)) })
      )
      .onSubmit { store.send(.listFocusRequested) }
      .onKeyPress(.downArrow) {
        store.send(.listFocusRequested)
        return .handled
      }
      .padding(
        EdgeInsets(
          top: metrics.scaled(2), leading: metrics.scaled(6), bottom: metrics.scaled(6), trailing: metrics.scaled(6)))
    }
  }

  /// `nil` until git has answered.
  private var changedCount: Int? {
    store.check.answeredAt == nil ? nil : store.activeTree?.gitStatus.changedPaths.count
  }
}

/// What the list holds, and when git last answered.
private struct FilesFooter: View {
  let store: StoreOf<FileExplorerFeature>
  @Environment(\.kitTheme) private var theme
  @Environment(\.kitMetrics) private var metrics

  var body: some View {
    if let footer = store.footer {
      // Every answer moves the start, so this only runs once answers stay out.
      TimelineView(.periodic(from: footer.checkedAt.addingTimeInterval(60), by: 60)) { _ in
        HStack(spacing: metrics.space2) {
          Text(footer.words)
          Spacer(minLength: 0)
          Text(footer.age(at: .now))
        }
      }
      .kitFont(.small)
      .foregroundStyle(theme.text2)
      .lineLimit(1)
      .padding(.horizontal, metrics.scaled(14))
      .padding(.vertical, metrics.space2)
      .overlay(alignment: .top) { theme.line.frame(height: 1) }
    }
  }
}

private struct FilesListContent: View {
  @Bindable var store: StoreOf<FileExplorerFeature>
  let fileOpenActions: [OpenWorktreeAction]
  let resolvedOpenAction: OpenWorktreeAction?
  let onOpenFile: (URL, OpenWorktreeAction?) -> Void
  let onActivateFile: (URL) -> Void
  let onFocusTerminal: () -> Void
  let agentForPath: () -> AgentStatus?
  let onSendPath: (URL, AgentStatus) -> Void
  @State private var quickLookURL: URL?
  @Environment(\.kitMetrics) private var metrics
  @Environment(OpenActionIconStore.self) private var iconStore: OpenActionIconStore?
  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    let flatPaths = store.flatPaths
    VStack(spacing: 0) {
      if let failure = store.rootFailure {
        FilesFolderFailure(failure: failure, store: store)
      } else if let tree = store.activeTree, flatPaths != nil || store.rootListing != nil {
        if store.checkFailed {
          KitMessage("Can’t read changes", mark: .icon(.warning), isInline: true) {
            KitButton("Retry", help: "Check for changes again") { store.send(.refreshRequested) }
          }
          .padding([.horizontal, .bottom], metrics.scaled(6))
        }
        FileExplorerOutlineView(
          worktreeID: store.activeWorktreeID,
          tree: tree,
          flatPaths: flatPaths,
          conflictCount: flatPaths != nil && store.search == nil ? tree.gitStatus.conflictCount : 0,
          showsIgnored: store.showsIgnored,
          isPaneVisible: store.isVisible,
          wantsFocus: store.listWantsFocus,
          fileOpenActions: fileOpenActions,
          resolvedOpenAction: resolvedOpenAction,
          menuIcon: menuIcon(for:),
          actions: FileExplorerOutlineActions(
            isShown: { store.activeWorktreeID == $0 && store.context?.root == $1 },
            toggleDirectory: { store.send(.directoryToggled($0)) },
            select: { store.send(.rowSelected($0)) },
            focusChanged: { store.send(.listFocusChanged($0)) },
            focusTerminal: onFocusTerminal,
            showChanges: {
              store.send(.showChangesRequested(path: $0))
              return store.alert == nil
            },
            agentForPath: agentForPath,
            sendPath: onSendPath,
            activateFile: onActivateFile,
            openFile: onOpenFile,
            showMore: { store.send(.showMoreTapped(directory: $0)) },
            quickLook: { quickLookURL = $0 },
            stage: { store.send(.stageRequested(path: $0, stages: $1)) },
            discard: { store.send(.discardRequested(path: $0)) },
            trash: { store.send(.trashRequested(path: $0)) },
            transferFiles: {
              store.send(.filesTransferRequested(sources: $0, destinationDirectory: $1, operation: $2))
            },
            rename: { store.send(.renameRequested(path: $0, newName: $1)) },
            createItem: { store.send(.createItemRequested(directory: $0, isDirectory: $1)) },
            consumePendingRename: { store.send(.pendingRenameConsumed) }
          ),
          chromeTextSize: settingsFile.global.chromeTextSize
        )
        .quickLookPreview($quickLookURL)
        .onDisappear { quickLookURL = nil }
        // Behind the transparent outline, which keeps its right-click menu and
        // drops working over the empty area.
        .background { FilesEmptyState(store: store) }
      } else {
        ProgressView()
          .controlSize(.small)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    // A held-over URL would re-present Quick Look on reattach, or preview a
    // file from a previously selected worktree.
    .onChange(of: store.activeWorktreeID) { _, _ in
      quickLookURL = nil
    }
    // Finder behavior: while the preview is open, it follows the selection.
    .onChange(of: store.selectedPath) { _, newPath in
      guard quickLookURL != nil else { return }
      guard let newPath, let root = store.context?.root else {
        quickLookURL = nil
        return
      }
      quickLookURL = root.appending(path: newPath)
    }
    .alert($store.scope(state: \.alert, action: \.alert))
  }

  /// Mirrors `OpenWorktreeActionIcon`: an SF Symbol when the action defines
  /// one, otherwise the baked app icon; read, never resolved.
  private func menuIcon(for action: OpenWorktreeAction) -> NSImage? {
    if let symbolName = action.menuSymbolName {
      return NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
    }
    return iconStore?.icon(for: action)
  }
}

/// Why the list has no rows.
private struct FilesEmptyState: View {
  let store: StoreOf<FileExplorerFeature>

  var body: some View {
    if let paths = store.flatPaths {
      if !paths.isEmpty {
        EmptyView()
      } else if store.search != nil {
        KitEmptyState("No files found")
      } else {
        switch store.check {
        case .checking: KitEmptyState("Checking changes…", icon: .refresh)
        case .done: KitEmptyState("No changes", text: "Every file matches the last commit.", icon: .check)
        case .failed: EmptyView()
        }
      }
    } else if let listing = store.rootListing, listing.entries.isEmpty, !listing.isTruncated,
      // Deleted files are rows too, and come from the status, not the listing.
      store.activeTree?.gitStatus.statuses.isEmpty == true
    {
      KitEmptyState("Empty folder", text: "This worktree has no files.", icon: .folder)
    }
  }
}

/// Why the worktree's folder cannot be shown.
private struct FilesFolderFailure: View {
  let failure: FileExplorerListingError
  let store: StoreOf<FileExplorerFeature>

  var body: some View {
    switch failure {
    case .notFound:
      KitEmptyState("Folder missing", text: "It was moved or deleted outside Supacode.", icon: .folder) {
        KitButton("Check Again", help: "Look for the folder again") { store.send(.folderCheckRequested) }
      }
    case .permissionDenied:
      KitEmptyState("Can’t open this folder", text: "Supacode has no permission to read it.", icon: .lock) {
        tryAgain
      }
    case .unreadable:
      KitEmptyState("Can’t open this folder", text: "It cannot be read.", icon: .folder) { tryAgain }
    }
  }

  private var tryAgain: some View {
    KitButton("Try Again", help: "Read this folder again") { store.send(.refreshRequested) }
  }
}
