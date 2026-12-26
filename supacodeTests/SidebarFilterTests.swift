import ComposableArchitecture
import Foundation
import IdentifiedCollections
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

/// The bar above the sidebar and the filter line below it.
@MainActor
struct SidebarFilterTests {
  @Test func filterIsNotSaved() async {
    let store = TestStore(initialState: RepositoriesFeature.State()) { RepositoriesFeature() }
    store.exhaustivity = .off

    await store.send(.setStatusFilter(.finished))
    #expect(store.state.statusFilter == .finished)
    #expect(RepositoriesFeature.State().statusFilter == .all)
  }

  @Test func oneButtonOfTheBarIsOn() {
    var state = RepositoriesFeature.State()
    #expect(SidebarSection(state) == .worktrees)

    state.selection = .archivedWorktrees
    #expect(SidebarSection(state) == .archive)

    // The notifications cover the list, also when it was opened from the archive.
    state.sidebarPane = .notifications
    #expect(SidebarSection(state) == .notifications)
  }

  @Test func theWayBackFromTheArchiveSkipsWhatIsGone() {
    let root = URL(fileURLWithPath: "/tmp/repo")
    func worktree(_ name: String) -> Worktree {
      Worktree(
        id: WorktreeID("/tmp/repo/\(name)"), name: name, detail: "",
        workingDirectory: root.appending(path: name), repositoryRootURL: root)
    }
    let repository = Repository(
      id: RepositoryID("/tmp/repo"), rootURL: root, name: "repo",
      worktrees: [worktree("saved"), worktree("recent"), worktree("archived")])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.selection = .archivedWorktrees
    state.$sidebar.withLock {
      $0.insert(
        worktree: worktree("archived").id, in: repository.id, bucket: .archived,
        item: .init(archivedAt: Date(timeIntervalSince1970: 0)))
      $0.focusedWorktreeID = worktree("saved").id
    }
    // After a restart nothing is recent yet.
    #expect(SidebarSection.lastWorktreeID(in: state) == worktree("saved").id)

    state.$sidebar.withLock { $0.focusedWorktreeID = worktree("archived").id }
    state.worktreeMRU = [worktree("archived").id, "/tmp/repo/deleted", worktree("recent").id]
    #expect(SidebarSection.lastWorktreeID(in: state) == worktree("recent").id)
  }
}
