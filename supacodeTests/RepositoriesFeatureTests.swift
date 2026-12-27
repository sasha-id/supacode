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
struct RepositoriesFeatureTests: RepositoriesFeatureTestSupport {
  @Test func toggleInspectorPaneOpensSwapsAndCloses() async {
    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.sidebarStructureAutoRecompute = false
    }

    // Opens on the target pane (which defaults to `.git`).
    await store.send(.toggleInspectorPane(.git)) {
      $0.inspectorPresented = true
    }
    // A different pane swaps the inspector content while staying open.
    await store.send(.toggleInspectorPane(.files)) {
      $0.inspectorPane = .files
    }
    await store.receive(\.fileExplorer.contextChanged) {
      $0.fileExplorer.isVisible = true
    }
    // Re-toggling the active pane closes the inspector but keeps the pane.
    await store.send(.toggleInspectorPane(.files)) {
      $0.inspectorPresented = false
    }
    await store.receive(\.fileExplorer.contextChanged) {
      $0.fileExplorer.isVisible = false
    }
    // Toggling the retained pane while closed reopens it (the guard leans on
    // `inspectorPresented`, not the pane, to decide open vs close).
    await store.send(.toggleInspectorPane(.files)) {
      $0.inspectorPresented = true
    }
    await store.receive(\.fileExplorer.contextChanged) {
      $0.fileExplorer.isVisible = true
    }
  }

  @Test func setInspectorPresentedKeepsSelectedPane() async {
    var initialState = RepositoriesFeature.State()
    initialState.inspectorPane = .files
    initialState.fileExplorer.isVisible = true
    initialState.inspectorPresented = true
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.sidebarStructureAutoRecompute = false
    }

    // A drag-to-collapse only flips presentation; the pane must survive so a
    // drag back open doesn't render an empty inspector.
    await store.send(.setInspectorPresented(false)) {
      $0.inspectorPresented = false
    }
    await store.receive(\.fileExplorer.contextChanged) {
      $0.fileExplorer.isVisible = false
    }
    await store.send(.setInspectorPresented(true)) {
      $0.inspectorPresented = true
    }
    await store.receive(\.fileExplorer.contextChanged) {
      $0.fileExplorer.isVisible = true
    }
  }

  @Test func refreshWorktreesSetsRefreshingStateUntilLoadCompletes() async {
    let worktree = makeWorktree(id: "/tmp/repo/main", name: "main")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree])
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.worktrees = { _ in [worktree] }
    }

    await store.send(.refreshWorktrees) {
      $0.isRefreshingWorktrees = true
    }
    await store.receive(\.reloadRepositories)
    await store.receive(\.gitEnvironmentChanged)
    await store.receive(\.repositoriesLoaded) {
      $0.isRefreshingWorktrees = false
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    // The roster landed, so the open-action map resolves off the reducer.
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [repository.id: .finder]
    }
  }

  @Test func refreshWorktreesWithoutRootsStopsRefreshingImmediately() async {
    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    }

    await store.send(.refreshWorktrees) {
      $0.isRefreshingWorktrees = true
    }
    await store.receive(\.reloadRepositories) {
      $0.isRefreshingWorktrees = false
    }
  }

  @Test func repositoriesLoadedClearsRefreshingState() async {
    let worktree = makeWorktree(id: "/tmp/repo/main", name: "main")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree])
    var initialState = makeState(repositories: [repository])
    initialState.isRefreshingWorktrees = true
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(
      .repositoriesLoaded(
        [repository],
        failures: [],
        roots: [repository.rootURL],
        animated: false
      )
    ) {
      $0.isRefreshingWorktrees = false
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [repository.id: .finder]
    }
  }

  @Test func firstRepositoriesLoadedPreservesMigratedPinnedEntryMissingFromRoster() async {
    // T5 — first-load reconcile must not clobber migrated data.
    // The migrator writes pinned worktree IDs into `sidebar.json`
    // before the first git-roster hydration. If the first
    // `.repositoriesLoaded` tick sees a partial roster (e.g. the
    // `feature` worktree is still loading), the liveness prune
    // would silently drop the migrated pin and the user would
    // lose curation on launch. The reducer guards this by gating
    // the destructive prune on `state.isInitialLoadComplete`:
    // the seed + orphan-preservation passes still run, but the
    // curated `.pinned` items are copied forward verbatim. On
    // the SECOND tick (`isInitialLoadComplete == true`) the
    // prune resumes normally and a still-missing worktree is
    // finally dropped.
    let repoRoot = "/tmp/repo"
    let mainWorktree = Worktree(
      id: WorktreeID(repoRoot),
      name: "main",
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: repoRoot),
      repositoryRootURL: URL(fileURLWithPath: repoRoot),
    )
    let featureWorktree = makeWorktree(
      id: "/tmp/repo/feature",
      name: "feature",
      repoRoot: repoRoot,
    )
    // Initial repository list contains only the main worktree —
    // simulating the transient roster race on first boot where
    // the `feature` worktree hasn't hydrated yet.
    let mainOnlyRepository = makeRepository(id: repoRoot, worktrees: [mainWorktree])

    var initialState = RepositoriesFeature.State()
    initialState.repositories = [mainOnlyRepository]
    initialState.repositoryRoots = [mainOnlyRepository.rootURL]
    initialState.isInitialLoadComplete = false
    initialState.$sidebar.withLock { sidebar in
      sidebar.sections[RepositoryID(repoRoot)] = .init(
        buckets: [.pinned: .init(items: [featureWorktree.id: .init()])]
      )
    }

    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    // First tick: migrated pin MUST survive the transient roster.
    await store.send(
      .repositoriesLoaded(
        [mainOnlyRepository],
        failures: [],
        roots: [mainOnlyRepository.rootURL],
        animated: false,
      )
    ) {
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [mainOnlyRepository.id: .finder]
    }
    #expect(
      store.state.sidebar.sections[RepositoryID(repoRoot)]?.buckets[.pinned]?.items[featureWorktree.id] != nil
    )

    // Second tick with `isInitialLoadComplete == true`: the
    // stale pinned entry is now eligible for the destructive
    // drop because the reducer trusts the roster from load #2
    // onward. The drop happens inside the `$sidebar.withLock`
    // closure so the shared state is mutated in-place.
    await store.send(
      .repositoriesLoaded(
        [mainOnlyRepository],
        failures: [],
        roots: [mainOnlyRepository.rootURL],
        animated: false,
      )
    ) {
      $0.$sidebar.withLock { sidebar in
        sidebar.sections[RepositoryID(repoRoot)] = .init(buckets: [.pinned: .init(items: [:])])
      }
      $0.reconcileSidebarForTesting()
    }
    // Every roster load re-reads the open actions. Nothing changed, so it writes nothing.
    await store.receive(\.openActionsResolved)
    #expect(
      store.state.sidebar.sections[RepositoryID(repoRoot)]?.buckets[.pinned]?.items[featureWorktree.id] == nil
    )
  }

  /// The list of repositories is empty when the settings cannot be read, so it says nothing about the archive.
  @Test(.dependencies, arguments: [true, false])
  func archivedEntriesStayWhileTheSettingsCannotBeRead(isUnreadable: Bool) async {
    let archivedID = WorktreeID("/tmp/repo/feature")
    let state = RepositoriesFeature.State()
    state.$sidebar.withLock { sidebar in
      sidebar.sections["/tmp/repo"] = .init(
        buckets: [.archived: .init(items: [archivedID: .init(archivedAt: Date(timeIntervalSince1970: 0))])])
    }
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.settingsFileStorage = SettingsFileStorage(
        load: { _ in throw CocoaError(isUnreadable ? .fileReadNoPermission : .fileReadNoSuchFile) },
        save: { _, _ in })
      $0.settingsFileURL = URL(fileURLWithPath: "/tmp/supacode-settings-\(UUID().uuidString).json")
      $0.settingsStoreHealth = SettingsStoreHealth()
    }
    store.exhaustivity = .off

    await store.send(.repositoriesLoaded([], failures: [], roots: [], animated: false))
    await store.finish()

    let archived = store.state.sidebar.sections["/tmp/repo"]?.buckets[.archived]?.items[archivedID]
    #expect((archived != nil) == isUnreadable)
  }

  @Test func selectWorktreeSendsDelegate() async {
    let worktree = makeWorktree(id: "/tmp/wt", name: "fox")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree])
    let store = TestStore(initialState: makeState(repositories: [repository])) {
      RepositoriesFeature()
    }

    await store.send(.selectWorktree(worktree.id)) {
      $0.selection = .worktree(worktree.id)
      $0.sidebarSelectedWorktreeIDs = [worktree.id]
      $0.worktreeMRU = [worktree.id]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
  }

  @Test func selectWorktreeCollapsesSidebarSelectedWorktreeIDs() async {
    let wt1 = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: "/tmp/repo")
    let wt2 = makeWorktree(id: "/tmp/repo/wt2", name: "wt2", repoRoot: "/tmp/repo")
    let wt3 = makeWorktree(id: "/tmp/repo/wt3", name: "wt3", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1, wt2, wt3])
    var initialState = makeState(repositories: [repository])
    initialState.selection = .worktree(wt1.id)
    initialState.sidebarSelectedWorktreeIDs = [wt1.id, wt2.id, wt3.id]
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.selectWorktree(wt2.id)) {
      $0.selection = .worktree(wt2.id)
      $0.sidebarSelectedWorktreeIDs = [wt2.id]
      $0.worktreeHistoryBackStack = [wt1.id]
      $0.worktreeMRU = [wt2.id]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
  }

  @Test func setSidebarSelectedWorktreeIDsKeepsSelectedAndPrunesUnknown() async {
    let worktree1 = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: "/tmp/repo")
    let worktree2 = makeWorktree(id: "/tmp/repo/wt2", name: "wt2", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree1, worktree2])
    var initialState = makeState(repositories: [repository])
    initialState.selection = .worktree(worktree1.id)
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(
      .setSidebarSelectedWorktreeIDs(
        [worktree2.id, "/tmp/repo/unknown"]
      )
    ) {
      $0.sidebarSelectedWorktreeIDs = [worktree1.id, worktree2.id]
    }
  }

  @Test func selectArchivedWorktreesClearsSidebarSelectedWorktreeIDs() async {
    let worktree1 = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: "/tmp/repo")
    let worktree2 = makeWorktree(id: "/tmp/repo/wt2", name: "wt2", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree1, worktree2])
    var initialState = makeState(repositories: [repository])
    initialState.selection = .worktree(worktree1.id)
    initialState.sidebarSelectedWorktreeIDs = [worktree1.id, worktree2.id]
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.selectArchivedWorktrees) {
      $0.selection = .archivedWorktrees
      $0.sidebarSelectedWorktreeIDs = []
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
  }

  @Test func markingSeveralLeavesTheOpenWorktreeOpen() async {
    let names = ["wt1", "wt2", "wt3"]
    let worktrees = names.map { makeWorktree(id: "/tmp/repo/\($0)", name: $0, repoRoot: "/tmp/repo") }
    let ids = worktrees.map(\.id)
    var initialState = makeState(repositories: [makeRepository(id: "/tmp/repo", worktrees: worktrees)])
    initialState.selection = .worktree(ids[0])
    initialState.sidebarSelectedWorktreeIDs = Set(ids)
    initialState.worktreeMRU = [ids[0]]
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    // The open one is unmarked: nothing is opened, recorded or focused.
    await store.send(.selectionChanged([.worktree(ids[1]), .worktree(ids[2])], focusTerminal: true)) {
      $0.sidebarSelectedWorktreeIDs = [ids[1], ids[2]]
    }
    #expect(store.state.sidebarSelections == [.worktree(ids[1]), .worktree(ids[2])])

    await store.send(.selectionChanged([.worktree(ids[2])])) {
      $0.selection = .worktree(ids[2])
      $0.sidebarSelectedWorktreeIDs = [ids[2]]
      $0.worktreeHistoryBackStack = [ids[0]]
      $0.worktreeMRU = [ids[2], ids[0]]
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
  }

  @Test func theOpenWorktreeIsMarkedAgainWhenTheMarkedOnesAreGone() {
    let worktrees = ["wt1", "wt2", "wt3"].map {
      makeWorktree(id: "/tmp/repo/\($0)", name: $0, repoRoot: "/tmp/repo")
    }
    let repository = makeRepository(id: "/tmp/repo", worktrees: worktrees)
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.selection = .worktree(worktrees[0].id)
    state.sidebarSelectedWorktreeIDs = [worktrees[1].id, worktrees[2].id]
    state.$sidebar.withLock {
      $0.archive(worktree: worktrees[1].id, in: repository.id, from: .unpinned, at: .distantPast)
    }
    RepositoriesFeature.syncSidebar(&state)
    #expect(state.sidebarSelectedWorktreeIDs == [worktrees[0].id])
  }

  @Test func pinningSeveralKeepsTheirOrderAndReachesTheMainWorktree() async {
    let main = makeWorktree(id: "/tmp/repo", name: "main", repoRoot: "/tmp/repo")
    let others = ["a", "b"].map { makeWorktree(id: "/tmp/repo/\($0)", name: $0, repoRoot: "/tmp/repo") }
    let repository = makeRepository(id: "/tmp/repo", worktrees: [main] + others)
    var initialState = makeState(repositories: [repository])
    initialState.reconcileSidebarForTesting()
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    let ids = [main.id] + others.map(\.id)
    await store.send(.setWorktreesPinned(ids, true))
    let pinned = store.state.sidebar.sections[repository.id]?.buckets[.pinned]?.items.keys
    #expect(pinned.map { Array($0) } == ids)
    #expect(ids.allSatisfy { store.state.sidebarItems[id: $0]?.isPinned == true })

    await store.send(.setWorktreesPinned(ids, false))
    #expect(ids.allSatisfy { store.state.sidebarItems[id: $0]?.isPinned == false })
  }

  @Test func sidebarSelectionChangedClearsSelectionWhenEmpty() async {
    let worktree = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree])
    var initialState = makeState(repositories: [repository])
    initialState.selection = .worktree(worktree.id)
    initialState.sidebarSelectedWorktreeIDs = [worktree.id]
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.selectionChanged([])) {
      $0.selection = nil
      $0.sidebarSelectedWorktreeIDs = []
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
  }

  @Test func sidebarSelectionChangedArchivesAndClearsSidebarSelection() async {
    let worktree1 = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: "/tmp/repo")
    let worktree2 = makeWorktree(id: "/tmp/repo/wt2", name: "wt2", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree1, worktree2])
    var initialState = makeState(repositories: [repository])
    initialState.selection = .worktree(worktree1.id)
    initialState.sidebarSelectedWorktreeIDs = [worktree1.id, worktree2.id]
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.selectionChanged([.archivedWorktrees])) {
      $0.selection = .archivedWorktrees
      $0.sidebarSelectedWorktreeIDs = []
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
  }

  @Test func sidebarRepositoryExpansionChangedUpdatesCollapsedRepositoryIDs() async {
    let worktree = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree])
    var initialState = makeState(repositories: [repository])
    initialState.reconcileSidebarForTesting()
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.repositoryExpansionChanged(repository.id, isExpanded: false)) {
      $0.$sidebar.withLock { $0.sections[repository.id, default: .init()].collapsed = true }
      $0.applyPostReduceCacheRecomputes()
    }

    await store.send(.repositoryExpansionChanged(repository.id, isExpanded: true)) {
      $0.$sidebar.withLock { $0.sections[repository.id, default: .init()].collapsed = false }
      $0.applyPostReduceCacheRecomputes()
    }
  }

  @Test func repositoryExpansionChangedIsIdempotent() async {
    let worktree = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree])
    var initialState = makeState(repositories: [repository])
    initialState.reconcileSidebarForTesting()
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.repositoryExpansionChanged(repository.id, isExpanded: false)) {
      $0.$sidebar.withLock { $0.sections[repository.id, default: .init()].collapsed = true }
      $0.applyPostReduceCacheRecomputes()
    }

    // Collapsing again should be a no-op.
    await store.send(.repositoryExpansionChanged(repository.id, isExpanded: false))
  }

  @Test func setAllSidebarGroupsExpandedCollapsesEveryRepositorySection() async {
    let worktreeA = makeWorktree(id: "/tmp/repoA/wt1", name: "wt1", repoRoot: "/tmp/repoA")
    let worktreeB = makeWorktree(id: "/tmp/repoB/wt1", name: "wt1", repoRoot: "/tmp/repoB")
    let repoA = makeRepository(id: "/tmp/repoA", name: "repoA", worktrees: [worktreeA])
    let repoB = makeRepository(id: "/tmp/repoB", name: "repoB", worktrees: [worktreeB])
    var initialState = makeState(repositories: [repoA, repoB])
    initialState.reconcileSidebarForTesting()
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    // No repo has a persisted section yet, so collapse-all must materialize one
    // for every repo in the roster.
    await store.send(.setAllSidebarGroupsExpanded(false)) {
      $0.$sidebar.withLock { sidebar in
        for repositoryID in [repoA.id, repoB.id] {
          sidebar.sections[repositoryID, default: .init()].collapsed = true
        }
      }
      $0.applyPostReduceCacheRecomputes(.sidebarStructure)
    }

    #expect(store.state.sidebar.sections[repoA.id]?.collapsed == true)
    #expect(store.state.sidebar.sections[repoB.id]?.collapsed == true)
  }

  @Test func setAllSidebarGroupsExpandedCollapsePreservesBranchPrefixes() async {
    let worktreeA = makeWorktree(id: "/tmp/repoA/wt1", name: "feature/x", repoRoot: "/tmp/repoA")
    let repoA = makeRepository(id: "/tmp/repoA", name: "repoA", worktrees: [worktreeA])
    var initialState = makeState(repositories: [repoA])
    initialState.reconcileSidebarForTesting()
    // Seed an expanded section with a collapsed branch group so collapse-all has
    // a prefix that must survive.
    initialState.$sidebar.withLock { sidebar in
      sidebar.sections[repoA.id, default: .init()].collapsed = false
      sidebar.sections[repoA.id, default: .init()].buckets[.unpinned] = .init(collapsedBranchPrefixes: [
        "feature"
      ])
    }
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.setAllSidebarGroupsExpanded(false)) {
      $0.$sidebar.withLock { sidebar in
        sidebar.sections[repoA.id, default: .init()].collapsed = true
      }
      $0.applyPostReduceCacheRecomputes(.sidebarStructure)
    }

    #expect(store.state.sidebar.sections[repoA.id]?.collapsed == true)
    #expect(
      store.state.sidebar.sections[repoA.id]?.buckets[.unpinned]?.collapsedBranchPrefixes == ["feature"]
    )
  }

  @Test func setAllSidebarGroupsExpandedExpandsSectionsAndClearsEveryBucketsBranchPrefixes() async {
    let worktreeA = makeWorktree(id: "/tmp/repoA/wt1", name: "feature/x", repoRoot: "/tmp/repoA")
    let worktreeB = makeWorktree(id: "/tmp/repoB/wt1", name: "hotfix/y", repoRoot: "/tmp/repoB")
    let repoA = makeRepository(id: "/tmp/repoA", name: "repoA", worktrees: [worktreeA])
    let repoB = makeRepository(id: "/tmp/repoB", name: "repoB", worktrees: [worktreeB])
    var initialState = makeState(repositories: [repoA, repoB])
    initialState.reconcileSidebarForTesting()
    // Collapse every section and seed collapsed branch groups across multiple
    // buckets and repos, so expand-all has to clear more than one bucket.
    initialState.$sidebar.withLock { sidebar in
      sidebar.sections[repoA.id, default: .init()].collapsed = true
      sidebar.sections[repoB.id, default: .init()].collapsed = true
      sidebar.sections[repoA.id, default: .init()].buckets[.pinned] = .init(collapsedBranchPrefixes: [
        "release"
      ])
      sidebar.sections[repoA.id, default: .init()].buckets[.unpinned] = .init(collapsedBranchPrefixes: [
        "feature"
      ])
      sidebar.sections[repoB.id, default: .init()].buckets[.unpinned] = .init(collapsedBranchPrefixes: [
        "hotfix"
      ])
    }
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.setAllSidebarGroupsExpanded(true)) {
      $0.$sidebar.withLock { sidebar in
        for repositoryID in [repoA.id, repoB.id] {
          guard var section = sidebar.sections[repositoryID] else { continue }
          section.collapsed = false
          for bucketID in Array(section.buckets.keys) {
            section.buckets[bucketID]?.collapsedBranchPrefixes.removeAll()
          }
          sidebar.sections[repositoryID] = section
        }
      }
      $0.applyPostReduceCacheRecomputes(.sidebarStructure)
    }

    #expect(store.state.sidebar.sections[repoA.id]?.collapsed == false)
    #expect(store.state.sidebar.sections[repoB.id]?.collapsed == false)
    #expect(
      store.state.sidebar.sections[repoA.id]?.buckets[.pinned]?.collapsedBranchPrefixes.isEmpty == true
    )
    #expect(
      store.state.sidebar.sections[repoA.id]?.buckets[.unpinned]?.collapsedBranchPrefixes.isEmpty == true
    )
    #expect(
      store.state.sidebar.sections[repoB.id]?.buckets[.unpinned]?.collapsedBranchPrefixes.isEmpty == true
    )
  }

  @Test func setAllSidebarGroupsExpandedIsNoOpWhenAlreadyExpanded() async {
    let worktreeA = makeWorktree(id: "/tmp/repoA/wt1", name: "wt1", repoRoot: "/tmp/repoA")
    let repoA = makeRepository(id: "/tmp/repoA", name: "repoA", worktrees: [worktreeA])
    var initialState = makeState(repositories: [repoA])
    initialState.reconcileSidebarForTesting()
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    // Already expanded with no persisted section, so expand-all writes nothing.
    await store.send(.setAllSidebarGroupsExpanded(true))

    #expect(store.state.isRepositoryExpanded(repoA.id))
    #expect(store.state.sidebar.sections[repoA.id] == nil)
  }

  @Test func setAllSidebarGroupsExpandedExpandsFolderRepositorySection() async {
    let folderURL = URL(fileURLWithPath: "/tmp/folderRepo")
    let folderWorktree = Worktree(
      id: Repository.folderWorktreeID(for: folderURL),
      kind: .folder,
      name: Repository.name(for: folderURL),
      detail: "",
      workingDirectory: folderURL,
      repositoryRootURL: folderURL
    )
    let folderRepo = Repository(
      id: RepositoryID("/tmp/folderRepo"),
      rootURL: folderURL,
      name: Repository.name(for: folderURL),
      worktrees: IdentifiedArray(uniqueElements: [folderWorktree]),
      isGitRepository: false
    )
    var initialState = makeState(repositories: [folderRepo])
    initialState.reconcileSidebarForTesting()
    initialState.$sidebar.withLock { sidebar in
      sidebar.sections[folderRepo.id, default: .init()].collapsed = true
    }
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.setAllSidebarGroupsExpanded(true)) {
      $0.$sidebar.withLock { sidebar in
        guard var section = sidebar.sections[folderRepo.id] else { return }
        section.collapsed = false
        for bucketID in Array(section.buckets.keys) {
          section.buckets[bucketID]?.collapsedBranchPrefixes.removeAll()
        }
        sidebar.sections[folderRepo.id] = section
      }
      $0.applyPostReduceCacheRecomputes(.sidebarStructure)
    }

    #expect(store.state.sidebar.sections[folderRepo.id]?.collapsed == false)
  }

  @Test func setAllSidebarGroupsExpandedOnEmptySidebarIsNoOp() async {
    var initialState = makeState(repositories: [])
    initialState.reconcileSidebarForTesting()
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.setAllSidebarGroupsExpanded(true))
    await store.send(.setAllSidebarGroupsExpanded(false))
  }

  @Test func sidebarSelectionChangedWithoutFocusTerminalDoesNotInsertPendingFocus() async {
    let wt1 = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: "/tmp/repo")
    let wt2 = makeWorktree(id: "/tmp/repo/wt2", name: "wt2", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1, wt2])
    var initialState = makeState(repositories: [repository])
    initialState.selection = .worktree(wt1.id)
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.selectionChanged([.worktree(wt2.id)])) {
      $0.selection = .worktree(wt2.id)
      $0.sidebarSelectedWorktreeIDs = [wt2.id]
      $0.worktreeHistoryBackStack = [wt1.id]
      $0.worktreeMRU = [wt2.id]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
    #expect(store.state.sidebarItems.allSatisfy { !$0.shouldFocusTerminal })
  }

  @Test func sidebarSelectionChangedKeepsCurrentSelectionDuringMultiSelect() async {
    let wt1 = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: "/tmp/repo")
    let wt2 = makeWorktree(id: "/tmp/repo/wt2", name: "wt2", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1, wt2])
    var initialState = makeState(repositories: [repository])
    initialState.selection = .worktree(wt1.id)
    initialState.sidebarSelectedWorktreeIDs = [wt1.id]
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(
      .selectionChanged([.worktree(wt1.id), .worktree(wt2.id)], focusTerminal: true)
    ) {
      $0.selection = .worktree(wt1.id)
      $0.sidebarSelectedWorktreeIDs = [wt1.id, wt2.id]
      $0.worktreeMRU = [wt1.id]
    }
    #expect(store.state.sidebarItems.allSatisfy { !$0.shouldFocusTerminal })
  }

  @Test func repositoriesLoadedPrunesCollapsedRepositoryIDs() async {
    let repoAID = "/tmp/repo-a"
    let repoBID = "/tmp/repo-b"
    let repoA = makeRepository(
      id: repoAID,
      worktrees: [makeWorktree(id: "\(repoAID)/wt1", name: "wt1", repoRoot: repoAID)]
    )
    let repoB = makeRepository(
      id: repoBID,
      worktrees: [makeWorktree(id: "\(repoBID)/wt1", name: "wt1", repoRoot: repoBID)]
    )
    let initialState = makeState(repositories: [repoA, repoB])
    initialState.$sidebar.withLock { sidebar in
      for id in [repoA.id, repoB.id, "/tmp/missing"] {
        sidebar.sections[id, default: .init()].collapsed = true
      }
    }
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(
      .repositoriesLoaded(
        [repoA],
        failures: [],
        roots: [repoA.rootURL],
        animated: false
      )
    ) {
      $0.repositories = [repoA]
      $0.repositoryRoots = [repoA.rootURL]
      $0.$sidebar.withLock { sidebar in
        var rebuilt: OrderedDictionary<Repository.ID, SidebarState.Section> = [:]
        rebuilt[repoA.id] = sidebar.sections[repoA.id] ?? .init()
        sidebar.sections = rebuilt
      }
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.delegate.repositoriesChanged)
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [repoA.id: .finder]
    }
  }

  @Test func sidebarSelectionChangedWithAllUnknownWorktreeIDsClearsSelection() async {
    let worktree = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree])
    var initialState = makeState(repositories: [repository])
    initialState.selection = .worktree(worktree.id)
    initialState.sidebarSelectedWorktreeIDs = [worktree.id]
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.selectionChanged([.worktree("/tmp/unknown")])) {
      $0.selection = nil
      $0.sidebarSelectedWorktreeIDs = []
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
  }

  @Test func sidebarSelectionChangedWithMixedArchivedAndWorktreeSelectsArchived() async {
    let worktree = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree])
    var initialState = makeState(repositories: [repository])
    initialState.selection = .worktree(worktree.id)
    initialState.sidebarSelectedWorktreeIDs = [worktree.id]
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.selectionChanged([.archivedWorktrees, .worktree(worktree.id)])) {
      $0.selection = .archivedWorktrees
      $0.sidebarSelectedWorktreeIDs = []
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
  }

  @Test func repositoryExpansionChangedMultipleRepositoriesKeepsSortedOrder() async {
    let repoA = makeRepository(
      id: "/tmp/repo-a",
      worktrees: [makeWorktree(id: "/tmp/repo-a/wt1", name: "wt1", repoRoot: "/tmp/repo-a")],
    )
    let repoB = makeRepository(
      id: "/tmp/repo-b",
      worktrees: [makeWorktree(id: "/tmp/repo-b/wt1", name: "wt1", repoRoot: "/tmp/repo-b")],
    )
    var initialState = makeState(repositories: [repoA, repoB])
    initialState.reconcileSidebarForTesting()
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    // Collapse B first, then A. With the bucketed sidebar there
    // is no "sorted order" of collapsed IDs — collapse state lives
    // per-section, so the assertion is just that the .collapsed
    // bit flips on the targeted section.
    await store.send(.repositoryExpansionChanged(repoB.id, isExpanded: false)) {
      $0.$sidebar.withLock { $0.sections[repoB.id, default: .init()].collapsed = true }
      $0.applyPostReduceCacheRecomputes()
    }
    await store.send(.repositoryExpansionChanged(repoA.id, isExpanded: false)) {
      $0.$sidebar.withLock { $0.sections[repoA.id, default: .init()].collapsed = true }
      $0.applyPostReduceCacheRecomputes()
    }
  }

  @Test func sidebarSelectionChangedSameWorktreeSuppressesDelegateAndFocus() async {
    let wt1 = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1])
    var initialState = makeState(repositories: [repository])
    initialState.selection = .worktree(wt1.id)
    initialState.sidebarSelectedWorktreeIDs = [wt1.id]
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    // Re-selecting the same worktree should not fire delegate or insert pending focus.
    // The selection itself is unchanged, but it still records as most-recently-used.
    await store.send(.selectionChanged([.worktree(wt1.id)], focusTerminal: true)) {
      $0.worktreeMRU = [wt1.id]
    }
    #expect(store.state.sidebarItems.allSatisfy { !$0.shouldFocusTerminal })
  }

  @Test func repositoriesLoadedFiresDelegateWhenWorktreePropertiesChange() async {
    let repoRoot = "/tmp/repo"
    let worktree = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [worktree])
    var initialState = makeState(repositories: [repository])
    initialState.selection = .worktree(worktree.id)
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    // Same worktree ID but different workingDirectory triggers delegate.
    let movedWorktree = Worktree(
      id: worktree.id,
      name: worktree.name,
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: "/tmp/repo/moved-wt1"),
      repositoryRootURL: worktree.repositoryRootURL,
    )
    let updatedRepository = makeRepository(id: repoRoot, worktrees: [movedWorktree])
    await store.send(
      .repositoriesLoaded(
        [updatedRepository],
        failures: [],
        roots: [repository.rootURL],
        animated: false,
      )
    ) {
      $0.repositories = [updatedRepository]
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.delegate.repositoriesChanged)
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [repository.id: .finder]
    }
  }

  @Test func sidebarSelectionChangedWithMixedValidAndInvalidIDsKeepsValidOnly() async {
    let wt1 = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1])
    var initialState = makeState(repositories: [repository])
    initialState.selection = .worktree(wt1.id)
    initialState.sidebarSelectedWorktreeIDs = [wt1.id]
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    // Valid ID kept, unknown ID silently dropped.
    await store.send(.selectionChanged([.worktree(wt1.id), .worktree("/tmp/unknown")])) {
      $0.worktreeMRU = [wt1.id]
    }
    #expect(store.state.sidebarSelectedWorktreeIDs == [wt1.id])
  }

  @Test func sidebarSelectionsComputedPropertyReflectsState() {
    let wt1 = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: "/tmp/repo")
    let wt2 = makeWorktree(id: "/tmp/repo/wt2", name: "wt2", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1, wt2])
    var state = makeState(repositories: [repository])

    // No selection.
    #expect(state.sidebarSelections.isEmpty)

    // Single selection.
    state.selection = .worktree(wt1.id)
    #expect(state.sidebarSelections == [.worktree(wt1.id)])

    // Multi-selection includes selectedWorktreeID.
    state.sidebarSelectedWorktreeIDs = [wt2.id]
    #expect(state.sidebarSelections == [.worktree(wt1.id), .worktree(wt2.id)])

    // Archived overrides everything.
    state.selection = .archivedWorktrees
    #expect(state.sidebarSelections == [.archivedWorktrees])
  }

  @Test func sidebarSelectionSliceFallsBackToSelectedWorktreeID() {
    let wt1 = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: "/tmp/repo")
    let wt2 = makeWorktree(id: "/tmp/repo/wt2", name: "wt2", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1, wt2])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.selection = .worktree(wt1.id)
    state.sidebarSelectedWorktreeIDs = []

    // Falls back to selectedWorktreeID.
    let fallbackRows = state.computeSidebarSelectionSlice().rows
    #expect(fallbackRows.count == 1)
    #expect(fallbackRows.first?.id == wt1.id)

    // Primary path: sidebarSelectedWorktreeIDs non-empty.
    state.sidebarSelectedWorktreeIDs = [wt1.id, wt2.id]
    let primaryRows = state.computeSidebarSelectionSlice().rows
    #expect(primaryRows.count == 2)
  }

  @Test func revealInSidebarExpandsCollapsedRepository() async {
    let worktree = makeWorktree(id: "/tmp/repo/wt", name: "wt")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree])
    var initialState = makeState(repositories: [repository])
    initialState.selection = .worktree(worktree.id)
    initialState.sidebarSelectedWorktreeIDs = [worktree.id]
    initialState.$sidebar.withLock { $0.sections[repository.id, default: .init()].collapsed = true }
    initialState.reconcileSidebarForTesting()
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.revealSelectedWorktreeInSidebar) {
      $0.$sidebar.withLock { $0.sections[repository.id, default: .init()].collapsed = false }
      $0.nextPendingSidebarRevealID = 1
      $0.pendingSidebarReveal = .init(id: 1, worktreeID: worktree.id)
      $0.applyPostReduceCacheRecomputes(.sidebarStructure)
    }
  }

  @Test func revealInSidebarPutsTheRowBackIntoTheList() async {
    let worktrees = ["feature/a", "feature/b"].map { makeWorktree(id: "/tmp/repo/\($0)", name: $0) }
    let repository = makeRepository(id: "/tmp/repo", worktrees: worktrees)
    var initialState = makeState(repositories: [repository])
    initialState.$sidebarNestWorktreesByBranch.withLock { $0 = true }
    initialState.$sidebar.withLock { sidebar in
      for worktree in worktrees { sidebar.insert(worktree: worktree.id, in: repository.id, bucket: .unpinned) }
      sidebar.sections[repository.id]?.collapsed = true
      sidebar.sections[repository.id]?.buckets[.unpinned]?.collapsedBranchPrefixes = ["feature"]
    }
    initialState.selection = .worktree(worktrees[0].id)
    initialState.reconcileSidebarForTesting()
    #expect(initialState.sidebarStructure.hotkeySlots.isEmpty)
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(.revealSelectedWorktreeInSidebar)

    #expect(store.state.sidebarStructure.headingByID[repository.id]?.isExpanded == true)
    #expect(store.state.sidebarStructure.hotkeySlots.map(\.id) == worktrees.map(\.id))
  }

  @Test func revealInSidebarLeavesNotifications() async {
    let worktree = makeWorktree(id: "/tmp/repo/wt", name: "wt")
    var initialState = makeState(repositories: [makeRepository(id: "/tmp/repo", worktrees: [worktree])])
    initialState.selection = .worktree(worktree.id)
    initialState.sidebarPane = .notifications
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(.revealSelectedWorktreeInSidebar)

    #expect(store.state.sidebarPane == .worktrees)
    #expect(store.state.pendingSidebarReveal?.worktreeID == worktree.id)
  }

  @Test func revealInSidebarWithNoSelectionIsNoOp() async {
    let worktree = makeWorktree(id: "/tmp/repo/wt", name: "wt")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree])
    let initialState = makeState(repositories: [repository])
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.revealSelectedWorktreeInSidebar)
  }

  @Test func revealInSidebarKeepsOtherRepositoriesCollapsed() async {
    let worktree1 = makeWorktree(id: "/tmp/repo-a/wt", name: "wt", repoRoot: "/tmp/repo-a")
    let worktree2 = makeWorktree(id: "/tmp/repo-b/wt", name: "wt", repoRoot: "/tmp/repo-b")
    let repoA = makeRepository(id: "/tmp/repo-a", worktrees: [worktree1])
    let repoB = makeRepository(id: "/tmp/repo-b", worktrees: [worktree2])
    var initialState = makeState(repositories: [repoA, repoB])
    initialState.selection = .worktree(worktree1.id)
    initialState.sidebarSelectedWorktreeIDs = [worktree1.id]
    initialState.$sidebar.withLock { sidebar in
      sidebar.sections[repoA.id, default: .init()].collapsed = true
      sidebar.sections[repoB.id, default: .init()].collapsed = true
    }
    initialState.reconcileSidebarForTesting()
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.revealSelectedWorktreeInSidebar) {
      $0.$sidebar.withLock { $0.sections[repoA.id, default: .init()].collapsed = false }
      $0.nextPendingSidebarRevealID = 1
      $0.pendingSidebarReveal = .init(id: 1, worktreeID: worktree1.id)
      $0.applyPostReduceCacheRecomputes(.sidebarStructure)
    }
  }

  @Test func consumePendingSidebarRevealClearsMatchingRequest() async {
    let worktree = makeWorktree(id: "/tmp/repo/wt", name: "wt")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree])
    var initialState = makeState(repositories: [repository])
    initialState.nextPendingSidebarRevealID = 1
    initialState.pendingSidebarReveal = .init(id: 1, worktreeID: worktree.id)
    let pendingSidebarReveal = initialState.pendingSidebarReveal
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.consumePendingSidebarReveal(pendingSidebarReveal!.id)) {
      $0.pendingSidebarReveal = nil
    }
  }

  @Test func folderPinUnpinFlowsThroughBucketMachinery() async {
    // Folders use the same `pinWorktree` / `unpinWorktree` actions as git
    // worktrees. The two invariants this test locks:
    //  1. A pin reaches the `.pinned` bucket even though the folder's
    //     synthetic worktree wasn't pre-seeded into any bucket.
    //  2. A subsequent `.repositoriesLoaded` round-trip does not scrub the
    //     pin. `reconcileSidebarState` previously dropped any bucket entry
    //     whose id matched a main worktree, and folder synthetics satisfy
    //     `isMainWorktree` by geometry, so without the fix the pin
    //     vanished on every reload.
    let folderRoot = "/tmp/folder-pin-\(UUID().uuidString)"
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
    store.exhaustivity = .off

    await store.send(.pinWorktree(folderWorktree.id))
    #expect(store.state.sidebar.sections[folderRepo.id]?.buckets[.pinned]?.items[folderWorktree.id] != nil)
    #expect(store.state.sidebar.sections[folderRepo.id]?.buckets[.unpinned]?.items[folderWorktree.id] == nil)
    #expect(store.state.sidebarItems[id: folderWorktree.id]?.isPinned == true)

    await store.send(
      .repositoriesLoaded(
        [folderRepo],
        failures: [],
        roots: [folderRepo.rootURL],
        animated: false,
      )
    )
    #expect(store.state.sidebar.sections[folderRepo.id]?.buckets[.pinned]?.items[folderWorktree.id] != nil)
    #expect(store.state.sidebarItems[id: folderWorktree.id]?.isPinned == true)

    await store.send(.unpinWorktree(folderWorktree.id))
    #expect(store.state.sidebar.sections[folderRepo.id]?.buckets[.pinned]?.items[folderWorktree.id] == nil)
    #expect(store.state.sidebar.sections[folderRepo.id]?.buckets[.unpinned]?.items[folderWorktree.id] != nil)
    #expect(store.state.sidebarItems[id: folderWorktree.id]?.isPinned == false)

    await store.send(
      .repositoriesLoaded(
        [folderRepo],
        failures: [],
        roots: [folderRepo.rootURL],
        animated: false,
      )
    )
    #expect(store.state.sidebar.sections[folderRepo.id]?.buckets[.unpinned]?.items[folderWorktree.id] != nil)
    #expect(store.state.sidebarItems[id: folderWorktree.id]?.isPinned == false)
  }

  @Test func pinWorktreeCollapsesPreExistingDoubleBucketState() async {
    // `removeAnywhere` + `insert` is supposed to enforce the
    // "exactly one bucket" invariant against pre-states (hand-edit,
    // migrator race) where the same id lives in `.pinned` and
    // `.unpinned` simultaneously. Seed that pre-state explicitly and
    // confirm `pinWorktree` collapses it to a single `.pinned` entry.
    let worktree = makeWorktree(id: "/tmp/dbl-bucket/wt", name: "duck", repoRoot: "/tmp/dbl-bucket")
    let repository = makeRepository(id: "/tmp/dbl-bucket", worktrees: [worktree])
    var initial = makeState(repositories: [repository])
    initial.$sidebar.withLock { sidebar in
      sidebar.sections[repository.id] = .init(
        buckets: [
          .pinned: .init(items: [worktree.id: .init()]),
          .unpinned: .init(items: [worktree.id: .init()]),
        ]
      )
    }
    let store = TestStore(initialState: initial) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(.pinWorktree(worktree.id))
    let section = store.state.sidebar.sections[repository.id]
    #expect(section?.buckets[.pinned]?.items[worktree.id] != nil)
    #expect(section?.buckets[.unpinned]?.items[worktree.id] == nil)
  }

  @Test func unpinWorktreeCollapsesPreExistingDoubleBucketState() async {
    // Symmetric to `pinWorktreeCollapsesPreExistingDoubleBucketState`: an
    // unpin against a row that lives in both `.pinned` and `.unpinned`
    // must end with the row in `.unpinned` only.
    let worktree = makeWorktree(id: "/tmp/dbl-bucket-u/wt", name: "duck", repoRoot: "/tmp/dbl-bucket-u")
    let repository = makeRepository(id: "/tmp/dbl-bucket-u", worktrees: [worktree])
    var initial = makeState(repositories: [repository])
    initial.$sidebar.withLock { sidebar in
      sidebar.sections[repository.id] = .init(
        buckets: [
          .pinned: .init(items: [worktree.id: .init()]),
          .unpinned: .init(items: [worktree.id: .init()]),
        ]
      )
    }
    let store = TestStore(initialState: initial) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(.unpinWorktree(worktree.id))
    let section = store.state.sidebar.sections[repository.id]
    #expect(section?.buckets[.pinned]?.items[worktree.id] == nil)
    #expect(section?.buckets[.unpinned]?.items[worktree.id] != nil)
  }

  @Test func pinWorktreeIsNoOpOnArchivedRow() async {
    // Bucket relocation uses `removeAnywhere` which strips `archivedAt`
    // as a side effect. The archive guard refuses to relocate archived
    // rows so the timestamp survives a stray deeplink / hotkey dispatch.
    let worktree = makeWorktree(id: "/tmp/arch-pin/wt", name: "duck", repoRoot: "/tmp/arch-pin")
    let repository = makeRepository(id: "/tmp/arch-pin", worktrees: [worktree])
    var initial = makeState(repositories: [repository])
    initial.$sidebar.withLock { sidebar in
      sidebar.sections[repository.id] = .init(
        buckets: [.archived: .init(items: [worktree.id: .init(archivedAt: .now)])]
      )
    }
    let store = TestStore(initialState: initial) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(.pinWorktree(worktree.id))
    let archived = store.state.sidebar.sections[repository.id]?.buckets[.archived]
    #expect(archived?.items[worktree.id] != nil)
    #expect(archived?.items[worktree.id]?.archivedAt != nil)
    #expect(store.state.sidebar.sections[repository.id]?.buckets[.pinned]?.items[worktree.id] == nil)

    await store.send(.unpinWorktree(worktree.id))
    let archivedAfterUnpin = store.state.sidebar.sections[repository.id]?.buckets[.archived]
    #expect(archivedAfterUnpin?.items[worktree.id] != nil)
    #expect(archivedAfterUnpin?.items[worktree.id]?.archivedAt != nil)
  }

  @Test func orderedHighlightPinnedIDsFiltersArchived() {
    // The Active candidate set already filters `.deletingScript` rows
    // out; the pinned list does the same so a row in the middle of an
    // archive delete can't double up across both highlight sections.
    let pinnedWorktree = makeWorktree(id: "/tmp/filter/wt-pin", name: "pin", repoRoot: "/tmp/filter")
    let archivedWorktree = makeWorktree(id: "/tmp/filter/wt-arch", name: "arch", repoRoot: "/tmp/filter")
    let repository = makeRepository(id: "/tmp/filter", worktrees: [pinnedWorktree, archivedWorktree])
    var state = makeState(repositories: [repository])
    state.$sidebar.withLock { sidebar in
      sidebar.sections[repository.id] = .init(
        buckets: [
          .pinned: .init(items: [pinnedWorktree.id: .init()]),
          .archived: .init(items: [archivedWorktree.id: .init(archivedAt: .now)]),
        ]
      )
    }
    // Re-seed the pinned bucket with an archived id so the filter has
    // something to drop (a hand-edit / migrator pre-state).
    state.$sidebar.withLock { sidebar in
      sidebar.sections[repository.id]?.buckets[.pinned]?.items[archivedWorktree.id] = .init()
    }
    let ids = state.orderedHighlightPinnedIDs()
    #expect(ids == [pinnedWorktree.id])
  }

  @Test func selectedRowReturnsArchivedWorktreeOnlyWhileDeleteScriptRuns() {
    // Archived rows resolve a detail row only while their delete script runs,
    // so the re-surfaced row's terminal stays reachable.
    let worktree = makeWorktree(id: "/tmp/arch-del/wt", name: "duck", repoRoot: "/tmp/arch-del")
    let repository = makeRepository(id: "/tmp/arch-del", worktrees: [worktree])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.$sidebar.withLock { sidebar in
      var section = sidebar.sections[repository.id] ?? .init()
      section.buckets[.unpinned]?.items.removeValue(forKey: worktree.id)
      var archivedBucket = section.buckets[.archived] ?? .init()
      archivedBucket.items[worktree.id] = .init(archivedAt: .now)
      section.buckets[.archived] = archivedBucket
      sidebar.sections[repository.id] = section
    }

    #expect(state.selectedRow(for: worktree.id) == nil)

    state.sidebarItems[id: worktree.id]?.lifecycle = .deletingScript
    #expect(state.selectedRow(for: worktree.id)?.id == worktree.id)

    state.sidebarItems[id: worktree.id]?.lifecycle = .idle
    #expect(state.selectedRow(for: worktree.id) == nil)
  }

  @Test func deleteScriptArchivedRowStaysSelectableAcrossReload() {
    // The `applyRepositories` reload guard nils the selection when
    // `isSelectionValid` is false; the surfaced delete-script row must stay
    // valid so a routine reload can't evict the user off its live terminal.
    let worktree = makeWorktree(id: "/tmp/arch-sel/wt", name: "duck", repoRoot: "/tmp/arch-sel")
    let repository = makeRepository(id: "/tmp/arch-sel", worktrees: [worktree])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.$sidebar.withLock { sidebar in
      var section = sidebar.sections[repository.id] ?? .init()
      section.buckets[.unpinned]?.items.removeValue(forKey: worktree.id)
      var archivedBucket = section.buckets[.archived] ?? .init()
      archivedBucket.items[worktree.id] = .init(archivedAt: .now)
      section.buckets[.archived] = archivedBucket
      sidebar.sections[repository.id] = section
    }

    #expect(!state.worktreeExists(worktree.id))
    #expect(!state.isSelectionValid(worktree.id))

    state.sidebarItems[id: worktree.id]?.lifecycle = .deletingScript
    #expect(state.worktreeExists(worktree.id))
    #expect(state.isSelectionValid(worktree.id))

    state.sidebarItems[id: worktree.id]?.lifecycle = .idle
    #expect(!state.isSelectionValid(worktree.id))
  }

  @Test(.dependencies) func scriptCompletedWithFailureShowsAMessage() async {
    let repoRoot = "/tmp/repo"
    let worktree = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [worktree])
    let definition = ScriptDefinition(kind: .run, name: "Run", command: "npm start")
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()

    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.date = .constant(Date(timeIntervalSince1970: 0))
    }

    // No seeded `runningScripts`: the message must fire even when the row
    // mirror already reconciled the removal (#573).
    await store.send(
      .scriptCompleted(
        worktreeID: worktree.id,
        kind: .script(definition),
        exitCode: 1,
        tabId: nil
      )
    ) {
      $0.sidebarItems[id: worktree.id]?.failure = RowFailure(
        title: "Run failed", since: Date(timeIntervalSince1970: 0), scriptID: definition.id)
      $0.applyPostReduceCacheRecomputes()
    }
    let message = SidebarMessage.failure(
      "Run failed", id: .init("script \(definition.id.uuidString)", worktree.id), subject: .init("feature"),
      action: .showTab(worktree.id, nil))
    await store.receive(\.showMessage) { $0.messages = [message] }
  }

  @Test(.dependencies) func scriptCompletedWithSuccessShowsNoMessage() async {
    let repoRoot = "/tmp/repo"
    let worktree = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [worktree])
    let definition = ScriptDefinition(kind: .run, name: "Run", command: "npm start")
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: worktree.id]?.runningScripts[id: definition.id] =
      .init(id: definition.id, tint: definition.resolvedTintColor)
    state.applyPostReduceCacheRecomputes()

    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(
      .scriptCompleted(
        worktreeID: worktree.id,
        kind: .script(definition),
        exitCode: 0,
        tabId: nil
      )
    )
    // The row keeps its entry: removal arrives via the terminal projection.
    #expect(store.state.sidebarItems[id: worktree.id]?.runningScripts[id: definition.id] != nil)
    #expect(store.state.messages.isEmpty)
  }

  @Test(.dependencies) func scriptCompletedWithNilExitCodeShowsNoMessage() async {
    let repoRoot = "/tmp/repo"
    let worktree = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [worktree])
    let definition = ScriptDefinition(kind: .run, name: "Run", command: "npm start")
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: worktree.id]?.runningScripts[id: definition.id] =
      .init(id: definition.id, tint: definition.resolvedTintColor)
    state.applyPostReduceCacheRecomputes()

    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(
      .scriptCompleted(
        worktreeID: worktree.id,
        kind: .script(definition),
        exitCode: nil,
        tabId: nil
      )
    )
    #expect(store.state.messages.isEmpty)
  }

  @Test func runningScriptColorsReturnsTintForWorktreeOutsideSelectedRepo() {
    // Regression: running-script tint for a worktree in a repository
    // other than the selected one used to fall back to `.green`
    // because the view-side `scriptsByID` lookup only carried the
    // selected repo's scripts. The tint now travels with the running
    // entry, so this asserts the cross-repo resolution.
    let repoA = "/tmp/repo-a"
    let repoB = "/tmp/repo-b"
    let worktreeA = makeWorktree(id: "\(repoA)/main", name: "main", repoRoot: repoA)
    let worktreeB = makeWorktree(id: "\(repoB)/main", name: "main", repoRoot: repoB)
    let repositoryA = makeRepository(id: repoA, worktrees: [worktreeA])
    let repositoryB = makeRepository(id: repoB, worktrees: [worktreeB])
    var state = makeState(repositories: [repositoryA, repositoryB])
    state.selection = .worktree(worktreeA.id)
    state.reconcileSidebarForTesting()
    let scriptID = UUID()
    state.sidebarItems[id: worktreeB.id]?.runningScripts[id: scriptID] = .init(id: scriptID, tint: .purple)

    #expect(state.runningScriptColors(for: worktreeB.id) == [.purple])
  }

  @Test func runningScriptColorsOrdersMultipleScriptsBySortedID() {
    let repoRoot = "/tmp/repo"
    let worktree = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [worktree])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    let firstID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    let secondID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    state.sidebarItems[id: worktree.id]?.runningScripts[id: secondID] = .init(id: secondID, tint: .orange)
    state.sidebarItems[id: worktree.id]?.runningScripts[id: firstID] = .init(id: firstID, tint: .purple)

    #expect(state.runningScriptColors(for: worktree.id) == [.purple, .orange])
  }

  @Test(.dependencies) func scriptCompletedLeavesRunningScriptsUntouched() async {
    // `runningScripts` reconciles from the terminal projection (single
    // writer); completion must not mutate the row mirror.
    let repoRoot = "/tmp/repo"
    let worktree = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [worktree])
    let completing = ScriptDefinition(kind: .run, name: "Run", command: "npm start")
    let surviving = ScriptDefinition(kind: .test, name: "Test", command: "npm test")
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: worktree.id]?.runningScripts[id: completing.id] =
      .init(id: completing.id, tint: completing.resolvedTintColor)
    state.sidebarItems[id: worktree.id]?.runningScripts[id: surviving.id] =
      .init(id: surviving.id, tint: surviving.resolvedTintColor)
    state.applyPostReduceCacheRecomputes()

    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(
      .scriptCompleted(
        worktreeID: worktree.id,
        kind: .script(completing),
        exitCode: 0,
        tabId: nil
      )
    )
    #expect(store.state.sidebarItems[id: worktree.id]?.runningScripts.count == 2)
    #expect(store.state.messages.isEmpty)
  }

  @Test(.dependencies) func showingAFailedScriptSelectsWorktreeAndTab() async {
    let testID = UUID().uuidString
    let repoRoot = "/tmp/\(testID)-repo"
    let worktree = makeWorktree(id: "\(repoRoot)/feature", name: "feature", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [worktree])
    let tabId = TabID()
    let definition = ScriptDefinition(kind: .run, name: "Run", command: "npm start")
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: worktree.id]?.runningScripts[id: definition.id] =
      .init(id: definition.id, tint: definition.resolvedTintColor)

    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.date = .constant(Date(timeIntervalSince1970: 0))
      $0.terminalClient.tabExists = { _, _ in true }
    }
    store.exhaustivity = .off

    await store.send(
      .scriptCompleted(
        worktreeID: worktree.id,
        kind: .script(definition),
        exitCode: 1,
        tabId: tabId
      )
    )
    await store.receive(\.showMessage)

    let messageID = SidebarMessage.ID("script \(definition.id.uuidString)", worktree.id)
    await store.send(.messageActionTapped(messageID))
    await store.receive(\.dismissMessage)
    await store.receive(\.selectWorktree)
    await store.receive(\.delegate.selectTerminalTab)
    await store.receive(\.delegate.selectedWorktreeChanged)
  }

  @Test func worktreeBranchNameLoadedPreservesCreatedAt() async {
    let createdAt = Date(timeIntervalSince1970: 1_737_303_600)
    let worktree = makeWorktree(id: "/tmp/wt", name: "eagle", createdAt: createdAt)
    let renamedWorktree = makeWorktree(id: "/tmp/wt", name: "falcon", createdAt: createdAt)
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree])
    var initialState = makeState(repositories: [repository])
    initialState.githubIntegrationAvailability = .disabled
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(.worktreeBranchNameLoaded(worktreeID: worktree.id, name: "falcon")) {
      var repository = $0.repositories[id: repository.id]!
      var worktrees = repository.worktrees
      worktrees[id: worktree.id] = renamedWorktree
      repository = Repository(
        id: repository.id,
        rootURL: repository.rootURL,
        name: repository.name,
        worktrees: worktrees
      )
      $0.repositories[id: repository.id] = repository
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.worktreeInfoEvent)
    #expect(store.state.repositories[id: repository.id]?.worktrees[id: worktree.id]?.name == "falcon")
    #expect(store.state.repositories[id: repository.id]?.worktrees[id: worktree.id]?.createdAt == createdAt)
  }

  @Test func orderedSidebarItemsAreGlobal() {
    let repoA = makeRepository(
      id: "/tmp/repo-a",
      worktrees: [
        makeWorktree(id: "/tmp/repo-a/wt1", name: "wt1", repoRoot: "/tmp/repo-a"),
        makeWorktree(id: "/tmp/repo-a/wt2", name: "wt2", repoRoot: "/tmp/repo-a"),
      ]
    )
    let repoB = makeRepository(
      id: "/tmp/repo-b",
      worktrees: [
        makeWorktree(id: "/tmp/repo-b/wt3", name: "wt3", repoRoot: "/tmp/repo-b")
      ]
    )
    var state = makeState(repositories: [repoA, repoB])
    state.reconcileSidebarForTesting()

    expectNoDifference(
      state.orderedSidebarItems().map(\.id),
      [
        "/tmp/repo-a/wt1",
        "/tmp/repo-a/wt2",
        "/tmp/repo-b/wt3",
      ]
    )
  }

  @Test func orderedSidebarItemsRespectRepositoryOrderIDs() {
    let repoA = makeRepository(
      id: "/tmp/repo-a",
      worktrees: [
        makeWorktree(id: "/tmp/repo-a/wt1", name: "wt1", repoRoot: "/tmp/repo-a")
      ]
    )
    let repoB = makeRepository(
      id: "/tmp/repo-b",
      worktrees: [
        makeWorktree(id: "/tmp/repo-b/wt2", name: "wt2", repoRoot: "/tmp/repo-b")
      ]
    )
    var state = makeState(repositories: [repoA, repoB])
    state.$sidebar.withLock { sidebar in
      sidebar.sections[repoB.id] = .init()
      sidebar.sections[repoA.id] = .init()
    }
    state.reconcileSidebarForTesting()

    expectNoDifference(
      state.orderedSidebarItems().map(\.id),
      [
        "/tmp/repo-b/wt2",
        "/tmp/repo-a/wt1",
      ]
    )
  }

  @Test func orderedSidebarItemsCanFilterCollapsedRepositoriesForHotkeys() {
    let repoA = makeRepository(
      id: "/tmp/repo-a",
      worktrees: [
        makeWorktree(id: "/tmp/repo-a/wt1", name: "wt1", repoRoot: "/tmp/repo-a")
      ]
    )
    let repoB = makeRepository(
      id: "/tmp/repo-b",
      worktrees: [
        makeWorktree(id: "/tmp/repo-b/wt2", name: "wt2", repoRoot: "/tmp/repo-b")
      ]
    )
    var state = makeState(repositories: [repoA, repoB])
    state.$sidebar.withLock { sidebar in
      sidebar.sections[repoA.id] = .init()
      sidebar.sections[repoB.id] = .init()
    }
    state.reconcileSidebarForTesting()

    expectNoDifference(
      state.orderedSidebarItems(includingRepositoryIDs: [repoB.id]).map(\.id),
      [
        "/tmp/repo-b/wt2"
      ]
    )
  }

  @Test func orderedSidebarItemIDsMatchHeavyFlavorAndPlacePendingFirst() {
    let repoRoot = "/tmp/repo"
    let main = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let feature = makeWorktree(id: "/tmp/repo/feature", name: "feature", repoRoot: repoRoot)
    let other = makeRepository(id: "/tmp/repo-other", worktrees: [])
    var state = makeState(repositories: [makeRepository(id: repoRoot, worktrees: [main, feature]), other])
    state.pendingWorktrees = [
      PendingWorktree(
        id: "/tmp/repo/wip",
        repositoryID: RepositoryID(repoRoot),
        progress: WorktreeCreationProgress(stage: .choosingWorktreeName)
      )
    ]
    state.reconcileSidebarForTesting()

    // Pending row renders before non-pending unpinned, so the bucket must too. Otherwise
    // Cmd+N hint and target diverge while a worktree is creating.
    expectNoDifference(
      state.orderedSidebarItemIDs(includingRepositoryIDs: [RepositoryID(repoRoot)]),
      [WorktreeID(repoRoot), "/tmp/repo/wip", "/tmp/repo/feature"]
    )

    // ID flavor and heavy flavor must agree for every filter the render path can pass.
    for filter: Set<Repository.ID> in [[RepositoryID(repoRoot)], [other.id], [RepositoryID(repoRoot), other.id], []] {
      expectNoDifference(
        state.orderedSidebarItemIDs(includingRepositoryIDs: filter),
        state.orderedSidebarItems(includingRepositoryIDs: filter).map(\.id)
      )
    }
  }

  private func makeAlphabeticNestingState() -> RepositoriesFeature.State {
    let repoRoot = "/tmp/repo"
    let main = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let alpha = makeWorktree(id: "/tmp/repo/alpha", name: "alpha", repoRoot: repoRoot)
    let featureA = makeWorktree(id: "/tmp/repo/feature-a", name: "feature/a", repoRoot: repoRoot)
    let featureB = makeWorktree(id: "/tmp/repo/feature-b", name: "feature/b", repoRoot: repoRoot)
    let zulu = makeWorktree(id: "/tmp/repo/zulu", name: "zulu", repoRoot: repoRoot)
    var state = makeState(
      repositories: [makeRepository(id: repoRoot, worktrees: [main, zulu, featureB, featureA, alpha])]
    )
    state.$sidebarNestWorktreesByBranch.withLock { $0 = true }
    state.reconcileSidebarForTesting()
    return state
  }

  @Test(.dependencies) func worktreesAreAFlatListUntilTheUserGroupsThem() {
    @Shared(.sidebarNestWorktreesByBranch) var isNested
    #expect(!isNested)
    $isNested.withLock { $0 = true }
    #expect(RepositoriesFeature.State().sidebarNestWorktreesByBranch)
  }

  @Test func orderedSidebarItemIDsAlphabetizesWhenNestingIsOn() {
    let state = makeAlphabeticNestingState()
    // Main first, then unpinned tail in alphabetical order (alpha, feature/a,
    // feature/b, zulu). feature/a + feature/b group under a `feature` header.
    expectNoDifference(
      state.orderedSidebarItemIDs(includingRepositoryIDs: ["/tmp/repo"]),
      [
        "/tmp/repo", "/tmp/repo/alpha", "/tmp/repo/feature-a", "/tmp/repo/feature-b", "/tmp/repo/zulu",
      ]
    )
  }

  @Test func orderedSidebarItemIDsSkipsCollapsedGroupsWhenNestingIsOn() {
    var state = makeAlphabeticNestingState()
    state.$sidebar.withLock { sidebar in
      sidebar.sections["/tmp/repo", default: .init()].buckets[.unpinned, default: .init()]
        .collapsedBranchPrefixes = ["feature"]
    }
    expectNoDifference(
      state.orderedSidebarItemIDs(includingRepositoryIDs: ["/tmp/repo"]),
      ["/tmp/repo", "/tmp/repo/alpha", "/tmp/repo/zulu"]
    )
  }

  @Test func orderedSidebarItemIDsRestoresCustomOrderWhenNestingIsOff() {
    var state = makeAlphabeticNestingState()
    state.$sidebarNestWorktreesByBranch.withLock { $0 = false }
    expectNoDifference(
      state.orderedSidebarItemIDs(includingRepositoryIDs: ["/tmp/repo"]),
      [
        "/tmp/repo", "/tmp/repo/zulu", "/tmp/repo/feature-b", "/tmp/repo/feature-a", "/tmp/repo/alpha",
      ]
    )
  }

  @Test func orderedSidebarItemIDsKeepsPendingBeforeUnpinnedWithNestingOn() {
    // Pending worktrees render between pinned-tail and unpinned-tail in the
    // sidebar, regardless of nesting. The hotkey order must agree.
    let repoRoot = "/tmp/repo"
    let main = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let featureA = makeWorktree(id: "/tmp/repo/feature-a", name: "feature/a", repoRoot: repoRoot)
    let featureB = makeWorktree(id: "/tmp/repo/feature-b", name: "feature/b", repoRoot: repoRoot)
    var state = makeState(repositories: [makeRepository(id: repoRoot, worktrees: [main, featureA, featureB])])
    state.$sidebarNestWorktreesByBranch.withLock { $0 = true }
    state.pendingWorktrees = [
      PendingWorktree(
        id: "/tmp/repo/wip",
        repositoryID: RepositoryID(repoRoot),
        progress: WorktreeCreationProgress(stage: .choosingWorktreeName)
      )
    ]
    state.reconcileSidebarForTesting()

    expectNoDifference(
      state.orderedSidebarItemIDs(includingRepositoryIDs: [RepositoryID(repoRoot)]),
      ["/tmp/repo", "/tmp/repo/wip", "/tmp/repo/feature-a", "/tmp/repo/feature-b"]
    )
  }

  @Test func worktreeIDByOffsetLandsOnNearestVisibleNeighborWhenSelectionIsHidden() {
    // When the current selection sits inside a collapsed group, arrow nav
    // should land on the nearest visible neighbor in the direction of travel
    // rather than jumping to the top or bottom of the list.
    var state = makeAlphabeticNestingState()
    state.$sidebar.withLock { sidebar in
      sidebar.sections["/tmp/repo", default: .init()].buckets[.unpinned, default: .init()]
        .collapsedBranchPrefixes = ["feature"]
    }
    state.reconcileSidebarForTesting()
    // feature/a is now hidden behind the collapsed `feature` group; visible
    // hotkey list is [main, alpha, zulu]. Anchor index of feature/a in the
    // unfiltered list sits between alpha and zulu.
    state.setSingleWorktreeSelection("/tmp/repo/feature-a")
    #expect(state.worktreeID(byOffset: 1) == "/tmp/repo/zulu")
    #expect(state.worktreeID(byOffset: -1) == "/tmp/repo/alpha")
  }

  @Test func worktreeIDByOffsetWalksHoistedRowsBeforePerRepoRows() {
    // When a worktree is hoisted into the Pinned section, arrow nav must walk
    // the hoisted row (visible at the top) before falling into the per-repo
    // rows, matching what the user actually sees in the sidebar.
    let repoRoot = "/tmp/repo"
    let main = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let alpha = makeWorktree(id: "/tmp/repo/alpha", name: "alpha", repoRoot: repoRoot)
    let bravo = makeWorktree(id: "/tmp/repo/bravo", name: "bravo", repoRoot: repoRoot)
    var state = makeState(repositories: [makeRepository(id: repoRoot, worktrees: [main, alpha, bravo])])
    // Pin bravo so it hoists to the Pinned section at the top.
    state.$sidebar.withLock { sidebar in
      var section = sidebar.sections[RepositoryID(repoRoot)] ?? .init()
      var pinnedBucket = section.buckets[.pinned] ?? .init()
      pinnedBucket.items[bravo.id] = .init()
      section.buckets[.pinned] = pinnedBucket
      var unpinnedBucket = section.buckets[.unpinned] ?? .init()
      unpinnedBucket.items.removeValue(forKey: bravo.id)
      section.buckets[.unpinned] = unpinnedBucket
      sidebar.sections[RepositoryID(repoRoot)] = section
    }
    state.reconcileSidebarForTesting()

    // Visible order: [bravo (Pinned hoist), main, alpha].
    state.setSingleWorktreeSelection(bravo.id)
    #expect(state.worktreeID(byOffset: 1) == main.id)
    state.setSingleWorktreeSelection(main.id)
    #expect(state.worktreeID(byOffset: -1) == bravo.id)
    state.setSingleWorktreeSelection(alpha.id)
    // Wrap-around from last → first lands on the hoisted row, not the
    // per-repo position bravo would have had in bucket order.
    #expect(state.worktreeID(byOffset: 1) == bravo.id)
  }

  @Test func orderedRepositoryRootsAppendMissing() {
    let repoA = makeRepository(id: "/tmp/repo-a", worktrees: [])
    let repoB = makeRepository(id: "/tmp/repo-b", worktrees: [])
    var state = makeState(repositories: [repoA, repoB])
    state.$sidebar.withLock { sidebar in
      sidebar.sections[repoB.id] = .init()
    }

    expectNoDifference(
      state.orderedRepositoryRoots().map { $0.path(percentEncoded: false) },
      [
        repoB.id.rawValue,
        repoA.id.rawValue,
      ]
    )
  }

  @Test func orderedUnpinnedWorktreesPutMissingFirst() {
    let repoRoot = "/tmp/repo"
    let worktree1 = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: repoRoot)
    let worktree2 = makeWorktree(id: "/tmp/repo/wt2", name: "wt2", repoRoot: repoRoot)
    let worktree3 = makeWorktree(id: "/tmp/repo/wt3", name: "wt3", repoRoot: repoRoot)
    let repository = makeRepository(
      id: repoRoot,
      worktrees: [worktree1, worktree2, worktree3]
    )
    var state = makeState(repositories: [repository])
    state.$sidebar.withLock { sidebar in
      sidebar.sections[repository.id] = .init(
        buckets: [.unpinned: .init(items: [worktree2.id: .init()])]
      )
    }

    expectNoDifference(
      state.orderedUnpinnedWorktreeIDs(in: repository),
      [
        worktree1.id,
        worktree3.id,
        worktree2.id,
      ]
    )
  }

  @Test func unpinnedWorktreeMoveUpdatesOrder() async {
    let repoRoot = "/tmp/repo"
    let worktree1 = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: repoRoot)
    let worktree2 = makeWorktree(id: "/tmp/repo/wt2", name: "wt2", repoRoot: repoRoot)
    let worktree3 = makeWorktree(id: "/tmp/repo/wt3", name: "wt3", repoRoot: repoRoot)
    let repository = makeRepository(
      id: repoRoot,
      worktrees: [worktree1, worktree2, worktree3]
    )
    var state = makeState(repositories: [repository])
    state.$sidebar.withLock { sidebar in
      sidebar.sections[RepositoryID(repoRoot)] = .init(
        buckets: [
          .unpinned: .init(
            items: [worktree1.id: .init(), worktree2.id: .init(), worktree3.id: .init()]
          )
        ]
      )
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.unpinnedWorktreesMoved(repositoryID: RepositoryID(repoRoot), IndexSet(integer: 0), 3)) {
      $0.$sidebar.withLock { sidebar in
        sidebar.reorder(
          bucket: .unpinned,
          in: RepositoryID(repoRoot),
          to: [worktree2.id, worktree3.id, worktree1.id]
        )
      }
      // Also the caches: a flat list shows the new order at once.
      $0.reconcileSidebarForTesting()
    }
  }

  @Test func pinnedWorktreeMoveUpdatesSubsetOrder() async {
    let repoA = "/tmp/repo-a"
    let repoB = "/tmp/repo-b"
    let worktreeA1 = makeWorktree(id: "/tmp/repo-a/wt1", name: "wt1", repoRoot: repoA)
    let worktreeA2 = makeWorktree(id: "/tmp/repo-a/wt2", name: "wt2", repoRoot: repoA)
    let worktreeB1 = makeWorktree(id: "/tmp/repo-b/wt1", name: "wt1", repoRoot: repoB)
    let repositoryA = makeRepository(id: repoA, worktrees: [worktreeA1, worktreeA2])
    let repositoryB = makeRepository(id: repoB, worktrees: [worktreeB1])
    var state = makeState(repositories: [repositoryA, repositoryB])
    state.$sidebar.withLock { sidebar in
      sidebar.sections[RepositoryID(repoA)] = .init(
        buckets: [
          .pinned: .init(items: [worktreeA1.id: .init(), worktreeA2.id: .init()])
        ]
      )
      sidebar.sections[RepositoryID(repoB)] = .init(
        buckets: [.pinned: .init(items: [worktreeB1.id: .init()])]
      )
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.pinnedWorktreesMoved(repositoryID: RepositoryID(repoA), IndexSet(integer: 1), 0)) {
      $0.$sidebar.withLock { sidebar in
        sidebar.reorder(bucket: .pinned, in: RepositoryID(repoA), to: [worktreeA2.id, worktreeA1.id])
      }
      $0.reconcileSidebarForTesting()
    }
    // "Pinned" is sorted by name, and the numbers follow what is shown.
    #expect(store.state.sidebarStructure.numberedRowIDs == [worktreeA1.id, worktreeB1.id, worktreeA2.id])
  }

  @Test func loadRepositoriesFailureKeepsPreviousState() async {
    let repository = makeRepository(id: "/tmp/repo", worktrees: [])
    var initialState = makeState(repositories: [repository])
    initialState.reconcileSidebarForTesting()
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(
      .repositoriesLoaded(
        [],
        failures: [RepositoriesFeature.LoadFailure(rootID: repository.id, message: "boom")],
        roots: [repository.rootURL],
        animated: false
      )
    ) {
      $0.loadFailuresByID = [repository.id: "boom"]
      $0.repositories = []
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }

    await store.receive(\.delegate.repositoriesChanged)
  }

  @Test func worktreeOrderPreservedWhenRepositoryLoadFails() async {
    let repoRoot = "/tmp/repo"
    let worktree1 = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: repoRoot)
    let worktree2 = makeWorktree(id: "/tmp/repo/wt2", name: "wt2", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [worktree1, worktree2])
    var initialState = makeState(repositories: [repository])
    initialState.$sidebar.withLock { sidebar in
      sidebar.sections[RepositoryID(repoRoot)] = .init(
        buckets: [
          .unpinned: .init(items: [worktree1.id: .init(), worktree2.id: .init()])
        ]
      )
    }
    initialState.reconcileSidebarForTesting()
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(
      .repositoriesLoaded(
        [],
        failures: [RepositoriesFeature.LoadFailure(rootID: repository.id, message: "boom")],
        roots: [repository.rootURL],
        animated: false
      )
    ) {
      $0.loadFailuresByID = [repository.id: "boom"]
      $0.repositories = []
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }

    await store.receive(\.delegate.repositoriesChanged)
    expectNoDifference(
      Array(
        store.state.sidebar.sections[RepositoryID(repoRoot)]?.buckets[.unpinned]?.items.keys ?? []
      ),
      [worktree1.id, worktree2.id]
    )
  }

  @Test func archivedWorktreeIDsPreservedWhenRepositoryLoadFails() async {
    let repoRoot = "/tmp/repo"
    let worktree = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [worktree])
    var initialState = makeState(repositories: [repository])
    initialState.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: worktree.id,
        in: repository.id,
        bucket: .archived,
        item: .init(archivedAt: Date(timeIntervalSince1970: 1_000_000))
      )
    }
    initialState.reconcileSidebarForTesting()
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(
      .repositoriesLoaded(
        [],
        failures: [RepositoriesFeature.LoadFailure(rootID: repository.id, message: "boom")],
        roots: [repository.rootURL],
        animated: false
      )
    ) {
      $0.loadFailuresByID = [repository.id: "boom"]
      $0.repositories = []
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }

    await store.receive(\.delegate.repositoriesChanged)
    #expect(store.state.archivedWorktreeIDs == [worktree.id])
  }

  @Test func repositoriesLoadedSkipsSelectionChangeWhenOnlyDisplayDataChanges() async {
    let repoRoot = "/tmp/repo"
    let worktree = makeWorktree(id: "/tmp/repo/main", name: "main", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [worktree])
    let updatedWorktree = makeWorktree(id: "/tmp/repo/main", name: "main-updated", repoRoot: repoRoot)
    let updatedRepository = makeRepository(id: repoRoot, worktrees: [updatedWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.selection = .worktree(worktree.id)
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(
      .repositoriesLoaded(
        [updatedRepository],
        failures: [],
        roots: [repository.rootURL],
        animated: false
      )
    ) {
      $0.repositories = [updatedRepository]
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.delegate.repositoriesChanged)
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [repository.id: .finder]
    }
    await store.finish()
  }

  @Test func repositoriesLoadedUpdatesSelectedWorktreeDelegateOnSelectionChange() async {
    let repoRoot = "/tmp/repo"
    let selectedWorktree = makeWorktree(id: "/tmp/repo/main", name: "main", repoRoot: repoRoot)
    let remainingWorktree = makeWorktree(id: "/tmp/repo/next", name: "next", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [selectedWorktree, remainingWorktree])
    let updatedRepository = makeRepository(id: repoRoot, worktrees: [remainingWorktree])
    var initialState = makeState(repositories: [repository])
    initialState.selection = .worktree(selectedWorktree.id)
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    }

    await store.send(
      .repositoriesLoaded(
        [updatedRepository],
        failures: [],
        roots: [repository.rootURL],
        animated: false
      )
    ) {
      $0.repositories = [updatedRepository]
      $0.selection = nil
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.delegate.repositoriesChanged)
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [repository.id: .finder]
    }
  }

  @Test func successMessageAutoDismissesAfterTheDelay() async {
    var state = makeState(repositories: [])
    state.reconcileSidebarForTesting()
    let clock = TestClock()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = clock
    }

    await store.send(.showMessage(.success("Pull request merged"))) {
      $0.messages = [.success("Pull request merged")]
    }
    await clock.advance(by: .milliseconds(3900))
    #expect(store.state.messages == [.success("Pull request merged")])

    await clock.advance(by: .milliseconds(100))
    await store.receive(\.dismissMessage) {
      $0.messages = []
    }
    await store.finish()
  }

  @Test func replacingASuccessMessageDoesNotInheritTheCancelledAutoDismiss() async {
    var state = makeState(repositories: [])
    state.reconcileSidebarForTesting()
    let clock = TestClock()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = clock
    }

    await store.send(.showMessage(.success("Pull request merged"))) {
      $0.messages = [.success("Pull request merged")]
    }
    await store.send(.showMessage(.success("Pull request closed"))) {
      $0.messages = [.success("Pull request closed")]
    }
    // `cancelInFlight` re-arms a single fresh timer for the replacement rather than stacking a
    // second dismissal: it survives the first timer's original deadline and dismisses once, later.
    await clock.advance(by: .milliseconds(3900))
    #expect(store.state.messages == [.success("Pull request closed")])

    await clock.advance(by: .milliseconds(100))
    await store.receive(\.dismissMessage) {
      $0.messages = []
    }
    await store.finish()
  }

  @Test func progressMessageLeavesTheSuccessBeforeItAlone() async {
    var state = makeState(repositories: [])
    state.reconcileSidebarForTesting()
    let clock = TestClock()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = clock
    }

    await store.send(.showMessage(.success("Pull request merged"))) {
      $0.messages = [.success("Pull request merged")]
    }
    await store.send(.showMessage(.progress("Closing pull request…"))) {
      $0.messages = [.success("Pull request merged"), .progress("Closing pull request…")]
    }
    // Only the success leaves by itself.
    await clock.advance(by: .seconds(5))
    await store.receive(\.dismissMessage) { $0.messages = [.progress("Closing pull request…")] }
    #expect(store.state.messages == [.progress("Closing pull request…")])
    await store.finish()
  }

  // MARK: - Select Next/Previous Worktree

  @Test func selectNextWorktreeWrapsForward() async {
    let wt1 = makeWorktree(id: "/tmp/wt1", name: "alpha")
    let wt2 = makeWorktree(id: "/tmp/wt2", name: "beta")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1, wt2])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(wt2.id)
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.selectNextWorktree)
    await store.receive(\.selectWorktree) {
      $0.selection = .worktree(wt1.id)
      $0.sidebarSelectedWorktreeIDs = [wt1.id]
      $0.worktreeHistoryBackStack = [wt2.id]
      $0.worktreeMRU = [wt1.id]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.sidebarItems[id: wt1.id].focusTerminalRequested) {
      $0.sidebarItems[id: wt1.id]?.shouldFocusTerminal = true
    }
  }

  @Test func selectPreviousWorktreeWrapsBackward() async {
    let wt1 = makeWorktree(id: "/tmp/wt1", name: "alpha")
    let wt2 = makeWorktree(id: "/tmp/wt2", name: "beta")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1, wt2])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(wt1.id)
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.selectPreviousWorktree)
    await store.receive(\.selectWorktree) {
      $0.selection = .worktree(wt2.id)
      $0.sidebarSelectedWorktreeIDs = [wt2.id]
      $0.worktreeHistoryBackStack = [wt1.id]
      $0.worktreeMRU = [wt2.id]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.sidebarItems[id: wt2.id].focusTerminalRequested) {
      $0.sidebarItems[id: wt2.id]?.shouldFocusTerminal = true
    }
  }

  @Test func selectNextWorktreeWithNoSelectionSelectsFirst() async {
    let wt1 = makeWorktree(id: "/tmp/wt1", name: "alpha")
    let wt2 = makeWorktree(id: "/tmp/wt2", name: "beta")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1, wt2])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.selectNextWorktree)
    await store.receive(\.selectWorktree) {
      $0.selection = .worktree(wt1.id)
      $0.sidebarSelectedWorktreeIDs = [wt1.id]
      $0.worktreeMRU = [wt1.id]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.sidebarItems[id: wt1.id].focusTerminalRequested) {
      $0.sidebarItems[id: wt1.id]?.shouldFocusTerminal = true
    }
  }

  @Test func selectNextWorktreeCollapsesSidebarSelectionToSingleWorktree() async {
    let wt1 = makeWorktree(id: "/tmp/wt1", name: "alpha")
    let wt2 = makeWorktree(id: "/tmp/wt2", name: "beta")
    let wt3 = makeWorktree(id: "/tmp/wt3", name: "gamma")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1, wt2, wt3])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(wt1.id)
    state.sidebarSelectedWorktreeIDs = [wt1.id, wt3.id]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.selectNextWorktree)
    await store.receive(\.selectWorktree) {
      $0.selection = .worktree(wt2.id)
      $0.sidebarSelectedWorktreeIDs = [wt2.id]
      $0.worktreeHistoryBackStack = [wt1.id]
      $0.worktreeMRU = [wt2.id]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.sidebarItems[id: wt2.id].focusTerminalRequested) {
      $0.sidebarItems[id: wt2.id]?.shouldFocusTerminal = true
    }
  }

  @Test func selectPreviousWorktreeWithNoSelectionSelectsLast() async {
    let wt1 = makeWorktree(id: "/tmp/wt1", name: "alpha")
    let wt2 = makeWorktree(id: "/tmp/wt2", name: "beta")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1, wt2])
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.selectPreviousWorktree)
    await store.receive(\.selectWorktree) {
      $0.selection = .worktree(wt2.id)
      $0.sidebarSelectedWorktreeIDs = [wt2.id]
      $0.worktreeMRU = [wt2.id]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.sidebarItems[id: wt2.id].focusTerminalRequested) {
      $0.sidebarItems[id: wt2.id]?.shouldFocusTerminal = true
    }
  }

  @Test func selectNextWorktreeFollowsSidebarOrderNotRawWorktreeList() async {
    let repoRoot = "/tmp/repo"
    let main = makeWorktree(id: repoRoot, name: "main", repoRoot: repoRoot)
    let feature = makeWorktree(id: "/tmp/repo/feature", name: "feature", repoRoot: repoRoot)
    let bugfix = makeWorktree(id: "/tmp/repo/bugfix", name: "bugfix", repoRoot: repoRoot)
    let repository = makeRepository(id: repoRoot, worktrees: [main, feature, bugfix])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(main.id)
    // Pin bugfix so it hoists into the Pinned highlight section; visible order
    // becomes [bugfix (hoist), main, feature]. Arrow nav from main lands on
    // feature, not on bugfix's per-repo bucket position.
    state.$sidebar.withLock { sidebar in
      sidebar.sections[RepositoryID(repoRoot)] = .init(buckets: [.pinned: .init(items: [bugfix.id: .init()])])
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.selectNextWorktree)
    await store.receive(\.selectWorktree) {
      $0.selection = .worktree(feature.id)
      $0.sidebarSelectedWorktreeIDs = [feature.id]
      $0.worktreeHistoryBackStack = [main.id]
      $0.worktreeMRU = [feature.id]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.sidebarItems[id: feature.id].focusTerminalRequested) {
      $0.sidebarItems[id: feature.id]?.shouldFocusTerminal = true
    }
  }

  @Test func selectNextWorktreeWithEmptyRowsIsNoOp() async {
    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    }

    await store.send(.selectNextWorktree)
  }

  @Test func selectNextWorktreeSingleWorktreeReturnsSame() async {
    let worktree = makeWorktree(id: "/tmp/wt", name: "solo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(worktree.id)
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.selectNextWorktree)
    await store.receive(\.selectWorktree) {
      $0.selection = .worktree(worktree.id)
      $0.sidebarSelectedWorktreeIDs = [worktree.id]
      $0.worktreeMRU = [worktree.id]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.sidebarItems[id: worktree.id].focusTerminalRequested) {
      $0.sidebarItems[id: worktree.id]?.shouldFocusTerminal = true
    }
  }

  @Test func selectNextWorktreeSkipsCollapsedRepository() async {
    let wt1 = makeWorktree(id: "/tmp/repo1/wt1", name: "alpha", repoRoot: "/tmp/repo1")
    let wt2 = makeWorktree(id: "/tmp/repo2/wt2", name: "beta", repoRoot: "/tmp/repo2")
    let wt3 = makeWorktree(id: "/tmp/repo3/wt3", name: "gamma", repoRoot: "/tmp/repo3")
    let repo1 = makeRepository(id: "/tmp/repo1", worktrees: [wt1])
    let repo2 = makeRepository(id: "/tmp/repo2", worktrees: [wt2])
    let repo3 = makeRepository(id: "/tmp/repo3", worktrees: [wt3])
    var state = makeState(repositories: [repo1, repo2, repo3])
    state.selection = .worktree(wt1.id)
    state.$sidebar.withLock { sidebar in
      sidebar.sections[repo2.id, default: .init()].collapsed = true
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.selectNextWorktree)
    await store.receive(\.selectWorktree) {
      $0.selection = .worktree(wt3.id)
      $0.sidebarSelectedWorktreeIDs = [wt3.id]
      $0.worktreeHistoryBackStack = [wt1.id]
      $0.worktreeMRU = [wt3.id]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.sidebarItems[id: wt3.id].focusTerminalRequested) {
      $0.sidebarItems[id: wt3.id]?.shouldFocusTerminal = true
    }
  }

  @Test func selectPreviousWorktreeSkipsCollapsedRepository() async {
    let wt1 = makeWorktree(id: "/tmp/repo1/wt1", name: "alpha", repoRoot: "/tmp/repo1")
    let wt2 = makeWorktree(id: "/tmp/repo2/wt2", name: "beta", repoRoot: "/tmp/repo2")
    let wt3 = makeWorktree(id: "/tmp/repo3/wt3", name: "gamma", repoRoot: "/tmp/repo3")
    let repo1 = makeRepository(id: "/tmp/repo1", worktrees: [wt1])
    let repo2 = makeRepository(id: "/tmp/repo2", worktrees: [wt2])
    let repo3 = makeRepository(id: "/tmp/repo3", worktrees: [wt3])
    var state = makeState(repositories: [repo1, repo2, repo3])
    state.selection = .worktree(wt3.id)
    state.$sidebar.withLock { sidebar in
      sidebar.sections[repo2.id, default: .init()].collapsed = true
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.selectPreviousWorktree)
    await store.receive(\.selectWorktree) {
      $0.selection = .worktree(wt1.id)
      $0.sidebarSelectedWorktreeIDs = [wt1.id]
      $0.worktreeHistoryBackStack = [wt3.id]
      $0.worktreeMRU = [wt1.id]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.sidebarItems[id: wt1.id].focusTerminalRequested) {
      $0.sidebarItems[id: wt1.id]?.shouldFocusTerminal = true
    }
  }

  @Test func selectNextWorktreeAllCollapsedIsNoOp() async {
    let wt1 = makeWorktree(id: "/tmp/repo1/wt1", name: "alpha", repoRoot: "/tmp/repo1")
    let other = makeWorktree(id: "/tmp/repo1/other", name: "beta", repoRoot: "/tmp/repo1")
    // Two worktrees: a repository with one has no heading to collapse.
    let repo1 = makeRepository(id: "/tmp/repo1", worktrees: [wt1, other])
    var state = makeState(repositories: [repo1])
    state.selection = .worktree(wt1.id)
    state.$sidebar.withLock { sidebar in
      sidebar.sections[repo1.id, default: .init()].collapsed = true
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.selectNextWorktree)
  }

  @Test func selectPreviousWorktreeAllCollapsedIsNoOp() async {
    let wt1 = makeWorktree(id: "/tmp/repo1/wt1", name: "alpha", repoRoot: "/tmp/repo1")
    let other = makeWorktree(id: "/tmp/repo1/other", name: "beta", repoRoot: "/tmp/repo1")
    // Two worktrees: a repository with one has no heading to collapse.
    let repo1 = makeRepository(id: "/tmp/repo1", worktrees: [wt1, other])
    var state = makeState(repositories: [repo1])
    state.selection = .worktree(wt1.id)
    state.$sidebar.withLock { sidebar in
      sidebar.sections[repo1.id, default: .init()].collapsed = true
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.selectPreviousWorktree)
  }

  @Test func selectNextWorktreeWrapsAroundSkippingCollapsedRepo() async {
    let wt1 = makeWorktree(id: "/tmp/repo1/wt1", name: "alpha", repoRoot: "/tmp/repo1")
    let wt2 = makeWorktree(id: "/tmp/repo2/wt2", name: "beta", repoRoot: "/tmp/repo2")
    let wt3 = makeWorktree(id: "/tmp/repo3/wt3", name: "gamma", repoRoot: "/tmp/repo3")
    let repo1 = makeRepository(id: "/tmp/repo1", worktrees: [wt1])
    let other = makeWorktree(id: "/tmp/repo2/other", name: "delta", repoRoot: "/tmp/repo2")
    // Two worktrees: a repository with one has no heading to collapse.
    let repo2 = makeRepository(id: "/tmp/repo2", worktrees: [wt2, other])
    let repo3 = makeRepository(id: "/tmp/repo3", worktrees: [wt3])
    var state = makeState(repositories: [repo1, repo2, repo3])
    state.selection = .worktree(wt3.id)
    state.$sidebar.withLock { sidebar in
      sidebar.sections[repo2.id, default: .init()].collapsed = true
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.selectNextWorktree)
    await store.receive(\.selectWorktree) {
      $0.selection = .worktree(wt1.id)
      $0.sidebarSelectedWorktreeIDs = [wt1.id]
      $0.worktreeHistoryBackStack = [wt3.id]
      $0.worktreeMRU = [wt1.id]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.sidebarItems[id: wt1.id].focusTerminalRequested) {
      $0.sidebarItems[id: wt1.id]?.shouldFocusTerminal = true
    }
  }

  // MARK: - Worktree History Back/Forward.

  @Test func selectingDifferentWorktreePushesPreviousOntoBackStack() async {
    let wt1 = makeWorktree(id: "/tmp/wt1", name: "alpha")
    let wt2 = makeWorktree(id: "/tmp/wt2", name: "beta")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1, wt2])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(wt1.id)
    state.worktreeHistoryForwardStack = [wt2.id]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.selectWorktree(wt2.id)) {
      $0.selection = .worktree(wt2.id)
      $0.sidebarSelectedWorktreeIDs = [wt2.id]
      $0.worktreeHistoryBackStack = [wt1.id]
      $0.worktreeHistoryForwardStack = []
      $0.worktreeMRU = [wt2.id]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
  }

  @Test func reselectingSameWorktreeLeavesHistoryUntouched() async {
    let wt1 = makeWorktree(id: "/tmp/wt1", name: "alpha")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(wt1.id)
    state.sidebarSelectedWorktreeIDs = [wt1.id]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.selectWorktree(wt1.id)) {
      $0.worktreeMRU = [wt1.id]
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
  }

  @Test func worktreeHistoryBackPopsPreviousAndPushesCurrentToForward() async {
    let wt1 = makeWorktree(id: "/tmp/wt1", name: "alpha")
    let wt2 = makeWorktree(id: "/tmp/wt2", name: "beta")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1, wt2])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(wt2.id)
    state.worktreeHistoryBackStack = [wt1.id]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.worktreeHistoryBack) {
      $0.selection = .worktree(wt1.id)
      $0.sidebarSelectedWorktreeIDs = [wt1.id]
      $0.worktreeHistoryBackStack = []
      $0.worktreeHistoryForwardStack = [wt2.id]
      $0.worktreeMRU = [wt1.id]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.sidebarItems[id: wt1.id].focusTerminalRequested) {
      $0.sidebarItems[id: wt1.id]?.shouldFocusTerminal = true
    }
  }

  @Test func worktreeHistoryForwardPopsNextAndPushesCurrentToBack() async {
    let wt1 = makeWorktree(id: "/tmp/wt1", name: "alpha")
    let wt2 = makeWorktree(id: "/tmp/wt2", name: "beta")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1, wt2])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(wt1.id)
    state.worktreeHistoryForwardStack = [wt2.id]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.worktreeHistoryForward) {
      $0.selection = .worktree(wt2.id)
      $0.sidebarSelectedWorktreeIDs = [wt2.id]
      $0.worktreeHistoryBackStack = [wt1.id]
      $0.worktreeHistoryForwardStack = []
      $0.worktreeMRU = [wt2.id]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.sidebarItems[id: wt2.id].focusTerminalRequested) {
      $0.sidebarItems[id: wt2.id]?.shouldFocusTerminal = true
    }
  }

  @Test func worktreeHistoryBackWithEmptyStackIsNoOp() async {
    let wt1 = makeWorktree(id: "/tmp/wt1", name: "alpha")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(wt1.id)
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.worktreeHistoryBack)
  }

  @Test func worktreeHistoryForwardWithEmptyStackIsNoOp() async {
    let wt1 = makeWorktree(id: "/tmp/wt1", name: "alpha")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(wt1.id)
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.worktreeHistoryForward)
  }

  @Test func worktreeHistoryBackSkipsStaleEntriesUntilValidIDFound() async {
    let wt1 = makeWorktree(id: "/tmp/wt1", name: "alpha")
    let wt3 = makeWorktree(id: "/tmp/wt3", name: "gamma")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1, wt3])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(wt3.id)
    // wt2 was deleted between visits — its id is still in the
    // back stack but no longer resolves; the navigator should skip
    // it and land on wt1.
    state.worktreeHistoryBackStack = [wt1.id, "/tmp/wt2-deleted"]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.worktreeHistoryBack) {
      $0.selection = .worktree(wt1.id)
      $0.sidebarSelectedWorktreeIDs = [wt1.id]
      $0.worktreeHistoryBackStack = []
      $0.worktreeHistoryForwardStack = [wt3.id]
      $0.worktreeMRU = [wt1.id]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.sidebarItems[id: wt1.id].focusTerminalRequested) {
      $0.sidebarItems[id: wt1.id]?.shouldFocusTerminal = true
    }
  }

  @Test func worktreeHistoryBackWithOnlyStaleEntriesIsNoOp() async {
    let wt1 = makeWorktree(id: "/tmp/wt1", name: "alpha")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(wt1.id)
    state.worktreeHistoryBackStack = ["/tmp/gone-a", "/tmp/gone-b"]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.worktreeHistoryBack) {
      $0.worktreeHistoryBackStack = []
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
  }

  @Test func emptySidebarSelectionDoesNotRecordIntoHistory() async {
    // Empty / archive-view / unknown-id selections are not
    // navigations the user can step forward out of, so they must
    // NOT push the previous worktree onto the back stack. The
    // tightened guard in `recordWorktreeHistoryTransition` enforces
    // this; this test pins the contract from the public action.
    let worktree = makeWorktree(id: "/tmp/repo/wt1", name: "wt1", repoRoot: "/tmp/repo")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(worktree.id)
    state.sidebarSelectedWorktreeIDs = [worktree.id]
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    await store.send(.selectionChanged([])) {
      $0.selection = nil
      $0.sidebarSelectedWorktreeIDs = []
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
    #expect(store.state.worktreeHistoryBackStack.isEmpty)
    #expect(store.state.worktreeHistoryForwardStack.isEmpty)
  }

  @Test func canNavigateBackwardFiltersStaleAndSelfReferentialEntries() {
    // Menu enablement reads `canNavigateWorktreeHistoryBackward` —
    // it must report false for stacks that contain only stale ids
    // (worktrees deleted between visits) or a self-referential
    // entry equal to the current selection. Otherwise the menu
    // shows enabled but ⌘⌃← is a no-op.
    let wt1 = makeWorktree(id: "/tmp/wt1", name: "alpha")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [wt1])
    var state = makeState(repositories: [repository])
    state.selection = .worktree(wt1.id)

    state.worktreeHistoryBackStack = []
    #expect(!state.canNavigateWorktreeHistoryBackward)

    state.worktreeHistoryBackStack = ["/tmp/gone-a", "/tmp/gone-b"]
    #expect(!state.canNavigateWorktreeHistoryBackward)

    state.worktreeHistoryBackStack = [wt1.id]
    #expect(!state.canNavigateWorktreeHistoryBackward)

    let wt2 = makeWorktree(id: "/tmp/wt2", name: "beta")
    state.repositories = [makeRepository(id: "/tmp/repo", worktrees: [wt1, wt2])]
    state.worktreeHistoryBackStack = [wt2.id, "/tmp/gone"]
    #expect(state.canNavigateWorktreeHistoryBackward)
  }

  @Test func backStackIsCappedAtFiftyEntries() async {
    let worktrees = (0..<60).map { index in
      makeWorktree(id: "/tmp/wt\(index)", name: "wt\(index)")
    }
    let repository = makeRepository(id: "/tmp/repo", worktrees: worktrees)
    var state = makeState(repositories: [repository])
    state.selection = .worktree(worktrees[0].id)
    state.worktreeHistoryBackStack = (1..<51).map { worktrees[$0].id }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    }

    let target = worktrees[55].id
    await store.send(.selectWorktree(target)) {
      $0.selection = .worktree(target)
      $0.sidebarSelectedWorktreeIDs = [target]
      // Oldest entry is dropped when we exceed the 50-item cap.
      $0.worktreeHistoryBackStack = (2..<51).map { worktrees[$0].id } + [worktrees[0].id]
      $0.worktreeMRU = [target]
      $0.applyPostReduceCacheRecomputes([.selectedWorktreeSlice, .sidebarSelectionSlice])
    }
    await store.receive(\.delegate.selectedWorktreeChanged)
  }

  @Test func dropStaleFailedRepositorySelectionClearsWhenFailureGone() {
    var state = RepositoriesFeature.State()
    state.selection = .failedRepository("/tmp/foo")
    state.loadFailuresByID = [:]
    state.dropStaleFailedRepositorySelection()
    #expect(state.selection == nil)
  }

  @Test func dropStaleFailedRepositorySelectionPreservesWhenFailureStillPresent() {
    var state = RepositoriesFeature.State()
    state.selection = .failedRepository("/tmp/foo")
    state.loadFailuresByID = ["/tmp/foo": "boom"]
    state.dropStaleFailedRepositorySelection()
    #expect(state.selection == .failedRepository("/tmp/foo"))
  }

  @Test func dropStaleFailedRepositorySelectionPreservesNonFailedSelection() {
    var state = RepositoriesFeature.State()
    state.selection = .archivedWorktrees
    state.dropStaleFailedRepositorySelection()
    #expect(state.selection == .archivedWorktrees)
  }

  @Test func sidebarDisplayNameReturnsNilForMainWorktree() {
    let row = makeSidebarItem(id: "/tmp/repo/main", name: "main", isMainWorktree: true)
    #expect(row.sidebarDisplayName == nil)
  }

  @Test func sidebarDisplayNameUsesIdLastPathComponent() {
    let row = makeSidebarItem(id: "/tmp/repo/feature-branch", name: "feature/branch")
    #expect(row.sidebarDisplayName == "feature-branch")
  }

  @Test func sidebarDisplayNameFallsBackToSubtitleLastComponentWhenIdHasNoSlash() {
    let row = makeSidebarItem(id: "row-no-slash", name: "feature/branch", detail: "/tmp/repo/wt-folder")
    #expect(row.sidebarDisplayName == "wt-folder")
  }

  @Test func sidebarDisplayNameUsesLeafOfRemoteHostKeyedId() {
    let row = makeSidebarItem(id: "me@box:2222/srv/repo/wt", name: "feature/branch")
    #expect(row.sidebarDisplayName == "wt")
  }

  @Test func sidebarDisplayNameIgnoresTrailingSlashInId() {
    let row = makeSidebarItem(id: "/tmp/repo/wt/", name: "feature/branch")
    #expect(row.sidebarDisplayName == "wt")
  }

  @Test func sidebarDisplayNameFallsBackToBranchNameWhenIdAndSubtitleEmpty() {
    let row = makeSidebarItem(id: "row-no-slash", name: "feature/branch", detail: "")
    #expect(row.sidebarDisplayName == "feature/branch")
  }

  @Test func accentMapsMainPinnedAndDefault() {
    let main = makeSidebarItem(id: "/tmp/repo/main", name: "main", isMainWorktree: true)
    let pinned = makeSidebarItem(id: "/tmp/repo/p", name: "p", isPinned: true)
    let regular = makeSidebarItem(id: "/tmp/repo/r", name: "r")
    #expect(main.accent == .main)
    #expect(pinned.accent == .pinned)
    #expect(regular.accent == .default)
  }

  @Test func loadPersistedRepositoriesStartsFetchesConcurrentlyAndPreservesRootOrder() async {
    let testID = UUID().uuidString
    let repoRootA = "/tmp/\(testID)-repo-a"
    let repoRootB = "/tmp/\(testID)-repo-b"
    let worktreeA = makeWorktree(id: "\(repoRootA)/main", name: "main", repoRoot: repoRootA)
    let worktreeB = makeWorktree(id: "\(repoRootB)/main", name: "main", repoRoot: repoRootB)
    let repoA = makeRepository(
      id: repoRootA,
      name: URL(fileURLWithPath: repoRootA).lastPathComponent,
      worktrees: [worktreeA]
    )
    let repoB = makeRepository(
      id: repoRootB,
      name: URL(fileURLWithPath: repoRootB).lastPathComponent,
      worktrees: [worktreeB]
    )
    let gate = AsyncGate()
    let startedRoots = LockIsolated<Set<String>>([])

    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [repoRootA, repoRootB] }
      $0.gitClient.worktrees = { root in
        let path = root.path(percentEncoded: false)
        _ = startedRoots.withValue { $0.insert(path) }
        if path == repoRootA {
          await gate.wait()
          return [worktreeA]
        }
        if path == repoRootB {
          return [worktreeB]
        }
        Issue.record("Unexpected root: \(path)")
        return []
      }
    }

    await store.send(.loadPersistedRepositories)

    var secondFetchStarted = false
    for _ in 0..<100 {
      if startedRoots.value.contains(repoRootB) {
        secondFetchStarted = true
        break
      }
      await Task.yield()
    }
    #expect(secondFetchStarted)

    await gate.resume()

    await store.receive(\.gitEnvironmentChanged)
    await store.receive(\.repositoriesLoaded) {
      $0.repositories = [repoA, repoB]
      $0.repositoryRoots = [repoRootA, repoRootB].map { URL(fileURLWithPath: $0) }
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.delegate.repositoriesChanged)
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [repoA.id: .finder, repoB.id: .finder]
    }
    await store.finish()
  }

  @Test func loadPersistedRepositoriesRestoresLastFocusedSelectionAfterFullLoad() async {
    let testID = UUID().uuidString
    let repoRootA = "/tmp/\(testID)-repo-a"
    let repoRootB = "/tmp/\(testID)-repo-b"
    let worktreeA = makeWorktree(id: "\(repoRootA)/main", name: "main", repoRoot: repoRootA)
    let worktreeB = makeWorktree(id: "\(repoRootB)/main", name: "main", repoRoot: repoRootB)
    let repoA = makeRepository(
      id: repoRootA,
      name: URL(fileURLWithPath: repoRootA).lastPathComponent,
      worktrees: [worktreeA]
    )
    let repoB = makeRepository(
      id: repoRootB,
      name: URL(fileURLWithPath: repoRootB).lastPathComponent,
      worktrees: [worktreeB]
    )

    var state = RepositoriesFeature.State()
    state.$sidebar.withLock { $0.focusedWorktreeID = worktreeB.id }
    state.shouldRestoreLastFocusedWorktree = true

    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [repoRootA, repoRootB] }
      $0.gitClient.worktrees = { root in
        switch root.path(percentEncoded: false) {
        case repoRootA:
          return [worktreeA]
        case repoRootB:
          return [worktreeB]
        default:
          Issue.record("Unexpected root: \(root.path(percentEncoded: false))")
          return []
        }
      }
    }

    await store.send(.loadPersistedRepositories)
    await store.receive(\.gitEnvironmentChanged)
    await store.receive(\.repositoriesLoaded) {
      $0.repositories = [repoA, repoB]
      $0.repositoryRoots = [repoRootA, repoRootB].map { URL(fileURLWithPath: $0) }
      $0.selection = .worktree(worktreeB.id)
      $0.shouldRestoreLastFocusedWorktree = false
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
      // The restored selection arms its terminal focus synchronously so the
      // detail view mounts with it set and focus lands in the focused pane on
      // launch instead of staying on the sidebar.
      $0.sidebarItems[id: worktreeB.id]?.shouldFocusTerminal = true
    }
    await store.receive(\.delegate.repositoriesChanged)
    await store.receive(\.delegate.selectedWorktreeChanged)
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [repoA.id: .finder, repoB.id: .finder]
    }
    await store.finish()
  }

  // MARK: - Folder (non-git) repositories.

  @Test func isGitRepositoryDetectsDotGitDirectory() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appending(path: "supa-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let dotGit = tempDir.appending(path: ".git", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dotGit, withIntermediateDirectories: true)

    #expect(Repository.isGitRepository(at: tempDir))
  }

  @Test func isGitRepositoryRecognizesDotGitWorktreePointerFile() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appending(path: "supa-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    // Linked worktrees have a `.git` file (not directory) pointing
    // at the parent's gitdir — the classifier must honor both.
    let pointer = tempDir.appending(path: ".git", directoryHint: .notDirectory)
    try "gitdir: /somewhere/.git/worktrees/foo\n".write(to: pointer, atomically: true, encoding: .utf8)

    #expect(Repository.isGitRepository(at: tempDir))
  }

  @Test func isGitRepositoryReturnsFalseForPlainDirectory() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appending(path: "supa-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    #expect(!Repository.isGitRepository(at: tempDir))
  }

  @Test func isGitRepositoryRecognizesBareAndDotGitRootNames() {
    #expect(Repository.isGitRepository(at: URL(fileURLWithPath: "/tmp/repo/.bare")))
    #expect(Repository.isGitRepository(at: URL(fileURLWithPath: "/tmp/repo/.git")))
  }

  @Test func isGitRepositoryRecognizesBareCloneConvention() throws {
    // `git clone --bare` produces `<name>.git/` with HEAD + objects/ +
    // refs/ at the root (no `.git` metadata file, no `.bare` rename).
    let bareRoot = URL(fileURLWithPath: "/tmp/\(UUID().uuidString)-myrepo.git")
    let fileManager = FileManager.default
    try fileManager.createDirectory(at: bareRoot, withIntermediateDirectories: true)
    try fileManager.createDirectory(at: bareRoot.appending(path: "objects"), withIntermediateDirectories: true)
    try fileManager.createDirectory(at: bareRoot.appending(path: "refs"), withIntermediateDirectories: true)
    try Data("ref: refs/heads/main\n".utf8).write(to: bareRoot.appending(path: "HEAD"))
    defer { try? fileManager.removeItem(at: bareRoot) }

    #expect(Repository.isGitRepository(at: bareRoot))

    // A plain directory whose name happens to end in `.git` is not a bare repo.
    let fakeRoot = URL(fileURLWithPath: "/tmp/\(UUID().uuidString)-notbare.git")
    try fileManager.createDirectory(at: fakeRoot, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: fakeRoot) }

    #expect(Repository.isGitRepository(at: fakeRoot) == false)
  }

  @Test func isGitRepositoryRecognizesBareRepositoryRegardlessOfName() throws {
    // A bare repo does not have to be named `*.git` — classification
    // should match git's own `is_git_directory()` heuristic (HEAD +
    // objects + refs) regardless of the directory name. Covers bare
    // clones the user renamed away from the `*.git` convention,
    // which previously misclassified as folders.
    let bareRoot = URL(fileURLWithPath: "/tmp/\(UUID().uuidString)-renamed-bare")
    let fileManager = FileManager.default
    try fileManager.createDirectory(at: bareRoot, withIntermediateDirectories: true)
    try fileManager.createDirectory(at: bareRoot.appending(path: "objects"), withIntermediateDirectories: true)
    try fileManager.createDirectory(at: bareRoot.appending(path: "refs"), withIntermediateDirectories: true)
    try Data("ref: refs/heads/main\n".utf8).write(to: bareRoot.appending(path: "HEAD"))
    defer { try? fileManager.removeItem(at: bareRoot) }

    #expect(Repository.isGitRepository(at: bareRoot))
  }

  @Test func isGitRepositoryRejectsDirectoryMissingGitStructure() throws {
    // A directory with only some of the HEAD/objects/refs trio is
    // not a git dir — git itself would reject it, and so must we.
    // Prevents false positives from directories that coincidentally
    // contain one or two of those names.
    let partialRoot = URL(fileURLWithPath: "/tmp/\(UUID().uuidString)-partial")
    let fileManager = FileManager.default
    try fileManager.createDirectory(at: partialRoot, withIntermediateDirectories: true)
    try fileManager.createDirectory(
      at: partialRoot.appending(path: "objects"),
      withIntermediateDirectories: true
    )
    try Data("ref: refs/heads/main\n".utf8).write(to: partialRoot.appending(path: "HEAD"))
    defer { try? fileManager.removeItem(at: partialRoot) }

    #expect(Repository.isGitRepository(at: partialRoot) == false)
  }

  @Test func isGitRepositoryRejectsHeadDirectoryLookalike() throws {
    // In a real git dir `HEAD` is a regular file holding a symbolic
    // ref. A directory that happens to contain `HEAD/`, `objects/`,
    // and `refs/` as directories is not a git dir — git itself
    // rejects it. Guards against false positives on unrelated
    // directories that coincidentally share those three names.
    let lookalikeRoot = URL(fileURLWithPath: "/tmp/\(UUID().uuidString)-head-dir")
    let fileManager = FileManager.default
    try fileManager.createDirectory(at: lookalikeRoot, withIntermediateDirectories: true)
    try fileManager.createDirectory(
      at: lookalikeRoot.appending(path: "HEAD"),
      withIntermediateDirectories: true
    )
    try fileManager.createDirectory(
      at: lookalikeRoot.appending(path: "objects"),
      withIntermediateDirectories: true
    )
    try fileManager.createDirectory(
      at: lookalikeRoot.appending(path: "refs"),
      withIntermediateDirectories: true
    )
    defer { try? fileManager.removeItem(at: lookalikeRoot) }

    #expect(Repository.isGitRepository(at: lookalikeRoot) == false)
  }

  @Test func isGitRepositoryReturnsFalseForNonexistentPath() {
    // The caller (`applyRepositories` in `RepositoriesFeature`)
    // gates on `rootDirectoryExists` before classifying, but the
    // classifier itself is a pure helper and must still return a
    // clean `false` for a missing path — no crash, no fallback
    // to `true` — in case the existence gate is bypassed or a
    // race deletes the directory between the two calls.
    let missing = URL(fileURLWithPath: "/tmp/\(UUID().uuidString)-never-existed")
    #expect(Repository.isGitRepository(at: missing) == false)
  }

  @Test func loadPersistedRepositoriesClassifiesNonGitPathAsFolder() async {
    let repoRoot = "/tmp/\(UUID().uuidString)-folder"
    let rootURL = URL(fileURLWithPath: repoRoot)

    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [repoRoot] }
      $0.gitClient.isGitRepository = { _ in false }
      $0.gitClient.worktrees = { _ in
        Issue.record("worktrees() must not be called for folder repositories")
        return []
      }
    }

    await store.send(.loadPersistedRepositories)
    let folderWorktree = Worktree(
      id: Repository.folderWorktreeID(for: rootURL),
      kind: .folder,
      name: Repository.name(for: rootURL),
      detail: "",
      workingDirectory: rootURL,
      repositoryRootURL: rootURL,
      isAttached: false
    )
    let folderRepo = Repository(
      id: RepositoryID(repoRoot),
      rootURL: rootURL,
      name: Repository.name(for: rootURL),
      worktrees: IdentifiedArray(uniqueElements: [folderWorktree]),
      isGitRepository: false
    )
    await store.receive(\.gitEnvironmentChanged)
    await store.receive(\.repositoriesLoaded) {
      $0.repositories = [folderRepo]
      $0.repositoryRoots = [rootURL]
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.delegate.repositoriesChanged)
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [folderRepo.id: .finder]
    }
    await store.finish()
  }

  @Test func loadPersistedRepositoriesSurfacesMissingFolderAsFailureRow() async {
    // Regression: folder-kind roots silently became empty folder
    // repositories when the directory no longer existed on disk.
    // Users who deleted a tracked folder from Finder saw a row
    // with no indication that the path was gone. The loader now
    // routes missing roots through `loadFailuresByID` so the
    // sidebar renders the error row the way git failures do.
    let repoRoot = "/tmp/\(UUID().uuidString)-missing-folder"

    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [repoRoot] }
      $0.gitClient.rootDirectoryExists = { _ in false }
      $0.gitClient.isGitRepository = { _ in
        Issue.record("isGitRepository() must not be called once the root is known to be missing")
        return false
      }
      $0.gitClient.worktrees = { _ in
        Issue.record("worktrees() must not be called for a missing root")
        return []
      }
    }

    await store.send(.loadPersistedRepositories)
    await store.receive(\.gitEnvironmentChanged)
    await store.receive(\.repositoriesLoaded) {
      $0.repositories = []
      $0.repositoryRoots = [URL(fileURLWithPath: repoRoot)]
      $0.isInitialLoadComplete = true
      $0.loadFailuresByID = [
        RepositoryID(repoRoot):
          "Folder not found\nIt was moved or deleted outside Supacode. It used to be at \(repoRoot)"
      ]
      $0.reconcileSidebarForTesting()
    }
    await store.finish()
  }

  @Test func firstDuplicateWorktreeIDFindsRepeatedPath() {
    let main = makeWorktree(id: "/r/main", name: "main", repoRoot: "/r")
    let feature = makeWorktree(id: "/r/feature", name: "feature", repoRoot: "/r")
    let collision = makeWorktree(id: "/r/feature", name: "other", repoRoot: "/r")

    #expect(RepositoriesFeature.firstDuplicateWorktreeID(in: []) == nil)
    #expect(RepositoriesFeature.firstDuplicateWorktreeID(in: [main]) == nil)
    #expect(RepositoriesFeature.firstDuplicateWorktreeID(in: [main, feature]) == nil)
    #expect(RepositoriesFeature.firstDuplicateWorktreeID(in: [main, feature, collision]) == WorktreeID("/r/feature"))
    // The first-seen entry is not itself the duplicate; the repeat is.
    #expect(RepositoriesFeature.firstDuplicateWorktreeID(in: [feature, collision]) == WorktreeID("/r/feature"))
  }

  @Test func deduplicatedWorktreesKeepsFirstSeenPerPath() {
    let main = makeWorktree(id: "/r/main", name: "main", repoRoot: "/r")
    let feature = makeWorktree(id: "/r/feature", name: "feature", repoRoot: "/r")
    let collision = makeWorktree(id: "/r/main", name: "orphan", repoRoot: "/r")

    #expect(RepositoriesFeature.deduplicatedWorktrees([]).isEmpty)
    #expect(RepositoriesFeature.deduplicatedWorktrees([main, feature]) == [main, feature])
    // The repeat is dropped and the first-seen (main) entry is kept, not the orphan.
    #expect(RepositoriesFeature.deduplicatedWorktrees([main, feature, collision]) == [main, feature])
    #expect(RepositoriesFeature.deduplicatedWorktrees([main, collision]) == [main])
  }

  @Test func loadPersistedRepositoriesDeduplicatesWorktreePaths() async {
    // A broken inner worktree can make the listing report the same path twice
    // (#616). Rather than refuse the whole repo, the loader drops the duplicate
    // and loads the remaining worktrees, keeping the first-seen (main) entry.
    let repoRoot = "/tmp/\(UUID().uuidString)-corrupt-git"
    let duplicatePath = "\(repoRoot)/main"
    let main = makeWorktree(id: duplicatePath, name: "main", repoRoot: repoRoot)
    let collision = makeWorktree(id: duplicatePath, name: "orphan", repoRoot: repoRoot)
    let repository = makeRepository(
      id: repoRoot,
      name: URL(fileURLWithPath: repoRoot).lastPathComponent,
      worktrees: [main]
    )

    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [repoRoot] }
      $0.gitClient.isGitRepository = { _ in true }
      $0.gitClient.worktrees = { _ in [main, collision] }
    }

    await store.send(.loadPersistedRepositories)
    await store.receive(\.gitEnvironmentChanged)
    await store.receive(\.repositoriesLoaded) {
      $0.repositories = [repository]
      $0.repositoryRoots = [URL(fileURLWithPath: repoRoot)]
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.delegate.repositoriesChanged)
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [repository.id: .finder]
    }
    await store.finish()
  }

  @Test func loadUnderXcodeLicenseGateShowsBannerNotBrokenRows() async {
    // The listing shells out to git; an unaccepted Xcode license makes every
    // git call fail. The loader must surface the banner and emit no failure
    // rows, so intact repos never look corrupt.
    let repoRoot = "/tmp/\(UUID().uuidString)-git"
    let licenseError = ShellClientError(
      command: "wt ls --json",
      stdout: "",
      stderr: "You have not agreed to the Xcode license agreements. "
        + "Please run 'sudo xcodebuild -license'.",
      exitCode: 69
    )
    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [repoRoot] }
      $0.gitClient.isGitRepository = { _ in true }
      $0.gitClient.worktrees = { _ in throw licenseError }
      // A real block fails `git --version` too, so the authoritative probe confirms it.
      $0.gitClient.checkGitEnvironment = { .xcodeLicenseNotAccepted }
    }

    await store.send(.loadPersistedRepositories)
    await store.receive(\.gitEnvironmentChanged) {
      $0.gitEnvironmentError = .xcodeLicenseNotAccepted
    }
    await store.receive(\.repositoriesLoaded) {
      $0.repositories = []
      $0.repositoryRoots = [URL(fileURLWithPath: repoRoot)]
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.finish()
    #expect(store.state.loadFailuresByID.isEmpty)
  }

  @Test func loadUnderGateKeepsFolderReposAndSuppressesGitFailures() async {
    // Regression guard: the environment gate only blocks git. Folder repos are
    // pure filesystem, so they must keep loading while the git roots are
    // suppressed under the banner.
    let gitRoot = "/tmp/\(UUID().uuidString)-git"
    let folderRoot = "/tmp/\(UUID().uuidString)-folder"
    let licenseError = ShellClientError(
      command: "wt ls --json",
      stdout: "",
      stderr: "Please run 'sudo xcodebuild -license' from within a Terminal.",
      exitCode: 69
    )
    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [gitRoot, folderRoot] }
      $0.gitClient.isGitRepository = { $0.path(percentEncoded: false) == gitRoot }
      $0.gitClient.worktrees = { _ in throw licenseError }
      // A real block fails `git --version` too, so the authoritative probe confirms it.
      $0.gitClient.checkGitEnvironment = { .xcodeLicenseNotAccepted }
    }

    let folderURL = URL(fileURLWithPath: folderRoot)
    let synthetic = Worktree(
      id: Repository.folderWorktreeID(for: folderURL),
      kind: .folder,
      name: Repository.name(for: folderURL),
      detail: "",
      workingDirectory: folderURL,
      repositoryRootURL: folderURL,
      isAttached: false
    )
    let folderRepo = Repository(
      id: RepositoryID(folderRoot),
      rootURL: folderURL,
      name: Repository.name(for: folderURL),
      worktrees: [synthetic],
      isGitRepository: false
    )

    // Non-exhaustive: the derived sidebar-structure cache mirror isn't
    // reproducible for the "folder kept, git suppressed" mix, so assert the
    // meaningful outcome directly.
    store.exhaustivity = .off
    await store.send(.loadPersistedRepositories)
    await store.skipReceivedActions()
    #expect(store.state.gitEnvironmentError == .xcodeLicenseNotAccepted)
    #expect(Array(store.state.repositories) == [folderRepo])
    #expect(store.state.repositoryRoots == [gitRoot, folderRoot].map { URL(fileURLWithPath: $0) })
    #expect(store.state.isInitialLoadComplete)
    #expect(store.state.loadFailuresByID.isEmpty)
  }

  @Test func loadWithNoGitRootsProbesGitEnvironmentForBanner() async {
    // With zero git roots nothing exercises git, so a standalone `git --version`
    // probe is the only way a fresh install surfaces the banner.
    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [] }
      $0.gitClient.checkGitEnvironment = { .developerToolsUnavailable }
    }

    await store.send(.loadPersistedRepositories)
    await store.receive(\.gitEnvironmentChanged) {
      $0.gitEnvironmentError = .developerToolsUnavailable
    }
    await store.receive(\.repositoriesLoaded) {
      $0.repositoryRoots = []
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.finish()
  }

  @Test func refreshAfterLicenseAcceptedClearsBannerAndReloads() async {
    // Once the user accepts the license, the periodic refresh re-probes, clears
    // the banner, and the repos reappear without a relaunch.
    let worktree = makeWorktree(id: "/tmp/repo/main", name: "main")
    let repository = makeRepository(id: "/tmp/repo", worktrees: [worktree])
    var initialState = makeState(repositories: [repository])
    initialState.gitEnvironmentError = .xcodeLicenseNotAccepted
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.worktrees = { _ in [worktree] }
    }

    await store.send(.refreshWorktrees) {
      $0.isRefreshingWorktrees = true
    }
    await store.receive(\.reloadRepositories)
    await store.receive(\.gitEnvironmentChanged) {
      $0.gitEnvironmentError = nil
    }
    await store.receive(\.repositoriesLoaded) {
      $0.isRefreshingWorktrees = false
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [repository.id: .finder]
    }
    await store.finish()
  }

  @Test func refreshStaysActiveWhileBlockedEvenWithNoRoots() async {
    // The zero-root refresh normally early-returns; while blocked it must still
    // run so an accepted license can clear the banner.
    var initialState = RepositoriesFeature.State()
    initialState.gitEnvironmentError = .xcodeLicenseNotAccepted
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.checkGitEnvironment = { nil }
    }

    await store.send(.refreshWorktrees) {
      $0.isRefreshingWorktrees = true
    }
    await store.receive(\.reloadRepositories)
    await store.receive(\.gitEnvironmentChanged) {
      $0.gitEnvironmentError = nil
    }
    await store.receive(\.repositoriesLoaded) {
      $0.isRefreshingWorktrees = false
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.finish()
  }

  @Test func openRepositoriesUnderGateShowsBannerNotInvalidMessageForGitRepo() async throws {
    // Adding a real git repo while blocked must surface the banner and keep the
    // repo (as a blocked warning row), not the misleading "couldn't read this
    // folder" message.
    let licenseError = ShellClientError(
      command: "wt root", stdout: "", stderr: "sudo xcodebuild -license", exitCode: 69)
    let tempDir = FileManager.default.temporaryDirectory
      .appending(path: "supa-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let standardizedURL = tempDir.standardizedFileURL

    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [] }
      $0.repositoryPersistence.saveRoots = { _ in }
      $0.gitClient.repoRoot = { _ in throw licenseError }
      $0.gitClient.isGitRepository = { _ in true }
      $0.gitClient.worktrees = { _ in throw licenseError }
      $0.gitClient.checkGitEnvironment = { .xcodeLicenseNotAccepted }
    }
    store.exhaustivity = .off

    await store.send(.openRepositories([tempDir]))
    await store.skipReceivedActions()
    #expect(store.state.gitEnvironmentError == .xcodeLicenseNotAccepted)
    #expect(store.state.repositoryRoots == [standardizedURL])
    #expect(store.state.messages.isEmpty)
  }

  @Test func openRepositoriesAddsPlainFolderEvenWhileGitBlocked() async throws {
    // A plain folder needs no git, so the gate must not stop it from being
    // added, even though the banner also shows.
    let licenseError = ShellClientError(
      command: "wt root", stdout: "", stderr: "sudo xcodebuild -license", exitCode: 69)
    let tempDir = FileManager.default.temporaryDirectory
      .appending(path: "supa-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let standardizedURL = tempDir.standardizedFileURL

    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [] }
      $0.repositoryPersistence.saveRoots = { _ in }
      $0.gitClient.repoRoot = { _ in throw licenseError }
      $0.gitClient.isGitRepository = { _ in false }
      $0.gitClient.checkGitEnvironment = { .xcodeLicenseNotAccepted }
    }

    let folderWorktree = Worktree(
      id: Repository.folderWorktreeID(for: standardizedURL),
      kind: .folder,
      name: Repository.name(for: standardizedURL),
      detail: "",
      workingDirectory: standardizedURL,
      repositoryRootURL: standardizedURL,
      isAttached: false
    )
    let folderRepo = Repository(
      id: RepositoryID(standardizedURL.path(percentEncoded: false)),
      rootURL: standardizedURL,
      name: Repository.name(for: standardizedURL),
      worktrees: IdentifiedArray(uniqueElements: [folderWorktree]),
      isGitRepository: false
    )

    // Non-exhaustive: the derived sidebar-structure cache mirror isn't
    // reproducible for the "folder kept, git suppressed" mix, so assert the
    // meaningful outcome directly.
    store.exhaustivity = .off
    await store.send(.openRepositories([tempDir]))
    await store.skipReceivedActions()
    #expect(store.state.gitEnvironmentError == .xcodeLicenseNotAccepted)
    #expect(Array(store.state.repositories) == [folderRepo])
    #expect(store.state.repositoryRoots == [standardizedURL])
    #expect(store.state.isInitialLoadComplete)
    #expect(store.state.messages.isEmpty)
  }

  @Test func archivedWorktreeSurvivesBlockedGitLoad() async {
    // Regression: suppressing env-caused failures must not let the archived
    // prune drop curation for the temporarily-hidden repos.
    let worktree = makeWorktree(id: "/tmp/blocked/wt", name: "duck", repoRoot: "/tmp/blocked")
    let repository = makeRepository(id: "/tmp/blocked", worktrees: [worktree])
    var initial = makeState(repositories: [repository])
    initial.repositoryRoots = [repository.rootURL]
    initial.isInitialLoadComplete = true
    initial.$sidebar.withLock { sidebar in
      sidebar.sections[repository.id] = .init(
        buckets: [.archived: .init(items: [worktree.id: .init(archivedAt: .now)])]
      )
    }
    let licenseError = ShellClientError(
      command: "wt ls", stdout: "", stderr: "sudo xcodebuild -license", exitCode: 69)
    let store = TestStore(initialState: initial) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.isGitRepository = { _ in true }
      $0.gitClient.worktrees = { _ in throw licenseError }
      // A real block fails `git --version` too, so the authoritative probe confirms it.
      $0.gitClient.checkGitEnvironment = { .xcodeLicenseNotAccepted }
    }
    store.exhaustivity = .off

    await store.send(.reloadRepositories(animated: false))
    await store.skipReceivedActions()
    #expect(store.state.gitEnvironmentError == .xcodeLicenseNotAccepted)
    #expect(
      store.state.sidebar.sections[repository.id]?.buckets[.archived]?.items[worktree.id] != nil
    )
  }

  @Test func gitErrorEchoingGatePhraseWhileGitWorksSurfacesFailureNotBanner() async {
    // A repo-specific error that merely echoes a gate phrase must not raise the
    // app-wide banner when another git repo demonstrably works.
    let goodRoot = "/tmp/\(UUID().uuidString)-good"
    let weirdRoot = "/tmp/\(UUID().uuidString)-weird"
    let goodWorktree = makeWorktree(id: "\(goodRoot)/main", name: "main", repoRoot: goodRoot)
    let phraseError = ShellClientError(
      command: "wt ls", stdout: "", stderr: "hook failed: this tool requires Xcode 15", exitCode: 1)
    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [goodRoot, weirdRoot] }
      $0.gitClient.isGitRepository = { _ in true }
      $0.gitClient.worktrees = { url in
        if url.path(percentEncoded: false) == goodRoot { return [goodWorktree] }
        throw phraseError
      }
    }
    store.exhaustivity = .off

    await store.send(.loadPersistedRepositories)
    await store.skipReceivedActions()
    #expect(store.state.gitEnvironmentError == nil)
    #expect(store.state.repositories[id: RepositoryID(goodRoot)] != nil)
    #expect(store.state.loadFailuresByID[RepositoryID(weirdRoot)] != nil)
  }

  @Test func blockedRepoBecomesRealRepoWhenLicenseAccepted() async {
    // The core transition: a blocked warning row becomes a real repo row once
    // git recovers, with the banner cleared.
    let gitRoot = "/tmp/\(UUID().uuidString)-git"
    let gitID = RepositoryID(gitRoot)
    let worktree = makeWorktree(id: "\(gitRoot)/main", name: "main", repoRoot: gitRoot)
    var initial = RepositoriesFeature.State()
    initial.repositoryRoots = [URL(fileURLWithPath: gitRoot)]
    initial.gitEnvironmentError = .xcodeLicenseNotAccepted
    initial.isInitialLoadComplete = true
    // The starting state really does render a blocked warning row.
    #expect(
      initial.computeSidebarStructure().sections.contains {
        if case .environmentBlockedRepository(let id, _, _, _) = $0 { return id == gitID }
        return false
      })

    let store = TestStore(initialState: initial) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.isGitRepository = { _ in true }
      $0.gitClient.worktrees = { _ in [worktree] }
      $0.gitClient.checkGitEnvironment = { nil }
    }
    store.exhaustivity = .off

    await store.send(.reloadRepositories(animated: false))
    await store.skipReceivedActions()
    #expect(store.state.gitEnvironmentError == nil)
    #expect(store.state.repositories[id: gitID] != nil)
    let structure = store.state.sidebarStructure
    #expect(
      structure.sections.contains {
        if case .singleWorktree(let id, _) = $0 { return id == gitID }
        return false
      })
    #expect(
      !structure.sections.contains {
        if case .environmentBlockedRepository = $0 { return true }
        return false
      })
  }

  @Test func mixedRosterRoutesFolderBlockedGitAndMissingDirIndependently() async {
    // One load must route a folder to a kept repo, a blocked git root to a
    // suppressed warning row, and a missing directory to an actionable failure.
    let folderRoot = "/tmp/\(UUID().uuidString)-folder"
    let gitRoot = "/tmp/\(UUID().uuidString)-git"
    let missingRoot = "/tmp/\(UUID().uuidString)-missing"
    let licenseError = ShellClientError(
      command: "wt ls", stdout: "", stderr: "sudo xcodebuild -license", exitCode: 69)
    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [folderRoot, gitRoot, missingRoot] }
      $0.gitClient.rootDirectoryExists = { $0.path(percentEncoded: false) != missingRoot }
      $0.gitClient.isGitRepository = { $0.path(percentEncoded: false) == gitRoot }
      $0.gitClient.worktrees = { _ in throw licenseError }
      $0.gitClient.checkGitEnvironment = { .xcodeLicenseNotAccepted }
    }
    store.exhaustivity = .off

    await store.send(.loadPersistedRepositories)
    await store.skipReceivedActions()
    #expect(store.state.gitEnvironmentError == .xcodeLicenseNotAccepted)
    #expect(Array(store.state.repositories.ids) == [RepositoryID(folderRoot)])
    #expect(Set(store.state.loadFailuresByID.keys) == [RepositoryID(missingRoot)])
  }

  @Test func addingGitRepoWhileBlockedPersistsItAsBlockedRow() async throws {
    // Git is blocked, not the repo: a real git repo the user adds must be
    // persisted (survive to recovery) and shown as a blocked row, not dropped.
    let licenseError = ShellClientError(
      command: "wt root", stdout: "", stderr: "sudo xcodebuild -license", exitCode: 69)
    let tempDir = FileManager.default.temporaryDirectory
      .appending(path: "supa-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let standardizedURL = tempDir.standardizedFileURL
    let gitID = RepositoryID(standardizedURL.path(percentEncoded: false))
    let savedRoots = LockIsolated<[String]>([])

    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [] }
      $0.repositoryPersistence.saveRoots = { savedRoots.setValue($0) }
      $0.gitClient.repoRoot = { _ in throw licenseError }
      $0.gitClient.rootDirectoryExists = { _ in true }
      $0.gitClient.isGitRepository = { _ in true }
      $0.gitClient.worktrees = { _ in throw licenseError }
      $0.gitClient.checkGitEnvironment = { .xcodeLicenseNotAccepted }
    }
    store.exhaustivity = .off

    await store.send(.openRepositories([tempDir]))
    await store.skipReceivedActions()
    #expect(store.state.gitEnvironmentError == .xcodeLicenseNotAccepted)
    #expect(
      store.state.repositoryRoots.map { $0.path(percentEncoded: false) }
        .contains(standardizedURL.path(percentEncoded: false)))
    #expect(savedRoots.value.contains(standardizedURL.path(percentEncoded: false)))
    #expect(
      store.state.sidebarStructure.sections.contains {
        if case .environmentBlockedRepository(let id, _, _, _) = $0 { return id == gitID }
        return false
      })
  }

  @Test func soleGitRepoEchoingGatePhraseProbesBeforeBannering() async {
    // The only git root echoes a gate phrase but git is actually healthy. With
    // nothing to disconfirm against, the `git --version` probe is the ground
    // truth: it clears the false positive, so the real error surfaces as a
    // failure row rather than a bogus app-wide banner.
    let gitRoot = "/tmp/\(UUID().uuidString)-git"
    let phraseError = ShellClientError(
      command: "wt ls", stdout: "", stderr: "post-checkout hook: this step requires Xcode", exitCode: 1)
    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [gitRoot] }
      $0.gitClient.isGitRepository = { _ in true }
      $0.gitClient.worktrees = { _ in throw phraseError }
      // `git --version` succeeds: git is not actually blocked.
      $0.gitClient.checkGitEnvironment = { nil }
    }
    store.exhaustivity = .off

    await store.send(.loadPersistedRepositories)
    await store.skipReceivedActions()
    #expect(store.state.gitEnvironmentError == nil)
    #expect(store.state.loadFailuresByID[RepositoryID(gitRoot)] != nil)
  }

  @Test func blockWithUnmatchedRepoErrorStillBannersViaProbe() async {
    // Locale robustness: even when the per-repo error text matches no gate
    // phrase (e.g. a localized message), the `git --version` probe is the
    // authority, so the banner shows and the repo is suppressed as a warning
    // row rather than marked broken.
    let gitRoot = "/tmp/\(UUID().uuidString)-git"
    let opaqueError = ShellClientError(
      command: "wt ls", stdout: "", stderr: "erreur: impossible de lire", exitCode: 1)
    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [gitRoot] }
      $0.gitClient.isGitRepository = { _ in true }
      $0.gitClient.worktrees = { _ in throw opaqueError }
      // The locale-independent probe is what confirms the block.
      $0.gitClient.checkGitEnvironment = { .xcodeLicenseNotAccepted }
    }
    store.exhaustivity = .off

    await store.send(.loadPersistedRepositories)
    await store.skipReceivedActions()
    #expect(store.state.gitEnvironmentError == .xcodeLicenseNotAccepted)
    #expect(store.state.loadFailuresByID[RepositoryID(gitRoot)] == nil)
    #expect(store.state.repositories[id: RepositoryID(gitRoot)] == nil)
  }

  @Test func gitEnvironmentChangedIgnoresUnchangedValue() async {
    var initialState = RepositoriesFeature.State()
    initialState.gitEnvironmentError = .xcodeLicenseNotAccepted
    let store = TestStore(initialState: initialState) {
      RepositoriesFeature()
    } withDependencies: {
      $0.sidebarStructureAutoRecompute = false
    }

    // Re-publishing the same value on the periodic refresh must not mutate state.
    await store.send(.gitEnvironmentChanged(.xcodeLicenseNotAccepted))
    // A real transition still applies.
    await store.send(.gitEnvironmentChanged(nil)) {
      $0.gitEnvironmentError = nil
    }
  }

  @Test func loadPersistedRepositoriesClassifiesMixedGitAndFolderRoots() async {
    let gitRoot = "/tmp/\(UUID().uuidString)-git"
    let folderRoot = "/tmp/\(UUID().uuidString)-folder"
    let gitWorktree = makeWorktree(id: "\(gitRoot)/main", name: "main", repoRoot: gitRoot)

    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [gitRoot, folderRoot] }
      $0.gitClient.isGitRepository = { $0.path(percentEncoded: false) == gitRoot }
      $0.gitClient.worktrees = { root in
        #expect(root.path(percentEncoded: false) == gitRoot)
        return [gitWorktree]
      }
    }

    await store.send(.loadPersistedRepositories)
    await store.receive(\.gitEnvironmentChanged)
    await store.receive(\.repositoriesLoaded) {
      $0.repositories = [
        Repository(
          id: RepositoryID(gitRoot),
          rootURL: URL(fileURLWithPath: gitRoot),
          name: URL(fileURLWithPath: gitRoot).lastPathComponent,
          worktrees: [gitWorktree],
          isGitRepository: true
        ),
        {
          let url = URL(fileURLWithPath: folderRoot)
          let synthetic = Worktree(
            id: Repository.folderWorktreeID(for: url),
            kind: .folder,
            name: Repository.name(for: url),
            detail: "",
            workingDirectory: url,
            repositoryRootURL: url,
            isAttached: false
          )
          return Repository(
            id: RepositoryID(folderRoot),
            rootURL: url,
            name: Repository.name(for: url),
            worktrees: [synthetic],
            isGitRepository: false
          )
        }(),
      ]
      $0.repositoryRoots = [gitRoot, folderRoot].map { URL(fileURLWithPath: $0) }
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.delegate.repositoriesChanged)
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [
        RepositoryID(gitRoot): .finder,
        RepositoryID(folderRoot): .finder,
      ]
    }
    await store.finish()
  }

  @Test func openRepositoriesWithNonGitDirectoryAppearsImmediately() async throws {
    // Reproduces the "folders don't appear immediately after being
    // added" bug: dropping a non-git directory should flow through
    // `.openRepositoriesFinished` and show up in `state.repositories`
    // plus `state.repositoryRoots` on the next render tick.
    let tempDir = FileManager.default.temporaryDirectory
      .appending(path: "supa-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let standardizedURL = tempDir.standardizedFileURL
    let rootID = standardizedURL.path(percentEncoded: false)

    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [] }
      $0.repositoryPersistence.saveRoots = { _ in }
      $0.gitClient.repoRoot = { _ in
        throw GitClientError.commandFailed(command: "wt root", message: "not a git repository")
      }
      $0.gitClient.isGitRepository = { _ in false }
      $0.gitClient.worktrees = { _ in
        Issue.record("worktrees() must not be called for folder repositories")
        return []
      }
    }

    let folderWorktree = Worktree(
      id: Repository.folderWorktreeID(for: standardizedURL),
      kind: .folder,
      name: Repository.name(for: standardizedURL),
      detail: "",
      workingDirectory: standardizedURL,
      repositoryRootURL: standardizedURL,
      isAttached: false
    )
    let folderRepo = Repository(
      id: RepositoryID(rootID),
      rootURL: standardizedURL,
      name: Repository.name(for: standardizedURL),
      worktrees: IdentifiedArray(uniqueElements: [folderWorktree]),
      isGitRepository: false
    )

    await store.send(.openRepositories([tempDir]))
    await store.receive(\.repositoryRootsResolved) {
      $0.repositoryRoots = [standardizedURL]
    }
    await store.receive(\.gitEnvironmentChanged)
    await store.receive(\.openRepositoriesFinished) {
      $0.repositories = [folderRepo]
      $0.isInitialLoadComplete = true
      $0.reconcileSidebarForTesting()
    }
    await store.receive(\.delegate.repositoriesChanged)
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID = [folderRepo.id: .finder]
    }
    await store.finish()
  }

  @Test func worktreesForInfoWatcherSkipsFolderRepositories() {
    let gitWorktree = makeWorktree(id: "/tmp/git/main", name: "main", repoRoot: "/tmp/git")
    let gitRepo = Repository(
      id: "/tmp/git",
      rootURL: URL(fileURLWithPath: "/tmp/git"),
      name: "git",
      worktrees: [gitWorktree],
      isGitRepository: true
    )
    let folderURL = URL(fileURLWithPath: "/tmp/folder")
    let folderWorktree = Worktree(
      id: Repository.folderWorktreeID(for: folderURL),
      kind: .folder,
      name: "folder",
      detail: "",
      workingDirectory: folderURL,
      repositoryRootURL: folderURL, isAttached: false
    )
    let folderRepo = Repository(
      id: "/tmp/folder",
      rootURL: folderURL,
      name: "folder",
      worktrees: [folderWorktree],
      isGitRepository: false
    )
    var state = RepositoriesFeature.State()
    state.repositories = [gitRepo, folderRepo]

    #expect(state.worktreesForInfoWatcher() == [gitWorktree])
  }

  private actor AsyncGate {
    var continuation: CheckedContinuation<Void, Never>?
    var isOpen = false

    func wait() async {
      guard !isOpen else { return }
      await withCheckedContinuation { continuation in
        self.continuation = continuation
      }
    }

    func resume() {
      if let continuation {
        continuation.resume()
        self.continuation = nil
      } else {
        isOpen = true
      }
    }
  }
}
