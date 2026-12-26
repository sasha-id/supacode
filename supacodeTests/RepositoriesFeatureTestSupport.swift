import Clocks
import ComposableArchitecture
import CustomDump
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import OrderedCollections
import Sharing
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

/// Fixtures shared by the `RepositoriesFeature` suites.
@MainActor
protocol RepositoriesFeatureTestSupport {}

extension RepositoriesFeatureTestSupport {
  func makeWorktree(
    id: String,
    name: String,
    repoRoot: String = "/tmp/repo",
    createdAt: Date? = nil
  ) -> Worktree {
    Worktree(
      id: WorktreeID(id),
      name: name,
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: id),
      repositoryRootURL: URL(fileURLWithPath: repoRoot),
      createdAt: createdAt
    )
  }

  func makePullRequest(
    state: PullRequestState,
    headRefName: String? = nil,
    number: Int = 1,
    mergedAt: Date? = nil,
    baseRefName: String = "main",
    isDraft: Bool = false,
    reviewDecision: String? = nil,
    checks: [String]? = nil,
    headCommitID: String? = "a1"
  ) -> ForgePullRequest {
    ForgePullRequest(
      number: number,
      title: "PR",
      state: state,
      additions: 0,
      deletions: 0,
      isDraft: isDraft,
      reviewDecision: reviewDecision,
      mergeable: nil,
      mergeStateStatus: nil,
      updatedAt: nil,
      mergedAt: mergedAt,
      url: "https://github.com/upstream/project/pull/\(number)",
      headRefName: headRefName,
      baseRefName: baseRefName,
      commitsCount: 1,
      authorLogin: "khoi",
      statusCheckRollup: checks.map { conclusions in
        ForgePullRequestStatusCheckRollup(
          checks: conclusions.map {
            $0 == "RUNNING"
              ? ForgePullRequestStatusCheck(status: "IN_PROGRESS")
              : ForgePullRequestStatusCheck(status: "COMPLETED", conclusion: $0)
          })
      },
      mergeQueueEntry: nil,
      headCommitID: headCommitID
    )
  }

  func makeRepository(
    id: String,
    name: String = "repo",
    worktrees: [Worktree]
  ) -> Repository {
    Repository(
      id: RepositoryID(id),
      rootURL: URL(fileURLWithPath: id),
      name: name,
      worktrees: IdentifiedArray(uniqueElements: worktrees)
    )
  }

  func expectedScriptFailureAlert(
    kind: BlockingScriptKind,
    exitMessage: String,
    worktreeID: Worktree.ID,
    tabId: TabID? = nil,
    repoName: String,
    worktreeName: String
  ) -> AlertState<RepositoriesFeature.Alert> {
    AlertState {
      TextState("\(kind.tabTitle) failed")
    } actions: {
      if let tabId {
        ButtonState(action: .viewTerminalTab(worktreeID, tabId: tabId)) {
          TextState("View Terminal")
        }
      }
      ButtonState(role: .cancel) {
        TextState("Dismiss")
      }
    } message: {
      TextState("\(repoName) — \(worktreeName)\n\n\(exitMessage)")
    }
  }

  func makeState(repositories: [Repository]) -> RepositoriesFeature.State {
    var state = RepositoriesFeature.State()
    state.repositories = IdentifiedArray(uniqueElements: repositories)
    state.repositoryRoots = repositories.map(\.rootURL)
    // Production records the forge before any summaries land; mirror that so
    // direct repositoryPullRequestsLoaded fixtures pass the stale-sweep gate.
    for repository in repositories {
      state.resolvedForgeByRepositoryID[repository.id] = .github
    }
    // Production seeds every cache on the roster load; without this the state
    // under test starts stale (an empty open-action map, a placeholder structure)
    // for a non-empty roster.
    state.applyCacheRecomputes(.all)
    return state
  }

  func makeSidebarItem(
    id: String,
    name: String,
    repositoryID: Repository.ID = "/tmp/repo",
    kind: SidebarItemFeature.State.Kind = .gitWorktree,
    detail: String = "detail",
    isPinned: Bool = false,
    isMainWorktree: Bool = false
  ) -> SidebarItemFeature.State {
    SidebarItemFeature.State(
      id: WorktreeID(id),
      repositoryID: repositoryID,
      kind: kind,
      name: name,
      branchName: name,
      subtitle: detail.isEmpty ? nil : detail,
      workingDirectory: URL(fileURLWithPath: id),
      repositoryAccent: nil,
      isMainWorktree: isMainWorktree,
      isPinned: isPinned,
      hasMergedBadge: false
    )
  }
}
