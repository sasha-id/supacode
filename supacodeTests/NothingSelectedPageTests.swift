import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct NothingSelectedPageTests {
  private func entry(_ name: String, _ status: ActivityStatus) -> AgentList.Entry {
    AgentList.Entry(
      worktreeID: WorktreeID("/tmp/repo/\(name)"), surfaceID: UUID(), agent: .claude, state: ActivityState(status),
      title: .name(name), repository: "repo")
  }

  @Test func whatWaitsComesFirst() {
    var list = AgentList()
    list.needsYou = [entry("a", .waiting)]
    list.failed = [entry("b", .failed), entry("c", .failed)]
    list.finished = [entry("d", .finished)]
    var askedForRecent = false
    let page = NothingSelectedPage(list) {
      askedForRecent = true
      return RecentWorktrees(ids: [])
    }
    #expect(page.title == "1 agent needs you")
    #expect(page.text == "Two failed and one finished since you last looked.")
    #expect(page.sections.map(\.title) == ["Needs you", "Failed", "Finished"])
    #expect(page.rows.count == 4)
    #expect(!askedForRecent)
  }

  @Test func theLastWorktreesWhenNothingWaits() {
    var list = AgentList()
    list.workingCount = 13
    let page = NothingSelectedPage(list) { RecentWorktrees(ids: ["/tmp/repo/a"]) }
    #expect(page.title == "Nothing needs you")
    #expect(page.text == "13 agents are working.")
    #expect(page.sections.map(\.title) == ["Recent"])

    #expect(NothingSelectedPage(AgentList()) { RecentWorktrees(ids: []) }.sections.isEmpty)
    #expect(NothingSelectedPage(AgentList()) { RecentWorktrees(ids: []) }.text == nil)
  }
}
