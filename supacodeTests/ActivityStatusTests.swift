import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

struct ActivityStatusTests {
  private func state(_ status: ActivityStatus, _ since: TimeInterval? = nil) -> ActivityState {
    ActivityState(status, since: since.map(Date.init(timeIntervalSince1970:)))
  }

  @Test func theMostUrgentStatusWins() {
    let order: [ActivityStatus] = [.waiting, .failed, .working, .finished, .idle]
    for index in order.indices {
      let rest = order[index...].reversed().map { state($0) }
      #expect(ActivityState.mostUrgent(rest).status == order[index])
    }
    #expect(ActivityState.mostUrgent([]) == .idle)
  }

  @Test func theLongestOneStandsForThoseThatShareAStatus() {
    let reduced = ActivityState.mostUrgent([
      state(.working, 1), state(.waiting, 30), state(.waiting), state(.waiting, 20),
    ])
    #expect(reduced == state(.waiting, 20))
  }

  @Test func countsMatchWhatEachFilterShows() {
    let statuses: [ActivityStatus] = [
      .waiting, .waiting, .failed, .working, .creating, .archiving, .deleting, .finished, .idle, .missing,
    ]
    let counts = StatusCounts(statuses)
    #expect(counts[.all] == 10)
    #expect(counts[.waiting] == 2)
    #expect(counts[.failed] == 1)
    #expect(counts[.working] == 4)
    #expect(counts[.finished] == 1)
    for filter in StatusFilter.allCases {
      #expect(counts[filter] == statuses.count { filter.includes($0) })
    }
  }

  // MARK: - Overview.

  private func item(
    _ status: ActivityStatus, _ since: TimeInterval, agent: SkillAgent = .claude, in surfaceID: UUID = UUID()
  ) -> AgentOverview.Item {
    .init(
      worktreeID: "/tmp/repo/wt",
      repositoryID: "/tmp/repo",
      agent: AgentStatus(agent: agent, surfaceID: surfaceID, state: state(status, since))
    )
  }

  @Test func overviewListsWaitingFailedFinishedEachLongestFirst() {
    let (done, failed) = (item(.finished, 1), item(.failed, 2))
    let (late, early) = (item(.waiting, 9), item(.waiting, 3))
    let overview = AgentOverview(items: [done, item(.working, 0), late, item(.idle, 0), failed, early])

    #expect(overview.items == [early, late, failed, done])
    #expect(overview.attentionCount == 3)
    #expect(overview.finishedCount == 1)
    #expect(overview.workingCount == 1)
  }

  @Test func nextWrapsRoundAndKeepsThePlaceOfAnAgentThatLeft() {
    let (waiting, failed) = (item(.waiting, 1), item(.failed, 1))
    let (done, doneLater) = (item(.finished, 1), item(.finished, 2))
    let overview = AgentOverview(items: [waiting, failed, doneLater])

    #expect(overview.next(after: nil) == waiting)
    #expect(overview.next(after: waiting) == failed)
    #expect(overview.next(after: failed) == doneLater)
    #expect(overview.next(after: doneLater) == waiting)
    // `done` was looked at, so it is no longer listed.
    #expect(overview.next(after: done) == doneLater)
    #expect(AgentOverview().next(after: nil) == nil)
  }

  @Test func aTabWithTwoAgentsIsOneStop() {
    let shared = UUID()
    let (claude, codex) = (item(.waiting, 1, in: shared), item(.waiting, 2, agent: .codex, in: shared))
    let (failed, done) = (item(.failed, 1), item(.finished, 5))
    let sharedDone = item(.finished, 1, agent: .pi, in: shared)
    let overview = AgentOverview(items: [claude, codex, sharedDone, failed, done])

    #expect(overview.attentionCount == 3)
    #expect(overview.next(after: claude) == failed)
    #expect(overview.next(after: failed) == done)
    #expect(overview.next(after: done) == claude)
    #expect(overview.previous(before: claude) == done)
    #expect(overview.previous(before: done) == failed)
    #expect(overview.previous(before: failed) == claude)
  }

  @Test func previousIsTheSameOrderBackwards() {
    let (waiting, failed) = (item(.waiting, 1), item(.failed, 1))
    let (done, doneLater) = (item(.finished, 1), item(.finished, 2))
    let overview = AgentOverview(items: [waiting, failed, doneLater])

    #expect(overview.previous(before: nil) == doneLater)
    #expect(overview.previous(before: doneLater) == failed)
    #expect(overview.previous(before: failed) == waiting)
    #expect(overview.previous(before: waiting) == doneLater)
    #expect(overview.previous(before: done) == failed)
    #expect(AgentOverview().previous(before: nil) == nil)
  }

  // MARK: - Tab.

  @MainActor
  @Test func aTabShowsItsAgentsAndItsPrograms() {
    let chrome = TerminalTabChrome()
    #expect(chrome.activity == .idle)
    chrome.progress = TerminalTabProgressDisplay(style: .indeterminate)
    #expect(chrome.activity.status == .working)
    chrome.agentActivity = state(.waiting, 5)
    #expect(chrome.activity == state(.waiting, 5))
    chrome.setPresentation(active: false, selected: false)
    #expect(chrome.presentedActivity == .idle)
  }
}
