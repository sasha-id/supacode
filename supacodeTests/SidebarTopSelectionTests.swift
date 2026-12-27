import AppKit
import ComposableArchitecture
import Foundation
import IdentifiedCollections
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

/// Clicks, arrow keys and the keyboard above the list, which shares one selection with it.
@MainActor
struct SidebarTopSelectionTests {
  private static let repositoryID = RepositoryID("/tmp/repo")
  private let pinned = ["p1", "p2", "p3", "p4"].map { WorktreeID("/tmp/repo/\($0)") }

  private func rows(_ names: String...) -> Set<SidebarSelection> {
    Set(names.map { .worktree(WorktreeID("/tmp/repo/\($0)")) })
  }

  private func structure(
    list: [SidebarStructure.Section]? = nil, isExpanded: Bool = true, isPinnedClosed: Bool = false
  ) -> SidebarStructure {
    let repository = SidebarStructure.Section.repository(
      repositoryID: Self.repositoryID,
      groups: [
        SidebarItemGroup(
          slot: .unpinnedTail, repositoryID: Self.repositoryID, rowIDs: ["/tmp/repo/a", "/tmp/repo/b"])
      ])
    var structure = SidebarStructure.empty
    structure.sections = [.highlight(kind: .pinned, rowIDs: pinned)] + (list ?? [repository])
    structure.headingByID = [
      Self.repositoryID: SidebarRepositoryHeading(name: "repo", color: nil, hostInfo: nil, isExpanded: isExpanded)
    ]
    structure.isPinnedClosed = isPinnedClosed
    return structure
  }

  private func makeState(_ names: [String]) -> RepositoriesFeature.State {
    let root = URL(fileURLWithPath: "/tmp/repo")
    let worktrees = names.map { name in
      Worktree(
        id: WorktreeID("/tmp/repo/\(name)"), name: name, detail: "",
        workingDirectory: root.appending(path: name), repositoryRootURL: root)
    }
    var state = RepositoriesFeature.State(reconciledRepositories: [
      Repository(
        id: Self.repositoryID, rootURL: root, name: "repo", worktrees: IdentifiedArray(uniqueElements: worktrees))
    ])
    state.isInitialLoadComplete = true
    return state
  }

  // MARK: - Clicks.

  @Test func everyClickAboveTheListClearsItsMarks() {
    for modifiers: NSEvent.ModifierFlags in [[], .command, .shift] {
      var selection = SidebarTopSelection()
      let next = selection.click(pinned[1], modifiers: modifiers, selected: rows("a", "b"), in: pinned)
      #expect(next == rows("p2"))
    }
  }

  @Test func commandClickMarksAndUnmarksButKeepsTheLast() {
    var selection = SidebarTopSelection()
    #expect(selection.click(pinned[0], modifiers: .command, selected: rows("p3"), in: pinned) == rows("p1", "p3"))
    #expect(selection.click(pinned[2], modifiers: .command, selected: rows("p1", "p3"), in: pinned) == rows("p1"))
    #expect(selection.click(pinned[0], modifiers: .command, selected: rows("p1"), in: pinned) == rows("p1"))
  }

  @Test func shiftClickMarksFromTheLastPlainClick() {
    var selection = SidebarTopSelection()
    #expect(selection.click(pinned[1], modifiers: [], selected: rows("a"), in: pinned) == rows("p2"))
    let down = selection.click(pinned[3], modifiers: .shift, selected: rows("p2"), in: pinned)
    #expect(down == rows("p2", "p3", "p4"))
    #expect(selection.click(pinned[0], modifiers: .shift, selected: down, in: pinned) == rows("p1", "p2"))
  }

  // MARK: - Arrow keys.

  @Test func arrowsCrossBetweenBothAreas() {
    var selection = SidebarTopSelection()
    let structure = structure()
    #expect(selection.arrow(isUp: false, extends: false, selected: rows("p3"), in: structure) == rows("p4"))
    #expect(selection.arrow(isUp: false, extends: false, selected: rows("p4"), in: structure) == rows("a"))
    #expect(selection.arrow(isUp: true, extends: false, selected: rows("a"), in: structure) == rows("p4"))
    #expect(selection.arrow(isUp: true, extends: false, selected: rows("p4"), in: structure) == rows("p3"))
    // At the very top nothing moves.
    #expect(selection.arrow(isUp: true, extends: false, selected: rows("p1"), in: structure) == rows("p1"))
  }

  @Test func theListKeepsItsOwnArrows() {
    var selection = SidebarTopSelection()
    let structure = structure()
    #expect(selection.arrow(isUp: false, extends: false, selected: rows("a"), in: structure) == nil)
    #expect(selection.arrow(isUp: true, extends: false, selected: rows("b"), in: structure) == nil)
    // Marking several stays in one area.
    #expect(selection.arrow(isUp: true, extends: true, selected: rows("a"), in: structure) == nil)
    #expect(selection.arrow(isUp: true, extends: false, selected: rows("a", "b"), in: structure) == nil)
    #expect(selection.arrow(isUp: true, extends: false, selected: [], in: structure) == nil)
  }

  @Test func shiftArrowsGrowAndShrinkAboveTheList() {
    var selection = SidebarTopSelection()
    let structure = structure()
    var marked = selection.click(pinned[1], modifiers: [], selected: [], in: pinned)
    let steps: [(isUp: Bool, expected: Set<SidebarSelection>)] = [
      (false, rows("p2", "p3")), (false, rows("p2", "p3", "p4")), (false, rows("p2", "p3", "p4")),
      (true, rows("p2", "p3")), (true, rows("p2")), (true, rows("p1", "p2")),
    ]
    for step in steps {
      marked = selection.arrow(isUp: step.isUp, extends: true, selected: marked, in: structure) ?? []
      #expect(marked == step.expected)
    }
  }

  @Test func theFirstRowOfTheListIsWhatCanBeSelectedThere() {
    let broken = SidebarStructure.Section.failedRepository(
      repositoryID: "/tmp/broken", rootURL: URL(fileURLWithPath: "/tmp/broken"), customTitle: nil, color: nil,
      isRemote: false)
    let blocked = SidebarStructure.Section.environmentBlockedRepository(
      repositoryID: "/tmp/blocked", rootURL: URL(fileURLWithPath: "/tmp/blocked"), customTitle: nil, color: nil)
    #expect(structure().firstListRow == .worktree("/tmp/repo/a"))
    #expect(structure(isExpanded: false).firstListRow == nil)
    #expect(structure(list: [blocked, broken]).firstListRow == .failedRepository("/tmp/broken"))

    var selection = SidebarTopSelection()
    let down = selection.arrow(isUp: false, extends: false, selected: rows("p4"), in: structure(list: [broken]))
    #expect(down == [.failedRepository("/tmp/broken")])
    #expect(
      selection.arrow(isUp: true, extends: false, selected: down ?? [], in: structure(list: [broken])) == rows("p4"))
  }

  @Test func closedPinnedRowsAreNoTargetOfArrows() {
    var selection = SidebarTopSelection()
    let closed = structure(isPinnedClosed: true)
    // The keyboard is above the list only while the open worktree is one of these.
    #expect(structure().openTopRowIDs == pinned)
    #expect(closed.openTopRowIDs.isEmpty)
    #expect(closed.isPinned(pinned[0]))
    #expect(selection.arrow(isUp: true, extends: false, selected: rows("a"), in: closed) == nil)
    #expect(selection.arrow(isUp: false, extends: false, selected: rows("p1"), in: closed) == nil)
  }

  @Test func arrowsWalkAllGroupsAsOne() {
    var selection = SidebarTopSelection()
    var structure = structure()
    structure.sections.insert(.highlight(kind: .working, rowIDs: ["/tmp/repo/w"]), at: 1)
    #expect(selection.arrow(isUp: false, extends: false, selected: rows("p4"), in: structure) == rows("w"))
    #expect(selection.arrow(isUp: false, extends: false, selected: rows("w"), in: structure) == rows("a"))
    #expect(selection.arrow(isUp: true, extends: false, selected: rows("a"), in: structure) == rows("w"))
    #expect(selection.arrow(isUp: true, extends: true, selected: rows("w"), in: structure) == rows("p4", "w"))
    // A closed "Pinned" takes only its own rows away.
    structure.isPinnedClosed = true
    #expect(structure.openTopRowIDs == ["/tmp/repo/w"])
    #expect(selection.arrow(isUp: true, extends: false, selected: rows("w"), in: structure) == rows("w"))
    // A filter has no groups above its matches.
    structure.isFiltered = true
    #expect(structure.topRowIDs.isEmpty)
    #expect(structure.listSections == structure.sections)
  }

  // MARK: - A status moves the open worktree.

  @Test func theTerminalKeepsTheKeyboardWhenTheOpenWorktreeMoves() {
    for area in [SidebarArea.top, .list] {
      for isRenaming in [false, true] {
        #expect(SidebarArea.focus(from: nil, openWorktreeIn: area, isRenaming: isRenaming) == nil)
      }
    }
  }

  @Test func theKeyboardFollowsTheOpenWorktreeWithinTheSidebar() {
    #expect(SidebarArea.focus(from: .list, openWorktreeIn: .top, isRenaming: false) == .top)
    #expect(SidebarArea.focus(from: .top, openWorktreeIn: .list, isRenaming: false) == .list)
    // Not away from a name that is being typed.
    #expect(SidebarArea.focus(from: .list, openWorktreeIn: .top, isRenaming: true) == .list)
  }

  @Test func aStatusMovesTheOpenWorktreeAndNothingElse() async {
    let open = WorktreeID("/tmp/repo/a")
    var state = makeState(["a", "b"])
    state.showAtTop([.working])
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) { RepositoriesFeature() }
    store.exhaustivity = .off
    await store.send(.selectionChanged(rows("a")))
    let working = AgentStatus(agent: .claude, surfaceID: UUID(), state: ActivityState(.working, since: .distantPast))

    for (statuses, top) in [([working], [open]), ([], [])] {
      var snapshot = AgentPresenceFeature.RowSnapshot()
      snapshot.statuses = statuses
      await store.send(.sidebarItems(.element(id: open, action: .agentSnapshotChanged(snapshot))))
      #expect(store.state.sidebarStructure.openTopRowIDs == top)
      #expect(store.state.selection == .worktree(open))
      #expect(store.state.sidebarSelections == rows("a"))
      #expect(!store.state.shouldFocusTerminal(for: open))
      #expect(store.state.pendingSidebarReveal == nil)
    }
  }

  // MARK: - What the marks do.

  @Test func onlyMarkedRowsAreArchivedAndDeleted() async {
    var state = makeState(["p1", "p2", "a", "b"])
    state.$sidebar.withLock { sidebar in
      for id in pinned.prefix(2) { sidebar.pin(worktree: id, in: Self.repositoryID) }
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) { RepositoriesFeature() }
    store.exhaustivity = .off
    func expectTargets(_ expected: Set<SidebarSelection>) {
      #expect(store.state.sidebarSelections == expected)
      let slice = store.state.sidebarSelectionSlice
      #expect(Set(slice.archiveTargets.map { .worktree($0.worktreeID) }) == expected)
      #expect(Set(slice.deleteTargets.map { .worktree($0.worktreeID) }) == expected)
    }
    var selection = SidebarTopSelection()
    func click(_ index: Int, _ modifiers: NSEvent.ModifierFlags) -> Set<SidebarSelection> {
      selection.click(
        pinned[index], modifiers: modifiers, selected: store.state.sidebarSelections,
        in: store.state.sidebarStructure.openTopRowIDs)
    }

    await store.send(.selectionChanged(rows("a")))
    await store.send(.selectionChanged(rows("a", "b")))
    expectTargets(rows("a", "b"))
    await store.send(.selectionChanged(click(0, .command)))
    expectTargets(rows("p1"))
    await store.send(.selectionChanged(click(1, .shift)))
    expectTargets(rows("p1", "p2"))
    // What the list reports has only its own rows.
    await store.send(.selectionChanged(rows("b")))
    expectTargets(rows("b"))
  }
}
