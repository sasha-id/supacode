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

@MainActor
@Suite(.dependency(\.date, .constant(Date(timeIntervalSince1970: 0))))
struct RepositoriesFeaturePullRequestTests: RepositoriesFeatureTestSupport {
  @Test func repositoryPullRequestsLoadedAutoArchivesWhenEnabled() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot,
      createdAt: Date(timeIntervalSince1970: 900_000)
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.mergedWorktreeAction = .archive
    let fixedDate = Date(timeIntervalSince1970: 1_000_000)
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.dependencies.date = .constant(fixedDate)
    // Exhaustive receive closures on the archive chain are too
    // noisy to assert line-by-line. Relax exhaustivity and pin
    // the meaningful end state via `#expect`.
    store.exhaustivity = .off
    let mergedPullRequest = makePullRequest(
      state: .merged,
      headRefName: featureWorktree.name,
      mergedAt: Date(timeIntervalSince1970: 950_000)
    )

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [featureWorktree.id: mergedPullRequest]
      )
    )
    await store.receive(\.archiveWorktreeApply)
    await store.receive(\.archiveWorktreeCommit)
    #expect(
      store.state.sidebar.sections[repository.id]?
        .buckets[.archived]?.items[featureWorktree.id]?.archivedAt == fixedDate
    )
    #expect(
      store.state.sidebarItems[id: featureWorktree.id]?.pullRequest == mergedPullRequest
    )
  }

  @Test(.dependencies, arguments: [MergedWorktreeAction.archive, .delete], [true, false])
  func aMergedWorktreeWithWorkInItStays(action: MergedWorktreeAction, isAgent: Bool) async {
    let repoRoot = "/tmp/merged-while-working"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let feature = makeWorktree(
      id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot,
      createdAt: Date(timeIntervalSince1970: 900_000))
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, feature])
    var state = makeState(repositories: [repository])
    state.mergedWorktreeAction = action
    state.reconcileSidebarForTesting()
    let surface = UUID()
    state.sidebarItems[id: feature.id]?.pullRequest = makePullRequest(state: .open, headRefName: "feature")
    state.sidebarItems[id: feature.id]?.surfaceIDs = [surface]
    if isAgent {
      state.sidebarItems[id: feature.id]?.agentSnapshot.statuses = [
        AgentStatus(agent: .claude, surfaceID: surface, state: ActivityState(.working))
      ]
    } else {
      state.sidebarItems[id: feature.id]?.isProgressBusy = true
    }
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      // The question about deleting limits how long Git may take.
      $0.continuousClock = TestClock()
      $0.gitClient.deletionDetails = { worktree, _ in DeletionDetails(checkedOutBranch: worktree.name) }
    }
    store.exhaustivity = .off
    let merged = makePullRequest(
      state: .merged, headRefName: "feature", mergedAt: Date(timeIntervalSince1970: 950_000))
    let loaded = RepositoriesFeature.Action.repositoryPullRequestsLoaded(
      repositoryID: repository.id, pullRequestsByWorktreeID: [feature.id: merged])

    await store.send(loaded)
    await store.receive(\.showMessage)
    #expect(store.state.messages.map(\.title) == ["feature was merged"])
    let kept = action == .delete ? "Not deleted" : "Not archived"
    #expect(
      store.state.messages.first?.detail == "\(kept): \(isAgent ? "Claude Code is working" : "A program is running")")
    // Said once: the pull request was merged already the next time it is loaded.
    await store.send(loaded)
    await store.finish()
    await store.skipReceivedActions(strict: false)
    #expect(store.state.messages.count == 1)
    #expect(!store.state.isWorktreeArchived(feature.id))
    #expect(store.state.sidebarItems[id: feature.id]?.lifecycle == .idle)

    guard let message = store.state.messages.first else { return }
    await store.send(.messageActionTapped(message.id))
    if action == .delete {
      await store.receive(\.requestDeleteSidebarItems)
      #expect(store.state.deletionQuestion?.title == "Delete feature?")
    } else {
      await store.receive(\.requestArchiveWorktree)
      #expect(store.state.archiveQuestion?.title == "Archive feature?")
    }
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func archiveOfAMergedBranchLeavesAnotherBranchAlone() async {
    var (state, featureID) = makePullRequestConfirmationState()
    let message = SidebarMessage.failure(
      "feature was merged", detail: "Not archived, Claude Code is working",
      action: .archive(.init(worktreeID: featureID, repositoryID: "/tmp/repo"), mergedBranch: "feature"))
    state.messages = [message]
    let store = TestStore(initialState: state) { RepositoriesFeature() }
    store.exhaustivity = .off

    await store.send(.worktreeBranchNameLoaded(worktreeID: featureID, name: "next"))
    await store.send(.messageActionTapped(message.id))
    await store.finish()
    await store.skipReceivedActions(strict: false)
    #expect(!store.state.isWorktreeArchived(featureID))
    #expect(store.state.messages[id: message.id]?.action == nil)
    #expect(
      store.state.messages[id: message.id]?.detail
        == "Another branch is checked out in this worktree now. Nothing was archived.\n"
        + "Not archived, Claude Code is working")
  }

  /// A change of the settings during the look drops the snapshot.
  @Test(.dependencies, arguments: [MergedWorktreeAction.archive, .delete], [true, false])
  func aLateMergeOfThePreviousBranchDoesNothing(action: MergedWorktreeAction, hasSnapshot: Bool) async {
    let repoRoot = "/tmp/merged-late"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let feature = makeWorktree(
      id: "\(repoRoot)/feature", name: "next", repoRoot: repoRoot,
      createdAt: Date(timeIntervalSince1970: 900_000))
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, feature])
    var state = makeState(repositories: [repository])
    state.mergedWorktreeAction = action
    if hasSnapshot {
      state.inFlightPullRequestBranchSnapshotsByRepositoryID = [repository.id: [feature.id: "feature"]]
    }
    state.reconcileSidebarForTesting()
    let checks = LockIsolated(0)
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.deletionVerdict = { _ in
        checks.withValue { $0 += 1 }
        return .otherBranch
      }
    }
    store.exhaustivity = .off

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [
          feature.id: makePullRequest(
            state: .merged, headRefName: "feature", mergedAt: Date(timeIntervalSince1970: 950_000))
        ]))
    await store.finish()
    await store.skipReceivedActions(strict: false)
    #expect(!store.state.isWorktreeArchived(feature.id))
    #expect(checks.value == 0)
    #expect(store.state.messages.isEmpty)
    #expect(store.state.sidebarItems[id: feature.id]?.pullRequest == nil)
  }

  @Test(.dependencies) func aMergeIsNotNewAfterAnotherBranchAndBack() async {
    let repoRoot = "/tmp/merged-and-back"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let feature = makeWorktree(
      id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot,
      createdAt: Date(timeIntervalSince1970: 900_000))
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, feature])
    let merged = makePullRequest(
      state: .merged, headRefName: "feature", mergedAt: Date(timeIntervalSince1970: 950_000))
    var state = makeState(repositories: [repository])
    state.githubIntegrationAvailability = .disabled
    state.mergedWorktreeAction = .archive
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: feature.id]?.pullRequest = merged
    let store = TestStore(initialState: state) { RepositoriesFeature() }
    store.exhaustivity = .off

    await store.send(.worktreeBranchNameLoaded(worktreeID: feature.id, name: "next"))
    #expect(store.state.sidebarItems[id: feature.id]?.pullRequest == nil)
    await store.send(.worktreeBranchNameLoaded(worktreeID: feature.id, name: "feature"))
    #expect(store.state.sidebarItems[id: feature.id]?.pullRequest == merged)
    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id, pullRequestsByWorktreeID: [feature.id: merged]))
    await store.finish()
    await store.skipReceivedActions(strict: false)
    #expect(!store.state.isWorktreeArchived(feature.id))
    #expect(store.state.messages.isEmpty)
  }

  @Test(.dependencies) func anotherBranchTakesThePullRequestOffTheRow() async {
    let (state, featureID) = makePullRequestConfirmationState()
    let requests = LockIsolated<[String]>([])
    let store = makePullRequestConfirmationStore(state, requests: requests)
    store.exhaustivity = .off

    await store.send(.worktreeBranchNameLoaded(worktreeID: featureID, name: "feature"))
    #expect(store.state.sidebarItems[id: featureID]?.pullRequest?.number == 1212)
    #expect(store.state.selectedWorktreeSlice?.pullRequest?.number == 1212)

    await store.send(.worktreeBranchNameLoaded(worktreeID: featureID, name: "next"))
    #expect(store.state.sidebarItems[id: featureID]?.pullRequest == nil)
    #expect(store.state.selectedWorktreeSlice?.pullRequest == nil)
    #expect(store.state.sidebarItems[id: "/tmp/repo/other"]?.pullRequest?.number == 34)
    await store.send(.pullRequestAction(featureID, .markReadyForReview))
    await store.finish()
    await store.skipReceivedActions(strict: false)
    #expect(requests.value.isEmpty)
    #expect(store.state.messages.last?.title == "Pull request not available")
  }

  @Test func repositoryPullRequestsLoadedSkipsAutoArchiveForMainWorktree() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var state = makeState(repositories: [repository])
    state.mergedWorktreeAction = .archive
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    let mergedPullRequest = makePullRequest(state: .merged, headRefName: mainWorktree.name)

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [mainWorktree.id: mergedPullRequest]
      )
    )
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: mainWorktree.id]?.pullRequest = mergedPullRequest
    }
    await store.finish()
  }

  @Test func repositoryPullRequestsLoadedAutoDeletesWhenEnabled() async {
    let repoRoot = "/tmp/auto-delete-repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot,
      createdAt: Date(timeIntervalSince1970: 900_000)
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.mergedWorktreeAction = .delete
    state.inFlightPullRequestBranchSnapshotsByRepositoryID = [repository.id: [featureWorktree.id: "feature"]]
    let orders = LockIsolated<[DeletionOrder]>([])
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.deletionVerdict = { order in
        orders.withValue { $0.append(order) }
        return orders.value.count == 1
          ? .proceed(order.worktree, deletesBranch: true, keptBranch: nil) : .otherBranch
      }
    }
    // Exhaustivity is off because `deleteSidebarItemConfirmed` triggers
    // async git operations that require extensive dependency mocking.
    store.exhaustivity = .off
    let mergedPullRequest = makePullRequest(
      state: .merged,
      headRefName: featureWorktree.name,
      mergedAt: Date(timeIntervalSince1970: 950_000)
    )

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [featureWorktree.id: mergedPullRequest]
      )
    )
    await store.receive(\.deleteSidebarItemConfirmed)
    await store.finish()
    // The branch the pull request was asked for, looked at before the delete starts and right before it deletes.
    #expect(orders.value.map(\.mergedBranch) == ["feature", "feature"])
  }

  @Test(.dependencies) func aMergedWorktreeWithUnsavedWorkStays() async {
    let repoRoot = "/tmp/merged-with-changes"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let feature = makeWorktree(
      id: "\(repoRoot)/feature", name: "feature/x", repoRoot: repoRoot,
      createdAt: Date(timeIntervalSince1970: 900_000))
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, feature])
    @Shared(.repositorySettings(repository.rootURL)) var repositorySettings
    $repositorySettings.withLock { $0.deleteScript = "echo cleaning" }
    var state = makeState(repositories: [repository])
    state.mergedWorktreeAction = .delete
    state.reconcileSidebarForTesting()
    let orders = LockIsolated<[DeletionOrder]>([])
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.gitClient.deletionVerdict = { order in
        orders.withValue { $0.append(order) }
        return .unsavedWork(DeletionDetails(changedFiles: .init(["a", "b", "c"])))
      }
    }
    store.exhaustivity = .off
    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [
          feature.id: makePullRequest(
            state: .merged, headRefName: "feature/x", mergedAt: Date(timeIntervalSince1970: 950_000),
            headCommitID: "c0ffee")
        ]))
    await store.receive(\.automaticDeletionKept)
    await store.finish()
    await store.skipReceivedActions(strict: false)
    #expect(orders.value.map(\.mergedCommit) == ["c0ffee"])
    #expect(orders.value.map(\.isAutomatic) == [true])
    // The delete script did not start.
    #expect(store.state.deletionOrders.isEmpty)
    #expect(store.state.sidebarItems[id: feature.id]?.lifecycle == .idle)
    #expect(store.state.messages.map(\.title) == ["feature/x was merged"])
    #expect(store.state.messages.first?.detail == "Not deleted, 3 uncommitted changes")

    guard let message = store.state.messages.first else { return }
    await store.send(.messageActionTapped(message.id))
    await store.receive(\.requestDeleteSidebarItems)
    #expect(store.state.deletionQuestion?.title == "Delete feature/x?")
    await store.skipInFlightEffects(strict: false)
  }

  /// Squash merged, so no branch has its commits, and archived rows have no pull request data.
  @Test(.dependencies) func anExpiredWorktreeAsksWhetherItsCommitsAreMerged() async {
    let isOnline = LockIsolated(false)
    let merged = makePullRequest(state: .merged, headRefName: "feature", headCommitID: "c0ffee")
    let (store, feature) = makeExpiredStore(
      project: GithubRemoteInfo(host: "github.com", owner: "a", repo: "b")
    ) {
      if !isOnline.value { throw GithubCLIError.commandFailed("no network") }
      return ["feature": merged]
    }
    // Nothing is known, so nothing is decided.
    await store.send(.autoDeleteExpiredArchivedWorktrees)
    await store.finish()
    await store.skipReceivedActions(strict: false)
    #expect(store.state.messages.isEmpty)
    #expect(
      store.state.sidebar.archivedWorktrees.map(\.archivedAt) == [Date(timeIntervalSince1970: 0)])
    #expect(store.state.isWorktreeArchived(feature))

    isOnline.setValue(true)
    await store.send(.autoDeleteExpiredArchivedWorktrees)
    await store.receive(\.worktreeDeleted)
    #expect(store.state.messages.isEmpty)
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func anExpiredWorktreeWithoutACodeHostDoesNotWait() async {
    let (store, feature) = makeExpiredStore(project: nil) { [:] }
    await store.send(.autoDeleteExpiredArchivedWorktrees)
    await store.receive(\.automaticDeletionKept)
    await store.finish()
    #expect(store.state.isWorktreeArchived(feature))
    #expect(store.state.messages.first?.detail == "Not deleted, 1 commit only here")
  }

  /// One archived worktree, "feature", with a commit only the merged commit "c0ffee" accounts for.
  private func makeExpiredStore(
    project: GithubRemoteInfo?, pullRequests: @escaping @Sendable () throws -> [String: ForgePullRequest]
  ) -> (TestStoreOf<RepositoriesFeature>, Worktree.ID) {
    let repoRoot = "/tmp/expired-merged"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let feature = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, feature])
    var state = makeState(repositories: [repository])
    state.autoDeleteArchivedWorktreesAfterDays = .sevenDays
    state.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: feature.id, in: repository.id, bucket: .archived,
        item: .init(archivedAt: Date(timeIntervalSince1970: 0)))
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.date = .constant(Date(timeIntervalSince1970: 1_000_000))
      $0.uuid = .incrementing
      $0.githubCLI.resolveRemoteInfo = { _ in project }
      $0.githubCLI.batchPullRequests = { _, _, _, _ in try pullRequests() }
      $0.gitClient.remoteInfo = { _ in nil }
      $0.gitClient.removeWorktree = { worktree, _ in worktree.workingDirectory }
      $0.gitClient.deletionVerdict = { order in
        order.mergedCommit == "c0ffee"
          ? .proceed(order.worktree, deletesBranch: true, keptBranch: nil)
          : .unsavedWork(DeletionDetails(unpushedCommits: .init(["d"])))
      }
    }
    store.exhaustivity = .off
    return (store, feature.id)
  }

  @Test(.dependencies) func mergedDeleteNeverStartsTheScriptOnAnotherBranch() async {
    let repoRoot = "/tmp/switched-branch-repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot,
      createdAt: Date(timeIntervalSince1970: 900_000))
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    @Shared(.repositorySettings(repository.rootURL)) var repositorySettings
    $repositorySettings.withLock { $0.deleteScript = "echo cleaning" }
    var state = makeState(repositories: [repository])
    state.mergedWorktreeAction = .delete
    state.inFlightPullRequestBranchSnapshotsByRepositoryID = [repository.id: [featureWorktree.id: "feature"]]
    state.reconcileSidebarForTesting()
    let checks = LockIsolated(0)
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.deletionVerdict = { _ in
        checks.withValue { $0 += 1 }
        return .otherBranch
      }
    }
    store.exhaustivity = .off
    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [
          featureWorktree.id: makePullRequest(
            state: .merged, headRefName: "feature", mergedAt: Date(timeIntervalSince1970: 950_000))
        ]))
    await store.finish()
    await store.skipReceivedActions(strict: false)
    #expect(checks.value == 1)
    #expect(store.state.deletionOrders.isEmpty)
    #expect(store.state.sidebarItems[id: featureWorktree.id]?.lifecycle == .idle)
  }

  @Test(.dependencies) func repositoryPullRequestsLoadedRepositoryOverrideWinsOverGlobal() async {
    let repoRoot = "/tmp/override-repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot,
      createdAt: Date(timeIntervalSince1970: 900_000)
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.mergedWorktreeAction = .archive
    state.reconcileSidebarForTesting()
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      var repoSettings = RepositorySettings.default
      repoSettings.mergedWorktreeAction = .delete
      $0.repositories[repository.rootURL.path(percentEncoded: false)] = repoSettings
    }
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.dependencies.uuid = .incrementing
    store.exhaustivity = .off
    let mergedPullRequest = makePullRequest(
      state: .merged,
      headRefName: featureWorktree.name,
      mergedAt: Date(timeIntervalSince1970: 950_000)
    )

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [featureWorktree.id: mergedPullRequest]
      )
    )
    // Repository override `.delete` beats the global `.archive`.
    await store.receive(\.deleteSidebarItemConfirmed)
  }

  @Test(.dependencies) func repositoryPullRequestsLoadedRepositoryIgnoreOverrideSuppressesGlobalAction() async {
    let repoRoot = "/tmp/ignore-override-repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot,
      createdAt: Date(timeIntervalSince1970: 900_000)
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.mergedWorktreeAction = .archive
    state.reconcileSidebarForTesting()
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      var repoSettings = RepositorySettings.default
      repoSettings.mergedWorktreeAction = .ignore
      $0.repositories[repository.rootURL.path(percentEncoded: false)] = repoSettings
    }
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    let mergedPullRequest = makePullRequest(
      state: .merged,
      headRefName: featureWorktree.name,
      mergedAt: Date(timeIntervalSince1970: 950_000)
    )

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [featureWorktree.id: mergedPullRequest]
      )
    )
    // Repository override `.ignore` suppresses the global `.archive`.
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.pullRequest = mergedPullRequest
    }
    await store.finish()
  }

  // #794: a stale merge on a reused branch name must not auto-close a freshly recreated worktree.
  @Test func repositoryPullRequestsLoadedSkipsAutoActionForStaleMerge() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot,
      createdAt: Date(timeIntervalSince1970: 1_000_000)
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.mergedWorktreeAction = .archive
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    let mergedPullRequest = makePullRequest(
      state: .merged,
      headRefName: featureWorktree.name,
      mergedAt: Date(timeIntervalSince1970: 900_000)
    )

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [featureWorktree.id: mergedPullRequest]
      )
    )
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.pullRequest = mergedPullRequest
    }
    await store.finish()
  }

  @Test func repositoryPullRequestsLoadedSkipsAutoActionWhenMergedAtMissing() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot,
      createdAt: Date(timeIntervalSince1970: 900_000)
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.mergedWorktreeAction = .archive
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    let mergedPullRequest = makePullRequest(state: .merged, headRefName: featureWorktree.name)

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [featureWorktree.id: mergedPullRequest]
      )
    )
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.pullRequest = mergedPullRequest
    }
    await store.finish()
  }

  @Test func repositoryPullRequestsLoadedSkipsAutoActionWhenCreatedAtMissing() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.mergedWorktreeAction = .archive
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    let mergedPullRequest = makePullRequest(
      state: .merged,
      headRefName: featureWorktree.name,
      mergedAt: Date(timeIntervalSince1970: 950_000)
    )

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [featureWorktree.id: mergedPullRequest]
      )
    )
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.pullRequest = mergedPullRequest
    }
    await store.finish()
  }

  @Test func repositoryPullRequestsLoadedDoesNothingWhenMergedWorktreeActionIgnore() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.mergedWorktreeAction = .ignore
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    let mergedPullRequest = makePullRequest(state: .merged, headRefName: featureWorktree.name)

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [featureWorktree.id: mergedPullRequest]
      )
    )
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.pullRequest = mergedPullRequest
    }
    await store.finish()
  }

  @Test func repositoryPullRequestsLoadedSkipsAutoActionForArchivedWorktree() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.mergedWorktreeAction = .delete
    state.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: featureWorktree.id,
        in: repository.id,
        bucket: .archived,
        item: .init(archivedAt: Date(timeIntervalSince1970: 1_000_000))
      )
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    let mergedPullRequest = makePullRequest(state: .merged, headRefName: featureWorktree.name)

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [featureWorktree.id: mergedPullRequest]
      )
    )
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.pullRequest = mergedPullRequest
    }
    await store.finish()
  }

  @Test func repositoryPullRequestsLoadedSkipsAutoActionForDeletingWorktree() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.mergedWorktreeAction = .archive
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: featureWorktree.id]?.lifecycle = .deleting
    state.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    let mergedPullRequest = makePullRequest(state: .merged, headRefName: featureWorktree.name)

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [featureWorktree.id: mergedPullRequest]
      )
    )
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.pullRequest = mergedPullRequest
    }
    await store.finish()
  }

  @Test func repositoryPullRequestsLoadedSkipsAutoActionForDeleteScriptWorktree() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.mergedWorktreeAction = .delete
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: featureWorktree.id]?.lifecycle = .deletingScript
    state.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    let mergedPullRequest = makePullRequest(state: .merged, headRefName: featureWorktree.name)

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [featureWorktree.id: mergedPullRequest]
      )
    )
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.pullRequest = mergedPullRequest
    }
    await store.finish()
  }

  @Test func repositoryPullRequestsLoadedSkipsAutoActionWhenAlreadyMerged() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let mergedPullRequest = makePullRequest(state: .merged, headRefName: featureWorktree.name)
    var state = makeState(repositories: [repository])
    state.mergedWorktreeAction = .delete
    state.reconcileSidebarForTesting()
    state.setWorktreeInfoForTesting(
      id: featureWorktree.id, addedLines: nil, removedLines: nil, pullRequest: mergedPullRequest)
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    // Re-receive a MERGED PR that differs in a field (updatedAt) so it passes
    // the `previousPullRequest != pullRequest` check, but should still be
    // skipped by the `!previousMerged` guard.
    let refreshedPullRequest = ForgePullRequest(
      number: mergedPullRequest.number,
      title: "PR",
      state: .merged,
      additions: 0,
      deletions: 0,
      isDraft: false,
      reviewDecision: nil,
      mergeable: nil,
      mergeStateStatus: nil,
      updatedAt: Date(),
      mergedAt: nil,
      url: mergedPullRequest.url,
      headRefName: featureWorktree.name,
      baseRefName: "main",
      commitsCount: 1,
      authorLogin: "khoi",
      statusCheckRollup: nil,
      mergeQueueEntry: nil
    )

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [featureWorktree.id: refreshedPullRequest]
      )
    )
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.pullRequest = refreshedPullRequest
    }
    await store.finish()
  }

  @Test func mergeAndCloseAskFirstNamingThePullRequest() async {
    let (state, featureID) = makePullRequestConfirmationState()
    let requests = LockIsolated<[String]>([])
    let store = makePullRequestConfirmationStore(state, requests: requests)
    let pullRequest = makePullRequest(state: .open, headRefName: "feature", number: 1212)

    for (action, kind) in [
      (RepositoriesFeature.PullRequestAction.merge, PullRequestQuestionFeature.State.Kind.merge), (.close, .close),
    ] {
      await store.send(.pullRequestAction(featureID, action)) {
        $0.pullRequestQuestion = PullRequestQuestionFeature.State(
          kind: kind, worktreeID: featureID, repositoryID: "/tmp/repo", branch: "feature", pullRequest: pullRequest,
          method: .merge)
      }
      await store.receive(\.worktreeInfoEvent)
    }
    await store.finish()
    #expect(requests.value.isEmpty)
  }

  @Test(arguments: [RepositoriesFeature.PullRequestAction.merge, .close])
  func cancellingPullRequestConfirmationDoesNothing(action: RepositoriesFeature.PullRequestAction) async {
    let (state, featureID) = makePullRequestConfirmationState()
    let requests = LockIsolated<[String]>([])
    let store = makePullRequestConfirmationStore(state, requests: requests)
    store.exhaustivity = .off

    await store.send(.pullRequestAction(featureID, action))
    #expect(store.state.pullRequestQuestion != nil)
    await store.send(.pullRequestQuestion(.presented(.cancelTapped)))
    await store.receive(\.pullRequestQuestion.dismiss)
    await store.finish()
    #expect(store.state.pullRequestQuestion == nil)
    #expect(requests.value.isEmpty)
  }

  @Test(arguments: [RepositoriesFeature.PullRequestAction.merge, .close])
  func pullRequestConfirmationKeepsItsTargetAfterSwitchingWorktree(
    action: RepositoriesFeature.PullRequestAction
  ) async {
    let (state, featureID) = makePullRequestConfirmationState()
    let otherID: Worktree.ID = "/tmp/repo/other"
    let requests = LockIsolated<[String]>([])
    let store = makePullRequestConfirmationStore(state, requests: requests)
    store.exhaustivity = .off

    await store.send(.pullRequestAction(featureID, action))
    await store.send(.selectWorktree(otherID))
    #expect(store.state.selectedWorktreeID == otherID)
    await store.send(.pullRequestQuestion(.presented(.confirmTapped)))
    await store.receive(\.worktreeInfoEvent)
    await store.finish()
    #expect(requests.value == [action == .merge ? "merge 1212 a1" : "close 1212"])
  }

  @Test func pullRequestConfirmationRefusesAPullRequestThatChanged() async {
    let (state, featureID) = makePullRequestConfirmationState()
    let requests = LockIsolated<[String]>([])
    let replacements = [
      makePullRequest(state: .open, headRefName: "feature", number: 1313),
      makePullRequest(state: .merged, headRefName: "feature", number: 1212),
      makePullRequest(state: .open, headRefName: "feature", number: 1212, baseRefName: "release"),
    ]
    for replacement in replacements {
      let store = makePullRequestConfirmationStore(state, requests: requests)
      store.exhaustivity = .off
      await store.send(.pullRequestAction(featureID, .merge))
      await store.send(
        .sidebarItems(
          .element(id: featureID, action: .pullRequestChanged(replacement, branchAtQueryTime: "feature"))))
      #expect(store.state.sidebarItems[id: featureID]?.pullRequest == replacement)
      await store.send(.pullRequestQuestion(.presented(.confirmTapped)))
      await store.receive(\.showMessage)
      #expect(store.state.messages == [.failure("#1212 has changed. Nothing was done.")])
      await store.finish()
    }
    #expect(requests.value.isEmpty)
  }

  /// Asks with `asked` in the row, puts `current` there, then confirms. Returns what reached the forge.
  private func confirm(
    _ action: RepositoriesFeature.PullRequestAction, asked: ForgePullRequest, current: ForgePullRequest
  ) async -> [String] {
    var (state, featureID) = makePullRequestConfirmationState()
    state.setWorktreeInfoForTesting(id: featureID, addedLines: nil, removedLines: nil, pullRequest: asked)
    let requests = LockIsolated<[String]>([])
    let store = makePullRequestConfirmationStore(state, requests: requests)
    store.exhaustivity = .off
    await store.send(.pullRequestAction(featureID, action))
    await store.send(
      .sidebarItems(.element(id: featureID, action: .pullRequestChanged(current, branchAtQueryTime: "feature"))))
    #expect(store.state.sidebarItems[id: featureID]?.pullRequest == current)
    await store.send(.pullRequestQuestion(.presented(.confirmTapped)))
    await store.finish()
    await store.skipReceivedActions(strict: false)
    if requests.value.isEmpty {
      #expect(store.state.messages.first?.kind == .failure)
    }
    return requests.value
  }

  private func openPullRequest(
    isDraft: Bool = false, review: String? = nil, checks: [String] = ["SUCCESS"], head: String? = "a1"
  ) -> ForgePullRequest {
    makePullRequest(
      state: .open, headRefName: "feature", number: 1212, isDraft: isDraft, reviewDecision: review, checks: checks,
      headCommitID: head)
  }

  @Test func mergeRefusesWhatGotWorse() async {
    let worse = [
      openPullRequest(head: "b2"), openPullRequest(isDraft: true), openPullRequest(review: "CHANGES_REQUESTED"),
      openPullRequest(checks: ["SUCCESS", "RUNNING"]), openPullRequest(checks: ["FAILURE"]),
    ]
    for current in worse {
      #expect(await confirm(.merge, asked: openPullRequest(), current: current).isEmpty)
    }
    let running = openPullRequest(checks: ["SUCCESS", "RUNNING"])
    #expect(await confirm(.merge, asked: running, current: openPullRequest(checks: ["SUCCESS", "FAILURE"])).isEmpty)
  }

  @Test func mergeGoesOnWhenMoreChecksPassed() async {
    let running = openPullRequest(checks: ["SUCCESS", "RUNNING"])
    let passed = openPullRequest(checks: ["SUCCESS", "SUCCESS"])
    #expect(await confirm(.merge, asked: running, current: passed) == ["merge 1212 a1"])
    #expect(await confirm(.merge, asked: running, current: running) == ["merge 1212 a1"])
    #expect(await confirm(.merge, asked: openPullRequest(), current: passed) == ["merge 1212 a1"])
  }

  @Test(.dependencies) func openingTheQuestionRefreshesItsWorktreeAndKeepsTheQuestion() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.automaticRepositoryRefreshEnabled = false }
    var (state, featureID) = makePullRequestConfirmationState()
    state.githubIntegrationAvailability = .available
    let rebased = makePullRequest(state: .open, headRefName: "feature", number: 1212, baseRefName: "release")
    let requests = LockIsolated<[String]>([])
    let branches = LockIsolated<[[String]]>([])
    let store = makePullRequestConfirmationStore(state, requests: requests)
    store.dependencies.githubCLI.resolveRemoteInfo = { _ in
      GithubRemoteInfo(host: "github.com", owner: "upstream", repo: "project")
    }
    store.dependencies.githubCLI.batchPullRequests = { _, _, _, asked in
      branches.withValue { $0.append(asked) }
      return ["feature": rebased]
    }
    store.exhaustivity = .off

    await store.send(.pullRequestAction(featureID, .merge))
    let question = store.state.pullRequestQuestion
    #expect(question != nil)
    await store.receive(\.repositoryPullRequestRefreshCompleted)
    #expect(store.state.pullRequestQuestion == question)
    #expect(store.state.sidebarItems[id: featureID]?.pullRequest == rebased)
    #expect(store.state.messages.isEmpty)
    await store.send(.pullRequestQuestion(.presented(.confirmTapped)))
    await store.finish()
    await store.skipReceivedActions(strict: false)
    #expect(store.state.messages.last?.title == "#1212 has changed. Nothing was done.")
    #expect(branches.value == [["feature"]])
    #expect(requests.value.isEmpty)
  }

  @Test func mergeWithoutAKnownCommitIsRefused() async {
    let unknown = openPullRequest(head: nil)
    #expect(await confirm(.merge, asked: unknown, current: unknown).isEmpty)
    #expect(await confirm(.close, asked: unknown, current: unknown) == ["close 1212"])
  }

  @Test func closeDoesNotCareAboutNewCommits() async {
    #expect(await confirm(.close, asked: openPullRequest(), current: openPullRequest(head: "b2")) == ["close 1212"])
  }

  @Test(arguments: [RepositoriesFeature.PullRequestAction.merge, .close])
  func confirmingRefusesARowOfAnotherBranchOrRepository(action: RepositoriesFeature.PullRequestAction) async {
    let (state, featureID) = makePullRequestConfirmationState()
    let requests = LockIsolated<[String]>([])
    for changesOwner in [false, true] {
      let store = makePullRequestConfirmationStore(state, requests: requests)
      store.exhaustivity = .off
      await store.send(.pullRequestAction(featureID, action))
      if changesOwner {
        let moved = makeWorktree(id: "/tmp/repo/feature", name: "feature", repoRoot: "/tmp/elsewhere")
        await store.send(
          .repositoriesLoaded(
            [makeRepository(id: "/tmp/elsewhere", worktrees: [moved])], failures: [],
            roots: [URL(fileURLWithPath: "/tmp/elsewhere")], animated: false))
      } else {
        await store.send(.worktreeBranchNameLoaded(worktreeID: featureID, name: "renamed"))
      }
      await store.send(.pullRequestQuestion(.presented(.confirmTapped)))
      await store.finish()
      await store.skipReceivedActions(strict: false)
      #expect(store.state.messages.last?.title == "#1212 has changed. Nothing was done.")
    }
    #expect(requests.value.isEmpty)
  }

  @Test(.dependencies) func lookupsBelongToTheWorktreesThatWereAsked() async {
    @Shared(.pullRequestLookups) var lookups
    var (state, featureID) = makePullRequestConfirmationState()
    state.githubIntegrationAvailability = .available
    $lookups.withLock { $0["/tmp/gone"] = PullRequestLookup(outcome: .loaded) }
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.githubCLI.resolveRemoteInfo = { _ in GithubRemoteInfo(host: "github.com", owner: "a", repo: "b") }
      $0.githubCLI.batchPullRequests = { _, _, _, _ in [:] }
    }
    store.exhaustivity = .off

    await store.send(
      .worktreeInfoEvent(
        .repositoryPullRequestRefresh(
          repositoryRootURL: URL(fileURLWithPath: "/tmp/repo"), worktreeIDs: [featureID], trigger: .manual)))
    await store.receive(\.repositoryPullRequestRefreshCompleted)
    await store.finish()
    #expect(lookups.keys.map(\.self) == [featureID])
  }

  @Test(.dependencies) func mergeUsesTheMethodTheQuestionNamed() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.pullRequestMergeStrategy = .squash }
    let (state, featureID) = makePullRequestConfirmationState()
    let methods = LockIsolated<[PullRequestMergeStrategy]>([])
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.githubCLI.mergePullRequest = { _, _, _, method, _ in methods.withValue { $0.append(method) } }
    }
    store.exhaustivity = .off

    await store.send(.pullRequestAction(featureID, .merge))
    #expect(store.state.pullRequestQuestion?.methodTitle == "Squash and merge")
    $settingsFile.withLock { $0.global.pullRequestMergeStrategy = .rebase }
    await store.send(.pullRequestQuestion(.presented(.confirmTapped)))
    await store.receive(\.worktreeInfoEvent)
    await store.finish()
    #expect(methods.value == [.squash])
  }

  @Test(.dependencies) func failedRefreshKeepsOldData() async throws {
    @Shared(.pullRequestLookups) var lookups
    let repoRoot = "/tmp/repo"
    let feature = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [feature])
    let pullRequest = makePullRequest(state: .open, headRefName: "feature", number: 12)
    var state = makeState(repositories: [repository])
    state.githubIntegrationAvailability = .available
    state.reconcileSidebarForTesting()
    let isSignedOut = LockIsolated(false)
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.githubCLI.resolveRemoteInfo = { _ in GithubRemoteInfo(host: "github.com", owner: "a", repo: "b") }
      $0.githubCLI.batchPullRequests = { _, _, _, _ in
        guard !isSignedOut.value else { throw GithubCLIError.commandFailed("please run: gh auth login") }
        return ["feature": pullRequest]
      }
    }
    store.exhaustivity = .off
    let refresh = RepositoriesFeature.Action.worktreeInfoEvent(
      .repositoryPullRequestRefresh(repositoryRootURL: repository.rootURL, worktreeIDs: [feature.id], trigger: .manual))

    await store.send(refresh)
    await store.receive(\.repositoryPullRequestRefreshCompleted)
    await store.finish()
    let succeededAt = try #require(lookups[feature.id]?.succeededAt)
    #expect(lookups[feature.id]?.outcome == .loaded)

    isSignedOut.setValue(true)
    await store.send(refresh)
    await store.receive(\.repositoryPullRequestRefreshCompleted)
    await store.finish()
    #expect(store.state.sidebarItems[id: feature.id]?.pullRequest == pullRequest)
    #expect(lookups[feature.id] == PullRequestLookup(outcome: .signedOut, succeededAt: succeededAt))
  }

  @Test func markingPullRequestReadyAsksNothing() async {
    let (state, featureID) = makePullRequestConfirmationState()
    let requests = LockIsolated<[String]>([])
    let store = makePullRequestConfirmationStore(state, requests: requests)
    store.exhaustivity = .off

    await store.send(.pullRequestAction(featureID, .markReadyForReview))
    await store.receive(\.delayedPullRequestRefresh)
    await store.finish()
    #expect(store.state.pullRequestQuestion == nil)
    #expect(requests.value == ["ready 1212"])
  }

  @Test func markingPullRequestReadyTargetsItsOwnRepository() async throws {
    let (state, featureID) = makePullRequestConfirmationState()
    let project = try #require(state.sidebarItems[id: featureID]?.pullRequest).project
    let remotes = LockIsolated<[GithubRemoteInfo?]>([])
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.githubIntegration.isAvailable = { true }
      $0.githubCLI.resolveRemoteInfo = { _ in GithubRemoteInfo(host: "github.com", owner: "other", repo: "other") }
      $0.githubCLI.markPullRequestReady = { _, remote, _ in remotes.withValue { $0.append(remote) } }
    }
    store.exhaustivity = .off

    await store.send(.pullRequestAction(featureID, .markReadyForReview))
    await store.receive(\.delayedPullRequestRefresh)
    await store.finish()
    #expect(remotes.value == [GithubRemoteInfo(project)])
  }

  @Test func pullRequestActionMergeRefreshesImmediatelyWithoutSyntheticMergedState() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let openPullRequest = makePullRequest(state: .open, headRefName: featureWorktree.name, number: 12)
    var state = makeState(repositories: [repository])
    state.githubIntegrationAvailability = .disabled
    state.mergedWorktreeAction = .archive
    state.reconcileSidebarForTesting()
    state.setWorktreeInfoForTesting(
      id: featureWorktree.id, addedLines: nil, removedLines: nil, pullRequest: openPullRequest)
    let mergedNumbers = LockIsolated<[Int]>([])
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.githubIntegration.isAvailable = { true }
      $0.githubCLI.mergePullRequest = { _, _, number, _, _ in
        mergedNumbers.withValue { $0.append(number) }
      }
    }
    store.exhaustivity = .off

    await confirmPullRequestAction(.merge, for: featureWorktree.id, in: store)
    await store.receive(\.showMessage) {
      $0.messages = [
        SidebarMessage(
          id: SidebarMessage.ID("merge", featureWorktree.id).running, kind: .progress, title: "Merging pull request…",
          subject: .init("feature"))
      ]
    }
    await store.receive(\.showMessage) {
      $0.messages = [
        SidebarMessage(
          id: SidebarMessage.ID("merge", featureWorktree.id), kind: .success, title: "Pull request merged",
          subject: .init("feature"))
      ]
    }
    await store.receive(\.worktreeInfoEvent)
    #expect(store.state.sidebarItems[id: featureWorktree.id]?.pullRequest?.state == .open)
    #expect(store.state.archivedWorktreeIDs.isEmpty)
    #expect(mergedNumbers.value == [12])
    await store.finish()
  }

  @Test func pullRequestActionCloseRefreshesImmediately() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let openPullRequest = makePullRequest(state: .open, headRefName: featureWorktree.name, number: 12)
    var state = makeState(repositories: [repository])
    state.githubIntegrationAvailability = .disabled
    state.reconcileSidebarForTesting()
    state.setWorktreeInfoForTesting(
      id: featureWorktree.id, addedLines: nil, removedLines: nil, pullRequest: openPullRequest)
    let closedNumbers = LockIsolated<[Int]>([])
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.githubIntegration.isAvailable = { true }
      $0.githubCLI.closePullRequest = { _, _, number in
        closedNumbers.withValue { $0.append(number) }
      }
    }
    store.exhaustivity = .off

    await confirmPullRequestAction(.close, for: featureWorktree.id, in: store)
    await store.receive(\.showMessage) {
      $0.messages = [
        SidebarMessage(
          id: SidebarMessage.ID("close", featureWorktree.id).running, kind: .progress, title: "Closing pull request…",
          subject: .init("feature"))
      ]
    }
    await store.receive(\.showMessage) {
      $0.messages = [
        SidebarMessage(
          id: SidebarMessage.ID("close", featureWorktree.id), kind: .success, title: "Pull request closed",
          subject: .init("feature"))
      ]
    }
    await store.receive(\.worktreeInfoEvent)
    #expect(closedNumbers.value == [12])
    await store.finish()
  }

  @Test func worktreeInfoEventRepositoryPullRequestRefreshPrefersGhResolvedRemote() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.githubIntegrationAvailability = .available
    let batchCalls = LockIsolated<[GithubRemoteInfo]>([])
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.githubCLI.resolveRemoteInfo = { _ in
        GithubRemoteInfo(host: "github.com", owner: "upstream", repo: "project")
      }
      $0.gitClient.remoteInfo = { _ in
        Issue.record("gitClient.remoteInfo should be the fallback, not the first choice")
        return GithubRemoteInfo(host: "github.com", owner: "fork", repo: "project")
      }
      $0.githubCLI.batchPullRequests = { host, owner, repo, _ in
        batchCalls.withValue { $0.append(GithubRemoteInfo(host: host, owner: owner, repo: repo)) }
        return [:]
      }
    }
    store.exhaustivity = .off

    await store.send(
      .worktreeInfoEvent(
        .repositoryPullRequestRefresh(
          repositoryRootURL: URL(fileURLWithPath: repoRoot),
          worktreeIDs: [mainWorktree.id, featureWorktree.id],
          trigger: .automatic
        )
      )
    )
    await store.receive(\.repositoryPullRequestRefreshCompleted)
    await store.finish()

    #expect(batchCalls.value == [GithubRemoteInfo(host: "github.com", owner: "upstream", repo: "project")])
  }

  @Test(.dependencies) func automaticPullRequestRefreshSuppressedWhenBackgroundRefreshDisabled() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.automaticRepositoryRefreshEnabled = false }

    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.githubIntegrationAvailability = .available
    let batchCalls = LockIsolated<[GithubRemoteInfo]>([])
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.githubCLI.resolveRemoteInfo = { _ in
        GithubRemoteInfo(host: "github.com", owner: "upstream", repo: "project")
      }
      $0.githubCLI.batchPullRequests = { host, owner, repo, _ in
        batchCalls.withValue { $0.append(GithubRemoteInfo(host: host, owner: owner, repo: repo)) }
        return [:]
      }
    }
    store.exhaustivity = .off

    // An automatic refresh is dropped while background refresh is off, so `gh`
    // never runs.
    await store.send(
      .worktreeInfoEvent(
        .repositoryPullRequestRefresh(
          repositoryRootURL: URL(fileURLWithPath: repoRoot),
          worktreeIDs: [mainWorktree.id, featureWorktree.id],
          trigger: .automatic
        )
      )
    )
    await store.finish()
    #expect(batchCalls.value.isEmpty)

    // A manual refresh bypasses the gate and still runs `gh`.
    await store.send(
      .worktreeInfoEvent(
        .repositoryPullRequestRefresh(
          repositoryRootURL: URL(fileURLWithPath: repoRoot),
          worktreeIDs: [mainWorktree.id, featureWorktree.id],
          trigger: .manual
        )
      )
    )
    await store.receive(\.repositoryPullRequestRefreshCompleted)
    await store.finish()
    #expect(batchCalls.value.count == 1)
  }

  @Test(.dependencies) func manualRefreshQueuedWhileUnknownStillRunsWhenBackgroundRefreshDisabled() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.automaticRepositoryRefreshEnabled = false }

    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.reconcileSidebarForTesting()
    let batchCalls = LockIsolated<[GithubRemoteInfo]>([])
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.githubIntegration.isAvailable = { true }
      $0.githubCLI.resolveRemoteInfo = { _ in
        GithubRemoteInfo(host: "github.com", owner: "upstream", repo: "project")
      }
      $0.githubCLI.batchPullRequests = { host, owner, repo, _ in
        batchCalls.withValue { $0.append(GithubRemoteInfo(host: host, owner: owner, repo: repo)) }
        return [:]
      }
    }
    store.exhaustivity = .off

    // A manual refresh defers while availability is unknown; once it resolves,
    // the queued replay preserves the manual trigger and bypasses the gate.
    await store.send(
      .worktreeInfoEvent(
        .repositoryPullRequestRefresh(
          repositoryRootURL: URL(fileURLWithPath: repoRoot),
          worktreeIDs: [mainWorktree.id, featureWorktree.id],
          trigger: .manual
        )
      )
    )
    await store.receive(\.repositoryPullRequestRefreshCompleted)
    await store.finish()
    #expect(batchCalls.value.count == 1)
  }

  @Test(.dependencies) func userPrMergeRefreshesEvenWhenBackgroundRefreshDisabled() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.automaticRepositoryRefreshEnabled = false }

    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let openPullRequest = makePullRequest(state: .open, headRefName: featureWorktree.name, number: 12)
    var state = makeState(repositories: [repository])
    state.githubIntegrationAvailability = .available
    state.reconcileSidebarForTesting()
    state.setWorktreeInfoForTesting(
      id: featureWorktree.id, addedLines: nil, removedLines: nil, pullRequest: openPullRequest)
    let batchCalls = LockIsolated<[[String]]>([])
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.githubIntegration.isAvailable = { true }
      $0.githubCLI.mergePullRequest = { _, _, _, _, _ in }
      $0.githubCLI.resolveRemoteInfo = { _ in
        GithubRemoteInfo(host: "github.com", owner: "upstream", repo: "project")
      }
      $0.githubCLI.batchPullRequests = { _, _, _, branches in
        batchCalls.withValue { $0.append(branches) }
        return ["feature": openPullRequest]
      }
    }
    store.exhaustivity = .off

    // The post-merge refresh is a manual trigger, so it runs gh despite the
    // background-refresh opt-out.
    await confirmPullRequestAction(.merge, for: featureWorktree.id, in: store)
    await store.receive(\.repositoryPullRequestRefreshCompleted)
    await store.finish()
    // The question looks up its own branch; the merge refreshes the whole repository.
    #expect(batchCalls.value.contains(["main", "feature"]))
  }

  @Test func worktreeInfoEventRepositoryPullRequestRefreshFallsBackToGitRemote() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.githubIntegrationAvailability = .available
    let batchCalls = LockIsolated<[GithubRemoteInfo]>([])
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.githubCLI.resolveRemoteInfo = { _ in nil }
      $0.gitClient.remoteInfo = { _ in
        GithubRemoteInfo(host: "github.com", owner: "fork", repo: "project")
      }
      $0.githubCLI.batchPullRequests = { host, owner, repo, _ in
        batchCalls.withValue { $0.append(GithubRemoteInfo(host: host, owner: owner, repo: repo)) }
        return [:]
      }
    }
    store.exhaustivity = .off

    await store.send(
      .worktreeInfoEvent(
        .repositoryPullRequestRefresh(
          repositoryRootURL: URL(fileURLWithPath: repoRoot),
          worktreeIDs: [mainWorktree.id, featureWorktree.id],
          trigger: .automatic
        )
      )
    )
    await store.receive(\.repositoryPullRequestRefreshCompleted)
    await store.finish()

    #expect(batchCalls.value == [GithubRemoteInfo(host: "github.com", owner: "fork", repo: "project")])
  }

  @Test func worktreeBranchNameLoadedRefreshesPullRequestsWithUpdatedBranchName() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "old-feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.githubIntegrationAvailability = .available
    let queriedBranches = LockIsolated<[String]>([])
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.githubCLI.resolveRemoteInfo = { _ in
        GithubRemoteInfo(host: "github.com", owner: "upstream", repo: "project")
      }
      $0.githubCLI.batchPullRequests = { _, _, _, branches in
        queriedBranches.withValue { $0 = branches }
        return [:]
      }
    }
    store.exhaustivity = .off

    await store.send(
      .worktreeBranchNameLoaded(worktreeID: featureWorktree.id, name: "new-feature")
    )
    await store.receive(\.worktreeInfoEvent)
    await store.receive(\.repositoryPullRequestsLoaded)
    await store.receive(\.repositoryPullRequestRefreshCompleted)
    await store.finish()

    #expect(queriedBranches.value == ["main", "new-feature"])
  }

  @Test func mergeTargetsTheConfirmedRepositoryWhenTheDefaultRepositoryChanged() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let openPullRequest = makePullRequest(state: .open, headRefName: featureWorktree.name, number: 88)
    var state = makeState(repositories: [repository])
    state.githubIntegrationAvailability = .disabled
    state.reconcileSidebarForTesting()
    state.setWorktreeInfoForTesting(
      id: featureWorktree.id, addedLines: nil, removedLines: nil, pullRequest: openPullRequest)
    let recordedRemote = LockIsolated<GithubRemoteInfo?>(nil)
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.githubIntegration.isAvailable = { true }
      $0.githubCLI.resolveRemoteInfo = { _ in
        GithubRemoteInfo(host: "github.com", owner: "fork", repo: "project")
      }
      $0.githubCLI.mergePullRequest = { _, remote, _, _, _ in
        recordedRemote.withValue { $0 = remote }
      }
    }
    store.exhaustivity = .off

    await confirmPullRequestAction(.merge, for: featureWorktree.id, in: store)
    await store.receive(\.showMessage)
    await store.receive(\.showMessage)
    await store.receive(\.worktreeInfoEvent)
    await store.finish()

    #expect(recordedRemote.value == GithubRemoteInfo(host: "github.com", owner: "upstream", repo: "project"))
  }

  @Test func closeTargetsTheConfirmedRepositoryWhenTheLookupFallsBackToTheFork() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let openPullRequest = makePullRequest(state: .open, headRefName: featureWorktree.name, number: 88)
    var state = makeState(repositories: [repository])
    state.githubIntegrationAvailability = .disabled
    state.reconcileSidebarForTesting()
    state.setWorktreeInfoForTesting(
      id: featureWorktree.id, addedLines: nil, removedLines: nil, pullRequest: openPullRequest)
    let recordedRemote = LockIsolated<GithubRemoteInfo?>(nil)
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.githubIntegration.isAvailable = { true }
      $0.githubCLI.resolveRemoteInfo = { _ in nil }
      $0.gitClient.remoteInfo = { _ in
        GithubRemoteInfo(host: "github.com", owner: "fork", repo: "project")
      }
      $0.githubCLI.closePullRequest = { _, remote, _ in
        recordedRemote.withValue { $0 = remote }
      }
    }
    store.exhaustivity = .off

    await confirmPullRequestAction(.close, for: featureWorktree.id, in: store)
    await store.receive(\.showMessage)
    await store.receive(\.showMessage)
    await store.receive(\.worktreeInfoEvent)
    await store.finish()

    #expect(recordedRemote.value == GithubRemoteInfo(host: "github.com", owner: "upstream", repo: "project"))
  }

  @Test func worktreeInfoEventRepositoryPullRequestRefreshMarksInFlightThenCompletes() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.githubIntegrationAvailability = .available
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      // This test intentionally skips sidebar reconciliation; the PR refresh
      // bookkeeping under test (`inFlightPullRequestRefreshRepositoryIDs`,
      // `inFlightPullRequestBranchSnapshotsByRepositoryID`) doesn't read from
      // `sidebarItems`. Opt out of the structure-cache recompute so the hook
      // doesn't surface a placeholder → real mutation against the empty
      // sidebar.
      $0.sidebarStructureAutoRecompute = false
      $0.gitClient.remoteInfo = { _ in nil }
      $0.githubCLI.batchPullRequests = { _, _, _, _ in
        Issue.record("batchPullRequests should not run when remoteInfo is unavailable")
        return [:]
      }
    }

    await store.send(
      .worktreeInfoEvent(
        .repositoryPullRequestRefresh(
          repositoryRootURL: URL(fileURLWithPath: repoRoot),
          worktreeIDs: [mainWorktree.id, featureWorktree.id],
          trigger: .automatic
        )
      )
    ) {
      $0.inFlightPullRequestRefreshRepositoryIDs = [repository.id]
      $0.inFlightPullRequestBranchSnapshotsByRepositoryID[repository.id] = [:]
    }
    await store.receive(\.repositoryForgeResolved)
    await store.receive(\.repositoryPullRequestRefreshCompleted) {
      $0.inFlightPullRequestRefreshRepositoryIDs = []
      $0.inFlightPullRequestBranchSnapshotsByRepositoryID = [:]
    }
    await store.finish()
  }

  @Test func delayedPullRequestRefreshFiresAfterTheDelay() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.githubIntegrationAvailability = .disabled
    state.reconcileSidebarForTesting()
    let clock = TestClock()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = clock
    }

    // Two rapid requests must collapse to a single fire (cancelInFlight), not stack two refreshes.
    await store.send(.delayedPullRequestRefresh(featureWorktree.id))
    await store.send(.delayedPullRequestRefresh(featureWorktree.id))
    await clock.advance(by: .seconds(2))
    // GitHub integration is disabled, so the refresh lands as a no-op. A second event would trip `finish()`, so
    // matching exactly one here proves the two requests coalesced into a single refresh.
    await store.receive(\.worktreeInfoEvent)
    await store.finish()
  }

  @Test func repositoryPullRequestsLoadedFetchesDetailForSelectedOpenWorktree() async {
    let repoRoot = "/tmp/detail-repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.reconcileSidebarForTesting()
    initialState.selection = .worktree(featureWorktree.id)
    var stub = ForgeClient.gitlab
    stub.resolveProject = { _ in
      ForgeProjectRef(forgeID: .gitlab, host: "gitlab.com", pathSegments: ["group", "proj"])
    }
    stub.fetchDetail = { _, number in
      #expect(number == 12)
      return ForgePullRequestDetail(
        mergeable: "MERGEABLE",
        mergeStateStatus: nil,
        reviewDecision: nil,
        statusCheckRollup: nil,
        forgeBlockedReason: nil
      )
    }
    let gitlabStub = stub
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.sidebarStructureAutoRecompute = false
      $0[ForgeRegistry.self] = ForgeRegistry(
        resolveForgeID: { _, _ in .gitlab },
        client: { _ in gitlabStub },
        capabilities: { _ in .gitlab }
      )
    }
    let summary = makePullRequest(state: .open, headRefName: featureWorktree.name, number: 12)

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [featureWorktree.id: summary]
      )
    )
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.pullRequest = summary
    }
    await store.receive(\.worktreePullRequestDetailLoaded)
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.pullRequest = summary.applying(
        ForgePullRequestDetail(
          mergeable: "MERGEABLE",
          mergeStateStatus: nil,
          reviewDecision: nil,
          statusCheckRollup: nil,
          forgeBlockedReason: nil
        )
      )
    }
    await store.finish()
  }

  @Test func repositoryPullRequestsLoadedSkipsDetailWithoutDetailTier() async {
    let repoRoot = "/tmp/no-detail-repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.reconcileSidebarForTesting()
    initialState.selection = .worktree(featureWorktree.id)
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.sidebarStructureAutoRecompute = false
      // GitHub capabilities: summaries are already rich, no detail fetch.
      $0[ForgeRegistry.self] = ForgeRegistry(
        resolveForgeID: { _, _ in .github },
        client: { _ in
          var stub = ForgeClient.github
          stub.resolveProject = { _ in
            Issue.record("resolveProject must not run without a detail tier")
            return nil
          }
          return stub
        },
        capabilities: { _ in .github }
      )
    }
    let summary = makePullRequest(state: .open, headRefName: featureWorktree.name, number: 12)

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [featureWorktree.id: summary]
      )
    )
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.pullRequest = summary
    }
    await store.finish()
  }

  @Test func forgeIntegrationDisabledClearsOnlyThatForgesRepositories() async {
    let githubRoot = "/tmp/gh-teardown-repo"
    let gitlabRoot = "/tmp/gl-teardown-repo"
    let githubWorktree = makeWorktree(id: githubRoot, name: "main", repoRoot: githubRoot)
    let gitlabWorktree = makeWorktree(id: gitlabRoot, name: "main", repoRoot: gitlabRoot)
    let githubRepository = makeRepository(id: githubRoot, worktrees: [githubWorktree])
    let gitlabRepository = makeRepository(id: gitlabRoot, worktrees: [gitlabWorktree])
    var initialState = makeState(repositories: [githubRepository, gitlabRepository])
    initialState.reconcileSidebarForTesting()
    initialState.resolvedForgeByRepositoryID = [
      githubRepository.id: .github,
      gitlabRepository.id: .gitlab,
    ]
    let githubPullRequest = makePullRequest(state: .open, headRefName: githubWorktree.name, number: 1)
    let gitlabPullRequest = makePullRequest(state: .open, headRefName: gitlabWorktree.name, number: 2)
    initialState.sidebarItems[id: githubWorktree.id]?.pullRequest = githubPullRequest
    initialState.sidebarItems[id: gitlabWorktree.id]?.pullRequest = gitlabPullRequest
    initialState.inFlightPullRequestRefreshRepositoryIDs = [githubRepository.id]
    initialState.inFlightPullRequestBranchSnapshotsByRepositoryID = [githubRepository.id: [:]]
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.forgeIntegrationDisabled(.github)) {
      $0.resolvedForgeByRepositoryID = [gitlabRepository.id: .gitlab]
      $0.inFlightPullRequestRefreshRepositoryIDs = []
      $0.inFlightPullRequestBranchSnapshotsByRepositoryID = [:]
    }
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: githubWorktree.id]?.pullRequest = nil
    }
    await store.finish()
    #expect(store.state.sidebarItems[id: gitlabWorktree.id]?.pullRequest == gitlabPullRequest)
  }

  @Test func staleSweepPayloadAfterTeardownIsRejected() async {
    let repoRoot = "/tmp/stale-sweep-repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.reconcileSidebarForTesting()
    // Teardown already pruned the recorded forge; the archive policy is armed
    // so a leak through the gate would be a destructive action.
    initialState.resolvedForgeByRepositoryID = [:]
    initialState.mergedWorktreeAction = .archive
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }
    let staleMerged = makePullRequest(
      state: .merged,
      headRefName: featureWorktree.name,
      mergedAt: Date(timeIntervalSince1970: 2_000_000)
    )

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [featureWorktree.id: staleMerged]
      )
    )
    await store.finish()
    #expect(store.state.sidebarItems[id: featureWorktree.id]?.pullRequest == nil)
  }

  @Test func pullRequestMergeShowsAMessageWhenNoForgeResolves() async {
    let repoRoot = "/tmp/unresolved-repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.reconcileSidebarForTesting()
    initialState.sidebarItems[id: featureWorktree.id]?.pullRequest = makePullRequest(
      state: .open, headRefName: featureWorktree.name, number: 7
    )
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0[ForgeRegistry.self] = ForgeRegistry(
        resolveForgeID: { _, _ in nil },
        client: { _ in nil },
        capabilities: { _ in nil }
      )
    }

    store.exhaustivity = .off
    await confirmPullRequestAction(.merge, for: featureWorktree.id, in: store)
    await store.receive(\.showMessage)
    await store.finish()
    #expect(store.state.messages.last?.title == "No git forge configured")
  }

  @Test func worktreeInfoEventRepositoryPullRequestRefreshClearsRowsWhenForgeOverrideIsNone() async {
    let repoRoot = "/tmp/forge-none-repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.githubIntegrationAvailability = .available
    initialState.reconcileSidebarForTesting()
    let lingeringPullRequest = makePullRequest(state: .open, headRefName: featureWorktree.name)
    initialState.sidebarItems[id: featureWorktree.id]?.pullRequest = lingeringPullRequest
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      var settings = RepositorySettings.default
      settings.forgeID = "none"
      $0.repositories[repoRoot] = settings
    }
    defer {
      $settingsFile.withLock { $0.repositories[repoRoot] = nil }
    }
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.githubCLI.batchPullRequests = { _, _, _, _ in
        Issue.record("batchPullRequests must not run for a forge-disabled repository")
        return [:]
      }
      $0.githubCLI.resolveRemoteInfo = { _ in
        Issue.record("resolveRemoteInfo must not run for a forge-disabled repository")
        return nil
      }
    }

    await store.send(
      .worktreeInfoEvent(
        .repositoryPullRequestRefresh(
          repositoryRootURL: URL(fileURLWithPath: repoRoot),
          worktreeIDs: [mainWorktree.id, featureWorktree.id],
          trigger: .automatic
        )
      )
    ) {
      $0.resolvedForgeByRepositoryID = [:]
    }
    await store.receive(\.repositoryPullRequestsLoaded)
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.pullRequest = nil
    }
    await store.finish()
  }

  @Test func worktreeInfoEventRepositoryPullRequestRefreshQueuesWhileAvailabilityUnknown() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.reconcileSidebarForTesting()
    let clock = TestClock()
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.githubIntegration.isAvailable = { false }
      $0.gitClient.remoteInfo = { _ in
        Issue.record("remoteInfo should not be requested when GitHub integration is unavailable")
        return nil
      }
      $0.githubCLI.batchPullRequests = { _, _, _, _ in
        Issue.record("batchPullRequests should not run when GitHub integration is unavailable")
        return [:]
      }
    }

    await store.send(
      .worktreeInfoEvent(
        .repositoryPullRequestRefresh(
          repositoryRootURL: URL(fileURLWithPath: repoRoot),
          worktreeIDs: [mainWorktree.id, featureWorktree.id],
          trigger: .automatic
        )
      )
    ) {
      $0.pendingPullRequestRefreshByRepositoryID[repository.id] = RepositoriesFeature.PendingPullRequestRefresh(
        repositoryRootURL: URL(fileURLWithPath: repoRoot),
        worktreeIDs: [mainWorktree.id, featureWorktree.id],
        trigger: .automatic
      )
    }
    await store.receive(\.refreshGithubIntegrationAvailability) {
      $0.githubIntegrationAvailability = .checking
    }
    await store.receive(\.githubIntegrationAvailabilityUpdated) {
      $0.githubIntegrationAvailability = .unavailable
      $0.queuedPullRequestRefreshByRepositoryID = [:]
      $0.inFlightPullRequestRefreshRepositoryIDs = []
    }

    // The recovery loop re-checks availability on every interval, and the pending refresh survives each failed check.
    await clock.advance(by: .seconds(15))
    await store.receive(\.refreshGithubIntegrationAvailability) {
      $0.githubIntegrationAvailability = .checking
    }
    await store.receive(\.githubIntegrationAvailabilityUpdated) {
      $0.githubIntegrationAvailability = .unavailable
    }

    await store.send(.setGithubIntegrationEnabled(false)) {
      $0.githubIntegrationAvailability = .disabled
      $0.pendingPullRequestRefreshByRepositoryID = [:]
      $0.queuedPullRequestRefreshByRepositoryID = [:]
      $0.inFlightPullRequestRefreshRepositoryIDs = []
    }
    await store.finish()
  }

  @Test func githubIntegrationRecoveryStopsRecheckingOnceAvailable() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.githubIntegrationAvailability = .checking
    initialState.reconcileSidebarForTesting()
    let clock = TestClock()
    let isAvailable = LockIsolated(false)
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.sidebarStructureAutoRecompute = false
      $0.continuousClock = clock
      $0.githubIntegration.isAvailable = { isAvailable.value }
    }

    await store.send(.githubIntegrationAvailabilityUpdated(false)) {
      $0.githubIntegrationAvailability = .unavailable
    }

    // Still unavailable after the first interval: the loop re-arms and checks again on the next one.
    await clock.advance(by: .seconds(15))
    await store.receive(\.refreshGithubIntegrationAvailability) {
      $0.githubIntegrationAvailability = .checking
    }
    await store.receive(\.githubIntegrationAvailabilityUpdated) {
      $0.githubIntegrationAvailability = .unavailable
    }

    isAvailable.setValue(true)
    await clock.advance(by: .seconds(15))
    await store.receive(\.refreshGithubIntegrationAvailability) {
      $0.githubIntegrationAvailability = .checking
    }
    await store.receive(\.githubIntegrationAvailabilityUpdated) {
      $0.githubIntegrationAvailability = .available
    }

    // Recovering cancels the loop: further intervals must not re-check.
    await clock.advance(by: .seconds(60))
    await store.finish()
  }

  @Test func worktreeInfoEventRepositoryPullRequestRefreshQueuesWhileAvailabilityUnavailable() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.githubIntegrationAvailability = .unavailable
    initialState.reconcileSidebarForTesting()
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(
      .worktreeInfoEvent(
        .repositoryPullRequestRefresh(
          repositoryRootURL: URL(fileURLWithPath: repoRoot),
          worktreeIDs: [mainWorktree.id, featureWorktree.id],
          trigger: .automatic
        )
      )
    ) {
      $0.pendingPullRequestRefreshByRepositoryID[repository.id] = RepositoriesFeature.PendingPullRequestRefresh(
        repositoryRootURL: URL(fileURLWithPath: repoRoot),
        worktreeIDs: [mainWorktree.id, featureWorktree.id],
        trigger: .automatic
      )
    }
    await store.finish()
  }

  @Test func githubIntegrationAvailabilityRecoveryReplaysPendingRefreshes() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.githubIntegrationAvailability = .unavailable
    initialState.pendingPullRequestRefreshByRepositoryID[repository.id] = RepositoriesFeature.PendingPullRequestRefresh(
      repositoryRootURL: URL(fileURLWithPath: repoRoot),
      worktreeIDs: [mainWorktree.id, featureWorktree.id],
      trigger: .automatic
    )
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      // Mirror the sibling worktreeInfoEvent tests: opt out of the structure
      // cache recompute so the empty-sidebar starting state doesn't surface a
      // placeholder → real mutation on the replayed refresh.
      $0.sidebarStructureAutoRecompute = false
      $0.gitClient.remoteInfo = { _ in nil }
      $0.githubCLI.batchPullRequests = { _, _, _, _ in
        Issue.record("batchPullRequests should not run when remoteInfo is unavailable")
        return [:]
      }
    }

    await store.send(.githubIntegrationAvailabilityUpdated(true)) {
      $0.githubIntegrationAvailability = .available
      $0.pendingPullRequestRefreshByRepositoryID = [:]
    }
    await store.receive(\.worktreeInfoEvent) {
      $0.inFlightPullRequestRefreshRepositoryIDs = [repository.id]
      $0.inFlightPullRequestBranchSnapshotsByRepositoryID[repository.id] = [:]
    }
    await store.receive(\.repositoryForgeResolved)
    await store.receive(\.repositoryPullRequestRefreshCompleted) {
      $0.inFlightPullRequestRefreshRepositoryIDs = []
      $0.inFlightPullRequestBranchSnapshotsByRepositoryID = [:]
    }
    await store.finish()
  }

  @Test func githubIntegrationAvailabilityUnavailablePromotesQueuedRefreshesToPending() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.githubIntegrationAvailability = .available
    initialState.inFlightPullRequestRefreshRepositoryIDs = [repository.id]
    initialState.queuedPullRequestRefreshByRepositoryID[repository.id] = RepositoriesFeature.PendingPullRequestRefresh(
      repositoryRootURL: URL(fileURLWithPath: repoRoot),
      worktreeIDs: [mainWorktree.id, featureWorktree.id],
      trigger: .automatic
    )
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
    }

    await store.send(.githubIntegrationAvailabilityUpdated(false)) {
      $0.githubIntegrationAvailability = .unavailable
      $0.pendingPullRequestRefreshByRepositoryID[repository.id] = RepositoriesFeature.PendingPullRequestRefresh(
        repositoryRootURL: URL(fileURLWithPath: repoRoot),
        worktreeIDs: [mainWorktree.id, featureWorktree.id],
        trigger: .automatic
      )
      $0.queuedPullRequestRefreshByRepositoryID = [:]
      $0.inFlightPullRequestRefreshRepositoryIDs = []
    }
    await store.send(.setGithubIntegrationEnabled(false)) {
      $0.githubIntegrationAvailability = .disabled
      $0.pendingPullRequestRefreshByRepositoryID = [:]
      $0.queuedPullRequestRefreshByRepositoryID = [:]
      $0.inFlightPullRequestRefreshRepositoryIDs = []
    }
    await store.finish()
  }

  @Test func githubIntegrationAvailabilityUpdatedWhileDisabledIsIgnored() async {
    var state = makeState(repositories: [])
    state.githubIntegrationAvailability = .disabled
    state.pendingPullRequestRefreshByRepositoryID["repo"] = RepositoriesFeature.PendingPullRequestRefresh(
      repositoryRootURL: URL(fileURLWithPath: "/tmp/repo"),
      worktreeIDs: [],
      trigger: .automatic
    )
    let expectedState = state
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.githubIntegrationAvailabilityUpdated(false))
    await store.send(.githubIntegrationAvailabilityUpdated(true))
    #expect(store.state == expectedState)
    await store.finish()
  }

  @Test func repositoryPullRequestRefreshCompletedReplaysQueuedRefresh() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.githubIntegrationAvailability = .available
    state.inFlightPullRequestRefreshRepositoryIDs = [repository.id]
    state.queuedPullRequestRefreshByRepositoryID[repository.id] =
      RepositoriesFeature
      .PendingPullRequestRefresh(
        repositoryRootURL: URL(fileURLWithPath: repoRoot),
        worktreeIDs: [mainWorktree.id, featureWorktree.id],
        trigger: .automatic
      )
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.remoteInfo = { _ in nil }
      $0.githubCLI.batchPullRequests = { _, _, _, _ in
        Issue.record("batchPullRequests should not run when remoteInfo is unavailable")
        return [:]
      }
    }

    await store.send(
      .repositoryPullRequestRefreshCompleted(repository.id)
    ) {
      $0.inFlightPullRequestRefreshRepositoryIDs = []
      $0.queuedPullRequestRefreshByRepositoryID = [:]
    }
    await store.receive(\.worktreeInfoEvent) {
      $0.inFlightPullRequestRefreshRepositoryIDs = [repository.id]
      $0.inFlightPullRequestBranchSnapshotsByRepositoryID[repository.id] = [
        mainWorktree.id: mainWorktree.name,
        featureWorktree.id: featureWorktree.name,
      ]
    }
    await store.receive(\.repositoryForgeResolved)
    await store.receive(\.repositoryPullRequestRefreshCompleted) {
      $0.inFlightPullRequestRefreshRepositoryIDs = []
      $0.inFlightPullRequestBranchSnapshotsByRepositoryID = [:]
    }
    await store.finish()
  }

  @Test func repositoryPullRequestsLoadedSendsNothingForUnchangedPullRequest() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let pullRequest = makePullRequest(state: .open, headRefName: featureWorktree.name)
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.setWorktreeInfoForTesting(
      id: featureWorktree.id, addedLines: nil, removedLines: nil, pullRequest: pullRequest)
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: [featureWorktree.id: pullRequest]
      )
    )
    // Exhaustive: an unexpected row action would fail here.
    await store.finish()
  }

  @Test func repositoryPullRequestsLoadedClearsStalePullRequestWhenNil() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.setWorktreeInfoForTesting(
      id: featureWorktree.id, addedLines: nil, removedLines: nil, pullRequest: makePullRequest(state: .open)
    )
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    let pullRequestsByWorktreeID: [Worktree.ID: ForgePullRequest?] = [featureWorktree.id: nil]

    await store.send(
      .repositoryPullRequestsLoaded(
        repositoryID: repository.id,
        pullRequestsByWorktreeID: pullRequestsByWorktreeID
      )
    )
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.pullRequest = nil
    }
  }

  @Test func worktreeInfoEventRepositoryPullRequestRefreshUpdatesOnlyChangedRows() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.githubIntegrationAvailability = .available
    state.reconcileSidebarForTesting()
    let pullRequest = makePullRequest(state: .open, headRefName: featureWorktree.name)
    let featureName = featureWorktree.name
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.remoteInfo = { _ in GithubRemoteInfo(host: "github.com", owner: "o", repo: "r") }
      $0.githubCLI.batchPullRequests = { _, _, _, _ in [featureName: pullRequest] }
    }

    await store.send(
      .worktreeInfoEvent(
        .repositoryPullRequestRefresh(
          repositoryRootURL: URL(fileURLWithPath: repoRoot),
          worktreeIDs: [mainWorktree.id, featureWorktree.id],
          trigger: .automatic
        )
      )
    ) {
      $0.inFlightPullRequestRefreshRepositoryIDs = [repository.id]
      $0.inFlightPullRequestBranchSnapshotsByRepositoryID[repository.id] = [
        mainWorktree.id: mainWorktree.name,
        featureWorktree.id: featureWorktree.name,
      ]
    }
    await store.receive(\.repositoryForgeResolved)
    await store.receive(\.repositoryPullRequestsLoaded)
    // Main had no pull request and still has none, so only the feature row is sent an action.
    await store.receive(\.sidebarItems[id: featureWorktree.id].pullRequestChanged) {
      $0.sidebarItems[id: featureWorktree.id]?.pullRequest = pullRequest
    }
    await store.receive(\.repositoryPullRequestRefreshCompleted) {
      $0.inFlightPullRequestRefreshRepositoryIDs = []
      $0.inFlightPullRequestBranchSnapshotsByRepositoryID = [:]
    }
    await store.finish()
  }

  // MARK: - Open pull request (re-fetching when none is known)

  @Test func openSelectedWorktreePullRequestOpensKnownPullRequestWithoutRefetching() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.selection = .worktree(featureWorktree.id)
    state.githubIntegrationAvailability = .available
    let pullRequest = makePullRequest(state: .open, headRefName: featureWorktree.name)
    state.sidebarItems[id: featureWorktree.id]?.pullRequest = pullRequest

    let opened = LockIsolated<[URL]>([])
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.urlOpener.open = { url in opened.withValue { $0.append(url) } }
      $0.githubCLI.batchPullRequests = { _, _, _, _ in
        Issue.record("A known pull request must open without re-fetching.")
        return [:]
      }
    }
    store.exhaustivity = .off

    await store.send(.openSelectedWorktreePullRequest)
    await store.finish()

    #expect(opened.value == [URL(string: pullRequest.url)!])
    #expect(store.state.messages.isEmpty)
  }

  @Test func openSelectedWorktreePullRequestFetchesAndOpensWhenAgentOpenedOne() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.selection = .worktree(featureWorktree.id)
    state.githubIntegrationAvailability = .available
    let pullRequest = makePullRequest(state: .open, headRefName: featureWorktree.name)

    let opened = LockIsolated<[URL]>([])
    let clock = TestClock()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.urlOpener.open = { url in opened.withValue { $0.append(url) } }
      $0.githubCLI.resolveRemoteInfo = { _ in
        GithubRemoteInfo(host: "github.com", owner: "owner", repo: "project")
      }
      $0.githubCLI.batchPullRequests = { _, _, _, _ in
        [featureWorktree.name: pullRequest]
      }
    }
    store.exhaustivity = .off

    await store.send(.openSelectedWorktreePullRequest)
    await store.receive(\.pullRequestOpenFetchLoaded)
    await store.skipReceivedActions()

    #expect(store.state.sidebarItems[id: featureWorktree.id]?.pullRequest == pullRequest)
    #expect(opened.value == [URL(string: pullRequest.url)!])
    #expect(store.state.inFlightPullRequestOpenFetchWorktreeIDs.isEmpty)
    #expect(store.state.messages.isEmpty)

    await store.finish()
  }

  @Test func openSelectedWorktreePullRequestReportsNoPullRequestWhenNoneFound() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.selection = .worktree(featureWorktree.id)
    state.githubIntegrationAvailability = .available

    let opened = LockIsolated<[URL]>([])
    let clock = TestClock()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.urlOpener.open = { url in opened.withValue { $0.append(url) } }
      $0.githubCLI.resolveRemoteInfo = { _ in
        GithubRemoteInfo(host: "github.com", owner: "owner", repo: "project")
      }
      $0.githubCLI.batchPullRequests = { _, _, _, _ in [:] }
    }
    store.exhaustivity = .off

    await store.send(.openSelectedWorktreePullRequest)
    await store.receive(\.pullRequestOpenFetchLoaded)
    await store.receive(\.showMessage)

    #expect(store.state.messages.map(\.title) == ["No pull request found for this worktree."])
    #expect(store.state.sidebarItems[id: featureWorktree.id]?.pullRequest == nil)
    #expect(store.state.inFlightPullRequestOpenFetchWorktreeIDs.isEmpty)
    #expect(opened.value.isEmpty)

    await clock.advance(by: .seconds(60))
    #expect(store.state.messages.count == 1)
    await store.finish()
  }

  @Test func openSelectedWorktreePullRequestReportsFailureWhenFetchFails() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.selection = .worktree(featureWorktree.id)
    state.githubIntegrationAvailability = .available

    let clock = TestClock()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = clock
      // No remote info resolvable: the fetch can't run, so this is a failure, not "no PR".
      $0.githubCLI.resolveRemoteInfo = { _ in nil }
      $0.gitClient.remoteInfo = { _ in nil }
      $0.githubCLI.batchPullRequests = { _, _, _, _ in
        Issue.record("batchPullRequests must not run when the remote can't be resolved.")
        return [:]
      }
    }
    store.exhaustivity = .off

    await store.send(.openSelectedWorktreePullRequest)
    await store.receive(\.pullRequestOpenFetchFailed)
    await store.receive(\.showMessage)

    #expect(store.state.messages.map(\.title) == ["No supported git forge found for this repository."])
    #expect(store.state.inFlightPullRequestOpenFetchWorktreeIDs.isEmpty)

    await clock.advance(by: .seconds(60))
    #expect(store.state.messages.count == 1)
    await store.finish()
  }

  @Test func openSelectedWorktreePullRequestReportsFailureWhenTheQueryThrows() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.selection = .worktree(featureWorktree.id)
    state.githubIntegrationAvailability = .available

    struct QueryError: Error {}
    let clock = TestClock()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.githubCLI.resolveRemoteInfo = { _ in
        GithubRemoteInfo(host: "github.com", owner: "owner", repo: "project")
      }
      $0.githubCLI.batchPullRequests = { _, _, _, _ in throw QueryError() }
    }
    store.exhaustivity = .off

    await store.send(.openSelectedWorktreePullRequest)
    await store.receive(\.pullRequestOpenFetchFailed)
    await store.receive(\.showMessage)

    // A resolvable remote plus a thrown query is a transient failure, distinct from "no remote".
    #expect(store.state.messages.map(\.title) == ["Couldn't check for pull requests."])
    #expect(store.state.inFlightPullRequestOpenFetchWorktreeIDs.isEmpty)

    await clock.advance(by: .seconds(60))
    #expect(store.state.messages.count == 1)
    await store.finish()
  }

  @Test func openSelectedWorktreePullRequestReportsUnavailableIntegration() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.selection = .worktree(featureWorktree.id)
    state.githubIntegrationAvailability = .unavailable

    let clock = TestClock()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.githubCLI.batchPullRequests = { _, _, _, _ in
        Issue.record("No query should run while GitHub integration is unavailable.")
        return [:]
      }
    }
    store.exhaustivity = .off

    await store.send(.openSelectedWorktreePullRequest)
    await store.receive(\.showMessage)

    #expect(store.state.messages.map(\.title) == ["Git forge integration is unavailable."])
    #expect(store.state.inFlightPullRequestOpenFetchWorktreeIDs.isEmpty)

    await clock.advance(by: .seconds(60))
    #expect(store.state.messages.count == 1)
    await store.finish()
  }

  @Test func openSelectedWorktreePullRequestIsANoOpWithoutASelectedWorktree() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.selection = .archivedWorktrees
    state.githubIntegrationAvailability = .available

    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.githubCLI.batchPullRequests = { _, _, _, _ in
        Issue.record("No query should run when no worktree is selected.")
        return [:]
      }
    }

    await store.send(.openSelectedWorktreePullRequest)
    await store.finish()

    #expect(store.state.messages.isEmpty)
    #expect(store.state.inFlightPullRequestOpenFetchWorktreeIDs.isEmpty)
  }

  @Test func openSelectedWorktreePullRequestDedupsConcurrentPresses() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.selection = .worktree(featureWorktree.id)
    state.githubIntegrationAvailability = .available
    // A fetch is already in flight for this worktree.
    state.inFlightPullRequestOpenFetchWorktreeIDs = [featureWorktree.id]

    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.githubCLI.batchPullRequests = { _, _, _, _ in
        Issue.record("A second press while a fetch is in flight must not re-query.")
        return [:]
      }
    }

    await store.send(.openSelectedWorktreePullRequest)
    await store.finish()

    #expect(store.state.messages.isEmpty)
  }

  @Test func openSelectedWorktreePullRequestSkipsRemoteWorktree() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot),
      rootURL: URL(fileURLWithPath: repoRoot),
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [mainWorktree, featureWorktree]),
      host: RemoteHost(alias: "devbox")
    )
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.selection = .worktree(featureWorktree.id)
    state.githubIntegrationAvailability = .available

    let clock = TestClock()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.githubCLI.batchPullRequests = { _, _, _, _ in
        Issue.record("A remote repository has no local checkout for `gh` to query.")
        return [:]
      }
    }
    store.exhaustivity = .off

    await store.send(.openSelectedWorktreePullRequest)
    await store.receive(\.showMessage)

    #expect(store.state.messages.map(\.title) == ["Pull requests aren't available for remote repositories."])
    #expect(store.state.inFlightPullRequestOpenFetchWorktreeIDs.isEmpty)

    await clock.advance(by: .seconds(60))
    #expect(store.state.messages.count == 1)
    await store.finish()
  }

  @Test func openSelectedWorktreePullRequestDiscardsAResultForARenamedWorktree() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.selection = .worktree(featureWorktree.id)
    state.githubIntegrationAvailability = .available
    state.inFlightPullRequestOpenFetchWorktreeIDs = [featureWorktree.id]
    let pullRequest = makePullRequest(state: .open, headRefName: "old-name")

    let opened = LockIsolated<[URL]>([])
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.urlOpener.open = { url in opened.withValue { $0.append(url) } }
    }
    store.exhaustivity = .off

    // The lookup was for a branch the worktree no longer carries (it is now "feature"),
    // so the result must not open or cache an obsolete pull request.
    await store.send(
      .pullRequestOpenFetchLoaded(
        worktreeID: featureWorktree.id,
        branch: "old-name",
        pullRequest: pullRequest
      )
    )
    await store.skipReceivedActions()

    #expect(opened.value.isEmpty)
    #expect(store.state.sidebarItems[id: featureWorktree.id]?.pullRequest == nil)
    #expect(store.state.inFlightPullRequestOpenFetchWorktreeIDs.isEmpty)
    #expect(store.state.messages.isEmpty)
    await store.finish()
  }

  @Test func openSelectedWorktreePullRequestIsANoOpForAFolder() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    let folderID = WorktreeID("\(repoRoot)/notes")
    state.sidebarItems[id: folderID] = makeSidebarItem(id: "\(repoRoot)/notes", name: "notes", kind: .folder)
    state.selection = .worktree(folderID)
    state.githubIntegrationAvailability = .available

    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.githubCLI.batchPullRequests = { _, _, _, _ in
        Issue.record("A folder has no branch or pull request to look up.")
        return [:]
      }
    }

    await store.send(.openSelectedWorktreePullRequest)
    await store.finish()

    #expect(store.state.messages.isEmpty)
    #expect(store.state.inFlightPullRequestOpenFetchWorktreeIDs.isEmpty)
  }

  /// Two worktrees with their own open pull request (1212 on the selected one, 34 on the other).
  private func makePullRequestConfirmationState() -> (
    state: RepositoriesFeature.State, featureID: Worktree.ID
  ) {
    let repoRoot = "/tmp/repo"
    let feature = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let other = makeWorktree(id: "\(repoRoot)/other", name: "other", repoRoot: repoRoot)
    var state = makeState(repositories: [makeRepository(id: repoRoot, worktrees: [feature, other])])
    state.githubIntegrationAvailability = .disabled
    state.reconcileSidebarForTesting()
    state.selection = .worktree(feature.id)
    state.setWorktreeInfoForTesting(
      id: feature.id, addedLines: nil, removedLines: nil,
      pullRequest: makePullRequest(state: .open, headRefName: feature.name, number: 1212))
    state.setWorktreeInfoForTesting(
      id: other.id, addedLines: nil, removedLines: nil,
      pullRequest: makePullRequest(state: .open, headRefName: other.name, number: 34))
    return (state, feature.id)
  }

  private func makePullRequestConfirmationStore(
    _ state: RepositoriesFeature.State,
    requests: LockIsolated<[String]>
  ) -> TestStoreOf<RepositoriesFeature> {
    TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = ImmediateClock()
      $0.githubIntegration.isAvailable = { true }
      $0.githubCLI.mergePullRequest = { _, _, number, _, head in
        requests.withValue { $0.append("merge \(number) \(head)") }
      }
      $0.githubCLI.closePullRequest = { _, _, number in
        requests.withValue { $0.append("close \(number)") }
      }
      $0.githubCLI.markPullRequestReady = { _, _, number in
        requests.withValue { $0.append("ready \(number)") }
      }
    }
  }

  private func confirmPullRequestAction(
    _ action: RepositoriesFeature.PullRequestAction,
    for worktreeID: Worktree.ID,
    in store: TestStoreOf<RepositoriesFeature>
  ) async {
    await store.send(.pullRequestAction(worktreeID, action))
    #expect(store.state.pullRequestQuestion != nil)
    await store.send(.pullRequestQuestion(.presented(.confirmTapped)))
    #expect(store.state.pullRequestQuestion == nil)
  }
}
