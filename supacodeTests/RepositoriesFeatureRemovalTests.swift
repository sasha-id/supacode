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
struct RepositoriesFeatureRemovalTests: RepositoriesFeatureTestSupport {
  @Test func requestDeleteSidebarItemShowsConfirmation() async {
    let worktree = makeWorktree(id: "/tmp/wt", name: "owl")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree])
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.gitClient.deletionLosses = { _, _ in WorktreeDeletionLosses() }
    }

    let target = RepositoriesFeature.DeleteWorktreeTarget(
      worktreeID: worktree.id, repositoryID: repository.id, worktree: worktree, deletesBranch: true)
    let expectedAlert = AlertState<RepositoriesFeature.Alert> {
      TextState("Delete owl?")
    } actions: {
      ButtonState(
        role: .destructive,
        action: .confirmDeleteSidebarItems([target], disposition: .gitWorktreeDelete)
      ) {
        TextState("Delete worktree")
      }
      ButtonState(role: .cancel) {
        TextState("Cancel")
      }
    } message: {
      TextState(
        "This deletes the worktree directory and its local branch. Ignored files such as .env are deleted too.")
    }

    await store.send(.requestDeleteSidebarItems([target]))
    await store.receive(\.deletionLossesLoaded) {
      $0.alert = expectedAlert
    }
  }

  @Test func requestDeleteMainWorktreeShowsNotAllowedAlertForSingleTarget() async {
    // Single-target main git worktree delete (palette / hotkey /
    // context-menu) surfaces the same "Delete not allowed" alert the
    // deeplink path shows, so every entry point has consistent
    // feedback instead of silently no-opping.
    let mainWorktree = makeWorktree(id: "/tmp/repo", name: "main")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [mainWorktree])

    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    }

    let target = RepositoriesFeature.DeleteWorktreeTarget(
      worktreeID: mainWorktree.id, repositoryID: repository.id)
    let expectedAlert = AlertState<RepositoriesFeature.Alert> {
      TextState("Delete not allowed")
    } actions: {
      ButtonState(role: .cancel) { TextState("OK") }
    } message: {
      TextState("Deleting the main worktree is not allowed.")
    }
    await store.send(.requestDeleteSidebarItems([target])) {
      $0.alert = expectedAlert
    }
  }

  @Test func requestDeleteMainWorktreeInBulkRemainsSilentlyFiltered() async {
    // Bulk selection that mixes the main worktree with an actual
    // deletable target must keep the main filter silent so the rest
    // of the batch proceeds; only single-target rejections surface
    // feedback.
    let mainWorktree = makeWorktree(id: "/tmp/repo", name: "main")
    let feature = makeWorktree(id: "/tmp/repo/feature", name: "feature", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [mainWorktree, feature])

    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.gitClient.deletionLosses = { _, _ in WorktreeDeletionLosses() }
    }

    let targets = [
      RepositoriesFeature.DeleteWorktreeTarget(
        worktreeID: mainWorktree.id, repositoryID: repository.id),
      RepositoriesFeature.DeleteWorktreeTarget(
        worktreeID: feature.id, repositoryID: repository.id, worktree: feature, deletesBranch: true),
    ]
    await store.send(.requestDeleteSidebarItems(targets))
    await store.receive(\.deletionLossesLoaded) {
      $0.alert = AlertState {
        TextState("Delete feature?")
      } actions: {
        ButtonState(
          role: .destructive,
          action: .confirmDeleteSidebarItems([targets[1]], disposition: .gitWorktreeDelete)
        ) {
          TextState("Delete worktree")
        }
        ButtonState(role: .cancel) {
          TextState("Cancel")
        }
      } message: {
        TextState(
          "This deletes the worktree directory and its local branch. Ignored files such as .env are deleted too.")
      }
    }
  }

  @Test func requestDeleteSidebarItemsShowsBatchConfirmation() async {
    let worktree1 = makeWorktree(id: "/tmp/repo/wt1", name: "owl", repoRoot: "/tmp/repo")
    let worktree2 = makeWorktree(id: "/tmp/repo/wt2", name: "hawk", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree1, worktree2])
    let targets = [
      RepositoriesFeature.DeleteWorktreeTarget(
        worktreeID: worktree1.id, repositoryID: repository.id, worktree: worktree1, deletesBranch: true),
      RepositoriesFeature.DeleteWorktreeTarget(
        worktreeID: worktree2.id, repositoryID: repository.id, worktree: worktree2, deletesBranch: true),
    ]
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.gitClient.deletionLosses = { _, _ in WorktreeDeletionLosses(changedFiles: 1, unpushedCommits: 2) }
    }

    let expectedAlert = AlertState<RepositoriesFeature.Alert> {
      TextState("Delete 2 worktrees?")
    } actions: {
      ButtonState(
        role: .destructive,
        action: .confirmDeleteSidebarItems(targets, disposition: .gitWorktreeDelete)
      ) {
        TextState("Delete 2 worktrees")
      }
      ButtonState(role: .cancel) {
        TextState("Cancel")
      }
    } message: {
      TextState(
        "owl, hawk. 1 changed file and 2 unpushed commits will be lost. "
          + "This deletes 2 worktree directories and 2 local branches. Ignored files such as .env are deleted too.")
    }

    await store.send(.requestDeleteSidebarItems(targets))
    await store.receive(\.deletionLossesLoaded) {
      $0.alert = expectedAlert
    }
  }

  @Test(.dependencies) func deleteScriptFailureWithTabIdShowsViewTerminalButton() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let tabId = TabID()
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: featureWorktree.id]?.lifecycle = .deletingScript
    state.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.deleteScriptCompleted(worktreeID: featureWorktree.id, exitCode: 1, tabId: tabId)) {
      $0.alert = expectedScriptFailureAlert(
        kind: .delete,
        exitMessage: "Script failed (exit code 1).",
        worktreeID: featureWorktree.id,
        tabId: tabId,
        repoName: "repo",
        worktreeName: "feature"
      )
    }
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.lifecycle = .idle
      $0.applyPostReduceCacheRecomputes()
    }
  }

  // MARK: - Delete Script

  @Test(.dependencies) func deleteSidebarItemConfirmedDelegatesDeleteScript() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(mainWorktree.id)
    @Shared(.repositorySettings(repository.rootURL)) var repositorySettings
    $repositorySettings.withLock {
      $0.deleteScript = "echo cleaning\necho done"
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.deleteSidebarItemConfirmed(featureWorktree.id, repository.id))
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.lifecycle = .deletingScript
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.delegate.runBlockingScript)
  }

  @Test(.dependencies) func deleteScriptCompletedSuccessProceeds() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(mainWorktree.id)
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: featureWorktree.id]?.lifecycle = .deletingScript
    state.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.removeWorktree = { worktree, _ in await MainActor.run { worktree.workingDirectory } }
      $0.gitClient.worktrees = { _ in [mainWorktree] }
    }

    await store.send(.deleteScriptCompleted(worktreeID: featureWorktree.id, exitCode: 0, tabId: nil))
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.lifecycle = .idle
      $0.applyPostReduceCacheRecomputes()
    }
    await store.receive(\.deleteWorktreeApply)
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.lifecycle = .deleting
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.worktreeDeleted) {
      $0.sidebarItems[id: featureWorktree.id]?.lifecycle = .idle
      $0.repositories = [makeRepository(id: repoRoot, worktrees: [mainWorktree])]
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.delegate.repositoriesChanged)
    await store.receive(\.reloadRepositories)
    await store.receive(\.gitEnvironmentChanged)
    await store.receive(\.repositoriesLoaded) {
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [repository.id: .finder]
    }
  }

  @Test(.dependencies) func deleteScriptCompletedFailureShowsAlert() async {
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
    state.sidebarItems[id: featureWorktree.id]?.lifecycle = .deletingScript
    state.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.deleteScriptCompleted(worktreeID: featureWorktree.id, exitCode: 7, tabId: nil)) {
      $0.alert = expectedScriptFailureAlert(
        kind: .delete,
        exitMessage: "Script exited with code 7.",
        worktreeID: featureWorktree.id,
        repoName: "repo",
        worktreeName: "feature"
      )
    }
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.lifecycle = .idle
      $0.applyPostReduceCacheRecomputes()
    }
  }

  @Test func deleteScriptCompletedCancellationClearsState() async {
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
    state.sidebarItems[id: featureWorktree.id]?.lifecycle = .deletingScript
    state.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.deleteScriptCompleted(worktreeID: featureWorktree.id, exitCode: nil, tabId: nil))
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.lifecycle = .idle
      $0.applyPostReduceCacheRecomputes()
    }
    #expect(store.state.alert == nil)
  }

  @Test func deleteScriptCompletedIgnoredWhenNotDeleting() async {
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
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.deleteScriptCompleted(worktreeID: featureWorktree.id, exitCode: 0, tabId: nil))
  }

  @Test(.dependencies) func deleteSidebarItemConfirmedSkipsScriptWhenEmpty() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(mainWorktree.id)
    @Shared(.repositorySettings(repository.rootURL)) var repositorySettings
    $repositorySettings.withLock {
      $0.deleteScript = "   \n  "
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.removeWorktree = { worktree, _ in await MainActor.run { worktree.workingDirectory } }
      $0.gitClient.worktrees = { _ in [mainWorktree] }
    }

    await store.send(.deleteSidebarItemConfirmed(featureWorktree.id, repository.id))
    await store.receive(\.deleteWorktreeApply)
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.lifecycle = .deleting
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.worktreeDeleted) {
      $0.sidebarItems[id: featureWorktree.id]?.lifecycle = .idle
      $0.repositories = [makeRepository(id: repoRoot, worktrees: [mainWorktree])]
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.delegate.repositoriesChanged)
    await store.receive(\.reloadRepositories)
    await store.receive(\.gitEnvironmentChanged)
    await store.receive(\.repositoriesLoaded) {
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [repository.id: .finder]
    }
  }

  @Test(.dependencies) func deleteScriptCompletedSuccessButWorktreeGoneShowsAlert() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    // The worktree is gone from the roster but the row stayed alive at
    // `.deletingScript` because the script was already in flight.
    state.sidebarItems.append(
      SidebarItemFeature.State(
        id: "/tmp/repo/gone",
        repositoryID: RepositoryID(repoRoot),
        kind: .gitWorktree,
        name: "gone",
        branchName: "gone",
        subtitle: nil,
        workingDirectory: URL(fileURLWithPath: "/tmp/repo/gone"),
        repositoryAccent: nil,
        isMainWorktree: false,
        isPinned: false,
        hasMergedBadge: false
      )
    )
    state.sidebarItems[id: "/tmp/repo/gone"]?.lifecycle = .deletingScript
    state.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    let expectedAlert = AlertState<RepositoriesFeature.Alert> {
      TextState("Delete failed")
    } actions: {
      ButtonState(role: .cancel) {
        TextState("OK")
      }
    } message: {
      TextState(
        "The delete script completed successfully, but the worktree could not be found."
          + " It may have been removed."
      )
    }

    await store.send(.deleteScriptCompleted(worktreeID: "/tmp/repo/gone", exitCode: 0, tabId: nil)) {
      $0.alert = expectedAlert
    }
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: "/tmp/repo/gone"]?.lifecycle = .idle
      $0.applyPostReduceCacheRecomputes()
    }
  }

  @Test func deleteSidebarItemConfirmedNoopsWhenAlreadyArchiving() async {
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
    state.sidebarItems[id: featureWorktree.id]?.lifecycle = .archiving
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.deleteSidebarItemConfirmed(featureWorktree.id, repository.id))
  }

  @Test func repositoriesLoadedKeepsDeleteScriptInFlightUntilSuccessCompletion() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let reloadedRepository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: featureWorktree.id]?.lifecycle = .deletingScript
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(
      .repositoriesLoaded(
        [reloadedRepository],
        failures: [],
        roots: [repository.rootURL],
        animated: false
      )
    )
    #expect(store.state.sidebarItems[id: featureWorktree.id]?.lifecycle == .deletingScript)

    await store.send(.deleteScriptCompleted(worktreeID: featureWorktree.id, exitCode: 0, tabId: nil))
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.lifecycle = .idle
    }
    await store.finish()
    #expect((store.state.sidebarItems[id: featureWorktree.id]?.lifecycle ?? .idle) == .idle)
  }

  @Test func repositoriesLoadedKeepsDeleteScriptInFlightUntilFailureCompletion() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let reloadedRepository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: featureWorktree.id]?.lifecycle = .deletingScript
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(
      .repositoriesLoaded(
        [reloadedRepository],
        failures: [],
        roots: [repository.rootURL],
        animated: false
      )
    )
    #expect(store.state.sidebarItems[id: featureWorktree.id]?.lifecycle == .deletingScript)

    await store.send(.deleteScriptCompleted(worktreeID: featureWorktree.id, exitCode: 1, tabId: nil))
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.lifecycle = .idle
    }
    await store.finish()
    #expect((store.state.sidebarItems[id: featureWorktree.id]?.lifecycle ?? .idle) == .idle)
    #expect(store.state.alert != nil)
  }

  @Test func worktreeDeletedPrunesStateAndSendsDelegates() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: "/tmp/repo/main", name: "main", repoRoot: repoRoot)
    let removedWorktree = makeWorktree(id: "/tmp/repo/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, removedWorktree])
    let updatedRepository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.selection = .worktree(mainWorktree.id)
    initialState.reconcileSidebarForTesting()

    initialState.sidebarItems[id: removedWorktree.id]?.lifecycle = .deleting
    initialState.sidebarItems[id: removedWorktree.id]?.lifecycle = .pending
    initialState.sidebarItems[id: removedWorktree.id]?.shouldFocusTerminal = true
    initialState.pendingWorktrees = [
      PendingWorktree(
        id: removedWorktree.id,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .choosingWorktreeName)
      )
    ]
    initialState.$sidebar.withLock { sidebar in
      sidebar.sections[repository.id] = .init(
        buckets: [.pinned: .init(items: [removedWorktree.id: .init()])]
      )
    }
    initialState.setWorktreeInfoForTesting(id: removedWorktree.id, addedLines: 1, removedLines: 2, pullRequest: nil)
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.worktrees = { _ in [mainWorktree] }
    }

    await store.send(
      .worktreeDeleted(
        removedWorktree.id,
        repositoryID: repository.id,
        selectionWasRemoved: false,
        nextSelection: nil
      )
    ) {
      $0.sidebarItems[id: removedWorktree.id]?.lifecycle = .idle
      $0.pendingWorktrees = []
      $0.repositories = [updatedRepository]
      $0.$sidebar.withLock { sidebar in
        sidebar.removeAnywhere(worktree: removedWorktree.id, in: repository.id)
      }
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.delegate.repositoriesChanged)
    await store.receive(\.reloadRepositories)
    await store.receive(\.gitEnvironmentChanged)
    await store.receive(\.repositoriesLoaded) {
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [repository.id: .finder]
    }
  }

  @Test func worktreeDeletedResetsSelectionWhenDriftedToDeletingWorktree() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: "/tmp/repo/main", name: "main", repoRoot: repoRoot)
    let removedWorktree = makeWorktree(id: "/tmp/repo/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, removedWorktree])
    let updatedRepository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.selection = .worktree(removedWorktree.id)
    initialState.reconcileSidebarForTesting()

    initialState.sidebarItems[id: removedWorktree.id]?.lifecycle = .deleting
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.worktrees = { _ in [mainWorktree] }
    }

    await store.send(
      .worktreeDeleted(
        removedWorktree.id,
        repositoryID: repository.id,
        selectionWasRemoved: false,
        nextSelection: nil
      )
    ) {
      $0.sidebarItems[id: removedWorktree.id]?.lifecycle = .idle
      $0.repositories = [updatedRepository]
      $0.selection = .worktree(mainWorktree.id)
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.delegate.repositoriesChanged)
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.reloadRepositories)
    await store.receive(\.gitEnvironmentChanged)
    await store.receive(\.repositoriesLoaded) {
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [repository.id: .finder]
    }
  }

  @Test func deleteAutoPromotionDoesNotRecordHistory() async {
    // Mirror of the archive contract for delete:
    // `worktreeDeleted` reassigns `state.selection` directly
    // (around line 2016), bypassing history.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot,
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(featureWorktree.id)
    state.sidebarSelectedWorktreeIDs = [featureWorktree.id]
    state.worktreeHistoryBackStack = [mainWorktree.id]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(
      .worktreeDeleted(
        featureWorktree.id,
        repositoryID: repository.id,
        selectionWasRemoved: true,
        nextSelection: mainWorktree.id,
      )
    )
    #expect(store.state.worktreeHistoryBackStack == [mainWorktree.id])
    #expect(store.state.worktreeHistoryForwardStack.isEmpty)
  }

  // MARK: - Failed-repo removal.

  @Test func requestRemoveFailedRepositoryShowsConfirmationAlert() async {
    let repoID = "/tmp/missing-repo"
    var state = RepositoriesFeature.State()
    state.repositoryRoots = [URL(fileURLWithPath: repoID)]
    state.loadFailuresByID = [RepositoryID(repoID): "Not found"]
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    let expectedAlert = AlertState<RepositoriesFeature.Alert> {
      TextState("Remove missing-repo?")
    } actions: {
      ButtonState(role: .destructive, action: .confirmRemoveFailedRepository(RepositoryID(repoID))) {
        TextState("Remove Repository")
      }
      ButtonState(role: .cancel) {
        TextState("Cancel")
      }
    } message: {
      TextState("Removes the repository from Supacode. Nothing on disk is changed.")
    }
    await store.send(.requestRemoveFailedRepository(RepositoryID(repoID))) {
      $0.alert = expectedAlert
    }
  }

  @Test func blockedRepoIsRemovable() async {
    // A repo added while blocked shows a warning row, but must still be
    // removable (path-based) so a mistaken add isn't a dead-end until recovery.
    let gitRoot = "/tmp/\(UUID().uuidString)-git"
    let gitID = RepositoryID(gitRoot)
    var initial = RepositoriesFeature.State()
    initial.repositoryRoots = [URL(fileURLWithPath: gitRoot)]
    initial.gitEnvironmentError = .xcodeLicenseNotAccepted
    initial.isInitialLoadComplete = true
    let savedRoots = LockIsolated<[String]>(["unset"])
    let store = TestStore(initialState: initial) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [gitRoot] }
      $0.repositoryPersistence.saveRoots = { savedRoots.setValue($0) }
      $0.repositoryPersistence.pruneRepositoryConfigs = { _ in }
      $0.gitClient.checkGitEnvironment = { .xcodeLicenseNotAccepted }
    }
    store.exhaustivity = .off

    await store.send(.removeFailedRepository(gitID))
    await store.skipReceivedActions()
    #expect(
      !store.state.repositoryRoots.contains {
        RepositoryID($0.standardizedFileURL.path(percentEncoded: false)) == gitID
      })
    #expect(!savedRoots.value.contains(gitRoot))
  }

  @Test func mixedFolderDeleteAlertOffersTrashAndSpellsOutTheRemoteDowngrade() async throws {
    // Mixed local + remote selection keeps "Delete from disk": the trash only
    // ever touches local folders, and the copy states the remote downgrade.
    let folderRoot = "/tmp/mixed-alert-local"
    let folderURL = URL(fileURLWithPath: folderRoot)
    let localWorktree = Worktree(
      id: Repository.folderWorktreeID(for: folderURL),
      kind: .folder,
      name: Repository.name(for: folderURL),
      detail: "",
      workingDirectory: folderURL,
      repositoryRootURL: folderURL
    )
    let localFolder = Repository(
      id: RepositoryID(folderRoot),
      rootURL: folderURL,
      name: Repository.name(for: folderURL),
      worktrees: IdentifiedArray(uniqueElements: [localWorktree]),
      isGitRepository: false
    )
    let host = RemoteHost(alias: "devbox")
    let remoteFolder = RepositoriesFeature.remoteFolderRepository(host: host, remotePath: "/home/me/notes")
    let remoteRowID = try #require(remoteFolder.folderRowID)

    var state = RepositoriesFeature.State()
    state.repositories = [localFolder, remoteFolder]
    state.repositoryRoots = [folderURL]
    state.isInitialLoadComplete = true
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    let targets = [
      RepositoriesFeature.DeleteWorktreeTarget(worktreeID: localWorktree.id, repositoryID: localFolder.id),
      RepositoriesFeature.DeleteWorktreeTarget(worktreeID: remoteRowID, repositoryID: remoteFolder.id),
    ]
    await store.send(.requestDeleteSidebarItems(targets)) {
      $0.alert = AlertState {
        TextState("Remove 2 folders?")
      } actions: {
        ButtonState(
          action: .confirmDeleteSidebarItems(targets, disposition: .folderUnlink)
        ) {
          TextState("Remove from Supacode")
        }
        ButtonState(
          role: .destructive,
          action: .confirmDeleteSidebarItems(targets, disposition: .folderTrash)
        ) {
          TextState("Delete from disk")
        }
        ButtonState(role: .cancel) {
          TextState("Cancel")
        }
      } message: {
        TextState(
          "Remove mixed-alert-local, notes? Choose \"Remove from Supacode\" to stop "
            + "managing the folders (they stay on disk)"
            + ", or \"Delete from disk\" to move the local folder to the Trash "
            + "(remote folders are only removed from Supacode)."
        )
      }
    }
  }

  @Test func remoteOnlyFolderDeleteAlertOmitsTheTrashOption() async throws {
    // An all-remote selection has nothing the local trash could touch, so the
    // destructive option disappears entirely.
    let host = RemoteHost(alias: "devbox")
    let remoteFolder = RepositoriesFeature.remoteFolderRepository(host: host, remotePath: "/home/me/notes")
    let remoteRowID = try #require(remoteFolder.folderRowID)

    var state = RepositoriesFeature.State()
    state.repositories = [remoteFolder]
    state.isInitialLoadComplete = true
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    let target = RepositoriesFeature.DeleteWorktreeTarget(worktreeID: remoteRowID, repositoryID: remoteFolder.id)
    await store.send(.requestDeleteSidebarItems([target])) {
      $0.alert = AlertState {
        TextState("Remove folder?")
      } actions: {
        ButtonState(
          action: .confirmDeleteSidebarItems([target], disposition: .folderUnlink)
        ) {
          TextState("Remove from Supacode")
        }
        ButtonState(role: .cancel) {
          TextState("Cancel")
        }
      } message: {
        TextState("Remove notes? This stops managing the folder (it stays on disk).")
      }
    }
  }

  @Test func requestDeleteSidebarItemForFolderSkipsMainWorktreeLockAndRoutesToRepositoryRemoved() async {
    // Folders pipe their "Delete Folder…" context-menu action
    // through `.requestDeleteSidebarItems` using the synthetic main
    // worktree. The usual main-worktree lock would normally refuse
    // it, but the reducer is expected to recognize folder repos and
    // proceed, show a folder-flavored alert, and on confirm route
    // into `.deleteSidebarItemConfirmed` → `.repositoryRemovalCompleted`
    // → `.repositoriesRemoved` (no git `removeWorktree` since there
    // is none).
    let folderRoot = "/tmp/\(UUID().uuidString)-folder"
    let folderURL = URL(fileURLWithPath: folderRoot)
    let folderWorktree = Worktree(
      id: Repository.folderWorktreeID(for: folderURL),
      kind: .folder,
      name: Repository.name(for: folderURL),
      detail: "",
      workingDirectory: folderURL,
      repositoryRootURL: folderURL
    )
    let folderRepo = Repository(
      id: RepositoryID(folderRoot),
      rootURL: folderURL,
      name: Repository.name(for: folderURL),
      worktrees: IdentifiedArray(uniqueElements: [folderWorktree]),
      isGitRepository: false
    )

    var state = RepositoriesFeature.State()
    state.repositories = [folderRepo]
    state.repositoryRoots = [folderURL]
    state.isInitialLoadComplete = true

    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [folderRoot] }
      $0.repositoryPersistence.saveRoots = { _ in }
      $0.gitClient.isGitRepository = { _ in false }
      $0.gitClient.worktrees = { _ in [] }
      $0.uuid = .incrementing
    }

    let folderTarget = RepositoriesFeature.DeleteWorktreeTarget(
      worktreeID: folderWorktree.id, repositoryID: folderRepo.id)
    await store.send(.requestDeleteSidebarItems([folderTarget])) {
      $0.alert = AlertState {
        TextState("Remove folder?")
      } actions: {
        ButtonState(
          action: .confirmDeleteSidebarItems([folderTarget], disposition: .folderUnlink)
        ) {
          TextState("Remove from Supacode")
        }
        ButtonState(
          role: .destructive,
          action: .confirmDeleteSidebarItems([folderTarget], disposition: .folderTrash)
        ) {
          TextState("Delete from disk")
        }
        ButtonState(role: .cancel) {
          TextState("Cancel")
        }
      } message: {
        TextState(
          "Remove \(folderWorktree.name)? Choose \"Remove from Supacode\" to stop "
            + "managing the folder (it stays on disk)"
            + ", or \"Delete from disk\" to move the folder to the Trash."
        )
      }
    }

    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(
      .alert(.presented(.confirmDeleteSidebarItems([folderTarget], disposition: .folderUnlink)))
    )
    // The plural confirm handler sets up the batch, fans into
    // `.deleteSidebarItemConfirmed`, the per-target completion
    // drains into `.repositoryRemovalCompleted`, and the batch
    // terminal `.repositoriesRemoved([id])` does the one-shot
    // cleanup. Assert the key delegate hops so future regressions
    // that skip them don't silently pass, then drain the rest.
    await store.receive(\.repositoriesRemoved)
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.skipReceivedActions()
    #expect(store.state.repositories.isEmpty)
    #expect(store.state.removingRepositoryIDs[folderRepo.id] == nil)
  }

  @Test func requestDeleteRepositoryForFolderConfirmsAndRemovesRoot() async {
    // Legacy path: `.requestDeleteRepository` also works for folders
    // (it just skips the blocking-script branch; no worktrees to
    // archive either), but the primary UI surface uses the
    // `.requestDeleteSidebarItems` path tested above.
    let folderRoot = "/tmp/\(UUID().uuidString)-folder"
    let folderURL = URL(fileURLWithPath: folderRoot)
    let folderWorktree = Worktree(
      id: Repository.folderWorktreeID(for: folderURL),
      kind: .folder,
      name: Repository.name(for: folderURL),
      detail: "",
      workingDirectory: folderURL,
      repositoryRootURL: folderURL
    )
    let folderRepo = Repository(
      id: RepositoryID(folderRoot),
      rootURL: folderURL,
      name: Repository.name(for: folderURL),
      worktrees: IdentifiedArray(uniqueElements: [folderWorktree]),
      isGitRepository: false
    )

    var state = RepositoriesFeature.State()
    state.repositories = [folderRepo]
    state.repositoryRoots = [folderURL]
    state.isInitialLoadComplete = true

    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [folderRoot] }
      $0.repositoryPersistence.saveRoots = { _ in }
      $0.gitClient.isGitRepository = { _ in false }
      $0.gitClient.worktrees = { _ in [] }
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.requestDeleteRepository(folderRepo.id))
    #expect(store.state.alert != nil)
    await store.send(.alert(.presented(.confirmDeleteRepository(folderRepo.id))))
    // Section-level remove flows through batch-of-1:
    // .confirmDeleteRepository → .repositoryRemovalCompleted (success)
    // → .repositoriesRemoved([id]) → reconciliation. Assert the
    // terminal + delegate fan-out so drops don't go unnoticed.
    await store.receive(\.repositoryRemovalCompleted)
    await store.receive(\.repositoriesRemoved)
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.skipReceivedActions()
    #expect(store.state.repositories.isEmpty)
    #expect(store.state.removingRepositoryIDs[folderRepo.id] == nil)
  }

  @Test func deleteSidebarItemConfirmedRunsBlockingDeleteScriptForFolder() async {
    // When a delete script is defined, folder deletion piggy-backs on
    // the worktree-delete blocking-script pipeline: the reducer marks
    // the folder as "removing", delegates the script run, and only
    // signals `.repositoryRemovalCompleted` (drained by the batch
    // aggregator into a single `.repositoriesRemoved`) after
    // `.deleteScriptCompleted` reports exit 0 — so the folder stays
    // visible with a progress indicator while the script runs and
    // `gitClient.removeWorktree` is never called.
    let folderRoot = "/tmp/\(UUID().uuidString)-folder"
    let folderURL = URL(fileURLWithPath: folderRoot)
    let folderWorktree = Worktree(
      id: Repository.folderWorktreeID(for: folderURL),
      kind: .folder,
      name: Repository.name(for: folderURL),
      detail: "",
      workingDirectory: folderURL,
      repositoryRootURL: folderURL
    )
    let folderRepo = Repository(
      id: RepositoryID(folderRoot),
      rootURL: folderURL,
      name: Repository.name(for: folderURL),
      worktrees: IdentifiedArray(uniqueElements: [folderWorktree]),
      isGitRepository: false
    )

    var state = RepositoriesFeature.State()
    state.repositories = [folderRepo]
    state.repositoryRoots = [folderURL]
    state.isInitialLoadComplete = true
    @Shared(.repositorySettings(folderURL)) var repositorySettings
    $repositorySettings.withLock { $0.deleteScript = "echo goodbye" }
    defer { $repositorySettings.withLock { $0.deleteScript = "" } }

    // Intent + batch are normally recorded by the alert handler
    // before `.deleteSidebarItemConfirmed` runs — seed them here
    // since the test dispatches the action directly.
    state.seedRemovalBatch(pending: [folderRepo.id: .folderUnlink])

    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [folderRoot] }
      $0.repositoryPersistence.saveRoots = { _ in }
      $0.gitClient.isGitRepository = { _ in false }
      $0.gitClient.worktrees = { _ in [] }
      $0.gitClient.removeWorktree = { _, _ in
        Issue.record("removeWorktree must not be called for a folder repository")
        return folderURL
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.deleteSidebarItemConfirmed(folderWorktree.id, folderRepo.id))
    await store.skipReceivedActions()
    await store.send(
      .deleteScriptCompleted(worktreeID: folderWorktree.id, exitCode: 0, tabId: nil)
    )
    await store.skipReceivedActions()
    #expect(store.state.repositories.isEmpty)
    #expect(store.state.removingRepositoryIDs[folderRepo.id] == nil)
  }

  @Test func folderDeleteScriptRunningKeepsRowClickableWithTerminalIndicator() {
    // While a folder's delete script is running, the sidebar row
    // must stay clickable (so the user can view the script output)
    // and show the terminal-backed deleting status — matching the
    // regular worktree delete flow. `removingRepositoryIDs` is set
    // upfront to carry folder intent, so the status + removing
    // checks must give the terminal indicator priority.
    let folderRoot = "/tmp/\(UUID().uuidString)-folder"
    let folderURL = URL(fileURLWithPath: folderRoot)
    let folderWorktree = Worktree(
      id: Repository.folderWorktreeID(for: folderURL),
      kind: .folder,
      name: Repository.name(for: folderURL),
      detail: "",
      workingDirectory: folderURL,
      repositoryRootURL: folderURL
    )
    let folderRepo = Repository(
      id: RepositoryID(folderRoot),
      rootURL: folderURL,
      name: Repository.name(for: folderURL),
      worktrees: IdentifiedArray(uniqueElements: [folderWorktree]),
      isGitRepository: false
    )

    var state = RepositoriesFeature.State()
    state.repositories = [folderRepo]
    state.repositoryRoots = [folderURL]
    state.isInitialLoadComplete = true
    state.seedRemovalBatch(pending: [folderRepo.id: .folderUnlink])
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: folderWorktree.id]?.lifecycle = .deletingScript

    #expect(state.isRemovingRepository(folderRepo) == false)
    let row = state.sidebarItems[id: folderWorktree.id]
    #expect(row?.lifecycle == .deletingScript)
    #expect(row?.kind == .folder)
  }

  @Test func remoteFolderDeleteScriptRunningKeepsRowClickable() throws {
    // The remote folder row is host-keyed, so `isRemovingRepository` must
    // resolve it via `folderRowID` for the deleting-script exception to apply.
    let host = RemoteHost(alias: "devbox")
    let folderRepo = RepositoriesFeature.remoteFolderRepository(host: host, remotePath: "/home/me/notes")
    let folderRowID = try #require(folderRepo.folderRowID)

    var state = RepositoriesFeature.State()
    state.repositories = [folderRepo]
    state.isInitialLoadComplete = true
    state.seedRemovalBatch(pending: [folderRepo.id: .folderUnlink])
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: folderRowID]?.lifecycle = .deletingScript

    #expect(state.isRemovingRepository(folderRepo) == false)
  }

  @Test func deleteWorktreeScriptFailureForFolderClearsRemovingState() async {
    // Script failure during folder deletion surfaces the standard
    // alert AND rolls back `removingRepositoryIDs` so the sidebar
    // row returns to its normal enabled state. The folder must stay
    // in `state.repositories` — nothing is removed.
    let folderRoot = "/tmp/\(UUID().uuidString)-folder"
    let folderURL = URL(fileURLWithPath: folderRoot)
    let folderWorktree = Worktree(
      id: Repository.folderWorktreeID(for: folderURL),
      kind: .folder,
      name: Repository.name(for: folderURL),
      detail: "",
      workingDirectory: folderURL,
      repositoryRootURL: folderURL
    )
    let folderRepo = Repository(
      id: RepositoryID(folderRoot),
      rootURL: folderURL,
      name: Repository.name(for: folderURL),
      worktrees: IdentifiedArray(uniqueElements: [folderWorktree]),
      isGitRepository: false
    )

    var state = RepositoriesFeature.State()
    state.repositories = [folderRepo]
    state.repositoryRoots = [folderURL]
    state.isInitialLoadComplete = true
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: folderWorktree.id]?.lifecycle = .deletingScript
    state.seedRemovalBatch(pending: [folderRepo.id: .folderUnlink])

    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(
      .deleteScriptCompleted(worktreeID: folderWorktree.id, exitCode: 2, tabId: nil)
    )
    await store.skipReceivedActions()
    // Alert is shown for the failure; batch drains without firing a
    // `.repositoriesRemoved` because there were no successes.
    #expect(store.state.alert != nil)
    #expect(store.state.removingRepositoryIDs[folderRepo.id] == nil)
    #expect((store.state.sidebarItems[id: folderWorktree.id]?.lifecycle ?? .idle) == .idle)
    #expect(store.state.repositories.count == 1)
    #expect(store.state.activeRemovalBatches.isEmpty)
  }

  @Test func deleteScriptCompletedForFolderKindFlipShowsErrorAndStops() async {
    // If a `git init` flips the classification between the alert
    // confirmation and the delete-script completion, the handler
    // surfaces an explicit error and aborts — safer than silently
    // trashing the directory or running `gitClient.removeWorktree`.
    let folderRoot = "/tmp/\(UUID().uuidString)-folder"
    let folderURL = URL(fileURLWithPath: folderRoot)
    let folderWorktree = Worktree(
      id: Repository.folderWorktreeID(for: folderURL),
      kind: .folder,
      name: Repository.name(for: folderURL),
      detail: "",
      workingDirectory: folderURL,
      repositoryRootURL: folderURL
    )
    let flippedRepo = Repository(
      id: RepositoryID(folderRoot),
      rootURL: folderURL,
      name: Repository.name(for: folderURL),
      worktrees: IdentifiedArray(uniqueElements: [folderWorktree]),
      isGitRepository: true
    )

    var state = RepositoriesFeature.State()
    state.repositories = [flippedRepo]
    state.repositoryRoots = [folderURL]
    state.isInitialLoadComplete = true
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: folderWorktree.id]?.lifecycle = .deletingScript
    state.seedRemovalBatch(pending: [flippedRepo.id: .folderTrash])

    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.removeWorktree = { _, _ in
        Issue.record("removeWorktree must not run on kind-flip abort")
        return folderURL
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(
      .deleteScriptCompleted(worktreeID: folderWorktree.id, exitCode: 0, tabId: nil)
    )
    await store.skipReceivedActions()
    // Kind flip aborts the removal; the folder stays in state and
    // the alert explains the decision.
    #expect(store.state.alert != nil)
    #expect(store.state.removingRepositoryIDs[flippedRepo.id] == nil)
    #expect(store.state.repositories.count == 1)
  }

  @Test func deleteScriptCancellationForFolderClearsRemovingState() async {
    // Cancelling the delete-script tab (exitCode: nil) must also
    // release `removingRepositoryIDs` — otherwise the folder row
    // stays visually "removing" forever.
    let folderRoot = "/tmp/\(UUID().uuidString)-folder"
    let folderURL = URL(fileURLWithPath: folderRoot)
    let folderWorktree = Worktree(
      id: Repository.folderWorktreeID(for: folderURL),
      kind: .folder,
      name: Repository.name(for: folderURL),
      detail: "",
      workingDirectory: folderURL,
      repositoryRootURL: folderURL
    )
    let folderRepo = Repository(
      id: RepositoryID(folderRoot),
      rootURL: folderURL,
      name: Repository.name(for: folderURL),
      worktrees: IdentifiedArray(uniqueElements: [folderWorktree]),
      isGitRepository: false
    )

    var state = RepositoriesFeature.State()
    state.repositories = [folderRepo]
    state.repositoryRoots = [folderURL]
    state.isInitialLoadComplete = true
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: folderWorktree.id]?.lifecycle = .deletingScript
    state.seedRemovalBatch(pending: [folderRepo.id: .folderUnlink])

    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(
      .deleteScriptCompleted(worktreeID: folderWorktree.id, exitCode: nil, tabId: nil)
    )
    await store.skipReceivedActions()
    #expect((store.state.sidebarItems[id: folderWorktree.id]?.lifecycle ?? .idle) == .idle)
    #expect(store.state.removingRepositoryIDs[folderRepo.id] == nil)
    #expect(store.state.repositories.count == 1)
  }

  @Test func confirmDeleteSidebarItemDeleteActionTrashesFolderAfterRemoval() async throws {
    // `.confirmDeleteSidebarItems([folder target], disposition: .folderTrash)`
    // records the `.folderTrash` intent and forwards to
    // `.deleteSidebarItemConfirmed`. On an empty delete script the
    // flow finishes by moving the directory to the Trash (via
    // `FileManager.trashItem`) and then signaling
    // `.repositoryRemovalCompleted`, which the batch aggregator
    // drains into `.repositoriesRemoved`.
    let tempDir = FileManager.default.temporaryDirectory
      .appending(path: "supa-\(UUID().uuidString)-folder", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let standardized = tempDir.standardizedFileURL
    let rootID = standardized.path(percentEncoded: false)
    let folderWorktree = Worktree(
      id: Repository.folderWorktreeID(for: standardized),
      kind: .folder,
      name: Repository.name(for: standardized),
      detail: "",
      workingDirectory: standardized,
      repositoryRootURL: standardized
    )
    let folderRepo = Repository(
      id: RepositoryID(rootID),
      rootURL: standardized,
      name: Repository.name(for: standardized),
      worktrees: IdentifiedArray(uniqueElements: [folderWorktree]),
      isGitRepository: false
    )

    var state = RepositoriesFeature.State()
    state.repositories = [folderRepo]
    state.repositoryRoots = [standardized]
    state.isInitialLoadComplete = true
    let folderTarget = RepositoriesFeature.DeleteWorktreeTarget(
      worktreeID: folderWorktree.id, repositoryID: folderRepo.id)
    state.alert = AlertState {
      TextState("Remove folder?")
    } actions: {
      ButtonState(
        action: .confirmDeleteSidebarItems([folderTarget], disposition: .folderUnlink)
      ) {
        TextState("Remove from Supacode")
      }
      ButtonState(
        role: .destructive,
        action: .confirmDeleteSidebarItems([folderTarget], disposition: .folderTrash)
      ) {
        TextState("Delete from disk")
      }
      ButtonState(role: .cancel) {
        TextState("Cancel")
      }
    } message: {
      TextState("Remove \(folderWorktree.name)?")
    }

    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [] }
      $0.repositoryPersistence.saveRoots = { _ in }
      $0.gitClient.isGitRepository = { _ in false }
      $0.gitClient.worktrees = { _ in [] }
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(
      .alert(.presented(.confirmDeleteSidebarItems([folderTarget], disposition: .folderTrash)))
    )
    await store.skipReceivedActions()

    // The trash effect ran and moved the directory away (or logged
    // a warning if trashItem refused). Either way the folder must no
    // longer live at its original path.
    #expect(!FileManager.default.fileExists(atPath: standardized.path(percentEncoded: false)))
  }

  @Test func folderTrashFailureSurfacesAlertAndKeepsRepo() async {
    // F2: `folderRemovalEffect` used to always dispatch
    // `succeeded: true` on `FileManager.trashItem` failure, silently
    // making the folder disappear from Supacode even though its
    // on-disk contents stayed put. Fix dispatches `succeeded: false`
    // AND surfaces a "Delete from disk failed" alert so the user
    // knows what happened.
    let missingRoot = "/tmp/supacode-missing-\(UUID().uuidString)"
    let missingURL = URL(fileURLWithPath: missingRoot)
    let rootID = missingURL.standardizedFileURL.path(percentEncoded: false)
    let folderWorktree = Worktree(
      id: Repository.folderWorktreeID(for: missingURL),
      kind: .folder,
      name: Repository.name(for: missingURL), detail: "",
      workingDirectory: missingURL, repositoryRootURL: missingURL
    )
    let folderRepo = Repository(
      id: RepositoryID(rootID), rootURL: missingURL, name: Repository.name(for: missingURL),
      worktrees: IdentifiedArray(uniqueElements: [folderWorktree]),
      isGitRepository: false
    )

    var state = RepositoriesFeature.State()
    state.repositories = [folderRepo]
    state.repositoryRoots = [missingURL]
    state.isInitialLoadComplete = true
    let folderTarget = RepositoriesFeature.DeleteWorktreeTarget(
      worktreeID: folderWorktree.id, repositoryID: folderRepo.id)

    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [] }
      $0.repositoryPersistence.saveRoots = { _ in }
      $0.gitClient.isGitRepository = { _ in false }
      $0.gitClient.worktrees = { _ in [] }
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(
      .alert(.presented(.confirmDeleteSidebarItems([folderTarget], disposition: .folderTrash)))
    )
    await store.skipReceivedActions()

    #expect(store.state.alert != nil, "trash failure must surface an alert")
    #expect(
      store.state.repositories.contains(where: { $0.id == folderRepo.id }),
      "folder must remain in state when trash fails"
    )
    #expect(
      store.state.removingRepositoryIDs[folderRepo.id] == nil,
      "removing indicator must clear on failure"
    )
    // Regression: trash failure used to leave `deletingWorktreeIDs`
    // populated (seeded by the empty-script folder branch), so the
    // sidebar row rendered `.deleting(inTerminal: false)` forever.
    // The failure path now clears per-worktree trackers too.
    #expect(
      store.state.sidebarItems[id: folderWorktree.id]?.lifecycle != .deleting,
      "deletingWorktreeIDs must clear on trash failure"
    )
    #expect(
      store.state.sidebarItems[id: folderWorktree.id]?.lifecycle != .deletingScript,
      "deleteScriptWorktreeIDs must clear on trash failure"
    )
    #expect(store.state.activeRemovalBatches.isEmpty)
  }

  @Test func bulkFolderTrashFailuresCoalesceIntoSingleAlert() async {
    // C3 regression: parallel per-target `FileManager.trashItem`
    // failures used to each fire `.presentAlert` and clobber
    // `state.alert` in a last-write-wins race. The batch aggregator
    // now collects per-target `failureMessage`s and surfaces one
    // consolidated alert naming every failed folder when the batch
    // drains.
    let rootA = "/tmp/missing-trash-\(UUID().uuidString)-a"
    let rootB = "/tmp/missing-trash-\(UUID().uuidString)-b"
    let urlA = URL(fileURLWithPath: rootA)
    let urlB = URL(fileURLWithPath: rootB)
    func makeFolderRepo(url: URL, id: String) -> (Worktree, Repository) {
      let worktree = Worktree(
        id: Repository.folderWorktreeID(for: url),
        kind: .folder,
        name: Repository.name(for: url), detail: "",
        workingDirectory: url, repositoryRootURL: url
      )
      let repo = Repository(
        id: RepositoryID(id), rootURL: url, name: Repository.name(for: url),
        worktrees: IdentifiedArray(uniqueElements: [worktree]),
        isGitRepository: false
      )
      return (worktree, repo)
    }
    let (worktreeA, folderA) = makeFolderRepo(url: urlA, id: rootA)
    let (worktreeB, folderB) = makeFolderRepo(url: urlB, id: rootB)

    var state = RepositoriesFeature.State()
    state.repositories = [folderA, folderB]
    state.repositoryRoots = [urlA, urlB]
    state.isInitialLoadComplete = true

    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [] }
      $0.repositoryPersistence.saveRoots = { _ in }
      $0.repositoryPersistence.pruneRepositoryConfigs = { _ in }
      $0.gitClient.isGitRepository = { _ in false }
      $0.gitClient.worktrees = { _ in [] }
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    let targets = [
      RepositoriesFeature.DeleteWorktreeTarget(worktreeID: worktreeA.id, repositoryID: folderA.id),
      RepositoriesFeature.DeleteWorktreeTarget(worktreeID: worktreeB.id, repositoryID: folderB.id),
    ]
    await store.send(
      .alert(.presented(.confirmDeleteSidebarItems(targets, disposition: .folderTrash)))
    )
    await store.skipReceivedActions()

    // Both folders stay (trash failed), and the alert mentions BOTH
    // folder names — not just the last one.
    #expect(store.state.repositories.count == 2)
    #expect(store.state.activeRemovalBatches.isEmpty)
    #expect(store.state.removingRepositoryIDs.isEmpty)
    guard let alert = store.state.alert else {
      Issue.record("Expected consolidated trash-failure alert")
      return
    }
    let titleText = String(describing: alert.title)
    let messageText = String(describing: alert.message ?? TextState(""))
    #expect(titleText.contains("Delete from disk failed"))
    #expect(
      messageText.contains(folderA.name) && messageText.contains(folderB.name),
      "consolidated alert must name every failed folder (both \(folderA.name) and \(folderB.name))"
    )
  }

  @Test func deleteSidebarItemConfirmedDoesNotClobberTerminalAlert() async {
    // Pass-3 F1 regression: `.deleteSidebarItemConfirmed` used to
    // unconditionally clear `state.alert`. The alert-confirm path
    // already clears the alert at `.confirmDeleteSidebarItems`
    // entry, so the only effect of the second clear was to wipe
    // unrelated alerts dispatched programmatically (e.g., the
    // consolidated trash-failure alert set by the batch aggregator
    // just before the auto-delete sweep fires
    // `.deleteSidebarItemConfirmed` for an expired archived git
    // worktree).
    let gitRoot = "/tmp/alert-clobber-\(UUID().uuidString)-repo"
    let gitURL = URL(fileURLWithPath: gitRoot)
    let worktree = Worktree(
      id: WorktreeID("\(gitRoot)/wt-1"),
      name: "wt-1",
      detail: "",
      workingDirectory: URL(fileURLWithPath: "\(gitRoot)/wt-1"),
      repositoryRootURL: gitURL
    )
    let mainWorktree = Worktree(
      id: WorktreeID(gitRoot),
      name: "repo",
      detail: "",
      workingDirectory: gitURL,
      repositoryRootURL: gitURL
    )
    let gitRepo = Repository(
      id: RepositoryID(gitRoot), rootURL: gitURL, name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [mainWorktree, worktree]),
      isGitRepository: true
    )

    let sentinelAlert = AlertState<RepositoriesFeature.Alert> {
      TextState("Do not wipe me")
    } actions: {
      ButtonState(role: .cancel) { TextState("OK") }
    } message: {
      TextState("Terminal failure alert from the aggregator.")
    }
    var state = RepositoriesFeature.State()
    state.repositories = [gitRepo]
    state.repositoryRoots = [gitURL]
    state.isInitialLoadComplete = true
    state.alert = sentinelAlert

    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [gitRoot] }
      $0.repositoryPersistence.saveRoots = { _ in }
      $0.repositoryPersistence.pruneRepositoryConfigs = { _ in }
      $0.gitClient.isGitRepository = { _ in true }
      $0.gitClient.worktrees = { _ in [] }
      $0.gitClient.removeWorktree = { _, _ in
        URL(fileURLWithPath: "\(gitRoot)/wt-1")
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    // Programmatic `.deleteSidebarItemConfirmed` — the code path
    // that `.autoDeleteExpiredArchivedWorktrees` uses.
    await store.send(.deleteSidebarItemConfirmed(worktree.id, gitRepo.id))
    await store.skipReceivedActions()

    #expect(
      store.state.alert == sentinelAlert,
      "terminal alerts must survive a programmatic .deleteSidebarItemConfirmed"
    )
  }

  @Test func deleteScriptCompletedDrainsBatchWhenOwningRepoVanished() async {
    // C4 regression: if the owning repo got pruned from
    // `state.repositories` between confirmation and script
    // completion (concurrent reload, `.removeFailedRepository`,
    // file-system observer race, etc.), the exit=0 branch used to
    // fall into the generic "Delete failed / not found" alert and
    // return `.none` — leaving the `removingRepositoryIDs` record
    // and `activeRemovalBatches` entry orphaned, so sibling folders
    // in the same batch hung forever.
    //
    // Reproduces by seeding the batch + record but NOT adding the
    // repo to `state.repositories`, then firing exit=0.
    let folderRoot = "/tmp/vanished-\(UUID().uuidString)-folder"
    let folderURL = URL(fileURLWithPath: folderRoot)
    let folderWorktreeID = Repository.folderWorktreeID(for: folderURL)

    var state = RepositoriesFeature.State()
    // Intentionally empty — simulating the repo vanishing mid-script.
    state.repositories = []
    state.repositoryRoots = []
    state.isInitialLoadComplete = true
    // The row is orphaned (no live repository), but still alive at
    // `.deletingScript` because the script was already in flight before the
    // repo vanished. Construct it directly so the guard in the action handler
    // sees an in-flight row to drain.
    state.sidebarItems.append(
      SidebarItemFeature.State(
        id: folderWorktreeID,
        repositoryID: RepositoryID(folderRoot),
        kind: .folder,
        name: "vanished",
        branchName: "vanished",
        subtitle: nil,
        workingDirectory: folderURL,
        repositoryAccent: nil,
        isMainWorktree: true,
        isPinned: false,
        hasMergedBadge: false
      )
    )
    state.sidebarItems[id: folderWorktreeID]?.lifecycle = .deletingScript
    let batchID = state.seedRemovalBatch(pending: [RepositoryID(folderRoot): .folderUnlink])

    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [] }
      $0.repositoryPersistence.saveRoots = { _ in }
      $0.repositoryPersistence.pruneRepositoryConfigs = { _ in }
      $0.gitClient.isGitRepository = { _ in false }
      $0.gitClient.worktrees = { _ in [] }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(
      .deleteScriptCompleted(worktreeID: folderWorktreeID, exitCode: 0, tabId: nil)
    )
    await store.skipReceivedActions()

    #expect(
      store.state.removingRepositoryIDs[RepositoryID(folderRoot)] == nil,
      "record must drain even when owning repo vanished mid-script"
    )
    #expect(
      store.state.activeRemovalBatches[batchID] == nil,
      "batch must drain (succeeded:false) so sibling targets don't hang"
    )
    #expect(store.state.sidebarItems[id: folderWorktreeID]?.lifecycle != .deletingScript)
  }

  @Test func bulkFolderUnlinkTerminatesWithEmptyState() async {
    // Regression: per-target `.repositoryRemoved` chaining used to
    // race `cancelInFlight: true` on the persistence save, leaving
    // only the first folder actually removed. The batch aggregator
    // now fires one terminal `.repositoriesRemoved([ids])` after
    // every target signals completion — bulk unlink must end with
    // `state.repositories.isEmpty` and the batch drained.
    let rootA = "/tmp/\(UUID().uuidString)-folder-a"
    let rootB = "/tmp/\(UUID().uuidString)-folder-b"
    let rootC = "/tmp/\(UUID().uuidString)-folder-c"
    let urlA = URL(fileURLWithPath: rootA)
    let urlB = URL(fileURLWithPath: rootB)
    let urlC = URL(fileURLWithPath: rootC)
    func makeFolderRepo(url: URL, id: String) -> (Worktree, Repository) {
      let worktree = Worktree(
        id: Repository.folderWorktreeID(for: url),
        kind: .folder,
        name: Repository.name(for: url),
        detail: "",
        workingDirectory: url,
        repositoryRootURL: url
      )
      let repo = Repository(
        id: RepositoryID(id), rootURL: url, name: Repository.name(for: url),
        worktrees: IdentifiedArray(uniqueElements: [worktree]), isGitRepository: false)
      return (worktree, repo)
    }
    let (worktreeA, folderA) = makeFolderRepo(url: urlA, id: rootA)
    let (worktreeB, folderB) = makeFolderRepo(url: urlB, id: rootB)
    let (worktreeC, folderC) = makeFolderRepo(url: urlC, id: rootC)

    var state = RepositoriesFeature.State()
    state.repositories = [folderA, folderB, folderC]
    state.repositoryRoots = [urlA, urlB, urlC]
    state.isInitialLoadComplete = true

    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [] }
      $0.repositoryPersistence.saveRoots = { _ in }
      $0.gitClient.isGitRepository = { _ in false }
      $0.gitClient.worktrees = { _ in [] }
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    let targets = [
      RepositoriesFeature.DeleteWorktreeTarget(worktreeID: worktreeA.id, repositoryID: folderA.id),
      RepositoriesFeature.DeleteWorktreeTarget(worktreeID: worktreeB.id, repositoryID: folderB.id),
      RepositoriesFeature.DeleteWorktreeTarget(worktreeID: worktreeC.id, repositoryID: folderC.id),
    ]
    await store.send(
      .alert(.presented(.confirmDeleteSidebarItems(targets, disposition: .folderUnlink)))
    )
    await store.skipReceivedActions()

    #expect(store.state.repositories.isEmpty)
    #expect(store.state.repositoryRoots.isEmpty)
    #expect(store.state.removingRepositoryIDs.isEmpty)
    #expect(store.state.activeRemovalBatches.isEmpty)
  }

  @Test func folderRemovalPrunesRootsAndConfigsFromSettings() async {
    // Regression: the `.repositoriesRemoved` terminal must write the
    // pruned list to `settings.json` AND drop the per-repo config
    // entry from `settingsFile.repositories`. The latter half used
    // to leak forever — users who added and removed folders for
    // testing saw stale entries pile up in the JSON.
    let rootA = "/tmp/\(UUID().uuidString)-folder-a"
    let rootB = "/tmp/\(UUID().uuidString)-folder-b"
    let urlA = URL(fileURLWithPath: rootA).standardizedFileURL
    let urlB = URL(fileURLWithPath: rootB).standardizedFileURL
    let idA = urlA.path(percentEncoded: false)
    let idB = urlB.path(percentEncoded: false)
    let worktreeA = Worktree(
      id: Repository.folderWorktreeID(for: urlA),
      kind: .folder,
      name: Repository.name(for: urlA), detail: "",
      workingDirectory: urlA, repositoryRootURL: urlA
    )
    let folderA = Repository(
      id: RepositoryID(idA), rootURL: urlA, name: Repository.name(for: urlA),
      worktrees: IdentifiedArray(uniqueElements: [worktreeA]),
      isGitRepository: false
    )
    let worktreeB = Worktree(
      id: Repository.folderWorktreeID(for: urlB),
      kind: .folder,
      name: Repository.name(for: urlB), detail: "",
      workingDirectory: urlB, repositoryRootURL: urlB
    )
    let folderB = Repository(
      id: RepositoryID(idB), rootURL: urlB, name: Repository.name(for: urlB),
      worktrees: IdentifiedArray(uniqueElements: [worktreeB]),
      isGitRepository: false
    )

    var state = RepositoriesFeature.State()
    state.repositories = [folderA, folderB]
    state.repositoryRoots = [urlA, urlB]
    state.isInitialLoadComplete = true

    let savedPaths = LockIsolated<[[String]]>([])
    let prunedIDs = LockIsolated<[[String]]>([])
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [idA, idB] }
      $0.repositoryPersistence.saveRoots = { paths in
        savedPaths.withValue { $0.append(paths) }
      }
      $0.repositoryPersistence.pruneRepositoryConfigs = { ids in
        prunedIDs.withValue { $0.append(ids) }
      }
      $0.gitClient.isGitRepository = { _ in false }
      $0.gitClient.worktrees = { _ in [] }
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    let targetA = RepositoriesFeature.DeleteWorktreeTarget(
      worktreeID: worktreeA.id, repositoryID: folderA.id)
    await store.send(
      .alert(.presented(.confirmDeleteSidebarItems([targetA], disposition: .folderUnlink)))
    )
    await store.skipReceivedActions()

    #expect(savedPaths.value.last == [idB], "saveRoots must persist the pruned root list")
    #expect(
      prunedIDs.value.flatMap { $0 } == [idA],
      "pruneRepositoryConfigs must drop the removed repo's config entry"
    )
    #expect(store.state.repositories.map(\.id) == [RepositoryID(idB)])
    #expect(store.state.repositoryRoots.map { $0.path(percentEncoded: false) } == [idB])
  }

  @Test func requestDeleteSidebarItemsShowsFolderAlertAndFanOutsForAllFolderBulk() async {
    // `.requestDeleteSidebarItems` is the single entry point for bulk
    // remove — it uses the target repos' kind as a discriminator to
    // decide whether to show the worktree-style alert or the
    // folder-style 3-button alert. All-folder bulk confirms fan out
    // through `.deleteSidebarItemConfirmed` so each folder reuses the
    // single-folder delete-script pipeline.
    let rootA = "/tmp/\(UUID().uuidString)-folder-a"
    let rootB = "/tmp/\(UUID().uuidString)-folder-b"
    let urlA = URL(fileURLWithPath: rootA)
    let urlB = URL(fileURLWithPath: rootB)
    let worktreeA = Worktree(
      id: Repository.folderWorktreeID(for: urlA),
      kind: .folder,
      name: Repository.name(for: urlA),
      detail: "",
      workingDirectory: urlA,
      repositoryRootURL: urlA
    )
    let worktreeB = Worktree(
      id: Repository.folderWorktreeID(for: urlB),
      kind: .folder,
      name: Repository.name(for: urlB),
      detail: "",
      workingDirectory: urlB,
      repositoryRootURL: urlB
    )
    let folderA = Repository(
      id: RepositoryID(rootA),
      rootURL: urlA,
      name: Repository.name(for: urlA),
      worktrees: IdentifiedArray(uniqueElements: [worktreeA]),
      isGitRepository: false
    )
    let folderB = Repository(
      id: RepositoryID(rootB),
      rootURL: urlB,
      name: Repository.name(for: urlB),
      worktrees: IdentifiedArray(uniqueElements: [worktreeB]),
      isGitRepository: false
    )

    var state = RepositoriesFeature.State()
    state.repositories = [folderA, folderB]
    state.repositoryRoots = [urlA, urlB]
    state.isInitialLoadComplete = true

    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [] }
      $0.repositoryPersistence.saveRoots = { _ in }
      $0.gitClient.isGitRepository = { _ in false }
      $0.gitClient.worktrees = { _ in [] }
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    let targets = [
      RepositoriesFeature.DeleteWorktreeTarget(
        worktreeID: worktreeA.id, repositoryID: folderA.id),
      RepositoriesFeature.DeleteWorktreeTarget(
        worktreeID: worktreeB.id, repositoryID: folderB.id),
    ]

    await store.send(.requestDeleteSidebarItems(targets)) {
      #expect($0.alert != nil)
    }

    await store.send(
      .alert(.presented(.confirmDeleteSidebarItems(targets, disposition: .folderUnlink)))
    )
    // `.confirmDeleteSidebarItems` fans into the per-target
    // `.confirmDeleteSidebarItem(target, action:)` which maps the
    // folder intent before sending `.deleteSidebarItemConfirmed`.
    await store.skipReceivedActions()

    #expect(store.state.repositories.isEmpty)
  }

  @Test func requestDeleteSidebarItemsRejectsMixedKindSelection() async {
    // Safety net: if a keyboard shortcut or programmatic path
    // forwards a mixed folder + git selection to
    // `.requestDeleteSidebarItems`, the reducer refuses rather than
    // showing an ambiguous alert. The UI context menu blocks mixed
    // bulk upstream so this only fires under hotkey edge cases.
    let gitRoot = "/tmp/\(UUID().uuidString)-git"
    let gitURL = URL(fileURLWithPath: gitRoot)
    let gitMain = Worktree(
      id: WorktreeID("\(gitRoot)/main"),
      name: "main",
      detail: "",
      workingDirectory: gitURL,
      repositoryRootURL: gitURL
    )
    let gitFeature = Worktree(
      id: WorktreeID("\(gitRoot)/feature"),
      name: "feature",
      detail: "",
      workingDirectory: gitURL.appending(path: "feature"),
      repositoryRootURL: gitURL
    )
    let gitRepo = Repository(
      id: RepositoryID(gitRoot),
      rootURL: gitURL,
      name: "git-repo",
      worktrees: IdentifiedArray(uniqueElements: [gitMain, gitFeature]),
      isGitRepository: true
    )
    let folderRoot = "/tmp/\(UUID().uuidString)-folder"
    let folderURL = URL(fileURLWithPath: folderRoot)
    let folderMain = Worktree(
      id: Repository.folderWorktreeID(for: folderURL),
      kind: .folder,
      name: Repository.name(for: folderURL),
      detail: "",
      workingDirectory: folderURL,
      repositoryRootURL: folderURL
    )
    let folderRepo = Repository(
      id: RepositoryID(folderRoot),
      rootURL: folderURL,
      name: Repository.name(for: folderURL),
      worktrees: IdentifiedArray(uniqueElements: [folderMain]),
      isGitRepository: false
    )

    var state = RepositoriesFeature.State()
    state.repositories = [gitRepo, folderRepo]
    state.repositoryRoots = [gitURL, folderURL]
    state.isInitialLoadComplete = true

    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(
      .requestDeleteSidebarItems([
        RepositoriesFeature.DeleteWorktreeTarget(
          worktreeID: gitFeature.id, repositoryID: gitRepo.id),
        RepositoriesFeature.DeleteWorktreeTarget(
          worktreeID: folderMain.id, repositoryID: folderRepo.id),
      ]))
    #expect(store.state.alert == nil)
  }

  @Test func deleteScriptCompletedDoesNotMisrouteWhenGitRepoIsRemovingConcurrently() async {
    // Regression: when a git repo's worktree has a delete script
    // in flight AND the user confirmed repo-level removal on the
    // same git repo, `removingRepositoryIDs` carries a `.git`
    // intent. `.deleteScriptCompleted` must still route to the git
    // `.deleteWorktreeApply` path (so `gitClient.removeWorktree`
    // deletes the worktree on disk) and not mistake the entry for
    // folder intent.
    let repoRoot = "/tmp/\(UUID().uuidString)-git"
    let repoURL = URL(fileURLWithPath: repoRoot)
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let gitRepo = Repository(
      id: RepositoryID(repoRoot),
      rootURL: repoURL,
      name: URL(fileURLWithPath: repoRoot).lastPathComponent,
      worktrees: IdentifiedArray(uniqueElements: [mainWorktree, featureWorktree]),
      isGitRepository: true
    )

    var state = RepositoriesFeature.State()
    state.repositories = [gitRepo]
    state.repositoryRoots = [repoURL]
    state.isInitialLoadComplete = true
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: featureWorktree.id]?.lifecycle = .deletingScript
    state.seedRemovalBatch(pending: [gitRepo.id: .gitRepositoryUnlink])

    let removeCalled = LockIsolated(false)
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.removeWorktree = { worktree, _ in
        removeCalled.setValue(true)
        return await MainActor.run { worktree.workingDirectory }
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(
      .deleteScriptCompleted(worktreeID: featureWorktree.id, exitCode: 0, tabId: nil)
    )
    await store.receive(\.deleteWorktreeApply)
    await store.skipReceivedActions()

    #expect(removeCalled.value == true)
  }

  @Test func deleteSidebarItemConfirmedIsIdempotentForFolderWithEmptyScript() async {
    // Regression for the double-tap bug: the empty-script folder
    // branch of `.deleteSidebarItemConfirmed` used to re-fire the
    // repo-removal terminal on every repeat
    // of the confirm action because it had no re-entrancy guard.
    // The first invocation sets `removingRepositoryIDs` and drains
    // through the batch aggregator; the second must now be a no-op.
    let folderRoot = "/tmp/\(UUID().uuidString)-folder"
    let folderURL = URL(fileURLWithPath: folderRoot)
    let folderWorktree = Worktree(
      id: Repository.folderWorktreeID(for: folderURL),
      kind: .folder,
      name: Repository.name(for: folderURL),
      detail: "",
      workingDirectory: folderURL,
      repositoryRootURL: folderURL
    )
    let folderRepo = Repository(
      id: RepositoryID(folderRoot),
      rootURL: folderURL,
      name: Repository.name(for: folderURL),
      worktrees: IdentifiedArray(uniqueElements: [folderWorktree]),
      isGitRepository: false
    )

    var state = RepositoriesFeature.State()
    state.repositories = [folderRepo]
    state.repositoryRoots = [folderURL]
    state.isInitialLoadComplete = true
    // Already-set: matches the state after the first
    // `.deleteSidebarItemConfirmed` has enqueued
    // `.repositoryRemovalCompleted`.
    state.seedRemovalBatch(pending: [folderRepo.id: .folderUnlink])
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: folderWorktree.id]?.lifecycle = .deleting

    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    // Second rapid tap: reducer must short-circuit before the
    // empty-script branch to avoid firing the repo-removal terminal
    // again.
    await store.send(.deleteSidebarItemConfirmed(folderWorktree.id, folderRepo.id))
  }

  @Test func concurrentFolderAndSectionBatchesEachCompleteIndependently() async {
    // Regression: the old single-optional `activeRemovalBatch` would
    // clobber a mid-flight folder batch as soon as a git-section
    // remove confirmed, orphaning the folder completions into a
    // fan-out of solo terminals. Keying batches by id means a folder
    // trash in-flight and a section unlink can coexist; each batch
    // fires its own `.repositoriesRemoved` when its pending set
    // drains.
    let folderRoot = "/tmp/\(UUID().uuidString)-folder"
    let folderURL = URL(fileURLWithPath: folderRoot)
    let folderWorktree = Worktree(
      id: Repository.folderWorktreeID(for: folderURL),
      kind: .folder,
      name: Repository.name(for: folderURL),
      detail: "",
      workingDirectory: folderURL,
      repositoryRootURL: folderURL
    )
    let folderRepo = Repository(
      id: RepositoryID(folderRoot), rootURL: folderURL, name: Repository.name(for: folderURL),
      worktrees: IdentifiedArray(uniqueElements: [folderWorktree]),
      isGitRepository: false
    )
    let gitRoot = "/tmp/\(UUID().uuidString)-repo"
    let gitURL = URL(fileURLWithPath: gitRoot)
    let gitMain = Worktree(
      id: WorktreeID(gitRoot), name: Repository.name(for: gitURL), detail: "",
      workingDirectory: gitURL, repositoryRootURL: gitURL
    )
    let gitRepo = Repository(
      id: RepositoryID(gitRoot), rootURL: gitURL, name: Repository.name(for: gitURL),
      worktrees: IdentifiedArray(uniqueElements: [gitMain]),
      isGitRepository: true
    )

    // Seed state with a folder batch already mid-flight — mimics the
    // window where the folder's delete script / trash is still
    // running after the user confirmed.
    var state = RepositoriesFeature.State()
    state.repositories = [folderRepo, gitRepo]
    state.repositoryRoots = [folderURL, gitURL]
    state.isInitialLoadComplete = true
    let folderBatchID = state.seedRemovalBatch(pending: [folderRepo.id: .folderUnlink])

    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [] }
      $0.repositoryPersistence.saveRoots = { _ in }
      $0.gitClient.isGitRepository = { _ in true }
      $0.gitClient.worktrees = { _ in [] }
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    // User confirms the git-section remove while the folder batch is
    // still pending. The section-remove must mint its own batch id
    // and leave the folder batch untouched.
    await store.send(.alert(.presented(.confirmDeleteRepository(gitRepo.id))))
    #expect(store.state.activeRemovalBatches[folderBatchID] != nil)
    #expect(store.state.activeRemovalBatches.count == 2)

    // Folder completion arrives: drains its own batch, fires its own
    // terminal, leaves the git batch alone.
    await store.send(
      .repositoryRemovalCompleted(folderRepo.id, outcome: .success, selectionWasRemoved: false))
    await store.skipReceivedActions()
    #expect(store.state.activeRemovalBatches[folderBatchID] == nil)
    #expect(store.state.repositories.contains(where: { $0.id == gitRepo.id }) == false)
    #expect(!store.state.repositories.contains(where: { $0.id == folderRepo.id }))
    #expect(store.state.removingRepositoryIDs.isEmpty)
    #expect(store.state.activeRemovalBatches.isEmpty)
  }

  @Test func orphanCompletionReportsIssueAndFiresSoloTerminal() async {
    // Every sender seeds the batch before signalling, so an orphan
    // completion means a bug. `reportIssue` fails tests and warns
    // release. For `succeeded=true` the solo terminal still runs so
    // the repo eventually leaves state; for `succeeded=false` any
    // worktree-scoped trackers get defensively cleared so state
    // can't leak beyond the failed attempt.
    await withKnownIssue {
      let folderRoot = "/tmp/\(UUID().uuidString)-folder"
      let folderURL = URL(fileURLWithPath: folderRoot)
      let folderWorktree = Worktree(
        id: Repository.folderWorktreeID(for: folderURL),
        kind: .folder,
        name: Repository.name(for: folderURL), detail: "",
        workingDirectory: folderURL, repositoryRootURL: folderURL
      )
      let folderRepo = Repository(
        id: RepositoryID(folderRoot), rootURL: folderURL, name: Repository.name(for: folderURL),
        worktrees: IdentifiedArray(uniqueElements: [folderWorktree]),
        isGitRepository: false
      )

      var state = RepositoriesFeature.State()
      state.repositories = [folderRepo]
      state.repositoryRoots = [folderURL]
      state.isInitialLoadComplete = true
      // Record without a matching batch in `activeRemovalBatches`
      // reproduces the orphan-completion scenario.
      state.removingRepositoryIDs[folderRepo.id] = RepositoriesFeature.RepositoryRemovalRecord(
        disposition: .folderUnlink, batchID: UUID()
      )
      state.reconcileSidebarForTesting()
      state.sidebarItems[id: folderWorktree.id]?.lifecycle = .deleting
      state.sidebarItems[id: folderWorktree.id]?.lifecycle = .deletingScript

      let store = TestStore(initialState: state) {
        RepositoriesFeature()
      } withDependencies: {
        $0.repositoryPersistence.loadRoots = { [] }
        $0.repositoryPersistence.saveRoots = { _ in }
        $0.gitClient.isGitRepository = { _ in false }
        $0.gitClient.worktrees = { _ in [] }
      }
      store.exhaustivity = .off(showSkippedAssertions: false)

      await store.send(
        .repositoryRemovalCompleted(
          folderRepo.id, outcome: .failureSilent, selectionWasRemoved: false))
      await store.skipReceivedActions()
      #expect(store.state.removingRepositoryIDs[folderRepo.id] == nil)
      #expect(store.state.sidebarItems[id: folderWorktree.id]?.lifecycle != .deleting)
      #expect(store.state.sidebarItems[id: folderWorktree.id]?.lifecycle != .deletingScript)
      #expect(store.state.repositories.contains(where: { $0.id == folderRepo.id }))
    }
  }

  @Test func orphanCompletionSucceededFiresSoloTerminalAndRemovesRepo() async {
    // S4 companion: the `succeeded: true` branch of the orphan
    // fallback should still fire a solo `.repositoriesRemoved` so
    // the repo leaves state, even though the invariant is
    // technically broken. `reportIssue` surfaces the bug; the
    // reducer still cleans up.
    await withKnownIssue {
      let folderRoot = "/tmp/\(UUID().uuidString)-folder"
      let folderURL = URL(fileURLWithPath: folderRoot)
      let folderWorktree = Worktree(
        id: Repository.folderWorktreeID(for: folderURL),
        kind: .folder,
        name: Repository.name(for: folderURL), detail: "",
        workingDirectory: folderURL, repositoryRootURL: folderURL
      )
      let folderRepo = Repository(
        id: RepositoryID(folderRoot), rootURL: folderURL, name: Repository.name(for: folderURL),
        worktrees: IdentifiedArray(uniqueElements: [folderWorktree]),
        isGitRepository: false
      )

      var state = RepositoriesFeature.State()
      state.repositories = [folderRepo]
      state.repositoryRoots = [folderURL]
      state.isInitialLoadComplete = true
      state.removingRepositoryIDs[folderRepo.id] = RepositoriesFeature.RepositoryRemovalRecord(
        disposition: .folderUnlink, batchID: UUID()
      )

      state.reconcileSidebarForTesting()
      let store = TestStore(initialState: state) {
        RepositoriesFeature()
      } withDependencies: {
        $0.repositoryPersistence.loadRoots = { [] }
        $0.repositoryPersistence.saveRoots = { _ in }
        $0.repositoryPersistence.pruneRepositoryConfigs = { _ in }
        $0.gitClient.isGitRepository = { _ in false }
        $0.gitClient.worktrees = { _ in [] }
      }
      store.exhaustivity = .off(showSkippedAssertions: false)

      await store.send(
        .repositoryRemovalCompleted(folderRepo.id, outcome: .success, selectionWasRemoved: false))
      await store.skipReceivedActions()
      #expect(store.state.removingRepositoryIDs[folderRepo.id] == nil)
      #expect(!store.state.repositories.contains(where: { $0.id == folderRepo.id }))
    }
  }
}
