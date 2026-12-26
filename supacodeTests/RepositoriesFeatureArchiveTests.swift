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
struct RepositoriesFeatureArchiveTests: RepositoriesFeatureTestSupport {
  @Test func requestArchiveWorktreeShowsConfirmation() async {
    let worktree = makeWorktree(id: "/tmp/wt", name: "owl")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree])
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    }

    let archivedDisplay = AppShortcuts.archivedWorktrees.display
    let expectedAlert = AlertState<RepositoriesFeature.Alert> {
      TextState("Archive worktree?")
    } actions: {
      ButtonState(role: .destructive, action: .confirmArchiveWorktree(worktree.id, repository.id)) {
        TextState("Archive worktree")
      }
      ButtonState(role: .cancel) {
        TextState("Cancel")
      }
    } message: {
      TextState(
        "You can find \(worktree.name) later in Menu Bar > Worktrees > Archived Worktrees (\(archivedDisplay))."
      )
    }

    await store.send(.requestArchiveWorktree(worktree.id, repository.id)) {
      $0.alert = expectedAlert
    }
  }

  @Test func requestArchiveWorktreeForFolderShowsActionNotAvailable() async {
    // Archive still rejects on folders (no archived bucket for them); pin
    // and unpin now flow through the standard bucket machinery so they
    // produce no alert. See `folderPinUnpinFlowsThroughBucketMachinery`.
    let folderRoot = "/tmp/folder-archive-\(UUID().uuidString)"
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
    let store = TestStore(initialState: makeState(repositories: [folderRepo])) {
      RepositoriesFeature()
    }

    let expectedAlert = AlertState<RepositoriesFeature.Alert> {
      TextState("Archive not available")
    } actions: {
      ButtonState(role: .cancel) { TextState("OK") }
    } message: {
      TextState("Archive only applies to git repositories.")
    }
    await store.send(.requestArchiveWorktree(folderWorktree.id, folderRepo.id)) {
      $0.alert = expectedAlert
    }
    await store.send(.alert(.dismiss)) { $0.alert = nil }
  }

  @Test func requestArchiveWorktreesShowsBatchConfirmation() async {
    let worktree1 = makeWorktree(id: "/tmp/repo/wt1", name: "owl", repoRoot: "/tmp/repo")
    let worktree2 = makeWorktree(id: "/tmp/repo/wt2", name: "hawk", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree1, worktree2])
    let targets = [
      RepositoriesFeature.ArchiveWorktreeTarget(worktreeID: worktree1.id, repositoryID: repository.id),
      RepositoriesFeature.ArchiveWorktreeTarget(worktreeID: worktree2.id, repositoryID: repository.id),
    ]
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    }

    let archivedDisplay = AppShortcuts.archivedWorktrees.display
    let expectedAlert = AlertState<RepositoriesFeature.Alert> {
      TextState("Archive 2 worktrees?")
    } actions: {
      ButtonState(role: .destructive, action: .confirmArchiveWorktrees(targets)) {
        TextState("Archive 2 worktrees")
      }
      ButtonState(role: .cancel) {
        TextState("Cancel")
      }
    } message: {
      TextState(
        "You can find them later in Menu Bar > Worktrees > Archived Worktrees (\(archivedDisplay))."
      )
    }

    await store.send(.requestArchiveWorktrees(targets)) {
      $0.alert = expectedAlert
    }
  }

  @Test func requestArchiveWorktreeMergedArchivesImmediately() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(featureWorktree.id)
    state.$sidebar.withLock { sidebar in
      sidebar.sections[repository.id] = .init(
        buckets: [.pinned: .init(items: [featureWorktree.id: .init()])]
      )
    }
    state.reconcileSidebarForTesting()
    state.setWorktreeInfoForTesting(id: featureWorktree.id, pullRequest: makePullRequest(state: .merged))
    let fixedDate = Date(timeIntervalSince1970: 1_000_000)
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.dependencies.date = .constant(fixedDate)
    // Exhaustive receive closures on the archive chain are too
    // noisy to assert line-by-line — TCA processes synchronous
    // `.send` follow-ups inside the original `send`, so
    // `archivingWorktreeIDs` + selection + sidebar transitions
    // land in one tick and the diff drowns out the actual
    // coverage we care about. Relax exhaustivity and pin the
    // meaningful end state via `#expect` below.
    store.exhaustivity = .off

    await store.send(.requestArchiveWorktree(featureWorktree.id, repository.id))
    await store.receive(\.archiveWorktreeApply)
    await store.receive(\.archiveWorktreeCommit)
    #expect(
      store.state.sidebar.sections[repository.id]?
        .buckets[.archived]?.items[featureWorktree.id]?.archivedAt == fixedDate
    )
    #expect(store.state.sidebar.sections[repository.id]?.buckets[.pinned]?.items[featureWorktree.id] == nil)
    #expect(store.state.selection == .worktree(mainWorktree.id))
  }

  @Test(.dependencies) func archiveWorktreeConfirmedDelegatesArchiveScript() async {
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
      $0.archiveScript = "echo syncing\necho done"
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.archiveWorktreeConfirmed(featureWorktree.id, repository.id))
    // `.archiving` must publish before the script-launch delegate: a synchronous
    // launch-failure completion racing ahead of the lifecycle would be discarded
    // as a stale non-archiving row and strand the ack, so `archiveWorktreeConfirmed`
    // concatenates the row change ahead of the delegate.
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.lifecycle = .archiving
      $0.sidebarItems[id: featureWorktree.id]?.stepSince = Date(timeIntervalSince1970: 0)
      $0.applyPostReduceCacheRecomputes()
    }
    await store.receive(\.delegate.runBlockingScript)
  }

  @Test(.dependencies) func archiveScriptFailureWithTabIdShowsViewTerminalButton() async {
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
    state.sidebarItems[id: featureWorktree.id]?.lifecycle = .archiving
    state.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.archiveScriptCompleted(worktreeID: featureWorktree.id, exitCode: 1, tabId: tabId)) {
      $0.sidebarItems[id: featureWorktree.id]?.failure = RowFailure(
        title: "Archive script failed", tabID: tabId, since: Date(timeIntervalSince1970: 0),
        retry: .archive)
      $0.alert = expectedScriptFailureAlert(
        kind: .archive,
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

  @Test(.dependencies) func archiveScriptCompletedSuccessArchivesWorktree() async {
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
    let fixedDate = Date(timeIntervalSince1970: 1_000_000)
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.dependencies.date = .constant(fixedDate)
    // Exhaustive receive closures on the archive chain are too
    // noisy to assert line-by-line — TCA processes synchronous
    // `.send` follow-ups inside the original `send`. Relax
    // exhaustivity and pin the meaningful end state via `#expect`.
    store.exhaustivity = .off

    await store.send(.archiveScriptCompleted(worktreeID: featureWorktree.id, exitCode: 0, tabId: nil))
    await store.receive(\.archiveWorktreeApply)
    await store.receive(\.archiveWorktreeCommit)
    #expect(
      store.state.sidebar.sections[repository.id]?
        .buckets[.archived]?.items[featureWorktree.id]?.archivedAt == fixedDate
    )
    #expect((store.state.sidebarItems[id: featureWorktree.id]?.lifecycle ?? .idle) == .idle)
  }

  @Test(.dependencies) func archiveScriptCompletedFailureShowsAlert() async {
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
    state.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.archiveScriptCompleted(worktreeID: featureWorktree.id, exitCode: 7, tabId: nil)) {
      $0.sidebarItems[id: featureWorktree.id]?.failure = RowFailure(
        title: "Archive script failed", tabID: nil, since: Date(timeIntervalSince1970: 0),
        retry: .archive)
      $0.alert = expectedScriptFailureAlert(
        kind: .archive,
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
    #expect(store.state.archivedWorktreeIDs.isEmpty)
  }

  @Test(.dependencies) func archiveWorktreeApplyEmitsAppliedOnSuccess() async {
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
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.dependencies.date = .constant(Date(timeIntervalSince1970: 1_000_000))
    store.exhaustivity = .off

    await store.send(.archiveWorktreeApply(featureWorktree.id, repository.id))
    await store.receive(\.archiveWorktreeCommit)
    await store.receive(\.archiveWorktreeApplied)
    #expect(store.state.archivedWorktreeIDs.contains(featureWorktree.id))
  }

  @Test(.dependencies) func archiveWorktreeApplyEmitsFailedWhenWorktreeMissing() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(.archiveWorktreeApply(WorktreeID("\(repoRoot)/gone"), repository.id))
    await store.receive(\.archiveWorktreeCommit)
    await store.receive(\.archiveWorktreeApplyFailed)
    #expect(store.state.alert != nil)
  }

  @Test func archiveScriptCompletedCancellationClearsState() async {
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
    state.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.archiveScriptCompleted(worktreeID: featureWorktree.id, exitCode: nil, tabId: nil))
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.lifecycle = .idle
      $0.applyPostReduceCacheRecomputes()
    }
    #expect(store.state.alert == nil)
    #expect(store.state.archivedWorktreeIDs.isEmpty)
  }

  @Test func archiveScriptCompletedIgnoredWhenNotArchiving() async {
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

    // A present-but-non-archiving row is a stale/duplicate completion: ignored,
    // and left for any newer archive operation to resolve its own ack.
    await store.send(.archiveScriptCompleted(worktreeID: featureWorktree.id, exitCode: 0, tabId: nil))
    #expect(store.state.archivedWorktreeIDs.isEmpty)
  }

  @Test func repositoriesLoadedKeepsArchiveInFlightUntilSuccessCompletion() async {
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
    state.sidebarItems[id: featureWorktree.id]?.lifecycle = .archiving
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
    #expect(store.state.sidebarItems[id: featureWorktree.id]?.lifecycle == .archiving)

    await store.send(.archiveScriptCompleted(worktreeID: featureWorktree.id, exitCode: 0, tabId: nil))
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.lifecycle = .idle
    }
    await store.finish()
    #expect((store.state.sidebarItems[id: featureWorktree.id]?.lifecycle ?? .idle) == .idle)
  }

  @Test func repositoriesLoadedKeepsArchiveInFlightUntilFailureCompletion() async {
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
    state.sidebarItems[id: featureWorktree.id]?.lifecycle = .archiving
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
    #expect(store.state.sidebarItems[id: featureWorktree.id]?.lifecycle == .archiving)

    await store.send(.archiveScriptCompleted(worktreeID: featureWorktree.id, exitCode: 1, tabId: nil))
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.lifecycle = .idle
    }
    await store.finish()
    #expect((store.state.sidebarItems[id: featureWorktree.id]?.lifecycle ?? .idle) == .idle)
    #expect(store.state.alert != nil)
  }

  // MARK: - Archive script exit code coverage

  nonisolated static let archiveExitCodeCases: [(Int, String)] = [
    (1, "Script failed (exit code 1)."),
    (126, "Permission denied (exit code 126)."),
    (127, "Command not found (exit code 127)."),
    (130, "Script killed by signal 2 (exit code 130)."),
    (137, "Script killed by signal 9 (exit code 137)."),
  ]

  @Test(.dependencies, arguments: archiveExitCodeCases)
  func archiveScriptCompletedShowsExpectedMessage(exitCode: Int, expectedMessage: String) async {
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
    state.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.archiveScriptCompleted(worktreeID: featureWorktree.id, exitCode: exitCode, tabId: nil)) {
      $0.sidebarItems[id: featureWorktree.id]?.failure = RowFailure(
        title: "Archive script failed", tabID: nil, since: Date(timeIntervalSince1970: 0),
        retry: .archive)
      $0.alert = expectedScriptFailureAlert(
        kind: .archive,
        exitMessage: expectedMessage,
        worktreeID: featureWorktree.id,
        repoName: "repo",
        worktreeName: "feature",
      )
    }
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.lifecycle = .idle
      $0.applyPostReduceCacheRecomputes()
    }
    #expect(store.state.archivedWorktreeIDs.isEmpty)
  }

  @Test(.dependencies) func archiveWorktreeConfirmedEmptyScriptSkipsToApply() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    @Shared(.repositorySettings(repository.rootURL)) var repositorySettings
    $repositorySettings.withLock {
      $0.archiveScript = "   \n  "
    }
    let fixedDate = Date(timeIntervalSince1970: 1_000_000)
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    }
    store.dependencies.date = .constant(fixedDate)
    // Exhaustive receive closures on the archive chain are too
    // noisy to assert line-by-line. Relax exhaustivity and pin
    // the meaningful end state via `#expect`.
    store.exhaustivity = .off

    await store.send(.archiveWorktreeConfirmed(featureWorktree.id, repository.id))
    await store.receive(\.archiveWorktreeApply)
    await store.receive(\.archiveWorktreeCommit)
    #expect(
      store.state.sidebar.sections[repository.id]?
        .buckets[.archived]?.items[featureWorktree.id]?.archivedAt == fixedDate
    )
  }

  @Test(.dependencies) func archiveApplyDefersTeardownThroughCommit() async {
    // Regression lock for #784: archiving the selected worktree must reach state
    // through the deferred `archiveWorktreeCommit`, never inline in apply (see the
    // reducer comment for the invalid free it prevents). Folding it back drops the
    // commit action and fails the `receive` below. The TestStore can't reproduce
    // the AppKit re-entrancy, so verify manually from the menu.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(featureWorktree.id)
    state.reconcileSidebarForTesting()
    let fixedDate = Date(timeIntervalSince1970: 1_000_000)
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.dependencies.date = .constant(fixedDate)
    // The archive chain rewrites derived sidebar caches, too noisy for exhaustive
    // receive closures. Assert the action chain + end state instead.
    store.exhaustivity = .off

    // Apply carries the teardown only through the deferred commit action.
    await store.send(.archiveWorktreeApply(featureWorktree.id, repository.id))
    await store.receive(\.archiveWorktreeCommit)
    await store.receive(\.archiveWorktreeApplied)

    #expect(
      store.state.sidebar.sections[repository.id]?
        .buckets[.archived]?.items[featureWorktree.id]?.archivedAt == fixedDate
    )
    #expect(store.state.sidebar.sections[repository.id]?.buckets[.unpinned]?.items[featureWorktree.id] == nil)
    #expect(store.state.selection == .worktree(mainWorktree.id))
  }

  @Test(.dependencies) func archiveCommitOnAlreadyArchivedResolvesAsApplied() async {
    // The commit re-validates after the async hop: a worktree already archived
    // in the gap resolves the ack as success without a second re-bucket.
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
    let fixedDate = Date(timeIntervalSince1970: 1_000_000)
    state.$sidebar.withLock { sidebar in
      sidebar.archive(worktree: featureWorktree.id, in: repository.id, from: .unpinned, at: fixedDate)
    }
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.dependencies.date = .constant(fixedDate)
    store.exhaustivity = .off

    await store.send(.archiveWorktreeApply(featureWorktree.id, repository.id))
    await store.receive(\.archiveWorktreeCommit)
    await store.receive(\.archiveWorktreeApplied)
    #expect(
      store.state.sidebar.sections[repository.id]?
        .buckets[.archived]?.items[featureWorktree.id]?.archivedAt == fixedDate
    )
  }

  @Test func archiveScriptCompletedDoesNotArchiveOnNonZeroExit() async {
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
    state.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    // Exit code 1 must NOT trigger archiveWorktreeApply.
    await store.send(.archiveScriptCompleted(worktreeID: featureWorktree.id, exitCode: 1, tabId: nil)) {
      $0.sidebarItems[id: featureWorktree.id]?.failure = RowFailure(
        title: "Archive script failed", tabID: nil, since: Date(timeIntervalSince1970: 0),
        retry: .archive)
      $0.alert = expectedScriptFailureAlert(
        kind: .archive,
        exitMessage: "Script failed (exit code 1).",
        worktreeID: featureWorktree.id,
        repoName: "repo",
        worktreeName: "feature"
      )
    }
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.lifecycle = .idle
      $0.applyPostReduceCacheRecomputes()
    }
    #expect(store.state.archivedWorktreeIDs.isEmpty)
  }

  @Test func archiveScriptCancellationDoesNotArchive() async {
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
    state.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    // Nil exit code (Ctrl+D, tab close) must NOT trigger archiveWorktreeApply.
    await store.send(.archiveScriptCompleted(worktreeID: featureWorktree.id, exitCode: nil, tabId: nil))
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: featureWorktree.id]?.lifecycle = .idle
      $0.applyPostReduceCacheRecomputes()
    }
    #expect(store.state.archivedWorktreeIDs.isEmpty)
    #expect(store.state.alert == nil)
  }

  @Test func archiveScriptCompletedSuccessOnlyWhenExitCodeZero() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])

    // Test that ONLY exit code 0 leads to archival.
    for exitCode in [1, 2, 126, 127, 128, 130, 137, 255] {
      var state = makeState(repositories: [repository])
      state.reconcileSidebarForTesting()
      state.sidebarItems[id: featureWorktree.id]?.lifecycle = .archiving
      let store = TestStore(initialState: state) {
        RepositoriesFeature()
      }
      store.exhaustivity = .off

      await store.send(.archiveScriptCompleted(worktreeID: featureWorktree.id, exitCode: exitCode, tabId: nil))
      #expect(
        store.state.archivedWorktreeIDs.isEmpty,
        "Exit code \(exitCode) should NOT archive the worktree"
      )
      #expect(
        store.state.alert != nil,
        "Exit code \(exitCode) should show an alert"
      )
    }
  }

  @Test func unarchiveWorktreeNoopsWhenNotArchived() async {
    let worktree = makeWorktree(id: "/tmp/wt", name: "owl")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree])
    var initialState = makeState(repositories: [repository])
    initialState.reconcileSidebarForTesting()
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.unarchiveWorktree(worktree.id))
    expectNoDifference(store.state.archivedWorktreeIDs, [])
  }

  @Test func unarchiveSeveralAndUndoKeepsTheArchiveDates() async {
    let repoRoot = "/tmp/repo"
    let main = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let names = ["owl", "fox", "elk"]
    let worktrees = names.map { makeWorktree(id: "\(repoRoot)/\($0)", name: $0, repoRoot: repoRoot) }
    let repository = makeRepository(id: repoRoot, worktrees: [main] + worktrees)
    var state = makeState(repositories: [repository])
    let dates = [1_000, 2_000, 3_000].map { Date(timeIntervalSince1970: $0) }
    state.$sidebar.withLock { sidebar in
      for (worktree, date) in zip(worktrees, dates) {
        sidebar.insert(worktree: worktree.id, in: repository.id, bucket: .archived, item: .init(archivedAt: date))
      }
    }
    state.reconcileSidebarForTesting()
    // This one is being deleted, so it stays where it is.
    state.sidebarItems[id: worktrees[2].id]?.lifecycle = .deleting
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.date = .constant(Date(timeIntervalSince1970: 1_000_000))
      $0.continuousClock = TestClock()
    }
    store.exhaustivity = .off

    let targets = worktrees.map {
      RepositoriesFeature.ArchiveWorktreeTarget(worktreeID: $0.id, repositoryID: repository.id)
    }
    await store.send(.unarchiveWorktrees(targets, open: false))
    #expect(Set(store.state.archivedWorktreeIDs) == [worktrees[2].id])
    await store.receive(\.showMessage)
    let message = store.state.messages.first
    #expect(message?.title == "Unarchived")
    #expect(message?.detail == "2 worktrees")

    guard let message else { return }
    await store.send(.messageActionTapped(message.id))
    await store.receive(\.rearchiveWorktrees)
    let archived = store.state.sidebar.sections[repository.id]?.buckets[.archived]?.items
    #expect(archived?[worktrees[0].id]?.archivedAt == dates[0])
    #expect(archived?[worktrees[1].id]?.archivedAt == dates[1])
    await store.skipInFlightEffects()
  }

  // MARK: - Auto-Delete Expired Archived Worktrees

  @Test func autoDeleteExpiredArchivedWorktreesDeletesExpiredWorktrees() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot,
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let fixedDate = Date(timeIntervalSince1970: 1_000_000)
    let eightDaysAgo = fixedDate.addingTimeInterval(-8 * 86400)
    var state = makeState(repositories: [repository])
    state.autoDeleteArchivedWorktreesAfterDays = .sevenDays
    state.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: featureWorktree.id,
        in: repository.id,
        bucket: .archived,
        item: .init(archivedAt: eightDaysAgo)
      )
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.dependencies.date = .constant(fixedDate)
    store.dependencies.uuid = .incrementing
    store.exhaustivity = .off

    await store.send(.autoDeleteExpiredArchivedWorktrees)
    await store.receive(\.deleteSidebarItemConfirmed)
  }

  @Test(arguments: [true, false])
  func lookingForAMissingFolderNeverDeletesAnExpiredArchive(sweepsExpired: Bool) async {
    let repoRoot = "/tmp/repo"
    let main = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let expired = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [main, expired])
    let now = Date(timeIntervalSince1970: 1_000_000)
    var state = makeState(repositories: [repository])
    state.repositoryRoots = [URL(fileURLWithPath: repoRoot)]
    state.autoDeleteArchivedWorktreesAfterDays = .sevenDays
    state.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: expired.id, in: repository.id, bucket: .archived,
        item: .init(archivedAt: now.addingTimeInterval(-8 * 86400)))
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.date = .constant(now)
      $0.gitClient.isGitRepository = { _ in true }
      $0.gitClient.worktrees = { _ in [main, expired] }
    }
    store.exhaustivity = .off

    await store.send(.reloadRepositories(animated: false, sweepsExpired: sweepsExpired))
    await store.receive(\.repositoriesLoaded)
    if sweepsExpired {
      await store.receive(\.autoDeleteExpiredArchivedWorktrees)
      await store.skipInFlightEffects()
    } else {
      await store.finish()
      await store.skipReceivedActions()
      #expect(store.state.sidebar.isArchived(expired.id, in: repository.id))
      #expect(store.state.sidebarItems[id: expired.id]?.lifecycle == .idle)
    }
  }

  @Test func autoDeleteExpiredArchivedWorktreesSkipsNonExpired() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot,
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let fixedDate = Date(timeIntervalSince1970: 1_000_000)
    let threeDaysAgo = fixedDate.addingTimeInterval(-3 * 86400)
    var state = makeState(repositories: [repository])
    state.autoDeleteArchivedWorktreesAfterDays = .sevenDays
    state.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: featureWorktree.id,
        in: repository.id,
        bucket: .archived,
        item: .init(archivedAt: threeDaysAgo)
      )
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.dependencies.date = .constant(fixedDate)

    await store.send(.autoDeleteExpiredArchivedWorktrees)
  }

  @Test func autoDeleteExpiredArchivedWorktreesSkipsMainWorktree() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let fixedDate = Date(timeIntervalSince1970: 1_000_000)
    let eightDaysAgo = fixedDate.addingTimeInterval(-8 * 86400)
    var state = makeState(repositories: [repository])
    state.autoDeleteArchivedWorktreesAfterDays = .sevenDays
    state.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: mainWorktree.id,
        in: repository.id,
        bucket: .archived,
        item: .init(archivedAt: eightDaysAgo)
      )
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.dependencies.date = .constant(fixedDate)

    await store.send(.autoDeleteExpiredArchivedWorktrees)
  }

  @Test func autoDeleteExpiredArchivedWorktreesSkipsAlreadyDeleting() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot,
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let fixedDate = Date(timeIntervalSince1970: 1_000_000)
    let eightDaysAgo = fixedDate.addingTimeInterval(-8 * 86400)
    var state = makeState(repositories: [repository])
    state.autoDeleteArchivedWorktreesAfterDays = .sevenDays
    state.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: featureWorktree.id,
        in: repository.id,
        bucket: .archived,
        item: .init(archivedAt: eightDaysAgo)
      )
    }
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: featureWorktree.id]?.lifecycle = .deleting
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.dependencies.date = .constant(fixedDate)

    await store.send(.autoDeleteExpiredArchivedWorktrees)
  }

  @Test func autoDeleteExpiredArchivedWorktreesNoopsWhenDisabled() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot,
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let fixedDate = Date(timeIntervalSince1970: 1_000_000)
    let eightDaysAgo = fixedDate.addingTimeInterval(-8 * 86400)
    var state = makeState(repositories: [repository])
    state.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: featureWorktree.id,
        in: repository.id,
        bucket: .archived,
        item: .init(archivedAt: eightDaysAgo)
      )
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.dependencies.date = .constant(fixedDate)

    await store.send(.autoDeleteExpiredArchivedWorktrees)
  }

  @Test func setAutoDeleteDaysTriggersAutoDelete() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot,
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let fixedDate = Date(timeIntervalSince1970: 1_000_000)
    let eightDaysAgo = fixedDate.addingTimeInterval(-8 * 86400)
    var state = makeState(repositories: [repository])
    state.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: featureWorktree.id,
        in: repository.id,
        bucket: .archived,
        item: .init(archivedAt: eightDaysAgo)
      )
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.dependencies.date = .constant(fixedDate)
    store.dependencies.uuid = .incrementing
    store.exhaustivity = .off

    await store.send(.setAutoDeleteArchivedWorktreesAfterDays(.sevenDays)) {
      $0.autoDeleteArchivedWorktreesAfterDays = .sevenDays
    }
    await store.receive(\.autoDeleteExpiredArchivedWorktrees)
    await store.receive(\.deleteSidebarItemConfirmed)
  }

  @Test func autoDeleteExpiredArchivedWorktreesSkipsDeleteScriptInProgress() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot,
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let fixedDate = Date(timeIntervalSince1970: 1_000_000)
    let eightDaysAgo = fixedDate.addingTimeInterval(-8 * 86400)
    var state = makeState(repositories: [repository])
    state.autoDeleteArchivedWorktreesAfterDays = .sevenDays
    state.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: featureWorktree.id,
        in: repository.id,
        bucket: .archived,
        item: .init(archivedAt: eightDaysAgo)
      )
    }
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: featureWorktree.id]?.lifecycle = .deletingScript
    // Refresh caches so the surfaced delete-script row is in the initial
    // structure; otherwise the action's post-reduce recompute reads as a change.
    state.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.dependencies.date = .constant(fixedDate)

    await store.send(.autoDeleteExpiredArchivedWorktrees)
  }

  @Test func autoDeleteExpiredArchivedWorktreesSkipsArchivingInProgress() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot,
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let fixedDate = Date(timeIntervalSince1970: 1_000_000)
    let eightDaysAgo = fixedDate.addingTimeInterval(-8 * 86400)
    var state = makeState(repositories: [repository])
    state.autoDeleteArchivedWorktreesAfterDays = .sevenDays
    state.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: featureWorktree.id,
        in: repository.id,
        bucket: .archived,
        item: .init(archivedAt: eightDaysAgo)
      )
    }
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: featureWorktree.id]?.lifecycle = .archiving
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.dependencies.date = .constant(fixedDate)

    await store.send(.autoDeleteExpiredArchivedWorktrees)
  }

  @Test func autoDeleteExpiredArchivedWorktreesDeletesAtExactCutoff() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot,
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let fixedDate = Date(timeIntervalSince1970: 1_000_000)
    let exactlySevenDaysAgo = fixedDate.addingTimeInterval(-7 * 86400)
    var state = makeState(repositories: [repository])
    state.autoDeleteArchivedWorktreesAfterDays = .sevenDays
    state.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: featureWorktree.id,
        in: repository.id,
        bucket: .archived,
        item: .init(archivedAt: exactlySevenDaysAgo)
      )
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.dependencies.date = .constant(fixedDate)
    store.dependencies.uuid = .incrementing
    store.exhaustivity = .off

    await store.send(.autoDeleteExpiredArchivedWorktrees)
    await store.receive(\.deleteSidebarItemConfirmed)
  }

  @Test func repositoriesLoadedTriggersAutoDeleteWhenEnabled() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot,
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let fixedDate = Date(timeIntervalSince1970: 1_000_000)
    let eightDaysAgo = fixedDate.addingTimeInterval(-8 * 86400)
    var state = makeState(repositories: [repository])
    state.autoDeleteArchivedWorktreesAfterDays = .sevenDays
    state.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: featureWorktree.id,
        in: repository.id,
        bucket: .archived,
        item: .init(archivedAt: eightDaysAgo)
      )
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.dependencies.date = .constant(fixedDate)
    store.dependencies.uuid = .incrementing
    store.exhaustivity = .off

    await store.send(
      .repositoriesLoaded(
        [repository],
        failures: [],
        roots: [repository.rootURL],
        animated: false
      )
    )
    await store.receive(\.autoDeleteExpiredArchivedWorktrees)
    await store.receive(\.deleteSidebarItemConfirmed)
  }

  @Test func setAutoDeleteDaysNilDoesNotTriggerAutoDelete() async {
    let store = TestStore(initialState: makeState(repositories: [])) {
      RepositoriesFeature()
    }

    await store.send(.setAutoDeleteArchivedWorktreesAfterDays(nil))
  }

  @Test func openRepositoriesFinishedTriggersAutoDeleteWhenEnabled() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureWorktree = makeWorktree(
      id: "\(repoRoot)/feature",
      name: "feature",
      repoRoot: repoRoot,
    )
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, featureWorktree])
    let fixedDate = Date(timeIntervalSince1970: 1_000_000)
    let eightDaysAgo = fixedDate.addingTimeInterval(-8 * 86400)
    var state = makeState(repositories: [repository])
    state.autoDeleteArchivedWorktreesAfterDays = .sevenDays
    state.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: featureWorktree.id,
        in: repository.id,
        bucket: .archived,
        item: .init(archivedAt: eightDaysAgo)
      )
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.dependencies.date = .constant(fixedDate)
    store.dependencies.uuid = .incrementing
    store.exhaustivity = .off

    await store.send(
      .openRepositoriesFinished(
        [repository],
        failures: [],
        invalidRoots: [],
        roots: [repository.rootURL]
      )
    )
    await store.receive(\.autoDeleteExpiredArchivedWorktrees)
    await store.receive(\.deleteSidebarItemConfirmed)
  }

  @Test func archiveAutoPromotionDoesNotRecordHistory() async {
    // Archive of the currently-selected worktree mutates
    // `state.selection` directly (line 1570) rather than going
    // through `setSingleWorktreeSelection`, so the auto-promoted
    // next selection is intentionally NOT recorded into history.
    // A future refactor that routes auto-promotion through the
    // helper would silently start polluting the back stack —
    // this test pins the contract.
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
    store.dependencies.date = .constant(Date(timeIntervalSince1970: 1_000_000))
    store.exhaustivity = .off

    await store.send(.archiveWorktreeApply(featureWorktree.id, repository.id))
    await store.receive(\.archiveWorktreeCommit)
    #expect(store.state.worktreeHistoryBackStack == [mainWorktree.id])
    #expect(store.state.worktreeHistoryForwardStack.isEmpty)
  }
}
