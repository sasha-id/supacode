import AppKit
import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import SupacodeSettingsFeature
import SupacodeSettingsShared
import Testing

@testable import supacode

/// Switching tabs only selects; the reducer wakes the tab when it sleeps and shows.
@MainActor
struct WorktreeTerminalManagerTabSelectionTests {
  private final class LiveContent: TabContent {
    let id = ContentID()
    let kind: ContentKind = .terminal
    private(set) var renderer: NSView?
    var starts = true

    func startSession(at geometry: ContentGeometry) { if starts { renderer = NSView() } }
    func hibernate() { renderer = nil }
    func snapshot() -> ContentSnapshot {
      ContentSnapshot(id: id, state: .terminal(TerminalContentState(workingDirectory: nil)))
    }
  }

  /// `inOwnWindow`: the pane floats while the main window shows another worktree.
  @Test(.dependencies, .timeLimit(.minutes(15)), arguments: [false, true])
  func switchingTabsWakesOnlyASleepingTab(inOwnWindow: Bool) async {
    let worktree = Worktree(
      id: WorktreeID("/tmp/repo/wt-switch"), name: "wt", detail: "",
      workingDirectory: URL(fileURLWithPath: "/tmp/repo/wt-switch"),
      repositoryRootURL: URL(fileURLWithPath: "/tmp/repo"))
    let contents = [LiveContent(), LiveContent()]
    for content in contents { #expect(ContentRuntime.liveValue.provision(content, at: .fallback)) }
    defer { for content in contents { ContentRuntime.liveValue.remove(content.id, tombstone: false) } }
    let tabs = contents.map { TabItem(id: TabID(), title: "Tab", content: $0.snapshot()) }
    let paneID = PaneID()
    var state = AppFeature.State(repositories: RepositoriesFeature.State(), settings: SettingsFeature.State())
    state.terminals.layouts = [
      LayoutFeature.State(
        id: worktree.id,
        layout: PaneLayout(
          tree: SplitTree(view: paneID),
          panes: [Pane(id: paneID, tabs: IdentifiedArray(uniqueElements: tabs), selectedTabID: tabs[0].id)],
          focusedPaneID: paneID))
    ]
    state.terminals.selectedWorktreeID = inOwnWindow ? WorktreeID("/tmp/repo/other") : worktree.id
    if inOwnWindow { state.terminals.layouts[id: worktree.id]?.windowedPaneIDs = [paneID] }
    let clock = TestClock()
    let actions = LockIsolated<[LayoutFeature.Action]>([])
    let store = Store(initialState: state) {
      Reduce<AppFeature.State, AppFeature.Action> { _, action in
        if case .terminals(.layouts(.element(_, let action))) = action { actions.withValue { $0.append(action) } }
        return .none
      }
      AppFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.contentRuntime = .liveValue
      $0[ContentSessionKiller.self] = ContentSessionKiller(kill: { _, _ in })
    }
    let manager = withDependencies {
      $0.zmxClient = .noop
    } operation: {
      WorktreeTerminalManager(runtime: GhosttyRuntime())
    }
    manager.appStore = store

    manager.handleCommand(.selectTabAtIndex(worktree, index: 2))
    manager.handleCommand(.selectRelativeTab(worktree, forward: true))
    #expect(actions.value == [.selectTab(id: tabs[1].id), .selectTab(id: tabs[0].id)])

    contents[1].hibernate()
    contents[1].starts = false
    actions.setValue([])
    manager.handleCommand(.selectTab(worktree, tabID: tabs[1].id))
    #expect(actions.value == [.selectTab(id: tabs[1].id), .wakeTab(id: tabs[1].id)])

    // The wake fails: selecting the tab again leaves its Retry button.
    // On a busy main actor the wake may start its sleep only after an advance.
    while store.withState({ $0.terminals.layouts[id: worktree.id]?.wakeFailedTabs.isEmpty == true }) {
      await clock.advance(by: LayoutFeature.wakeDeferral)
    }
    actions.setValue([])
    manager.handleCommand(.selectTabAtIndex(worktree, index: 2))
    #expect(actions.value == [.selectTab(id: tabs[1].id)])
    #expect(store.withState { $0.terminals.layouts[id: worktree.id]?.wakeFailedTabs } == [tabs[1].id])
  }
}
