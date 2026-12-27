import AppKit
import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// One worktree's terminal area on the layout engine: the pane tree, its
/// window-activity sync, and terminal auto-focus. The question before closing tabs
/// presents outside this tree, from `CloseTabsQuestionHost`.
struct WorktreeLayoutView: View {
  let worktree: Worktree
  let manager: WorktreeTerminalManager
  let terminalsStore: StoreOf<TerminalsFeature>
  let runtime: ContentRuntime
  /// Whether this worktree is the one on screen. Deselected trees stay mounted
  /// so a switch never reparents a surface, so everything that reaches out of
  /// the tree — focus claims — has to gate on this.
  var isSelected = true
  var isLifecycleBusy = false
  @State private var windowActivity = WindowActivityState.inactive
  @State private var windowActivityReader = WindowActivityReader()
  // Reading `\.colorScheme` invalidates this body when the window appearance
  // flips (terminal-driven Light/Dark), so the unfocused-split overlay retints.
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    // Re-read config-derived colors on every Ghostty config reload.
    let _ = manager.configGeneration
    let _ = colorScheme
    let selectedContentID = selectedContentID
    Group {
      // An empty layout offers a start instead of an empty pane tree.
      if let layoutStore = terminalsStore.scope(
        state: \.layouts[id: worktree.id],
        action: \.layouts[id: worktree.id]
      ), !layoutStore.layout.panes.isEmpty {
        LayoutContentView(
          store: layoutStore,
          runtime: runtime,
          unfocusedOverlay: manager.unfocusedSplitOverlay(),
          services: manager.renderServices(for: worktree.id),
          isLifecycleBusy: isLifecycleBusy
        )
      } else if let appStore = manager.appStore {
        // Its buttons act on the selected worktree; every other tree is hidden.
        EmptyTerminalPaneView(store: appStore).kitPanel()
      } else {
        Color.clear
      }
    }
    .background(
      WindowFocusObserverView(reader: windowActivityReader) { activity in
        windowActivity = activity
        host?.syncFocus(windowIsKey: activity.isKeyWindow, windowIsVisible: activity.isVisible)
      }
    )
    .onAppear {
      if isSelected, shouldAutoFocusTerminal {
        host?.focusSelectedTab()
      }
      syncResolvedWindowActivity()
    }
    .onChange(of: selectedContentID) {
      if isSelected, shouldAutoFocusTerminal {
        host?.focusSelectedTab()
      }
      syncResolvedWindowActivity()
    }
  }

  private var host: WorktreeContentHost? {
    manager.hostIfExists(for: worktree.id)
  }

  /// The focused pane's selected content; drives the auto-focus handoff when
  /// selection moves (Cmd+T, tab click, deeplink jump).
  private var selectedContentID: UUID? {
    guard let layout = terminalsStore.layouts[id: worktree.id]?.layout,
      let focused = layout.focusedPaneID
    else { return nil }
    return layout.panes[id: focused]?.selectedTab?.content.id.rawValue
  }

  private var shouldAutoFocusTerminal: Bool {
    guard let responder = NSApp.keyWindow?.firstResponder else { return true }
    return !(responder is NSTableView) && !(responder is NSOutlineView)
  }

  private func syncResolvedWindowActivity() {
    // The observed window is authoritative; `NSApp.keyWindow` can be another
    // window entirely (e.g. the command palette panel).
    let activity = windowActivityReader.current ?? windowActivity
    host?.syncFocus(windowIsKey: activity.isKeyWindow, windowIsVisible: activity.isVisible)
  }
}

/// Asks the selected worktree's question before closing tabs. Mounted at the
/// window's root, like every sheet (see `QuestionSheets`), and a view of its own
/// so that layout changes re-run nothing else.
struct CloseTabsQuestionHost: View {
  let terminalsStore: StoreOf<TerminalsFeature>
  let repositoriesStore: StoreOf<RepositoriesFeature>

  var body: some View {
    if let worktree = repositoriesStore.state.worktree(for: repositoriesStore.selectedWorktreeID),
      let layoutStore = terminalsStore.scope(
        state: \.layouts[id: worktree.id],
        action: \.layouts[id: worktree.id]
      )
    {
      CloseTabsQuestionPresenter(store: layoutStore, host: worktree.host)
    }
  }
}

private struct CloseTabsQuestionPresenter: View {
  let store: StoreOf<LayoutFeature>
  let host: RemoteHost?

  var body: some View {
    // One raised from a windowed pane is asked in that pane's window.
    let isHere = store.closeQuestion.map { !store.windowedPaneIDs.contains($0.paneID) } ?? true
    Color.clear.closeTabsQuestion(store: store, isHere: isHere, runtime: .liveValue, host: host) {
      NSApplication.shared.surfaceMainWindow()
    }
  }
}
