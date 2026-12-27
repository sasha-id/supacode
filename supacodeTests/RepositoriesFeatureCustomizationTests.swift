import ComposableArchitecture
import Foundation
import IdentifiedCollections
import OrderedCollections
import SupacodeSettingsShared
import SwiftUI
import Testing

@testable import supacode

@MainActor
struct RepositoriesFeatureCustomizationTests {
  private let repoID: RepositoryID = "/tmp/customize-repo"

  private func makeInitialState(
    isGitRepository: Bool = true,
  ) -> RepositoriesFeature.State {
    let worktree = Worktree(
      id: WorktreeID("\(repoID)/main"),
      name: "main",
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: repoID.rawValue),
      repositoryRootURL: URL(fileURLWithPath: repoID.rawValue),
    )
    let repository = Repository(
      id: repoID,
      rootURL: URL(fileURLWithPath: repoID.rawValue),
      name: "customize-repo",
      worktrees: IdentifiedArray(uniqueElements: [worktree]),
      isGitRepository: isGitRepository,
    )
    var state = RepositoriesFeature.State()
    state.repositories = IdentifiedArray(uniqueElements: [repository])
    state.repositoryRoots = [repository.rootURL]
    // Production seeds every cache on the roster load; without this the state
    // under test starts stale (an empty open-action map, a placeholder structure)
    // for a non-empty roster.
    state.applyCacheRecomputes(.all)
    return state
  }

  @Test func aRepositoryIsRenamedInPlace() async {
    var initial = makeInitialState()
    initial.$sidebar.withLock { $0.sections[self.repoID] = .init(title: "Pretty", color: .blue) }
    initial.reconcileSidebarForTesting()
    let store = TestStore(initialState: initial) { RepositoriesFeature() }
    store.exhaustivity = .off

    await store.send(.beginRename(.repository(repoID)))
    #expect(store.state.renaming?.name == "Pretty")
    #expect(store.state.renaming?.placeholder == "customize-repo")
    // Its one row stands for the repository.
    #expect(store.state.renaming?.rowID == WorktreeID("\(repoID)/main"))

    await store.send(.commitRename("Renamed", for: .repository(repoID)))
    #expect(store.state.renaming == nil)
    #expect(store.state.sidebar.sections[repoID]?.title == "Renamed")
    #expect(store.state.sidebar.sections[repoID]?.color == .blue)
    #expect(store.state.sidebarStructure.headingByID[repoID]?.name == "Renamed")

    // The name it has anyway is no title.
    await store.send(.commitRename("customize-repo", for: .repository(repoID)))
    #expect(store.state.sidebar.sections[repoID]?.title == nil)
  }

  @Test func aRepositoryGetsItsColour() async {
    let store = TestStore(initialState: makeInitialState()) { RepositoriesFeature() }
    store.exhaustivity = .off

    await store.send(.setColor(.red, worktrees: [], repositoryID: repoID))
    #expect(store.state.sidebar.sections[repoID]?.color == .red)
    await store.send(.setColor(nil, worktrees: [], repositoryID: repoID))
    #expect(store.state.sidebar.sections[repoID]?.color == nil)
  }

  @Test func aFolderIsRenamedAsItsRow() async {
    // The section title of a folder is shown nowhere.
    let store = TestStore(initialState: makeInitialState(isGitRepository: false)) { RepositoriesFeature() }

    await store.send(.beginRename(.repository(repoID)))
  }

  @Test func explicitRemovalDropsCustomizationFromSidebar() async {
    // `preserveOrphanSections` keeps customized tombstones across
    // transient drops (filesystem flutter), but an explicit "Remove
    // Repository" must purge `sidebar.sections[id]` so re-adding the
    // same path doesn't silently restore the user's old title /
    // color.
    var initial = makeInitialState()
    initial.$sidebar.withLock { sidebar in
      sidebar.sections[self.repoID] = .init(
        title: "Pretty",
        color: .blue,
      )
    }
    let store = TestStore(initialState: initial) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.saveRoots = { _ in }
      $0.repositoryPersistence.pruneRepositoryConfigs = { _ in }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.repositoriesRemoved([repoID], selectionWasRemoved: false))
    await store.skipReceivedActions()

    #expect(store.state.sidebar.sections[repoID] == nil)
  }

}
