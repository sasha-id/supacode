import ComposableArchitecture
import Darwin
import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

/// An agent's own report (OSC 7501) and how it goes before the hooks.
@MainActor
struct AgentPresenceProgramStatusTests {
  private static let surfaceID = UUID()

  private struct Harness {
    var state = AgentPresenceFeature.State()

    @MainActor mutating func send(_ action: AgentPresenceFeature.Action, at time: TimeInterval) {
      withDependencies {
        $0.date = .constant(Date(timeIntervalSince1970: time))
      } operation: {
        _ = AgentPresenceFeature().reduce(into: &state, action: action)
      }
    }

    @MainActor mutating func report(
      _ state: ProgramStatusReport.State, _ agent: SkillAgent? = .claude, message: String? = nil,
      at time: TimeInterval, isViewed: Bool = false
    ) {
      let report = ProgramStatusReport(state: state, agent: agent, message: message)
      send(.programStatusReceived(surfaceID: surfaceID, report: report, isViewed: isViewed), at: time)
    }

    @MainActor mutating func hook(
      _ event: AgentHookEvent.EventName, _ agent: SkillAgent = .claude, pid: pid_t? = getpid(), at time: TimeInterval
    ) {
      let event = AgentHookEvent(agent: agent.rawValue, event: event.rawValue, surfaceID: surfaceID, pid: pid)
      send(.hookEventReceived(event), at: time)
    }

    /// Every agent the terminal shows, so a second one never hides.
    @MainActor var statuses: [ActivityState] { state.rowSnapshot(across: [surfaceID]).statuses.map(\.state) }
    @MainActor var agents: Set<SkillAgent> { state.agents(forSurface: surfaceID) }
  }

  private static func since(_ status: ActivityStatus, _ time: TimeInterval) -> [ActivityState] {
    [ActivityState(status, since: Date(timeIntervalSince1970: time))]
  }

  // MARK: - States.

  @Test(arguments: [
    (ProgramStatusReport.State.idle, ActivityStatus.idle), (.working, .working), (.blocked, .waiting),
    (.done, .finished), (.error, .failed),
  ])
  func aReportSetsTheStatusWithoutAnyHook(_ state: ProgramStatusReport.State, _ status: ActivityStatus) {
    var harness = Harness()
    harness.report(state, .codex, at: 5)
    #expect(harness.agents == [.codex])
    #expect(harness.statuses == Self.since(status, 5))
  }

  @Test func codexNeedsTheUserUntilItContinues() {
    var harness = Harness()
    harness.report(.idle, .codex, at: 0)
    harness.report(.working, .codex, at: 10)
    harness.report(.blocked, .codex, at: 20)
    #expect(harness.statuses == Self.since(.waiting, 20))
    // Looking at it is no answer.
    harness.send(.viewed(surfaceID: Self.surfaceID), at: 25)
    #expect(harness.statuses == Self.since(.waiting, 20))
    harness.report(.working, .codex, at: 30)
    #expect(harness.statuses == Self.since(.working, 30))
    #expect(harness.state.hasActivity(in: [Self.surfaceID]))
  }

  @Test func anInterruptedTurnFinishesNothing() {
    var harness = Harness()
    harness.report(.working, at: 10)
    harness.report(.idle, at: 20)
    #expect(harness.statuses == Self.since(.idle, 20))
  }

  @Test func finishedLastsUntilTheUserLooks() {
    var harness = Harness()
    harness.report(.working, at: 10)
    harness.report(.done, at: 20)
    #expect(harness.statuses == Self.since(.finished, 20))
    harness.send(.viewed(surfaceID: Self.surfaceID), at: 30)
    harness.report(.done, at: 40)
    #expect(harness.statuses == Self.since(.idle, 20))

    harness.report(.working, at: 50)
    harness.report(.done, at: 60, isViewed: true)
    #expect(harness.statuses == Self.since(.idle, 60))
  }

  @Test func aRepeatedReportChangesNothingAlsoAfterItWasRead() {
    var harness = Harness()
    harness.report(.blocked, message: "Run rm?", at: 10)
    let before = harness.state
    harness.report(.blocked, message: "Run rm?", at: 20)
    #expect(harness.state == before)

    harness.send(.markRead(surfaces: [Self.surfaceID]), at: 25)
    #expect(harness.statuses.map(\.status) == [.idle])
    harness.report(.blocked, message: "Run rm?", at: 30)
    #expect(harness.statuses.map(\.status) == [.idle])
    // Another question is news.
    harness.report(.blocked, message: "Run ls?", at: 40)
    #expect(harness.statuses == Self.since(.waiting, 40))
  }

  // MARK: - Before the hooks.

  @Test func theReminderAMinuteAfterDoneIsNoNeed() {
    var harness = Harness()
    harness.hook(.sessionStart, at: 0)
    harness.report(.working, at: 10)
    harness.report(.done, at: 20)
    harness.hook(.awaitingInput, at: 80)
    #expect(harness.statuses == Self.since(.finished, 20))
  }

  @Test(arguments: [
    AgentHookEvent.EventName.busy, .awaitingInput, .idle, .error, .compacting, .sessionStart, .sessionEnd,
  ])
  func hooksNoLongerSetTheStateOfAnAgentThatReports(_ event: AgentHookEvent.EventName) {
    var harness = Harness()
    harness.hook(.sessionStart, at: 0)
    harness.report(.blocked, at: 10)
    harness.hook(event, at: 20)
    harness.hook(event, pid: nil, at: 30)
    #expect(harness.statuses == Self.since(.waiting, 10))
  }

  @Test func aTerminalHasOneAgentState() {
    var harness = Harness()
    harness.report(.done, .claude, at: 10)
    // An agent the reporting one runs has hooks of its own.
    harness.hook(.sessionStart, .codex, at: 20)
    harness.hook(.awaitingInput, .codex, pid: nil, at: 21)
    #expect(harness.agents == [.claude])
    #expect(harness.statuses == Self.since(.finished, 10))
    harness.report(.idle, .codex, at: 30)
    #expect(harness.agents == [.codex])
    #expect(harness.statuses == Self.since(.idle, 30))
    harness.report(.clear, nil, at: 40)
    #expect(harness.agents.isEmpty)
  }

  @Test func anAgentWithHooksIsCoveredByTheOneItRuns() {
    var harness = Harness()
    harness.hook(.sessionStart, .grok, at: 0)
    harness.hook(.busy, .grok, at: 1)
    harness.report(.blocked, .codex, at: 10)
    #expect(harness.agents == [.codex])
    #expect(harness.statuses == Self.since(.waiting, 10))
    harness.report(.idle, .codex, at: 15)
    #expect(!harness.state.hasActivity(in: [Self.surfaceID]))

    harness.report(.clear, nil, at: 20)
    #expect(harness.agents == [.grok])
    #expect(harness.statuses == Self.since(.working, 1))
    harness.hook(.idle, .grok, at: 30)
    #expect(harness.statuses == Self.since(.finished, 30))
  }

  @Test(arguments: [true, false])
  func aNeedFromWhileItWasCoveredIsNotReplayed(_ endsWithClear: Bool) {
    var harness = Harness()
    harness.hook(.sessionStart, .grok, at: 0)
    harness.report(.working, .codex, at: 10)
    harness.hook(.sessionStart, .codex, pid: 42, at: 11)
    harness.hook(.awaitingInput, .grok, at: 12)
    #expect(harness.statuses == Self.since(.working, 10))
    if endsWithClear {
      harness.report(.clear, nil, at: 20)
    } else {
      let key = AgentPresenceFeature.PresenceKey(agent: .codex, surfaceID: Self.surfaceID)
      harness.send(.livenessSweepResult(snapshot: [key: [42]], alive: [key: []]), at: 20)
    }
    #expect(harness.agents == [.grok])
    #expect(harness.statuses.map(\.status) == [.idle])
    harness.hook(.awaitingInput, .grok, at: 30)
    #expect(harness.statuses.map(\.status) == [.idle])
    harness.hook(.busy, .grok, at: 40)
    harness.hook(.awaitingInput, .grok, at: 50)
    #expect(harness.statuses == Self.since(.waiting, 50))
  }

  @Test func anotherTerminalKeepsItsHooks() {
    var harness = Harness()
    harness.report(.working, at: 0)
    let other = UUID()
    let event = AgentHookEvent(agent: "claude", event: "awaiting_input", surfaceID: other, pid: nil)
    harness.send(.hookEventReceived(event), at: 1)
    #expect(harness.state.rowSnapshot(across: [other]).statuses.map(\.state.status) == [.waiting])
  }

  // MARK: - The end of the program.

  @Test func clearHandsTheTerminalBackToTheHooks() {
    var harness = Harness()
    harness.hook(.sessionStart, at: 0)
    harness.report(.done, at: 10)
    harness.report(.clear, nil, at: 20)
    harness.report(.clear, nil, at: 21)
    #expect(harness.agents.isEmpty)
    #expect(harness.statuses.isEmpty)
    // What the agent's hooks still send while it exits brings nothing back.
    harness.hook(.sessionEnd, at: 22)
    harness.hook(.idle, at: 23)
    #expect(harness.agents.isEmpty)

    harness.hook(.sessionStart, .grok, at: 30)
    harness.hook(.awaitingInput, .grok, at: 31)
    #expect(harness.agents == [.grok])
    #expect(harness.statuses == Self.since(.waiting, 31))
  }

  @Test func clearLeavesAnAgentThatOnlyHasHooks() {
    var harness = Harness()
    harness.hook(.sessionStart, .grok, at: 0)
    harness.report(.clear, nil, at: 10)
    #expect(harness.agents == [.grok])
  }

  @Test func theHooksPidStillEndsAnAgentThatDied() {
    var harness = Harness()
    harness.report(.working, at: 0)
    harness.hook(.sessionStart, pid: 42, at: 1)
    #expect(harness.state.agentsBySurface()[Self.surfaceID]?.map(\.pids) == [[42]])
    let key = AgentPresenceFeature.PresenceKey(agent: .claude, surfaceID: Self.surfaceID)
    harness.send(.livenessSweepResult(snapshot: [key: [42]], alive: [key: []]), at: 2)
    #expect(harness.agents.isEmpty)
    harness.hook(.sessionStart, at: 3)
    harness.hook(.busy, at: 4)
    #expect(harness.statuses == Self.since(.working, 4))
  }
}
