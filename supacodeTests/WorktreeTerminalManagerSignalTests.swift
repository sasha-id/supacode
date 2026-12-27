import Clocks
import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

/// What an agent reports after a restart, in a worktree that was not opened yet.
@MainActor
struct WorktreeTerminalManagerSignalTests {
  private static let root = "/tmp/restored-agent"

  private struct Harness {
    let manager: WorktreeTerminalManager
    let server: AgentHookSocketServer
    let store: StoreOf<AppFeature>
    let surface: UUID
  }

  private func makeWorktree(at path: String) -> Worktree {
    let directory = URL(fileURLWithPath: path)
    return Worktree(
      id: WorktreeID(path), name: directory.lastPathComponent, detail: "", workingDirectory: directory,
      repositoryRootURL: URL(fileURLWithPath: Self.root))
  }

  /// A layout with one terminal in `worktreeID`, as it is after hydration: no host and no live content.
  private func makeHarness(
    _ worktreeID: Worktree.ID, clock: any Clock<Duration> = ContinuousClock(),
    configure: (inout AppFeature.State, UUID) -> Void = { _, _ in }
  ) -> Harness {
    let server = AgentHookSocketServer(
      socketPathOverride: "/tmp/supacode-tests/\(UUID().uuidString)")
    let manager = withDependencies {
      $0.zmxClient = .noop
    } operation: {
      WorktreeTerminalManager(runtime: GhosttyRuntime(), socketServer: server, clock: clock)
    }
    let surface = UUID()
    let paneID = PaneID()
    let tab = TabItem(
      id: TabID(rawValue: surface), title: "Tab",
      content: ContentSnapshot(
        id: ContentID(rawValue: surface),
        state: .terminal(TerminalContentState(workingDirectory: nil, launch: LaunchOverride(bypassZmx: true)))))
    var state = AppFeature.State()
    state.terminals.layouts = [
      LayoutFeature.State(
        id: worktreeID,
        layout: PaneLayout(
          tree: SplitTree(view: paneID),
          panes: [Pane(id: paneID, tabs: [tab], selectedTabID: tab.id)],
          focusedPaneID: paneID))
    ]
    configure(&state, surface)
    let store = Store(initialState: state) {
      AppFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.date = .constant(Date(timeIntervalSince1970: 1_000_000))
      $0.contentRuntime = ContentRuntime()
      $0.terminalClient.markLayoutsDirty = { _ in }
      $0.terminalClient.send = { _ in }
    }
    manager.appStore = store
    return Harness(manager: manager, server: server, store: store, surface: surface)
  }

  private func firstReport(_ events: AsyncStream<TerminalClient.Event>) async -> AgentHookEvent? {
    for await event in events {
      if case .agentHookEventReceived(let report) = event { return report }
    }
    return nil
  }

  @Test(.dependencies, .timeLimit(.minutes(15)))
  func aReportShowsAndArchiveAsksBeforeTheWorktreeIsOpened() async throws {
    let worktree = makeWorktree(at: "\(Self.root)/owl")
    let repository = Repository(
      id: RepositoryID(Self.root), rootURL: URL(fileURLWithPath: Self.root), name: "repo",
      worktrees: [makeWorktree(at: Self.root), worktree])
    let harness = makeHarness(worktree.id) { state, surface in
      state.repositories.repositories = [repository]
      state.repositories.repositoryRoots = [repository.rootURL]
      state.repositories.reconcileSidebarForTesting()
      state.repositories.sidebarItems[id: worktree.id]?.surfaceIDs = [surface]
      // Restored, so idle until it reports.
      state.agentPresence.bySurface[surface] = [.claude]
      state.agentPresence.records[.init(agent: .claude, surfaceID: surface)] = .init(pids: [42])
    }
    defer { harness.server.shutdown() }
    let events = harness.manager.eventStream()

    harness.server.onContextSignal?("claude", "event=busy;pid=42", harness.surface)

    let report = try #require(await firstReport(events))
    #expect(report.pid == 42)
    #expect(harness.manager.hostIfExists(for: worktree.id) == nil)
    await harness.store.send(.terminalEvent(.agentHookEventReceived(report))).finish()
    let status = harness.store.withState {
      $0.repositories.sidebarItems[id: worktree.id]?.activity.status
    }
    #expect(status == .working)
    harness.store.send(.repositories(.requestArchiveWorktree(worktree.id, repository.id)))
    #expect(harness.store.withState { $0.repositories.archiveQuestion?.title } == "Archive owl?")
    #expect(!harness.store.withState { $0.repositories.isWorktreeArchived(worktree.id) })
  }

  @Test(.dependencies, .timeLimit(.minutes(15)))
  func anAgentThatFinishesAsItsWorktreeIsOpenedIsNotLeftWorking() async throws {
    let clock = TestClock()
    let worktree = makeWorktree(at: "\(Self.root)/owl")
    let harness = makeHarness(worktree.id, clock: clock)
    defer { harness.server.shutdown() }
    let events = harness.manager.eventStream()

    harness.server.onContextSignal?("claude", "event=idle;pid=42", harness.surface)
    // Its terminal has no live surface yet, so it counts as one that hibernates.
    _ = harness.manager.host(for: worktree)
    try #require(harness.manager.pendingIdleHookCountForTesting == 1)

    // The held report may start its sleep only after an advance, on a busy main actor.
    while harness.manager.pendingIdleHookCountForTesting > 0 {
      await clock.advance(by: .milliseconds(400))
    }
    let report = try #require(await firstReport(events))
    #expect(report.eventName == .idle)
  }

  @Test(.dependencies, .timeLimit(.minutes(15)))
  func onlyKnownTerminalsCountAndAnotherComputersPidDoesNot() async throws {
    let id = WorktreeID("devbox/srv/owl")
    try #require(RepositoriesFeature.parseRemoteRoot(id.rawValue) != nil)
    let harness = makeHarness(id)
    defer { harness.server.shutdown() }
    let events = harness.manager.eventStream()

    harness.server.onContextSignal?("claude", "event=error", UUID())
    harness.server.onContextSignal?("claude", "event=busy;pid=42", harness.surface)

    let report = try #require(await firstReport(events))
    #expect(report.eventName == .busy)
    #expect(report.surfaceID == harness.surface)
    #expect(report.pid == nil)
  }
}
