import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared
@testable import supacode

/// ⇧⌘U and a click on an entry: both open the agent's own tab.
@MainActor
struct AppFeatureJumpToLatestUnreadTests {
  private static let worktreeID = WorktreeID("/tmp/repo/wt-1")
  private let surfaceID = UUID()
  private let otherSurfaceID = UUID()

  @Test(.dependencies) func noOpWhenNoAgentNeedsYou() async {
    let commands = LockIsolated<[TerminalClient.Command]>([])
    let store = makeStore(.busy, .idle, commands: commands)
    await store.send(.jumpToLatestUnread)
    await store.finish()
    #expect(commands.value.isEmpty)
  }

  @Test(.dependencies) func jumpOpensTheAgentThatWaits() async {
    let commands = LockIsolated<[TerminalClient.Command]>([])
    let store = makeStore(.awaitingInput, .error, commands: commands)
    await store.send(.jumpToLatestUnread)
    await store.receive(\.repositories.selectWorktree)
    await store.finish()
    #expect(focused(commands) == [surfaceID])
  }

  @Test(.dependencies) func clickOpensTab() async {
    let commands = LockIsolated<[TerminalClient.Command]>([])
    let store = makeStore(.awaitingInput, .error, commands: commands)
    // The second tab, not just the worktree.
    await store.send(
      .repositories(.agentStatus(.show(worktreeID: Self.worktreeID, surfaceID: otherSurfaceID))))
    await store.receive(\.repositories.selectWorktree)
    await store.finish()
    #expect(focused(commands) == [otherSurfaceID])
  }

  @Test(.dependencies) func lookingKeepsWaiting() async {
    let store = makeStore(.awaitingInput, .error)
    await store.send(.repositories(.agentStatus(.show(worktreeID: Self.worktreeID, surfaceID: surfaceID))))
    await store.send(.terminalEvent(.surfaceViewed(surfaceID: surfaceID)))
    await store.finish()
    await store.skipReceivedActions()
    #expect(store.state.repositories.menuBarSectionsCache.needsYou.map(\.surfaceID) == [surfaceID])
  }

  @Test(.dependencies) func markFinishedKeepsFailed() async throws {
    let store = makeStore(.busy, .error)
    let json = """
      {"event": "idle", "v": 1, "agent": "claude", "surface_id": "\(surfaceID)", "pid": 42}
      """
    let event = try JSONDecoder().decode(AgentHookEvent.self, from: Data(json.utf8))
    await store.send(.terminalEvent(.agentHookEventReceived(event)))
    await store.finish()
    await store.skipReceivedActions()
    #expect(store.state.repositories.menuBarSectionsCache.finished.map(\.surfaceID) == [surfaceID])

    await store.send(.repositories(.agentStatus(.markAllFinishedRead)))
    await store.finish()
    await store.skipReceivedActions()
    #expect(store.state.repositories.menuBarSectionsCache.finished.isEmpty)
    #expect(store.state.repositories.menuBarSectionsCache.failed.map(\.surfaceID) == [otherSurfaceID])
  }

  // MARK: - Helpers.

  private func focused(_ commands: LockIsolated<[TerminalClient.Command]>) -> [UUID] {
    commands.value.compactMap {
      if case .focusSurface(_, _, let surfaceID, _) = $0 { surfaceID } else { nil }
    }
  }

  /// One worktree with two tabs, an agent in each.
  private func makeStore(
    _ activity: AgentPresenceFeature.Activity,
    _ otherActivity: AgentPresenceFeature.Activity,
    commands: LockIsolated<[TerminalClient.Command]> = LockIsolated([])
  ) -> TestStoreOf<AppFeature> {
    let root = URL(fileURLWithPath: "/tmp/repo")
    let worktree = Worktree(
      id: Self.worktreeID, name: "wt-1", detail: "",
      workingDirectory: URL(fileURLWithPath: Self.worktreeID.rawValue), repositoryRootURL: root)
    var repositories = RepositoriesFeature.State(
      reconciledRepositories: [Repository(id: "/tmp/repo", rootURL: root, name: "repo", worktrees: [worktree])])
    var presence = AgentPresenceFeature.State()
    for (surfaceID, activity) in [(surfaceID, activity), (otherSurfaceID, otherActivity)] {
      presence.bySurface[surfaceID] = [.claude]
      presence.records[.init(agent: .claude, surfaceID: surfaceID)] = .init(
        activity: activity, pids: [42], since: Date(timeIntervalSince1970: 1))
    }
    repositories.sidebarItems[id: Self.worktreeID]?.surfaceIDs = [surfaceID, otherSurfaceID]
    repositories.sidebarItems[id: Self.worktreeID]?.agentSnapshot = presence.rowSnapshot(
      across: [surfaceID, otherSurfaceID])
    repositories.reconcileSidebarForTesting()
    var state = AppFeature.State(repositories: repositories, settings: SettingsFeature.State())
    state.agentPresence = presence
    let store = TestStore(initialState: state) {
      AppFeature()
    } withDependencies: {
      $0.continuousClock = ImmediateClock()
      $0.date = .constant(Date(timeIntervalSince1970: 100))
      $0.terminalClient.markLayoutsDirty = { _ in }
      $0.terminalClient.send = { command in commands.withValue { $0.append(command) } }
      $0.terminalClient.tabID = { _, surfaceID in TabID(rawValue: surfaceID) }
      $0.terminalClient.selectedSurfaceID = { _ in nil }
      $0.terminalClient.isSurfaceViewed = { _ in false }
      $0.worktreeInfoWatcher.send = { _ in }
    }
    store.exhaustivity = .off
    return store
  }
}
