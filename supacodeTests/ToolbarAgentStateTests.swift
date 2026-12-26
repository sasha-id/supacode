import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import OrderedCollections
import SwiftUI
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct ToolbarAgentStateTests {
  private let start = Date(timeIntervalSince1970: 1_000)

  private func agent(_ agent: SkillAgent, _ status: ActivityStatus, at offset: TimeInterval = 0) -> AgentStatus {
    AgentStatus(
      agent: agent, surfaceID: UUID(), state: ActivityState(status, since: start.addingTimeInterval(offset)))
  }

  private func row(_ agents: AgentStatus...) -> SidebarItemFeature.State {
    var row = makeRow(id: "/tmp/repo/tiles", name: "feature/tiles")
    row.agentSnapshot.statuses = agents.sorted { $0.isBefore($1) }
    return row
  }

  private func makeRow(
    id: String, name: String, repositoryID: Repository.ID = "/tmp/repo",
    kind: SidebarItemFeature.State.Kind = .gitWorktree
  ) -> SidebarItemFeature.State {
    SidebarItemFeature.State(
      id: WorktreeID(id), repositoryID: repositoryID, kind: kind, name: name, branchName: name, subtitle: nil,
      workingDirectory: URL(fileURLWithPath: id), repositoryAccent: nil, isMainWorktree: kind == .folder,
      isPinned: false, hasMergedBadge: false)
  }

  private func makeWorktree(id: String, name: String, root: String = "/tmp/repo") -> Worktree {
    Worktree(
      id: WorktreeID(id), name: name, detail: "", workingDirectory: URL(fileURLWithPath: id),
      repositoryRootURL: URL(fileURLWithPath: root))
  }

  private func makeState(
    _ worktrees: Worktree..., repositoryID: Repository.ID = "/tmp/repo", name: String = "repo"
  ) -> RepositoriesFeature.State {
    let repository = Repository(
      id: repositoryID, rootURL: worktrees[0].repositoryRootURL, name: name,
      worktrees: IdentifiedArray(uniqueElements: worktrees))
    var state = RepositoriesFeature.State()
    state.repositories = [repository]
    return state
  }

  @Test func severalAgentsShowMostUrgent() {
    let codex = agent(.codex, .working)
    let claude = agent(.claude, .waiting, at: 60)
    let state = ToolbarAgentState(row: row(codex, claude))

    #expect(state.activity == claude.state)
    #expect(state.agent == claude)
    #expect(state.others == [.init(status: .working, count: 1)])
  }

  @Test func othersAreCountedByStateMostUrgentFirst() {
    let state = ToolbarAgentState(
      row: row(agent(.claude, .waiting), agent(.codex, .idle), agent(.kimi, .working), agent(.grok, .working)))

    #expect(state.others == [.init(status: .working, count: 2), .init(status: .idle, count: 1)])
    #expect(state.othersInOne == [.init(status: .working, count: 3)])
  }

  @Test func clickOpensAgentTab() {
    let claude = agent(.claude, .waiting)
    let row = row(claude)

    #expect(
      ToolbarAgentState(row: row).showAction(in: row.id) == .show(worktreeID: row.id, surfaceID: claude.surfaceID))
  }

  @Test func scriptAtWorkOpensNoAgentTab() {
    var row = row(agent(.claude, .idle))
    row.isProgressBusy = true
    row.programSince = start
    let state = ToolbarAgentState(row: row)

    #expect(state.activity == ActivityState(.working, since: start))
    #expect(state.showAction(in: row.id) == nil)
    #expect(state.others == [.init(status: .idle, count: 1)])
  }

  @Test func olderScriptAtWorkDoesNotPointAtWorkingAgent() {
    let codex = agent(.codex, .working, at: 60)
    var row = row(codex)
    row.isProgressBusy = true
    row.programSince = start
    #expect(ToolbarAgentState(row: row).showAction(in: row.id) == nil)

    row.programSince = start.addingTimeInterval(120)
    #expect(ToolbarAgentState(row: row).agent == codex)
  }

  @Test func failedScriptDoesNotPointAtFailedAgent() {
    var row = row(agent(.claude, .failed))
    row.failure = RowFailure(title: "Tests", since: start)

    #expect(ToolbarAgentState(row: row).showAction(in: row.id) == nil)
  }

  @Test func changingWorktreeHidesItsAgents() {
    var row = row(agent(.claude, .waiting))
    row.lifecycle = .archiving
    let state = ToolbarAgentState(row: row)

    #expect(state.activity.status == .archiving)
    #expect(state.agent == nil)
    #expect(state.question == nil)
    #expect(state.others.isEmpty)
  }

  @Test func questionComesFromTheWaitingAgentsTab() {
    let claude = agent(.claude, .waiting)
    var row = row(claude)
    row.notifications = [
      WorktreeTerminalNotification(surfaceID: UUID(), title: "Codex", body: "Other tab", createdAt: start),
      WorktreeTerminalNotification(
        surfaceID: claude.surfaceID, title: "Claude", body: "Run the migration?", createdAt: start),
    ]
    #expect(ToolbarAgentState(row: row).question == "Run the migration?")

    row.agentSnapshot.statuses = [
      AgentStatus(agent: .claude, surfaceID: claude.surfaceID, state: ActivityState(.working))
    ]
    #expect(ToolbarAgentState(row: row).question == nil)
  }

  @Test(arguments: [(20.0, "now"), (-5, "now"), (360, "6m"), (10_800, "3h"), (259_200, "3d")])
  func ageText(seconds: TimeInterval, expected: String) {
    #expect(ToolbarAge.text(since: start, now: start.addingTimeInterval(seconds)) == expected)
  }

  @Test func aQuestionIsReadableOrGone() {
    #expect(ReadableOrGone.width(of: 200, in: nil, least: 80) == 200)
    #expect(ReadableOrGone.width(of: 200, in: 300, least: 80) == 200)
    #expect(ReadableOrGone.width(of: 200, in: 80, least: 80) == 80)
    #expect(ReadableOrGone.width(of: 200, in: 79, least: 80) == 0)
    // A short one is whole, or gone as well.
    #expect(ReadableOrGone.width(of: 50, in: 50, least: 80) == 50)
    #expect(ReadableOrGone.width(of: 50, in: 40, least: 80) == 0)
  }

  @Test func folderHasNoBranch() {
    let worktree = makeWorktree(id: "/tmp/recipes", name: "recipes", root: "/tmp/recipes")
    let row = makeRow(id: "/tmp/recipes", name: "recipes", repositoryID: "/tmp/recipes", kind: .folder)
    let title = WorktreeToolbarTitle(
      row: SelectedWorktreeSlice(row), worktree: worktree,
      repositories: makeState(worktree, repositoryID: "/tmp/recipes", name: "recipes"))

    #expect(title.name == "recipes")
    #expect(title.branchName == nil)
    #expect(title.repositoryName == nil)
    #expect(!title.canRenameBranch)
  }

  @Test func titleNamesRepositoryAndBranch() {
    let worktree = makeWorktree(id: "/tmp/repo/tiles", name: "feature/tiles")
    let state = makeState(worktree)
    state.$sidebar.withLock { $0.sections["/tmp/repo"] = .init(title: "Atlas", color: .teal) }
    let title = WorktreeToolbarTitle(row: SelectedWorktreeSlice(row()), worktree: worktree, repositories: state)

    #expect(title.name == "feature/tiles")
    #expect(title.branchName == "feature/tiles")
    #expect(title.repositoryName == "Atlas")
    #expect(title.color == .teal)
    #expect(title.tooltip == "feature/tiles\nAtlas")
    #expect(title.canRenameBranch)
    #expect(title.canOpen)
  }

  @Test func menuActsOnTheWorktreeSelectedNow() {
    let first = makeWorktree(id: "/tmp/repo/tiles", name: "feature/tiles")
    let second = makeWorktree(id: "/tmp/repo/legend", name: "feature/legend")
    var state = makeState(first, second)
    #expect(WorktreeToolbarTitle.selected(in: state) == nil)

    for worktree in [first, second] {
      state.selection = .worktree(worktree.id)
      state.selectedWorktreeSlice = SelectedWorktreeSlice(makeRow(id: worktree.id.rawValue, name: worktree.name))
      let selected = WorktreeToolbarTitle.selected(in: state)
      #expect(selected?.worktreeID == worktree.id)
      #expect(selected?.branchName == worktree.name)
    }

    state.repositories = []
    #expect(WorktreeToolbarTitle.selected(in: state) == nil)
  }

  @Test func ownTitleKeepsTheBranchForCopying() {
    let worktree = makeWorktree(id: "/tmp/repo/tiles", name: "feature/tiles")
    var row = row()
    row.customTitle = "Who changed what"
    let title = WorktreeToolbarTitle(
      row: SelectedWorktreeSlice(row), worktree: worktree, repositories: makeState(worktree))

    #expect(title.name == "Who changed what")
    #expect(title.branchName == "feature/tiles")
  }

  @Test func worktreeBeingCreatedCannotBeOpened() {
    var row = row()
    row.lifecycle = .pending
    let title = WorktreeToolbarTitle(
      row: SelectedWorktreeSlice(row), worktree: nil, repositories: RepositoriesFeature.State())

    #expect(title.name == "feature/tiles")
    #expect(title.path == nil)
    #expect(!title.canOpen)
    #expect(!title.canRenameBranch)
  }

  @Test func remoteNameSaysWhere() {
    let host = RemoteHost(alias: "build-box", username: "dev")
    let worktree = Worktree(
      location: .remote(host, workingDirectory: "/srv/tiles", repositoryRoot: "/srv/repo"), kind: .git,
      name: "feature/tiles", detail: "")
    var state = RepositoriesFeature.State()
    state.repositories = [
      Repository(
        id: "/tmp/repo", rootURL: worktree.repositoryRootURL, name: "repo",
        worktrees: IdentifiedArray(uniqueElements: [worktree]), host: host)
    ]
    let repositoryID = state.repositories[0].id
    let row = makeRow(id: worktree.id.rawValue, name: worktree.name, repositoryID: repositoryID)
    let title = WorktreeToolbarTitle(row: SelectedWorktreeSlice(row), worktree: worktree, repositories: state)

    #expect(title.host == host)
    #expect(title.tooltip == "feature/tiles on dev@build-box\nrepo")
  }

  @Test func editorsThatCannotOpenOverSSHAreOff() {
    let installed: [OpenWorktreeAction] = [.zed, .xcode, .finder]
    let local = ToolbarEditors(selection: .xcode, installed: installed, host: nil)
    #expect(local.all == [.zed, .xcode])
    #expect(local.usual == .xcode)
    #expect(local.canOpen(.xcode))
    // ⌘O opens Finder then, so the menu must not name an editor.
    #expect(ToolbarEditors(selection: .finder, installed: installed, host: nil).usual == .finder)

    let remote = ToolbarEditors(selection: .zed, installed: installed, host: RemoteHost(alias: "build-box"))
    #expect(remote.canOpen(.zed))
    #expect(!remote.canOpen(.xcode))
  }
}
