import AppKit
import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import SupacodeSettingsFeature
import SupacodeSettingsShared
import Testing

@testable import supacode

/// Every layout action re-derives the whole layout, so switching tabs sends as few as it can.
@MainActor
struct WorktreeTerminalManagerTabSelectionTests {
  private final class LiveContent: TabContent {
    let id = ContentID()
    let kind: ContentKind = .terminal
    private(set) var renderer: NSView?

    func startSession(at geometry: ContentGeometry) { renderer = NSView() }
    func hibernate() { renderer = nil }
    func snapshot() -> ContentSnapshot {
      ContentSnapshot(id: id, state: .terminal(TerminalContentState(workingDirectory: nil)))
    }
  }

  @Test(.dependencies) func switchingTabsWakesOnlyASleepingTab() throws {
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
    let actions = LockIsolated<[LayoutFeature.Action]>([])
    let store = Store(initialState: state) {
      Reduce<AppFeature.State, AppFeature.Action> { _, action in
        if case .terminals(.layouts(.element(_, let action))) = action { actions.withValue { $0.append(action) } }
        return .none
      }
      AppFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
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
    actions.setValue([])
    manager.handleCommand(.selectTabAtIndex(worktree, index: 2))
    #expect(Array(actions.value.prefix(2)) == [.wakeTab(id: tabs[1].id), .selectTab(id: tabs[1].id)])
  }
}
