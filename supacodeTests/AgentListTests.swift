import Foundation
import IdentifiedCollections
import Sharing
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

/// The entries of the bell's list and the menu bar.
@MainActor
struct AgentListTests {
  private static let root = URL(fileURLWithPath: "/tmp/repo")
  private static let repositoryID = RepositoryID("/tmp/repo")
  private let first = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
  private let second = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

  @Test func sixMessagesAreOneEntryWithTheNewestQuestion() {
    var state = makeState(["feature/one"])
    setAgents([agent(.waiting, on: first, since: 15)], on: "feature/one", in: &state)
    setMessages(
      (0..<6).reversed().map { message(first, "Question \($0)", at: 10 + Double($0)) }, on: "feature/one", in: &state)

    let list = compute(&state)
    #expect(list.needsYou.count == 1)
    #expect(list.needsYou.first?.question == "Question 5")
    #expect(list.needsYou.first?.title == .name("feature/one"))
    #expect(list.needsYou.first?.place(tab: nil) == "repo, Claude Code")
    // The same tab is not repeated below.
    #expect(list.earlier.isEmpty)
  }

  @Test func groupsListTheLongestWaitFirst() {
    var state = makeState(["a", "b", "c", "d"])
    setAgents([agent(.waiting, on: UUID(), since: 9)], on: "a", in: &state)
    setAgents([agent(.waiting, on: UUID(), since: 2)], on: "b", in: &state)
    setAgents([agent(.failed, on: UUID(), since: 1), agent(.finished, on: UUID(), since: 3)], on: "c", in: &state)
    setAgents([agent(.working, on: UUID(), since: 1), agent(.idle, on: UUID(), since: 1)], on: "d", in: &state)

    let list = compute(&state)
    #expect(list.needsYou.map(\.worktreeID) == [id("b"), id("a")])
    #expect(list.failed.map(\.worktreeID) == [id("c")])
    #expect(list.finished.map(\.worktreeID) == [id("c")])
    #expect(list.needsYou.map(\.hasSiblings) == [false, false])
    #expect(list.failed.map(\.hasSiblings) == [true])
    #expect(list.failed.first?.place(tab: 3) == "repo, Claude Code, tab 3")
    #expect(list.restText == "1 working, 1 finished")
  }

  @Test func moreMessagesInTheSameStateChangeNothing() {
    var state = makeState(["one"])
    setAgents([agent(.working, on: first, since: 1)], on: "one", in: &state)
    let before = compute(&state)
    setMessages([message(first, "Step 2", at: 3), message(first, "Step 1", at: 2)], on: "one", in: &state)
    #expect(compute(&state) == before)
  }

  @Test func earlierHasTheNewestOfEachQuietTab() {
    var state = makeState(["one", "two"])
    setAgents([agent(.idle, on: first, since: 1)], on: "one", in: &state)
    setMessages([message(first, "b", at: 5), message(first, "a", at: 4)], on: "one", in: &state)
    setMessages([message(second, "c", at: 7)], on: "two", in: &state)

    let list = compute(&state)
    #expect(list.earlier.map(\.surfaceID) == [second, first])
    #expect(list.earlier.map(\.state.since) == [date(7), date(5)])
    #expect(list.isCalm)
  }

  @Test func calmNamesWhatStillRuns() {
    var state = makeState(["one"])
    var list = compute(&state)
    #expect(list.isCalm)
    #expect(!list.hasAgents)
    #expect(list.restText == "Start one in a worktree.")

    setAgents([agent(.idle, on: first, since: 1)], on: "one", in: &state)
    list = compute(&state)
    #expect(list.hasAgents)
    #expect(list.restText == nil)

    setAgents([agent(.working, on: first, since: 1)], on: "one", in: &state)
    #expect(compute(&state).restText == "1 working")
  }

  @Test func ownTitleReplacesTheBranch() {
    var state = makeState(["one"])
    setAgents([agent(.failed, on: first, since: 1)], on: "one", in: &state)
    state.$sidebar.withLock { sidebar in
      sidebar.setCustomization(title: "Spicy", color: nil, worktree: id("one"), in: Self.repositoryID)
    }
    #expect(compute(&state).failed.first?.title == .text("Spicy"))
  }

  @Test func remoteFolderIsNotNamedTwice() throws {
    let folder = RepositoriesFeature.remoteFolderRepository(
      host: RemoteHost(alias: "devbox"), remotePath: "/home/me/notes")
    let rowID = try #require(folder.folderRowID)
    var state = RepositoriesFeature.State(reconciledRepositories: [folder])
    state.sidebarItems[id: rowID]?.agentSnapshot.statuses = [agent(.waiting, on: first, since: 1)]

    let entry = compute(&state).needsYou.first
    #expect(entry?.title == .text("notes"))
    #expect(entry?.place(tab: nil) == "Claude Code")
  }

  @Test func archivedWorktreesAreLeftOut() {
    var state = makeState(["one"])
    setAgents([agent(.waiting, on: first, since: 1)], on: "one", in: &state)
    setMessages([message(second, "a", at: 1)], on: "one", in: &state)
    state.$sidebar.withLock { sidebar in
      sidebar.insert(worktree: id("one"), in: Self.repositoryID, bucket: .archived, item: .init(archivedAt: date(1)))
    }
    let list = compute(&state)
    #expect(list.needsYou.isEmpty)
    #expect(list.earlier.isEmpty)
  }

  @Test(
    arguments: [
      (0, "now"), (59, "now"), (6 * 60, "6m"), (59.9 * 60, "59m"), (3 * 3600, "3h"), (3 * 86400, "3d"), (-5, "now"),
    ] as [(TimeInterval, String)])
  func ageText(seconds: TimeInterval, text: String) {
    #expect(AgentList.ageText(since: date(0), now: date(seconds)) == text)
  }

  // MARK: - Helpers.

  private func id(_ name: String) -> Worktree.ID { WorktreeID("/tmp/repo/\(name)") }

  private func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

  private func compute(_ state: inout RepositoriesFeature.State) -> AgentList {
    state.reconcileSidebarForTesting()
    return state.menuBarSectionsCache
  }

  private func agent(_ status: ActivityStatus, on surfaceID: UUID, since: TimeInterval) -> AgentStatus {
    AgentStatus(agent: .claude, surfaceID: surfaceID, state: ActivityState(status, since: date(since)))
  }

  private func message(_ surfaceID: UUID, _ body: String, at time: TimeInterval) -> WorktreeTerminalNotification {
    WorktreeTerminalNotification(surfaceID: surfaceID, title: "claude", body: body, createdAt: date(time))
  }

  private func setAgents(_ agents: [AgentStatus], on name: String, in state: inout RepositoriesFeature.State) {
    state.sidebarItems[id: id(name)]?.agentSnapshot.statuses = agents.sorted { $0.isBefore($1) }
  }

  private func setMessages(
    _ messages: [WorktreeTerminalNotification], on name: String, in state: inout RepositoriesFeature.State
  ) {
    state.sidebarItems[id: id(name)]?.notifications = IdentifiedArray(uniqueElements: messages)
  }

  private func makeState(_ names: [String]) -> RepositoriesFeature.State {
    let repository = Repository(
      id: Self.repositoryID,
      rootURL: Self.root,
      name: "repo",
      worktrees: IdentifiedArray(
        uniqueElements: names.map {
          Worktree(
            id: id($0), name: $0, detail: "", workingDirectory: URL(fileURLWithPath: id($0).rawValue),
            repositoryRootURL: Self.root)
        })
    )
    return RepositoriesFeature.State(reconciledRepositories: [repository])
  }
}
