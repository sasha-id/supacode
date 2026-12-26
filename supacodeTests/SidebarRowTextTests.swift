import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

/// The words of a sidebar row and of the strip below the list.
@MainActor
struct SidebarRowTextTests {
  private static let now = Date(timeIntervalSince1970: 1_000_000)

  private func ago(minutes: Double) -> Date { Self.now.addingTimeInterval(-minutes * 60) }

  private func agent(_ agent: SkillAgent, _ status: ActivityStatus, minutes: Double) -> AgentStatus {
    AgentStatus(agent: agent, surfaceID: UUID(), state: ActivityState(status, since: ago(minutes: minutes)))
  }

  private func detail(
    _ activity: ActivityState? = nil, agents: [AgentStatus] = [], failure: RowFailure? = nil
  ) -> String {
    SidebarRowText.detail(
      activity: activity ?? .mostUrgent(agents.map(\.state)), agents: agents, failure: failure, now: Self.now)
  }

  @Test func ageText() {
    let expected: KeyValuePairs<Double, (String, String)> = [
      -1: ("now", "now"), 0.3: ("now", "now"), 1: ("1m", "1 minute"), 6: ("6m", "6 minutes"),
      59.9: ("59m", "59 minutes"), 60: ("1h", "1 hour"), 180: ("3h", "3 hours"), 1440: ("1d", "1 day"),
      4320: ("3d", "3 days"),
    ]
    for (minutes, words) in expected {
      #expect(SidebarRowText.age(since: ago(minutes: minutes), now: Self.now) == words.0)
      #expect(SidebarRowText.spokenAge(since: ago(minutes: minutes), now: Self.now) == words.1)
    }
    #expect(SidebarRowText.age(since: nil, now: Self.now).isEmpty)
    #expect(SidebarRowText.spokenAge(since: nil, now: Self.now).isEmpty)
  }

  @Test func detailLineOneAgent() {
    #expect(detail(agents: [agent(.codex, .waiting, minutes: 6)]) == "Codex needs you, 6m")
    #expect(detail(agents: [agent(.claude, .failed, minutes: 22)]) == "Claude Code failed, 22m")
    #expect(detail(agents: [agent(.codex, .working, minutes: 0)]) == "Codex is working")
    #expect(detail(agents: [agent(.codex, .idle, minutes: 180)]) == "Codex is idle, 3h")
  }

  @Test func detailLineSeveralAgents() {
    let working = [agent(.codex, .working, minutes: 1), agent(.claude, .working, minutes: 30)]
    #expect(
      detail(agents: working + [agent(.claude, .waiting, minutes: 9)]) == "3 agents: 1 needs you 9m, 2 working")
    #expect(
      detail(agents: [agent(.claude, .waiting, minutes: 2), agent(.codex, .waiting, minutes: 9)])
        == "2 agents: 2 need you 9m")
  }

  @Test func detailLineWithoutAnAgentToName() {
    #expect(detail(ActivityState(.idle, since: ago(minutes: 3 * 24 * 60))) == "Idle, 3d")
    #expect(detail(ActivityState(.missing)) == "Folder missing")
    // A script runs next to a quiet agent: the row is not working because of the agent.
    #expect(
      detail(ActivityState(.working, since: ago(minutes: 4)), agents: [agent(.codex, .idle, minutes: 9)])
        == "Working, 4m")
  }

  @Test func aRemoteRepositoryNamesItsComputer() {
    #expect(SidebarRowText.repository("ml-train", host: "build-box") == "ml-train on build-box")
    #expect(SidebarRowText.repository("ml-train", host: nil) == "ml-train")
  }

  @Test func detailLineNamesWhatFailed() {
    let since = ago(minutes: 5)
    let failure = RowFailure(title: "Setup script failed", since: since)
    #expect(
      detail(ActivityState(.failed, since: since), agents: [agent(.codex, .failed, minutes: 9)], failure: failure)
        == "Setup script failed, 5m")
  }
}
