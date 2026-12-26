import ComposableArchitecture
import Foundation
import IdentifiedCollections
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
        .highlight(kind: .needsYou, rowIDs: [id("wait-old"), id("wait-new")]),
        .highlight(kind: .failed, rowIDs: [id("failed")]),
        .highlight(kind: .pinned, rowIDs: [id("pin")]),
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

  @Test func switchedOffTheyStayInTheirNormalPlace() {
    var state = makeState(
      ["waiting": (.waiting, 1), "failed": (.failed, 1), "pin": (.waiting, 1), "working": (.working, 1)],
      pinned: ["pin"]
    )
    state.showAgentsThatNeedYouAtTop = false
    state.applyPostReduceCacheRecomputes()

    #expect(
      groups(state) == [
        .highlight(kind: .pinned, rowIDs: [id("pin")]),
        .highlight(kind: .working, rowIDs: [id("working")]),
      ]
    )
    #expect(Set(repositoryRowIDs(state)) == [id("waiting"), id("failed")])
    #expect(state.statusCounts[.waiting] == 2)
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
