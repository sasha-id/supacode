import Foundation
import IdentifiedCollections
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct SelectionBarContentTests {
  private static let root = "/tmp/repo"

  /// `main`, `a`, `b` and the folder `recipes`; `names` are selected.
  private func content(
    _ names: Set<String>, pinned: Set<String> = [], waiting: Set<String> = []
  ) -> SelectionBarContent {
    let rootURL = URL(fileURLWithPath: Self.root)
    let worktrees = ["main", "a", "b"].map { name in
      let path = name == "main" ? Self.root : "\(Self.root)/\(name)"
      return Worktree(
        id: WorktreeID(path), name: name, detail: "", workingDirectory: URL(fileURLWithPath: path),
        repositoryRootURL: rootURL)
    }
    let repository = Repository(
      id: RepositoryID(Self.root), rootURL: rootURL, name: "repo",
      worktrees: IdentifiedArray(uniqueElements: worktrees))
    let folderURL = URL(fileURLWithPath: "/tmp/recipes")
    let folder = Worktree(
      id: Repository.folderWorktreeID(for: folderURL), kind: .folder, name: "recipes", detail: "",
      workingDirectory: folderURL, repositoryRootURL: folderURL)
    let folderRepository = Repository(
      id: RepositoryID("/tmp/recipes"), rootURL: folderURL, name: "recipes",
      worktrees: IdentifiedArray(uniqueElements: [folder]), isGitRepository: false)
    var state = RepositoriesFeature.State(reconciledRepositories: [repository, folderRepository])
    state.isInitialLoadComplete = true
    state.reconcileSidebarForTesting()
    for row in state.sidebarItems where pinned.contains(row.name) {
      state.sidebarItems[id: row.id]?.isPinned = true
    }
    state.sidebarSelectedWorktreeIDs = Set(state.sidebarItems.filter { names.contains($0.name) }.map(\.id))
    let nameByID = Dictionary(uniqueKeysWithValues: state.sidebarItems.map { ($0.id, $0.name) })
    return SelectionBarContent(
      state.computeSidebarSelectionSlice(),
      status: { waiting.contains(nameByID[$0] ?? "") ? .waiting : .idle },
      repositoryName: { _ in "repo" })
  }

  @Test func quietWorktrees() {
    let content = content(["a", "b"])
    #expect(content.count == 2)
    #expect(content.note == nil)
    #expect(content.pinTargets.count == 2)
    #expect(!content.isUnpin)
    #expect(content.archiveTargets.count == 2)
    #expect(!content.archiveAsks)
    #expect(content.deleteTargets.count == 2)
    #expect(!content.removesFolders)
  }

  @Test func archiveAsksWhenOneWaits() {
    #expect(content(["a", "b"], waiting: ["b"]).archiveAsks)
  }

  @Test func pinsTheRestUntilAllArePinned() {
    let mixed = content(["a", "b"], pinned: ["a"])
    #expect(!mixed.isUnpin)
    #expect(mixed.pinTargets == ["/tmp/repo/b"])
    let all = content(["a", "b"], pinned: ["a", "b"])
    #expect(all.isUnpin)
    #expect(all.pinTargets.count == 2)
  }

  @Test func theMainWorktreeStays() {
    let content = content(["main", "a"])
    #expect(content.note == "repo / main stays, it is the main worktree.")
    #expect(content.archiveTargets.map(\.worktreeID) == ["/tmp/repo/a"])
    #expect(content.deleteTargets.map(\.worktreeID) == ["/tmp/repo/a"])
  }

  @Test func onlyTheMainWorktree() {
    let content = content(["main"])
    #expect(content.note == "Main worktrees cannot be archived or deleted.")
    #expect(content.pinTargets.isEmpty)
    #expect(content.archiveTargets.isEmpty)
  }

  @Test func aFolderAmongWorktreesIsNotDeleted() {
    let content = content(["a", "b", "recipes"])
    #expect(content.note == "The folder recipes can only be removed from the list.")
    #expect(content.deleteTargets.count == 2)
    #expect(!content.removesFolders)
  }
}
