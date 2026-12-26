import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct AgentMenuTests {
  private static let worktreeID = WorktreeID("/tmp/repo/legend-panel")
  private let surfaceID = UUID()

  private func makeState(_ activity: AgentPresenceFeature.Activity?) -> AppFeature.State {
    let root = URL(fileURLWithPath: "/tmp/repo")
    let worktree = Worktree(
      id: Self.worktreeID, name: "legend-panel", detail: "",
      workingDirectory: URL(fileURLWithPath: Self.worktreeID.rawValue), repositoryRootURL: root)
    var repositories = RepositoriesFeature.State(
      reconciledRepositories: [Repository(id: "/tmp/repo", rootURL: root, name: "repo", worktrees: [worktree])])
    if let activity {
      var presence = AgentPresenceFeature.State()
      presence.bySurface[surfaceID] = [.claude]
      presence.records[.init(agent: .claude, surfaceID: surfaceID)] = .init(
        activity: activity, pids: [42], since: Date(timeIntervalSince1970: 1))
      repositories.sidebarItems[id: Self.worktreeID]?.surfaceIDs = [surfaceID]
      repositories.sidebarItems[id: Self.worktreeID]?.agentSnapshot = presence.rowSnapshot(across: [surfaceID])
    }
    repositories.reconcileSidebarForTesting()
    return AppFeature.State(repositories: repositories, settings: SettingsFeature.State())
  }

  @Test(.dependencies) func showNextDisabledWhenEmpty() {
    #expect(!makeState(nil).computeWorktreeMenuSnapshot().canShowNextAgent)
    #expect(!makeState(.busy).computeWorktreeMenuSnapshot().canShowNextAgent)
    #expect(makeState(.awaitingInput).computeWorktreeMenuSnapshot().canShowNextAgent)
    #expect(makeState(.error).computeWorktreeMenuSnapshot().canShowNextAgent)
  }

  @Test(.dependencies) func markFinishedNeedsAFinishedAgent() {
    var state = makeState(.awaitingInput)
    #expect(!state.computeWorktreeMenuSnapshot().hasFinishedAgents)

    let agent = AgentStatus(agent: .claude, surfaceID: surfaceID, state: ActivityState(.finished, since: nil))
    state.repositories.sidebarItems[id: Self.worktreeID]?.agentSnapshot.statuses = [agent]
    state.repositories.reconcileSidebarForTesting()
    #expect(state.computeWorktreeMenuSnapshot().hasFinishedAgents)
  }

  @Test(.dependencies) func menuTitlesFromSnapshot() {
    var repositories = makeState(nil).repositories
    #expect(repositories.questionMenuTitle == nil)

    repositories.alert = question(.confirmArchiveWorktree(Self.worktreeID, "/tmp/repo"))
    #expect(repositories.questionMenuTitle == "Archive “legend-panel”")

    repositories.sidebarItems[id: Self.worktreeID]?.customTitle = "Legend\npanel"
    #expect(repositories.questionMenuTitle == "Archive “Legend panel”")

    let target = RepositoriesFeature.ArchiveWorktreeTarget(worktreeID: Self.worktreeID, repositoryID: "/tmp/repo")
    repositories.alert = question(.confirmArchiveWorktrees([target, target, target]))
    #expect(repositories.questionMenuTitle == "Archive 3 Worktrees")
  }

  private func question(_ action: RepositoriesFeature.Alert) -> AlertState<RepositoriesFeature.Alert> {
    AlertState {
      TextState("Archive?")
    } actions: {
      ButtonState(action: action) { TextState("Archive") }
    }
  }

  @Test func theBuildNamesItsVersionAndCommit() {
    let full = BuildIdentity(info: [
      "CFBundleShortVersionString": "0.12.6", "CFBundleVersion": "164", "SupacodeCommit": "3f9c2ab",
    ])
    #expect(full.version == "Version 0.12.6 (164)")
    #expect(full.commit == "3f9c2ab")
    #expect(BuildIdentity(info: ["SupacodeCommit": ""]).commit == nil)
    #expect(BuildIdentity(info: [:]).version == nil)
  }
}
