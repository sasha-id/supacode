import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import OrderedCollections
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
@Suite(.dependency(\.date, .constant(Date(timeIntervalSince1970: 0))))
struct WorktreeCustomizationParentTests {
  private let repoID: RepositoryID = "/tmp/customize-wt-repo"
  private let worktreeID: WorktreeID = "/tmp/customize-wt-repo/feature-x"

  private func makeInitialState(
    isGitRepository: Bool = true,
    seedSidebarBucket: Bool = true,
  ) -> RepositoriesFeature.State {
    let mainWorktree = Worktree(
      id: WorktreeID("\(repoID)/main"),
      name: "main",
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: repoID.rawValue),
      repositoryRootURL: URL(fileURLWithPath: repoID.rawValue),
    )
    let featureWorktree = Worktree(
      id: worktreeID,
      name: "feature/x",
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: worktreeID.rawValue),
      repositoryRootURL: URL(fileURLWithPath: repoID.rawValue),
    )
    let repository = Repository(
      id: repoID,
      rootURL: URL(fileURLWithPath: repoID.rawValue),
      name: "customize-wt-repo",
      worktrees: IdentifiedArray(uniqueElements: [mainWorktree, featureWorktree]),
      isGitRepository: isGitRepository,
    )
    var state = RepositoriesFeature.State()
    state.repositories = IdentifiedArray(uniqueElements: [repository])
    state.repositoryRoots = [repository.rootURL]
    if seedSidebarBucket {
      state.$sidebar.withLock { sidebar in
        sidebar.insert(worktree: self.worktreeID, in: self.repoID, bucket: .unpinned)
      }
    }
    // Pre-build `sidebarItems` so save / cancel tests can assert against an
    // existing per-row state instead of forcing the reducer's `syncSidebar`
    // to materialise rows mid-action and flag the test on unrelated diffs.
    RepositoriesFeature.syncSidebar(&state)
    // Pre-warm the post-reduce caches so the in-reducer recompute is a delta
    // from a populated baseline (matches what every action would see in a
    // real run) rather than a build-from-nil that registers as state churn.
    state.applyPostReduceCacheRecomputes()
    return state
  }

  @Test func blankRenameRestoresBranch() async {
    var initial = makeInitialState()
    initial.$sidebar.withLock { $0.setCustomization(title: "Old", color: .blue, worktree: worktreeID, in: repoID) }
    initial.reconcileSidebarForTesting()
    let store = TestStore(initialState: initial) { RepositoriesFeature() }
    store.exhaustivity = .off

    await store.send(.beginRename(.worktree(worktreeID, repoID)))
    #expect(
      store.state.renaming
        == SidebarRenaming(
          target: .worktree(worktreeID, repoID), rowID: worktreeID, name: "Old", placeholder: "feature/x",
          activity: store.state.sidebarItems[id: worktreeID]?.activity))
    await store.send(.commitRename("  ", for: .worktree(worktreeID, repoID)))
    #expect(store.state.renaming == nil)
    #expect(store.state.sidebarItems[id: worktreeID]?.customTitle == nil)
    #expect(store.state.sidebarItems[id: worktreeID]?.customTint == .blue)
  }

  @Test func escapeKeepsTitle() async {
    var initial = makeInitialState()
    initial.$sidebar.withLock { $0.setCustomization(title: "Old", color: nil, worktree: worktreeID, in: repoID) }
    initial.reconcileSidebarForTesting()
    let store = TestStore(initialState: initial) { RepositoriesFeature() }
    store.exhaustivity = .off

    await store.send(.beginRename(.worktree(worktreeID, repoID)))
    await store.send(.cancelRename)
    #expect(store.state.renaming == nil)
    #expect(store.state.sidebarItems[id: worktreeID]?.customTitle == "Old")
  }

  @Test func renamingShowsAFilteredRow() async {
    var initial = makeInitialState()
    initial.statusFilter = .failed
    initial.reconcileSidebarForTesting()
    let store = TestStore(initialState: initial) { RepositoriesFeature() }
    store.exhaustivity = .off

    await store.send(.beginRename(.worktree(worktreeID, repoID)))
    #expect(store.state.statusFilter == .all)
    #expect(store.state.renaming?.rowID == worktreeID)
  }

  @Test func whatHasNoTitleIsNotRenamed() async {
    // Made first, as the store counts every shared change from its own start.
    let initial = makeInitialState()
    let store = TestStore(initialState: initial) { RepositoriesFeature() }

    // A main worktree is called after its branch, and a row can go before the name is typed.
    await store.send(.beginRename(.worktree(WorktreeID("\(repoID)/main"), repoID)))
    await store.send(.commitRename("Late", for: .worktree("/tmp/gone", repoID)))
  }

  @Test func mainWorktreeAppearanceSurvivesSidebarReconcile() {
    let mainID = WorktreeID("\(repoID)/main")
    var state = makeInitialState(seedSidebarBucket: false)
    state.$sidebar.withLock { sidebar in
      sidebar.setCustomization(title: "Root", color: .blue, worktree: mainID, in: repoID)
    }
    RepositoriesFeature.syncSidebar(&state)
    #expect(state.sidebarItems[id: mainID]?.customTitle == "Root")
    #expect(state.sidebarItems[id: mainID]?.customTint == .blue)

    state.reconcileSidebarState(
      roots: [URL(fileURLWithPath: repoID.rawValue)],
      pruneLivenessAgainstRoster: true
    )
    RepositoriesFeature.syncSidebar(&state)

    let item = state.sidebar.sections[repoID]?.buckets[.unpinned]?.items[mainID]
    #expect(item?.title == "Root")
    #expect(item?.color == .blue)
    #expect(state.sidebar.sections[repoID]?.buckets[.pinned]?.items[mainID] == nil)
    #expect(state.sidebarItems[id: mainID]?.customTitle == "Root")
    #expect(state.sidebarItems[id: mainID]?.customTint == .blue)
  }

  @Test func aPinnedMainWorktreeKeepsPinAndAppearance() {
    let mainID = WorktreeID("\(repoID)/main")
    var state = makeInitialState(seedSidebarBucket: false)
    state.$sidebar.withLock { sidebar in
      sidebar.setCustomization(title: "Root", color: .blue, worktree: mainID, in: repoID)
      sidebar.pin(worktree: mainID, in: repoID)
    }
    func reconcile() {
      state.reconcileSidebarState(
        roots: [URL(fileURLWithPath: repoID.rawValue)], pruneLivenessAgainstRoster: true)
      RepositoriesFeature.syncSidebar(&state)
    }

    reconcile()
    #expect(state.sidebarItems[id: mainID]?.isPinned == true)
    #expect(state.sidebarItems[id: mainID]?.customTitle == "Root")
    #expect(state.sidebar.sections[repoID]?.buckets[.unpinned]?.items[mainID] == nil)

    state.$sidebar.withLock { $0.unpin(worktree: mainID, in: repoID) }
    reconcile()
    #expect(state.sidebarItems[id: mainID]?.isPinned == false)
    #expect(state.sidebarItems[id: mainID]?.customTitle == "Root")
  }

  @Test func mainWorktreeWithoutOverrideIsNotInjectedOnReconcile() {
    let mainID = WorktreeID("\(repoID)/main")
    var state = makeInitialState(seedSidebarBucket: false)

    state.reconcileSidebarState(
      roots: [URL(fileURLWithPath: repoID.rawValue)],
      pruneLivenessAgainstRoster: true
    )

    // A main worktree carrying no override must not be projected into any bucket,
    // otherwise it would surface as a spurious pinnable / duplicate row.
    #expect(state.sidebar.sections[repoID]?.buckets[.unpinned]?.items[mainID] == nil)
    #expect(state.sidebar.sections[repoID]?.buckets[.pinned]?.items[mainID] == nil)
  }

  @Test func aNewTitleKeepsTheColourAndReachesTheToolbar() async {
    var initial = makeInitialState()
    initial.setSingleWorktreeSelection(worktreeID)
    initial.$sidebar.withLock { $0.setCustomization(title: nil, color: .red, worktree: worktreeID, in: repoID) }
    initial.reconcileSidebarForTesting()
    let store = TestStore(initialState: initial) { RepositoriesFeature() }

    // Pasted lines become one.
    await store.send(.commitRename(" Who changed\nwhat ", for: .worktree(worktreeID, repoID))) {
      $0.$sidebar.withLock {
        $0.setCustomization(title: "Who changed what", color: .red, worktree: self.worktreeID, in: self.repoID)
      }
      $0.sidebarItems[id: self.worktreeID]?.customTitle = "Who changed what"
      $0.applyPostReduceCacheRecomputes()
    }
    #expect(store.state.selectedWorktreeSlice?.resolvedSidebarTitle == "Who changed what")
    #expect(store.state.selectedWorktreeSlice?.customTint == .red)
  }

  @Test func pinWorktreePreservesCustomTitleAndColor() async {
    var initial = makeInitialState()
    initial.$sidebar.withLock { sidebar in
      sidebar.sections[self.repoID]?.buckets[.unpinned]?.items[self.worktreeID]?.title =
        "Renamed"
      sidebar.sections[self.repoID]?.buckets[.unpinned]?.items[self.worktreeID]?.color = .red
    }
    RepositoriesFeature.syncSidebar(&initial)
    initial.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: initial) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(.pinWorktree(worktreeID))

    #expect(store.state.sidebar.sections[repoID]?.buckets[.unpinned]?.items[worktreeID] == nil)
    #expect(store.state.sidebar.sections[repoID]?.buckets[.pinned]?.items[worktreeID]?.title == "Renamed")
    #expect(store.state.sidebar.sections[repoID]?.buckets[.pinned]?.items[worktreeID]?.color == .red)
    #expect(store.state.sidebarItems[id: worktreeID]?.customTitle == "Renamed")
    #expect(store.state.sidebarItems[id: worktreeID]?.customTint == .red)
  }

  @Test func unpinWorktreePreservesCustomTitleAndColor() async {
    var initial = makeInitialState(seedSidebarBucket: false)
    initial.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: self.worktreeID,
        in: self.repoID,
        bucket: .pinned,
        item: .init(title: "Renamed", color: .red)
      )
    }
    RepositoriesFeature.syncSidebar(&initial)
    initial.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: initial) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(.unpinWorktree(worktreeID))

    #expect(store.state.sidebar.sections[repoID]?.buckets[.pinned]?.items[worktreeID] == nil)
    #expect(store.state.sidebar.sections[repoID]?.buckets[.unpinned]?.items[worktreeID]?.title == "Renamed")
    #expect(store.state.sidebar.sections[repoID]?.buckets[.unpinned]?.items[worktreeID]?.color == .red)
    #expect(store.state.sidebarItems[id: worktreeID]?.customTitle == "Renamed")
    #expect(store.state.sidebarItems[id: worktreeID]?.customTint == .red)
  }

  @Test func unpinWorktreePrefersPinnedPayloadOverStaleUnpinnedSibling() async {
    // Defensive coverage for a corrupted double-bucket pre-state (hand-edit,
    // migrator race) where the same row exists in both `.pinned` and
    // `.unpinned` with different payloads. The pinned entry is the live
    // row the user sees; unpin must carry its `title` / `color` forward,
    // not the stale unpinned sibling's.
    var initial = makeInitialState(seedSidebarBucket: false)
    initial.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: self.worktreeID,
        in: self.repoID,
        bucket: .pinned,
        item: .init(title: "Live", color: .red)
      )
      sidebar.insert(
        worktree: self.worktreeID,
        in: self.repoID,
        bucket: .unpinned,
        item: .init(title: "Stale", color: .blue)
      )
    }
    RepositoriesFeature.syncSidebar(&initial)
    initial.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: initial) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(.unpinWorktree(worktreeID))

    #expect(store.state.sidebar.sections[repoID]?.buckets[.pinned]?.items[worktreeID] == nil)
    #expect(store.state.sidebar.sections[repoID]?.buckets[.unpinned]?.items[worktreeID]?.title == "Live")
    #expect(store.state.sidebar.sections[repoID]?.buckets[.unpinned]?.items[worktreeID]?.color == .red)
  }

  @Test func pinWorktreePrefersUnpinnedPayloadOverStalePinnedSibling() async {
    // Symmetric to the unpin case: when the same row appears in both buckets, `.unpinned` is the
    // logical source for a pin, so its payload (not a stale `.pinned` sibling's) must round-trip.
    var initial = makeInitialState(seedSidebarBucket: false)
    initial.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: self.worktreeID,
        in: self.repoID,
        bucket: .unpinned,
        item: .init(title: "Live", color: .red)
      )
      sidebar.insert(
        worktree: self.worktreeID,
        in: self.repoID,
        bucket: .pinned,
        item: .init(title: "Stale", color: .blue)
      )
    }
    RepositoriesFeature.syncSidebar(&initial)
    initial.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: initial) {
      RepositoriesFeature()
    }
    store.exhaustivity = .off

    await store.send(.pinWorktree(worktreeID))

    #expect(store.state.sidebar.sections[repoID]?.buckets[.unpinned]?.items[worktreeID] == nil)
    #expect(store.state.sidebar.sections[repoID]?.buckets[.pinned]?.items[worktreeID]?.title == "Live")
    #expect(store.state.sidebar.sections[repoID]?.buckets[.pinned]?.items[worktreeID]?.color == .red)
  }

  // MARK: - Failed scripts.

  @Test func aFailedScriptStaysOnTheRowUntilDismissed() async {
    var initial = makeInitialState()
    initial.sidebarItems[id: worktreeID]?.lifecycle = .archiving
    let store = TestStore(initialState: initial) { RepositoriesFeature() }
    store.exhaustivity = .off

    #expect(store.state.sidebarItems[id: worktreeID]?.step == "Running archive script")
    await store.send(.archiveScriptCompleted(worktreeID: worktreeID, exitCode: 1, tabId: nil))
    await store.receive(\.sidebarItems)
    let row = store.state.sidebarItems[id: worktreeID]
    #expect(row?.step == "Archive script failed")
    #expect(row?.failure?.retry == .archive)
    #expect(row?.activity.status == .failed)

    await store.send(.agentStatus(.markWorktreesRead([worktreeID])))
    #expect(store.state.sidebarItems[id: worktreeID]?.step == nil)
    #expect(store.state.sidebarItems[id: worktreeID]?.activity.status == .idle)
  }

  @Test func runningAgainEndsTheFailure() async {
    var initial = makeInitialState()
    initial.sidebarItems[id: worktreeID]?.failure = RowFailure(
      title: "Delete script failed", tabID: nil, since: Date(timeIntervalSince1970: 0), retry: .delete)
    let store = TestStore(initialState: initial) { RepositoriesFeature() }
    store.exhaustivity = .off

    await store.send(.sidebarItems(.element(id: worktreeID, action: .lifecycleChanged(.deletingScript))))
    #expect(store.state.sidebarItems[id: worktreeID]?.failure == nil)
    #expect(store.state.sidebarItems[id: worktreeID]?.step == "Running delete script")
    #expect(
      store.state.sidebarItems[id: worktreeID]?.activity
        == ActivityState(.deleting, since: Date(timeIntervalSince1970: 0)))
  }

  @Test func aFailureIsOneBoundedLine() {
    let failure = RowFailure(
      title: "\n  \nfatal: \(String(repeating: "x", count: 300))\nmore", tabID: nil, since: .distantPast)
    #expect(failure.firstLine.count == 200)
    #expect(failure.firstLine.hasPrefix("fatal: x"))
  }
}
