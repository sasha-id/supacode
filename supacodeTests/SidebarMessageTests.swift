import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Sharing
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
struct SidebarMessageTests {
  // MARK: - Messages.

  @Test func successLeavesByItself() async {
    let clock = TestClock()
    let store = makeStore(clock: clock)

    await store.send(.showMessage(.success("Archived"))) {
      $0.messages = [.success("Archived")]
    }
    await clock.advance(by: .seconds(4))
    await store.receive(\.dismissMessage) {
      $0.messages = []
    }
  }

  @Test func failureStays() async {
    let clock = TestClock()
    let store = makeStore(clock: clock)

    await store.send(.showMessage(.failure("Upload failed"))) {
      $0.messages = [.failure("Upload failed")]
    }
    await clock.advance(by: .seconds(60))
    #expect(store.state.messages == [.failure("Upload failed")])
  }

  @Test func progressIsReplaced() async {
    let clock = TestClock()
    let store = makeStore(clock: clock)

    await store.send(.showMessage(.progress("Merging…"))) {
      $0.messages = [.progress("Merging…")]
    }
    await store.send(.showMessage(.success("Merged"))) {
      $0.messages = [.success("Merged")]
    }
    await clock.advance(by: .seconds(4))
    await store.receive(\.dismissMessage) {
      $0.messages = []
    }
  }

  @Test func messageActionRunsAndClosesTheMessage() async {
    var state = RepositoriesFeature.State()
    var message = SidebarMessage.failure("3 worktrees failed")
    message.action = .showFailed
    state.messages = [message]
    let store = makeStore(state: state, clock: TestClock())

    await store.send(.messageActionTapped(message.id))
    await store.receive(\.dismissMessage) {
      $0.messages = []
    }
    await store.receive(\.setStatusFilter) {
      $0.statusFilter = .failed
    }
  }

  @Test func bellSwitchesTheSidebarAndBack() async {
    let store = makeStore(clock: TestClock())

    await store.send(.toggleNotificationsPane) { $0.sidebarPane = .notifications }
    await store.send(.toggleNotificationsPane) { $0.sidebarPane = .worktrees }
  }

  // MARK: - Row failure.

  @Test(.dependencies) func rowFailureMakesActivityFailed() async {
    let since = Date(timeIntervalSince1970: 100)
    let failure = RowFailure(title: "Setup script failed", since: since)
    var state = SidebarItemFeature.State(
      id: "/tmp/repo/wt", repositoryID: "/tmp/repo", kind: .gitWorktree, name: "wt", branchName: "wt",
      subtitle: nil, workingDirectory: URL(fileURLWithPath: "/tmp/repo/wt"), repositoryAccent: nil,
      isMainWorktree: false, isPinned: false, hasMergedBadge: false)
    state.agentSnapshot.statuses = [agent(.working)]
    let store = TestStore(initialState: state) {
      SidebarItemFeature()
    }

    await store.send(.failureChanged(failure)) { $0.failure = failure }
    #expect(store.state.activity == ActivityState(.failed, since: since))
    await store.send(.failureChanged(nil)) { $0.failure = nil }
    #expect(store.state.activity.status == .working)
  }

  // MARK: - Removed settings.

  @Test(.dependencies) func removedSettingsAreIgnored() throws {
    let encoded = try JSONEncoder().encode(GlobalSettings.default)
    var json = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    #expect(json["agentPresenceBadgesEnabled"] == nil)
    #expect(json["notificationRetentionLimit"] == nil)
    json["agentPresenceBadgesEnabled"] = false
    json["notificationRetentionLimit"] = 50
    json["systemNotificationsEnabled"] = true

    let settings = try JSONDecoder().decode(
      GlobalSettings.self, from: JSONSerialization.data(withJSONObject: json))

    #expect(settings.systemNotificationsEnabled)
    #expect(WorktreeContentHost.notificationLimit == 200)
  }

  // MARK: - Agent question.

  @Test func questionNeedsWaitingAndSameTab() {
    let waiting = agent(.waiting, since: 1)
    let older = notification(waiting.surfaceID, "Which branch?", at: 1)
    let newer = notification(waiting.surfaceID, " Overwrite the file? ", at: 2)

    #expect(AgentQuestion.text(for: waiting, in: [older, newer]) == "Overwrite the file?")
    #expect(AgentQuestion.text(for: waiting, in: [notification(UUID(), "Other tab", at: 3)]) == nil)
    #expect(AgentQuestion.text(for: waiting, in: [notification(waiting.surfaceID, "  ", at: 3)]) == nil)
    let working = AgentStatus(agent: .claude, surfaceID: waiting.surfaceID, state: ActivityState(.working))
    #expect(AgentQuestion.text(for: working, in: [newer]) == nil)
  }

  @Test func questionBelongsToThePresentWait() {
    let waiting = agent(.waiting, since: 100)
    let id = waiting.surfaceID
    let restored = AgentStatus(agent: .claude, surfaceID: id, state: ActivityState(.waiting))

    #expect(AgentQuestion.text(for: waiting, in: [notification(id, "All done", at: 60)]) == nil)
    #expect(AgentQuestion.text(for: waiting, in: [notification(id, "Message first", at: 99.8)]) == "Message first")
    #expect(AgentQuestion.text(for: waiting, in: [notification(id, "State first", at: 100.5)]) == "State first")
    #expect(AgentQuestion.text(for: restored, in: [notification(id, "No start", at: 100)]) == nil)
  }

  // MARK: - Helpers.

  private func makeStore(
    state: RepositoriesFeature.State = RepositoriesFeature.State(), clock: TestClock<Duration>
  ) -> TestStoreOf<RepositoriesFeature> {
    TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.sidebarStructureAutoRecompute = false
      $0.continuousClock = clock
    }
  }

  private func agent(_ status: ActivityStatus, since seconds: Double? = nil) -> AgentStatus {
    let since = seconds.map { Date(timeIntervalSince1970: $0) }
    return AgentStatus(agent: .claude, surfaceID: UUID(), state: ActivityState(status, since: since))
  }

  private func notification(_ surfaceID: UUID, _ body: String, at seconds: Double) -> WorktreeTerminalNotification {
    WorktreeTerminalNotification(
      surfaceID: surfaceID, title: "Claude", body: body, createdAt: Date(timeIntervalSince1970: seconds))
  }
}
