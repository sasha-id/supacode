import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
@Suite(.dependency(\.date, .constant(Date(timeIntervalSince1970: 1_000))))
struct WorktreeCreationPromptParentTests {
  private let repoID: Repository.ID = "/tmp/create-wt-repo"

  private func makeStateWithPrompt(branchName: String = "") -> RepositoriesFeature.State {
    let mainWorktree = Worktree(
      id: WorktreeID("\(repoID)/main"),
      name: "main",
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: repoID.rawValue),
      repositoryRootURL: URL(fileURLWithPath: repoID.rawValue),
    )
    let repository = Repository(
      id: repoID,
      rootURL: URL(fileURLWithPath: repoID.rawValue),
      name: "create-wt-repo",
      worktrees: IdentifiedArray(uniqueElements: [mainWorktree]),
      isGitRepository: true,
    )
    var state = RepositoriesFeature.State()
    state.repositories = IdentifiedArray(uniqueElements: [repository])
    state.repositoryRoots = [repository.rootURL]
    state.worktreeCreationPrompt = WorktreeCreationPromptFeature.State(
      repositoryID: repoID,
      repositoryRootURL: URL(fileURLWithPath: repoID.rawValue),
      repositoryName: "create-wt-repo",
      automaticBaseRef: "main",
      remoteNames: [],
      branchName: branchName,
      selectedBaseRef: nil,
      fetchOrigin: false,
      defaultWorktreeBaseDirectory: "/tmp/create-wt-repo/.worktrees",
    )
    return state
  }

  private func makeStore(
    initialState: RepositoriesFeature.State
  ) -> TestStoreOf<RepositoriesFeature> {
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.date = .constant(Date(timeIntervalSince1970: 0))
    }
    store.exhaustivity = .off
    return store
  }

  @Test func submitThreadsUpstreamThroughToTheCreatedWorktree() async {
    struct SetUpstreamInvocation: Equatable {
      let branch: String
      let upstream: String
      let root: URL
    }
    let observedSetUpstream = LockIsolated<SetUpstreamInvocation?>(nil)
    let createdWorktree = Worktree(
      id: WorktreeID("\(repoID)/feature-x"),
      name: "feature/x",
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: "\(repoID)/feature-x"),
      repositoryRootURL: URL(fileURLWithPath: repoID.rawValue),
    )
    var state = makeStateWithPrompt()
    // The real UI builds the submit payload from prompt state; keep them in sync.
    state.worktreeCreationPrompt?.selectedUpstream = .branch("origin/feature-x")
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isValidBranchName = { _, _ in true }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.upstreamBranchExists = { _, _ in true }
      $0.gitClient.setUpstreamBranch = { branch, upstream, root in
        observedSetUpstream.setValue(SetUpstreamInvocation(branch: branch, upstream: upstream, root: root))
      }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree] }
    }
    store.exhaustivity = .off

    await store.send(
      .worktreeCreationPrompt(
        .presented(
          .delegate(
            .submit(
              repositoryID: repoID,
              branchName: "feature/x",
              baseRef: "origin/feature-x",
              upstream: .branch("origin/feature-x"),
              fetchOrigin: false,
              placement: WorktreePlacementOverride(name: nil, path: nil),
            )
          )))
    )
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()

    #expect(
      observedSetUpstream.value
        == SetUpstreamInvocation(
          branch: "feature/x",
          upstream: "origin/feature-x",
          root: URL(fileURLWithPath: repoID.rawValue)
        )
    )
  }

  @Test func failedUpstreamUpdateKeepsTheWorktreeAndSaysSo() async {
    let createdWorktree = Worktree(
      id: WorktreeID("\(repoID)/feature-x"),
      name: "feature/x",
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: "\(repoID)/feature-x"),
      repositoryRootURL: URL(fileURLWithPath: repoID.rawValue),
    )
    var state = makeStateWithPrompt()
    // The real UI builds the submit payload from prompt state; keep them in sync.
    state.worktreeCreationPrompt?.selectedUpstream = .branch("origin/feature-x")
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isValidBranchName = { _, _ in true }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.upstreamBranchExists = { _, _ in true }
      $0.gitClient.setUpstreamBranch = { _, _, _ in
        throw GitClientError.commandFailed(command: "git branch --set-upstream-to", message: "boom")
      }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree] }
    }
    store.exhaustivity = .off

    await store.send(
      .worktreeCreationPrompt(
        .presented(
          .delegate(
            .submit(
              repositoryID: repoID,
              branchName: "feature/x",
              baseRef: "origin/feature-x",
              upstream: .branch("origin/feature-x"),
              fetchOrigin: false,
              placement: WorktreePlacementOverride(name: nil, path: nil),
            )
          )))
    )
    // The worktree still lands; the tracking failure is only a message.
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.receive(\.showMessage)
    await store.finish()

    #expect(store.state.alert == nil)
    #expect(store.state.messages.first?.title == "Worktree created, upstream not updated")
  }

  @Test func failedUpstreamCheckAbortsWithoutCreatingOrCleaningUp() async {
    let streamStarted = LockIsolated(false)
    let removeWorktreeCalled = LockIsolated(false)
    var state = makeStateWithPrompt()
    // The real UI builds the submit payload from prompt state; keep them in sync.
    state.worktreeCreationPrompt?.selectedUpstream = .branch("origin/feature-x")
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.date = .constant(Date(timeIntervalSince1970: 0))
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isValidBranchName = { _, _ in true }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.upstreamBranchExists = { _, _ in
        throw GitClientError.commandFailed(command: "git show-ref", message: "ssh: connect refused")
      }
      $0.gitClient.removeWorktree = { worktree, _ in
        removeWorktreeCalled.setValue(true)
        return worktree.workingDirectory
      }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        streamStarted.setValue(true)
        return AsyncThrowingStream { $0.finish() }
      }
    }
    store.exhaustivity = .off

    await store.send(
      .worktreeCreationPrompt(
        .presented(
          .delegate(
            .submit(
              repositoryID: repoID,
              branchName: "feature/x",
              baseRef: nil,
              upstream: .branch("origin/feature-x"),
              fetchOrigin: false,
              placement: WorktreePlacementOverride(name: nil, path: nil),
            )
          )))
    )
    // An unverifiable upstream aborts before creation and must not trigger the
    // created-worktree cleanup.
    await store.receive(\.createRandomWorktreeFailed)
    await store.finish()

    #expect(!streamStarted.value)
    #expect(!removeWorktreeCalled.value)
    #expect(store.state.pendingWorktrees.first?.failure != nil)
  }

  @Test func aBranchOfAnotherWorktreeIsOfferedAtOnce() async {
    var state = makeStateWithPrompt(branchName: "feature/x")
    let existing = Worktree(
      id: WorktreeID("\(repoID)/feature-x"),
      name: "feature/x",
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: "\(repoID)/feature-x"),
      repositoryRootURL: URL(fileURLWithPath: repoID.rawValue),
    )
    let repository = state.repositories[id: repoID]!
    state.repositories[id: repoID] = repository.withWorktrees(repository.worktrees + [existing])
    let store = makeStore(initialState: state)

    await store.send(
      .startPromptedWorktreeCreation(
        repositoryID: repoID,
        branchName: "feature/x",
        baseRef: nil,
        fetchOrigin: false,
        placement: WorktreePlacementOverride(name: nil, path: nil),
      )
    )
    #expect(store.state.worktreeCreationPrompt?.step == .showWorktree)
    #expect(store.state.worktreeCreationPrompt?.isValidating == false)

    await store.send(.worktreeCreationPrompt(.presented(.createButtonTapped)))
    await store.receive(\.selectWorktree)
    #expect(store.state.worktreeCreationPrompt == nil)
    #expect(store.state.selection == .worktree(existing.id))
  }

  @Test(
    arguments: [
      (.reusable, .openExistingBranch), (.checkedOut(worktreePath: "/tmp/busy"), .showWorktree), (.absent, .create),
    ] as [(GitBranchAvailability, WorktreeCreationPromptFeature.Step)])
  func submitChecksTheBranchAgain(
    _ availability: GitBranchAvailability, step: WorktreeCreationPromptFeature.Step
  ) async {
    let reuse = availability != .reusable
    var state = makeStateWithPrompt(branchName: "feature/x")
    state.worktreeCreationPrompt?.branchAvailability = reuse ? .reusable : nil
    let store = makeStore(initialState: state)
    store.dependencies.gitClient.localBranchNames = { _ in ["feature/x"] }
    store.dependencies.gitClient.branchAvailability = { _, _ in availability }

    await store.send(
      .startPromptedWorktreeCreation(
        repositoryID: repoID, branchName: "feature/x", baseRef: nil, fetchOrigin: false,
        placement: WorktreePlacementOverride(name: nil, path: nil), reuseExistingBranch: reuse))
    await store.receive(\.promptedWorktreeCreationChecked)

    #expect(
      store.state.worktreeCreationPrompt?.problem?.message
        == (step == .create ? "No local branch named 'feature/x' exists." : nil))
    #expect(store.state.worktreeCreationPrompt?.step == step)
    #expect(store.state.worktreeCreationPrompt?.branchName == "feature/x")
    #expect(store.state.pendingWorktrees.isEmpty)
  }

  @Test func failedBranchCheckDoesNotReportAMissingBranch() async {
    let store = makeStore(initialState: makeStateWithPrompt(branchName: "feature/x"))
    store.exhaustivity = .off
    store.dependencies.gitClient.localBranchNames = { _ in ["feature/x"] }
    store.dependencies.gitClient.branchAvailability = { _, _ in throw CancellationError() }

    await store.send(
      .startPromptedWorktreeCreation(
        repositoryID: repoID, branchName: "feature/x", baseRef: nil, fetchOrigin: false,
        placement: WorktreePlacementOverride(name: nil, path: nil), reuseExistingBranch: true))
    await store.receive(\.promptedWorktreeCreationChecked)

    #expect(
      store.state.worktreeCreationPrompt?.problem?.message
        == "Couldn't check whether the branch is available. Try again.")
  }

  @Test func chosenReuseStartsTheCreationWithReuse() async {
    let store = makeStore(initialState: makeStateWithPrompt(branchName: "feature/x"))
    store.exhaustivity = .off
    store.dependencies.gitClient.localBranchNames = { _ in ["feature/x"] }
    store.dependencies.gitClient.branchAvailability = { _, _ in .reusable }
    // Ends the creation right after it starts.
    store.dependencies.gitClient.isValidBranchName = { _, _ in false }

    await store.send(
      .startPromptedWorktreeCreation(
        repositoryID: repoID, branchName: "feature/x", baseRef: nil, fetchOrigin: false,
        placement: WorktreePlacementOverride(name: nil, path: nil), reuseExistingBranch: true))
    await store.receive(\.promptedWorktreeCreationChecked)
    #expect(store.state.worktreeCreationPrompt == nil)
    await store.receive(\.createWorktreeInRepository)
    #expect(store.state.pendingWorktrees.first?.reusesExistingBranch == true)
    await store.receive(\.createRandomWorktreeFailed)
    await store.finish()
  }

  @Test func reloadThatPrunesPendingRowTransfersCustomizationToDiscoveredWorktree() async {
    let pendingID: Worktree.ID = "pending:test"
    var initial = makeStateWithPrompt()
    initial.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repoID,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "feature/x"),
        customization: .init(title: "Fresh", color: .red)
      )
    ]
    initial.pendingWorktrees[0].failure = RowFailure(title: "Hook failed", since: .distantPast)
    let createdWorktreeID = WorktreeID("\(repoID)/feature-x")
    let createdWorktree = Worktree(
      id: createdWorktreeID,
      name: "feature/x",
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: createdWorktreeID.rawValue),
      repositoryRootURL: URL(fileURLWithPath: repoID.rawValue),
    )
    let existingRepository = initial.repositories[id: repoID]!
    var reloadedWorktrees = existingRepository.worktrees
    reloadedWorktrees.append(createdWorktree)
    let reloadedRepository = Repository(
      id: repoID,
      rootURL: existingRepository.rootURL,
      name: existingRepository.name,
      worktrees: reloadedWorktrees,
      isGitRepository: true,
    )
    let store = makeStore(initialState: initial)

    await store.send(
      .repositoriesLoaded(
        [reloadedRepository],
        failures: [],
        roots: [existingRepository.rootURL],
        animated: false
      )
    ) {
      $0.repositories = [reloadedRepository]
      $0.repositoryRoots = [existingRepository.rootURL]
      $0.pendingWorktrees.removeAll()
      $0.isInitialLoadComplete = true
      $0.$sidebar.withLock { sidebar in
        sidebar.insert(
          worktree: createdWorktreeID,
          in: self.repoID,
          bucket: .unpinned,
          item: SidebarState.Item(title: "Fresh", color: .red),
          position: nil,
        )
      }
    }
  }

  @Test func reloadMatchesPendingRowsToDiscoveredWorktreesByName() async {
    // Two concurrent pending creations, only one of the worktrees appears in the reload.
    // The pending row whose `progress.worktreeName` matches the discovered worktree must
    // be the one pruned; the other pending row must survive, and the matched one's
    // customization must be seeded onto the discovered worktree's sidebar item.
    let pendingAID: Worktree.ID = "pending:a"
    let pendingBID: Worktree.ID = "pending:b"
    var initial = makeStateWithPrompt()
    initial.pendingWorktrees = [
      PendingWorktree(
        id: pendingAID,
        repositoryID: repoID,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "feature/a"),
        customization: .init(title: "Title A", color: .red),
      ),
      PendingWorktree(
        id: pendingBID,
        repositoryID: repoID,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "feature/b"),
        customization: .init(title: "Title B", color: .blue),
      ),
    ]
    initial.pendingWorktrees[1].failure = RowFailure(title: "Hook failed", since: .distantPast)
    let bWorktreeID = WorktreeID("\(repoID)/feature-b")
    let bWorktree = Worktree(
      id: bWorktreeID,
      name: "feature/b",
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: bWorktreeID.rawValue),
      repositoryRootURL: URL(fileURLWithPath: repoID.rawValue),
    )
    let existingRepository = initial.repositories[id: repoID]!
    var reloadedWorktrees = existingRepository.worktrees
    reloadedWorktrees.append(bWorktree)
    let reloadedRepository = Repository(
      id: repoID,
      rootURL: existingRepository.rootURL,
      name: existingRepository.name,
      worktrees: reloadedWorktrees,
      isGitRepository: true,
    )
    let store = makeStore(initialState: initial)

    await store.send(
      .repositoriesLoaded(
        [reloadedRepository],
        failures: [],
        roots: [existingRepository.rootURL],
        animated: false,
      )
    ) {
      $0.repositories = [reloadedRepository]
      $0.repositoryRoots = [existingRepository.rootURL]
      // Pending A (no matching discovered worktree) survives; pending B is pruned.
      $0.pendingWorktrees = [
        PendingWorktree(
          id: pendingAID,
          repositoryID: self.repoID,
          progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "feature/a"),
          customization: .init(title: "Title A", color: .red),
        )
      ]
      $0.isInitialLoadComplete = true
      $0.$sidebar.withLock { sidebar in
        sidebar.insert(
          worktree: bWorktreeID,
          in: self.repoID,
          bucket: .unpinned,
          item: SidebarState.Item(title: "Title B", color: .blue),
          position: nil,
        )
      }
    }
  }

  @Test func successAppliesCustomizationFromPendingRowToSidebar() async {
    let pendingID: Worktree.ID = "pending:test"
    var initial = makeStateWithPrompt()
    initial.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repoID,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "feature/x"),
        customization: .init(title: "Fresh", color: .red)
      )
    ]
    let createdWorktreeID = WorktreeID("\(repoID)/feature-x")
    let createdWorktree = Worktree(
      id: createdWorktreeID,
      name: "feature/x",
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: createdWorktreeID.rawValue),
      repositoryRootURL: URL(fileURLWithPath: repoID.rawValue),
    )
    let store = makeStore(initialState: initial)

    await store.send(
      .createRandomWorktreeSucceeded(
        createdWorktree,
        repositoryID: repoID,
        pendingID: pendingID
      )
    ) {
      $0.pendingWorktrees.removeAll()
      $0.$sidebar.withLock { sidebar in
        sidebar.insert(
          worktree: createdWorktreeID,
          in: self.repoID,
          bucket: .unpinned,
          item: SidebarState.Item(title: "Fresh", color: .red),
          position: nil,
        )
      }
    }
  }

  // MARK: - A failed creation.

  /// A creation Git refuses, in a repository that has `main` only.
  private func makeFailingStore(_ state: RepositoriesFeature.State) -> TestStoreOf<RepositoriesFeature> {
    let store = makeStore(initialState: state)
    store.dependencies.date = .constant(Date(timeIntervalSince1970: 0))
    store.dependencies.gitClient.localBranchNames = { _ in ["main"] }
    store.dependencies.gitClient.isValidBranchName = { _, _ in true }
    store.dependencies.gitClient.isBareRepository = { _ in false }
    store.dependencies.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
    store.dependencies.gitClient.remoteNames = { _ in ["origin"] }
    store.dependencies.gitClient.branchInventory = { _, _ in
      GitBranchInventory(
        localBranches: ["main"], remotes: [GitRemoteBranchGroup(name: "origin", branches: ["main"])])
    }
    store.dependencies.gitClient.ignoredFileCount = { _ in 0 }
    store.dependencies.gitClient.untrackedFileCount = { _ in 0 }
    store.dependencies.gitClient.removeWorktree = { worktree, _ in
      Issue.record("A failed creation must delete nothing")
      return worktree.workingDirectory
    }
    store.dependencies.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
      AsyncThrowingStream { $0.finish(throwing: GitClientError.commandFailed(command: "wt sw", message: "boom")) }
    }
    let worktrees = Array(state.repositories[id: repoID]!.worktrees)
    store.dependencies.gitClient.worktrees = { _ in worktrees }
    return store
  }

  @Test(.dependencies) func gitFailureKeepsInput() async throws {
    var state = makeStateWithPrompt(branchName: "feature/print-view")
    state.worktreeCreationPrompt?.automaticBaseRef = "origin/main"
    state.worktreeCreationPrompt?.selectedBaseRef = "origin/release-9"
    state.worktreeCreationPrompt?.worktreeNameOverride = "print"
    let store = makeFailingStore(state)

    await store.send(.worktreeCreationPrompt(.presented(.createButtonTapped)))
    await store.receive(\.createRandomWorktreeFailed)
    await store.finish()

    #expect(store.state.alert == nil)
    #expect(store.state.worktreeCreationPrompt == nil)
    let failed = try #require(store.state.pendingWorktrees.first)
    #expect(failed.failure?.title.contains("boom") == true)
    #expect(store.state.selection == .worktree(failed.id))
    #expect(failed.progress.titleText == "feature/print-view was not created")
    let row = try #require(store.state.sidebarItems[id: failed.id])
    #expect(row.activity == ActivityState(.failed, since: failed.failure?.since))
    #expect(store.state.selectedWorktreeSlice?.isFailedCreation == true)
    // Nothing offers to work on a worktree that is not there.
    #expect(store.state.sidebarSelectionSlice.rows.map(\.isFailedCreation) == [true])
    #expect(store.state.sidebarSelectionSlice.archiveTargets.isEmpty)
    #expect(store.state.sidebarSelectionSlice.deleteTargets.isEmpty)
    #expect(CommandPalette(AppFeature.State(repositories: store.state)).worktreeID == nil)
    let title = WorktreeToolbarTitle(row: SelectedWorktreeSlice(row), worktree: nil, repositories: store.state)
    #expect(title.isFailedCreation && !title.canOpen && !title.canRenameBranch && !title.canCustomize)
    let message = try #require(store.state.messages.first)
    #expect(message.title == "Worktree not created")
    #expect(message.subject == "feature/print-view")
    #expect(message.action == .editCreation(failed.id))

    await store.send(.messageActionTapped(message.id))
    await store.receive(\.reopenFailedCreation)
    let prompt = store.state.worktreeCreationPrompt
    #expect(prompt?.branchName == "feature/print-view")
    #expect(prompt?.worktreeNameOverride == "print")
    #expect(prompt?.selectedBaseRef == "origin/release-9")
    #expect(prompt?.problem?.field == nil)
    #expect(prompt?.problem?.message.contains("boom") == true)
    #expect(store.state.messages.isEmpty)

    // The branches tell that the chosen one is gone.
    await store.receive(\.promptedWorktreeBranchesLoaded)
    #expect(store.state.worktreeCreationPrompt?.selectedBaseRef == "origin/release-9")
    #expect(store.state.worktreeCreationPrompt?.problem == nil)
    #expect(
      store.state.worktreeCreationPrompt?.baseRefProblem
        == "This branch is no longer on the server. Pick another one.")
    await store.finish()

    // Closing the sheet keeps the row, and a new try uses the same one.
    await store.send(.worktreeCreationPrompt(.presented(.cancelButtonTapped)))
    await store.receive(\.worktreeCreationPrompt.delegate.cancel)
    #expect(store.state.pendingWorktrees.map(\.id) == [failed.id])
    await store.send(.reopenFailedCreation(failed.id))
    await store.send(.worktreeCreationPrompt(.presented(.baseRefSelected("origin/main"))))
    await store.send(.worktreeCreationPrompt(.presented(.createButtonTapped)))
    await store.receive(\.createWorktreeInRepository)
    #expect(store.state.pendingWorktrees.map(\.id) == [failed.id])
    #expect(store.state.pendingWorktrees.first?.failure == nil)
    #expect(store.state.sidebarItems[id: failed.id]?.activity.status == .creating)
    await store.receive(\.createRandomWorktreeFailed)
    await store.finish()
  }

  @Test(.dependencies) func dismissedFailureLeavesNothingBehind() async throws {
    let store = makeFailingStore(makeStateWithPrompt(branchName: "feature/x"))
    await store.send(.worktreeCreationPrompt(.presented(.createButtonTapped)))
    await store.receive(\.createRandomWorktreeFailed)
    await store.finish()

    let id = try #require(store.state.pendingWorktrees.first).id
    await store.send(.dismissFailedCreation(id))
    #expect(store.state.pendingWorktrees.isEmpty)
    #expect(store.state.sidebarItems[id: id] == nil)
    #expect(store.state.messages.isEmpty)
    // Nothing runs that would settle a cancel, so the name is free again.
    #expect(store.state.cancelledPendingWorktrees.isEmpty)
  }

  @Test(.dependencies) func aFailedRowGoesWhenItsWorktreeIsFoundAfterAll() async throws {
    let store = makeFailingStore(makeStateWithPrompt(branchName: "feature/x"))
    await store.send(.worktreeCreationPrompt(.presented(.createButtonTapped)))
    await store.receive(\.createRandomWorktreeFailed)
    await store.finish()
    let id = try #require(store.state.pendingWorktrees.first).id
    #expect(store.state.sidebarItems[id: id]?.isFailedCreation == true)

    let repository = store.state.repositories[id: repoID]!
    let made = Worktree(
      id: WorktreeID("\(repoID)/feature-x"),
      name: "feature/x",
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: "\(repoID)/feature-x"),
      repositoryRootURL: repository.rootURL
    )
    await store.send(
      .repositoriesLoaded(
        [repository.withWorktrees(repository.worktrees + [made])], failures: [], roots: [repository.rootURL],
        animated: false))
    #expect(store.state.pendingWorktrees.isEmpty)
    #expect(store.state.sidebarItems[id: id] == nil)
    #expect(store.state.sidebarItems[id: made.id] != nil)
    #expect(store.state.messages.isEmpty)
    await store.finish()
  }

  @Test(.dependencies) func cliCreationHasNoDraft() async {
    var state = makeStateWithPrompt()
    state.worktreeCreationPrompt = nil
    let store = makeFailingStore(state)

    await store.send(
      .createWorktreeInRepository(
        repositoryID: repoID, nameSource: .explicit("feature/x"), baseRefSource: .explicit(nil), fetchOrigin: false,
        pendingID: "pending:cli-1"))
    #expect(store.state.pendingWorktrees.first?.draft == nil)
    await store.receive(\.createRandomWorktreeFailed)
    #expect(store.state.pendingWorktrees.isEmpty)
    #expect(store.state.messages.first?.action == nil)
    await store.finish()
  }

  @Test(.dependencies) func addAnotherKeepsSheet() async {
    var state = makeStateWithPrompt(branchName: "feature/print-view")
    state.worktreeCreationPrompt?.addsAnother = true
    state.worktreeCreationPrompt?.selectedBaseRef = "origin/main"
    let store = makeFailingStore(state)
    let (stream, continuation) = AsyncThrowingStream.makeStream(of: GitWorktreeCreateEvent.self)
    store.dependencies.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in stream }

    await store.send(.worktreeCreationPrompt(.presented(.createButtonTapped)))
    await store.receive(\.promptedWorktreeCreationChecked)
    let prompt = store.state.worktreeCreationPrompt
    #expect(prompt?.creation?.name == "feature/print-view")
    #expect(prompt?.branchName == "")
    #expect(prompt?.suggestedName.isEmpty == false)
    #expect(prompt?.selectedBaseRef == "origin/main")
    #expect(prompt?.isValidating == false)
    #expect(store.state.pendingWorktrees.first?.draft?.branchName == "feature/print-view")

    continuation.finish(throwing: GitClientError.commandFailed(command: "wt sw", message: "boom"))
    await store.receive(\.createRandomWorktreeFailed)
    #expect(store.state.worktreeCreationPrompt?.creation?.hasFailed == true)
    await store.finish()
  }

  @Test(.dependencies) func aTakenSuggestionIsReplaced() async {
    var state = makeStateWithPrompt()
    state.worktreeCreationPrompt?.suggestedName = "swift-otter"
    let store = makeFailingStore(state)
    store.dependencies.gitClient.localBranchNames = { _ in ["swift-otter"] }

    await store.send(.worktreeCreationPrompt(.presented(.createButtonTapped)))
    await store.receive(\.createWorktreeInRepository)
    let name = store.state.pendingWorktrees.first?.progress.worktreeName
    #expect(name != nil && name != "swift-otter")
    await store.receive(\.createRandomWorktreeFailed)
    await store.finish()
  }

  @Test(.dependencies, arguments: [true, false]) func aNameFromThePaletteIsCheckedLikeATypedOne(isOpen: Bool) async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.promptForWorktreeCreation = true }
    var state = makeStateWithPrompt()
    if !isOpen { state.worktreeCreationPrompt = nil }
    let store = makeFailingStore(state)
    store.dependencies.continuousClock = ImmediateClock()
    store.dependencies.gitClient.branchAvailability = { _, _ in .reusable }

    await store.send(.createRandomWorktreeInRepository(repoID, branchName: "feature/x"))
    #expect(store.state.worktreeCreationPrompt?.branchName == "feature/x")
    await store.receive(\.worktreeCreationPrompt.branchAvailabilityLoaded)
    #expect(store.state.worktreeCreationPrompt?.step == .openExistingBranch)
    await store.finish()
  }

  @Test(.dependencies) func anotherRepositoryKeepsWhatWasTyped() async {
    var state = makeStateWithPrompt(branchName: "feature/x")
    let otherID: Repository.ID = "/tmp/create-wt-other"
    let other = Repository(
      id: otherID, rootURL: URL(fileURLWithPath: otherID.rawValue), name: "other", worktrees: [])
    state.repositories.append(other)
    state.repositoryRoots.append(other.rootURL)
    state.parkedWorktreeRequests[repoID] = .init(pendingID: nil, background: true)
    let store = makeFailingStore(state)
    store.dependencies.continuousClock = ImmediateClock()

    await store.send(.worktreeCreationPrompt(.presented(.repositorySelected(otherID))))
    await store.receive(\.worktreeCreationPrompt.delegate.selectRepository)
    #expect(store.state.worktreeCreationPrompt?.repositoryID == otherID)
    #expect(store.state.worktreeCreationPrompt?.branchName == "feature/x")
    #expect(store.state.parkedWorktreeRequests[repoID] == nil)
    #expect(store.state.parkedWorktreeRequests[otherID]?.background == true)
    await store.finish()
  }

  @Test(.dependencies, arguments: ["feature/x", ""], ["pending:cli-1", nil] as [Worktree.ID?])
  func aSheetInUseIsNotTakenOver(typed: String, pendingID: Worktree.ID?) async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.promptForWorktreeCreation = true }
    var state = makeStateWithPrompt(branchName: typed)
    state.worktreeCreationPrompt?.isValidating = typed.isEmpty
    let prompt = state.worktreeCreationPrompt
    let store = makeStore(initialState: state)

    await store.send(
      .createRandomWorktreeInRepository(repoID, branchName: "other", upstream: .unset, pendingID: pendingID))
    if let pendingID {
      await store.receive({
        guard case .cliWorktreeAckCancelled(pendingID, let message) = $0 else { return false }
        return message == "The New Worktree dialog is open. Finish or close it, then try again."
      })
    }
    #expect(store.state.worktreeCreationPrompt == prompt)
    #expect(store.state.parkedWorktreeRequests.isEmpty)
    await store.finish()
  }

  @Test(.dependencies) func aCommandKeepsItsRepositoryUntilItIsAnswered() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.promptForWorktreeCreation = true }
    var state = makeStateWithPrompt()
    state.worktreeCreationPrompt = nil
    let store = makeFailingStore(state)

    await store.send(.createRandomWorktreeInRepository(repoID, pendingID: "pending:cli-1"))
    #expect(store.state.worktreeCreationPrompt?.isRepositoryFixed == true)
    await store.send(.worktreeCreationPrompt(.presented(.set(\.addsAnother, true))))
    await store.send(.worktreeCreationPrompt(.presented(.createButtonTapped)))
    await store.receive(\.promptedWorktreeCreationChecked)
    #expect(store.state.worktreeCreationPrompt?.isRepositoryFixed == false)
    #expect(store.state.pendingWorktrees.first?.id == "pending:cli-1")
    #expect(store.state.pendingWorktrees.first?.draft?.isRepositoryFixed == false)
    await store.finish()
  }

  // MARK: - Another computer.

  private func makeRemoteState() -> RepositoriesFeature.State {
    var state = makeStateWithPrompt(branchName: "feature/x")
    state.repositories[id: repoID] = Repository(
      id: repoID, rootURL: URL(fileURLWithPath: repoID.rawValue), name: "create-wt-repo", worktrees: [],
      host: RemoteHost(alias: "build-box"))
    state.worktreeCreationPrompt?.hostAlias = "build-box"
    state.worktreeCreationPrompt?.isValidating = true
    state.worktreeCreationPrompt?.creation = .init(id: "pending:1", name: "feature/x")
    return state
  }

  @Test(.dependencies) func remoteFailureShowsInTheOpenSheet() async {
    let store = makeStore(initialState: makeRemoteState())

    await store.send(
      .createRandomWorktreeFailed(
        title: "Unable to create worktree", message: "boom", pendingID: "pending:1", previousSelection: nil,
        repositoryID: repoID))
    #expect(store.state.worktreeCreationPrompt?.branchName == "feature/x")
    #expect(store.state.worktreeCreationPrompt?.problem == .init(message: "boom"))
    #expect(store.state.worktreeCreationPrompt?.isValidating == false)
    #expect(store.state.messages.isEmpty)
    // The creation always ends with this; after a failure the sheet stays.
    await store.send(.worktreeCreationSettled("pending:1"))
    #expect(store.state.worktreeCreationPrompt != nil)
  }

  @Test(.dependencies) func remoteSuccessClosesTheSheet() async {
    let store = makeStore(initialState: makeRemoteState())

    await store.send(.worktreeCreationSettled("pending:1"))
    #expect(store.state.worktreeCreationPrompt == nil)
  }
}
