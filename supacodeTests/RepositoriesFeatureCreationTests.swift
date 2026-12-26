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
@Suite(.dependency(\.date, .constant(Date(timeIntervalSince1970: 1_000))))
struct RepositoriesFeatureCreationTests: RepositoriesFeatureTestSupport {
  @Test func createRandomWorktreeWithoutRepositoriesShowsAMessage() async {
    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    }

    await store.send(.createRandomWorktree) {
      $0.messages = [
        .failure("Unable to create worktree", detail: "Open a repository to create a worktree.")
      ]
    }
  }

  @Test func createRandomWorktreeInRepositoryWithPromptEnabledPresentsPrompt() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.reconcileSidebarForTesting()
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.remoteNames = { _ in ["origin"] }
      $0.gitClient.branchInventory = { _, _ in
        GitBranchInventory(
          localBranches: ["dev", "main"],
          remotes: [GitRemoteBranchGroup(name: "origin", branches: ["dev", "main"])]
        )
      }
    }

    // The suggested name is random.
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    // Shown before Git has answered.
    let prompt = store.state.worktreeCreationPrompt
    #expect(prompt?.repositoryID == repository.id)
    #expect(prompt?.repositories == [.init(id: repository.id, title: repository.name)])
    #expect(prompt?.suggestedName.isEmpty == false)
    #expect(prompt?.fetchOrigin == true)
    #expect(prompt?.defaultWorktreeBaseDirectory == expectedDefaultWorktreeBaseDirectory(for: repository.rootURL))
    #expect(prompt?.branches == nil)
    await store.receive(\.promptedWorktreeCreationDataLoaded)
    #expect(store.state.worktreeCreationPrompt?.automaticBaseRef == "origin/main")
    #expect(store.state.worktreeCreationPrompt?.remoteNames == ["origin"])
    await store.receive(\.promptedWorktreeBranchesLoaded)
    #expect(store.state.worktreeCreationPrompt?.branches?.remote == ["origin/dev", "origin/main"])
    #expect(store.state.worktreeCreationPrompt?.branches?.local == ["dev", "main"])
  }

  @Test func createRandomWorktreePromptUsesCustomizedRepositoryTitle() async {
    // A repo root no other test uses: the sidebar is process-global shared
    // storage, and a parallel test rewriting the shared "/tmp/repo" section
    // would wipe the customized title mid-flight.
    let repoRoot = "/tmp/custom-titled-repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.reconcileSidebarForTesting()
    initialState.$sidebar.withLock { sidebar in
      sidebar.sections[repository.id, default: .init()].title = "Backend"
    }
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.remoteNames = { _ in ["origin"] }
      $0.gitClient.branchInventory = { _, _ in GitBranchInventory() }
    }
    // The prompt path parks the request and re-seeds shared state on send, so
    // only the title is pinned here; the full prompt state is covered by
    // `createRandomWorktreeInRepositoryWithPromptEnabledPresentsPrompt`.
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    await store.receive(\.promptedWorktreeCreationDataLoaded)

    // The dialog names the repository by its customized title, like the sidebar.
    #expect(store.state.worktreeCreationPrompt?.repositoryName == "Backend")
  }

  /// `repositoryName(for:)` is the shared display-name lookup behind the
  /// detail header, the palette, the pane window title, and the script /
  /// trash alerts, so it resolves the customized title like the sidebar does.
  @Test func repositoryNameResolvesCustomizedTitles() {
    let gitRoot = "/tmp/named-git-repo"
    let folderRoot = "/tmp/named-folder-repo"
    let gitRepository = makeRepository(
      id: gitRoot,
      name: "named-git-repo",
      worktrees: [makeWorktree(id: gitRoot, name: "main", repoRoot: gitRoot)]
    )
    let folderID = Repository.folderWorktreeID(for: URL(fileURLWithPath: folderRoot))
    let folderRepository = Repository(
      id: RepositoryID(folderRoot),
      rootURL: URL(fileURLWithPath: folderRoot),
      name: "named-folder-repo",
      worktrees: [makeWorktree(id: folderRoot, name: "named-folder-repo", repoRoot: folderRoot)],
      isGitRepository: false
    )
    var state = makeState(repositories: [gitRepository, folderRepository])
    state.$sidebar.withLock { sidebar in
      sidebar.sections[gitRepository.id, default: .init()].title = "Backend"
      sidebar.setCustomization(title: "Files", color: nil, worktree: folderID, in: folderRepository.id)
    }

    #expect(state.repositoryName(for: gitRepository.id) == "Backend")
    #expect(state.repositoryName(for: folderRepository.id) == "Files")
    #expect(state.repositoryName(for: "/tmp/not-in-the-roster") == nil)
  }

  @Test func promptedWorktreeBranchesLoadedResetsStalePersistedBaseRef() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var state = makeState(repositories: [repository])
    state.worktreeCreationPrompt = WorktreeCreationPromptFeature.State(
      repositoryID: repository.id,
      repositoryRootURL: repository.rootURL,
      repositoryName: repository.name,
      automaticBaseRef: "origin/main",
      remoteNames: ["origin"],
      branchName: "feature/new",
      selectedBaseRef: "origin/deleted-branch",
      fetchOrigin: true,
      defaultWorktreeBaseDirectory: "/tmp/repo/.worktrees"
    )
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    let inventory = GitBranchInventory(
      localBranches: ["main"],
      remotes: [GitRemoteBranchGroup(name: "origin", branches: ["main"])]
    )
    await store.send(.promptedWorktreeBranchesLoaded(repositoryID: repository.id, inventory: inventory)) {
      $0.worktreeCreationPrompt?.branches = BranchList(inventory, automatic: "origin/main")
      $0.worktreeCreationPrompt?.selectedBaseRef = nil
    }
  }

  @Test func promptedWorktreeBranchesLoadedKeepsPersistedBaseRefPresentInInventory() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var state = makeState(repositories: [repository])
    state.worktreeCreationPrompt = WorktreeCreationPromptFeature.State(
      repositoryID: repository.id,
      repositoryRootURL: repository.rootURL,
      repositoryName: repository.name,
      automaticBaseRef: "origin/main",
      remoteNames: ["origin"],
      branchName: "feature/new",
      selectedBaseRef: "origin/dev",
      fetchOrigin: true,
      defaultWorktreeBaseDirectory: "/tmp/repo/.worktrees"
    )
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    let inventory = GitBranchInventory(
      localBranches: ["main"],
      remotes: [GitRemoteBranchGroup(name: "origin", branches: ["dev", "main"])]
    )
    await store.send(.promptedWorktreeBranchesLoaded(repositoryID: repository.id, inventory: inventory)) {
      $0.worktreeCreationPrompt?.branches = BranchList(inventory, automatic: "origin/main")
    }
  }

  @Test func promptedWorktreeBranchesLoadedKeepsAndMarksADeadUpstream() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var state = makeState(repositories: [repository])
    state.worktreeCreationPrompt = WorktreeCreationPromptFeature.State(
      repositoryID: repository.id,
      repositoryRootURL: repository.rootURL,
      repositoryName: repository.name,
      automaticBaseRef: "origin/main",
      remoteNames: ["origin"],
      branchName: "feature/new",
      selectedBaseRef: nil,
      selectedUpstream: .branch("origin/tpyo"),
      fetchOrigin: true,
      defaultWorktreeBaseDirectory: "/tmp/repo/.worktrees"
    )
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    let inventory = GitBranchInventory(
      localBranches: ["main"],
      remotes: [GitRemoteBranchGroup(name: "origin", branches: ["main"])]
    )
    await store.send(.promptedWorktreeBranchesLoaded(repositoryID: repository.id, inventory: inventory)) {
      $0.worktreeCreationPrompt?.branches = BranchList(inventory, automatic: "origin/main")
      $0.worktreeCreationPrompt?.showAdvancedOptions = true
    }
    #expect(store.state.worktreeCreationPrompt?.selectedUpstream == .branch("origin/tpyo"))
    #expect(store.state.worktreeCreationPrompt?.upstreamProblem == "This branch was not found. Pick another one.")
    #expect(store.state.worktreeCreationPrompt?.isStepDisabled == true)
  }

  @Test func promptedWorktreeBranchesLoadedKeepsSeededUpstreamPresentInInventory() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var state = makeState(repositories: [repository])
    state.worktreeCreationPrompt = WorktreeCreationPromptFeature.State(
      repositoryID: repository.id,
      repositoryRootURL: repository.rootURL,
      repositoryName: repository.name,
      automaticBaseRef: "origin/main",
      remoteNames: ["origin"],
      branchName: "feature/new",
      selectedBaseRef: nil,
      selectedUpstream: .branch("origin/dev"),
      fetchOrigin: true,
      defaultWorktreeBaseDirectory: "/tmp/repo/.worktrees"
    )
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    let inventory = GitBranchInventory(
      localBranches: ["main"],
      remotes: [GitRemoteBranchGroup(name: "origin", branches: ["dev", "main"])]
    )
    await store.send(.promptedWorktreeBranchesLoaded(repositoryID: repository.id, inventory: inventory)) {
      $0.worktreeCreationPrompt?.branches = BranchList(inventory, automatic: "origin/main")
    }
  }

  @Test func promptedWorktreeBranchesLoadedKeepsQualifiedSeededUpstream() async {
    // The inventory carries short names only, so a refs/-qualified upstream is
    // exempt from reconciliation; the pre-flight validates it instead.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var state = makeState(repositories: [repository])
    state.worktreeCreationPrompt = WorktreeCreationPromptFeature.State(
      repositoryID: repository.id,
      repositoryRootURL: repository.rootURL,
      repositoryName: repository.name,
      automaticBaseRef: "origin/main",
      remoteNames: ["origin"],
      branchName: "feature/new",
      selectedBaseRef: nil,
      selectedUpstream: .branch("refs/heads/main"),
      fetchOrigin: true,
      defaultWorktreeBaseDirectory: "/tmp/repo/.worktrees"
    )
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    let inventory = GitBranchInventory(
      localBranches: ["main"],
      remotes: [GitRemoteBranchGroup(name: "origin", branches: ["main"])]
    )
    await store.send(.promptedWorktreeBranchesLoaded(repositoryID: repository.id, inventory: inventory)) {
      $0.worktreeCreationPrompt?.branches = BranchList(inventory, automatic: "origin/main")
    }
  }

  @Test func promptedWorktreeBranchesLoadedKeepsBaseRefWhenInventoryEmpty() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var state = makeState(repositories: [repository])
    state.worktreeCreationPrompt = WorktreeCreationPromptFeature.State(
      repositoryID: repository.id,
      repositoryRootURL: repository.rootURL,
      repositoryName: repository.name,
      automaticBaseRef: "origin/main",
      remoteNames: ["origin"],
      branchName: "feature/new",
      selectedBaseRef: "origin/dev",
      fetchOrigin: true,
      defaultWorktreeBaseDirectory: "/tmp/repo/.worktrees"
    )
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    // A failed inventory load surfaces as empty; it must not wipe a valid ref.
    await store.send(
      .promptedWorktreeBranchesLoaded(repositoryID: repository.id, inventory: GitBranchInventory())
    ) {
      $0.worktreeCreationPrompt?.branches = BranchList(GitBranchInventory(), automatic: "origin/main")
    }
  }

  @Test func promptedWorktreeBranchesLoadedListsRemoteBranchesWithoutLocalOnes() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var state = makeState(repositories: [repository])
    state.worktreeCreationPrompt = WorktreeCreationPromptFeature.State(
      repositoryID: repository.id,
      repositoryRootURL: repository.rootURL,
      repositoryName: repository.name,
      automaticBaseRef: "origin/main",
      remoteNames: ["origin"],
      branchName: "feature/new",
      selectedBaseRef: nil,
      fetchOrigin: true,
      defaultWorktreeBaseDirectory: "/tmp/repo/.worktrees"
    )
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    let inventory = GitBranchInventory(
      localBranches: [],
      remotes: [GitRemoteBranchGroup(name: "origin", branches: ["main"])]
    )
    await store.send(.promptedWorktreeBranchesLoaded(repositoryID: repository.id, inventory: inventory)) {
      $0.worktreeCreationPrompt?.branches = BranchList(inventory, automatic: "origin/main")
    }
  }

  @Test func promptedWorktreeCreationCancelDismissesPrompt() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var state = makeState(repositories: [repository])
    state.worktreeCreationPrompt = WorktreeCreationPromptFeature.State(
      repositoryID: repository.id,
      repositoryRootURL: repository.rootURL,
      repositoryName: repository.name,
      automaticBaseRef: "origin/main",
      remoteNames: ["origin"],
      branchName: "feature/new-branch",
      selectedBaseRef: nil,
      fetchOrigin: true,
      defaultWorktreeBaseDirectory: "/tmp/repo/.worktrees"
    )
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.worktreeCreationPrompt(.presented(.delegate(.cancel)))) {
      $0.worktreeCreationPrompt = nil
    }
  }

  @Test(.dependencies) func promptedWorktreeCreationSubmitThreadsFetchOrigin() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/feature-new",
      name: "feature/new",
      repoRoot: repoRoot,
    )
    let fetchedRemote = LockIsolated<String?>(nil)
    var state = makeState(repositories: [repository])
    state.worktreeCreationPrompt = WorktreeCreationPromptFeature.State(
      repositoryID: repository.id,
      repositoryRootURL: repository.rootURL,
      repositoryName: repository.name,
      automaticBaseRef: "origin/main",
      remoteNames: ["origin"],
      branchName: "feature/new",
      selectedBaseRef: nil,
      fetchOrigin: true,
      defaultWorktreeBaseDirectory: "/tmp/repo/.worktrees"
    )
    state.reconcileSidebarForTesting()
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
      $0.gitClient.remoteNames = { _ in ["origin"] }
      $0.gitClient.fetchRemote = { remote, _ in
        fetchedRemote.withValue { $0 = remote }
      }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(
      .worktreeCreationPrompt(
        .presented(
          .delegate(
            .submit(
              repositoryID: repository.id,
              branchName: "feature/new",
              baseRef: nil,
              upstream: .automatic,
              fetchOrigin: true,
              placement: WorktreePlacementOverride(name: nil, path: nil)
            )
          )
        )
      )
    )
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()

    #expect(fetchedRemote.value == "origin")
  }

  @Test func startPromptedWorktreeCreationWithDuplicateLocalBranchShowsValidation() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var state = makeState(repositories: [repository])
    state.worktreeCreationPrompt = WorktreeCreationPromptFeature.State(
      repositoryID: repository.id,
      repositoryRootURL: repository.rootURL,
      repositoryName: repository.name,
      automaticBaseRef: "origin/main",
      remoteNames: ["origin"],
      branchName: "feature/existing",
      selectedBaseRef: nil,
      fetchOrigin: true,
      defaultWorktreeBaseDirectory: "/tmp/repo/.worktrees"
    )
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.localBranchNames = { _ in ["feature/existing"] }
    }

    await store.send(
      .startPromptedWorktreeCreation(
        repositoryID: repository.id,
        branchName: "feature/existing",
        baseRef: nil,
        fetchOrigin: true,
        placement: WorktreePlacementOverride(name: nil, path: nil)
      )
    ) {
      $0.worktreeCreationPrompt?.problem = nil
      $0.worktreeCreationPrompt?.isValidating = true
    }
    await store.receive(\.promptedWorktreeCreationChecked) {
      $0.worktreeCreationPrompt?.problem = .init(field: .name, message: "Branch name already exists.")
      $0.worktreeCreationPrompt?.branchAvailability = .absent
      $0.worktreeCreationPrompt?.isValidating = false
    }
  }

  @Test func createRandomWorktreeInRepositoryLatestPromptRequestWins() async {
    actor PromptLoadGate {
      var continuation: CheckedContinuation<Void, Never>?

      func wait() async {
        await withCheckedContinuation { continuation in
          self.continuation = continuation
        }
      }

      func waitUntilArmed() async {
        while continuation == nil {
          await Task.yield()
        }
      }

      func resume() {
        continuation?.resume()
        continuation = nil
      }
    }

    let repoRootA = "/tmp/repo-a"
    let repoRootB = "/tmp/repo-b"
    let promptLoadGate = PromptLoadGate()
    let repoA = makeRepository(
      id: repoRootA,
      worktrees: [makeWorktree(id: repoRootA, name: "main", repoRoot: repoRootA)]
    )
    let repoB = makeRepository(
      id: repoRootB,
      worktrees: [makeWorktree(id: repoRootB, name: "main", repoRoot: repoRootB)]
    )
    var initialState = makeState(repositories: [repoA, repoB])
    initialState.reconcileSidebarForTesting()
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.automaticWorktreeBaseRef = { root in
        if root.path(percentEncoded: false) == repoRootA {
          await promptLoadGate.wait()
        }
        return "origin/main"
      }
      $0.gitClient.remoteNames = { _ in ["origin"] }
      $0.gitClient.branchInventory = { _, _ in
        GitBranchInventory(
          localBranches: ["main"],
          remotes: [GitRemoteBranchGroup(name: "origin", branches: ["main"])]
        )
      }
    }

    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repoA.id))
    await promptLoadGate.waitUntilArmed()
    await store.send(.createRandomWorktreeInRepository(repoB.id))
    await promptLoadGate.resume()
    await store.receive(\.promptedWorktreeCreationDataLoaded)
    await store.receive(\.promptedWorktreeBranchesLoaded)
    #expect(store.state.worktreeCreationPrompt?.repositoryID == repoB.id)
    #expect(store.state.worktreeCreationPrompt?.automaticBaseRef == "origin/main")
    #expect(store.state.worktreeCreationPrompt?.branches != nil)
    await store.finish()
  }

  @Test func promptedWorktreeCreationCancelDuringValidationStopsCreation() async {
    let validationClock = TestClock()
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var state = makeState(repositories: [repository])
    state.worktreeCreationPrompt = WorktreeCreationPromptFeature.State(
      repositoryID: repository.id,
      repositoryRootURL: repository.rootURL,
      repositoryName: repository.name,
      automaticBaseRef: "origin/main",
      remoteNames: ["origin"],
      branchName: "feature/new-branch",
      selectedBaseRef: nil,
      fetchOrigin: true,
      defaultWorktreeBaseDirectory: "/tmp/repo/.worktrees"
    )
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.localBranchNames = { _ in
        try? await validationClock.sleep(for: .seconds(1))
        return []
      }
    }

    await store.send(
      .startPromptedWorktreeCreation(
        repositoryID: repository.id,
        branchName: "feature/new-branch",
        baseRef: nil,
        fetchOrigin: true,
        placement: WorktreePlacementOverride(name: nil, path: nil)
      )
    ) {
      $0.worktreeCreationPrompt?.problem = nil
      $0.worktreeCreationPrompt?.isValidating = true
    }
    await store.send(.worktreeCreationPrompt(.presented(.delegate(.cancel)))) {
      $0.worktreeCreationPrompt = nil
    }
    await validationClock.advance(by: .seconds(1))
    await store.finish()
  }

  @Test func createWorktreeInRepositoryWithInvalidBranchNameFails() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.isValidBranchName = { _, _ in false }
      $0.gitClient.localBranchNames = { _ in [] }
    }
    store.exhaustivity = .off

    let expectedDetail = "A branch name cannot contain two dots in a row."

    await store.send(
      .createWorktreeInRepository(
        repositoryID: repository.id,
        nameSource: .explicit("../../Desktop"),
        baseRefSource: .repositorySetting,
        fetchOrigin: false
      )
    )
    await store.receive(\.createRandomWorktreeFailed)
    #expect(store.state.messages.map(\.detail) == [expectedDetail])
    #expect(store.state.pendingWorktrees.isEmpty)
    await store.finish()
  }

  /// Name, base and upstream.
  @Test(
    .dependencies,
    arguments: [
      ["feature/x", "-D", nil], ["feature/x", "main", "--force"], ["feature x", nil, nil], ["-x", nil, nil],
    ] as [[String?]], [nil, "build-box"])
  func aRequestGitCouldMisreadIsRefusedBeforeAnyGit(request: [String?], host: String?) async {
    let repoRoot = "/tmp/repo"
    var repository = makeRepository(id: repoRoot, worktrees: [])
    if let host {
      repository = Repository(
        id: repository.id, rootURL: repository.rootURL, name: "repo", worktrees: [], host: RemoteHost(alias: host))
    }
    // No git client is set up, so any call to it fails the test.
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(
      .createWorktreeInRepository(
        repositoryID: repository.id, nameSource: .explicit(request[0] ?? ""), baseRefSource: .explicit(request[1]),
        upstream: request[2].map { .branch($0) } ?? .automatic, fetchOrigin: false,
        pendingID: "pending:cli-1"))
    await store.receive(\.createRandomWorktreeFailed)
    #expect(store.state.messages.first?.detail?.isEmpty == false)
    #expect(store.state.pendingWorktrees.isEmpty)
    await store.finish()
  }

  /// `repo worktree-new` never reaches the deeplink select gate, so its opt-out
  /// is asserted on its own path: the pending row must not take the selection.
  @Test func backgroundCreateWorktreeInRepositoryLeavesSelectionAlone() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let pendingID: Worktree.ID = "pending:00000000-0000-0000-0000-000000000001"
    let validationClock = TestClock()
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .constant(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
      $0.gitClient.localBranchNames = { _ in
        try await validationClock.sleep(for: .seconds(1))
        return []
      }
      $0.gitClient.isValidBranchName = { _, _ in false }
    }
    store.exhaustivity = .off

    await store.send(
      RepositoriesFeature.Action.createWorktreeInRepository(
        repositoryID: repository.id,
        nameSource: .explicit("feature/new-branch"),
        baseRefSource: .repositorySetting,
        fetchOrigin: false,
        background: true
      )
    )
    #expect(store.state.selection != SidebarSelection.worktree(pendingID))
    #expect(store.state.sidebarSelectedWorktreeIDs.contains(pendingID) == false)
    #expect(store.state.pendingWorktrees.first?.background == true)
    await store.finish()
  }

  @Test func createWorktreeInRepositoryPreservesExplicitNameDuringInitialProgressUpdate() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let pendingID: Worktree.ID = "pending:00000000-0000-0000-0000-000000000001"
    let validationClock = TestClock()
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .constant(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
      $0.gitClient.localBranchNames = { _ in
        try await validationClock.sleep(for: .seconds(1))
        return []
      }
      $0.gitClient.isValidBranchName = { _, _ in false }
    }

    let expectedDetail = "Enter a valid git branch name and try again."

    await store.send(
      RepositoriesFeature.Action.createWorktreeInRepository(
        repositoryID: repository.id,
        nameSource: .explicit("feature/new-branch"),
        baseRefSource: .repositorySetting,
        fetchOrigin: false
      )
    ) {
      $0.pendingWorktrees = [
        PendingWorktree(
          id: pendingID,
          repositoryID: repository.id,
          progress: WorktreeCreationProgress(
            stage: .loadingLocalBranches,
            worktreeName: "feature/new-branch"
          ),
          startedAt: Date(timeIntervalSince1970: 1_000)
        )
      ]
      $0.selection = SidebarSelection.worktree(pendingID)
      $0.sidebarSelectedWorktreeIDs = [pendingID]
      $0.reconcileSidebarForTesting()
    }

    await store.receive(\.pendingWorktreeProgressUpdated)
    #expect(
      store.state.pendingWorktrees[0].progress
        == WorktreeCreationProgress(
          stage: .loadingLocalBranches,
          worktreeName: "feature/new-branch"
        ))

    await validationClock.advance(by: .seconds(1))

    await store.receive(\.createRandomWorktreeFailed) {
      $0.pendingWorktrees = []
      $0.selection = nil
      $0.sidebarSelectedWorktreeIDs = []
      $0.messages = [
        SidebarMessage(
          id: RepositoriesFeature.creationMessageID(pendingID), kind: .failure, title: "Worktree not created",
          subject: .init("feature/new-branch"), detail: expectedDetail)
      ]
      $0.reconcileSidebarForTesting()
    }
    await store.finish()
  }

  @Test func createRandomWorktreeFailedDeletesNothing() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let removed = LockIsolated(false)
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.removeWorktree = { _, _ in
        removed.withValue { $0 = true }
        return URL(fileURLWithPath: "/tmp/removed")
      }
      $0.gitClient.worktrees = { _ in [mainWorktree] }
    }

    let expectedDetail = "boom"

    await store.send(
      .createRandomWorktreeFailed(
        title: "Unable to create worktree",
        message: "boom",
        pendingID: "pending:1",
        previousSelection: nil,
        repositoryID: repository.id
      )
    ) {
      $0.messages = [
        SidebarMessage(
          id: RepositoriesFeature.creationMessageID("pending:1"), kind: .failure, title: "Worktree not created",
          subject: nil, detail: expectedDetail)
      ]
      $0.applyPostReduceCacheRecomputes()
    }
    await store.finish()
    #expect(removed.value == false)
  }

  @Test(.dependencies) func createRandomWorktreeInRepositoryStreamsOutputLines() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter",
      name: "swift-otter",
      repoRoot: repoRoot
    )
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.promptForWorktreeCreation = false }
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 2 }
      $0.gitClient.untrackedFileCount = { _ in 1 }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.outputLine(ShellStreamLine(source: .stderr, text: "[1/2] copy .env")))
          continuation.yield(.outputLine(ShellStreamLine(source: .stderr, text: "[2/2] copy .cache")))
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: createdWorktree.id]?.shouldFocusTerminal = true
    }
    await store.finish()

    #expect(store.state.pendingWorktrees.isEmpty)
    #expect(store.state.selection == .worktree(createdWorktree.id))
    #expect(store.state.sidebarSelectedWorktreeIDs == [createdWorktree.id])
    #expect(store.state.sidebarItems[id: createdWorktree.id]?.lifecycle == .pending)
    #expect(store.state.sidebarItems[id: createdWorktree.id]?.shouldFocusTerminal == true)
    #expect(store.state.repositories[id: repository.id]?.worktrees[id: createdWorktree.id] != nil)
    #expect(store.state.messages.isEmpty)
  }

  @Test(.dependencies) func createWorktreeWithSupaignoreFiltersCopyAndSkipsWtCopy() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      $0.global.promptForWorktreeCreation = false
      $0.global.copyIgnoredOnWorktreeCreate = true
      $0.global.copyUntrackedOnWorktreeCreate = true
    }
    let plan = WorktreeCopyPlan.survivors(
      ignoredCandidates: ["a.o"], untrackedCandidates: [".env", "config"], excluded: [])
    let wtFlags = LockIsolated<(ignored: Bool, untracked: Bool)?>(nil)
    let copiedPlan = LockIsolated<WorktreeCopyPlan?>(nil)
    let rawCountCalled = LockIsolated(false)
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      // When supaignore is active the counts must come from the plan, never the
      // raw ignored/untracked probes.
      $0.gitClient.ignoredFileCount = { _ in
        rawCountCalled.setValue(true)
        return 99
      }
      $0.gitClient.untrackedFileCount = { _ in
        rawCountCalled.setValue(true)
        return 99
      }
      $0.gitClient.resolveSupaignore = { _, _, _, _ in .resolved(EffectiveSupaignorePatterns("node_modules/\n")!) }
      $0.gitClient.worktreeCopyPlan = { _, _, _, _ in plan }
      $0.gitClient.copyWorktreeArtifacts = { copiedPlanValue, _, _ in
        copiedPlan.withValue { $0 = copiedPlanValue }
        return WorktreeArtifactCopier.Outcome(copied: 1, failed: 0, firstErrorDescription: nil)
      }
      $0.gitClient.createWorktreeStream = { _, _, _, copyIgnored, copyUntracked, _, _ in
        wtFlags.withValue { $0 = (copyIgnored, copyUntracked) }
        return AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()

    // `wt` copies nothing; Supacode copies the exact survivor plan itself.
    #expect(wtFlags.value?.ignored == false)
    #expect(wtFlags.value?.untracked == false)
    #expect(copiedPlan.value == plan)
    #expect(rawCountCalled.value == false)
    #expect(store.state.messages.isEmpty)
  }

  @Test(.dependencies) func createWorktreeWithoutSupaignoreDelegatesCopyToWt() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      $0.global.promptForWorktreeCreation = false
      $0.global.copyUntrackedOnWorktreeCreate = true
    }
    let wtFlags = LockIsolated<(ignored: Bool, untracked: Bool)?>(nil)
    let copyCalled = LockIsolated(false)
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 1 }
      // `resolveSupaignore` defaults to nil (no filter), so the copy delegates
      // to `wt` exactly as before.
      $0.gitClient.copyWorktreeArtifacts = { _, _, _ in
        copyCalled.withValue { $0 = true }
        return WorktreeArtifactCopier.Outcome(copied: 0, failed: 0, firstErrorDescription: nil)
      }
      $0.gitClient.createWorktreeStream = { _, _, _, copyIgnored, copyUntracked, _, _ in
        wtFlags.withValue { $0 = (copyIgnored, copyUntracked) }
        return AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()

    #expect(wtFlags.value?.ignored == false)
    #expect(wtFlags.value?.untracked == true)
    #expect(copyCalled.value == false)
  }

  @Test(.dependencies) func supaignoreCopyFailureSurfacesNonFatalAdvisory() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      $0.global.promptForWorktreeCreation = false
      $0.global.copyUntrackedOnWorktreeCreate = true
    }
    let plan = WorktreeCopyPlan.survivors(
      ignoredCandidates: [], untrackedCandidates: [".env", "config"], excluded: [])
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.resolveSupaignore = { _, _, _, _ in .resolved(EffectiveSupaignorePatterns("node_modules/\n")!) }
      $0.gitClient.worktreeCopyPlan = { _, _, _, _ in plan }
      $0.gitClient.copyWorktreeArtifacts = { _, _, _ in
        WorktreeArtifactCopier.Outcome(copied: 0, failed: 2, firstErrorDescription: "boom")
      }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.receive(\.showMessage)
    await store.finish()

    // The worktree still lands; the copy failure is only an advisory.
    #expect(store.state.repositories[id: repository.id]?.worktrees[id: createdWorktree.id] != nil)
    #expect(store.state.messages.first?.title == "Worktree created, some files not copied")
  }

  @Test(.dependencies) func supaignorePlanFailureCopiesNothingAndAdvises() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      $0.global.promptForWorktreeCreation = false
      $0.global.copyUntrackedOnWorktreeCreate = true
    }
    let wtFlags = LockIsolated<(ignored: Bool, untracked: Bool)?>(nil)
    let copyCalled = LockIsolated(false)
    struct PlanError: LocalizedError { var errorDescription: String? { "planboom" } }
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.resolveSupaignore = { _, _, _, _ in .resolved(EffectiveSupaignorePatterns("node_modules/\n")!) }
      $0.gitClient.worktreeCopyPlan = { _, _, _, _ in throw PlanError() }
      $0.gitClient.copyWorktreeArtifacts = { _, _, _ in
        copyCalled.withValue { $0 = true }
        return WorktreeArtifactCopier.Outcome(copied: 0, failed: 0, firstErrorDescription: nil)
      }
      $0.gitClient.createWorktreeStream = { _, _, _, copyIgnored, copyUntracked, _, _ in
        wtFlags.withValue { $0 = (copyIgnored, copyUntracked) }
        return AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.receive(\.showMessage)
    await store.finish()

    // Never fall back to wt's unfiltered copy, and never run the copier.
    #expect(wtFlags.value?.ignored == false)
    #expect(wtFlags.value?.untracked == false)
    #expect(copyCalled.value == false)
    #expect(store.state.repositories[id: repository.id]?.worktrees[id: createdWorktree.id] != nil)
    #expect(store.state.messages.first?.title == "Worktree created, some files not copied")
    #expect(store.state.messages.first?.detail == "The filtered file copy was skipped: planboom")
  }

  @Test(.dependencies) func supaignoreResolutionFailureFailsSafe() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      $0.global.promptForWorktreeCreation = false
      $0.global.copyUntrackedOnWorktreeCreate = true
    }
    let wtFlags = LockIsolated<(ignored: Bool, untracked: Bool)?>(nil)
    let planCalled = LockIsolated(false)
    let copyCalled = LockIsolated(false)
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      // A read failure must NOT fall back to wt's unfiltered copy.
      $0.gitClient.resolveSupaignore = { _, _, _, _ in .failed(reason: "permission denied") }
      $0.gitClient.worktreeCopyPlan = { _, _, _, _ in
        planCalled.withValue { $0 = true }
        return .survivors(ignoredCandidates: [], untrackedCandidates: [], excluded: [])
      }
      $0.gitClient.copyWorktreeArtifacts = { _, _, _ in
        copyCalled.withValue { $0 = true }
        return WorktreeArtifactCopier.Outcome(copied: 0, failed: 0, firstErrorDescription: nil)
      }
      $0.gitClient.createWorktreeStream = { _, _, _, copyIgnored, copyUntracked, _, _ in
        wtFlags.withValue { $0 = (copyIgnored, copyUntracked) }
        return AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.receive(\.showMessage)
    await store.finish()

    #expect(wtFlags.value?.ignored == false)
    #expect(wtFlags.value?.untracked == false)
    #expect(planCalled.value == false)
    #expect(copyCalled.value == false)
    #expect(store.state.repositories[id: repository.id]?.worktrees[id: createdWorktree.id] != nil)
    #expect(store.state.messages.first?.title == "Worktree created, some files not copied")
    #expect(
      store.state.messages.first?.detail
        == "The filtered file copy was skipped: permission denied")
  }

  @Test(.dependencies) func supaignoreResolvedButEmptyPlanCopiesNothingWithoutWarning() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      $0.global.promptForWorktreeCreation = false
      $0.global.copyUntrackedOnWorktreeCreate = true
    }
    let wtFlags = LockIsolated<(ignored: Bool, untracked: Bool)?>(nil)
    let copyCalled = LockIsolated(false)
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.resolveSupaignore = { _, _, _, _ in .resolved(EffectiveSupaignorePatterns("*\n")!) }
      // Everything filtered out: a valid resolution with an empty survivor set.
      $0.gitClient.worktreeCopyPlan = { _, _, _, _ in
        .survivors(ignoredCandidates: [], untrackedCandidates: [], excluded: [])
      }
      $0.gitClient.copyWorktreeArtifacts = { _, _, _ in
        copyCalled.withValue { $0 = true }
        return WorktreeArtifactCopier.Outcome(copied: 0, failed: 0, firstErrorDescription: nil)
      }
      $0.gitClient.createWorktreeStream = { _, _, _, copyIgnored, copyUntracked, _, _ in
        wtFlags.withValue { $0 = (copyIgnored, copyUntracked) }
        return AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()

    #expect(wtFlags.value?.ignored == false)
    #expect(wtFlags.value?.untracked == false)
    #expect(copyCalled.value == false)
    #expect(store.state.messages.isEmpty)
  }

  @Test(.dependencies) func supaignoreCopyAndUpstreamFailuresCoalesceIntoOneMessage() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      $0.global.promptForWorktreeCreation = false
      $0.global.copyUntrackedOnWorktreeCreate = true
    }
    struct UpstreamError: LocalizedError { var errorDescription: String? { "upstreamboom" } }
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.upstreamBranchExists = { _, _ in true }
      $0.gitClient.setUpstreamBranch = { _, _, _ in throw UpstreamError() }
      $0.gitClient.resolveSupaignore = { _, _, _, _ in .resolved(EffectiveSupaignorePatterns("node_modules/\n")!) }
      $0.gitClient.worktreeCopyPlan = { _, _, _, _ in
        .survivors(ignoredCandidates: [], untrackedCandidates: [".env"], excluded: [])
      }
      $0.gitClient.copyWorktreeArtifacts = { _, _, _ in
        WorktreeArtifactCopier.Outcome(copied: 0, failed: 1, firstErrorDescription: "copyboom")
      }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(
      .createRandomWorktreeInRepository(repository.id, upstream: .branch("origin/feature-x")))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.receive(\.showMessage)
    await store.finish()

    // The "with warnings" title is only produced when BOTH messages are present,
    // so this proves the copy + upstream advisories coalesced into one message
    // rather than clobbering each other.
    #expect(store.state.messages.first?.title == "Worktree created with warnings")
    #expect(
      store.state.messages.first?.detail
        == "1 file(s) could not be copied. copyboom\n\nupstreamboom")
  }

  @Test(.dependencies) func upstreamFailureWithoutSupaignoreAdvises() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.promptForWorktreeCreation = false }
    struct UpstreamError: LocalizedError { var errorDescription: String? { "upstreamboom" } }
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.upstreamBranchExists = { _, _ in true }
      $0.gitClient.setUpstreamBranch = { _, _, _ in throw UpstreamError() }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(
      .createRandomWorktreeInRepository(repository.id, upstream: .branch("origin/feature-x")))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.receive(\.showMessage)
    await store.finish()

    #expect(store.state.messages.first?.title == "Worktree created, upstream not updated")
    #expect(store.state.messages.first?.detail == "upstreamboom")
  }

  @Test(.dependencies) func createWorktreeFetchesRemoteWhenEnabled() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter",
      name: "swift-otter",
      repoRoot: repoRoot,
    )
    let fetchedRemote = LockIsolated<String?>(nil)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      $0.global.promptForWorktreeCreation = false
      $0.global.fetchOriginBeforeWorktreeCreation = true
    }
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.remoteNames = { _ in ["origin"] }
      $0.gitClient.fetchRemote = { remote, _ in
        fetchedRemote.withValue { $0 = remote }
      }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()

    #expect(fetchedRemote.value == "origin")
  }

  @Test(.dependencies) func createWorktreeSkipsFetchWhenDisabled() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter",
      name: "swift-otter",
      repoRoot: repoRoot,
    )
    let fetchCalled = LockIsolated(false)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      $0.global.promptForWorktreeCreation = false
      $0.global.fetchOriginBeforeWorktreeCreation = false
    }
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.remoteNames = { _ in ["origin"] }
      $0.gitClient.fetchRemote = { _, _ in
        fetchCalled.withValue { $0 = true }
      }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()

    #expect(fetchCalled.value == false)
  }

  @Test(.dependencies) func createWorktreeProceedsWhenFetchFails() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter",
      name: "swift-otter",
      repoRoot: repoRoot,
    )
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      $0.global.promptForWorktreeCreation = false
      $0.global.fetchOriginBeforeWorktreeCreation = true
    }
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.remoteNames = { _ in ["origin"] }
      $0.gitClient.fetchRemote = { _, _ in
        throw GitClientError.commandFailed(command: "git fetch", message: "network error")
      }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()

    #expect(store.state.messages.isEmpty)
  }

  @Test(.dependencies) func createWorktreeSkipsFetchForLocalRef() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter",
      name: "swift-otter",
      repoRoot: repoRoot,
    )
    let fetchCalled = LockIsolated(false)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      $0.global.promptForWorktreeCreation = false
      $0.global.fetchOriginBeforeWorktreeCreation = true
    }
    @Shared(.repositorySettings(URL(fileURLWithPath: repoRoot))) var repoSettings
    $repoSettings.withLock { $0.worktreeBaseRef = "main" }
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.remoteNames = { _ in ["origin"] }
      $0.gitClient.fetchRemote = { _, _ in
        fetchCalled.withValue { $0 = true }
      }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()

    #expect(fetchCalled.value == false)
  }

  @Test(.dependencies) func createWorktreeFetchesCorrectRemoteWithAmbiguousPrefixes() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter",
      name: "swift-otter",
      repoRoot: repoRoot,
    )
    let fetchedRemote = LockIsolated<String?>(nil)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      $0.global.promptForWorktreeCreation = false
      $0.global.fetchOriginBeforeWorktreeCreation = true
    }
    @Shared(.repositorySettings(URL(fileURLWithPath: repoRoot))) var repoSettings
    $repoSettings.withLock { $0.worktreeBaseRef = "origin-fork/main" }
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.remoteNames = { _ in ["origin", "origin-fork"] }
      $0.gitClient.fetchRemote = { remote, _ in
        fetchedRemote.withValue { $0 = remote }
      }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()

    #expect(fetchedRemote.value == "origin-fork")
  }

  @Test(.dependencies) func createWorktreeSkipsFetchWhenRemoteNamesThrows() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter",
      name: "swift-otter",
      repoRoot: repoRoot,
    )
    let fetchCalled = LockIsolated(false)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      $0.global.promptForWorktreeCreation = false
      $0.global.fetchOriginBeforeWorktreeCreation = true
    }
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.remoteNames = { _ in
        throw GitClientError.commandFailed(command: "git remote", message: "not a git repo")
      }
      $0.gitClient.fetchRemote = { _, _ in
        fetchCalled.withValue { $0 = true }
      }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()

    #expect(fetchCalled.value == false)
    #expect(store.state.messages.isEmpty)
  }

  @Test(.dependencies) func createRandomWorktreeUsesRepositoryWorktreeBaseDirectoryOverride() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter",
      name: "swift-otter",
      repoRoot: repoRoot
    )
    let observedBaseDirectory = LockIsolated<URL?>(nil)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      $0.global.promptForWorktreeCreation = false
      $0.global.defaultWorktreeBaseDirectoryPath = "/tmp/global-worktrees"
    }
    @Shared(.repositorySettings(repository.rootURL)) var repositorySettings
    $repositorySettings.withLock {
      $0.worktreeBaseDirectoryPath = "/tmp/repo-override"
    }
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.createWorktreeStream = { _, _, baseDirectory, _, _, _, _ in
        observedBaseDirectory.withValue { $0 = baseDirectory }
        return AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()

    let expectedBaseDirectory = SupacodePaths.worktreeBaseDirectory(
      for: repository.rootURL,
      globalDefaultPath: "/tmp/global-worktrees",
      repositoryOverridePath: "/tmp/repo-override"
    )
    #expect(observedBaseDirectory.value == expectedBaseDirectory)
  }

  @Test(.dependencies) func createWorktreeForwardsResolvedPlacementOverrideToStream() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/elsewhere/feature_foo",
      name: "feature/foo",
      repoRoot: repoRoot
    )
    let observedDirectoryOverride = LockIsolated<URL?>(nil)
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isValidBranchName = { _, _ in true }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, directoryOverride in
        observedDirectoryOverride.withValue { $0 = directoryOverride }
        return AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(
      .createWorktreeInRepository(
        repositoryID: repository.id,
        nameSource: .explicit("feature/foo"),
        baseRefSource: .repositorySetting,
        fetchOrigin: false,
        placement: WorktreePlacementOverride(name: "feature_foo", path: "/tmp/elsewhere")
      )
    )
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()

    let defaultBase = SupacodePaths.worktreeBaseDirectory(
      for: repository.rootURL,
      globalDefaultPath: nil,
      repositoryOverridePath: nil
    )
    let expectedDirectory = SupacodePaths.resolvedWorktreeDirectory(
      defaultBaseDirectory: defaultBase,
      repositoryRootURL: repository.rootURL,
      nameOverride: "feature_foo",
      pathOverride: "/tmp/elsewhere",
      branchName: "feature/foo"
    )
    #expect(observedDirectoryOverride.value == expectedDirectory)
    #expect(
      observedDirectoryOverride.value
        == URL(filePath: "/tmp/elsewhere/feature_foo", directoryHint: .isDirectory).standardizedFileURL)
  }

  @Test(.dependencies) func createRandomWorktreeUsesGlobalWorktreeBaseDirectoryWhenRepositoryOverrideMissing() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter",
      name: "swift-otter",
      repoRoot: repoRoot
    )
    let observedBaseDirectory = LockIsolated<URL?>(nil)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      $0.global.promptForWorktreeCreation = false
      $0.global.defaultWorktreeBaseDirectoryPath = "/tmp/global-worktrees"
    }
    @Shared(.repositorySettings(repository.rootURL)) var repositorySettings
    $repositorySettings.withLock {
      $0.worktreeBaseDirectoryPath = nil
    }
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.createWorktreeStream = { _, _, baseDirectory, _, _, _, _ in
        observedBaseDirectory.withValue { $0 = baseDirectory }
        return AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()

    let expectedBaseDirectory = SupacodePaths.worktreeBaseDirectory(
      for: repository.rootURL,
      globalDefaultPath: "/tmp/global-worktrees",
      repositoryOverridePath: nil
    )
    #expect(observedBaseDirectory.value == expectedBaseDirectory)
  }

  @Test(.dependencies) func createRandomWorktreeInRepositoryStreamFailureRemovesPendingWorktree() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.promptForWorktreeCreation = false }
    let didRemove = LockIsolated(false)
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.worktrees = { _ in [mainWorktree] }
      $0.gitClient.removeWorktree = { worktree, _ in
        didRemove.setValue(true)
        return worktree.workingDirectory
      }
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 2 }
      $0.gitClient.untrackedFileCount = { _ in 1 }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.outputLine(ShellStreamLine(source: .stderr, text: "[1/2] copy .env")))
          continuation.finish(throwing: GitClientError.commandFailed(command: "wt sw", message: "boom"))
        }
      }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    await store.receive(\.createRandomWorktreeFailed)
    await store.finish()

    let expectedDetail =
      "Git command failed: wt sw\nboom\n\n"
      + "Supacode didn't remove anything. Git may have left a branch or worktree behind. "
      + "Check the sidebar before trying again."

    #expect(!didRemove.value)
    #expect(store.state.pendingWorktrees.isEmpty)
    #expect(store.state.selection == nil)
    #expect(store.state.messages.map(\.detail) == [expectedDetail])
    #expect(store.state.repositories[id: repository.id]?.worktrees[id: mainWorktree.id] != nil)
  }

  @Test func pendingProgressUpdateUpdatesPendingWorktreeState() async {
    let repoRoot = "/tmp/repo"
    let repository = makeRepository(
      id: repoRoot,
      worktrees: [makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)]
    )
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.selection = .worktree(pendingID)
    state.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .loadingLocalBranches)
      )
    ]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    let nextProgress = WorktreeCreationProgress(
      stage: .creatingWorktree,
      worktreeName: "swift-otter",
      baseRef: "origin/main",
      copyIgnored: false,
      copyUntracked: true
    )
    await store.send(
      .pendingWorktreeProgressUpdated(
        id: pendingID,
        progress: nextProgress
      )
    ) {
      $0.pendingWorktrees[0].progress = nextProgress
      $0.reconcileSidebarForTesting()
    }
  }

  @Test func selectionChangedKeepsPendingWorktreeSelected() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter")
      )
    ]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.selectionChanged([.worktree(pendingID)])) {
      $0.selection = .worktree(pendingID)
      $0.sidebarSelectedWorktreeIDs = [pendingID]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    // `worktree(for:)` doesn't surface pending entries; the delegate fires nil
    // for a pending selection. The detail body still renders the loading view
    // off the slice's `.pending` lifecycle, so the user sees progress.
    await store.receive(\.delegate.selectedWorktreeChanged)
    #expect(store.state.selection == .worktree(pendingID))
    #expect(store.state.sidebarSelectedWorktreeIDs == [pendingID])
  }

  @Test func setSidebarSelectedWorktreeIDsKeepsPendingWorktreeInSet() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter")
      )
    ]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.setSidebarSelectedWorktreeIDs([mainWorktree.id, pendingID])) {
      $0.sidebarSelectedWorktreeIDs = [mainWorktree.id, pendingID]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
  }

  @Test func pendingProgressUpdateIsIgnoredAfterCreateFailureRemovesPendingWorktree() async {
    let repoRoot = "/tmp/repo"
    let repository = makeRepository(id: repoRoot, worktrees: [makeWorktree(id: repoRoot, name: "main")])
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.selection = .worktree(pendingID)
    state.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(
          stage: .checkingRepositoryMode,
          worktreeName: "swift-otter"
        )
      )
    ]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    let expectedDetail = "boom"

    await store.send(
      .createRandomWorktreeFailed(
        title: "Unable to create worktree",
        message: "boom",
        pendingID: pendingID,
        previousSelection: nil,
        repositoryID: repository.id
      )
    ) {
      $0.pendingWorktrees = []
      $0.selection = nil
      $0.messages = [
        SidebarMessage(
          id: RepositoriesFeature.creationMessageID(pendingID), kind: .failure, title: "Worktree not created",
          subject: .init("swift-otter"), detail: expectedDetail)
      ]
      $0.reconcileSidebarForTesting()
    }

    await store.send(
      .pendingWorktreeProgressUpdated(
        id: pendingID,
        progress: WorktreeCreationProgress(stage: .creatingWorktree)
      )
    )
    #expect(store.state.pendingWorktrees.isEmpty)
  }

  @Test func pinAndUnpinPendingWorktreeToggleTransientIntent() async {
    // Pinning a still-creating row parks the intent on the `PendingWorktree`;
    // the throwaway pending id must never enter the persisted buckets.
    let repoRoot = "/tmp/repo"
    let repository = makeRepository(
      id: repoRoot,
      worktrees: [makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)]
    )
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter")
      )
    ]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(.pinWorktree(pendingID))
    #expect(store.state.pendingWorktrees[0].pinned == true)
    #expect(store.state.sidebarItems[id: pendingID]?.isPinned == true)
    #expect(store.state.sidebar.sections[repository.id]?.buckets[.pinned]?.items[pendingID] == nil)
    #expect(store.state.orderedHighlightPinnedIDs().contains(pendingID))

    await store.send(.unpinWorktree(pendingID))
    #expect(store.state.pendingWorktrees[0].pinned == false)
    #expect(store.state.sidebarItems[id: pendingID]?.isPinned == false)
    #expect(!store.state.orderedHighlightPinnedIDs().contains(pendingID))
  }

  @Test(.dependencies) func pinnedPendingWorktreeLandsPinnedWhenCreationSucceeds() async {
    // A creation started with `pin: true` pre-pins the pending row and lands
    // the real worktree id in the persisted `.pinned` bucket on success, so
    // the row never leaves the Pinned section across the swap.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter",
      name: "swift-otter",
      repoRoot: repoRoot
    )
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.promptForWorktreeCreation = false }
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id, pin: true))
    // The random path forwards to `.createWorktreeInRepository`, which births
    // the pending row already carrying the pin intent.
    await store.receive(\.createWorktreeInRepository)
    #expect(store.state.pendingWorktrees.first?.pinned == true)
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()

    #expect(store.state.pendingWorktrees.isEmpty)
    let section = store.state.sidebar.sections[repository.id]
    #expect(section?.buckets[.pinned]?.items[createdWorktree.id] != nil)
    #expect(section?.buckets[.unpinned]?.items[createdWorktree.id] == nil)
    #expect(store.state.sidebarItems[id: createdWorktree.id]?.isPinned == true)
  }

  @Test(.dependencies) func stalePendingPinRetargetsToMaterializedWorktree() async throws {
    // A context menu opened on a still-creating row can dispatch after the
    // creation lands; the throwaway pending id retargets to the real one.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(
      id: "/tmp/repo/swift-otter",
      name: "swift-otter",
      repoRoot: repoRoot
    )
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.promptForWorktreeCreation = false }
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    await store.receive(\.createWorktreeInRepository)
    let pendingID = try #require(store.state.pendingWorktrees.first).id
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()
    #expect(store.state.resolvedPendingWorktrees[pendingID]?.worktreeID == createdWorktree.id)

    await store.send(.pinWorktree(pendingID))
    #expect(store.state.sidebar.sections[repository.id]?.buckets[.pinned]?.items[createdWorktree.id] != nil)
    #expect(store.state.sidebarItems[id: createdWorktree.id]?.isPinned == true)
  }

  @Test func pinnedPendingWorktreeTransfersPinWhenRosterDiscoversWorktree() async {
    // The roster-reload fallback prunes a failed row when the fresh
    // roster already lists its worktree; the pin must ride the transfer.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let discovered = makeWorktree(id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter"),
        pinned: true
      )
    ]
    state.pendingWorktrees[0].failure = RowFailure(title: "Hook failed", since: .distantPast)
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    let reloaded = makeRepository(id: repoRoot, worktrees: [mainWorktree, discovered])
    await store.send(
      .repositoriesLoaded([reloaded], failures: [], roots: [reloaded.rootURL], animated: false)
    )
    #expect(store.state.pendingWorktrees.isEmpty)
    #expect(store.state.sidebar.sections[repository.id]?.buckets[.pinned]?.items[discovered.id] != nil)
    #expect(store.state.sidebarItems[id: discovered.id]?.isPinned == true)

    // The transfer also records the pending → real resolution, so a stale
    // snapshot's unpin lands on the discovered worktree.
    #expect(store.state.resolvedPendingWorktrees[pendingID]?.worktreeID == discovered.id)
    await store.send(.unpinWorktree(pendingID))
    #expect(store.state.sidebar.sections[repository.id]?.buckets[.pinned]?.items[discovered.id] == nil)
    #expect(store.state.sidebarItems[id: discovered.id]?.isPinned == false)
  }

  @Test func failedCreationDropsPinnedPendingWithoutPersistedTrace() async {
    // A pinned pending row that fails creation drops entirely; nothing about
    // the pin may reach the persisted buckets.
    let repoRoot = "/tmp/repo"
    let repository = makeRepository(id: repoRoot, worktrees: [makeWorktree(id: repoRoot, name: "main")])
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter"),
        pinned: true
      )
    ]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.removeWorktree = { _, _ in URL(fileURLWithPath: "/tmp/removed") }
      $0.gitClient.worktrees = { _ in [] }
    }
    store.exhaustivity = .off

    await store.send(
      .createRandomWorktreeFailed(
        title: "Unable to create worktree",
        message: "boom",
        pendingID: pendingID,
        previousSelection: nil,
        repositoryID: repository.id
      )
    )
    #expect(store.state.pendingWorktrees.isEmpty)
    #expect(store.state.sidebar.sections[repository.id]?.buckets[.pinned]?.items.isEmpty ?? true)
    #expect(!store.state.orderedHighlightPinnedIDs().contains(pendingID))
  }

  @Test(.dependencies) func pinSurvivesParkedPromptRoundTrip() async {
    // With the creation prompt enabled, a `pin: true` request parks on
    // `ParkedWorktreeRequest` and threads into the prompt's eventual create.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(id: "/tmp/repo/feature-x", name: "feature-x", repoRoot: repoRoot)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.promptForWorktreeCreation = true }
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.remoteNames = { _ in ["origin"] }
      $0.gitClient.branchInventory = { _, _ in GitBranchInventory() }
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isValidBranchName = { _, _ in true }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id, pin: true))
    #expect(store.state.parkedWorktreeRequests[repository.id]?.pin == true)
    await store.receive(\.promptedWorktreeCreationDataLoaded)
    await store.send(
      .promptedWorktreeCreationChecked(
        repositoryID: repository.id,
        branchName: "feature-x",
        baseRef: "origin/main",
        fetchOrigin: false,
        placement: WorktreePlacementOverride(),
        duplicateMessage: nil
      )
    )
    await store.receive(\.createWorktreeInRepository)
    #expect(store.state.pendingWorktrees.first?.pinned == true)
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()

    #expect(store.state.sidebar.sections[repository.id]?.buckets[.pinned]?.items[createdWorktree.id] != nil)
    #expect(store.state.sidebarItems[id: createdWorktree.id]?.isPinned == true)
  }

  @Test(.dependencies) func upstreamSurvivesParkedPromptRoundTrip() async {
    // A branchless CLI / deeplink upstream parks on `ParkedWorktreeRequest` and
    // seeds the prompt, so the flag survives the interactive path.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(id: "/tmp/repo/feature-x", name: "feature-x", repoRoot: repoRoot)
    let observedUpstream = LockIsolated<String?>(nil)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.promptForWorktreeCreation = true }
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.remoteNames = { _ in ["origin"] }
      $0.gitClient.branchInventory = { _, _ in GitBranchInventory() }
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isValidBranchName = { _, _ in true }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.upstreamBranchExists = { _, _ in true }
      $0.gitClient.setUpstreamBranch = { _, upstream, _ in
        observedUpstream.setValue(upstream)
      }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(
      .createRandomWorktreeInRepository(repository.id, upstream: .branch("origin/feature-x")))
    #expect(store.state.parkedWorktreeRequests[repository.id]?.upstream == .branch("origin/feature-x"))
    await store.receive(\.promptedWorktreeCreationDataLoaded)
    #expect(store.state.worktreeCreationPrompt?.selectedUpstream == .branch("origin/feature-x"))
    await store.send(.worktreeCreationPrompt(.presented(.set(\.branchName, "feature-x"))))
    await store.send(.worktreeCreationPrompt(.presented(.createButtonTapped)))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()

    #expect(observedUpstream.value == "origin/feature-x")
  }

  @Test(.dependencies) func noUpstreamSurvivesParkedPromptRoundTrip() async {
    // The .unset leg of the parked-prompt path: --no-upstream must clear
    // tracking after the prompt-driven creation, not revert to automatic.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(id: "/tmp/repo/feature-x", name: "feature-x", repoRoot: repoRoot)
    let observedUnset = LockIsolated<String?>(nil)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.promptForWorktreeCreation = true }
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.remoteNames = { _ in ["origin"] }
      $0.gitClient.branchInventory = { _, _ in GitBranchInventory() }
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isValidBranchName = { _, _ in true }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.unsetUpstreamBranch = { branch, _ in
        observedUnset.setValue(branch)
      }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id, upstream: .unset))
    #expect(store.state.parkedWorktreeRequests[repository.id]?.upstream == .unset)
    await store.receive(\.promptedWorktreeCreationDataLoaded)
    #expect(store.state.worktreeCreationPrompt?.selectedUpstream == .unset)
    await store.send(.worktreeCreationPrompt(.presented(.set(\.branchName, "feature-x"))))
    await store.send(.worktreeCreationPrompt(.presented(.createButtonTapped)))
    await store.receive(\.createRandomWorktreeSucceeded)
    await store.finish()

    #expect(observedUnset.value == "feature-x")
  }

  @Test(.dependencies) func parkedUpstreamSeedsAnAlreadyOpenPrompt() async {
    // A CLI request landing while a prompt for the same repository is open must
    // update the visible selection in the same action that parks, so an
    // immediate Create from the old prompt cannot drop the flag.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.promptForWorktreeCreation = true }
    var state = makeState(repositories: [repository])
    state.worktreeCreationPrompt = WorktreeCreationPromptFeature.State(
      repositoryID: repository.id,
      repositoryRootURL: repository.rootURL,
      repositoryName: repository.name,
      automaticBaseRef: "origin/main",
      remoteNames: ["origin"],
      branchName: "",
      selectedBaseRef: nil,
      fetchOrigin: false,
      defaultWorktreeBaseDirectory: "/tmp/repo/.worktrees"
    )
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.remoteNames = { _ in ["origin"] }
      $0.gitClient.branchInventory = { _, _ in GitBranchInventory() }
    }
    store.exhaustivity = .off

    await store.send(
      .createRandomWorktreeInRepository(repository.id, upstream: .branch("origin/feature-x"))
    ) {
      $0.parkedWorktreeRequests[repository.id] = RepositoriesFeature.State.ParkedWorktreeRequest(
        pendingID: nil, background: false, upstream: .branch("origin/feature-x"))
      $0.worktreeCreationPrompt?.selectedUpstream = .branch("origin/feature-x")
    }
    await store.finish()
  }

  @Test(.dependencies) func automaticRequestDoesNotClobberAPickedUpstream() async {
    // A default request (plain New Worktree, no CLI flag) must not touch an
    // explicitly picked upstream in the open prompt, nor may the reload.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.promptForWorktreeCreation = true }
    var state = makeState(repositories: [repository])
    state.worktreeCreationPrompt = WorktreeCreationPromptFeature.State(
      repositoryID: repository.id,
      repositoryRootURL: repository.rootURL,
      repositoryName: repository.name,
      automaticBaseRef: "origin/main",
      remoteNames: ["origin"],
      branchName: "",
      selectedBaseRef: nil,
      selectedUpstream: .branch("origin/picked"),
      fetchOrigin: false,
      defaultWorktreeBaseDirectory: "/tmp/repo/.worktrees"
    )
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.remoteNames = { _ in ["origin"] }
      $0.gitClient.branchInventory = { _, _ in GitBranchInventory() }
    }
    store.exhaustivity = .off

    await store.send(.createRandomWorktreeInRepository(repository.id))
    #expect(store.state.worktreeCreationPrompt?.selectedUpstream == .branch("origin/picked"))
    await store.receive(\.promptedWorktreeCreationDataLoaded)
    #expect(store.state.worktreeCreationPrompt?.selectedUpstream == .branch("origin/picked"))
    await store.finish()
  }

  @Test func pinnedPendingTransfersItsPin() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let discovered = makeWorktree(id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter"),
        pinned: true
      )
    ]
    state.pendingWorktrees[0].failure = RowFailure(title: "Hook failed", since: .distantPast)
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    let reloaded = makeRepository(id: repoRoot, worktrees: [mainWorktree, discovered])
    await store.send(
      .repositoriesLoaded([reloaded], failures: [], roots: [reloaded.rootURL], animated: false)
    )
    #expect(store.state.sidebar.sections[repository.id]?.buckets[.pinned]?.items[discovered.id] != nil)
    #expect(store.state.sidebar.sections[repository.id]?.buckets[.unpinned]?.items[discovered.id] == nil)
  }

  @Test func successConsultsLivePinStateAfterMidFlightUnpin() async {
    // `createRandomWorktreeSucceeded` reads the pending row at success time, so
    // a pin toggled off mid-creation lands the real worktree unpinned.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter"),
        pinned: true
      )
    ]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.worktrees = { _ in [createdWorktree, mainWorktree] }
    }
    store.exhaustivity = .off

    await store.send(.unpinWorktree(pendingID))
    #expect(store.state.pendingWorktrees.first?.pinned == false)
    await store.send(
      .createRandomWorktreeSucceeded(
        createdWorktree, repositoryID: repository.id, pendingID: pendingID)
    )
    await store.finish()
    #expect(store.state.sidebar.sections[repository.id]?.buckets[.pinned]?.items[createdWorktree.id] == nil)
    #expect(store.state.sidebarItems[id: createdWorktree.id]?.isPinned == false)
  }

  @Test func repeatedPendingPinIsANoOp() async {
    // Re-pinning an already-pinned pending row is a pure no-op: the second
    // send changes no state.
    let repoRoot = "/tmp/repo"
    let repository = makeRepository(
      id: repoRoot,
      worktrees: [makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)]
    )
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter")
      )
    ]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(.pinWorktree(pendingID))
    store.exhaustivity = .on
    await store.send(.pinWorktree(pendingID))
    #expect(store.state.pendingWorktrees.first?.pinned == true)
  }

  @Test(.dependencies) func cancelPendingWorktreeDropsRowAndDeletesMaterializedResult() async {
    // Cancel drops the row immediately; when the in-flight creation still
    // succeeds, the materialized worktree is deleted (branch included)
    // instead of adopted.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.selection = .worktree(pendingID)
    state.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter")
      )
    ]
    state.reconcileSidebarForTesting()
    let removedWorktreeID = LockIsolated<Worktree.ID?>(nil)
    let removedBranch = LockIsolated<Bool?>(nil)
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.worktrees = { _ in [mainWorktree] }
      $0.gitClient.removeWorktree = { worktree, deleteBranch in
        removedWorktreeID.setValue(worktree.id)
        removedBranch.setValue(deleteBranch)
        return URL(fileURLWithPath: "/tmp/removed")
      }
    }
    store.exhaustivity = .off

    await store.send(.cancelPendingWorktree(pendingID))
    #expect(store.state.pendingWorktrees.isEmpty)
    #expect(store.state.cancelledPendingWorktrees.keys.contains(pendingID))
    #expect(store.state.selection == .worktree(mainWorktree.id))
    // The leaf must not be carried forward as an in-flight row, and the
    // selection set must follow the selection.
    #expect(store.state.sidebarItems[id: pendingID] == nil)
    #expect(store.state.sidebarSelectedWorktreeIDs == [mainWorktree.id])

    await store.send(
      .createRandomWorktreeSucceeded(
        createdWorktree, repositoryID: repository.id, pendingID: pendingID)
    )
    await store.finish()

    #expect(removedWorktreeID.value == createdWorktree.id)
    #expect(removedBranch.value == true)
    #expect(store.state.cancelledPendingWorktrees.isEmpty)
    #expect(store.state.repositories[id: repository.id]?.worktrees[id: createdWorktree.id] == nil)
    #expect(store.state.resolvedPendingWorktrees[pendingID] == nil)
  }

  @Test(.dependencies) func cancelledPendingCreationFailureSkipsAlert() async {
    // A cancelled creation failing is the expected outcome; nothing is
    // deleted and no error alert surfaces.
    let repoRoot = "/tmp/repo"
    let repository = makeRepository(id: repoRoot, worktrees: [makeWorktree(id: repoRoot, name: "main")])
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter")
      )
    ]
    state.reconcileSidebarForTesting()
    let removedWorktreeID = LockIsolated<Worktree.ID?>(nil)
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.removeWorktree = { worktree, _ in
        removedWorktreeID.setValue(worktree.id)
        return URL(fileURLWithPath: "/tmp/removed")
      }
      $0.gitClient.worktrees = { _ in [] }
    }
    store.exhaustivity = .off

    await store.send(.cancelPendingWorktree(pendingID))
    await store.send(
      .createRandomWorktreeFailed(
        title: "Unable to create worktree",
        message: "boom",
        pendingID: pendingID,
        previousSelection: nil,
        repositoryID: repository.id
      )
    )
    await store.finish()
    #expect(store.state.messages.isEmpty)
    #expect(store.state.cancelledPendingWorktrees.isEmpty)
    #expect(store.state.pendingWorktrees.isEmpty)
    #expect(removedWorktreeID.value == nil)
  }

  @Test(.dependencies) func cancelKeepsAMaterializedWorktreeWithItsOwnCommits() async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter")
      )
    ]
    state.reconcileSidebarForTesting()
    let didRemove = LockIsolated(false)
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.worktrees = { _ in [mainWorktree, createdWorktree] }
      $0.gitClient.branchHasOwnCommits = { _ in true }
      $0.gitClient.removeWorktree = { worktree, _ in
        didRemove.setValue(true)
        return worktree.workingDirectory
      }
    }
    store.exhaustivity = .off

    await store.send(.cancelPendingWorktree(pendingID))
    await store.send(
      .createRandomWorktreeSucceeded(createdWorktree, repositoryID: repository.id, pendingID: pendingID)
    )
    await store.receive(\.showMessage)
    await store.receive(\.repositoriesLoaded)
    await store.finish()

    #expect(!didRemove.value)
    #expect(store.state.messages.last?.title == "Cancelled worktree kept")
    #expect(store.state.repositories[id: repository.id]?.worktrees[id: createdWorktree.id] != nil)
  }

  @Test(.dependencies) func cancelSurvivesRepositoryRemovalUntilCreationTerminates() async {
    // Removing the repository mid-creation must not eat the cancel flag: the
    // creation effect can't be cancelled, so its success still has to reap
    // the materialized worktree off disk.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let createdWorktree = makeWorktree(id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter")
      )
    ]
    state.reconcileSidebarForTesting()
    let removedWorktreeID = LockIsolated<Worktree.ID?>(nil)
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.worktrees = { _ in [] }
      $0.gitClient.removeWorktree = { worktree, _ in
        removedWorktreeID.setValue(worktree.id)
        return URL(fileURLWithPath: "/tmp/removed")
      }
    }
    store.exhaustivity = .off

    await store.send(.cancelPendingWorktree(pendingID))
    await store.send(.repositoriesLoaded([], failures: [], roots: [], animated: false))
    #expect(store.state.cancelledPendingWorktrees.keys.contains(pendingID))

    await store.send(
      .createRandomWorktreeSucceeded(
        createdWorktree, repositoryID: repository.id, pendingID: pendingID)
    )
    await store.finish()
    #expect(removedWorktreeID.value == createdWorktree.id)
    #expect(store.state.cancelledPendingWorktrees.isEmpty)
  }

  @Test func cancelPendingWorktreeIsNoOpForUnknownID() async {
    // A stale cancel (row already materialized or gone) must not flag
    // anything; it logs instead of silently dropping the intent.
    let repoRoot = "/tmp/repo"
    let repository = makeRepository(id: repoRoot, worktrees: [makeWorktree(id: repoRoot, name: "main")])
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(.cancelPendingWorktree("pending:gone"))
    #expect(store.state.cancelledPendingWorktrees.isEmpty)
  }

  @Test func plainPendingTransferRecordsResolutionOnDiscovery() async {
    // Even a pending row with no pin must mint a
    // transfer, or the pending → real id resolution never lands.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let discovered = makeWorktree(id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter")
      )
    ]
    state.pendingWorktrees[0].failure = RowFailure(title: "Hook failed", since: .distantPast)
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    let reloaded = makeRepository(id: repoRoot, worktrees: [mainWorktree, discovered])
    await store.send(
      .repositoriesLoaded([reloaded], failures: [], roots: [reloaded.rootURL], animated: false)
    )
    #expect(store.state.pendingWorktrees.isEmpty)
    #expect(store.state.resolvedPendingWorktrees[pendingID]?.worktreeID == discovered.id)

    await store.send(.pinWorktree(pendingID))
    #expect(store.state.sidebar.sections[repository.id]?.buckets[.pinned]?.items[discovered.id] != nil)
  }

  @Test func resolvedPendingIDsPruneWhenWorktreeLeavesLoadedRoster() async {
    // The map keeps an entry while its worktree is listed and drops it once
    // the owning repository loads without it.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let created = makeWorktree(id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, created])
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.resolvedPendingWorktrees = [pendingID: .init(worktreeID: created.id, repositoryID: repository.id)]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(
      .repositoriesLoaded([repository], failures: [], roots: [repository.rootURL], animated: false)
    )
    #expect(store.state.resolvedPendingWorktrees[pendingID]?.worktreeID == created.id)

    let withoutCreated = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    await store.send(
      .repositoriesLoaded([withoutCreated], failures: [], roots: [withoutCreated.rootURL], animated: false)
    )
    #expect(store.state.resolvedPendingWorktrees.isEmpty)
  }

  @Test func resolvedPendingIDsSurviveTransientRepositoryMissAndDropOnRemoval() async {
    // A load that transiently misses a still-configured repository must not
    // strand stale snapshot ids, across consecutive misses; removing the
    // repository (its root leaves the configuration) drops the entry.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let created = makeWorktree(id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, created])
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.resolvedPendingWorktrees = [pendingID: .init(worktreeID: created.id, repositoryID: repository.id)]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(.repositoriesLoaded([], failures: [], roots: [repository.rootURL], animated: false))
    #expect(store.state.resolvedPendingWorktrees[pendingID]?.worktreeID == created.id)

    await store.send(.repositoriesLoaded([], failures: [], roots: [repository.rootURL], animated: false))
    #expect(store.state.resolvedPendingWorktrees[pendingID]?.worktreeID == created.id)

    await store.send(.repositoriesLoaded([], failures: [], roots: [], animated: false))
    #expect(store.state.resolvedPendingWorktrees.isEmpty)
  }

  @Test func selectWorktreeRetargetsMaterializedPendingID() async {
    // Non-deeplink callers (menu snapshots, palette) dispatch raw ids; the
    // reducer itself must retarget through the resolution map.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let created = makeWorktree(id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, created])
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.resolvedPendingWorktrees = [pendingID: .init(worktreeID: created.id, repositoryID: repository.id)]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(.selectWorktree(pendingID, focusTerminal: false))
    #expect(store.state.selectedWorktreeID == created.id)
  }

  @Test func pendingWorktreesSurviveTransientRepositoryMissAndDropOnRemoval() async {
    // A load that transiently misses a still-configured repository must not
    // drop its in-flight creations (their cargo and Cancel affordance would
    // vanish); rows die only when the repository is removed.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter"),
        pinned: true
      )
    ]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(
      .repositoriesLoaded([], failures: [], roots: [repository.rootURL], animated: false)
    )
    #expect(store.state.pendingWorktrees.map(\.id) == [pendingID])
    #expect(store.state.pendingWorktrees.first?.pinned == true)

    await store.send(.repositoriesLoaded([], failures: [], roots: [], animated: false))
    #expect(store.state.pendingWorktrees.isEmpty)
  }

  /// Git lists the worktree while a checkout hook still runs.
  @Test(.dependencies, arguments: [true, false])
  func aRunningCreationStaysCreatingUntilItEnds(succeeds: Bool) async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let made = makeWorktree(id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    let sibling = makeWorktree(id: "/tmp/repo/sibling", name: "sibling", repoRoot: repoRoot)
    let pendingID: Worktree.ID = "pending:test"
    var state = makeState(repositories: [repository])
    state.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter"),
        background: true,
        pinned: true
      )
    ]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.date.now = .distantPast
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.worktrees = { _ in [mainWorktree, made, sibling] }
    }
    store.exhaustivity = .off
    let reload = RepositoriesFeature.Action.repositoriesLoaded(
      [makeRepository(id: repoRoot, worktrees: [mainWorktree, made, sibling])], failures: [],
      roots: [repository.rootURL], animated: false)

    for _ in 1...2 {
      await store.send(reload)
      #expect(store.state.sidebarItems[id: pendingID]?.activity.status == .creating)
      #expect(store.state.sidebarItems[id: made.id] == nil)
      #expect(store.state.sidebarItems[id: sibling.id] != nil)
    }

    if succeeds {
      await store.send(.createRandomWorktreeSucceeded(made, repositoryID: repository.id, pendingID: pendingID))
      #expect(store.state.sidebarItems[id: made.id]?.isPinned == true)
      #expect(store.state.sidebarItems[id: made.id]?.shouldFocusTerminal == false)
    } else {
      await store.send(
        .createRandomWorktreeFailed(
          title: "Unable to create worktree", message: "Hook failed", pendingID: pendingID, previousSelection: nil,
          repositoryID: repository.id))
      await store.send(reload)
      #expect(store.state.sidebarItems[id: made.id] != nil)
    }
    #expect(store.state.sidebarItems[id: pendingID] == nil)
    await store.finish()
  }

  /// Of two creations at once, the finished one takes the place of its row and stays there after the reload.
  @Test(.dependencies, arguments: [true, false])
  func aFinishedCreationStaysAtTheTop(succeeds: Bool) async {
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let older = makeWorktree(id: "/tmp/repo/older", name: "older", repoRoot: repoRoot)
    let made = makeWorktree(id: "/tmp/repo/swift-otter", name: "swift-otter", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree, older])
    let runningID: Worktree.ID = "pending:running"
    let finishedID: Worktree.ID = "pending:finished"
    var state = makeState(repositories: [repository])
    state.$sidebar.withLock { $0.insert(worktree: older.id, in: repository.id, bucket: .unpinned) }
    state.pendingWorktrees = [
      PendingWorktree(
        id: runningID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "calm-heron")
      ),
      PendingWorktree(
        id: finishedID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter")
      ),
    ]
    if !succeeds { state.pendingWorktrees[1].failure = RowFailure(title: "Hook failed", since: .distantPast) }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.date.now = .distantPast
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.worktrees = { _ in [mainWorktree, older, made] }
    }
    store.exhaustivity = .off
    let rows: [Worktree.ID] = [runningID, made.id, older.id]

    if succeeds {
      await store.send(.createRandomWorktreeSucceeded(made, repositoryID: repository.id, pendingID: finishedID))
      #expect(store.state.sidebarGrouping.bucketsByRepository[repository.id]?[.unpinned] == rows)
    }
    await store.send(
      .repositoriesLoaded(
        [makeRepository(id: repoRoot, worktrees: [mainWorktree, older, made])], failures: [],
        roots: [repository.rootURL], animated: false))
    #expect(store.state.sidebarGrouping.bucketsByRepository[repository.id]?[.unpinned] == rows)
    await store.finish()
  }

  @Test func unnamedPendingsSurviveSiblingDiscovery() async {
    // A reload that discovers a sibling worktree must not prune unnamed rows:
    // no name means their own worktree can't be on disk yet, and dropping one
    // would delete the wrong creation's pin / background state.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    let sibling = makeWorktree(id: "/tmp/repo/sibling", name: "sibling", repoRoot: repoRoot)
    let pinnedID: Worktree.ID = "pending:pinned"
    let plainID: Worktree.ID = "pending:plain"
    var state = makeState(repositories: [repository])
    state.pendingWorktrees = [
      PendingWorktree(
        id: pinnedID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .choosingWorktreeName),
        pinned: true
      ),
      PendingWorktree(
        id: plainID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .choosingWorktreeName)
      ),
    ]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    let reloaded = makeRepository(id: repoRoot, worktrees: [mainWorktree, sibling])
    await store.send(
      .repositoriesLoaded([reloaded], failures: [], roots: [reloaded.rootURL], animated: false)
    )
    #expect(store.state.pendingWorktrees.map(\.id) == [pinnedID, plainID])
    #expect(store.state.pendingWorktrees.first?.pinned == true)
  }

  @Test func createRandomWorktreeSucceededSendsRepositoriesChanged() async {
    let repoRoot = "/tmp/repo"
    let existingWorktree = makeWorktree(id: "/tmp/repo/wt-main", name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [existingWorktree])
    let newWorktree = makeWorktree(id: "/tmp/repo/wt-new", name: "new", repoRoot: repoRoot)
    let updatedRepository = makeRepository(id: repoRoot, worktrees: [newWorktree, existingWorktree])
    let pendingID = WorktreeID("pending:\(UUID().uuidString)")
    var initialState = makeState(repositories: [repository])
    initialState.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .loadingLocalBranches)
      )
    ]
    initialState.selection = .worktree(pendingID)
    initialState.sidebarSelectedWorktreeIDs = [existingWorktree.id, pendingID]
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.worktrees = { _ in [newWorktree, existingWorktree] }
    }

    await store.send(
      .createRandomWorktreeSucceeded(
        newWorktree,
        repositoryID: repository.id,
        pendingID: pendingID
      )
    ) {
      $0.pendingWorktrees = []
      $0.resolvedPendingWorktrees = [pendingID: .init(worktreeID: newWorktree.id, repositoryID: repository.id)]
      $0.selection = .worktree(newWorktree.id)
      $0.sidebarSelectedWorktreeIDs = [newWorktree.id]
      $0.worktreeMRU = [newWorktree.id]
      $0.repositories = [updatedRepository]
      $0.$sidebar.withLock { sidebar in
        sidebar.insert(worktree: newWorktree.id, in: repository.id, bucket: .unpinned)
      }
      RepositoriesFeature.syncSidebar(&$0)
      $0.sidebarItems[id: newWorktree.id]?.lifecycle = .pending
      $0.applyPostReduceCacheRecomputes([.sidebarStructure, .selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: newWorktree.id]?.shouldFocusTerminal = true
    }

    await store.receive(\.reloadRepositories)
    await store.receive(\.delegate.repositoriesChanged)
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.delegate.worktreeCreated)
    await store.receive(\.gitEnvironmentChanged)
    await store.receive(\.repositoriesLoaded) {
      $0.isInitialLoadComplete = true
      $0.$sidebar.withLock { sidebar in
        sidebar.insert(worktree: existingWorktree.id, in: repository.id, bucket: .unpinned)
      }
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [repository.id: .finder]
    }
  }

  @Test func pendingCreateSuccessLeavesBackStackWithRealPreviousOnly() async {
    // Walks the full pending → real navigation: starting from wt1,
    // creating a worktree pushes the pending row through line 962
    // (which records wt1 → pendingID), then succeeds and swaps to
    // the real id with `recordHistory: false`. The user's mental
    // model is "I navigated wt1 → newWorktree", so the back stack
    // must contain exactly [wt1] — not [wt1, pendingID] (the
    // bookkeeping intermediate) or [] (lost the navigation).
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: "/tmp/repo/wt-main", name: "main", repoRoot: repoRoot)
    let newWorktree = makeWorktree(id: "/tmp/repo/wt-new", name: "new", repoRoot: repoRoot)
    let updatedRepository = makeRepository(id: repoRoot, worktrees: [newWorktree, mainWorktree])
    let pendingID = WorktreeID("pending:\(UUID().uuidString)")
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .loadingLocalBranches),
      )
    ]
    initialState.selection = .worktree(pendingID)
    initialState.sidebarSelectedWorktreeIDs = [pendingID]
    // Mirrors the post-line-962 state: wt1 was pushed when the
    // pending row was selected.
    initialState.worktreeHistoryBackStack = [mainWorktree.id]
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.worktrees = { _ in [newWorktree, mainWorktree] }
    }

    await store.send(
      .createRandomWorktreeSucceeded(
        newWorktree,
        repositoryID: repository.id,
        pendingID: pendingID
      )
    ) {
      $0.pendingWorktrees = []
      $0.resolvedPendingWorktrees = [pendingID: .init(worktreeID: newWorktree.id, repositoryID: repository.id)]
      $0.selection = .worktree(newWorktree.id)
      $0.sidebarSelectedWorktreeIDs = [newWorktree.id]
      $0.worktreeMRU = [newWorktree.id]
      $0.repositories = [updatedRepository]
      $0.$sidebar.withLock { sidebar in
        sidebar.insert(worktree: newWorktree.id, in: repository.id, bucket: .unpinned)
      }
      RepositoriesFeature.syncSidebar(&$0)
      $0.sidebarItems[id: newWorktree.id]?.lifecycle = .pending
      $0.applyPostReduceCacheRecomputes([.sidebarStructure, .selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.sidebarItems) {
      $0.sidebarItems[id: newWorktree.id]?.shouldFocusTerminal = true
    }
    await store.receive(\.reloadRepositories)
    await store.receive(\.delegate.repositoriesChanged)
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.delegate.worktreeCreated)
    await store.receive(\.gitEnvironmentChanged)
    await store.receive(\.repositoriesLoaded) {
      $0.isInitialLoadComplete = true
      $0.$sidebar.withLock { sidebar in
        sidebar.insert(worktree: mainWorktree.id, in: repository.id, bucket: .unpinned)
      }
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [repository.id: .finder]
    }
    #expect(store.state.worktreeHistoryBackStack == [mainWorktree.id])
    #expect(store.state.worktreeHistoryForwardStack.isEmpty)
  }

  @Test func pendingCreateFailureLeavesBackStackEmptyNotSelfReferential() async {
    // Regression for the "ghost back press" surfaced in review:
    // before `restoreSelection` sanitized the back stack, the
    // failure path left [wt1] on the back stack with selection==wt1.
    // Pressing ⌘⌃← would short-circuit and silently drain. Now
    // restoreSelection strips its own match so the stack matches
    // the user's expectation that the failed create was a no-op.
    let repoRoot = "/tmp/repo"
    let mainWorktree = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let pendingID = WorktreeID("pending:\(UUID().uuidString)")
    let repository = makeRepository(id: repoRoot, worktrees: [mainWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .loadingLocalBranches),
      )
    ]
    initialState.selection = .worktree(pendingID)
    initialState.sidebarSelectedWorktreeIDs = [pendingID]
    initialState.worktreeHistoryBackStack = [mainWorktree.id]
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(
      .createRandomWorktreeFailed(
        title: "Unable to create worktree",
        message: "boom",
        pendingID: pendingID,
        previousSelection: mainWorktree.id,
        repositoryID: repository.id
      )
    )
    #expect(store.state.selection == .worktree(mainWorktree.id))
    #expect(store.state.worktreeHistoryBackStack.isEmpty)
    #expect(store.state.worktreeHistoryForwardStack.isEmpty)
  }

  /// Mirrors the base-directory resolution the reducer bakes into the prompt
  /// state, reading the same shared settings so the expectation stays accurate
  /// regardless of the host's home directory.
  private func expectedDefaultWorktreeBaseDirectory(for repositoryRootURL: URL) -> String {
    @Shared(.settingsFile) var settingsFile
    @Shared(.repositorySettings(repositoryRootURL)) var repositorySettings
    return SupacodePaths.worktreeBaseDirectory(
      for: repositoryRootURL,
      globalDefaultPath: settingsFile.global.defaultWorktreeBaseDirectoryPath,
      repositoryOverridePath: repositorySettings.worktreeBaseDirectoryPath
    )
    .path(percentEncoded: false)
  }

  @Test func createRandomWorktreeInRepositoryRejectsFolderRepositories() async {
    // Hotkey / palette / deeplink can all target a folder; the
    // reducer must stop the action up front with an alert rather
    // than sending it into `gitClient.createWorktreeStream`.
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
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          Issue.record("createWorktreeStream must not run for folder repositories")
          continuation.finish()
        }
      }
    }

    await store.send(.createRandomWorktreeInRepository(folderRepo.id)) {
      $0.messages = [
        .failure("Unable to create worktree", detail: "Worktrees are only supported for git repositories.")
      ]
    }
  }
}
