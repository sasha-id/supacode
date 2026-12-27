import Clocks
import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.dependency(\.date, .constant(Date(timeIntervalSince1970: 1_000))))
struct ChangedFilesTests {
  private static let worktree = Worktree(
    id: WorktreeID("/tmp/wt"), name: "wt", detail: "main",
    workingDirectory: URL(filePath: "/tmp/wt", directoryHint: .isDirectory),
    repositoryRootURL: URL(filePath: "/tmp/wt", directoryHint: .isDirectory)
  )

  private nonisolated static let modified = GitFileStatus(worktree: .modified)
  private nonisolated static let staged = GitFileStatus(index: .modified)
  private nonisolated static let untracked = GitFileStatus(isUntracked: true)

  /// A store with the pane open and git's first answer in.
  private func openedStore(
    _ statuses: [String: GitFileStatus], ignored: Set<String> = [], files: [String] = []
  ) async -> TestStoreOf<FileExplorerFeature> {
    let store = TestStore(initialState: FileExplorerFeature.State()) {
      FileExplorerFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.gitClient.fileStatus = { _ in GitStatusSnapshot(statuses: statuses, ignoredPrefixes: ignored) }
      $0.fileExplorerClient.allFiles = { _ in files }
    }
    store.exhaustivity = .off
    await store.send(.contextChanged(.init(worktree: Self.worktree), isVisible: true))
    await store.receive(\.gitStatusLoaded)
    return store
  }

  private func close(_ store: TestStoreOf<FileExplorerFeature>) async {
    await store.send(.contextChanged(nil, isVisible: false))
    await store.skipReceivedActions(strict: false)
  }

  // MARK: - The list

  @Test func conflictsFirstThenPath() {
    let snapshot = GitStatusSnapshot(statuses: [
      "src/tiles/TileLayer.tsx": Self.modified, "src/tiles/limits.ts": Self.staged,
      "docs/tiles.md": Self.untracked, "src/map/Legend.tsx": GitFileStatus(isConflicted: true),
      "clean.ts": GitFileStatus(),
    ])
    #expect(
      snapshot.changedPaths
        == ["src/map/Legend.tsx", "docs/tiles.md", "src/tiles/limits.ts", "src/tiles/TileLayer.tsx"])
    #expect(snapshot.stagedCount == 1)
  }

  @Test func opensOnTheChangesWithTheKeyboard() async {
    let store = await openedStore(["b.ts": Self.modified, "a.ts": Self.staged])
    #expect(store.state.flatPaths == ["a.ts", "b.ts"])
    #expect(store.state.listWantsFocus)
    #expect(store.state.check == .done(Date(timeIntervalSince1970: 1_000)))
    await store.send(.listFocusChanged(true))
    #expect(!store.state.listWantsFocus && store.state.listHasFocus)

    // Another worktree must not take the keyboard from the terminal.
    let other = Worktree(
      id: WorktreeID("/tmp/other"), name: "other", detail: "main",
      workingDirectory: URL(filePath: "/tmp/other", directoryHint: .isDirectory),
      repositoryRootURL: URL(filePath: "/tmp/other", directoryHint: .isDirectory))
    await store.send(.listPicked(.all))
    await store.send(.contextChanged(.init(worktree: other), isVisible: true))
    #expect(!store.state.listWantsFocus)
    #expect(store.state.list == .all)
    #expect(store.state.flatPaths == nil)
    await close(store)
  }

  @Test func selectionSurvivesRefresh() async {
    let store = await openedStore(["b.ts": Self.modified, "gone.ts": GitFileStatus(worktree: .deleted)])
    await store.send(.rowSelected("gone.ts"))
    let root = Self.worktree.workingDirectory
    let next = GitStatusSnapshot(statuses: [
      "a.ts": Self.untracked, "gone.ts": GitFileStatus(worktree: .deleted),
    ])
    await store.send(.gitStatusLoaded(worktreeID: Self.worktree.id, root: root, next))
    #expect(store.state.flatPaths == ["a.ts", "gone.ts"])
    #expect(store.state.selectedPath == "gone.ts")
    // The folder on disk no longer has it, the list of changes does.
    await store.send(
      .listingLoaded(
        worktreeID: Self.worktree.id, root: root, directory: "", limit: FileExplorerFeature.initialListingLimit,
        result: .success(FileExplorerListing(entries: [], totalCount: 0, modificationDate: nil))))
    #expect(store.state.selectedPath == "gone.ts")
    await close(store)
  }

  @Test func stagedFooter() async {
    var statuses = Dictionary(uniqueKeysWithValues: (0..<9).map { ("m\($0)", Self.modified) })
    for index in 0..<3 { statuses["s\(index)"] = Self.staged }
    let store = await openedStore(statuses, ignored: ["node_modules", ".env.local"])
    #expect(store.state.summary == "3 of 12 staged")
    await store.send(.listPicked(.all))
    #expect(store.state.summary == "2 ignored items hidden")
    await store.send(.ignoredToggled)
    #expect(store.state.summary == "Ignored items shown")
    await close(store)
  }

  /// A check that takes longer than the pause must still answer.
  @Test func slowCheckIsNotStartedOver() async {
    let clock = TestClock()
    let calls = LockIsolated(0)
    let store = TestStore(initialState: FileExplorerFeature.State()) {
      FileExplorerFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.gitClient.fileStatus = { _ in
        calls.withValue { $0 += 1 }
        try? await clock.sleep(for: FileExplorerFeature.sweepInterval * 3)
        return Task.isCancelled ? nil : GitStatusSnapshot(statuses: ["a.ts": Self.modified])
      }
    }
    store.exhaustivity = .off
    await store.send(.contextChanged(.init(worktree: Self.worktree), isVisible: true))
    await clock.advance(by: FileExplorerFeature.sweepInterval * 3)
    await store.receive(\.gitStatusLoaded)
    #expect(calls.value == 1)
    #expect(store.state.flatPaths == ["a.ts"])
    await close(store)
  }

  // MARK: - What a check found

  private func footer(_ store: TestStoreOf<FileExplorerFeature>, after minutes: Double) -> [String]? {
    let date = Date(timeIntervalSince1970: 1_000 + minutes * 60)
    return store.state.footer.map { [$0.words, $0.age(at: date)] }
  }

  @Test func footerSaysHowOldTheAnswerIs() async {
    let store = await openedStore(["a.ts": Self.staged])
    #expect(footer(store, after: 0) == ["1 of 1 staged", "Checked just now"])
    #expect(footer(store, after: 1) == ["1 of 1 staged", "From 1 minute ago"])
    await store.send(.refreshRequested)
    #expect(footer(store, after: 2) == ["Checking changes…", "From 2 minutes ago"])
    await close(store)
  }

  /// An answer that stays out may no longer stand for "No changes".
  @Test func lateCheckIsNotDone() async {
    let clock = TestClock()
    let isSlow = LockIsolated(false)
    let store = TestStore(initialState: FileExplorerFeature.State()) {
      FileExplorerFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.gitClient.fileStatus = { _ in
        if isSlow.value { try? await clock.sleep(for: FileExplorerFeature.lateAfter * 2) }
        return Task.isCancelled ? nil : GitStatusSnapshot.empty
      }
    }
    store.exhaustivity = .off
    let answered = Date(timeIntervalSince1970: 1_000)
    await store.send(.contextChanged(.init(worktree: Self.worktree), isVisible: true))
    await store.receive(\.gitStatusLoaded)
    #expect(store.state.check == .done(answered))

    isSlow.setValue(true)
    await clock.advance(by: FileExplorerFeature.sweepInterval)
    await clock.advance(by: FileExplorerFeature.lateAfter)
    await store.receive(\.checkRanLate)
    #expect(store.state.check == .checking(previous: answered))
    await clock.advance(by: FileExplorerFeature.lateAfter)
    await store.receive(\.gitStatusLoaded)
    #expect(store.state.check == .done(answered))
    await close(store)
  }

  @Test func failedCheckKeepsList() async {
    let store = await openedStore(["a.ts": Self.staged])
    let root = Self.worktree.workingDirectory
    await store.send(.gitStatusLoaded(worktreeID: Self.worktree.id, root: root, nil))
    #expect(store.state.checkFailed)
    #expect(store.state.flatPaths == ["a.ts"])
    #expect(footer(store, after: 0) == ["", "From a moment ago"])
    #expect(footer(store, after: 6) == ["", "From 6 minutes ago"])

    await store.send(.refreshRequested)
    #expect(!store.state.checkFailed)
    await store.receive(\.gitStatusLoaded)
    #expect(!store.state.checkFailed)
    await close(store)
  }

  @Test func firstCheckThatFailsClaimsNothing() async {
    let store = await openedStore([:])
    let other = Worktree(
      id: WorktreeID("/tmp/other"), name: "other", detail: "main",
      workingDirectory: URL(filePath: "/tmp/other", directoryHint: .isDirectory),
      repositoryRootURL: URL(filePath: "/tmp/other", directoryHint: .isDirectory))
    store.dependencies[GitClientDependency.self].fileStatus = { _ in nil }
    await store.send(.contextChanged(.init(worktree: other), isVisible: true))
    await store.receive(\.gitStatusLoaded)
    #expect(store.state.check == .failed(lastGood: nil))
    #expect(footer(store, after: 0) == nil)
    await close(store)
  }

  @Test func conflictsAreCountedForTheirHeading() {
    let snapshot = GitStatusSnapshot(statuses: [
      "a.ts": Self.modified, "z.ts": GitFileStatus(isConflicted: true),
    ])
    #expect(snapshot.conflictCount == 1 && snapshot.changedPaths.first == "z.ts")
  }

  @Test func missingFolderCheckAgain() async {
    let root = Self.worktree.workingDirectory
    let missing = Worktree(
      id: Self.worktree.id, name: "wt", detail: "main", workingDirectory: root, repositoryRootURL: root,
      isMissing: true)
    var state = FileExplorerFeature.State()
    state.trees[missing.id] = FileExplorerFeature.TreeState(
      root: root,
      directories: [
        "": FileExplorerFeature.DirectoryNode(
          status: .failed(.notFound), requestedLimit: FileExplorerFeature.initialListingLimit)
      ])
    let store = TestStore(initialState: state) {
      FileExplorerFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.gitClient.fileStatus = { _ in .empty }
    }
    store.exhaustivity = .off
    await store.send(.contextChanged(.init(worktree: missing), isVisible: true))
    await store.send(.folderCheckRequested)
    await store.receive(\.delegate.reloadWorktrees)
    #expect(store.state.rootFailure == .notFound)

    // Back again: the pane reads it without another click.
    await store.send(.contextChanged(.init(worktree: Self.worktree), isVisible: true))
    await store.receive(\.listingLoaded)
    #expect(store.state.rootFailure == nil && store.state.rootListing != nil)
    await close(store)
  }

  @Test func aSentPathIsTypedLikeADroppedFile() {
    #expect(AgentPath.text(for: URL(filePath: "/tmp/my wt/a.ts")) == #"/tmp/my\ wt/a.ts"#)
    #expect(AgentPath.text(for: URL(filePath: "/tmp/a\nrm.ts")) == nil)
  }

  // MARK: - Search

  @Test func searchFindsUnlistedFile() async {
    let store = await openedStore(
      ["src/tiles/TileStore.ts": Self.modified, "src/tiles/limits.ts": Self.modified],
      files: ["public/tile-error.svg", "src/tiles/TileStore.ts", "src/tiles/index.ts"])
    await store.send(.queryChanged("tile"))
    await store.receive(\.searchCompleted)
    // By name: the folder "tiles" does not make a file match.
    #expect(store.state.flatPaths == ["src/tiles/TileStore.ts"])
    #expect(store.state.summary == "1 file found")

    await store.send(.listPicked(.all))
    await store.receive(\.allFilesLoaded)
    await store.receive(\.searchCompleted) {
      $0.search = FileSearch(paths: ["src/tiles/TileStore.ts", "public/tile-error.svg"], count: 2)
    }
    #expect(store.state.selectedPath == "src/tiles/TileStore.ts")
    #expect(store.state.summary == "2 files found")

    await store.send(.queryChanged(""))
    #expect(store.state.search == nil && store.state.flatPaths == nil)
    await close(store)
  }

  @Test func searchMatchesFoldersWithASlashAndStopsAtTheLimit() async {
    let files = (0..<(FileSearch.limit + 5)).map { "src/file\($0).ts" }
    let all = await FileSearch.run("SRC/FILE", changed: [], files: files)
    #expect(all?.count == files.count)
    #expect(all?.paths == Array(files.prefix(FileSearch.limit)))
    #expect(await FileSearch.run("src", changed: [], files: files)?.count == 0)
  }

  @Test func supersededSearchStops() async {
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await FileSearch.run("a", changed: [], files: ["a"])
    }
    #expect(await task.value == nil)
  }

  @Test func lateSearchAnswersAreDropped() async {
    let store = await openedStore(["a.ts": Self.modified], files: ["b.ts"])
    await store.send(.queryChanged("b"))
    await store.receive(\.searchCompleted)
    let search = store.state.search
    let root = Self.worktree.workingDirectory
    let other = URL(filePath: "/tmp/other", directoryHint: .isDirectory)
    let late = FileSearch(paths: ["late.ts"], count: 1)
    await store.send(.searchCompleted(root: root, query: "old", late))
    await store.send(.searchCompleted(root: other, query: "b", late))
    await store.send(.allFilesLoaded(root: other, ["late.ts"]))
    #expect(store.state.search == search)
    #expect(store.state.allFiles == nil)
    await close(store)
  }

  @Test func searchReadsTheFilesAgainOnceAfterAChange() async {
    let store = await openedStore(["a.ts": Self.modified], files: ["b.ts"])
    let reads = LockIsolated(0)
    store.dependencies[FileExplorerClient.self].allFiles = { _ in
      reads.withValue { $0 += 1 }
      return ["b.ts", "b2.ts"]
    }
    await store.send(.listPicked(.all))
    await store.send(.queryChanged("b"))
    await store.receive(\.allFilesLoaded)
    #expect(reads.value == 1)

    let changed = GitStatusSnapshot(statuses: ["b2.ts": Self.untracked])
    let root = Self.worktree.workingDirectory
    await store.send(.gitStatusLoaded(worktreeID: Self.worktree.id, root: root, changed))
    // What was found stays on screen meanwhile.
    #expect(store.state.allFiles == ["b.ts", "b2.ts"])
    await store.receive(\.allFilesLoaded)
    await store.send(.gitStatusLoaded(worktreeID: Self.worktree.id, root: root, changed))
    await store.skipReceivedActions(strict: false)
    #expect(reads.value == 2)
    await close(store)
  }

  @Test func aMovedWorktreeStartsWithoutTheSearch() async {
    let store = await openedStore(["a.ts": Self.modified])
    await store.send(.queryChanged("a"))
    await store.receive(\.searchCompleted)
    let moved = Worktree(
      id: Self.worktree.id, name: "wt", detail: "main",
      workingDirectory: URL(filePath: "/tmp/moved", directoryHint: .isDirectory),
      repositoryRootURL: URL(filePath: "/tmp/moved", directoryHint: .isDirectory))
    await store.send(.contextChanged(.init(worktree: moved), isVisible: true))
    #expect(store.state.query.isEmpty && store.state.search == nil)
    await close(store)
  }

  // MARK: - The diff

  @Test func diffQuotesPath() {
    #expect(
      DiffCommand.input(path: "it's a.ts", isUntracked: false, root: "/tmp/my wt/")
        == #"git --literal-pathspecs -C '/tmp/my wt/' diff HEAD -- 'it'\''s a.ts'"#)
  }

  /// A terminal runs control characters as keys, and fish reads a quoted backslash differently.
  @Test(arguments: ["a\u{3}\nrm x", #"a\'; rm x"#])
  func diffRefusesWhatAShellCouldRead(_ unsafe: String) {
    #expect(DiffCommand.input(path: unsafe, isUntracked: false, root: "/tmp/wt/") == nil)
    #expect(DiffCommand.input(path: "a.ts", isUntracked: true, root: "/tmp/\(unsafe)/") == nil)
  }

  @Test func untrackedDiff() {
    #expect(
      DiffCommand.input(path: "new.ts", isUntracked: true, root: "/tmp/wt/")
        == "git --literal-pathspecs -C '/tmp/wt/' diff --no-index -- /dev/null 'new.ts'")
  }

  @Test func showingChangesOpensATab() async {
    let store = await openedStore(["src/TileStore.ts": Self.modified])
    await store.send(.showChangesRequested(path: "src/TileStore.ts"))
    await store.receive(
      \.delegate,
      .openDiff(
        Self.worktree, title: "Diff: TileStore.ts",
        input: "git --literal-pathspecs -C '/tmp/wt/' diff HEAD -- 'src/TileStore.ts'"))
    await store.send(.showChangesRequested(path: "clean.ts"))
    await close(store)
  }
}
