import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import OrderedCollections
import Sharing
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI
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
    await store.receive(\.remoteRepositoryResolved)

    let problem = store.state.problem(of: id)
    #expect(problem.line(now: Self.now) == "Folder not found, tried just now")
    #expect(problem.line(now: Self.now.addingTimeInterval(60)) == "Folder not found")
    #expect(problem.detail?.contains(rootA) == true)
    #expect(!problem.isRetrying)
    #expect(store.state.selection == .failedRepository(id))
  }

  @Test func aLateSuccessDoesNotOverwriteANewerFullLoad() async {
    let id = RepositoryID(rootA)
    var state = failedState()
    state.repositoryRoots = [URL(fileURLWithPath: rootA)]
    state.loadFailuresByID = [id: "Folder not found"]
    let checks = LockIsolated(0)
    let (began, beginSignal) = AsyncStream<Void>.makeStream()
    let (release, releaseSignal) = AsyncStream<Void>.makeStream()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.gitClient.rootDirectoryExists = { _ in
        let isRetry = checks.withValue { count in
          count += 1
          return count == 1
        }
        guard isRetry else { return false }
        beginSignal.yield()
        for await _ in release { break }
        return true
      }
      $0.gitClient.isGitRepository = { _ in false }
      $0.gitClient.checkGitEnvironment = { nil }
    }
    store.exhaustivity = .off

    await store.send(.retryRepository(id))
    for await _ in began { break }
    await store.send(.reloadRepositories(animated: false))
    await store.receive(\.repositoriesLoaded)
    releaseSignal.finish()
    await store.finish()

    #expect(store.state.repositories.isEmpty)
    #expect(store.state.problem(of: id).reason == "Folder not found")
    #expect(!store.state.problem(of: id).isRetrying)
  }

  @Test func anOlderFullLoadDoesNotOverwriteARetry() async {
    let id = RepositoryID(rootA)
    let folder = Repository(
      id: id, rootURL: URL(fileURLWithPath: rootA), name: "retry-a", worktrees: [], isGitRepository: false)
    var state = failedState()
    state.repositories = [folder]
    state.loadFailuresByID = [:]
    state.localRetriesSinceLoad = [id]
    let store = TestStore(initialState: state) { RepositoriesFeature() }
    store.exhaustivity = .off

    await store.send(
      .repositoriesLoaded(
        [], failures: [.init(rootID: id, message: "Folder not found")], roots: state.repositoryRoots,
        animated: false))

    #expect(store.state.repositories.map(\.id) == [id])
    #expect(store.state.loadFailuresByID.isEmpty)
    await store.skipInFlightEffects(strict: false)
  }

  @Test func thePageStaysOpenWhenAReloadFailsAgain() async {
    let id = RepositoryID(rootA)
    var state = failedState()
    state.selection = .failedRepository(id)
    let store = TestStore(initialState: state) { RepositoriesFeature() }
    store.exhaustivity = .off

    await store.send(
      .repositoriesLoaded(
        [], failures: [.init(rootID: id, message: "Folder not found")], roots: state.repositoryRoots,
        animated: false))

    #expect(store.state.selection == .failedRepository(id))
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func removingAnUnreachableRemoteForgetsItsTerminals() async {
    let item = WorktreeID("gpu-lab/srv/tile-server-fix")
    let repositories = unreachableState()
    repositories.$sidebar.withLock {
      $0.sections[remote.id, default: .init()].buckets[.archived] = .init(items: [item: .init()])
    }
    let commands = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(repositories: repositories, settings: SettingsFeature.State())
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in commands.withValue { $0.append(command) } }
      $0.worktreeInfoWatcher.send = { _ in }
      $0.repositoryPersistence.loadRoots = { [] }
    }
    store.exhaustivity = .off

    await store.send(.repositories(.removeFailedRepository(remote.id)))
    await store.receive(\.repositories.repositoriesLoaded)
    await store.skipInFlightEffects(strict: false)

    let main = WorktreeID(remote.id.rawValue)
    #expect(commands.value.first == .forgetRemoteRepository(remote.id, worktreeIDs: [item, main]))
  }

  /// The second way is that of folders.
  @Test(.dependencies, arguments: [false, true])
  func removingAReachableRemoteEndsAllItsTerminalsThere(inBatch: Bool) async {
    let main = RepositoriesFeature.remoteMainWorktree(config: remote)
    let archived = WorktreeID("gpu-lab/srv/tile-server-fix")
    var repositories = RepositoriesFeature.State()
    repositories.isInitialLoadComplete = true
    repositories.repositories = [
      Repository(
        location: .remote(remote.host, path: remote.remotePath), kind: .git, name: "tile-server", worktrees: [main])
    ]
    repositories.$sidebar.withLock {
      $0.sections[remote.id, default: .init()].buckets[.archived] = .init(items: [archived: .init()])
    }
    let commands = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(repositories: repositories, settings: SettingsFeature.State())
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in commands.withValue { $0.append(command) } }
      $0.worktreeInfoWatcher.send = { _ in }
      $0.repositoryPersistence.loadRoots = { [] }
    }
    store.exhaustivity = .off

    // None of them was opened, so the roster prune would not reach them.
    await store.send(
      .repositories(
        inBatch
          ? .repositoriesRemoved([remote.id], selectionWasRemoved: false) : .confirmDeleteRepository(remote.id)))
    await store.receive(\.repositories.delegate.remoteRepositoryRemoved)
    await store.receive(\.repositories.repositoriesLoaded)
    await store.skipInFlightEffects(strict: false)

    for worktreeID in [main.id, archived] {
      #expect(commands.value.contains(.removeWorktreeLayout(worktreeID: worktreeID, remoteHost: remote.host)))
    }
    #expect(!commands.value.contains { if case .forgetRemoteRepository = $0 { true } else { false } })
  }

  @Test(.dependencies, arguments: ["/srv/tile-server", "/srv/elsewhere"])
  func anEditedAddressForgetsTheTerminalsOfTheOldOne(path: String) async {
    let main = RepositoriesFeature.remoteMainWorktree(config: remote)
    let pinned = WorktreeID("gpu-lab/srv/tile-server-fix")
    @Shared(.remoteRepositoryRoots) var remoteRepositoryRoots
    $remoteRepositoryRoots.withLock { $0 = [remote.id.rawValue] }
    // Reachable: nothing about it failed.
    var repositories = RepositoriesFeature.State()
    repositories.isInitialLoadComplete = true
    repositories.repositories = [
      Repository(
        location: .remote(remote.host, path: remote.remotePath), kind: .git, name: "tile-server", worktrees: [main])
    ]
    repositories.$sidebar.withLock {
      $0.sections[remote.id, default: .init()].buckets[.pinned] = .init(items: [pinned: .init()])
    }
    repositories.remoteConnectionForm = .editing(
      host: remote.host, remotePath: remote.remotePath, repositoryID: remote.id)
    let commands = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(repositories: repositories, settings: SettingsFeature.State())
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in commands.withValue { $0.append(command) } }
      $0.worktreeInfoWatcher.send = { _ in }
      $0.repositoryPersistence.loadRoots = { [] }
    }
    store.exhaustivity = .off

    await store.send(
      .repositories(.remoteConnectionForm(.presented(.delegate(.save(host: remote.host, remotePath: path))))))
    await store.receive(\.repositories.repositoriesLoaded)
    await store.skipInFlightEffects(strict: false)

    let forgotten = commands.value.filter {
      if case .forgetRemoteRepository = $0 { true } else { false }
    }
    // The same address again forgets nothing.
    let isMoved = path != remote.remotePath
    #expect(forgotten == (isMoved ? [.forgetRemoteRepository(remote.id, worktreeIDs: [main.id, pinned])] : []))
    if isMoved { #expect(commands.value.first == forgotten.first) }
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
      #expect(store.state.removalQuestion?.title == "Remove Tiles from Supacode?")
      #expect(
        store.state.removalQuestion?.text == "It leaves the sidebar, with its color, name and pins. "
          + "Nothing on gpu-lab is deleted, and programs there keep running.")
      // Its entry without worktrees is not one that has loaded.
      await store.send(.removalQuestion(.presented(.remove)))
      #expect(store.state.removalQuestion == nil)
      await store.receive(\.removeFailedRepository)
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
    await store.skipInFlightEffects(strict: false)
  }

  @Test func greyBarsStandWhereTheRowsWillBe() {
    var sidebar = SidebarState()
    var section = SidebarState.Section()
    section.buckets[.pinned] = .init(items: ["/tmp/shop/a": .init()])
    section.buckets[.unpinned] = .init(items: ["/tmp/shop": .init(), "/tmp/shop/b": .init()])
    section.buckets[.archived] = .init(items: ["/tmp/shop/old": .init()])
    sidebar.sections["/tmp/shop"] = section
    sidebar.sections["/tmp/notes"] = .init()

    let groups = sidebar.loadingGroups(sort: .default, isPinnedClosed: true)

    #expect(groups.map(\.title) == ["Pinned", "shop", "notes"])
    #expect(groups.map(\.rows) == [1, 2, 1])
    #expect(groups.map(\.isClosed) == [true, false, false])
    #expect(groups.map(\.isOneLine) == [false, false, true])
    #expect(groups.map(\.bars.count) == [0, 2, 1])
    #expect(Set(groups.flatMap(\.bars).map(\.id)).count == 3)
  }

  @Test func aProblemSaysRightAwayAndForAMinuteThatItWasTried() {
    let retriedAt = Date(timeIntervalSince1970: 1_000)
    let schedule = ExplicitTimelineSchedule<[Date]>.minute(after: retriedAt)
    let dates = Array(schedule.entries(from: retriedAt.addingTimeInterval(2), mode: .normal))
    let problem = RepositoryProblem(reason: "Folder not found", mark: .status(.missing), retriedAt: retriedAt)

    #expect(dates.map { problem.line(now: $0) } == ["Folder not found, tried just now", "Folder not found"])
  }

  @Test func onlyAnEmptyAppHidesSearchAndFilter() {
    var state = RepositoriesFeature.State()
    #expect(!state.hasNoRepositories)
    state.isInitialLoadComplete = true
    #expect(state.hasNoRepositories)
    // Added, but not readable while git is blocked.
    state.repositoryRoots = [URL(fileURLWithPath: "/tmp/shop")]
    #expect(!state.hasNoRepositories)
  }
}
