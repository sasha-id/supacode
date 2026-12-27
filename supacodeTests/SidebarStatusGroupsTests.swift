import ComposableArchitecture
import Foundation
import IdentifiedCollections
import OrderedCollections
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

/// The groups at the top of the sidebar, its filter and its counts, all by the
/// status of each worktree.
@MainActor
struct SidebarStatusGroupsTests {
  private static let root = URL(fileURLWithPath: "/tmp/repo")
  private static let repositoryID = RepositoryID("/tmp/repo")

  private func id(_ name: String) -> Worktree.ID { WorktreeID("/tmp/repo/\(name)") }

  private func repository(_ names: [String]) -> Repository {
    Repository(
      id: Self.repositoryID,
      rootURL: Self.root,
      name: "repo",
      worktrees: IdentifiedArray(
        uniqueElements: names.map { name in
          Worktree(
            id: id(name),
            name: name,
            detail: "",
            workingDirectory: URL(fileURLWithPath: id(name).rawValue),
            repositoryRootURL: Self.root
          )
        }
      )
    )
  }

  private func makeState(
    _ statuses: KeyValuePairs<String, (ActivityStatus, TimeInterval)>,
    pinned: [String] = []
  ) -> RepositoriesFeature.State {
    var state = RepositoriesFeature.State(reconciledRepositories: [repository(statuses.map(\.key))])
    state.isInitialLoadComplete = true
    state.$sidebar.withLock { sidebar in
      for name in pinned { sidebar.insert(worktree: id(name), in: Self.repositoryID, bucket: .pinned) }
    }
    for (name, status) in statuses { set(status.0, since: status.1, on: name, in: &state) }
    state.showAtTop([.needsYou, .failed, .pinned, .working])
    state.reconcileSidebarForTesting()
    return state
  }

  private func set(
    _ status: ActivityStatus, since: TimeInterval, on name: String, in state: inout RepositoriesFeature.State
  ) {
    state.sidebarItems[id: id(name)]?.agentSnapshot.statuses = [
      AgentStatus(
        agent: .claude, surfaceID: UUID(),
        state: ActivityState(status, since: Date(timeIntervalSince1970: since)))
    ]
  }

  private func groups(_ state: RepositoriesFeature.State) -> [SidebarStructure.Section] {
    state.sidebarStructure.sections.filter { if case .highlight = $0 { true } else { false } }
  }

  private func repositoryRowIDs(_ state: RepositoriesFeature.State) -> [Worktree.ID] {
    state.sidebarStructure.sections.flatMap { section in
      if case .repository(_, let groups) = section { groups.flatMap(\.rowIDs) } else { [Worktree.ID]() }
    }
  }

  // MARK: - Groups.

  @Test func groupsStandInOrderEachLongestFirst() {
    let state = makeState(
      [
        "work-new": (.working, 9), "work-old": (.working, 1), "quiet": (.idle, 0), "pin": (.idle, 0),
        "failed": (.failed, 0), "wait-new": (.waiting, 8), "wait-old": (.waiting, 2),
      ],
      pinned: ["pin"]
    )

    #expect(
      groups(state) == [
        .highlight(kind: .pinned, rowIDs: [id("pin")]),
        .highlight(kind: .needsYou, rowIDs: [id("wait-old"), id("wait-new")]),
        .highlight(kind: .failed, rowIDs: [id("failed")]),
        .highlight(kind: .working, rowIDs: [id("work-old"), id("work-new")]),
      ]
    )
    #expect(repositoryRowIDs(state) == [id("quiet")])
  }

  @Test func aPinnedWorktreeStandsOnlyWhereItsStatusPutsIt() {
    let expected: [(ActivityStatus, SidebarStructure.HighlightKind)] = [
      (.working, .working), (.waiting, .needsYou), (.failed, .failed), (.finished, .pinned), (.idle, .pinned),
    ]
    for (status, kind) in expected {
      let state = makeState(["pin": (status, 1), "quiet": (.idle, 0)], pinned: ["pin"])
      #expect(groups(state) == [.highlight(kind: kind, rowIDs: [id("pin")])])
    }
  }

  @Test func unreadStandsFirstInPinnedAndWorkingOnlyWhenSwitchedOn() {
    var state = makeState(
      [
        "wait-1": (.waiting, 1), "wait-2": (.waiting, 2), "work-1": (.working, 1), "work-2": (.working, 2),
        "work-3": (.working, 3), "pin-a": (.idle, 0), "pin-b": (.idle, 0),
      ],
      pinned: ["pin-a", "pin-b"]
    )
    for name in ["wait-2", "work-3", "pin-b"] { state.sidebarItems[id: id(name)]?.hasUnseenNotifications = true }
    let waiting = SidebarStructure.Section.highlight(kind: .needsYou, rowIDs: [id("wait-1"), id("wait-2")])

    // Off: an unread notification alone rebuilds nothing.
    let before = SidebarStructureInputs(state: state, sectionSort: .manual, isPinnedClosed: false)
    state.sidebarItems[id: id("work-2")]?.hasUnseenNotifications = true
    #expect(before == SidebarStructureInputs(state: state, sectionSort: .manual, isPinnedClosed: false))
    state.applyPostReduceCacheRecomputes()
    #expect(
      groups(state) == [
        .highlight(kind: .pinned, rowIDs: [id("pin-a"), id("pin-b")]),
        waiting,
        .highlight(kind: .working, rowIDs: [id("work-1"), id("work-2"), id("work-3")]),
      ])

    state.moveNotifiedWorktreeToTop = true
    state.applyPostReduceCacheRecomputes()
    #expect(
      groups(state) == [
        .highlight(kind: .pinned, rowIDs: [id("pin-b"), id("pin-a")]),
        waiting,
        .highlight(kind: .working, rowIDs: [id("work-2"), id("work-3"), id("work-1")]),
      ])

    // Read again.
    state.sidebarItems[id: id("pin-b")]?.hasUnseenNotifications = false
    state.applyPostReduceCacheRecomputes()
    #expect(groups(state).contains(.highlight(kind: .pinned, rowIDs: [id("pin-a"), id("pin-b")])))
  }

  @Test func unreadElsewhereRebuildsNothing() {
    var state = makeState(
      ["waiting": (.waiting, 1), "pin-waiting": (.waiting, 1), "quiet": (.idle, 0), "pin": (.idle, 0)],
      pinned: ["pin", "pin-waiting"]
    )
    state.moveNotifiedWorktreeToTop = true
    func inputs() -> SidebarStructureInputs {
      SidebarStructureInputs(state: state, sectionSort: .manual, isPinnedClosed: false)
    }
    let before = inputs()

    for name in ["waiting", "pin-waiting", "quiet"] {
      state.sidebarItems[id: id(name)]?.hasUnseenNotifications = true
      #expect(inputs() == before)
    }
    state.sidebarItems[id: id("pin")]?.hasUnseenNotifications = true
    #expect(inputs() != before)

    // Without the group for it, a pinned worktree that waits stands in Pinned.
    state.sidebarItems[id: id("pin-waiting")]?.hasUnseenNotifications = false
    state.showAtTop([.pinned, .working])
    let ungrouped = inputs()
    state.sidebarItems[id: id("pin-waiting")]?.hasUnseenNotifications = true
    #expect(inputs() != ungrouped)
  }

  @Test func theWorkingFilterShowsUnreadFirstToo() {
    var state = makeState(["work-1": (.working, 1), "work-2": (.working, 2), "pin": (.idle, 0)], pinned: ["pin"])
    state.moveNotifiedWorktreeToTop = true
    state.statusFilter = .working
    state.applyPostReduceCacheRecomputes()
    #expect(groups(state) == [.highlight(kind: .working, rowIDs: [id("work-1"), id("work-2")])])

    state.sidebarItems[id: id("work-2")]?.hasUnseenNotifications = true
    state.applyPostReduceCacheRecomputes()
    #expect(groups(state) == [.highlight(kind: .working, rowIDs: [id("work-2"), id("work-1")])])
  }

  @Test func everyWorktreeStandsInOnePlaceWhateverIsSwitchedOn() {
    typealias Kind = SidebarStructure.HighlightKind
    let kinds: [(ActivityStatus, Kind?)] = [
      (.waiting, .needsYou), (.failed, .failed), (.finished, .finished), (.working, .working), (.idle, nil),
    ]
    let names = kinds.flatMap { ["\($0.0)", "pin-\($0.0)"] }
    let state = makeState(
      [
        "waiting": (.waiting, 1), "failed": (.failed, 1), "finished": (.finished, 1), "working": (.working, 1),
        "idle": (.idle, 0), "pin-waiting": (.waiting, 2), "pin-failed": (.failed, 2),
        "pin-finished": (.finished, 2), "pin-working": (.working, 2), "pin-idle": (.idle, 0),
      ],
      pinned: names.filter { $0.hasPrefix("pin-") }
    )

    for mask in 0..<(1 << Kind.allCases.count) {
      let switchedOn = Set(Kind.allCases.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element))
      var state = state
      state.showAtTop(switchedOn)
      state.applyPostReduceCacheRecomputes()

      let shown = state.sidebarStructure.sections.flatMap(\.rowIDs)
      #expect(shown.count == names.count && Set(shown) == Set(names.map(id)), "\(switchedOn)")
      #expect(state.sidebarStructure.hotkeySlots.map(\.id) == shown, "\(switchedOn)")
      #expect(
        state.sidebarStructure.numberedRowIDs == shown.filter { $0.rawValue.contains("/pin-") }, "\(switchedOn)")
      for (status, kind) in kinds {
        let group = kind.flatMap { switchedOn.contains($0) ? $0 : nil }
        #expect(place(of: "\(status)", in: state) == group, "\(switchedOn)")
        #expect(
          place(of: "pin-\(status)", in: state) == group ?? (switchedOn.contains(.pinned) ? .pinned : nil),
          "\(switchedOn)")
      }
      // Pinned ones come first in the repository.
      let isPinned = repositoryRowIDs(state).map { $0.rawValue.contains("/pin-") }
      #expect(isPinned == isPinned.filter { $0 } + isPinned.filter { !$0 }, "\(switchedOn)")

      state.statusFilter = .working
      state.applyPostReduceCacheRecomputes()
      #expect(groups(state) == [.highlight(kind: .working, rowIDs: [id("working"), id("pin-working")])])
    }
  }

  /// The group the worktree stands in; nil in its repository.
  private func place(of name: String, in state: RepositoriesFeature.State) -> SidebarStructure.HighlightKind? {
    for case .highlight(let kind, let rowIDs) in state.sidebarStructure.sections where rowIDs.contains(id(name)) {
      return kind
    }
    return nil
  }

  @Test func finishedStandsAfterFailed() {
    var state = makeState(
      ["done-new": (.finished, 5), "done-old": (.finished, 2), "failed": (.failed, 1), "pin": (.idle, 0)],
      pinned: ["pin", "done-new"])
    #expect(place(of: "done-old", in: state) == nil)

    state.showAtTop(Set(SidebarStructure.HighlightKind.allCases))
    state.applyPostReduceCacheRecomputes()
    #expect(
      groups(state) == [
        .highlight(kind: .pinned, rowIDs: [id("pin")]),
        .highlight(kind: .failed, rowIDs: [id("failed")]),
        .highlight(kind: .finished, rowIDs: [id("done-old"), id("done-new")]),
      ])
  }

  @Test func onlyPinnedStandsAtTheTopUnlessChosen() {
    let defaults = UserDefaults.inMemory
    withDependencies {
      $0.defaultAppStorage = defaults
    } operation: {
      #expect(RepositoriesFeature.State().groupsAtTop == [.pinned])
    }
  }

  @Test func earlierChoicesStillCount() {
    let defaults = UserDefaults.inMemory
    withDependencies {
      $0.defaultAppStorage = defaults
    } operation: {
      defaults.set(true, forKey: "sidebarGroupActiveRows")
      defaults.set(false, forKey: "sidebarGroupPinnedRows")
      #expect(RepositoriesFeature.State().groupsAtTop == [.working])
    }
  }

  @Test func aStatusMovesNoRowUnlessItsGroupIsOn() {
    var state = makeState(
      ["a": (.idle, 0), "b": (.idle, 0), "pin-a": (.idle, 0), "pin-b": (.idle, 0)], pinned: ["pin-a", "pin-b"])
    state.showAtTop([.pinned])
    state.applyPostReduceCacheRecomputes()
    let quiet = state.sidebarStructure.sections

    for status in [ActivityStatus.working, .waiting, .failed, .finished, .idle] {
      for name in ["b", "pin-b"] { set(status, since: 1, on: name, in: &state) }
      state.applyPostReduceCacheRecomputes()
      #expect(state.sidebarStructure.sections == quiet, "\(status)")
    }
  }

  @Test func draggingCountsWithoutTheMainWorktree() async throws {
    let main = Worktree(
      id: "/tmp/repo", name: "main", detail: "", workingDirectory: Self.root, repositoryRootURL: Self.root)
    let others = repository(["pin-a", "pin-b", "a", "b"])
    let all = Repository(
      id: Self.repositoryID, rootURL: Self.root, name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main] + others.worktrees.elements))
    // The main worktree can be stored first in either: pinned last it goes to the top, and so it does when unpinned.
    for bucket in [SidebarBucket.pinned, .unpinned] {
      var state = RepositoriesFeature.State(reconciledRepositories: [all])
      state.isInitialLoadComplete = true
      state.showAtTop([])
      state.$sidebar.withLock { sidebar in
        sidebar.sections[Self.repositoryID] = .init()
        sidebar.insert(worktree: main.id, in: Self.repositoryID, bucket: bucket)
        for name in ["pin-a", "pin-b"] { sidebar.insert(worktree: id(name), in: Self.repositoryID, bucket: .pinned) }
        for name in ["a", "b"] { sidebar.insert(worktree: id(name), in: Self.repositoryID, bucket: .unpinned) }
      }
      #expect(state.sidebar.sections[Self.repositoryID]?.buckets[bucket]?.items.keys.first == main.id)
      state.reconcileSidebarForTesting()
      let store = TestStore(initialState: state) { RepositoriesFeature() }
      store.exhaustivity = .off

      for slot in [SidebarItemGroup.Slot.pinnedTail, .unpinnedTail] {
        let groups = store.state.sidebarStructure.sections.flatMap { section in
          if case .repository(_, let groups) = section { groups } else { [SidebarItemGroup]() }
        }
        let group = try #require(groups.first { $0.slot == slot })
        // The last one above the other.
        await store.send(try #require(group.move(IndexSet(integer: 1), to: 0, in: store.state)))
      }
      #expect(repositoryRowIDs(store.state) == [main.id, id("pin-b"), id("pin-a"), id("b"), id("a")])
    }
  }

  @Test func aSwitchAloneBuildsTheListAgain() {
    var state = makeState(["work": (.working, 1), "quiet": (.idle, 0)])
    let grouped = state.sidebarStructure
    state.showAtTop([.needsYou, .failed, .pinned])
    state.applyPostReduceCacheRecomputes()
    #expect(groups(state).isEmpty)

    state.showAtTop([.needsYou, .failed, .pinned, .working])
    state.applyPostReduceCacheRecomputes()
    #expect(state.sidebarStructure == grouped)
  }

  @Test func unreadCountsForAWorkingRowOnlyWhereItIsOrdered() {
    var state = makeState(
      ["work": (.working, 1), "pin-work": (.working, 2), "pin": (.idle, 0)], pinned: ["pin", "pin-work"])
    state.moveNotifiedWorktreeToTop = true
    state.showAtTop([.needsYou, .failed, .pinned])
    func inputs() -> SidebarStructureInputs {
      SidebarStructureInputs(state: state, sectionSort: .manual, isPinnedClosed: false)
    }
    let before = inputs()

    state.sidebarItems[id: id("work")]?.hasUnseenNotifications = true
    #expect(inputs() == before)
    state.sidebarItems[id: id("pin-work")]?.hasUnseenNotifications = true
    #expect(inputs() != before)
    state.applyPostReduceCacheRecomputes()
    #expect(groups(state) == [.highlight(kind: .pinned, rowIDs: [id("pin-work"), id("pin")])])
  }

  @Test func renamingAFilteredRowOpensPinnedWhereItStands() async {
    await withDependencies {
      $0.defaultInMemoryStorage = InMemoryStorage()
    } operation: {
      @Shared(.sidebarPinnedClosed) var isPinnedClosed
      $isPinnedClosed.withLock { $0 = true }
      var state = makeState(["pin": (.working, 1), "quiet": (.idle, 0)], pinned: ["pin"])
      state.showAtTop([.needsYou, .failed, .pinned])
      state.statusFilter = .failed
      state.applyPostReduceCacheRecomputes()
      let store = TestStore(initialState: state) { RepositoriesFeature() }
      store.exhaustivity = .off

      await store.send(.beginRename(.worktree(id("pin"), Self.repositoryID)))

      #expect(store.state.statusFilter == .all)
      #expect(!isPinnedClosed)
      #expect(!store.state.sidebarStructure.isPinnedClosed)
      #expect(store.state.sidebarStructure.isPinned(id("pin")))
    }
  }

  // MARK: - Filter.

  @Test func aFilterShowsOnlyItsMatches() async {
    let state = makeState(
      ["waiting": (.waiting, 1), "done-new": (.finished, 5), "done-old": (.finished, 2), "quiet": (.idle, 0)],
      pinned: ["done-new"]
    )
    let store = TestStore(initialState: state) { RepositoriesFeature() }

    await store.send(.setStatusFilter(.finished)) {
      $0.statusFilter = .finished
      $0.applyPostReduceCacheRecomputes(.sidebarStructure)
    }
    #expect(
      store.state.sidebarStructure.sections
        == [.highlight(kind: .finished, rowIDs: [id("done-old"), id("done-new")])])
    #expect(store.state.sidebarStructure.hotkeySlots.map(\.id) == [id("done-old"), id("done-new")])
    // The numbers on the chips stay those of the whole sidebar.
    #expect(store.state.statusCounts[.all] == 4)

    // Nothing matches: the group stays, empty, so the sidebar can say so.
    await store.send(.setStatusFilter(.failed)) {
      $0.statusFilter = .failed
      $0.applyPostReduceCacheRecomputes(.sidebarStructure)
    }
    #expect(store.state.sidebarStructure.sections == [.highlight(kind: .failed, rowIDs: [])])
  }

  // MARK: - Repositories.

  @Test func aRepositoryWithOneWorktreeIsOneLine() {
    var state = makeState(["only": (.idle, 0)])
    #expect(
      state.sidebarStructure.sections
        == [.singleWorktree(repositoryID: Self.repositoryID, rowID: id("only"))])

    // Under "Needs you" it is not listed a second time.
    set(.waiting, since: 1, on: "only", in: &state)
    state.applyPostReduceCacheRecomputes()
    #expect(state.sidebarStructure.sections == [.highlight(kind: .needsYou, rowIDs: [id("only")])])
  }

  @Test func aRepositoryKeepsItsHeadingWhenOneOfSeveralIsLeft() {
    let state = makeState(["quiet": (.idle, 0), "working": (.working, 1)])
    #expect(repositoryRowIDs(state) == [id("quiet")])
  }

  // MARK: - Counts.

  @Test func countsCoverTheRepositoryAndItsNameGroups() {
    let state = makeState([
      "main": (.idle, 0), "feature/a": (.waiting, 1), "feature/tools/b": (.working, 1),
      "feature/tools/c": (.finished, 1),
    ])
    let counts = state.statusCountsByRepositoryID[Self.repositoryID]
    #expect(counts?.all == StatusCounts([.idle, .waiting, .working, .finished]))
    #expect(counts?.byBranchPrefix["feature"] == StatusCounts([.waiting, .working, .finished]))
    #expect(counts?.byBranchPrefix["feature/tools"] == StatusCounts([.working, .finished]))
    #expect(state.statusCounts == counts?.all)
  }

  @Test func anArchivedWorktreeCountsNowhere() {
    var state = makeState(["gone": (.waiting, 1), "a": (.idle, 0), "b": (.idle, 0)])
    state.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: id("gone"), in: Self.repositoryID, bucket: .archived,
        item: .init(archivedAt: Date(timeIntervalSince1970: 0)))
    }
    state.reconcileSidebarForTesting()

    #expect(state.statusCounts[.waiting] == 0)
    #expect(state.agentOverview.items.isEmpty)
    #expect(groups(state).isEmpty)
  }

  @Test func aStatusThatMovesNothingLeavesTheListAlone() {
    var state = makeState(["a": (.idle, 0), "b": (.idle, 0)])
    let before = state.sidebarStructure
    set(.finished, since: 5, on: "a", in: &state)
    state.applyPostReduceCacheRecomputes([.sidebarStructure, .agentOverview])

    #expect(state.sidebarStructure == before)
    #expect(state.statusCounts[.finished] == 1)
  }

  // MARK: - Full computations.

  private static let notComputed = RepositoryID("/not-computed")

  /// Runs one change through the caches. Returns how many full computations it took, and expects every cache to be
  /// what a fresh one gives.
  private func computations(
    _ name: Comment,
    after invalidations: CacheInvalidations = [.sidebarStructure, .agentOverview],
    in state: inout RepositoriesFeature.State,
    _ change: (inout RepositoriesFeature.State) -> Void
  ) -> Int {
    // Only a full computation takes this mark away.
    state.sidebarStructure.reorderableRepositoryIDs.append(Self.notComputed)
    change(&state)
    state.applyCacheRecomputes(invalidations)
    let isKept = state.sidebarStructure.reorderableRepositoryIDs.last == Self.notComputed
    if isKept { state.sidebarStructure.reorderableRepositoryIDs.removeLast() }

    @Shared(.sidebarPinnedClosed) var isPinnedClosed
    @Shared(.sidebarSectionSort) var sectionSort
    let fresh = state.computeSidebarStructure(sectionSort: sectionSort, isPinnedClosed: isPinnedClosed)
    #expect(state.sidebarStructure == fresh, name)
    state.applyPostReduceCacheRecomputes(invalidations)
    return isKept ? 0 : 1
  }

  private func mixedState() -> RepositoriesFeature.State {
    makeState(
      [
        "a": (.idle, 0), "b": (.working, 1), "c": (.working, 5), "feature/d": (.idle, 0), "pin": (.idle, 0),
        "pin-2": (.idle, 0),
      ],
      pinned: ["pin", "pin-2"])
  }

  @Test func aStatusWithoutItsGroupComputesNothingAgain() {
    var state = mixedState()
    state.showAtTop([])
    state.applyPostReduceCacheRecomputes()

    for (index, status) in [ActivityStatus.finished, .waiting, .failed, .idle, .working].enumerated() {
      let count = computations("\(status)", in: &state) {
        for name in ["b", "pin"] { set(status, since: TimeInterval(index), on: name, in: &$0) }
      }
      #expect(count == 0, "\(status)")
      #expect(state.sidebarStructure.scrollMarks.count == (status.needsAttention ? 2 : 0), "\(status)")
    }
    let missing = computations("missing", in: &state) {
      for name in ["a", "b"] { $0.sidebarItems[id: id(name)]?.isMissing = true }
    }
    #expect(missing == 0)
    #expect(state.sidebarStructure.missingRowIDs[Self.repositoryID]?.count == 2)
  }

  @Test(arguments: [false, true], [false, true])
  func theKeptStructureIsWhatAFreshOneWouldBe(isNested: Bool, isPinnedClosed closed: Bool) {
    withDependencies {
      $0.defaultAppStorage = .inMemory
      $0.defaultInMemoryStorage = InMemoryStorage()
    } operation: {
      @Shared(.sidebarPinnedClosed) var isPinnedClosed
      $isPinnedClosed.withLock { $0 = closed }
      var state = mixedState()
      state.$sidebarNestWorktreesByBranch.withLock { $0 = isNested }
      state.selection = .worktree(id("a"))
      state.sidebarSelectedWorktreeIDs = [id("a"), id("b")]
      state.applyPostReduceCacheRecomputes()

      // Rows that stay where they are.
      #expect(computations("a finishes", in: &state) { set(.finished, since: 3, on: "a", in: &$0) } == 0)
      #expect(computations("a is seen", in: &state) { set(.idle, since: 4, on: "a", in: &$0) } == 0)
      #expect(computations("pin finishes", in: &state) { set(.finished, since: 4, on: "pin", in: &$0) } == 0)
      #expect(computations("b still first", in: &state) { set(.working, since: 2, on: "b", in: &$0) } == 0)
      #expect(computations("unread", in: &state) { $0.sidebarItems[id: id("a")]?.hasUnseenNotifications = true } == 0)
      // Rows that move.
      #expect(computations("b after c", in: &state) { set(.working, since: 9, on: "b", in: &$0) } == 1)
      #expect(computations("b finishes", in: &state) { set(.finished, since: 10, on: "b", in: &$0) } == 1)
      #expect(computations("pin asks", in: &state) { set(.waiting, since: 11, on: "pin", in: &$0) } == 1)
      #expect(computations("pin asks again", in: &state) { set(.waiting, since: 12, on: "pin", in: &$0) } == 0)
      #expect(computations("pin fails", in: &state) { set(.failed, since: 13, on: "pin", in: &$0) } == 1)

      // Everything else that places or names rows.
      let others: [(Comment, (inout RepositoriesFeature.State) -> Void)] = [
        ("branch", { $0.sidebarItems[id: id("a")]?.branchName = "feature/a" }),
        ("title", { $0.sidebarItems[id: id("a")]?.customTitle = "Shop" }),
        ("lifecycle", { $0.sidebarItems[id: id("a")]?.lifecycle = .archiving }),
        ("closed heading", { $0.$sidebar.withLock { $0.sections[Self.repositoryID]?.collapsed = true } }),
        ("open heading", { $0.$sidebar.withLock { $0.sections[Self.repositoryID]?.collapsed = false } }),
        ("groups", { $0.showAtTop([.pinned, .finished]) }),
        ("pinned closed or open", { _ in $isPinnedClosed.withLock { $0.toggle() } }),
        (
          "unread first",
          { state in
            state.moveNotifiedWorktreeToTop = true
            state.sidebarItems[id: id("pin-2")]?.hasUnseenNotifications = true
          }
        ),
      ]
      for (name, change) in others {
        #expect(computations(name, after: .allSidebar, in: &state, change) == 1, name)
      }
    }
  }

  @Test func aFilteredListIsComputedAgainOnlyWhenItsMatchesChange() {
    var state = mixedState()
    state.selection = .worktree(id("a"))
    state.sidebarSelectedWorktreeIDs = [id("a")]
    state.applyPostReduceCacheRecomputes()
    #expect(computations("filter", in: &state) { $0.statusFilter = .working } == 1)
    let numbered = state.sidebarStructure.numberedRowIDs
    #expect(numbered == [id("pin"), id("pin-2")])

    // The open worktree is no match, and stays open.
    #expect(computations("a finishes", in: &state) { set(.finished, since: 3, on: "a", in: &$0) } == 0)
    #expect(computations("pin asks", in: &state) { set(.waiting, since: 3, on: "pin", in: &$0) } == 0)
    #expect(state.selectedWorktreeID == id("a"))
    #expect(state.sidebarStructure.numberedRowIDs == numbered)

    // While its name is typed, a row stays although it no longer matches.
    let activity = state.sidebarItems[id: id("b")]?.activity
    #expect(
      computations("rename", in: &state) {
        $0.renaming = SidebarRenaming(
          target: .worktree(id("b"), Self.repositoryID), rowID: id("b"), name: "", placeholder: "b",
          activity: activity)
      } == 1)
    #expect(computations("b finishes", in: &state) { set(.finished, since: 6, on: "b", in: &$0) } == 0)
    #expect(state.sidebarStructure.hoistedRowIDs == [id("b"), id("c")])
    #expect(computations("renamed", in: &state) { $0.renaming = nil } == 1)
    #expect(state.sidebarStructure.hoistedRowIDs == [id("c")])
  }

  @Test func onlyAnActivityChangeLooksAtTheGroupsAndOnce() {
    var state = mixedState()
    // Whoever compares the groups with these sees a difference and builds the structure again.
    state.sidebarStructure.sections = []
    state.sidebarItems[id: id("b")]?.hasUnseenNotifications = true
    state.sidebarItems[id: id("b")]?.addedLines = 7
    state.applyCacheRecomputes([.sidebarStructure, .agentOverview])
    #expect(state.sidebarStructure.sections.isEmpty)

    set(.finished, since: 6, on: "b", in: &state)
    state.applyCacheRecomputes([.sidebarStructure, .agentOverview])
    #expect(groups(state).last == .highlight(kind: .working, rowIDs: [id("c")]))

    // The full computation takes the groups it is given instead of working them out a second time.
    let given = state.computeSidebarStructure(hoists: [.init(kind: .working, rowIDs: [id("a")])])
    #expect(given.sections.first == .highlight(kind: .working, rowIDs: [id("a")]))
  }

  @Test(arguments: [false, true])
  func openingAnotherWorktreeComputesNothingAgain(byClickInTheList isClick: Bool) async {
    var state = mixedState()
    state.selection = .worktree(id("a"))
    state.sidebarSelectedWorktreeIDs = [id("a")]
    state.applyPostReduceCacheRecomputes()
    state.sidebarStructure.reorderableRepositoryIDs.append(Self.notComputed)
    let store = TestStore(initialState: state) { RepositoriesFeature() }
    store.exhaustivity = .off

    await store.send(
      isClick
        ? .selectionChanged([.worktree(id("c"))], focusTerminal: true)
        : .selectWorktree(id("c"), focusTerminal: true))
    await store.skipReceivedActions()
    // What the app stores when the selection changes.
    state.$sidebar.withLock { $0.focusedWorktreeID = id("c") }
    await store.send(.consumeTerminalFocus(id("c")))
    await store.skipReceivedActions()
    // The first tick of the opened terminal finds nothing left to do either.
    let projection = WorktreeRowProjection(
      surfaceIDs: [UUID()], isProgressBusy: false, hasUnseenNotifications: false, notifications: [])
    await store.send(.sidebarItems(.element(id: id("c"), action: .terminalProjectionChanged(projection))))
    await store.skipReceivedActions()

    #expect(store.state.selectedWorktreeID == id("c"))
    #expect(store.state.sidebar.focusedWorktreeID == id("c"))
    #expect(store.state.selectedWorktreeSlice?.id == id("c"))
    #expect(store.state.sidebarSelectionSlice.rows.map(\.id) == [id("c")])
    #expect(store.state.sidebarItems[id: id("c")]?.shouldFocusTerminal == false)
    #expect(store.state.sidebarStructure.reorderableRepositoryIDs.last == Self.notComputed)
  }

  // MARK: - One worktree.

  @Test func aWorktreeShowsItsLifecycleItsFolderAndItsPrograms() {
    let start = Date(timeIntervalSince1970: 7)
    var row = makeState(["a": (.idle, 3)]).sidebarItems[0]
    #expect(row.activity == ActivityState(.idle, since: Date(timeIntervalSince1970: 3)))

    row.isProgressBusy = true
    row.programSince = start
    #expect(row.activity == ActivityState(.working, since: start))

    row.isMissing = true
    #expect(row.activity.status == .missing)

    let lifecycles: [(SidebarItemFeature.State.Lifecycle, ActivityStatus)] = [
      (.pending, .creating), (.archiving, .archiving), (.deletingScript, .deleting), (.deleting, .deleting),
    ]
    for (lifecycle, status) in lifecycles {
      row.lifecycle = lifecycle
      #expect(row.activity.status == status)
    }
  }
}
