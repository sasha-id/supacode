import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct AppFeatureAgentStatusTests {
  private let first = UUID()
  private let second = UUID()
  private static let firstID = WorktreeID("/tmp/repo/first")
  private static let secondID = WorktreeID("/tmp/repo/second")

  private func worktree(_ id: Worktree.ID) -> Worktree {
    Worktree(
      id: id,
      name: URL(fileURLWithPath: id.rawValue).lastPathComponent,
      detail: "",
      workingDirectory: URL(fileURLWithPath: id.rawValue),
      repositoryRootURL: URL(fileURLWithPath: "/tmp/repo")
    )
  }

  /// Two worktrees with one tab and one agent each.
  private func makeStore(
    _ firstActivity: AgentPresenceFeature.Activity,
    _ secondActivity: AgentPresenceFeature.Activity,
    viewed: UUID? = nil,
    selected: LockIsolated<UUID?> = LockIsolated(nil),
    commands: LockIsolated<[TerminalClient.Command]> = LockIsolated([])
  ) -> TestStoreOf<AppFeature> {
    let repository = Repository(
      id: "/tmp/repo",
      rootURL: URL(fileURLWithPath: "/tmp/repo"),
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [worktree(Self.firstID), worktree(Self.secondID)])
    )
    var repositories = RepositoriesFeature.State(reconciledRepositories: [repository])
    var presence = AgentPresenceFeature.State()
    let tabs = [(Self.firstID, first, firstActivity, 1.0), (Self.secondID, second, secondActivity, 2.0)]
    for (id, surfaceID, activity, since) in tabs {
      presence.bySurface[surfaceID] = [.claude]
      presence.records[.init(agent: .claude, surfaceID: surfaceID)] = .init(
        activity: activity, pids: [42], since: Date(timeIntervalSince1970: since))
      repositories.sidebarItems[id: id]?.surfaceIDs = [surfaceID]
      repositories.sidebarItems[id: id]?.agentSnapshot = presence.rowSnapshot(
        across: [surfaceID])
    }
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
      $0.terminalClient.selectedSurfaceID = { _ in selected.value }
      $0.terminalClient.isSurfaceViewed = { $0 == viewed }
      $0.worktreeInfoWatcher.send = { _ in }
    }
    store.exhaustivity = .off
    return store
  }

  private func event(_ name: AgentHookEvent.EventName, on surfaceID: UUID) throws -> AgentHookEvent {
    let json = """
      {"event": "\(name.rawValue)", "v": 1, "agent": "claude", "surface_id": "\(surfaceID)", "pid": 42}
      """
    return try JSONDecoder().decode(AgentHookEvent.self, from: Data(json.utf8))
  }

  private func status(_ id: Worktree.ID, in store: TestStoreOf<AppFeature>) -> ActivityStatus? {
    store.state.repositories.sidebarItems[id: id]?.activity.status
  }

  @Test(.dependencies) func aReportReachesTheRowTheCountsAndTheDock() async throws {
    let store = makeStore(.busy, .busy)
    await store.send(.terminalEvent(.agentHookEventReceived(try event(.awaitingInput, on: first))))
    await store.finish()
    await store.skipReceivedActions()

    #expect(status(Self.firstID, in: store) == .waiting)
    #expect(store.state.repositories.statusCounts[.waiting] == 1)
    #expect(store.state.repositories.agentOverview.items.map(\.worktreeID) == [Self.firstID])
    #expect(store.state.dockAttentionCount == 1)
  }

  @Test(.dependencies) func aTurnThatEndsInTheTabOnScreenIsNotFinished() async throws {
    let store = makeStore(.busy, .busy, viewed: first)
    await store.send(.terminalEvent(.agentHookEventReceived(try event(.idle, on: first))))
    await store.send(.terminalEvent(.agentHookEventReceived(try event(.idle, on: second))))
    await store.finish()
    await store.skipReceivedActions()

    #expect(status(Self.firstID, in: store) == .idle)
    #expect(status(Self.secondID, in: store) == .finished)
    // Finished work never counts.
    #expect(store.state.dockAttentionCount == 0)

    await store.send(.terminalEvent(.surfaceViewed(surfaceID: second)))
    await store.finish()
    await store.skipReceivedActions()
    #expect(status(Self.secondID, in: store) == .idle)
  }

  @Test(.dependencies) func whatAnAgentReportsItselfReachesTheRowTheSameWay() async {
    let store = makeStore(.busy, .busy, viewed: first)
    let done = ProgramStatusReport(state: .done, agent: .claude)
    await store.send(.terminalEvent(.programStatusReceived(surfaceID: first, report: done)))
    await store.send(.terminalEvent(.programStatusReceived(surfaceID: second, report: done)))
    await store.finish()
    await store.skipReceivedActions()
    #expect(status(Self.firstID, in: store) == .idle)
    #expect(status(Self.secondID, in: store) == .finished)
    #expect(store.state.dockAttentionCount == 0)

    let blocked = ProgramStatusReport(state: .blocked, agent: .claude)
    await store.send(.terminalEvent(.programStatusReceived(surfaceID: first, report: blocked)))
    await store.finish()
    await store.skipReceivedActions()
    #expect(status(Self.firstID, in: store) == .waiting)
    #expect(store.state.dockAttentionCount == 1)
  }

  @Test(.dependencies) func markAsReadEndsWaitingInThatWorktreeOnly() async {
    let store = makeStore(.awaitingInput, .error)
    await store.send(.repositories(.agentStatus(.markWorktreesRead([Self.firstID]))))
    await store.finish()
    await store.skipReceivedActions()

    #expect(status(Self.firstID, in: store) == .idle)
    #expect(status(Self.secondID, in: store) == .failed)

    await store.send(.repositories(.agentStatus(.markTabRead(surfaceID: second))))
    await store.finish()
    await store.skipReceivedActions()
    #expect(status(Self.secondID, in: store) == .idle)
  }

  @Test(.dependencies) func markAsReadInATabsMenuReachesTheRow() async {
    let store = makeStore(.awaitingInput, .error)
    await store.send(.terminalEvent(.tabMarkedRead(surfaceID: first)))
    await store.finish()
    await store.skipReceivedActions()

    #expect(status(Self.firstID, in: store) == .idle)
    #expect(status(Self.secondID, in: store) == .failed)
  }

  @Test(.dependencies) func markAllFinishedReadEndsOnlyFinished() async throws {
    let store = makeStore(.busy, .awaitingInput)
    await store.send(.terminalEvent(.agentHookEventReceived(try event(.idle, on: first))))
    await store.finish()
    await store.skipReceivedActions()
    #expect(status(Self.firstID, in: store) == .finished)

    await store.send(.repositories(.agentStatus(.markAllFinishedRead)))
    await store.finish()
    await store.skipReceivedActions()
    #expect(status(Self.firstID, in: store) == .idle)
    #expect(status(Self.secondID, in: store) == .waiting)
  }

  @Test(.dependencies, arguments: [RepositoriesFeature.AgentStatusAction.showNext, .showPrevious])
  func nextAndPreviousOpenEachAgentInTurnAndWrapRound(
    action: RepositoriesFeature.AgentStatusAction
  ) async {
    let selected = LockIsolated<UUID?>(nil)
    let commands = LockIsolated<[TerminalClient.Command]>([])
    let store = makeStore(.error, .awaitingInput, selected: selected, commands: commands)

    // Waiting before failed, then round again; backwards it starts at the end.
    let forwards = [(Self.secondID, second), (Self.firstID, first), (Self.secondID, second)]
    let backwards = [(Self.firstID, first), (Self.secondID, second), (Self.firstID, first)]
    for (worktreeID, surfaceID) in action == .showNext ? forwards : backwards {
      await store.send(.repositories(.agentStatus(action)))
      await store.finish()
      await store.skipReceivedActions()
      #expect(store.state.repositories.selectedWorktreeID == worktreeID)
      #expect(
        commands.value.contains(
          .focusSurface(worktree(worktreeID), tabID: TabID(rawValue: surfaceID), surfaceID: surfaceID)))
      selected.setValue(surfaceID)
      commands.setValue([])
    }
  }
}
