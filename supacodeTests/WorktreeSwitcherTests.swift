import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import OrderedCollections
import SupacodeSettingsFeature
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
struct WorktreeSwitcherTests {
  private static let start = Date(timeIntervalSince1970: 1_000)

  // MARK: - Order

  @Test func openOrder() {
    var state = makeState([
      "idle-never", "idle-old", "working", "waiting-short", "finished", "previous", "waiting-long", "failed", "current",
    ])
    for name in ["idle-old", "previous", "current"] { state.setSingleWorktreeSelection(id(name)) }
    setActivity(.working, since: 5, on: "working", in: &state)
    setActivity(.waiting, since: 50, on: "waiting-short", in: &state)
    setActivity(.finished, since: 1, on: "finished", in: &state)
    setActivity(.waiting, since: 10, on: "waiting-long", in: &state)
    setActivity(.failed, since: 1, on: "failed", in: &state)

    let switcher = WorktreeSwitcher(state)

    #expect(
      switcher.matches.map(\.name) == [
        "previous", "waiting-long", "waiting-short", "failed", "finished", "working", "idle-old", "idle-never",
      ])
    #expect(switcher.matches.indices.filter(switcher.startsGroup(at:)) == [1, 5])
  }

  @Test func previousStaysFirstWhenItNeedsYou() {
    var state = makeState(["other", "previous", "current"])
    for name in ["previous", "current"] { state.setSingleWorktreeSelection(id(name)) }
    setActivity(.waiting, since: 1, on: "other", in: &state)
    setActivity(.waiting, since: 2, on: "previous", in: &state)

    #expect(WorktreeSwitcher(state).matches.map(\.name) == ["previous", "other"])
  }

  @Test func onlyWorktreeIsListedAlthoughCurrent() {
    var state = makeState(["current"])
    state.setSingleWorktreeSelection(id("current"))

    #expect(WorktreeSwitcher(state).matches.map(\.name) == ["current"])
  }

  @Test func pendingRowIsListedAndTerminatingRowsAreNot() {
    var state = makeState(["archiving", "deleting"])
    state.sidebarItems[id: id("archiving")]?.lifecycle = .archiving
    state.sidebarItems[id: id("deleting")]?.lifecycle = .deleting
    state.pendingWorktrees = [
      PendingWorktree(
        id: WorktreeID("\(WorktreeID.pendingPrefix)1"),
        repositoryID: state.repositories[0].id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "feature/new")
      )
    ]
    state.reconcileSidebarForTesting()

    let switcher = WorktreeSwitcher(state)

    #expect(switcher.matches.map(\.name) == ["feature/new"])
    #expect(switcher.matches.first?.activity.status == .creating)
  }

  @Test func createdWorktreeGivesItsStateToItsPendingRow() {
    var state = makeState(["feature/new"])
    let pending = WorktreeID("\(WorktreeID.pendingPrefix)1")
    state.resolvedPendingWorktrees[pending] = .init(
      worktreeID: id("feature/new"), repositoryID: state.repositories[0].id)
    setActivity(.working, since: 3, on: "feature/new", in: &state)

    #expect(WorktreeSwitcher.activities(in: state)[pending]?.status == .working)
  }

  // MARK: - Search

  @Test func typedPrefersLastUsed() {
    var state = makeState(["route", "bugfix/route-stops", "feature/route-planner", "main", "route-current"])
    for name in ["main", "bugfix/route-stops", "feature/route-planner", "route-current"] {
      state.setSingleWorktreeSelection(id(name))
    }
    var switcher = WorktreeSwitcher(state)
    switcher.search("ROU")

    // The current worktree is found, but never before one there is a way to go to.
    #expect(
      switcher.matches.map(\.name) == ["feature/route-planner", "bugfix/route-stops", "route", "route-current"])
    #expect(switcher.newWorktreeName == nil)
    #expect(switcher.matches.indices.contains(where: switcher.startsGroup(at:)) == false)

    switcher.search("")
    #expect(switcher.matches.map(\.name) == ["feature/route-planner", "bugfix/route-stops", "main", "route"])
  }

  @Test func findsBranchBehindTitle() {
    var state = makeState(["feature/legend-panel", "main"])
    state.sidebarItems[id: id("feature/legend-panel")]?.customTitle = "Map key"
    var switcher = WorktreeSwitcher(state)

    switcher.search("legend")
    #expect(switcher.matches.map(\.title) == ["Map key"])
    switcher.search("map")
    #expect(switcher.matches.map(\.name) == ["feature/legend-panel"])
  }

  @Test func findsHostRepositoryAndNumber() {
    var state = makeState(["feature/one", "feature/two"])
    state.sidebarItems[id: id("feature/one")]?.host = RemoteHost(alias: "build-box")
    state.sidebarItems[id: id("feature/two")]?.pullRequest = makePullRequest(318, head: "feature/two")
    var switcher = WorktreeSwitcher(state)

    switcher.search("build-box")
    #expect(switcher.matches.map(\.name) == ["feature/one"])
    switcher.search("#318")
    #expect(switcher.matches.map(\.name) == ["feature/two"])
    switcher.search("atlas two")
    #expect(switcher.matches.map(\.name) == ["feature/two"])
  }

  @Test func pullRequestOfAnotherBranchIsNotFound() {
    var state = makeState(["feature/one"])
    state.sidebarItems[id: id("feature/one")]?.pullRequest = makePullRequest(318, head: "feature/before")
    var switcher = WorktreeSwitcher(state)

    switcher.search("#318")
    #expect(switcher.matches.isEmpty)
  }

  @Test func scatteredLettersCountOnlyWithoutADirectMatch() {
    var switcher = WorktreeSwitcher(makeState(["feature/route-planner", "rpl"]))

    switcher.search("rpl")
    #expect(switcher.matches.map(\.name) == ["rpl"])
    switcher.search("rplan")
    #expect(switcher.matches.map(\.name) == ["feature/route-planner"])
    // A new name can hit by chance, so the way to create it stays.
    #expect(switcher.newWorktreeName == "rplan")
  }

  // MARK: - Folders

  @Test func folderShowsItsNameOnce() {
    let url = URL(fileURLWithPath: "/tmp/notes")
    let folder = Worktree(
      id: Repository.folderWorktreeID(for: url), name: "notes", detail: "", workingDirectory: url,
      repositoryRootURL: url)
    let repository = Repository(
      id: RepositoryID(url.path(percentEncoded: false)), rootURL: url, name: "notes", worktrees: [folder],
      isGitRepository: false)
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    // A title left from the time the folder was a repository loses against the row's own.
    state.$sidebar.withLock { sidebar in
      var section = sidebar.sections[repository.id] ?? .init()
      section.title = "Old"
      section.color = .teal
      sidebar.sections[repository.id] = section
    }
    state.sidebarItems[id: folder.id]?.customTitle = "Design Docs"

    let row = WorktreeSwitcher(state).matches.first
    #expect(row?.name == "Design Docs")
    #expect(row?.title == nil)
    #expect(row?.repository == nil)
    #expect(row?.color == .teal)
  }

  // MARK: - Age

  @Test(arguments: [
    (20.0, "now"), (59, "now"), (60, "1m"), (360, "6m"), (3_600, "1h"), (10_800, "3h"), (259_200, "3d"), (-5, "now"),
  ])
  func age(seconds: TimeInterval, expected: String) {
    #expect(WorktreeSwitcher.age(since: Self.start, now: Self.start + seconds) == expected)
  }

  @Test func unknownStartHasNoAge() {
    #expect(WorktreeSwitcher.age(since: nil, now: Self.start).isEmpty)
  }

  // MARK: - Palette

  @Test func typingSearchesAndSelectsTheFirstRow() async {
    var state = CommandPaletteFeature.State(isPresented: true, mode: .worktreeSwitcher)
    state.switcher = WorktreeSwitcher(makeState(["main", "feature/one", "feature/two"]))
    state.selectedIndex = 2
    let store = TestStore(initialState: state) { CommandPaletteFeature() }

    await store.send(.binding(.set(\.query, "two"))) {
      $0.query = "two"
      $0.switcher.search("two")
      $0.selectedIndex = 0
    }
    #expect(store.state.switcher.matches.map(\.name) == ["feature/two"])
  }

  @Test func noMatchOffersNewWorktree() async {
    var state = CommandPaletteFeature.State(isPresented: true, mode: .worktreeSwitcher)
    state.switcher = WorktreeSwitcher(makeState(["main"]))
    let store = TestStore(initialState: state) { CommandPaletteFeature() }

    await store.send(.binding(.set(\.query, " print-margins "))) {
      $0.query = " print-margins "
      $0.switcher.search("print-margins")
      $0.selectedIndex = 0
    }
    #expect(store.state.switcher.matches.isEmpty)
    #expect(store.state.switcher.count == 1)
    await store.send(.activateSwitcherRow(0)) {
      $0 = CommandPaletteFeature.State()
    }
    await store.receive(.delegate(.newWorktreeNamed("print-margins")))
  }

  @Test func activatingARowThatIsNotThereDoesNothing() async {
    var state = CommandPaletteFeature.State(isPresented: true, mode: .worktreeSwitcher)
    state.switcher = WorktreeSwitcher(makeState(["main"]))
    let store = TestStore(initialState: state) { CommandPaletteFeature() }

    await store.send(.activateSwitcherRow(1))
  }

  // MARK: - App

  @Test(.dependencies) func returnGoesBackToThePreviousWorktree() async {
    var repositories = makeState(["one", "previous", "current"])
    for name in ["previous", "current"] { repositories.setSingleWorktreeSelection(id(name)) }
    let store = makeStore(repositories)

    await store.send(.commandPalette(.togglePresentInMode(.worktreeSwitcher)))
    #expect(store.state.commandPalette.selectedIndex == 0)
    await store.send(.commandPalette(.activateSwitcherRow(0)))
    await store.receive(\.repositories.selectWorktree)
    #expect(store.state.repositories.selectedWorktreeID == id("previous"))
  }

  @Test(.dependencies) func orderFixedWhileOpen() async throws {
    let store = makeStore(makeState(["one", "two"]))

    await store.send(.commandPalette(.togglePresentInMode(.worktreeSwitcher)))
    let order = store.state.commandPalette.switcher.matches.map(\.name)
    let last = try #require(order.last)
    let failure = RowFailure(title: "Setup failed", tabID: nil, since: Self.start)
    await store.send(.repositories(.sidebarItems(.element(id: id(last), action: .failureChanged(failure)))))

    #expect(store.state.commandPalette.switcher.matches.map(\.name) == order)
    // Only the state is read live.
    #expect(WorktreeSwitcher.activities(in: store.state.repositories)[id(last)]?.status == .failed)
  }

  @Test(.dependencies) func aWorktreeThatIsGoneIsNotSelected() async {
    var repositories = makeState(["one", "current"])
    repositories.setSingleWorktreeSelection(id("current"))
    let store = makeStore(repositories)

    await store.send(.commandPalette(.delegate(.selectWorktree(id("gone")))))
    await store.receive(\.commandPalette.delegate.dismissedWithoutSelection)
    #expect(store.state.repositories.selectedWorktreeID == id("current"))
  }

  @Test(.dependencies) func typedNameIsHandedToThePromptAndChecked() async {
    let store = makePromptStore()

    await store.send(.commandPalette(.delegate(.newWorktreeNamed("print-margins"))))
    await store.finish()
    await store.skipReceivedActions()
    #expect(store.state.repositories.worktreeCreationPrompt?.branchName == "print-margins")
    #expect(store.state.repositories.worktreeCreationPrompt?.branchAvailability == .reusable)
  }

  @Test(.dependencies) func supersededRequestKeepsTheNameInTheOpenSheet() async {
    let store = makePromptStore()
    let repositoryID = store.state.repositories.repositories[0].id

    await store.send(.commandPalette(.delegate(.newWorktreeNamed("print-margins"))))
    await store.receive(\.repositories.createRandomWorktreeInRepository)
    #expect(store.state.repositories.parkedWorktreeRequests[repositoryID]?.branchName == "print-margins")

    await store.send(.repositories(.createRandomWorktreeInRepository(repositoryID)))
    await store.finish()
    await store.skipReceivedActions(strict: false)
    #expect(store.state.repositories.parkedWorktreeRequests[repositoryID]?.branchName == "print-margins")
    // The sheet is open already, and nothing in it is lost.
    #expect(store.state.repositories.worktreeCreationPrompt?.branchName == "print-margins")
  }

  @Test(.dependencies) func typedNameIsUsedWithoutThePrompt() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.promptForWorktreeCreation = false }
    let store = makeStore(makeState(["main"]))
    store.dependencies.uuid = .incrementing
    store.dependencies.date = .constant(Date(timeIntervalSince1970: 1_000))
    store.dependencies.gitClient.localBranchNames = { _ in throw CancellationError() }

    await store.send(.commandPalette(.delegate(.newWorktreeNamed("print-margins"))))
    await store.receive(\.repositories.createWorktreeInRepository)
    #expect(store.state.repositories.pendingWorktrees.first?.progress.worktreeName == "print-margins")
    await store.finish()
  }

  // MARK: - Helpers

  private func id(_ name: String) -> Worktree.ID { WorktreeID("/tmp/atlas-web/\(name)") }

  private func makeState(_ names: [String]) -> RepositoriesFeature.State {
    let root = URL(fileURLWithPath: "/tmp/atlas-web")
    let worktrees = names.map { name in
      Worktree(
        id: id(name), name: name, detail: "", workingDirectory: URL(fileURLWithPath: id(name).rawValue),
        repositoryRootURL: root)
    }
    let repository = Repository(
      id: RepositoryID(root.path(percentEncoded: false)), rootURL: root, name: "atlas-web",
      worktrees: IdentifiedArray(uniqueElements: worktrees))
    return RepositoriesFeature.State(reconciledRepositories: [repository])
  }

  private func setActivity(
    _ status: ActivityStatus, since seconds: TimeInterval, on name: String, in state: inout RepositoriesFeature.State
  ) {
    state.sidebarItems[id: id(name)]?.agentSnapshot.statuses = [
      AgentStatus(agent: .claude, surfaceID: UUID(), state: ActivityState(status, since: Self.start + seconds))
    ]
  }

  private func makePullRequest(_ number: Int, head: String) -> ForgePullRequest {
    ForgePullRequest(
      number: number, title: "PR", state: .open, additions: 0, deletions: 0, isDraft: false, reviewDecision: nil,
      mergeable: nil, mergeStateStatus: nil, updatedAt: nil, mergedAt: nil, url: "https://example.com/pull/\(number)",
      headRefName: head, baseRefName: "main", commitsCount: 1, authorLogin: "someone", statusCheckRollup: nil,
      mergeQueueEntry: nil)
  }

  /// Asks for a new worktree's name in the prompt; every branch exists without a worktree.
  private func makePromptStore() -> TestStoreOf<AppFeature> {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.promptForWorktreeCreation = true }
    let store = makeStore(makeState(["main"]))
    store.dependencies.continuousClock = ImmediateClock()
    store.dependencies.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
    store.dependencies.gitClient.remoteNames = { _ in ["origin"] }
    store.dependencies.gitClient.branchInventory = { _, _ in GitBranchInventory() }
    store.dependencies.gitClient.branchAvailability = { _, _ in .reusable }
    return store
  }

  private func makeStore(_ repositories: RepositoriesFeature.State) -> TestStoreOf<AppFeature> {
    let store = TestStore(
      initialState: AppFeature.State(repositories: repositories, settings: SettingsFeature.State())
    ) {
      AppFeature()
    }
    store.exhaustivity = .off
    return store
  }
}
