import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import OrderedCollections
import Sharing
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
@Suite(.dependency(\.date, .constant(Date(timeIntervalSince1970: 1_000))))
struct RepositoryRetryTests {
  private static let now = Date(timeIntervalSince1970: 1_000)
  private let rootA = "/tmp/retry-a"
  private let rootB = "/tmp/retry-b"
  private let remote = TestRemoteRepo(host: RemoteHost(alias: "gpu-lab"), remotePath: "/srv/tile-server")

  private func failedState() -> RepositoriesFeature.State {
    var state = RepositoriesFeature.State()
    state.isInitialLoadComplete = true
    state.repositoryRoots = [URL(fileURLWithPath: rootA), URL(fileURLWithPath: rootB)]
    state.loadFailuresByID = [
      RepositoryID(rootA): "Folder not found\nIt used to be at \(rootA)",
      RepositoryID(rootB): "Folder not found",
    ]
    return state
  }

  private func unreachableState() -> RepositoriesFeature.State {
    var state = RepositoriesFeature.State()
    state.isInitialLoadComplete = true
    state.repositories = [RepositoriesFeature.remotePlaceholderRepository(config: remote, repoID: remote.id)]
    state.loadFailuresByID = [remote.id: "Can’t reach gpu-lab\nThe computer did not answer."]
    return state
  }

  @Test func retryChecksOnlyThisOne() async {
    let checked = LockIsolated<[String]>([])
    let store = TestStore(initialState: failedState()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.rootDirectoryExists = { url in
        checked.withValue { $0.append(url.lastPathComponent) }
        return true
      }
      $0.gitClient.isGitRepository = { _ in false }
    }
    store.exhaustivity = .off
    let id = RepositoryID(rootA)

    await store.send(.retryRepository(id))
    #expect(store.state.problem(of: id).isRetrying)
    #expect(!store.state.problem(of: RepositoryID(rootB)).isRetrying)
    await store.receive(\.remoteRepositoryResolved)
    await store.finish()

    #expect(checked.value == ["retry-a"])
    #expect(store.state.repositories.map(\.id) == [id])
    #expect(store.state.loadFailuresByID[id] == nil)
    #expect(store.state.loadFailuresByID[RepositoryID(rootB)] != nil)
  }

  @Test func stillFailingSaysJustNow() async {
    var state = failedState()
    let id = RepositoryID(rootA)
    state.selection = .failedRepository(id)
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.rootDirectoryExists = { _ in false }
    }
    store.exhaustivity = .off

    await store.send(.retryRepository(id))
    await store.receive(\.localRetryFailed)

    let problem = store.state.problem(of: id)
    #expect(problem.line(now: Self.now) == "Folder not found, tried just now")
    #expect(problem.line(now: Self.now.addingTimeInterval(60)) == "Folder not found")
    #expect(problem.detail?.contains(rootA) == true)
    #expect(!problem.isRetrying)
    #expect(store.state.selection == .failedRepository(id))
  }

  @Test func aFullLoadMeanwhileWins() async {
    let id = RepositoryID(rootA)
    var state = failedState()
    state.retryingRepositoryIDs = [id]
    state.applyLoadFailures([])
    let store = TestStore(initialState: state) { RepositoriesFeature() }

    await store.send(.localRetryFailed(id, message: "Folder not found"))

    #expect(store.state.loadFailuresByID.isEmpty)
  }

  @Test func theRefreshKeepsTheLastAnswerOfARemote() {
    var state = unreachableState()
    state.resolvingRemoteRepositoryIDs = [remote.id]

    state.applyLoadFailures([])

    #expect(state.problem(of: remote.id).reason == "Can’t reach gpu-lab")
    #expect(!state.problem(of: remote.id).isRetrying)

    state.retryingRepositoryIDs = [remote.id]
    #expect(state.problem(of: remote.id).reason == "Connecting to gpu-lab")
  }

  @Test func removeUnreachableRemote() async {
    let storage = SettingsTestStorage()
    await withDependencies {
      $0.settingsFileStorage = storage.storage
      $0.settingsFileURL = URL(fileURLWithPath: "/tmp/supacode-retry-\(UUID().uuidString).json")
    } operation: {
      @Shared(.settingsFile) var settingsFile
      $settingsFile.withLock { $0.remoteRepositoryRoots = [remote.id.rawValue] }
      var state = unreachableState()
      state.$sidebar.withLock { $0.sections[remote.id, default: .init()].title = "Tiles" }
      state.selection = .failedRepository(remote.id)
      let store = TestStore(initialState: state) {
        RepositoriesFeature()
      } withDependencies: {
        $0.repositoryPersistence.loadRoots = { [] }
      }
      store.exhaustivity = .off

      await store.send(.requestRemoveFailedRepository(remote.id))
      #expect(store.state.alert?.title == TextState("Remove Tiles from Supacode?"))
      await store.send(.alert(.presented(.confirmRemoveFailedRepository(remote.id))))
      await store.receive(\.repositoriesLoaded)
      await store.finish()

      #expect(settingsFile.remoteRepositoryRoots.isEmpty)
      #expect(store.state.repositories.isEmpty)
      #expect(store.state.loadFailuresByID.isEmpty)
      #expect(store.state.sidebar.sections[remote.id] == nil)
      #expect(store.state.selection == nil)
    }
  }

  @Test func gitRetryWithoutRestart() async {
    let id = RepositoryID(rootA)
    let main = Worktree(
      id: WorktreeID(rootA), name: "main", detail: "", workingDirectory: URL(fileURLWithPath: rootA),
      repositoryRootURL: URL(fileURLWithPath: rootA))
    var state = RepositoriesFeature.State()
    state.isInitialLoadComplete = true
    state.repositoryRoots = [URL(fileURLWithPath: rootA)]
    state.gitEnvironmentError = .xcodeLicenseNotAccepted
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [rootA] in [rootA] }
      $0.gitClient.rootDirectoryExists = { _ in true }
      $0.gitClient.isGitRepository = { _ in true }
      $0.gitClient.worktrees = { _ in [main] }
      $0.gitClient.checkGitEnvironment = { nil }
    }
    store.exhaustivity = .off

    await store.send(.retryGitEnvironment)
    await store.receive(\.repositoriesLoaded)

    #expect(store.state.gitEnvironmentError == nil)
    #expect(store.state.repositories.map(\.id) == [id])
    await store.skipInFlightEffects()
  }

  @Test func greyBarsStandWhereTheRowsWillBe() {
    var sidebar = SidebarState()
    var section = SidebarState.Section()
    section.buckets[.pinned] = .init(items: ["/tmp/shop/a": .init()])
    section.buckets[.unpinned] = .init(items: ["/tmp/shop": .init(), "/tmp/shop/b": .init()])
    section.buckets[.archived] = .init(items: ["/tmp/shop/old": .init()])
    sidebar.sections["/tmp/shop"] = section
    sidebar.sections["/tmp/notes"] = .init()

    let groups = sidebar.loadingGroups(sort: .default)

    #expect(groups.map(\.title) == ["Pinned", "shop", "notes"])
    #expect(groups.map(\.rows) == [1, 2, 1])
    #expect(groups.map(\.isOneLine) == [false, false, true])
  }
}
