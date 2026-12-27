import AppKit
import ComposableArchitecture
import Foundation
import IdentifiedCollections
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

/// Clicks and arrow keys in "Pinned", which stands above the list and shares one selection with it.
@MainActor
struct SidebarPinnedSelectionTests {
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

  // MARK: - Clicks.

  @Test func everyClickInPinnedClearsTheMarksOfTheList() {
    for modifiers: NSEvent.ModifierFlags in [[], .command, .shift] {
      var selection = SidebarPinnedSelection()
      let next = selection.click(pinned[1], modifiers: modifiers, selected: rows("a", "b"), in: pinned)
      #expect(next == rows("p2"))
    }
  }

  @Test func commandClickMarksAndUnmarksButKeepsTheLast() {
    var selection = SidebarPinnedSelection()
    #expect(selection.click(pinned[0], modifiers: .command, selected: rows("p3"), in: pinned) == rows("p1", "p3"))
    #expect(selection.click(pinned[2], modifiers: .command, selected: rows("p1", "p3"), in: pinned) == rows("p1"))
    #expect(selection.click(pinned[0], modifiers: .command, selected: rows("p1"), in: pinned) == rows("p1"))
  }

  @Test func shiftClickMarksFromTheLastPlainClick() {
    var selection = SidebarPinnedSelection()
    #expect(selection.click(pinned[1], modifiers: [], selected: rows("a"), in: pinned) == rows("p2"))
    let down = selection.click(pinned[3], modifiers: .shift, selected: rows("p2"), in: pinned)
    #expect(down == rows("p2", "p3", "p4"))
    #expect(selection.click(pinned[0], modifiers: .shift, selected: down, in: pinned) == rows("p1", "p2"))
  }

  // MARK: - Arrow keys.

  @Test func arrowsCrossBetweenPinnedAndTheList() {
    var selection = SidebarPinnedSelection()
    let structure = structure()
    #expect(selection.arrow(isUp: false, extends: false, selected: rows("p3"), in: structure) == rows("p4"))
    #expect(selection.arrow(isUp: false, extends: false, selected: rows("p4"), in: structure) == rows("a"))
    #expect(selection.arrow(isUp: true, extends: false, selected: rows("a"), in: structure) == rows("p4"))
    #expect(selection.arrow(isUp: true, extends: false, selected: rows("p4"), in: structure) == rows("p3"))
    // At the very top nothing moves.
    #expect(selection.arrow(isUp: true, extends: false, selected: rows("p1"), in: structure) == rows("p1"))
  }

  @Test func theListKeepsItsOwnArrows() {
    var selection = SidebarPinnedSelection()
    let structure = structure()
    #expect(selection.arrow(isUp: false, extends: false, selected: rows("a"), in: structure) == nil)
    #expect(selection.arrow(isUp: true, extends: false, selected: rows("b"), in: structure) == nil)
    // Marking several stays in one area.
    #expect(selection.arrow(isUp: true, extends: true, selected: rows("a"), in: structure) == nil)
    #expect(selection.arrow(isUp: true, extends: false, selected: rows("a", "b"), in: structure) == nil)
    #expect(selection.arrow(isUp: true, extends: false, selected: [], in: structure) == nil)
  }

  @Test func shiftArrowsGrowAndShrinkWithinPinned() {
    var selection = SidebarPinnedSelection()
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

    var selection = SidebarPinnedSelection()
    let down = selection.arrow(isUp: false, extends: false, selected: rows("p4"), in: structure(list: [broken]))
    #expect(down == [.failedRepository("/tmp/broken")])
    #expect(
      selection.arrow(isUp: true, extends: false, selected: down ?? [], in: structure(list: [broken])) == rows("p4"))
  }

  @Test func closedPinnedRowsAreNoTargetOfArrows() {
    var selection = SidebarPinnedSelection()
    let closed = structure(isPinnedClosed: true)
    // The keyboard is in "Pinned" only while the open worktree is one of these, else in the list.
    #expect(structure().openPinnedRowIDs == pinned)
    #expect(closed.openPinnedRowIDs.isEmpty)
    #expect(closed.isPinned(pinned[0]))
    #expect(selection.arrow(isUp: true, extends: false, selected: rows("a"), in: closed) == nil)
    #expect(selection.arrow(isUp: false, extends: false, selected: rows("p1"), in: closed) == nil)
  }

  // MARK: - What the marks do.

  @Test func onlyMarkedRowsAreArchivedAndDeleted() async {
    let root = URL(fileURLWithPath: "/tmp/repo")
    let names = ["p1", "p2", "a", "b"]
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
    var selection = SidebarPinnedSelection()
    func click(_ index: Int, _ modifiers: NSEvent.ModifierFlags) -> Set<SidebarSelection> {
      selection.click(
        pinned[index], modifiers: modifiers, selected: store.state.sidebarSelections,
        in: store.state.sidebarStructure.pinnedRowIDs)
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
